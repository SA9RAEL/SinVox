import Foundation
import AVFoundation
@main struct WaveformTest {
 static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-wave-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
  let url=root.appendingPathComponent("minute.wav"),fmt=AVAudioFormat(standardFormatWithSampleRate:24000,channels:2)!
  let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:24000)!;buf.frameLength=24000
  do{let file=try AVAudioFile(forWriting:url,settings:fmt.settings)
   for second in 0..<60 {
    for j in 0..<24000 {
      let signal=second>=30&&second<31 ? Float(0.4*sin(2*Double.pi*437*Double(j)/24000)):0
      buf.floatChannelData![0][j]=signal;buf.floatChannelData![1][j]=signal
    }
    try file.write(from:buf)
   }
  }
  let summary=try Waveform.inspect(url),detail=try Waveform.inspect(url,start:30,end:31,bins:2048),quiet=try Waveform.inspect(url,start:10,end:11,bins:512)
  let bytes=try JSONEncoder().encode(summary).count,raw=try url.resourceValues(forKeys:[.fileSizeKey]).fileSize!
  guard summary.duration==60,summary.peaks.count==2,summary.peaks[0].count==4096,bytes<raw/100,
        detail.peaks[0].max()!>0.39,quiet.peaks[0].max()==0 else{throw NSError(domain:"WaveformTest",code:1)}
  print("60-second stereo asset: waveform JSON \(bytes) bytes vs PCM \(raw) bytes; detail range verified.")
 }
}
