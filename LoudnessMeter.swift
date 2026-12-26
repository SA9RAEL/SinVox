import Foundation
import AVFoundation

/// Stereo sample-peak and integrated gated loudness based on ITU-R BS.1770.
/// Not a certified EBU meter. No true-peak oversampling is claimed.
/// Reference: https://www.itu.int/rec/R-REC-BS.1770
/// K-filter bilinear coefficient parameters validated against libebur128 (MIT).
struct LoudnessMeter {
    struct Biquad {
        let b0:Double,b1:Double,b2:Double,a1:Double,a2:Double
        var x1=0.0,x2=0.0,y1=0.0,y2=0.0
        mutating func process(_ x:Double)->Double {
            let y=b0*x+b1*x1+b2*x2-a1*y1-a2*y2
            x2=x1;x1=x;y2=y1;y1=y;return y
        }
    }
    var shelf:[Biquad]
    var highpass:[Biquad]
    let step:Int
    private var count=0,energy=0.0
    private var recent:[Double]=[]
    private var blocks:[Double]=[]
    private(set) var peak=0.0
    init(sampleRate:Double){
        let k=tan(Double.pi*1681.974450955533/sampleRate),q=0.7071752369554196
        let vh=pow(10.0,3.999843853973347/20),vb=pow(vh,0.4996667741545416)
        let d=1+k/q+k*k
        let s=Biquad(b0:(vh+vb*k/q+k*k)/d,b1:2*(k*k-vh)/d,b2:(vh-vb*k/q+k*k)/d,a1:2*(k*k-1)/d,a2:(1-k/q+k*k)/d)
        let h=tan(Double.pi*38.13547087602444/sampleRate),hq=0.5003270373238773,hd=1+h/hq+h*h
        let r=Biquad(b0:1,b1:-2,b2:1,a1:2*(h*h-1)/hd,a2:(1-h/hq+h*h)/hd)
        shelf=[s,s];highpass=[r,r];step=max(1,Int((sampleRate*0.1).rounded()))
    }
    mutating func push(_ left:Double,_ right:Double){
        peak=max(peak,abs(left),abs(right))
        let l=shelf[0].process(left),r=shelf[1].process(right)
        let l2=highpass[0].process(l),r2=highpass[1].process(r)
        energy+=l2*l2+r2*r2;count+=1
        if count==step {
            recent.append(energy/Double(step));if recent.count>4 {recent.removeFirst()}
            if recent.count==4 {blocks.append(recent.reduce(0,+)/4)}
            count=0;energy=0
        }
    }
    mutating func push(_ buffer:AVAudioPCMBuffer) {
        guard let channels=buffer.floatChannelData,buffer.format.channelCount>0 else{return}
        for i in 0..<Int(buffer.frameLength){push(Double(channels[0][i]),buffer.format.channelCount>1 ? Double(channels[1][i]):0)}
    }
    private func loudness(_ energy:Double)->Double {-0.691+10*log10(max(1e-30,energy))}
    var momentary:Double? {recent.count==4 ? loudness(recent.reduce(0,+)/4):nil}
    var integrated:Double? {
        let absolute=blocks.filter{loudness($0)>=(-70)}
        guard !absolute.isEmpty else{return nil}
        let threshold=loudness(absolute.reduce(0,+)/Double(absolute.count))-10
        let gated=absolute.filter{loudness($0)>=threshold}
        guard !gated.isEmpty else{return nil}
        return loudness(gated.reduce(0,+)/Double(gated.count))
    }
}
/// A short lock protects the audio tap's accumulated sample data. UI reads
/// snapshots at 10 Hz rather than sending messages from the callback.
final class MeterReader {
    private let lock=NSLock()
    private var meter:LoudnessMeter
    init(sampleRate:Double){meter=LoudnessMeter(sampleRate:sampleRate)}
    func feed(_ buffer:AVAudioPCMBuffer){lock.lock();meter.push(buffer);lock.unlock()}
    func snapshot()->(peak:Double,momentary:Double?,integrated:Double?){
        lock.lock();let copy=meter;lock.unlock();return (copy.peak,copy.momentary,copy.integrated)
    }
}
final class VoiceLevel {
    private let lock=NSLock()
    private var value=0.0
    func feed(_ buffer:AVAudioPCMBuffer){
        guard let samples=buffer.floatChannelData,buffer.frameLength>0 else{return}
        let n=Int(buffer.frameLength),channels=Int(buffer.format.channelCount)
        var sum=0.0
        for ch in 0..<channels{for i in 0..<n{let x=Double(samples[ch][i]);sum+=x*x}}
        let rms=sqrt(sum/Double(n*channels));lock.lock();value=rms;lock.unlock()
    }
    func read()->Double{lock.lock();defer{lock.unlock()};return value}
}
