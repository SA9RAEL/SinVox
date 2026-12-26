import Foundation

/// The editable checkout and installed app use the same backend API.
/// A standalone build includes Python and packages inside its bundle; all
/// mutable data stays outside of the bundle, preserving code signatures.
struct RuntimePaths {
    let data:URL
    let backend:URL
    let python:URL
    let home:URL?
    static func source(_ root:URL)->RuntimePaths{
        .init(data:root,backend:root,python:root.appendingPathComponent(".venv/bin/python"),home:nil)
    }
    static func discover(_ bundle:Bundle = .main)->RuntimePaths{
        let original=bundle.bundleURL.deletingLastPathComponent()
        guard let resources=bundle.resourceURL else{return source(original)}
        let runtime=resources.appendingPathComponent("Runtime")
        let python=runtime.appendingPathComponent("bin/python3.13")
        guard FileManager.default.isExecutableFile(atPath:python.path) else{return source(original)}
        let fm=FileManager.default,legacy=fm.homeDirectoryForCurrentUser.appendingPathComponent("SinVox")
        let standard=(fm.urls(for:.applicationSupportDirectory,in:.userDomainMask).first ?? fm.homeDirectoryForCurrentUser).appendingPathComponent("SinVox")
        let data:URL
        if let override=ProcessInfo.processInfo.environment["SINVOX_DATA_ROOT"],override.hasPrefix("/") {
            data=URL(fileURLWithPath:override,isDirectory:true)
        }else if fm.fileExists(atPath:legacy.appendingPathComponent("Library/studio.json").path)||fm.fileExists(atPath:legacy.appendingPathComponent("model/config.json").path){
            data=legacy
        }else{data=standard}
        try? fm.createDirectory(at:data,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        return .init(data:data,backend:resources.appendingPathComponent("Backend"),python:python,home:runtime)
    }
    func process(_ task:Process,script:String,args:[String]=[],unbuffered:Bool=false){
        task.executableURL=python;task.currentDirectoryURL=data
        task.arguments=(unbuffered ? ["-u"]:[])+[backend.appendingPathComponent(script).path]+args
        var env=ProcessInfo.processInfo.environment
        env.removeValue(forKey:"PYTHONPATH");env.removeValue(forKey:"VIRTUAL_ENV")
        if let home=home {env["PYTHONHOME"]=home.path}else{env.removeValue(forKey:"PYTHONHOME")}
        env["PYTHONNOUSERSITE"]="1";env["PYTHONDONTWRITEBYTECODE"]="1"
        env["SINVOX_DATA_ROOT"]=data.path;env["HF_HOME"]=data.appendingPathComponent("models/hf-cache").path;env["HF_HUB_OFFLINE"]="1";env["HF_HUB_DISABLE_TELEMETRY"]="1"
        task.environment=env
    }
}
