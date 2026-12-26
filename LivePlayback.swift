import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import Darwin

struct PreviewPlan: Decodable {
    struct Clip: Decodable {let id:String;let at:Double;let start:Double;let length:Double;var fadeIn:Double?=nil;var fadeOut:Double?=nil;var gainDb:Double?=nil}
    struct Track: Decodable {let gain:Double;let eq:[Double];let rate:Double;let clips:[Clip];var fx:StudioFX?=nil}
    let position:Double
    let tracks:[Track]
}
struct PreviewLevels: Decodable {let gain:Double;let eq:[Double];var fx:StudioFX?=nil}

/// A bounded ring buffer: the audio callback only copies samples, while FFT
/// and dB conversion run at 10 Hz on the UI timer, never on the audio thread.
final class TrackSpectrum {
    private let size=4096
    private let lock=NSLock()
    private var ring=[Double](repeating:0,count:4096)
    private var writeIndex=0,received=0
    private var sr:Double=48000
    func feed(_ buffer:AVAudioPCMBuffer) {
        guard let channels=buffer.floatChannelData,buffer.format.sampleRate>0,lock.try() else{return}
        defer{lock.unlock()}
        sr=buffer.format.sampleRate
        let count=Int(buffer.frameLength),nc=min(Int(buffer.format.channelCount),2)
        guard nc>0 else{return}
        for n in 0..<count {
            var value=0.0
            for ch in 0..<nc {value+=Double(channels[ch][n])}
            ring[writeIndex]=value/Double(nc);writeIndex=(writeIndex+1)%size
        }
        received=min(size,received+count)
    }
    func snapshot()->[Double] {
        lock.lock()
        let samples=ring,offset=writeIndex,rate=sr,count=received
        lock.unlock()
        guard count>=size/2 else{return Array(repeating:-100,count:60)}
        var real=[Double](repeating:0,count:size),imag=[Double](repeating:0,count:size)
        for k in 0..<size {real[k]=samples[(offset+k)%size]*(0.5-0.5*cos(2*Double.pi*Double(k)/Double(size)))}
        var j=0
        for k in 1..<size {
            var bit=size>>1
            while (j&bit) != 0 {j ^= bit;bit >>= 1}
            j ^= bit
            if k<j{real.swapAt(k,j)}
        }
        var length=2
        while length<=size {
            let angle = -2*Double.pi/Double(length),half=length/2
            for i in stride(from:0,to:size,by:length) {
                for k in 0..<half {
                    let c=cos(angle*Double(k)),v=sin(angle*Double(k))
                    let a=i+k,b=a+half,r=real[b]*c-imag[b]*v,q=real[b]*v+imag[b]*c
                    real[b]=real[a]-r;imag[b]=imag[a]-q;real[a]+=r;imag[a]+=q
                }
            }
            length*=2
        }
        let countBins=60
        return (0..<countBins).map { k in
            let center=30*pow(16000.0/30,Double(k)/Double(countBins-1))
            guard center<rate/2 else{return -100}
            let halfBand=pow(16000.0/30,0.5/Double(countBins-1))
            let start=max(1,min(size/2-1,Int((center/halfBand*Double(size)/rate).rounded(.down))))
            let end=max(start,min(size/2-1,Int((center*halfBand*Double(size)/rate).rounded(.up))))
            var peak=0.0
            for bin in start...end {peak=max(peak,hypot(real[bin],imag[bin])*4/Double(size))}
            return max(-100,min(0,20*log10(max(1e-5,peak))))
        }
    }
}
/// Actual post-effects track peak, measured on the native audio graph.
final class TrackPeakReader {
    private let lock=NSLock()
    private var peaks=[Double](repeating:0,count:2)
    func feed(_ buffer:AVAudioPCMBuffer){
        guard let channels=buffer.floatChannelData,buffer.format.channelCount>0,lock.try() else{return}
        defer{lock.unlock()}
        for ch in 0..<2{
            let data=channels[min(ch,Int(buffer.format.channelCount)-1)]
            for i in 0..<Int(buffer.frameLength){peaks[ch]=max(peaks[ch],abs(Double(data[i])))}
        }
    }
    func snapshot()->[Double]{
        lock.lock();defer{lock.unlock()}
        let db=peaks.map{20*log10(max(0.00001,$0))};peaks=[0,0];return db
    }
}
/// Non-loop preview streams AVAudioFile segments without constructing a whole WAV.
/// Effects/gain are adjusted on connected nodes; offline export remains unchanged.
final class LivePlayback {
    private var engine: AVAudioEngine?
    private var nodes:[AVAudioPlayerNode]=[]
    private var files:[AVAudioFile]=[]
    private var gains:[AVAudioMixerNode]=[]
    private var effects:[AVAudioUnitEQ]=[]
    private var chains:[StudioEffectChain]=[]
    private var baseLevels:[Double]=[]
    private var activeTrackIndices:[Int]=[]
    private var trackCount=0
    private var trackSettings:[StudioFX]=[]
    private var duckMultipliers:[Double]=[]
    private var voiceLevel:VoiceLevel?
    private var voiceTap:AVAudioNode?
    private var masterTap:AVAudioMixerNode?
    private var meter:MeterReader?
    private var meterTick=0
    private var spectrumReader:TrackSpectrum?
    private var spectrumTap:AVAudioMixerNode?
    private var spectrumIndex:Int = -1
    var onSpectrum:((Int,[Double])->Void)?
    var onMeter:((Double,Double?,Double?)->Void)?
    var onTrackMeters:(([[Double]])->Void)?
    private var trackPeakTaps:[AVAudioNode]=[]
    private var trackPeakReaders:[TrackPeakReader]=[]
    private var clipUnits:[AVAudioUnitEQ]=[]
    private struct ClipEnvelope {let node:AVAudioPlayerNode;let clip:PreviewPlan.Clip;let rate:Double}
    private var envelopes:[ClipEnvelope]=[]
    private var timer:Timer?
    static func factor(_ clip:PreviewPlan.Clip,_ position:Double)->Float {
        guard position>=0 && position<=clip.length else {return 0}
        let a=clip.fadeIn ?? 0,b=clip.fadeOut ?? 0
        return Float(max(0,min(1,a>0 ? position/a:1,b>0 ? (clip.length-position)/b:1)))
    }
    private func applyTrackGain(_ index:Int,_ gain:Double){
        gains[index].outputVolume=Float(min(1,max(0,gain)))
        effects[index].globalGain=Float(gain>1 ? 20*log10(gain):0)
    }
    private func applyDucking(_ interval:Double) {
        let voice=20*log10(max(0.0000001,voiceLevel?.read() ?? 0))
        for i in gains.indices {
            let f=trackSettings[i]
            let target=(activeTrackIndices[i]>0 && f.duck==true && voice>(f.duckThreshold ?? -42)) ? pow(10,(f.duckDb ?? -12)/20):1.0
            let tau=target<duckMultipliers[i] ? 0.05:0.2
            duckMultipliers[i]+=(target-duckMultipliers[i])*(1-exp(-interval/tau))
            applyTrackGain(i,baseLevels[i]*duckMultipliers[i])
        }
    }
    private func applyEnvelopes(_ position:Double) {
        for env in envelopes {
            let value=Self.factor(env.clip,(position-env.clip.at)*env.rate)
            if abs(env.node.volume-value)>0.0001 {env.node.volume=value}
        }
    }
    func selectSpectrum(_ index:Int) {
        if index==spectrumIndex && spectrumTap != nil{return}
        spectrumTap?.removeTap(onBus:0);spectrumTap=nil;spectrumReader=nil;spectrumIndex=index
        guard index>=0,engine != nil,let activeIndex=activeTrackIndices.firstIndex(of:index) else{onSpectrum?(index,Array(repeating:-100,count:60));return}
        let node=gains[activeIndex]
        guard node.outputFormat(forBus:0).sampleRate>0 else{return}
        let reader=TrackSpectrum()
        node.installTap(onBus:0,bufferSize:1024,format:nil){buffer,_ in reader.feed(buffer)}
        spectrumTap=node;spectrumReader=reader
    }
    var active:Bool {engine != nil}
    private func fail(_ text:String)->Error {NSError(domain:"SinVox.LivePlayback",code:1,userInfo:[NSLocalizedDescriptionKey:text])}
    private func values(_ gain:Double,_ eq:[Double]) throws {
        guard gain.isFinite && gain>=0 && gain<=2 && eq.count==3 && eq.allSatisfy({$0.isFinite && abs($0)<=12}) else {throw fail("Недопустимые параметры микшера.")}
    }
    func update(_ levels:[PreviewLevels]) throws {
        guard levels.count==trackCount else {throw fail("Дорожки изменились.")}
        for i in activeTrackIndices.indices {
            let v=levels[activeTrackIndices[i]]
            try values(v.gain,v.eq)
            baseLevels[i]=v.gain;trackSettings[i]=v.fx ?? StudioFX()
            applyTrackGain(i,v.gain*duckMultipliers[i])
            for j in 0..<3 {effects[i].bands[j].gain=Float(v.eq[j])}
            try chains[i].apply(v.fx ?? StudioFX(),eq:effects[i])
        }
    }
    func start(_ plan:PreviewPlan, device:AudioDeviceID?, resolve:(String)->URL, offlineRate:Double?=nil, plugins:[Int:AVAudioUnit]=[:]) throws -> Double {
        stop()
        guard plan.position.isFinite, plan.position>=0, !plan.tracks.isEmpty, plan.tracks.count<=64 else {throw fail("Недопустимое время воспроизведения.")}
        let e=AVAudioEngine();trackCount=plan.tracks.count
        do {
            if var device=device, let unit=e.outputNode.audioUnit {
                let status=AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&device,UInt32(MemoryLayout<AudioDeviceID>.size))
                if status != noErr {throw fail("Не удалось выбрать аудиовыход.")}
            }
            let out=e.mainMixerNode
            var schedules:[(AVAudioPlayerNode,AVAudioFile,AVAudioFramePosition,AVAudioFrameCount,Double)]=[]
            for (trackIndex,t) in plan.tracks.enumerated() {
                try values(t.gain,t.eq)
                guard t.rate.isFinite && (0.25...4).contains(t.rate) && t.clips.count<=1024 else {throw fail("Недопустимая скорость или число клипов.")}
                // Empty or already-ended tracks consume no Audio Unit instances.
                let hasAudio=t.clips.contains{max(0,plan.position-$0.at)*t.rate < $0.length}
                if !hasAudio {continue}
                activeTrackIndices.append(trackIndex)
                let mixer=AVAudioMixerNode(),eq=AVAudioUnitEQ(numberOfBands:3)
                e.attach(mixer);e.attach(eq)
                mixer.outputVolume=Float(min(1,t.gain));eq.globalGain=Float(t.gain>1 ? 20*log10(t.gain):0);gains.append(mixer);effects.append(eq)
                baseLevels.append(t.gain);trackSettings.append(t.fx ?? StudioFX());duckMultipliers.append(1)
                for (i,band) in eq.bands.enumerated() {
                    band.filterType=[.lowShelf,.parametric,.highShelf][i]
                    band.frequency=[180,1200,6500][i];band.bandwidth=1;band.gain=Float(t.eq[i]);band.bypass=false
                }
                e.connect(mixer,to:eq,format:nil)
                let chain=StudioEffectChain();chains.append(chain)
                chain.attach(to:e,after:eq,before:out,plugin:plugins[trackIndex]);try chain.apply(t.fx ?? StudioFX(),eq:eq)
                for c in t.clips {
                    guard [c.at,c.start,c.length].allSatisfy({$0.isFinite && $0>=0 && $0<86400*30}) else {throw fail("Некорректный клип.")}
                    let skip=max(0,plan.position-c.at)*t.rate
                    if skip>=c.length {continue}
                    let file=try AVAudioFile(forReading:resolve(c.id))
                    let format=file.processingFormat,sr=format.sampleRate
                    guard sr>0,format.channelCount>0 else {throw fail("Неподдерживаемый аудиофайл.")}
                    let first=AVAudioFramePosition((c.start+skip)*sr)
                    let count=min(file.length-first,AVAudioFramePosition((c.length-skip)*sr))
                    if count<=0 || first<0 {continue}
                    let node=AVAudioPlayerNode(),speed=AVAudioUnitVarispeed(),clipEQ=AVAudioUnitEQ(numberOfBands:1)
                    let db=c.gainDb ?? 0
                    guard [c.fadeIn,c.fadeOut].compactMap({$0}).allSatisfy({$0.isFinite && $0>=0 && $0<=c.length}),db.isFinite,db>=(-36),db<=6 else {throw fail("Некорректный fade или громкость клипа.")}
                    clipEQ.bands[0].bypass=true;clipEQ.globalGain=Float(db)
                    node.volume=Self.factor(c,skip)
                    envelopes.append(.init(node:node,clip:c,rate:t.rate));clipUnits.append(clipEQ)
                    speed.rate=Float(t.rate)
                    e.attach(node);e.attach(speed);e.attach(clipEQ)
                    e.connect(node,to:speed,format:format);e.connect(speed,to:clipEQ,format:format);e.connect(clipEQ,to:mixer,format:format)
                    nodes.append(node);files.append(file)
                    schedules.append((node,file,first,AVAudioFrameCount(min(count,Int64(UInt32.max))),max(0,c.at-plan.position)))
                }
            }
            guard !schedules.isEmpty else {throw fail("Нет доступных клипов для воспроизведения.")}
            // Install one voice RMS tap for automatic ducking. It sees the first
            // track only, and never reads or transfers speech content.
            if let voiceIndex=activeTrackIndices.firstIndex(of:0),effects.indices.contains(voiceIndex) {
                let first=effects[voiceIndex]
                let level=VoiceLevel();voiceLevel=level
                first.installTap(onBus:0,bufferSize:256,format:nil){buffer,_ in level.feed(buffer)}
                voiceTap=first
            }
            if let sampleRate=offlineRate {
                guard let format=AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:2) else {throw fail("Некорректная частота экспорта.")}
                try e.enableManualRenderingMode(.offline,format:format,maximumFrameCount:256)
                for (node,file,first,count,delay) in schedules {
                    let sr=file.processingFormat.sampleRate
                    let at=AVAudioTime(sampleTime:AVAudioFramePosition(delay*sr),atRate:sr)
                    node.scheduleSegment(file,startingFrame:first,frameCount:count,at:at,completionHandler:nil)
                }
                e.prepare();try e.start()
                nodes.forEach{$0.play()}
                engine=e
                return 0
            }
            for (node,file,first,count,_) in schedules {node.scheduleSegment(file,startingFrame:first,frameCount:count,at:nil,completionHandler:nil)}
            let format=out.outputFormat(forBus:0)
            if format.sampleRate>0 {
                let reader=MeterReader(sampleRate:format.sampleRate);meter=reader
                out.installTap(onBus:0,bufferSize:1024,format:nil){buffer,_ in reader.feed(buffer)}
                masterTap=out
            }
            for chain in chains {
                let node=chain.limiter,reader=TrackPeakReader()
                node.installTap(onBus:0,bufferSize:512,format:nil){buffer,_ in reader.feed(buffer)}
                trackPeakTaps.append(node);trackPeakReaders.append(reader)
            }
            e.prepare();try e.start()
            let lead=0.06
            let host=mach_absolute_time()+AVAudioTime.hostTime(forSeconds:lead)
            for (node,_,_,_,delay) in schedules {node.play(at:AVAudioTime(hostTime:host+AVAudioTime.hostTime(forSeconds:delay)))}
            engine=e
            let start=AVAudioTime.seconds(forHostTime:host),position=plan.position
            let ticker=Timer(timeInterval:1.0/120.0,repeats:true){[weak self] _ in
                let elapsed=AVAudioTime.seconds(forHostTime:mach_absolute_time())-start
                guard let self=self else{return}
                self.applyEnvelopes(position+max(0,elapsed));self.applyDucking(1.0/120.0)
                self.meterTick+=1
                if self.meterTick%12==0 {
                    if let v=self.meter?.snapshot(){self.onMeter?(v.peak,v.momentary,v.integrated)}
                    if self.trackPeakReaders.count==self.activeTrackIndices.count{
                        var values=Array(repeating:[-100.0,-100.0],count:self.trackCount)
                        for (i,reader) in self.trackPeakReaders.enumerated(){values[self.activeTrackIndices[i]]=reader.snapshot()}
                        self.onTrackMeters?(values)
                    }
                    if let reader=self.spectrumReader{self.onSpectrum?(self.spectrumIndex,reader.snapshot())}
                }
            }
            timer=ticker;RunLoop.main.add(ticker,forMode:.common)
            return lead
        } catch {
            e.stop();stop();throw error
        }
    }
    struct RenderStats {
        let peak:Double
        let rms:Double
        let frames:Int64
        let loudness:Double?
    }
    func render(_ plan:PreviewPlan,end:Double,sampleRate:Double,target:URL,resolve:(String)->URL,cancel:()->Bool,plugins:[Int:AVAudioUnit]=[:],bitDepth:Int=16,channels:Int=2,progress:((Double)->Void)?=nil) throws -> RenderStats {
        guard [24000.0,44100.0,48000.0,88200.0,96000.0].contains(sampleRate),[16,24,32].contains(bitDepth),[1,2].contains(channels),end.isFinite,end>plan.position,
            end-plan.position <= 3600*8 else {throw fail("Некорректная длительность экспорта.")}
        guard !FileManager.default.fileExists(atPath:target.path) else {throw fail("Временный файл уже существует.")}
        _=try start(plan,device:nil,resolve:resolve,offlineRate:sampleRate,plugins:plugins)
        defer {stop()}
        guard let e=engine,let buf=AVAudioPCMBuffer(pcmFormat:e.manualRenderingFormat,frameCapacity:e.manualRenderingMaximumFrameCount) else {throw fail("Не удалось настроить экспорт.")}
        let format=e.manualRenderingFormat
        let file=try AVAudioFile(forWriting:target,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:sampleRate,AVNumberOfChannelsKey:channels,AVLinearPCMBitDepthKey:bitDepth,AVLinearPCMIsFloatKey:bitDepth==32,AVLinearPCMIsBigEndianKey:false],commonFormat:.pcmFormatFloat32,interleaved:false)
        let mono:AVAudioPCMBuffer? = channels==1 ? AVAudioPCMBuffer(pcmFormat:AVAudioFormat(standardFormatWithSampleRate:sampleRate,channels:1)!,frameCapacity:buf.frameCapacity):nil
        if channels==1 && mono==nil{throw fail("Не удалось создать монофонический буфер.")}
        let frameCount=AVAudioFramePosition(((end-plan.position)*sampleRate).rounded())
        var peak=0.0,sum=0.0,n=0.0,stalls=0
        var loudness=LoudnessMeter(sampleRate:sampleRate)
        var lastProgress = -1.0;progress?(0)
        do {
            while e.manualRenderingSampleTime<frameCount {
                if cancel(){throw fail("Рендер отменён.")}
                let at=e.manualRenderingSampleTime
                applyEnvelopes(plan.position+Double(at)/sampleRate)
                let count=AVAudioFrameCount(min(AVAudioFramePosition(buf.frameCapacity),frameCount-at))
                applyDucking(Double(count)/sampleRate)
                let status=try e.renderOffline(count,to:buf)
                switch status {
                case .success:
                    stalls=0
                    var outputBuffer=buf
                    if let mono=mono,let input=buf.floatChannelData,let output=mono.floatChannelData{
                        mono.frameLength=buf.frameLength
                        for j in 0..<Int(buf.frameLength){output[0][j]=(input[0][j]+input[1][j])*0.5}
                        outputBuffer=mono
                    }
                    if let samples=outputBuffer.floatChannelData {
                        for c in 0..<Int(outputBuffer.format.channelCount) {for j in 0..<Int(outputBuffer.frameLength) {
                            let value=Double(samples[c][j])
                            if !value.isFinite {throw fail("Рендер вернул некорректный сигнал.")}
                            peak=max(peak,abs(value));sum+=value*value;n+=1
                        }}
                    }
                    loudness.push(outputBuffer);try file.write(from:outputBuffer)
                    let fraction=min(1,Double(e.manualRenderingSampleTime)/Double(max(1,frameCount)))
                    if fraction-lastProgress>=0.01 || fraction>=1{lastProgress=fraction;progress?(fraction)}
                case .cannotDoInCurrentContext,.insufficientDataFromInputNode:
                    stalls+=1;if stalls>100 {throw fail("Аудиодвижок не смог продолжить рендер.")}
                case .error:throw fail("Ошибка ручного рендера.")
                @unknown default:throw fail("Неизвестная ошибка рендера.")
                }
                if e.manualRenderingSampleTime==at && status == .success {throw fail("Рендер не продвигается.")}
            }
            return RenderStats(peak:peak,rms:n>0 ? sqrt(sum/n):0,frames:frameCount,loudness:loudness.integrated)
        } catch {
            try? FileManager.default.removeItem(at:target);throw error
        }
    }
    func stop() {
        timer?.invalidate();timer=nil
        spectrumTap?.removeTap(onBus:0);spectrumTap=nil;spectrumReader=nil;spectrumIndex = -1
        voiceTap?.removeTap(onBus:0);voiceTap=nil;masterTap?.removeTap(onBus:0);masterTap=nil;voiceLevel=nil;meter=nil;meterTick=0
        for tap in trackPeakTaps{tap.removeTap(onBus:0)};trackPeakTaps.removeAll();trackPeakReaders.removeAll()
        for node in nodes {node.stop()}
        engine?.stop();engine=nil;nodes.removeAll();files.removeAll();gains.removeAll();effects.removeAll();chains.removeAll();clipUnits.removeAll();envelopes.removeAll();baseLevels.removeAll();trackSettings.removeAll();duckMultipliers.removeAll();activeTrackIndices.removeAll();trackCount=0
    }
}
