import Foundation
import AVFoundation
import AudioToolbox

struct AudioUnitChoice:Codable {
    struct Setting:Codable {let address:String;let name:String;let min:Float;let max:Float;var value:Float}
    let type:UInt32,subtype:UInt32,manufacturer:UInt32
    var name:String
    var parameters:[Setting]?
    var key:String {"\(type):\(subtype):\(manufacturer)"}
    var description:AudioComponentDescription{.init(componentType:type,componentSubType:subtype,componentManufacturer:manufacturer,componentFlags:0,componentFlagsMask:0)}
    func validate()throws {
        guard type==kAudioUnitType_Effect,name.count<=256,(parameters?.count ?? 0)<=128,
          (parameters ?? []).allSatisfy({UInt64($0.address) != nil && $0.name.count<=256 && $0.value.isFinite && $0.min.isFinite && $0.max.isFinite && $0.min<=$0.max}) else{
            throw NSError(domain:"SinVox.AudioUnits",code:1,userInfo:[NSLocalizedDescriptionKey:"Некорректный Audio Unit."])
        }
    }
}
enum AudioUnitCatalog {
    static func fail(_ text:String)->Error{NSError(domain:"SinVox.AudioUnits",code:1,userInfo:[NSLocalizedDescriptionKey:text])}
    static func list()->[AudioUnitChoice]{
        let query=AudioComponentDescription(componentType:kAudioUnitType_Effect,componentSubType:0,componentManufacturer:0,componentFlags:0,componentFlagsMask:0)
        return AVAudioUnitComponentManager.shared().components(matching:query).map{ c in
            let d=c.audioComponentDescription
            return AudioUnitChoice(type:d.componentType,subtype:d.componentSubType,manufacturer:d.componentManufacturer,name:c.manufacturerName+" · "+c.name,parameters:nil)
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }
    /// Call from a background thread. The system may complete plug-in
    /// instantiation on the main thread. Never auto-load unapproved projects.
    static func instantiate(_ choice:AudioUnitChoice)throws ->AVAudioUnit {
        try choice.validate()
        guard let actual=list().first(where:{$0.key==choice.key}) else {throw fail("Audio Unit не установлен на этом Mac.")}
        let semaphore=DispatchSemaphore(value:0),lock=NSLock()
        var result:Result<AVAudioUnit,Error>?
        AVAudioUnit.instantiate(with:actual.description,options:[]){unit,error in
            lock.lock();defer{lock.unlock()}
            if let unit=unit {result = .success(unit)}
            else{result = .failure(error ?? fail("Не удалось загрузить Audio Unit."))}
            semaphore.signal()
        }
        guard semaphore.wait(timeout:.now()+15) == .success else{throw fail("Audio Unit не ответил за 15 секунд.")}
        lock.lock();defer{lock.unlock()}
        guard let loaded=result else{throw fail("Audio Unit не загрузился.")}
        return try loaded.get()
    }
    static func parameterInfo(_ unit:AVAudioUnit)->[AudioUnitChoice.Setting]{
        Array((unit.auAudioUnit.parameterTree?.allParameters ?? []).filter{
            $0.minValue.isFinite && $0.maxValue.isFinite && $0.minValue<$0.maxValue && $0.value.isFinite
        }.prefix(128)).map{
            .init(address:String($0.address),name:$0.displayName,min:$0.minValue,max:$0.maxValue,value:$0.value)
        }
    }
    static func configure(_ unit:AVAudioUnit,choice:AudioUnitChoice)throws{
        try choice.validate()
        for setting in choice.parameters ?? []{
            guard let address=UInt64(setting.address),let p=unit.auAudioUnit.parameterTree?.parameter(withAddress:address) else {continue}
            p.value=min(p.maxValue,max(p.minValue,setting.value))
        }
    }
    static func prepare(_ plan:PreviewPlan,approved:Set<String>,cancel:()->Bool={false})throws->[Int:AVAudioUnit]{
        var units=[Int:AVAudioUnit]()
        for (i,t) in plan.tracks.enumerated(){
            guard let choice=t.fx?.plugin else {continue}
            guard approved.contains(choice.key) else {throw fail("Подтвердите подключение Audio Unit в панели эффектов.")}
            if cancel(){throw fail("Загрузка отменена.")}
            let unit=try instantiate(choice);try configure(unit,choice:choice);units[i]=unit
        }
        return units
    }
}
