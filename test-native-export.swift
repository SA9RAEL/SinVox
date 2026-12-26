import Foundation
import AVFoundation
@main struct NativeExportTest {
 static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-native-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer{try? FileManager.default.removeItem(at:root)}
  let source=root.appendingPathComponent("fixture.wav"),sr=44100.0
  let format=AVAudioFormat(standardFormatWithSampleRate:sr,channels:1)!,buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:44100)!
  buffer.frameLength=44100
  for i in 0..<44100 {buffer.floatChannelData![0][i]=Float(0.12*sin(2*Double.pi*437*Double(i)/sr))}
  do {let f=try AVAudioFile(forWriting:source,settings:format.settings);try f.write(from:buffer)}
  func render(_ fx:StudioFX?=nil,_ gain:Double=0,_ rate:Double=1,_ at:Double=0.25,_ fade:Double=0.1,_ end:Double=1.5,_ eq:[Double]=[0,0,0],_ trackGain:Double=1)throws->(URL,LivePlayback.RenderStats){
    let target=root.appendingPathComponent(UUID().uuidString+".wav"),clip=PreviewPlan.Clip(id:"fixture",at:at,start:0,length:0.8,fadeIn:fade,fadeOut:fade,gainDb:gain)
    let plan=PreviewPlan(position:0,tracks:[.init(gain:trackGain,eq:eq,rate:rate,clips:[clip],fx:fx)])
    let stats=try LivePlayback().render(plan,end:end,sampleRate:sr,target:target,resolve:{_ in source},cancel:{false})
    return(target,stats)
  }
  func rms(_ url:URL,_ start:Double,_ end:Double)throws->Double{
   let f=try AVAudioFile(forReading:url);f.framePosition=AVAudioFramePosition(start*sr)
   let count=AVAudioFrameCount((end-start)*sr),b=AVAudioPCMBuffer(pcmFormat:f.processingFormat,frameCapacity:count)!
   try f.read(into:b,frameCount:count)
   let a=b.floatChannelData![0];return sqrt((0..<Int(b.frameLength)).reduce(0.0){$0+Double(a[$1]*a[$1])}/Double(max(1,b.frameLength)))
  }
  let (normal,stats)=try render()
  precondition(stats.frames==66150 && stats.peak>0.03)
  let early=try rms(normal,0,0.18),sustain=try rms(normal,0.48,0.68),ramp=try rms(normal,0.25,0.29)
  print("Timing fixture: early RMS \(early), sustain \(sustain), attack \(ramp)")
  guard early<0.002,sustain>0.025,ramp<sustain*0.8 else{throw NSError(domain:"NativeExportTest",code:1)}
  let (quiet,_)=try render(nil,-6)
  let ratio=try rms(quiet,0.48,0.68)/sustain
  guard ratio>0.45 && ratio<0.56 else{throw NSError(domain:"NativeExportTest",code:2)}
  let (clipPlus,_)=try render(nil,6)
  let (faderPlus,_)=try render(nil,0,1,0.25,0.1,1.5,[0,0,0],pow(10,6.0/20))
  let (bothPlus,_)=try render(nil,6,1,0.25,0.1,1.5,[0,0,0],pow(10,6.0/20))
  let clipRatio=try rms(clipPlus,0.48,0.68)/sustain,faderRatio=try rms(faderPlus,0.48,0.68)/sustain,bothRatio=try rms(bothPlus,0.48,0.68)/sustain
  print("Actual +6 dB clip/fader/both: \(clipRatio), \(faderRatio), \(bothRatio)")
  guard abs(clipRatio-1.995)<0.05,abs(faderRatio-1.995)<0.05,abs(bothRatio-3.981)<0.12 else{throw NSError(domain:"NativeExportGain",code:6)}
  var nearEQ=StudioFX();nearEQ.frequency=[180,437,6500]
  let (notched,_)=try render(nearEQ,0,1,0.25,0.1,1.5,[0,-12,0])
  let nearRatio=try rms(notched,0.48,0.68)/sustain
  var farEQ=nearEQ;farEQ.frequency[1]=3000
  let (moved,_)=try render(farEQ,0,1,0.25,0.1,1.5,[0,-12,0])
  let farRatio=try rms(moved,0.48,0.68)/sustain
  print("Real EQ mid -12 dB: 437 Hz ratio \(nearRatio), 3 kHz ratio \(farRatio)")
  guard nearRatio<0.4,farRatio>0.8 else{throw NSError(domain:"NativeExportEQ",code:5)}
  var fx=StudioFX();fx.delay=true;fx.delayMix=100;fx.delayTime=0.2;fx.delayFeedback=50;fx.reverb=false;fx.compressor=true;fx.limiter=true;fx.noiseGate=true;fx.deesser=true
  let (wet,wetStats)=try render(fx,0,1,0.25,0,2)
  let tail=try rms(wet,1.1,1.35)
  guard wetStats.peak>0.005,tail>0.001 else{throw NSError(domain:"NativeExportTest",code:3)}
  let (faster,_)=try render(nil,0,1.2,0.25,0,1.5)
  let fastTail=try rms(faster,1.05,1.25)
  guard fastTail<0.005 else{throw NSError(domain:"NativeExportTest",code:4)}
  let canceled=root.appendingPathComponent("cancel.wav")
  let plan=PreviewPlan(position:0,tracks:[.init(gain:1,eq:[0,0,0],rate:1,clips:[.init(id:"fixture",at:0,start:0,length:0.5)])])
  do { _=try LivePlayback().render(plan,end:1,sampleRate:sr,target:canceled,resolve:{_ in source},cancel:{true});fatalError("Cancellation failed")}catch{}
  guard !FileManager.default.fileExists(atPath:canceled.path) else{throw NSError(domain:"NativeExportTest",code:5)}
  print("Native offline export: scheduled offset, fade, -6 dB, Audio Unit effect tail, speed and cancellation passed.")
 }
}
