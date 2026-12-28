import Cocoa
import WebKit
import AVFoundation
import UniformTypeIdentifiers
import Speech
let runtime=RuntimePaths.discover()
let root=runtime.data
let res = Bundle.main.resourceURL!
let output = root.appendingPathComponent("output")
try? FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
// One writer per library, even when launched directly or with open -n.
let lockURL = root.appendingPathComponent(".sinvox.lock")
let instanceFD = open(lockURL.path,O_RDWR | O_CREAT | O_CLOEXEC,0o600)
guard instanceFD >= 0 else {exit(1)}
if flock(instanceFD, LOCK_EX | LOCK_NB) != 0 {
    if let value=try? String(contentsOf:lockURL,encoding:.utf8),let pid=Int32(value),
       let owner=NSRunningApplication(processIdentifier:pid),
       owner.bundleIdentifier==Bundle.main.bundleIdentifier {
        owner.activate(options:[.activateAllWindows])
    }
    exit(0)
}
ftruncate(instanceFD,0)
_ = String(getpid()).withCString {write(instanceFD,$0,strlen($0))}
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1260,height:790),styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
window.titleVisibility = .hidden
window.titlebarAppearsTransparent = true
window.appearance = NSAppearance(named:.darkAqua)
window.minSize = NSSize(width:960,height:640)
window.center()
let config = WKWebViewConfiguration()
config.mediaTypesRequiringUserActionForPlayback = []
final class StudioWebView:WKWebView {
 private var lastHover=0.0
 private func urls(_ sender:NSDraggingInfo)->[URL]{
   (sender.draggingPasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []).filter{url in
     url.isFileURL && (isVideo(url) || (UTType(filenameExtension:url.pathExtension)?.conforms(to:.audio) ?? false))
   }
 }
 private func isVideo(_ url:URL)->Bool{["mp4","mov"].contains(url.pathExtension.lowercased())}
 private func point(_ sender:NSDraggingInfo)->NSPoint{
   let p=convert(sender.draggingLocation,from:nil)
   return NSPoint(x:p.x,y:isFlipped ? p.y : bounds.height-p.y)
 }
 private func hover(_ sender:NSDraggingInfo)->NSDragOperation{
   let files=urls(sender);guard !files.isEmpty else{return []}
   let now=ProcessInfo.processInfo.systemUptime
   if now-lastHover>0.045 {lastHover=now;let p=point(sender),fn=files.contains(where:isVideo) ? "nativeVideoDropTarget":"nativeDropTarget";evaluateJavaScript("\(fn)(\(p.x),\(p.y),true)")}
   return .copy
 }
 override func draggingEntered(_ sender:NSDraggingInfo)->NSDragOperation{hover(sender)}
 override func draggingUpdated(_ sender:NSDraggingInfo)->NSDragOperation{hover(sender)}
 override func draggingExited(_ sender:NSDraggingInfo?){evaluateJavaScript("clearNativeDrop()")}
 override func prepareForDragOperation(_ sender:NSDraggingInfo)->Bool{!urls(sender).isEmpty}
 override func performDragOperation(_ sender:NSDraggingInfo)->Bool{
   let files=urls(sender),p=point(sender);guard !files.isEmpty else{return false}
   if let source=files.first(where:isVideo){
     evaluateJavaScript("nativeVideoDropTarget(\(p.x),\(p.y),false)"){value,_ in
       guard let token=value as? String,!token.isEmpty else{return}
       bridge.importVideoFile(source,token:token)
     }
   }else{
     evaluateJavaScript("nativeDropTarget(\(p.x),\(p.y),false)"){value,_ in
       guard let target=value as? [NSNumber],target.count==4 else{return}
       bridge.importDropped(files,track:target[0].intValue,at:target[1].doubleValue,speed:target[2].doubleValue,project:target[3].intValue)
     }
   }
   return true
 }
}
let web = StudioWebView(frame:window.contentView!.bounds,configuration:config)
web.registerForDraggedTypes([.fileURL])
web.autoresizingMask = [.width,.height]
final class RenderCancellation {
 let lock=NSLock();private var value=false
 func cancel(){lock.lock();value=true;lock.unlock()}
 func isCancelled()->Bool{lock.lock();defer{lock.unlock()};return value}
}
class Bridge:NSObject, WKScriptMessageHandler, NSApplicationDelegate {
 let routing=Routing()
 let worker=RenderWorker(root:root,runtime:runtime)
 let live=LivePlayback()
 let video=VideoPreview()
 var videoImporting=false
 var loopRender:RenderCancellation?
 var exportRender:RenderCancellation?
 var lastExportURL:URL?
 var cleaning=false
 var splitting=false
 var approvedAU=Set<String>()
 var spectrumTrack = -1
 var previewRequest:String?
 var previewFile:URL?
 let renderingQueue=DispatchQueue(label:"com.sinvox.render",qos:.userInitiated)
 let waveformQueue=DispatchQueue(label:"com.sinvox.waveforms",qos:.utility)
 let dropImportQueue=DispatchQueue(label:"com.sinvox.drop-import",qos:.userInitiated)
 let transcriptionQueue=DispatchQueue(label:"com.sinvox.transcription",qos:.userInitiated)
 func stopPreview(){
   video.stop();previewRequest=nil;loopRender?.cancel();loopRender=nil;live.stop();routing.player?.stop();routing.player=nil
   if let url=previewFile {try? FileManager.default.removeItem(at:url);previewFile=nil}
 }
 var consentedProfiles=Set<String>()
 var languageEN=false
 func localized(_ ru:String)->String {
   guard languageEN else{return ru}
   let translations:[String:String]=["Правка":"Edit","Проект":"Project","Закрыть":"Quit","Отменить":"Undo","Вырезать":"Cut","Копировать":"Copy","Вставить":"Paste","Выделить всё":"Select All","Настройки…":"Settings…","Новый проект…":"New Project…","Сохранить":"Save","Подключить Audio Unit?":"Connect Audio Unit?","Подключить":"Connect","Отмена":"Cancel","Разрешение на использование голоса":"Voice Consent","Подтверждаю":"I Confirm","Проверить и восстановить Qwen3-TTS?":"Check and Repair Qwen3-TTS?","Восстановить":"Repair"]
   return translations[ru] ?? ru
 }
 func updateMenuLanguage(){
   let dictionary:[String:String]=["Правка":"Edit","Проект":"Project","Закрыть":"Quit","Отменить":"Undo","Вырезать":"Cut","Копировать":"Copy","Вставить":"Paste","Выделить всё":"Select All","Настройки…":"Settings…","Новый проект…":"New Project…","Сохранить":"Save","Импорт аудио…":"Import Audio…","Экспорт…":"Export…"]
   let reverse=Dictionary(uniqueKeysWithValues:dictionary.map{($0.value,$0.key)})
   func update(_ menu:NSMenu){for item in menu.items {let original=reverse[item.title] ?? item.title;item.title=languageEN ? dictionary[original] ?? original:original;if let submenu=item.submenu {update(submenu)}}}
   if let main=app.mainMenu{update(main)}
 }
 var batchActive=false
 var modelDownloading=false
 var modelProgressTimer:Timer?
 func modelDownloadBytes(_ engine:String)->Int {
   let dir=modelDirectory(engine), fm=FileManager.default
   let finalPaths=["model.safetensors","speech_tokenizer/model.safetensors"]
   let finished=finalPaths.reduce(0){$0+((try? dir.appendingPathComponent($1).resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)}
   let cache=dir.appendingPathComponent(".cache/huggingface/download")
   var partial=0
   if let files=fm.enumerator(at:cache,includingPropertiesForKeys:[.fileSizeKey,.isRegularFileKey],options:[]) {
     for case let u as URL in files where u.pathExtension=="incomplete" {
       partial += (try? u.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0
     }
   }
   return min(2331531515,finished+partial)
 }
 func endModelDownload(){
   modelProgressTimer?.invalidate();modelProgressTimer=nil;modelDownloading=false;reportModel()
 }

 var recordingMode:String?
 var recordingPending=false
 var recordingTimer:Timer?
 var recordingFinishBusy=false
 var recordingTrack=0
 var recordingAt=0.0
 var speechTask:SFSpeechRecognitionTask?
 var speechRecognizer:SFSpeechRecognizer?
 var speechRequest:String?
 var voiceEngine="qwen-large"
 func modelDirectory(_ engine:String)->URL {root.appendingPathComponent(engine=="chatterbox" ? "models/chatterbox-v3":engine=="qwen-large" ? "models/qwen-1.7b-4bit":"model")}
 func reportModel(){
   let directory=modelDirectory(voiceEngine)
   let files=voiceEngine=="chatterbox" ? ["model.safetensors","config.json","Cangjie5_TC.json","tokenizer.json"]:["model.safetensors","speech_tokenizer/model.safetensors","config.json","tokenizer_config.json","merges.txt","vocab.json","speech_tokenizer/config.json","generation_config.json"]
   var sizes=files.map{(try? directory.appendingPathComponent($0).resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0}
   if voiceEngine=="chatterbox" {
     let s3=root.appendingPathComponent("models/hf-cache/hub/models--mlx-community--S3TokenizerV2/snapshots/e0c9886f0e1c35ae85b1f27277416fb19fc72bec/model.safetensors")
     sizes.append((try? s3.resourceValues(forKeys:[.fileSizeKey]).fileSize) ?? 0)
   }
   let ready=sizes.allSatisfy{$0>0}
   send(["modelStatus",ready,sizes.reduce(0,+),voiceEngine=="chatterbox" ? "multilingual v3":"base",modelDownloading,worker.warm,voiceEngine])
 }
 func localTranscript(profile:String,locale:String,token:String,engine:String="whisper",provider:String=""){
   localFileTranscript(ref(profile),locale:locale,token:token,engine:engine,provider:provider)
 }
 func localFileTranscript(_ source:URL,locale:String,token:String,engine:String="whisper",provider:String="",subtitles:Bool=false,temporary:Bool=false){
   let event=subtitles ? "videoTranscriptError":"transcriptError"
   let model=root.appendingPathComponent("models/whisper-base")
   let hasWhisper=FileManager.default.fileExists(atPath:model.appendingPathComponent("weights.npz").path) || FileManager.default.fileExists(atPath:model.appendingPathComponent("model.safetensors").path)
   guard hasWhisper || engine=="external" else{recognizeLocalFile(source,locale:locale,token:token,subtitles:subtitles,temporary:temporary);return}
   guard speechTask==nil,speechRequest==nil,!worker.isBusy else{if temporary{try? FileManager.default.removeItem(at:source)};send([event,token,"Дождитесь завершения текущей обработки."]);return}
   guard ["ru-RU","en-US","vi-VN"].contains(locale),FileManager.default.fileExists(atPath:source.path) else{if temporary{try? FileManager.default.removeItem(at:source)};send([event,token,"Аудиофайл или язык недоступны."]);return}
   _=worker.unloadIfIdle();speechRequest=token
   let dest=output.appendingPathComponent(".transcript-"+UUID().uuidString+".json")
   transcriptionQueue.async {
     defer{try? FileManager.default.removeItem(at:dest)}
     do{
       let task=Process();runtime.process(task,script:"transcribe_local.py",args:[source.path,model.path,locale=="ru-RU" ? "ru":locale=="vi-VN" ? "vi":"en",dest.path,engine,provider,subtitles ? "cues":"text"])
       task.standardOutput=FileHandle.nullDevice;task.standardError=FileHandle.nullDevice
       try task.run();task.waitUntilExit()
       guard task.terminationStatus==0,let result=try JSONSerialization.jsonObject(with:Data(contentsOf:dest)) as? [String:Any] else{throw NSError(domain:"SinVox.ASR",code:1,userInfo:[NSLocalizedDescriptionKey:"Речь распознана ненадёжно."])}
       let used=result["engine"] as? String == "external" ? "TinyASR":"Whisper"
       if subtitles {
         guard let cues=result["cues"] as? [[String:Any]],!cues.isEmpty,let data=try? JSONSerialization.data(withJSONObject:cues),let json=String(data:data,encoding:.utf8) else{throw NSError(domain:"SinVox.ASR",code:2,userInfo:[NSLocalizedDescriptionKey:"Не найдены субтитры."])}
         DispatchQueue.main.async{if temporary{try? FileManager.default.removeItem(at:source)};guard self.speechRequest==token else{return};self.speechRequest=nil;self.send(["videoTranscriptDone",token,json,used])}
       }else{
         guard let text=result["text"] as? String,!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else{throw NSError(domain:"SinVox.ASR",code:3,userInfo:[NSLocalizedDescriptionKey:"Речь распознана ненадёжно. Прослушайте запись и введите точный текст вручную."])}
         DispatchQueue.main.async{if temporary{try? FileManager.default.removeItem(at:source)};guard self.speechRequest==token else{return};self.speechRequest=nil;self.send(["transcriptDone",token,text.trimmingCharacters(in:.whitespacesAndNewlines),used])}
       }
     }catch{DispatchQueue.main.async{
       guard self.speechRequest==token else{if temporary{try? FileManager.default.removeItem(at:source)};return}
       self.speechRequest=nil
       // Preserve the native Apple Speech fallback if external/Whisper is unavailable for subtitles or lacks local weights.
       if subtitles || !hasWhisper {self.recognizeLocalFile(source,locale:locale,token:token,subtitles:subtitles,temporary:temporary)}
       else {if temporary{try? FileManager.default.removeItem(at:source)};self.send([event,token,error.localizedDescription])}
     }}
   }
 }
 func recognizeLocalFile(_ url:URL,locale:String,token:String,subtitles:Bool=false,temporary:Bool=false){
   let event=subtitles ? "videoTranscriptError":"transcriptError"
   func cleanup(){if temporary{try? FileManager.default.removeItem(at:url)}}
   guard speechTask==nil,speechRequest==nil else {cleanup();send([event,token,"Расшифровка уже выполняется."]);return}
   guard ["ru-RU","en-US","vi-VN"].contains(locale),let recognizer=SFSpeechRecognizer(locale:Locale(identifier:locale)),recognizer.supportsOnDeviceRecognition else{
     cleanup();send([event,token,"Локальное распознавание этого языка недоступно. Облачная отправка не используется."]);return
   }
   guard FileManager.default.fileExists(atPath:url.path) else {cleanup();send([event,token,"Аудиофайл не найден."]);return}
   speechRecognizer=recognizer;speechRequest=token
   SFSpeechRecognizer.requestAuthorization {status in
     DispatchQueue.main.async {
       guard self.speechRequest==token else{return}
       guard status == .authorized else {self.speechRequest=nil;self.speechRecognizer=nil;cleanup();self.send([event,token,"Разрешите локальное распознавание речи в настройках macOS."]);return}
       let request=SFSpeechURLRecognitionRequest(url:url)
       request.requiresOnDeviceRecognition=true;request.shouldReportPartialResults=false
       guard recognizer.supportsOnDeviceRecognition else{self.speechRequest=nil;self.speechRecognizer=nil;cleanup();self.send([event,token,"Локальная модель недоступна."]);return}
       self.speechTask=recognizer.recognitionTask(with:request){result,error in
         DispatchQueue.main.async {
           guard self.speechRequest==token else{return}
           if let result=result,result.isFinal {
             self.speechTask=nil;self.speechRecognizer=nil;self.speechRequest=nil
             cleanup()
             if subtitles {
               var cues=[StudioSubtitle](),start=0.0,end=0.0,words=[String]()
               for part in result.bestTranscription.segments {
                 let at=max(0,part.timestamp),to=at+max(0.05,part.duration)
                 if !words.isEmpty && (words.count>=10 || to-start>5.5 || at-end>1.0) {
                   cues.append(.init(start:start,end:max(start+0.1,end),text:words.joined(separator:" ")));words=[]
                 }
                 if words.isEmpty{start=at};end=to;words.append(part.substring)
               }
               if !words.isEmpty {cues.append(.init(start:start,end:max(start+0.1,end),text:words.joined(separator:" ")))}
               if let data=try? JSONEncoder().encode(cues){self.send(["videoTranscriptDone",token,String(data:data,encoding:.utf8)!,"Apple Speech"])}
             }else{self.send(["transcriptDone",token,result.bestTranscription.formattedString,"Apple Speech"])}
           }else if let error=error {
             self.speechTask=nil;self.speechRecognizer=nil;self.speechRequest=nil
             cleanup();self.send([event,token,error.localizedDescription])
           }
         }
       }
     }
   }
 }
 struct SpeechJob:Decodable {let text:String;let profile:String;let transcript:String;let language:String;let temperature:Double;let name:String;let pause:Double;var at:Double?=nil;var engine:String?=nil;var natural:Bool?=nil;var clean:String?=nil}
 struct SpeechTake:Codable {let id:String;let duration:Double;let name:String;let pause:Double;var at:Double?=nil}
 func confirmVoice(_ id:String)->Bool{
   if consentedProfiles.contains(id){return true}
   let alert=NSAlert();alert.messageText=localized("Разрешение на использование голоса")
   alert.informativeText=languageEN ? "Confirm that this is your own voice or that the owner explicitly consented to voice synthesis. Audio and text are processed locally.":"Подтвердите: это ваш голос или его владелец явно согласился на синтез. Запись и текст обрабатываются локально."
   alert.addButton(withTitle:localized("Подтверждаю"));alert.addButton(withTitle:localized("Отмена"))
   guard alert.runModal() == .alertFirstButtonReturn else{return false}
   consentedProfiles.insert(id);return true
 }
 func renderBatch(_ jobs:[SpeechJob]){
   guard !batchActive else {send(["batchError","Озвучка уже выполняется."]);return}
   guard !jobs.isEmpty,jobs.count<=24,jobs.allSatisfy({ !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !$0.transcript.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.text.count<=18000 && $0.transcript.count<=18000 && $0.name.count<=160 && $0.temperature.isFinite && (0.4...1.3).contains($0.temperature) && $0.pause.isFinite && (0...10).contains($0.pause) && ($0.at.map{$0.isFinite && $0>=0 && $0<28800} ?? true) }) else{send(["batchError","Проверьте сценарий, профиль и параметры."]);return}
   for id in Set(jobs.map{$0.profile}) {
     guard FileManager.default.fileExists(atPath:ref(id).path),confirmVoice(id) else {send(["batchError","Синтез отменён или профиль недоступен."]);return}
   }
   batchActive=true
   var takes=[SpeechTake]()
   func finish(_ error:String?=nil){
     self.batchActive=false
     if let data=try? JSONEncoder().encode(takes){self.send(["batchDone",String(data:data,encoding:.utf8)!,error ?? ""])}
     else {self.send(["batchError",error ?? "Ошибка результата."])}
   }
   func next(_ index:Int){
     if index>=jobs.count {finish();return}
     let j=jobs[index],target=output.appendingPathComponent(UUID().uuidString+".wav")
     self.send(["batchProgress",index+1,jobs.count])
     worker.render(text:j.text,reference:ref(j.profile),transcript:j.transcript,target:target,language:j.language,temperature:j.temperature,engine:j.engine,natural:j.natural,clean:j.clean){result in
       switch result {
       case .failure(let error):finish(error.localizedDescription)
       case .success(let file):
         do{
           let audio=try AVAudioFile(forReading:file),duration=Double(audio.length)/audio.processingFormat.sampleRate
           let id=try self.store(file)
           takes.append(.init(id:id,duration:duration,name:j.name,pause:j.pause,at:j.at));next(index+1)
         }catch{finish(error.localizedDescription)}
       }
     }
   }
   next(0)
 }
 func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {if exportRender != nil {send(["exportWarning","Сначала завершите или отмените экспорт."]);return .terminateCancel};if recordingMode != nil || recordingPending || recordingFinishBusy {send(["recordWarning","Сначала остановите запись и дождитесь сохранения клипа."]);return .terminateCancel};return .terminateNow}
 func applicationWillTerminate(_ notification:Notification){recordingTimer?.invalidate();stopPreview();exportRender?.cancel();speechTask?.cancel();worker.shutdown()}
 var lastSaved:String?
 var pendingOpen=[URL]()
 func openPortable(_ url:URL){
   do{
      let document=try ProjectPackage.load(url,library:library)
      send(["openedProject",String(data:try JSONEncoder().encode(document.project),encoding:.utf8)!,document.voiceID ?? ""])
   }catch{send(["error",error.localizedDescription])}
 }
 func application(_ sender:NSApplication,openFiles filenames:[String]){
   let projects=filenames.map{URL(fileURLWithPath:$0)}.filter{$0.pathExtension.lowercased()=="sinvox"}
   if lastSaved==nil{pendingOpen.append(contentsOf:projects)}
   else{projects.forEach(openPortable)}
   sender.reply(toOpenOrPrint:projects.isEmpty ? .failure:.success)
 }
 @objc func preferences(){web.evaluateJavaScript("settings()")}
 @objc func importAudio(){web.evaluateJavaScript("importShortcut()")}
 @objc func exportAudio(){web.evaluateJavaScript("exportShortcut()")}
 @objc func selectAllClips(){web.evaluateJavaScript("selectAllClipsFromShortcut()")}
 @objc func saveCurrent(){web.evaluateJavaScript("persist(true)")}
 @objc func newProject(){web.evaluateJavaScript("nameProject('Новый проект')")}
 let library=root.appendingPathComponent("Library")
 var state:URL {library.appendingPathComponent("studio.json")}
 func ref(_ id:String)->URL {
   if id=="demo" {return root.appendingPathComponent("test.wav")}
   if id=="sample" {return root.appendingPathComponent("demo.wav")}
   return library.appendingPathComponent((UUID(uuidString:id)?.uuidString ?? "missing")+".wav")
 }
 func store(_ u:URL)throws->String{
   let id=UUID().uuidString
   try FileManager.default.copyItem(at:u,to:ref(id))
   return id
 }
 func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {true}
 func send(_ args:[Any]){
    let json = String(data:try! JSONSerialization.data(withJSONObject:args),encoding:.utf8)!
    web.evaluateJavaScript("receive(..."+json+")")
 }
 func videoURL(_ item:StudioVideo)->URL{library.appendingPathComponent(item.fileName)}
 func importVideoFile(_ source:URL,token:String){
   guard !videoImporting,!recordingPending,recordingMode==nil,!recordingFinishBusy else{send(["videoImportCancelled",token]);return}
   videoImporting=true
   DispatchQueue.global(qos:.userInitiated).async {
     do {
       try ProjectPackage.regularFile(source)
       let item=try VideoPreview.inspect(source),destination=self.videoURL(item)
       do{try FileManager.default.copyItem(at:source,to:destination)}catch{try? FileManager.default.removeItem(at:destination);throw error}
       let data=try JSONEncoder().encode(item)
       DispatchQueue.main.async{self.videoImporting=false;self.send(["videoImported",token,String(data:data,encoding:.utf8)!])}
     }catch{DispatchQueue.main.async{self.videoImporting=false;self.send(["videoImportError",token,error.localizedDescription])}}
   }
 }
 func waveformJSON(_ url:URL,start:Double=0,end:Double?=nil,bins:Int?=nil)throws->String{
    let summary=try Waveform.inspect(url,start:start,end:end,bins:bins)
    return String(data:try JSONEncoder().encode(summary),encoding:.utf8)!
 }
 func audio(_ u:URL,_ index:Int,at:Double?=nil,recordMode:String?=nil){
   waveformQueue.async {
     do{
       let id=try self.store(u),json=try self.waveformJSON(u)
       DispatchQueue.main.async {self.send(["audioMeta",index,id,json,u.lastPathComponent,at.map{$0 as Any} ?? NSNull(),recordMode as Any? ?? NSNull()])}
     }catch{DispatchQueue.main.async{if recordMode != nil{self.recordingFinishBusy=false;self.send(["recordFailed"])};self.send(["error",error.localizedDescription])}}
   }
 }
 func importDropped(_ urls:[URL],track:Int,at:Double,speed:Double,project:Int){
   guard track>=0,track<64,at.isFinite,at>=0,speed.isFinite,speed>0,!recordingPending,recordingMode==nil,!recordingFinishBusy else{return}
   let jobs=urls.prefix(32).map{(source:$0,id:UUID().uuidString)}
   guard !jobs.isEmpty else{return}
   for job in jobs{send(["dropImportQueued",job.id,track,at,project,job.source.lastPathComponent])}
   dropImportQueue.async {
     var cursor=at
     for job in jobs{
       let source=job.source,request=job.id
       do{
         let input=try AVAudioFile(forReading:source),fmt=input.processingFormat
         guard input.length>0,input.length<=AVAudioFramePosition(fmt.sampleRate*3600) else{throw CocoaError(.fileReadTooLarge)}
         let duration=Double(input.length)/fmt.sampleRate,position=cursor
         DispatchQueue.main.async{self.send(["dropImportProgress",request,position,duration/speed,0.0])}
         let id=UUID().uuidString,dest=self.ref(id)
         do {
           // PCM WAV is already in our native container; APFS may clone it
           // without decoding and rewriting every frame.
           if source.pathExtension.lowercased()=="wav",input.fileFormat.streamDescription.pointee.mFormatID==kAudioFormatLinearPCM {
             try FileManager.default.copyItem(at:source,to:dest)
           }else {
             let writer=try AVAudioFile(forWriting:dest,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:fmt.sampleRate,AVNumberOfChannelsKey:fmt.channelCount,AVLinearPCMBitDepthKey:16],commonFormat:.pcmFormatFloat32,interleaved:false)
             guard let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:32768) else{throw CocoaError(.fileReadUnknown)}
             var lastUpdate=ProcessInfo.processInfo.systemUptime
             while input.framePosition<input.length {
               try input.read(into:buf);if buf.frameLength==0{break};try writer.write(from:buf)
               let now=ProcessInfo.processInfo.systemUptime
               if now-lastUpdate > 0.15 {lastUpdate=now;let progress=min(0.88,Double(input.framePosition)/Double(input.length)*0.88);DispatchQueue.main.async{self.send(["dropImportProgress",request,position,duration/speed,progress])}}
             }
           }
         }catch{try? FileManager.default.removeItem(at:dest);throw error}
         DispatchQueue.main.async{self.send(["dropImportProgress",request,position,duration/speed,0.92])}
         let summary=try Waveform.inspect(dest),json=String(data:try JSONEncoder().encode(summary),encoding:.utf8)!
         cursor += summary.duration/speed
         DispatchQueue.main.async{self.send(["droppedAudioMeta",track,id,json,source.lastPathComponent,position,project,request])}
       }catch{DispatchQueue.main.async{self.send(["dropImportError",request,error.localizedDescription])}}
     }
   }
 }
 func add(_ u:URL){
    waveformQueue.async {
      do {
        let input=try AVAudioFile(forReading:u)
        guard input.length>0,input.length<=AVAudioFramePosition(input.processingFormat.sampleRate*3600) else {throw CocoaError(.fileReadTooLarge)}
        let fmt=input.processingFormat,id=UUID().uuidString,dest=self.ref(id)
        do {
          let writer=try AVAudioFile(forWriting:dest,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:fmt.sampleRate,AVNumberOfChannelsKey:fmt.channelCount,AVLinearPCMBitDepthKey:16],commonFormat:.pcmFormatFloat32,interleaved:false)
          guard let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:4096) else {throw CocoaError(.fileReadUnknown)}
          while input.framePosition<input.length {try input.read(into:buf);if buf.frameLength==0{break};try writer.write(from:buf)}
        } catch {try? FileManager.default.removeItem(at:dest);throw error}
        DispatchQueue.main.async {self.send(["voice",u.deletingPathExtension().lastPathComponent,id])}
      } catch {DispatchQueue.main.async {self.send(["error",error.localizedDescription])}}
    }
 }
 func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage){
    guard let a = message.body as? [String], !a.isEmpty else{return}
    switch a[0] {
    case "drag": if let e = NSApp.currentEvent {window.performDrag(with:e)}
    case "language":
      if a.count>1 {languageEN=a[1]=="en";updateMenuLanguage()}
    case "theme":
      if a.count>1 {window.appearance=a[1]=="light" ? NSAppearance(named:.aqua):a[1]=="dark" ? NSAppearance(named:.darkAqua):nil}
    case "init":
      do {
        try FileManager.default.createDirectory(at:library,withIntermediateDirectories:true)
        let json=FileManager.default.fileExists(atPath:state.path) ? try String(contentsOf:state,encoding:.utf8) : ""
        lastSaved=json;send(["init",json,FileManager.default.fileExists(atPath:root.appendingPathComponent("test.wav").path),FileManager.default.fileExists(atPath:root.appendingPathComponent("demo.wav").path)])
        // Allow the WebKit project library to initialize before opening Finder documents.
        if !pendingOpen.isEmpty {let files=pendingOpen;pendingOpen=[];DispatchQueue.main.asyncAfter(deadline:.now()+0.25){files.forEach(self.openPortable)}}
      }catch{send(["error",error.localizedDescription])}
    case "save":
      do {
        let disk=FileManager.default.fileExists(atPath:state.path) ? try String(contentsOf:state,encoding:.utf8) : ""
        guard disk==lastSaved else {
          if a.count>2,a[2]=="recording"{recordingFinishBusy=false;send(["recordFailed"])}
          send(["error","Библиотека изменена в другом окне. Закройте старое окно и откройте SinVox заново."]);return
        }
        if disk != a[1] {
          try Data(a[1].utf8).write(to:state,options:.atomic)
          lastSaved=a[1]
        }
        if a[2]=="recording"{recordingFinishBusy=false;send(["recordingSaved"])}
        else if a[2]=="yes"{send(["saved"])}
      }
      catch {if a.count>2,a[2]=="recording"{recordingFinishBusy=false;send(["recordFailed"])};send(["error",error.localizedDescription])}
    case "asset":
      guard a.count>=2 else{return}
      let id=a[1]
      waveformQueue.async {
        do {let json=try self.waveformJSON(self.ref(id));DispatchQueue.main.async{self.send(["assetMeta",id,json])}}
        catch{DispatchQueue.main.async{self.send(["missing",id])}}
      }
    case "assetPCM":
      guard a.count>=2 else{return}
      let id=a[1]
      waveformQueue.async {
        do {
          let url=self.ref(id)
          guard (try url.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)<=256*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
          let data=try Data(contentsOf:url).base64EncodedString()
          DispatchQueue.main.async{self.send(["assetPCM",id,data])}
        }catch{DispatchQueue.main.async{self.send(["assetPCMError",id,error.localizedDescription])}}
      }
    case "waveformRange":
      guard a.count>=6,let start=Double(a[3]),let end=Double(a[4]),let bins=Int(a[5]),start.isFinite,end.isFinite,start>=0,end>start else{return}
      let id=a[1],key=a[2]
      waveformQueue.async {
        do{let json=try self.waveformJSON(self.ref(id),start:start,end:end,bins:bins);DispatchQueue.main.async{self.send(["waveformDetail",key,json])}}
        catch{DispatchQueue.main.async{self.send(["waveformDetailError",key])}}
      }
    case "saveProjectFile":
      guard a.count>=3 else{return}
      do {
        let project=try JSONDecoder().decode(StudioProject.self,from:Data(a[1].utf8))
        let panel=NSSavePanel();panel.allowedContentTypes=[UTType(filenameExtension:"sinvox") ?? .package]
        panel.nameFieldStringValue=project.name+".sinvox"
        if panel.runModal() == .OK, let url=panel.url {
          try ProjectPackage.save(project,voiceID:a[2],to:url,overwrite:true,resolve:ref,resolveVideo:videoURL)
          send(["projectFileSaved",url.lastPathComponent])
        }
      }catch{send(["error",error.localizedDescription])}
    case "openProjectFile":
      let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=true;panel.allowsMultipleSelection=false
      panel.treatsFilePackagesAsDirectories=false
      if panel.runModal() == .OK,let url=panel.url {
        openPortable(url)
      }
    case "importVideo":
      guard !videoImporting else{return}
      let panel=NSOpenPanel();panel.allowedContentTypes=[.mpeg4Movie,.quickTimeMovie]
      let token=a.count>1 ? a[1]:""
      guard panel.runModal() == .OK,let source=panel.url else{send(["videoImportCancelled",token]);return}
      importVideoFile(source,token:token)
    case "loadVideo":
      guard a.count>=2 else{return}
      do {
        let item=try JSONDecoder().decode(StudioVideo.self,from:Data(a[1].utf8));try item.validate()
        let url=videoURL(item);try ProjectPackage.regularFile(url);video.load(url)
      }catch{send(["error","Видео проекта недоступно: "+error.localizedDescription])}
    case "clearVideo":video.clear()
    case "videoLayout":
      guard a.count>=6,let x=Double(a[1]),let y=Double(a[2]),let w=Double(a[3]),let h=Double(a[4]) else{return}
      video.layout(x:x,y:y,width:w,height:h,visible:a[5]=="true",containerHeight:Double(web.bounds.height))
    case "videoSync":
      guard a.count>=3,let position=Double(a[1]) else{return}
      video.sync(position:position,playing:a[2]=="true")
    case "videoAudio":
      guard a.count>=3 else{return}
      do {
        let item=try JSONDecoder().decode(StudioVideo.self,from:Data(a[1].utf8));try item.validate()
        let uri=videoURL(item);try ProjectPackage.regularFile(uri)
        let target=output.appendingPathComponent(UUID().uuidString+".m4a"),token=a[2]
        renderingQueue.async {
          do{
            try VideoRender.extractAudio(from:uri,to:target,cancel:{false})
            let id=try self.store(target),encoded=try self.waveformJSON(target)
            DispatchQueue.main.async{self.send(["videoAudioDone",token,id,encoded,"Аудио видео"])}
          }catch{DispatchQueue.main.async{self.send(["videoAudioError",token,error.localizedDescription])}}
        }
      }catch{send(["videoAudioError",a[2],error.localizedDescription])}
    case "videoTranscribe":
      guard a.count>=4 else{return}
      let engine=a.count>4 && a[4]=="external" ? "external":"whisper",provider=a.count>5 ? a[5]:""
      guard speechTask==nil,speechRequest==nil else{send(["videoTranscriptError",a[3],"Расшифровка уже выполняется."]);return}
      do {
        let item=try JSONDecoder().decode(StudioVideo.self,from:Data(a[1].utf8));try item.validate()
        let uri=videoURL(item);try ProjectPackage.regularFile(uri)
        let target=output.appendingPathComponent(".transcribe-"+UUID().uuidString+".m4a"),locale=a[2],token=a[3]
        guard ["ru-RU","en-US","vi-VN"].contains(locale) else{send(["videoTranscriptError",token,"Язык не поддерживается."]);return}
        renderingQueue.async {
          do{
            try VideoRender.extractAudio(from:uri,to:target,cancel:{false})
            DispatchQueue.main.async{
              self.localFileTranscript(target,locale:locale,token:token,engine:engine,provider:provider,subtitles:true,temporary:true)
            }
          }catch{try? FileManager.default.removeItem(at:target);DispatchQueue.main.async{self.send(["videoTranscriptError",token,error.localizedDescription])}}
        }
      }catch{send(["videoTranscriptError",a[3],error.localizedDescription])}
    case "exportVideo":
      guard a.count>=3,exportRender==nil else {send(["videoExportError","Экспорт уже выполняется."]);return}
      do {
        let item=try JSONDecoder().decode(StudioVideo.self,from:Data(a[1].utf8));try item.validate()
        let plan=try JSONDecoder().decode(PreviewPlan.self,from:Data(a[2].utf8))
        let uri=videoURL(item);try ProjectPackage.regularFile(uri)
        guard plan.tracks.contains(where:{!$0.clips.isEmpty}) else{throw VideoRender.fail("Добавьте озвучку на таймлайн.")}
        let panel=NSSavePanel();panel.allowedContentTypes=[.mpeg4Movie];panel.nameFieldStringValue="SinVox.mp4"
        guard panel.runModal() == .OK,let target=panel.url else{send(["exportCancelled"]);return}
        let control=RenderCancellation();exportRender=control;send(["exportStarted",target.lastPathComponent,item.duration,"mp4",48000,16,2,0])
        let wav=output.appendingPathComponent(".video-audio-"+UUID().uuidString+".wav")
        let tmp=target.deletingLastPathComponent().appendingPathComponent(".sinvox-video-"+UUID().uuidString+".mp4")
        let approved=approvedAU
        renderingQueue.async {
          defer{try? FileManager.default.removeItem(at:wav);try? FileManager.default.removeItem(at:tmp)}
          do{
            let plugins=try AudioUnitCatalog.prepare(plan,approved:approved,cancel:control.isCancelled)
            _=try LivePlayback().render(plan,end:item.duration,sampleRate:48000,target:wav,resolve:self.ref,cancel:control.isCancelled,plugins:plugins,progress:{fraction in DispatchQueue.main.async{self.send(["exportProgress","videoAudio",fraction])}})
            let copiedVideo=try VideoRender.mux(video:uri,audio:wav,to:tmp,cancel:control.isCancelled){progress in
              DispatchQueue.main.async{self.send(["videoExportProgress",progress])}
            }
            if control.isCancelled(){throw VideoRender.fail("Экспорт отменён.")}
            if FileManager.default.fileExists(atPath:target.path){_=try FileManager.default.replaceItemAt(target,withItemAt:tmp)}
            else{try FileManager.default.moveItem(at:tmp,to:target)}
            DispatchQueue.main.async{self.exportRender=nil;self.lastExportURL=target;self.send(["videoExportDone",target.lastPathComponent,copiedVideo ? "passthrough":"encoded"])}
          }catch{DispatchQueue.main.async{self.exportRender=nil;if control.isCancelled(){self.send(["exportCancelled"])}else{self.send(["videoExportError",error.localizedDescription])}}}
        }
      }catch{send(["videoExportError",error.localizedDescription])}
    case "openSRT":
      let panel=NSOpenPanel();panel.allowedContentTypes=[UTType(filenameExtension:"srt") ?? .plainText]
      if panel.runModal() == .OK,let url=panel.url {
        do{
          let data=try Data(contentsOf:url);guard data.count<=10*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
          guard let text=String(data:data,encoding:.utf8) ?? String(data:data,encoding:.utf16) else{throw CocoaError(.fileReadInapplicableStringEncoding)}
          send(["srtImported",text])
        }catch{send(["error",error.localizedDescription])}
      }
    case "saveSRT":
      guard a.count>=2 else{return}
      let panel=NSSavePanel();panel.allowedContentTypes=[UTType(filenameExtension:"srt") ?? .plainText];panel.nameFieldStringValue="SinVox.srt"
      if panel.runModal() == .OK,let url=panel.url {
        do{try Data(a[1].utf8).write(to:url,options:.atomic);send(["srtSaved",url.lastPathComponent])}catch{send(["error",error.localizedDescription])}
      }
    case "folder": NSWorkspace.shared.open(library)
    case "devices":
      routing.input=a[1];routing.outputUID=a[2];routing.auto=a[3]=="true";routing.refresh(true)
    case "stop":stopPreview()
    case "listAudioUnits":
      let options=AudioUnitCatalog.list()
      if let json=try? JSONEncoder().encode(options){send(["auList",String(data:json,encoding:.utf8)!])}
    case "chooseAudioUnit":
      guard a.count>=3 else{return}
      do {
        let requested=try JSONDecoder().decode(AudioUnitChoice.self,from:Data(a[2].utf8))
        guard var choice=AudioUnitCatalog.list().first(where:{$0.key==requested.key}) else {throw AudioUnitCatalog.fail("Плагин не установлен.")}
        let alert=NSAlert();alert.messageText=localized("Подключить Audio Unit?")
        alert.informativeText=choice.name+" — плагин может исполнять код своего разработчика. Подключайте только знакомые и доверенные плагины."
        alert.addButton(withTitle:localized("Подключить"));alert.addButton(withTitle:localized("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else {send(["auError",a[1],"Подключение отменено."]);return}
        let request=a[1]
        DispatchQueue.global(qos:.userInitiated).async {
          do {
            let unit=try AudioUnitCatalog.instantiate(choice);choice.parameters=AudioUnitCatalog.parameterInfo(unit)
            DispatchQueue.main.async {
              self.approvedAU.insert(choice.key)
              if let json=try? JSONEncoder().encode(choice){self.send(["auReady",request,String(data:json,encoding:.utf8)!])}
            }
          }catch{DispatchQueue.main.async{self.send(["auError",request,error.localizedDescription])}}
        }
      }catch{send(["auError",a[1],error.localizedDescription])}
    case "spectrumTrack":
      guard a.count>=2,let index=Int(a[1]),(-1..<64).contains(index) else{return}
      spectrumTrack=index
      live.selectSpectrum(index)
    case "preview":
      guard a.count>=3 else{return}
      stopPreview()
      do {
        let plan=try JSONDecoder().decode(PreviewPlan.self,from:Data(a[1].utf8))
        let token=a[2],usesPlugins=plan.tracks.contains{$0.fx?.plugin != nil},approved=approvedAU
        previewRequest=token
        func begin(_ plugins:[Int:AVAudioUnit]){
          guard self.previewRequest==token else{return}
          do{
            let device=devices().first(where:{$0.uid==self.routing.active && $0.output})?.id
            self.live.onMeter={[weak self] peak,momentary,integrated in
              self?.send(["meter",20*log10(max(0.0000001,peak)),momentary ?? -100,integrated ?? -100])
            }
            self.live.onTrackMeters={[weak self] values in self?.send(["trackMeters",values])}
            let lead=try self.live.start(plan,device:device,resolve:self.ref,plugins:plugins)
            self.live.onSpectrum={[weak self] index,values in self?.send(["spectrum",index,values])}
            self.live.selectSpectrum(self.spectrumTrack)
            self.send(["playing",token,lead])
          }catch{self.live.stop();self.send([usesPlugins ? "mixError":"previewFallback",token,error.localizedDescription])}
        }
        if usesPlugins {
          DispatchQueue.global(qos:.userInitiated).async {
            do {let plugins=try AudioUnitCatalog.prepare(plan,approved:approved);DispatchQueue.main.async {begin(plugins)}}
            catch{DispatchQueue.main.async{if self.previewRequest==token {self.send(["mixError",token,error.localizedDescription])}}}
          }
        }else{begin([:])}
      }catch{live.stop();send(["previewFallback",a[2],error.localizedDescription])}
    case "cancelExport":
      exportRender?.cancel()
    case "showExport":
      if let url=lastExportURL{NSWorkspace.shared.activateFileViewerSelecting([url])}
    case "nativeMix":
      guard a.count>=7,let end=Double(a[2]),let frequency=Double(a[3]),let from=Double(a[6]) else{return}
      do {
        let plan=try JSONDecoder().decode(PreviewPlan.self,from:Data(a[1].utf8))
        let isLoop=a[4]=="loop",token=a[5],format=a.count>7 && a[7]=="mp3" && !isLoop ? "mp3":"wav",bitrate=a.count>8 ? (Int(a[8]) ?? 256):256
        let bitDepth=isLoop || format=="mp3" ? 16:(a.count>9 ? (Int(a[9]) ?? 16):16)
        let outputChannels=isLoop ? 2:(a.count>10 ? (Int(a[10]) ?? 2):2)
        guard [16,24,32].contains(bitDepth),[1,2].contains(outputChannels),[24000.0,44100.0,48000.0,88200.0,96000.0].contains(frequency),
              format != "mp3" || ([44100.0,48000.0].contains(frequency) && [64,96,112,128,160,192,224,256,320].contains(bitrate)),
              end.isFinite,plan.position.isFinite,plan.position>=0,end>plan.position,end-plan.position<=28800 else {send(["mixError",token,"Некорректные параметры экспорта."]);return}
        var destination:URL?
        if !isLoop {
          guard exportRender==nil else {send(["mixError",token,"Экспорт уже выполняется."]);return}
          let panel=NSSavePanel();panel.allowedContentTypes=[format=="mp3" ? .mp3:.wav];panel.nameFieldStringValue="SinVox."+format
          guard panel.runModal() == .OK,let url=panel.url else {send(["exportCancelled"]);return}
          destination=url
        }
        let cancellation=RenderCancellation()
        if isLoop {stopPreview();loopRender=cancellation}
        else {exportRender=cancellation;send(["exportStarted",destination?.lastPathComponent ?? "SinVox",end-plan.position,format,frequency,bitDepth,outputChannels,bitrate])}
        let temp=output.appendingPathComponent(".mix-"+UUID().uuidString+".wav")
        let mp3=output.appendingPathComponent(".mix-"+UUID().uuidString+".mp3")
        let resolver:(String)->URL={self.ref($0)}
        let dest=destination,approved=approvedAU
        renderingQueue.async {
          do {
            let plugins=try AudioUnitCatalog.prepare(plan,approved:approved,cancel:cancellation.isCancelled)
            let stats=try LivePlayback().render(plan,end:end,sampleRate:frequency,target:temp,resolve:resolver,cancel:cancellation.isCancelled,plugins:plugins,bitDepth:bitDepth,channels:outputChannels,progress:{fraction in
              if !isLoop{DispatchQueue.main.async{self.send(["exportProgress","render",fraction])}}
            })
            if format=="mp3" {
              DispatchQueue.main.async{self.send(["exportProgress","encode",0])}
              let encoder=Process();runtime.process(encoder,script:"encode_mp3.py",args:[temp.path,mp3.path,String(bitrate)])
              try encoder.run()
              while encoder.isRunning && !cancellation.isCancelled(){Thread.sleep(forTimeInterval:0.04)}
              if cancellation.isCancelled() && encoder.isRunning{encoder.terminate()}
              encoder.waitUntilExit()
              guard !cancellation.isCancelled(),encoder.terminationStatus==0,FileManager.default.fileExists(atPath:mp3.path) else{throw NSError(domain:"SinVox.MP3",code:1,userInfo:[NSLocalizedDescriptionKey:"MP3 encoder failed or was cancelled."])}
            }
            if !isLoop{DispatchQueue.main.async{self.send(["exportProgress","save",0])}}
            let deliver=format=="mp3" ? mp3:temp
            DispatchQueue.main.async {
              if cancellation.isCancelled(){try? FileManager.default.removeItem(at:temp);try? FileManager.default.removeItem(at:mp3);if !isLoop{self.exportRender=nil;self.send(["exportCancelled"])};return}
              do {
                if isLoop {
                  guard self.loopRender===cancellation else {try? FileManager.default.removeItem(at:temp);return}
                  self.loopRender=nil
                  let player=try AVAudioPlayer(contentsOf:temp)
                  if !self.routing.active.isEmpty{player.currentDevice=self.routing.active}
                  player.numberOfLoops = -1
                  player.currentTime=from;self.previewFile=temp;self.routing.player=player
                  guard player.play() else {throw CocoaError(.fileReadUnknown)}
                  self.send(["playing",token,0])
                }else{
                  self.exportRender=nil
                  guard let target=dest else {throw CocoaError(.fileWriteUnknown)}
                  // Save panel confirms any overwrite; copy via sibling staging file.
                  let staged=target.deletingLastPathComponent().appendingPathComponent(".sinvox-export-"+UUID().uuidString+"."+format)
                  try FileManager.default.copyItem(at:deliver,to:staged)
                  defer {try? FileManager.default.removeItem(at:staged)}
                  if FileManager.default.fileExists(atPath:target.path) {
                    _=try FileManager.default.replaceItemAt(target,withItemAt:staged)
                  }else{try FileManager.default.moveItem(at:staged,to:target)}
                  try? FileManager.default.removeItem(at:temp);try? FileManager.default.removeItem(at:mp3)
                  let peak=20*log10(max(0.0000001,stats.peak)),rms=20*log10(max(0.0000001,stats.rms))
                  self.lastExportURL=target;self.send(["exportDone",target.lastPathComponent,peak,rms,stats.loudness ?? -100])
                }
              }catch {
                try? FileManager.default.removeItem(at:temp);try? FileManager.default.removeItem(at:mp3);self.send(["mixError",token,error.localizedDescription])
              }
            }
          } catch {
            try? FileManager.default.removeItem(at:temp);try? FileManager.default.removeItem(at:mp3)
            DispatchQueue.main.async {
              if isLoop {if self.loopRender===cancellation {self.loopRender=nil}}
              else {if self.exportRender===cancellation {self.exportRender=nil}}
              if !cancellation.isCancelled(){self.send(["mixError",token,error.localizedDescription])}else if !isLoop{self.send(["exportCancelled"])}
            }
          }
        }
      }catch{send(["mixError",a[5],error.localizedDescription])}
    case "previewLevels":
      guard a.count>=2,live.active else{return}
      do {try live.update(JSONDecoder().decode([PreviewLevels].self,from:Data(a[1].utf8)))}
      catch {send(["error",error.localizedDescription])}
    case "play":
      live.stop()
      do {
        guard let data=Data(base64Encoded:a[1]) else{return}
        let p=try AVAudioPlayer(data:data)
        if !routing.active.isEmpty {p.currentDevice=routing.active}
        if a.count>4 && a[3]=="true" {
          p.numberOfLoops = -1
          p.currentTime=Double(a[4]) ?? 0
        }
        routing.player=p
        guard p.play() else {send(["error","Не удалось начать воспроизведение"]);return}
        send(["playing",a[2]])
      } catch {send(["error",error.localizedDescription])}
    case "record":
      guard !recordingPending,!recordingFinishBusy else{return}
      if let mode=recordingMode {
        recordingTimer?.invalidate();recordingTimer=nil
        let failed=routing.captureMonitor?.drain().2 ?? false
        let u=routing.finish()
        recordingMode=nil;recordingFinishBusy=u != nil
        send(["recordStopped",mode])
        if let u=u {
          audio(u,recordingTrack,at:recordingAt,recordMode:mode)
          if failed {send(["recordWarning","Часть записи могла не сохраниться. Проверьте клип."])}
        }else{send(["recordFailed"])}
        return
      }
      let mode=a.count>1 && a[1]=="track" ? "track":"voice"
      let track=a.count>2 ? Int(a[2]) ?? 0:0
      let at=a.count>3 ? Double(a[3]) ?? 0:0
      guard track>=0,track<64,at.isFinite,at>=0 else {return}
      recordingPending=true
      let beginCapture: (Bool)->Void = {ok in DispatchQueue.main.async {
        self.recordingPending=false
        guard ok else {self.send(["recordFailed"]);self.send(["error","Разрешите доступ к микрофону в настройках macOS"]);return}
        do {
          try self.routing.begin();self.recordingMode=mode;self.recordingTrack=track;self.recordingAt=at
          self.send(["record",mode,track,at])
          self.recordingTimer=Timer.scheduledTimer(withTimeInterval:0.10,repeats:true){[weak self] _ in
            guard let self=self,let monitor=self.routing.captureMonitor else{return}
            let (duration,peaks,failed)=monitor.drain()
            self.send(["recordProgress",duration,peaks.map(Double.init),failed])
          }
        } catch {self.send(["recordFailed"]);self.send(["error",error.localizedDescription])}
      }}
      switch AVCaptureDevice.authorizationStatus(for:.audio) {
      case .authorized: beginCapture(true)
      case .notDetermined: AVCaptureDevice.requestAccess(for:.audio,completionHandler:beginCapture)
      case .denied,.restricted: beginCapture(false)
      @unknown default: beginCapture(false)
      }
    case "micPermission":
      let status=AVCaptureDevice.authorizationStatus(for:.audio)
      send(["micPermission",status == .authorized ? "authorized":status == .notDetermined ? "undetermined":"denied"])
    case "micPrivacy":
      if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone"){NSWorkspace.shared.open(url)}
    case "open":
      guard a.count>1 else{return}
      let p = NSOpenPanel();p.allowedContentTypes = [.audio]
      if p.runModal() == .OK, let u=p.url {if a[1]=="voice" {add(u)} else if let index=Int(a[1]){audio(u,index)}}
    case "exportVoice":
      guard a.count>2,UUID(uuidString:a[1]) != nil else {return}
      let source=ref(a[1])
      guard FileManager.default.fileExists(atPath:source.path) else {send(["error","Образец не найден"]);return}
      let p=NSSavePanel();p.allowedContentTypes=[.wav];p.nameFieldStringValue=a[2]+".wav"
      if p.runModal() == .OK,let dest=p.url {
        do{try Data(contentsOf:source).write(to:dest,options:.atomic);send(["voiceExported",dest.lastPathComponent])}
        catch{send(["error",error.localizedDescription])}
      }
    case "splitClip":
      guard a.count>=3,!splitting,!cleaning,UUID(uuidString:a[2]) != nil || ["demo","sample"].contains(a[2]) else{return}
      let job=a[1],source=ref(a[2]),quality=a.count>3 && a[3]=="quality",mode=a.count>4 ? a[4]:"both"
      guard ["both","vocals","instrumental"].contains(mode) else{send(["stemsError",job,"Некорректный режим разделения."]);return}
      let stems=root.appendingPathComponent("stems"),model=stems.appendingPathComponent("UVR-MDX-NET-Voc_FT.onnx")
      let roformer=stems.appendingPathComponent("roformer-kim-vocal-2/model.safetensors")
      let available=quality ? FileManager.default.fileExists(atPath:roformer.path) : FileManager.default.fileExists(atPath:model.path) && FileManager.default.fileExists(atPath:stems.appendingPathComponent("Runtime/onnxruntime/__init__.py").path)
      if !available {
        let alert=NSAlert();alert.messageText=languageEN ? "Install optional vocal separator?":"Установить модуль разделения звука?"
        let size=quality ? "456 MB":"90 MB"
        alert.informativeText=languageEN ? "Downloads about \(size) of model files from public sources. Audio remains on this Mac.":"Загрузится около \(size) модели из публичных источников. Аудио остаётся на Mac."
        alert.addButton(withTitle:languageEN ? "Install":"Установить");alert.addButton(withTitle:localized("Отмена"))
        guard alert.runModal() == .alertFirstButtonReturn else{send(["stemsError",job,"Отменено"]);return}
      }
      splitting=true
      let temp=output.appendingPathComponent(".stems-"+UUID().uuidString,isDirectory:true)
      renderingQueue.async {
        defer{try? FileManager.default.removeItem(at:temp);DispatchQueue.main.async{self.splitting=false}}
        do {
          try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
          func run(_ task:Process,report:Bool=false)throws{
            task.standardError=FileHandle.nullDevice
            if !report{task.standardOutput=FileHandle.nullDevice;try task.run();task.waitUntilExit()}
            else{
              let pipe=Pipe();task.standardOutput=pipe;try task.run()
              var pending=Data()
              while true {let data=pipe.fileHandleForReading.availableData;if data.isEmpty{break};pending.append(data)
                while let newline=pending.firstIndex(of:10){
                  let line=String(decoding:pending[..<newline],as:UTF8.self);pending.removeSubrange(...newline)
                  let pair=line.split(separator:" ").first?.split(separator:"/") ?? []
                  if pair.count==2,let done=Int(pair[0]),let total=Int(pair[1]),total>0,done<=total{
                    DispatchQueue.main.async{self.send(["stemsProgress",job,done,total])}
                  }
                }
              }
              task.waitUntilExit()
            }
            guard task.terminationStatus==0 else{throw CocoaError(.fileReadCorruptFile)}
          }
          if !available {let setup=Process();runtime.process(setup,script:quality ? "stems_roformer.py":"stems_setup.py",args:quality ? ["--setup"]:[]);try run(setup)}
          let pcm=temp.appendingPathComponent("mix.wav"),convert=Process()
          convert.executableURL=URL(fileURLWithPath:"/usr/bin/afconvert");convert.arguments=[source.path,pcm.path,"-f","WAVE","-d",quality ? "LEF32@44100":"LEI16@44100","-c","2"];try run(convert)
          let separate=Process();runtime.process(separate,script:quality ? "stems_roformer.py":"stems_separate.py",args:quality ? [pcm.path,temp.path]:[pcm.path,model.path,temp.path]);try run(separate,report:true)
          let vocal=temp.appendingPathComponent("vocals.wav"),bed=temp.appendingPathComponent("background.wav")
          let v=mode=="instrumental" ? "" : try self.store(vocal),b=mode=="vocals" ? "" : try self.store(bed)
          let vj=mode=="instrumental" ? "{}" : try self.waveformJSON(vocal),bj=mode=="vocals" ? "{}" : try self.waveformJSON(bed)
          DispatchQueue.main.async{self.send(["stemsDone",job,v,vj,b,bj])}
        } catch {DispatchQueue.main.async{self.send(["stemsError",job,"Не удалось разделить аудио. Исходник не изменён."])}}
      }
    case "cleanupClip":
      guard a.count>=6,!cleaning,["noise","breath","voice-gentle","voice-clarity"].contains(a[3]),let first=Double(a[4]),let last=Double(a[5]),first.isFinite,last.isFinite else {return}
      cleaning=true
      let job=a[1],source=ref(a[2]),mode=a[3]
      let base=output.appendingPathComponent(".clean-"+UUID().uuidString)
      let pcm=base.appendingPathExtension("input.wav"),clean=base.appendingPathExtension("output.wav")
      renderingQueue.async {
        defer {try? FileManager.default.removeItem(at:pcm);try? FileManager.default.removeItem(at:clean)}
        do {
          let file=try AVAudioFile(forReading:source)
          guard file.length>0,file.length<=AVAudioFramePosition(file.processingFormat.sampleRate*3600) else {throw CocoaError(.fileReadTooLarge)}
          do {
            let fmt=file.processingFormat
            let writer=try AVAudioFile(forWriting:pcm,settings:[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:fmt.sampleRate,AVNumberOfChannelsKey:fmt.channelCount,AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true],commonFormat:.pcmFormatFloat32,interleaved:false)
            guard let buf=AVAudioPCMBuffer(pcmFormat:fmt,frameCapacity:4096) else {throw CocoaError(.fileReadUnknown)}
            while file.framePosition<file.length {try file.read(into:buf);if buf.frameLength==0{break};try writer.write(from:buf)}
          }
          let task=Process();runtime.process(task,script:"cleanup_audio.py",args:[pcm.path,clean.path,mode,String(first),String(last)])
          try task.run();task.waitUntilExit()
          guard task.terminationStatus==0,FileManager.default.fileExists(atPath:clean.path) else {throw NSError(domain:"SinVox.Cleanup",code:1,userInfo:[NSLocalizedDescriptionKey:"Не удалось обработать клип. Для шумоподавления выделите Loop участок с одним фоновым шумом."])}
          let id=try self.store(clean),data=try self.waveformJSON(clean)
          DispatchQueue.main.async {self.cleaning=false;self.send(["cleanupDone",job,id,data])}
        }catch{DispatchQueue.main.async {self.cleaning=false;self.send(["cleanupError",job,error.localizedDescription])}}
      }
    case "export":
      let p = NSSavePanel();p.allowedContentTypes=[.wav];p.nameFieldStringValue="SinVox.wav"
      if p.runModal() == .OK,let u=p.url {do {try Data(base64Encoded:a[1])!.write(to:u,options:.atomic)}catch{send(["error",error.localizedDescription])}}
    case "modelStatus":
      if a.count>1,["qwen","qwen-large","chatterbox"].contains(a[1]){voiceEngine=a[1]}
      reportModel()
    case "unloadModel":if worker.unloadIfIdle(){reportModel();send(["modelUnloaded"])}else{send(["error","Дождитесь завершения озвучки."])}
    case "modelFolder":NSWorkspace.shared.open(modelDirectory(voiceEngine))
    case "modelRepair":
      guard !modelDownloading,!batchActive else{return}
      let engine=voiceEngine
      let alert=NSAlert();alert.messageText=engine=="chatterbox" ? "Установить или восстановить Chatterbox?":engine=="qwen-large" ? "Установить или восстановить Qwen3-TTS 1.7B?":localized("Проверить и восстановить Qwen3-TTS?")
      alert.informativeText=engine=="chatterbox" ? "Модель и токенизатор (~3,2 ГБ) будут скачаны отдельно. Голоса и проекты не отправляются.":engine=="qwen-large" ? "Модель (~2,34 ГБ) будет скачана отдельно. Голоса и проекты не отправляются.":"Скачаются только отсутствующие файлы закреплённой модели (~1,7 ГБ при полной установке). Голоса и проекты не отправляются."
      alert.addButton(withTitle:localized("Восстановить"));alert.addButton(withTitle:localized("Отмена"))
      if !(a.count>1 && a[1]=="confirmed" && engine=="qwen-large") {
        guard alert.runModal() == .alertFirstButtonReturn else{return}
      }
      modelDownloading=true;reportModel()
      if engine=="qwen-large" {
        send(["modelDownloadProgress",modelDownloadBytes(engine),2331531515])
        modelProgressTimer=Timer.scheduledTimer(withTimeInterval:0.35,repeats:true){[weak self] _ in
          guard let self=self else{return}
          self.send(["modelDownloadProgress",self.modelDownloadBytes(engine),2331531515])
        }
      }
      DispatchQueue.global(qos:.utility).async {
        do {
          let task=Process();runtime.process(task,script:engine=="chatterbox" ? "download_chatterbox.py":engine=="qwen-large" ? "download_qwen_large.py":"download.py")
          try task.run();task.waitUntilExit()
          if task.terminationStatus != 0 {throw NSError(domain:"SinVox.Model",code:1,userInfo:[NSLocalizedDescriptionKey:"Загрузка модели не завершилась."])}
          DispatchQueue.main.async{self.endModelDownload();self.send(["modelRepairDone"])}
        } catch {DispatchQueue.main.async{self.endModelDownload();self.send(["modelDownloadFailed",error.localizedDescription]);self.send(["error",error.localizedDescription])}}
      }
    case "transcribe":
      guard a.count>=4 else{return}
      localTranscript(profile:a[1],locale:a[2],token:a[3],engine:a.count>4 && a[4]=="external" ? "external":"whisper",provider:a.count>5 ? a[5]:"")
    case "renderBatch":
      guard a.count>=2 else{return}
      do {renderBatch(try JSONDecoder().decode([SpeechJob].self,from:Data(a[1].utf8)))}
      catch {send(["batchError",error.localizedDescription])}
    case "previewTake":
      guard a.count>=2 else{return}
      stopPreview()
      do {
        let player=try AVAudioPlayer(contentsOf:ref(a[1]))
        if !routing.active.isEmpty {player.currentDevice=routing.active}
        routing.player=player
        if !player.play(){throw CocoaError(.fileReadUnknown)}
      }catch{send(["error",error.localizedDescription])}
    case "render":
      guard a.count>=4,!batchActive else {send(["error","Дождитесь завершения текущей озвучки."]);return}
      guard confirmVoice(a[2]) else {send(["error","Синтез отменён."]);return}
      let u=output.appendingPathComponent(UUID().uuidString+".wav")
      let engine=a.count>4 ? a[4]:voiceEngine
      guard ["qwen","qwen-large","chatterbox"].contains(engine) else {send(["error","Неизвестная модель"]);return}
      worker.render(text:a[1],reference:ref(a[2]),transcript:a[3],target:u,language:"russian",temperature:a.count>6 ? max(0.4,min(1.3,Double(a[6]) ?? 0.65)):0.65,engine:engine,natural:a.count>5 ? a[5] != "false":true,clean:a.count>7 ? a[7]:"off"){result in
        switch result {
        case .success(let url):self.audio(url,0)
        case .failure(let error):self.send(["error",error.localizedDescription])
        }
      }
    default:break
    }
 }
}
let bridge=Bridge()
app.delegate=bridge
config.userContentController.add(bridge,name:"studio")
web.configuration.userContentController.removeScriptMessageHandler(forName:"studio")
web.configuration.userContentController.add(bridge,name:"studio")
window.contentView!.addSubview(web)
window.contentView!.addSubview(bridge.video.view,positioned:.above,relativeTo:web)
let menu=NSMenu()
for (name,items) in [("SinVox",[("Закрыть","terminate:","q")]),("Правка",[("Отменить","undo:","z"),("Вырезать","cut:","x"),("Копировать","copy:","c"),("Вставить","paste:","v"),("Выделить всё","selectAll:","a")])] {
 let sub=NSMenu(title:name)
 menu.addItem(withTitle:name,action:nil,keyEquivalent:"").submenu=sub
 for (label,action,key) in items {sub.addItem(withTitle:label,action:Selector(action),keyEquivalent:key)}
}
let prefsItem=NSMenuItem(title:"Настройки…",action:#selector(Bridge.preferences),keyEquivalent:",")
prefsItem.target=bridge
menu.items.first?.submenu?.insertItem(prefsItem,at:0)
let fileMenu=NSMenu(title:"Проект")
menu.insertItem(withTitle:"Проект",action:nil,keyEquivalent:"",at:1).submenu=fileMenu
fileMenu.addItem(withTitle:"Новый проект…",action:#selector(Bridge.newProject),keyEquivalent:"n").target=bridge
fileMenu.addItem(withTitle:"Сохранить",action:#selector(Bridge.saveCurrent),keyEquivalent:"s").target=bridge
fileMenu.addItem(withTitle:"Импорт аудио…",action:#selector(Bridge.importAudio),keyEquivalent:"i").target=bridge
fileMenu.addItem(withTitle:"Экспорт…",action:#selector(Bridge.exportAudio),keyEquivalent:"e").target=bridge
if let item=menu.items.first(where:{$0.title=="Правка"})?.submenu?.items.first(where:{$0.title=="Выделить всё"}) {item.action=#selector(Bridge.selectAllClips);item.target=bridge}
app.mainMenu=menu
web.loadFileURL(res.appendingPathComponent("index.html"),allowingReadAccessTo:res)
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps:true)
Timer.scheduledTimer(withTimeInterval:1,repeats:true){_ in bridge.routing.refresh()}
app.run()
