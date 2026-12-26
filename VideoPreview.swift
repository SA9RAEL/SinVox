import Foundation
import Cocoa
import AVFoundation
import AVKit
import VideoToolbox

struct StudioVideo:Codable {
    let id:String
    let name:String
    let ext:String
    let duration:Double
    var fileName:String {id+"."+ext}
    func validate()throws {
        guard UUID(uuidString:id) != nil,["mp4","mov"].contains(ext),name.count<=512,duration.isFinite,duration>0,duration<=28800 else {
            throw NSError(domain:"SinVox.Video",code:1,userInfo:[NSLocalizedDescriptionKey:"Некорректный видеофайл."])
        }
    }
}
struct StudioSubtitle:Codable {
    var start:Double
    var end:Double
    var text:String
    func validate()throws {
        guard start.isFinite,end.isFinite,start>=0,end>start,end<=28800,!text.isEmpty,text.count<=16000 else {
            throw NSError(domain:"SinVox.Subtitles",code:1,userInfo:[NSLocalizedDescriptionKey:"Некорректный субтитр."])
        }
    }
}
// The native player only renders; pointer and Finder drag events pass to
// the web surface beneath it. Its controls are deliberately disabled.
final class PreviewPassthroughView:AVPlayerView {
    override func hitTest(_ point:NSPoint)->NSView? {nil}
}
final class VideoPreview {
    let view=PreviewPassthroughView(frame:.zero)
    private var current:URL?
    private var player:AVPlayer?
    private var wantedPlaying=false
    private var isSeeking=false
    private var seekToken=UUID()
    private var statusObservation:NSKeyValueObservation?
    init(){
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.isHidden=true
    }
    static func inspect(_ url:URL)throws->StudioVideo{
        let ext=url.pathExtension.lowercased()
        guard ["mp4","mov"].contains(ext) else {throw CocoaError(.fileReadCorruptFile)}
        let asset=AVURLAsset(url:url)
        let seconds=CMTimeGetSeconds(asset.duration)
        guard !asset.tracks(withMediaType:.video).isEmpty else {throw CocoaError(.fileReadCorruptFile)}
        let video=StudioVideo(id:UUID().uuidString,name:url.lastPathComponent,ext:ext,duration:seconds)
        try video.validate();return video
    }
    func load(_ url:URL){
        if current==url{return}
        clear()
        current=url;let p=AVPlayer(url:url);p.isMuted=true;p.automaticallyWaitsToMinimizeStalling=false;player=p;view.player=p
        statusObservation=p.observe(\.status,options:[.initial,.new]){[weak self,weak p] _,_ in
            DispatchQueue.main.async {
                guard let self=self,let p=p,self.player===p,p.status == .readyToPlay,p.rate==0,!self.wantedPlaying else{return}
                p.preroll(atRate:1){_ in}
            }
        }
        p.actionAtItemEnd = .pause
    }
    func clear(){
        statusObservation?.invalidate();statusObservation=nil
        seekToken=UUID();isSeeking=false;wantedPlaying=false;player?.pause();view.player=nil;player=nil;current=nil;view.isHidden=true
    }
    func layout(x:Double,y:Double,width:Double,height:Double,visible:Bool,containerHeight:Double){
        guard [x,y,width,height,containerHeight].allSatisfy({$0.isFinite}),width>0,height>0,visible,current != nil else {view.isHidden=true;return}
        view.frame=NSRect(x:x,y:containerHeight-y-height,width:width,height:height)
        view.isHidden=false
    }
    func sync(position:Double,playing:Bool){
        guard let p=player,position.isFinite,position>=0 else{return}
        wantedPlaying=playing
        guard p.status == .readyToPlay else{return}
        let current=CMTimeGetSeconds(p.currentTime()),duration=p.currentItem.map{CMTimeGetSeconds($0.duration)} ?? .nan
        // Seek to the last decodable frame, not the exact end timestamp.
        let target=duration.isFinite ? min(position,max(0,duration-0.035)):position
        let shouldPlay=playing && (!duration.isFinite || position<duration-0.01)
        if !shouldPlay{p.pause()}
        guard !isSeeking else{return}
        if !current.isFinite || abs(current-target)>0.16 {
            isSeeking=true;let token=UUID();seekToken=token
            p.seek(to:CMTime(seconds:target,preferredTimescale:600),toleranceBefore:CMTime(seconds:0.02,preferredTimescale:600),toleranceAfter:CMTime(seconds:0.02,preferredTimescale:600)){[weak self,weak p] _ in
                DispatchQueue.main.async{
                    guard let self=self,self.seekToken==token else{return}
                    self.isSeeking=false;if self.wantedPlaying && shouldPlay{p?.play()}
                }
            }
        }else if shouldPlay && p.rate==0{p.play()}
    }
    func stop(){wantedPlaying=false;player?.pause()}
}


enum VideoRender {
    static func fail(_ message:String)->Error{NSError(domain:"SinVox.Video",code:2,userInfo:[NSLocalizedDescriptionKey:message])}
    static func wait(_ exporter:AVAssetExportSession,target:URL,kind:AVFileType,cancel:()->Bool,progress:(Float)->Void={_ in})throws{
        guard !FileManager.default.fileExists(atPath:target.path) else{throw fail("Временный файл уже существует.")}
        exporter.outputURL=target;exporter.outputFileType=kind
        let semaphore=DispatchSemaphore(value:0)
        exporter.exportAsynchronously{semaphore.signal()}
        while semaphore.wait(timeout:.now()+0.2) != .success {
            if cancel(){exporter.cancelExport();throw fail("Экспорт отменён.")}
            progress(exporter.progress)
        }
        guard exporter.status == .completed else{try? FileManager.default.removeItem(at:target);throw exporter.error ?? fail("Ошибка экспорта видео.")}
        progress(1)
    }
    static func extractAudio(from source:URL,to target:URL,cancel:()->Bool)throws{
        let asset=AVURLAsset(url:source)
        guard !asset.tracks(withMediaType:.audio).isEmpty,let export=AVAssetExportSession(asset:asset,presetName:AVAssetExportPresetAppleM4A) else{throw fail("В видео нет звуковой дорожки.")}
        try wait(export,target:target,kind:.m4a,cancel:cancel)
    }
    static func hardwareEncoders()->[String:Bool] {
        var list:CFArray?
        guard VTCopyVideoEncoderList(nil,&list)==noErr,let rows=list as? [[String:Any]] else{return [:]}
        func has(_ codec:CMVideoCodecType)->Bool{
            rows.contains{($0[kVTVideoEncoderList_CodecType as String] as? NSNumber)?.uint32Value==codec && ($0[kVTVideoEncoderList_IsHardwareAccelerated as String] as? NSNumber)?.boolValue==true}
        }
        return ["H.264":has(kCMVideoCodecType_H264),"HEVC":has(kCMVideoCodecType_HEVC)]
    }
    private static func composition(video source:URL,audio waveform:URL)throws->AVMutableComposition{
        let original=AVURLAsset(url:source),speech=AVURLAsset(url:waveform),composition=AVMutableComposition()
        guard let video=original.tracks(withMediaType:.video).first,let audio=speech.tracks(withMediaType:.audio).first,
              let destVideo=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid),
              let destAudio=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw fail("Не удалось подготовить дорожки видео и озвучки.")}
        guard original.duration.isNumeric,speech.duration.isNumeric,CMTimeCompare(original.duration,.zero)>0,CMTimeCompare(speech.duration,.zero)>0 else{throw fail("Некорректная длительность видео или аудио.")}
        try destVideo.insertTimeRange(CMTimeRange(start:.zero,duration:original.duration),of:video,at:.zero)
        destVideo.preferredTransform=video.preferredTransform
        let length=CMTimeMinimum(original.duration,speech.duration)
        try destAudio.insertTimeRange(CMTimeRange(start:.zero,duration:length),of:audio,at:.zero)
        return composition
    }
    /// Prefer copying the existing compressed video stream: we only replace
    /// narration, and need not spend GPU/CPU re-encoding unchanged frames.
    /// For unsupported containers/codecs use the validated AVFoundation export.
    @discardableResult static func mux(video source:URL,audio waveform:URL,to target:URL,cancel:()->Bool,progress:(Float)->Void={_ in})throws->Bool{
        let asset=AVURLAsset(url:source)
        let formats=asset.tracks(withMediaType:.video).first?.formatDescriptions as? [CMFormatDescription] ?? []
        let codecs=formats.map{CMFormatDescriptionGetMediaSubType($0)}
        if !codecs.isEmpty,codecs.allSatisfy({[kCMVideoCodecType_H264,kCMVideoCodecType_HEVC].contains($0)}) {
            let aac=target.deletingLastPathComponent().appendingPathComponent(".sinvox-audio-"+UUID().uuidString+".m4a")
            defer {try? FileManager.default.removeItem(at:aac)}
            do{
                guard let encoder=AVAssetExportSession(asset:AVURLAsset(url:waveform),presetName:AVAssetExportPresetAppleM4A) else{throw fail("AAC недоступен.")}
                try wait(encoder,target:aac,kind:.m4a,cancel:cancel,progress:{progress($0*0.28)})
                if cancel(){throw fail("Экспорт отменён.")}
                let comp=try composition(video:source,audio:aac)
                guard let exporter=AVAssetExportSession(asset:comp,presetName:AVAssetExportPresetPassthrough),exporter.supportedFileTypes.contains(.mp4) else{throw fail("Контейнер не поддерживает поток напрямую.")}
                exporter.shouldOptimizeForNetworkUse=true
                try wait(exporter,target:target,kind:.mp4,cancel:cancel,progress:{progress(0.28+0.72*$0)})
                if cancel(){try? FileManager.default.removeItem(at:target);throw fail("Экспорт отменён.")}
                return true
            }catch{
                try? FileManager.default.removeItem(at:target)
                if cancel(){throw fail("Экспорт отменён.")}
            }
        }
        let comp=try composition(video:source,audio:waveform)
        guard let exporter=AVAssetExportSession(asset:comp,presetName:AVAssetExportPresetHighestQuality),exporter.supportedFileTypes.contains(.mp4) else{throw fail("MP4 экспорт недоступен.")}
        exporter.shouldOptimizeForNetworkUse=true
        try wait(exporter,target:target,kind:.mp4,cancel:cancel,progress:progress)
        return false
    }
}
