import Foundation

struct StudioProject: Codable {
    struct Loop:Codable {var enabled:Bool;var range:[Double]?}
    struct Clip:Codable {var id:String;var at:Double;var start:Double;var len:Double;var name:String;var fadeIn:Double?=nil;var fadeOut:Double?=nil;var gainDb:Double?=nil
        enum CodingKeys:String,CodingKey {case id,at,len,name,fadeIn,fadeOut,gainDb;case start="in"}}
    struct Marker:Codable {var id:String;var name:String;var start:Double;var end:Double?;var color:String}
    struct Track:Codable {var name:String?=nil;var nameCustomized:Bool?=nil;var clips:[Clip];var color:String;var flags:[Bool];var eq:[Double];var vol:Double;var fx:StudioFX?=nil}
    var name:String;var text:String;var selected:Int;var speed:String;var span:Double;var view:Double;var loop:Loop?;var tracks:[Track];var markers:[Marker]?=nil;var video:StudioVideo?=nil;var subtitles:[StudioSubtitle]?=nil
}
struct StudioDocument:Codable {let version:Int;var project:StudioProject;let voiceID:String?}

enum ProjectPackage {
    static func fail(_ text:String)->Error {NSError(domain:"SinVox.Project",code:1,userInfo:[NSLocalizedDescriptionKey:text])}
    static func assetName(_ id:String)throws->String {
        guard id=="sample" || id=="demo" || UUID(uuidString:id) != nil else {throw fail("Некорректный идентификатор аудио.")}
        return id+".wav"
    }
    static func validate(_ p:StudioProject)throws {
        func time(_ v:Double)->Bool {v.isFinite && v>=0 && v<2_592_000}
        guard !p.name.isEmpty,p.name.count<=512,p.text.count<=1_000_000,[".8","0.8","1","1.2"].contains(p.speed),time(p.span),p.span>=0.25,time(p.view),(1...64).contains(p.tracks.count) else {throw fail("Некорректный или неподдерживаемый проект.")}
        if let r=p.loop?.range {guard r.count==2,r.allSatisfy(time),r[0]<r[1] else {throw fail("Некорректная область Loop.")}}
        if let video=p.video{try video.validate()}
        if let subtitles=p.subtitles {guard subtitles.count<=10000 else{throw fail("Слишком много субтитров.")};for cue in subtitles{try cue.validate()}}
        if let markers=p.markers {
            guard markers.count<=1000 else {throw fail("Слишком много маркеров.")}
            for m in markers {
                guard !m.name.isEmpty,m.name.count<=80,m.id.count<=128,time(m.start),
                      (m.end.map{time($0) && $0>m.start} ?? true),
                      m.color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil else {throw fail("Некорректный маркер.")}
            }
        }
        for t in p.tracks {
            if let fx=t.fx {try fx.validate()}
            guard (t.name?.count ?? 0)<=90 else {throw fail("Некорректное имя дорожки.")}
            guard t.color.range(of:"^#[0-9a-fA-F]{6}$",options:.regularExpression) != nil,t.flags.count==2,t.eq.count==3,t.eq.allSatisfy({$0.isFinite && abs($0)<=12}),t.vol.isFinite,t.vol>=0,t.vol<=2,t.clips.count<=1024 else {throw fail("Некорректная дорожка.")}
            for c in t.clips {
                _=try assetName(c.id)
                guard time(c.at),time(c.start),time(c.len),c.len>0,c.name.count<=1024,[c.fadeIn,c.fadeOut].compactMap({$0}).allSatisfy({$0.isFinite && $0>=0 && $0<=c.len}),(c.gainDb.map{$0.isFinite && $0>=(-36) && $0<=6} ?? true) else {throw fail("Некорректный клип.")}
            }
        }
    }
    static func regularFile(_ u:URL)throws {
        let values=try u.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
        guard values.isRegularFile==true,values.isSymbolicLink != true else {throw fail("Аудиофайл или манифест отсутствует либо является ссылкой.")}
    }
    static func realDirectory(_ u:URL)throws {
        let values=try u.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        guard values.isDirectory==true,values.isSymbolicLink != true else {throw fail("Папка проекта недоступна либо является ссылкой.")}
    }
    static func save(_ project:StudioProject,voiceID:String?,to target:URL,overwrite:Bool,resolve:(String)->URL,resolveVideo:((StudioVideo)->URL)?=nil)throws {
        try validate(project)
        guard target.pathExtension.lowercased()=="sinvox" else {throw fail("Расширение проекта должно быть .sinvox.")}
        let fm=FileManager.default
        let staging=target.deletingLastPathComponent().appendingPathComponent(".sinvox-save-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:staging)}
        let media=staging.appendingPathComponent("Media",isDirectory:true)
        try fm.createDirectory(at:media,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        for id in Set(project.tracks.flatMap{$0.clips.map{$0.id}}) {
            let source=resolve(id);try regularFile(source)
            try fm.copyItem(at:source,to:media.appendingPathComponent(try assetName(id)))
        }
        if let video=project.video {
            guard let resolver=resolveVideo else{throw fail("Видео проекта недоступно.")}
            let source=resolver(video);try regularFile(source);try fm.copyItem(at:source,to:media.appendingPathComponent(video.fileName))
        }
        let data=try JSONEncoder().encode(StudioDocument(version:1,project:project,voiceID:voiceID))
        let manifest=staging.appendingPathComponent("Project.json")
        try data.write(to:manifest,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:manifest.path)
        if fm.fileExists(atPath:target.path) {
            guard overwrite else {throw fail("Файл уже существует.")}
            try realDirectory(target)
            // Replace only a real, previously recognized SinVox document.
            let old=target.appendingPathComponent("Project.json");try regularFile(old)
            let previous=try JSONDecoder().decode(StudioDocument.self,from:Data(contentsOf:old))
            guard previous.version==1 else {throw fail("Неподдерживаемая версия существующего проекта.")}
            _=try fm.replaceItemAt(target,withItemAt:staging,backupItemName:nil,options:[])
        } else {try fm.moveItem(at:staging,to:target)}
    }
    static func load(_ source:URL,library:URL)throws->StudioDocument {
        guard source.pathExtension.lowercased()=="sinvox" else {throw fail("Выберите проект .sinvox.")}
        try realDirectory(source)
        let manifest=source.appendingPathComponent("Project.json"),media=source.appendingPathComponent("Media")
        try regularFile(manifest);try realDirectory(media)
        let size=try manifest.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
        guard size>0,size<=16*1024*1024 else {throw fail("Некорректный размер манифеста.")}
        var document=try JSONDecoder().decode(StudioDocument.self,from:Data(contentsOf:manifest))
        guard document.version==1 else {throw fail("Неподдерживаемая версия проекта.")}
        try validate(document.project)
        let fm=FileManager.default
        var mapping=[String:String](),created=[URL]()
        do {
            for id in Set(document.project.tracks.flatMap{$0.clips.map{$0.id}}) {
                let input=media.appendingPathComponent(try assetName(id))
                try regularFile(input)
                let newID=UUID().uuidString,dest=library.appendingPathComponent(newID+".wav")
                try fm.copyItem(at:input,to:dest);created.append(dest);mapping[id]=newID
            }
            for t in document.project.tracks.indices {
                for c in document.project.tracks[t].clips.indices {
                    let id=document.project.tracks[t].clips[c].id
                    guard let new=mapping[id] else {throw fail("Не найден аудиоклип.")}
                    document.project.tracks[t].clips[c].id=new
                }
            }
            if let video=document.project.video {
                let source=media.appendingPathComponent(video.fileName);try regularFile(source)
                let copy=StudioVideo(id:UUID().uuidString,name:video.name,ext:video.ext,duration:video.duration)
                let target=library.appendingPathComponent(copy.fileName)
                try fm.copyItem(at:source,to:target);created.append(target);document.project.video=copy
            }
            document.project.selected=0
            return document
        } catch {
            for item in created {try? fm.removeItem(at:item)}
            throw error
        }
    }
}
