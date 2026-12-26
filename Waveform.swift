import Foundation
import AVFoundation
import Accelerate

struct AssetWaveform:Codable {
    let duration:Double
    let sampleRate:Double
    let numberOfChannels:Int
    let start:Double
    let end:Double
    let peaks:[[Float]]
}
enum Waveform {
    /// Bounded-memory, local peak extraction. Decode only small frame blocks;
    /// WebKit receives amplitude summaries, not complete PCM for every asset.
    static func inspect(_ url:URL,start:Double=0,end:Double?=nil,bins requested:Int?=nil)throws->AssetWaveform{
        let file=try AVAudioFile(forReading:url),format=file.processingFormat
        let rate=format.sampleRate,total=file.length
        guard rate>0,total>0,format.channelCount>0 else{throw CocoaError(.fileReadCorruptFile)}
        let duration=Double(total)/rate
        let first=max(0,min(total-1,AVAudioFramePosition(max(0,start)*rate)))
        let last=max(first+1,min(total,AVAudioFramePosition(min(duration,end ?? duration)*rate)))
        let frames=last-first
        let desired=requested ?? (duration>1800 ? 16384:duration>300 ? 8192:4096)
        let bins=Int(min(frames,Int64(max(16,min(16384,desired)))))
        let channels=min(2,Int(format.channelCount))
        var peaks=Array(repeating:Array(repeating:Float(0),count:bins),count:channels)
        guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:4096) else{throw CocoaError(.fileReadUnknown)}
        file.framePosition=first
        var n:AVAudioFramePosition=0
        while n<frames {
            try file.read(into:buffer,frameCount:AVAudioFrameCount(min(4096,frames-n)))
            guard let data=buffer.floatChannelData,buffer.frameLength>0 else{break}
            // Process contiguous samples belonging to the same bin using SIMD,
            // avoiding one integer division and Swift array mutation per sample.
            let count=Int(buffer.frameLength)
            var j=0
            while j<count {
                let k=min(bins-1,Int((n+Int64(j))*Int64(bins)/frames))
                let next=(Int64(k+1)*frames+Int64(bins)-1)/Int64(bins)
                let limit=max(j+1,min(count,Int(next-n)))
                for ch in 0..<channels {
                    var magnitude:Float=0
                    vDSP_maxmgv(data[ch].advanced(by:j),1,&magnitude,vDSP_Length(limit-j))
                    if magnitude.isFinite {peaks[ch][k]=max(peaks[ch][k],magnitude)}
                    else {for x in j..<limit {let v=data[ch][x];if v.isFinite{peaks[ch][k]=max(peaks[ch][k],abs(v))}}}
                }
                j=limit
            }
            n+=Int64(buffer.frameLength)
        }
        return .init(duration:duration,sampleRate:rate,numberOfChannels:channels,start:Double(first)/rate,end:Double(last)/rate,peaks:peaks)
    }
}
