import Foundation
import AVFoundation
import AudioToolbox
@main struct AudioUnitTest {
 static func main(){
  let done=DispatchSemaphore(value:0)
  var failure:String?
  DispatchQueue.global(qos:.userInitiated).async {
   do {
    let root=FileManager.default.temporaryDirectory.appendingPathComponent("SinVox-au-"+UUID().uuidString)
    try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true);defer{try? FileManager.default.removeItem(at:root)}
    let options=AudioUnitCatalog.list()
    print("Installed effects: \(options.count), third-party registrations: \(options.filter{$0.manufacturer != kAudioUnitManufacturer_Apple}.count)")
    guard var choice=options.first(where:{$0.subtype==kAudioUnitSubType_LowPassFilter && $0.manufacturer==kAudioUnitManufacturer_Apple}) else{throw AudioUnitCatalog.fail("Apple LowPass unavailable")}
    let unit=try AudioUnitCatalog.instantiate(choice)
    var settings=AudioUnitCatalog.parameterInfo(unit)
    guard let cutoff=settings.firstIndex(where:{$0.address=="0"}) else {throw AudioUnitCatalog.fail("No cutoff parameter")}
    settings[cutoff].value=300;choice.parameters=settings
    var fx=StudioFX();fx.plugin=choice
    let clip=PreviewPlan.Clip(id:"fixture",at:0,start:0,length:1)
    let plan=PreviewPlan(position:0,tracks:[.init(gain:1,eq:[0,0,0],rate:1,clips:[clip],fx:fx)])
    do{_=try AudioUnitCatalog.prepare(plan,approved:[]);throw AudioUnitCatalog.fail("Unapproved plugin loaded")}catch{if error.localizedDescription=="Unapproved plugin loaded"{throw error}}
    let plugs=try AudioUnitCatalog.prepare(plan,approved:[choice.key])
    let source=root.appendingPathComponent("fixture.wav"),sr=44100.0,fmt=AVAudioFormat(standardFormatWithSampleRate:sr,channels:1)!
    let buffer=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:44100)!;buffer.frameLength=44100
    for i in 0..<44100 {buffer.floatChannelData![0][i]=Float(0.1*sin(2*Double.pi*4000*Double(i)/sr))}
    do{let f=try AVAudioFile(forWriting:source,settings:fmt.settings);try f.write(from:buffer)}
    let dry=try LivePlayback().render(.init(position:0,tracks:[.init(gain:1,eq:[0,0,0],rate:1,clips:[clip])]),end:1,sampleRate:sr,target:root.appendingPathComponent("dry.wav"),resolve:{_ in source},cancel:{false})
    let wet=try LivePlayback().render(plan,end:1,sampleRate:sr,target:root.appendingPathComponent("wet.wav"),resolve:{_ in source},cancel:{false},plugins:plugs)
    print("Apple AU LowPass RMS: dry \(dry.rms), wet \(wet.rms)")
    guard wet.rms<dry.rms*0.35,dry.rms>0.025 else{throw AudioUnitCatalog.fail("Filter did not attenuate high frequency")}
    print("Audio Unit catalog, approval guard, parameter control and native insert validated.")
   }catch{failure=error.localizedDescription}
   done.signal()
  }
  while done.wait(timeout:.now()) != .success {_=RunLoop.main.run(mode:.default,before:Date().addingTimeInterval(0.05))}
  if let failure=failure {print("ERROR "+failure);exit(1)}
 }
}
