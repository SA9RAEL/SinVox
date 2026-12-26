import Foundation
import AVFoundation
@main struct StudioDSPTest {
 static func main() throws {
  for sr in [24000.0,44100.0,48000.0] {
    var meter=LoudnessMeter(sampleRate:sr)
    for i in 0..<Int(sr*2){meter.push(sin(2*Double.pi*997*Double(i)/sr),0)}
    let loudness=meter.integrated ?? -100
    print("997 Hz reference at \(Int(sr)) Hz: \(loudness) LUFS")
    if abs(loudness+3.01)>0.25 {throw NSError(domain:"LUFS reference",code:1)}
    var silence=LoudnessMeter(sampleRate:sr)
    for _ in 0..<Int(sr){silence.push(0,0)}
    if silence.integrated != nil {throw NSError(domain:"LUFS silence",code:2)}
  }
  let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-dsp-"+UUID().uuidString)
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
  let sr=44100.0,fmt=AVAudioFormat(standardFormatWithSampleRate:sr,channels:1)!
  func fixture(_ name:String,_ frequency:Double,_ length:Double,_ amplitude:Double)throws->URL{
   let url=root.appendingPathComponent(name+".wav"),n=AVAudioFrameCount(sr*length),b=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:n)!
   b.frameLength=n
   for j in 0..<Int(n){b.floatChannelData![0][j]=Float(amplitude*sin(2*Double.pi*frequency*Double(j)/sr))}
   let file=try AVAudioFile(forWriting:url,settings:fmt.settings);try file.write(from:b);return url
  }
  let voice=try fixture("voice",997,1,0.2)
  let bed=try fixture("bed",223,2,0.12)
  let high=try fixture("high",8500,1,0.2)
  func amplitude(_ url:URL,_ hz:Double,_ a:Double,_ b:Double)throws->Double{
   let file=try AVAudioFile(forReading:url);file.framePosition=AVAudioFramePosition(a*sr)
   let n=AVAudioFrameCount((b-a)*sr),buf=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:n)!
   try file.read(into:buf,frameCount:n);let data=buf.floatChannelData![0]
   var x=0.0,y=0.0
   for j in 0..<Int(buf.frameLength){let theta=2*Double.pi*hz*Double(j)/sr,v=Double(data[j]);x+=v*cos(theta);y+=v*sin(theta)}
   return 2*sqrt(x*x+y*y)/Double(max(1,buf.frameLength))
  }
  func render(_ name:String,_ tracks:[PreviewPlan.Track])throws->URL{
   let target=root.appendingPathComponent(name+".wav")
   _=try LivePlayback().render(.init(position:0,tracks:tracks),end:2,sampleRate:sr,target:target,resolve:{ id in id=="voice" ? voice:id=="bed" ? bed:high },cancel:{false})
   return target
  }
  let c=PreviewPlan.Clip(id:"voice",at:0.25,start:0,length:1),d=PreviewPlan.Clip(id:"bed",at:0,start:0,length:2)
  var duck=StudioFX();duck.duck=true;duck.duckDb = -18;duck.duckThreshold = -40
  let mix=try render("duck",[.init(gain:1,eq:[0,0,0],rate:1,clips:[c]),.init(gain:1,eq:[0,0,0],rate:1,clips:[d],fx:duck)])
  let ducked=try amplitude(mix,223,0.7,1.05),recovered=try amplitude(mix,223,1.7,1.95)
  print("Ducking bed levels: \(ducked), after voice: \(recovered)")
  guard ducked<recovered*0.6,recovered>0.035 else{throw NSError(domain:"Ducking",code:3)}
  let h=PreviewPlan.Clip(id:"high",at:0,start:0,length:1)
  let dry=try render("high-dry",[.init(gain:1,eq:[0,0,0],rate:1,clips:[h])])
  var deess=StudioFX();deess.deesser=true;deess.deessFrequency=6000;deess.deessThreshold = -42
  let wet=try render("high-wet",[.init(gain:1,eq:[0,0,0],rate:1,clips:[h],fx:deess)])
  let a=try amplitude(dry,8500,0.3,0.8),b=try amplitude(wet,8500,0.3,0.8)
  print("De-esser high band: dry \(a), processed \(b)")
  guard b<a*0.85,a>0.025 else{throw NSError(domain:"De-esser",code:4)}
  print("LUFS reference, gated silence, actual ducking and de-esser passed.")
 }
}
