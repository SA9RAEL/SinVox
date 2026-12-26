import Foundation
import AVFoundation
import AudioToolbox

struct StudioFX: Codable {
    var frequency:[Double]=[180,1200,6500]
    var bandwidth:Double=1
    var compressor:Bool=false
    var threshold:Double = -20
    var headroom:Double=5
    var attack:Double=0.01
    var release:Double=0.15
    var limiter:Bool=false
    var limiterGain:Double=0
    var delay:Bool=false
    var delayTime:Double=0.25
    var delayFeedback:Double=25
    var delayMix:Double=15
    var reverb:Bool=false
    var reverbMix:Double=15
    var noiseGate:Bool=false
    var gateThreshold:Double = -48
    var gateRatio:Double=3
    var deesser:Bool?=nil
    var deessFrequency:Double?=nil
    var deessThreshold:Double?=nil
    var duck:Bool?=nil
    var duckDb:Double?=nil
    var duckThreshold:Double?=nil
    var plugin:AudioUnitChoice?=nil
    func validate() throws {
        if let plugin=plugin {try plugin.validate()}
        func valid(_ v:Double,_ a:Double,_ b:Double)->Bool {v.isFinite && (a...b).contains(v)}
        guard frequency.count==3,frequency.allSatisfy({valid($0,30,16000)}),valid(bandwidth,0.25,4),
            valid(threshold,-40,0),valid(headroom,0.1,40),valid(attack,0.0001,0.2),valid(release,0.01,3),
            valid(limiterGain,-12,12),valid(delayTime,0.01,2),valid(delayFeedback,0,85),valid(delayMix,0,100),valid(reverbMix,0,100),
            valid(gateThreshold,-80,-10),valid(gateRatio,1,12),valid(deessFrequency ?? 6000,3000,10000),valid(deessThreshold ?? -28,-60,-6),valid(duckDb ?? -12,-30,0),valid(duckThreshold ?? -42,-65,-15) else {
            throw NSError(domain:"SinVox.Effects",code:1,userInfo:[NSLocalizedDescriptionKey:"Некорректные параметры студийных эффектов."])
        }
    }
}
final class StudioEffectChain {
    let dynamics:AVAudioUnitEffect
    let limiter:AVAudioUnitEffect
    let deesser:AVAudioUnitEffect
    let delay=AVAudioUnitDelay()
    let reverb=AVAudioUnitReverb()
    private var plugin:AVAudioUnit?
    init(){
        dynamics=AVAudioUnitEffect(audioComponentDescription:AudioComponentDescription(componentType:kAudioUnitType_Effect,componentSubType:kAudioUnitSubType_DynamicsProcessor,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0))
        deesser=AVAudioUnitEffect(audioComponentDescription:AudioComponentDescription(componentType:kAudioUnitType_Effect,componentSubType:kAudioUnitSubType_MultiBandCompressor,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0))
        limiter=AVAudioUnitEffect(audioComponentDescription:AudioComponentDescription(componentType:kAudioUnitType_Effect,componentSubType:kAudioUnitSubType_PeakLimiter,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0))
        reverb.loadFactoryPreset(.mediumRoom)
    }
    func attach(to engine:AVAudioEngine,after input:AVAudioNode,before output:AVAudioNode,plugin:AVAudioUnit?=nil){
        self.plugin=plugin
        [dynamics,deesser,delay,reverb,limiter].forEach{engine.attach($0)}
        engine.connect(input,to:dynamics,format:nil)
        engine.connect(dynamics,to:deesser,format:nil)
        engine.connect(deesser,to:delay,format:nil)
        engine.connect(delay,to:reverb,format:nil)
        if let plug=plugin {
            engine.attach(plug);engine.connect(reverb,to:plug,format:nil);engine.connect(plug,to:limiter,format:nil)
        }else{engine.connect(reverb,to:limiter,format:nil)}
        engine.connect(limiter,to:output,format:nil)
    }
    private func set(_ unit:AVAudioUnitEffect,_ id:AudioUnitParameterID,_ value:Double) throws {
        let status=AudioUnitSetParameter(unit.audioUnit,id,kAudioUnitScope_Global,0,Float(value),0)
        guard status==noErr else{throw NSError(domain:"SinVox.Effects",code:Int(status),userInfo:[NSLocalizedDescriptionKey:"Audio Unit не принял параметр эффекта."])}
    }
    func apply(_ fx:StudioFX,eq:AVAudioUnitEQ) throws {
        try fx.validate()
        if let choice=fx.plugin {guard let plug=plugin else {throw AudioUnitCatalog.fail("Audio Unit не загружен.")};try AudioUnitCatalog.configure(plug,choice:choice)}
        for i in 0..<3 {eq.bands[i].frequency=Float(fx.frequency[i]);eq.bands[i].bandwidth=Float(fx.bandwidth)}
        try set(dynamics,kDynamicsProcessorParam_Threshold,fx.compressor ? fx.threshold : 20)
        try set(dynamics,kDynamicsProcessorParam_HeadRoom,fx.compressor ? fx.headroom:40)
        try set(dynamics,kDynamicsProcessorParam_AttackTime,fx.attack)
        try set(dynamics,kDynamicsProcessorParam_ReleaseTime,fx.release)
        try set(dynamics,kDynamicsProcessorParam_ExpansionThreshold,fx.gateThreshold)
        try set(dynamics,kDynamicsProcessorParam_ExpansionRatio,fx.noiseGate ? fx.gateRatio:1)
        dynamics.bypass = !fx.compressor && !fx.noiseGate
        if fx.deesser == true {
            try set(deesser,kMultibandCompressorParam_Crossover1,180)
            try set(deesser,kMultibandCompressorParam_Crossover2,1500)
            try set(deesser,kMultibandCompressorParam_Crossover3,fx.deessFrequency ?? 6000)
            for id in [kMultibandCompressorParam_Threshold1,kMultibandCompressorParam_Threshold2,kMultibandCompressorParam_Threshold3] {try set(deesser,id,0)}
            for id in [kMultibandCompressorParam_Headroom1,kMultibandCompressorParam_Headroom2,kMultibandCompressorParam_Headroom3] {try set(deesser,id,40)}
            try set(deesser,kMultibandCompressorParam_Threshold4,fx.deessThreshold ?? -28)
            try set(deesser,kMultibandCompressorParam_Headroom4,3)
            try set(deesser,kMultibandCompressorParam_AttackTime,0.003)
            try set(deesser,kMultibandCompressorParam_ReleaseTime,0.08)
        }
        deesser.bypass=fx.deesser != true
        try set(limiter,kLimiterParam_PreGain,fx.limiterGain)
        limiter.bypass = !fx.limiter
        delay.delayTime=fx.delayTime;delay.feedback=Float(fx.delayFeedback);delay.lowPassCutoff=8000;delay.wetDryMix=fx.delay ? Float(fx.delayMix):0
        reverb.wetDryMix=fx.reverb ? Float(fx.reverbMix):0
    }
}
