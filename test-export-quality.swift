import Foundation
import AVFoundation
@main struct ExportQualityTest {
 static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-export-quality-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer{try? FileManager.default.removeItem(at:root)}
  let source=root.appendingPathComponent("fixture.wav"),sr=24000.0
  let fmt=AVAudioFormat(standardFormatWithSampleRate:sr,channels:1)!,buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:24000)!
  do {
   let file=try AVAudioFile(forWriting:source,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:sr,AVNumberOfChannelsKey:1,AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false],commonFormat:.pcmFormatFloat32,interleaved:false)
   buf.frameLength=24000
   for second in 0..<30{let freq=Double(second<5 ? 220:second<25 ? 440:660);for i in 0..<24000{buf.floatChannelData![0][i]=Float(0.12*sin(2*Double.pi*freq*Double(i)/sr))};try file.write(from:buf)}
  }
  let track=PreviewPlan.Track(gain:1,eq:[0,0,0],rate:1,clips:[.init(id:"fixture",at:0,start:0,length:30)])
  let loop=root.appendingPathComponent("loop.wav"),project=root.appendingPathComponent("project.wav")
  let plan=PreviewPlan(position:5,tracks:[track]),full=PreviewPlan(position:0,tracks:[track])
  var values=[Double]()
  let result=try LivePlayback().render(plan,end:25,sampleRate:48000,target:loop,resolve:{_ in source},cancel:{false},bitDepth:24,channels:1,progress:{values.append($0)})
  let file=try AVAudioFile(forReading:loop)
  precondition(result.frames==960000 && file.length==960000 && file.fileFormat.channelCount==1 && file.fileFormat.streamDescription.pointee.mBitsPerChannel==24)
  precondition(values.first==0 && values.last==1 && values.count>3)
  let result2=try LivePlayback().render(full,end:30,sampleRate:96000,target:project,resolve:{_ in source},cancel:{false},bitDepth:32,channels:2)
  let floating=try AVAudioFile(forReading:project)
  precondition(result2.frames==2880000 && floating.fileFormat.channelCount==2 && (floating.fileFormat.streamDescription.pointee.mFormatFlags & kAudioFormatFlagIsFloat) != 0)
  var cancel=false;let failed=root.appendingPathComponent("cancel.wav")
  do{_=try LivePlayback().render(full,end:30,sampleRate:48000,target:failed,resolve:{_ in source},cancel:{cancel},progress:{if $0>0.08{cancel=true}});fatalError("Cancel failed")}catch{}
  precondition(cancel && !FileManager.default.fileExists(atPath:failed.path))
  print("Export quality/range: 20s mono PCM24, 30s stereo float32 at 96k, progress and mid-render cancellation OK")
 }
}
