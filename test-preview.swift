import Foundation
import AVFoundation
@main struct PreviewTest {
 static func main() throws {
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-preview-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  defer {try? FileManager.default.removeItem(at:root)}
  let url=root.appendingPathComponent("silence.wav")
  let fmt=AVAudioFormat(standardFormatWithSampleRate:44100,channels:1)!
  let buffer=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:44100)!
  buffer.frameLength=44100
  for i in 0..<44100 {buffer.floatChannelData![0][i]=0}
  do {let f=try AVAudioFile(forWriting:url,settings:fmt.settings);try f.write(from:buffer)}
  let player=LivePlayback()
  let clip=PreviewPlan.Clip(id:"test",at:0,start:0,length:0.5,fadeIn:0.2,fadeOut:0.2,gainDb:-6)
  precondition(abs(LivePlayback.factor(clip,0.1)-0.5)<0.001 && abs(LivePlayback.factor(clip,0.4)-0.5)<0.001)
  var fx=StudioFX();fx.compressor=true;fx.limiter=true;fx.delay=true;fx.reverb=true;fx.noiseGate=true;fx.deesser=true
  let tracks=[PreviewPlan.Track(gain:0,eq:[0,0,0],rate:1,clips:[clip],fx:fx),
              PreviewPlan.Track(gain:0,eq:[0,0,0],rate:1.2,clips:[.init(id:"test",at:0.15,start:0.1,length:0.4)]),
              PreviewPlan.Track(gain:0,eq:[0,0,0],rate:1,clips:[])]
  let plan=PreviewPlan(position:0.1,tracks:tracks)
  _=try player.start(plan,device:nil){_ in url}
  precondition(player.active)
  try player.update(tracks.map{_ in PreviewLevels(gain:0,eq:[2,-2,0],fx:fx)})
  Thread.sleep(forTimeInterval:0.15)
  player.stop()
  precondition(!player.active)
  print("Native realtime multiclip start, speed, gain/EQ and stop passed (silent fixture).")
 }
}
