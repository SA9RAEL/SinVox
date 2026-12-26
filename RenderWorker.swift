import Foundation

/// One local child per SinVox process; Python retains the loaded MLX model.
final class RenderWorker {
    typealias Completion = (Result<URL, Error>) -> Void
    private var process: Process?
    private var input: Pipe?
    private var output: Pipe?
    private var pending: (id: String, url: URL, callback: Completion)?
    private var data = Data()
    private var idleTimer:Timer?
    private(set) var warm=false
    var isBusy:Bool {pending != nil}
    private let root: URL
    private let runtime:RuntimePaths
    init(root: URL,runtime:RuntimePaths?=nil) { self.root = root;self.runtime=runtime ?? .source(root) }
    private func failure(_ text: String) -> Error { NSError(domain: "SinVox.RenderWorker", code: 1, userInfo:[NSLocalizedDescriptionKey:text]) }
    private func start() throws {
        if let p=process, p.isRunning { return }
        let p = Process(), i = Pipe(), o = Pipe()
        runtime.process(p,script:"render_worker.py",unbuffered:true)
        p.standardInput = i; p.standardOutput = o
        p.standardError = FileHandle.standardError
        data.removeAll()
        o.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let bytes=h.availableData
            if bytes.isEmpty {h.readabilityHandler=nil}
            DispatchQueue.main.async {
                guard let self=self, let p=p, self.process === p else {return}
                self.consume(bytes)
            }
        }
        p.terminationHandler = { [weak self] stopped in
            DispatchQueue.main.async {
                guard let self=self, self.process === stopped else {return}
                self.closePipes()
                self.complete(.failure(self.failure("Локальный MLX-движок завершился. Повторите озвучку.")))
            }
        }
        process=p;input=i;output=o
        do { try p.run() } catch {closePipes();throw error}
    }
    private func consume(_ bytes:Data) {
        data.append(bytes)
        while let e=data.firstIndex(of:10) {
            let line=Data(data[..<e]);data.removeSubrange(...e)
            guard let text=String(data:line,encoding:.utf8), text.hasPrefix("SINVOX_RESULT\t"),
                  let payload=String(text.dropFirst("SINVOX_RESULT\t".count)).data(using:.utf8),
                  let reply=(try? JSONSerialization.jsonObject(with:payload)) as? [String:Any],
                  let job=pending, reply["id"] as? String == job.id else {continue}
            if reply["ok"] as? Bool == true,
               reply["output"] as? String == job.url.path,
               FileManager.default.fileExists(atPath:job.url.path) {
                complete(.success(job.url))
            } else {complete(.failure(failure("Ошибка синтеза. Проверьте образец и точную расшифровку.")))}
        }
        // Ignore abnormal diagnostic output without unbounded growth.
        if data.count > 1_048_576 {data.removeAll()}
    }
    private func complete(_ result: Result<URL,Error>) {
        guard let job=pending else {return}
        pending=nil
        if case .success = result {warm=true}
        job.callback(result)
        if pending==nil,process?.isRunning==true {
            idleTimer?.invalidate()
            idleTimer=Timer.scheduledTimer(withTimeInterval:600,repeats:false){[weak self] _ in self?.unloadIfIdle()}
        }
    }
    func render(text:String, reference:URL, transcript:String, target:URL, language:String?=nil, temperature:Double?=nil, engine:String?=nil, natural:Bool?=nil, clean:String?=nil, completion:@escaping Completion) {
        idleTimer?.invalidate();idleTimer=nil
        guard pending==nil else {completion(.failure(failure("Дождитесь завершения текущего синтеза.")));return}
        do {
            try start()
            let id=UUID().uuidString
            var request:[String:Any]=["op":"render","id":id,"text":text,"reference":reference.path,"transcript":transcript,"output":target.path]
            if let language=language{request["language"]=language};if let temperature=temperature{request["temperature"]=temperature};if let engine=engine{request["engine"]=engine};if let natural=natural{request["natural"]=natural};if let clean=clean{request["clean"]=clean}
            var bytes=try JSONSerialization.data(withJSONObject:request);bytes.append(10)
            guard let i=input else {throw failure("Не удалось подключить MLX.")}
            pending=(id,target,completion)
            do {try i.fileHandleForWriting.write(contentsOf:bytes)}
            catch {complete(.failure(error));shutdown()}
        } catch {completion(.failure(error))}
    }
    private func closePipes() {
        output?.fileHandleForReading.readabilityHandler=nil
        try? input?.fileHandleForWriting.close()
        try? output?.fileHandleForReading.close()
        process=nil;input=nil;output=nil;data.removeAll();warm=false;idleTimer?.invalidate();idleTimer=nil
    }
    @discardableResult func unloadIfIdle()->Bool {guard pending==nil else{return false};shutdown();return true}
    func shutdown() {
        let p=process
        closePipes()
        if let p=p,p.isRunning {p.terminate()}
        complete(.failure(failure("Синтез остановлен.")))
    }
}
