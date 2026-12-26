import AVFoundation
import CoreAudio
import Cocoa

struct Device {
 let id:AudioDeviceID
 let uid:String
 let name:String
 let input:Bool
 let output:Bool
 let external:Bool
}
func property<T>(_ id:AudioObjectID,_ key:AudioObjectPropertySelector,_ initial:T)->T {
 var addr=AudioObjectPropertyAddress(mSelector:key,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
 var val=initial,size=UInt32(MemoryLayout<T>.size)
 _ = withUnsafeMutablePointer(to:&val){AudioObjectGetPropertyData(id,&addr,0,nil,&size,$0)}
 return val
}
func devices()->[Device] {
 var prop=AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDevices,mScope:kAudioObjectPropertyScopeGlobal,mElement:0)
 var bytes:UInt32=0
 guard AudioObjectGetPropertyDataSize(1,&prop,0,nil,&bytes)==0 else{return []}
 var ids=[AudioDeviceID](repeating:0,count:Int(bytes)/4)
 guard AudioObjectGetPropertyData(1,&prop,0,nil,&bytes,&ids)==0 else{return []}
 return ids.compactMap{id in
   func has(_ scope:UInt32)->Bool{
     var a=AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyStreams,mScope:scope,mElement:0)
     var n:UInt32=0
     return AudioObjectGetPropertyDataSize(id,&a,0,nil,&n)==0 && n>0
   }
   let type=property(id,kAudioDevicePropertyTransportType,UInt32(0))
   let external = ![kAudioDeviceTransportTypeBuiltIn,kAudioDeviceTransportTypeVirtual,kAudioDeviceTransportTypeAggregate].contains(type)
   guard let uid=property(id,kAudioDevicePropertyDeviceUID,Optional<Unmanaged<CFString>>.none)?.takeRetainedValue(),
         let name=property(id,kAudioObjectPropertyName,Optional<Unmanaged<CFString>>.none)?.takeRetainedValue() else{return nil}
   return Device(id:id,uid:uid as String,name:name as String,input:has(kAudioObjectPropertyScopeInput),output:has(kAudioObjectPropertyScopeOutput),external:external)
 }
}
/// Capture display only. Audio is written to the original WAV by the tap.
final class RecordingMonitor {
 let lock=NSLock()
 private var frames:Int64=0
 private var rate:Double=44100
 private var peaks=[Float]()
 private var failure=false
 func feed(_ buffer:AVAudioPCMBuffer) {
  guard let channels=buffer.floatChannelData,buffer.frameLength>0 else{return}
  var peak:Float=0
  for c in 0..<min(2,Int(buffer.format.channelCount)) {
   for i in 0..<Int(buffer.frameLength){peak=max(peak,abs(channels[c][i]))}
  }
  lock.lock();rate=buffer.format.sampleRate;frames+=Int64(buffer.frameLength);peaks.append(min(1,peak));if peaks.count>2048{peaks.removeFirst(peaks.count-2048)};lock.unlock()
 }
 func fail(){lock.lock();failure=true;lock.unlock()}
 func drain()->(Double,[Float],Bool) {
  lock.lock();defer{lock.unlock()}
  let values=peaks;peaks.removeAll(keepingCapacity:true)
  return (Double(frames)/max(1,rate),values,failure)
 }
}
class Routing {
 var player:AVAudioPlayer?
 var capture:AVAudioEngine?
 var recording:URL?
 var captureMonitor:RecordingMonitor?
 var input="",outputUID="",auto=true
 var last=[Device](),preferred="",active="",signature=""
 func selectOutput(_ all:[Device],system:UInt32)->Device? {
   let outs=all.filter{$0.output}
   let fallback=outs.first{$0.id==system}
   let added=outs.filter{d in d.external && !last.contains{$0.uid==d.uid && $0.output}}
   if !last.isEmpty,let d=added.last {preferred=d.uid}
   last=all
   let external=outs.filter{$0.external}
   let chosen=auto ? (external.first{$0.uid==preferred} ?? external.first{$0.id==system} ?? external.first ?? fallback) : (outs.first{$0.uid==outputUID} ?? fallback)
   return chosen
 }
 func refresh(_ force:Bool=false){
   let all=devices()
   let chosen=selectOutput(all,system:property(1,kAudioHardwarePropertyDefaultOutputDevice,UInt32(0)))
   let uid=chosen?.uid ?? ""
   if uid != active {
     active=uid
     if bridge.live.active {bridge.live.stop();bridge.send(["routeChanged"])}
     if let p=player {
       let playing=p.isPlaying,at=p.currentTime
       p.pause();p.currentDevice=uid.isEmpty ? nil : uid;p.currentTime=at
       if playing {p.play()}
     }
   }
   let key=all.map{$0.uid+$0.name+String($0.output)+String($0.input)}.joined()+uid
   if force || key != signature {
     signature=key
     let defaultIn=property(1,kAudioHardwarePropertyDefaultInputDevice,UInt32(0))
     let activeIn=input.isEmpty ? all.first(where:{$0.id==defaultIn && $0.input}):all.first(where:{$0.uid==input && $0.input})
     bridge.send(["devices",all.map{[$0.uid,$0.name,$0.input,$0.output] as [Any]},chosen?.name ?? "Нет выхода",activeIn?.name ?? "Нет входа"])
   }
 }
 func begin() throws {
   let engine=AVAudioEngine(),node=engine.inputNode
   if !input.isEmpty {
     guard var id=devices().first(where:{$0.uid==input && $0.input})?.id,let unit=node.audioUnit,
       AudioUnitSetProperty(unit,kAudioOutputUnitProperty_CurrentDevice,kAudioUnitScope_Global,0,&id,4)==0 else{throw NSError(domain:"SinVox",code:1,userInfo:[NSLocalizedDescriptionKey:"Выбранный вход недоступен"])}
   }
   let fmt=node.outputFormat(forBus:0)
   guard fmt.channelCount>0 && fmt.sampleRate>0 else {throw CocoaError(.fileReadUnknown)}
   let url=output.appendingPathComponent("Запись-"+UUID().uuidString+".wav")
   let file=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:fmt.sampleRate,AVNumberOfChannelsKey:fmt.channelCount,AVLinearPCMBitDepthKey:16])
   let monitor=RecordingMonitor()
   node.installTap(onBus:0,bufferSize:2048,format:fmt){buf,_ in
     do{try file.write(from:buf);monitor.feed(buf)}catch{monitor.fail()}
   }
   do{try engine.start()}catch{node.removeTap(onBus:0);throw error}
   capture=engine;recording=url;captureMonitor=monitor
 }
 func finish()->URL? {
   capture?.stop();capture?.inputNode.removeTap(onBus:0);capture=nil
   defer {recording=nil;captureMonitor=nil}
   return recording
 }
}
