import Foundation
import AVFoundation
import CoreVideo
@main struct VideoTest {
 static func main() throws {
  let root=URL(fileURLWithPath:CommandLine.arguments[1])
  try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
  let source=root.appendingPathComponent("fixture.mp4"),audio=root.appendingPathComponent("narration.wav"),target=root.appendingPathComponent("dub.mp4"),extracted=root.appendingPathComponent("audio.m4a")
  let writer=try AVAssetWriter(outputURL:source,fileType:.mp4)
  let input=AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:128,AVVideoHeightKey:72])
  input.expectsMediaDataInRealTime=false
  let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,kCVPixelBufferWidthKey as String:128,kCVPixelBufferHeightKey as String:72])
  guard writer.canAdd(input) else{throw CocoaError(.fileWriteUnknown)}
  writer.add(input);guard writer.startWriting() else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
  writer.startSession(atSourceTime:.zero)
  for i in 0..<24 {
    let deadline=Date().addingTimeInterval(3)
    while !input.isReadyForMoreMediaData && Date()<deadline{Thread.sleep(forTimeInterval:0.01)}
    var pixel:CVPixelBuffer?
    guard CVPixelBufferCreate(kCFAllocatorDefault,128,72,kCVPixelFormatType_32BGRA,nil,&pixel)==kCVReturnSuccess,let frame=pixel else{throw CocoaError(.fileWriteUnknown)}
    CVPixelBufferLockBaseAddress(frame,[]);memset(CVPixelBufferGetBaseAddress(frame),Int32(36+i),CVPixelBufferGetDataSize(frame));CVPixelBufferUnlockBaseAddress(frame,[])
    guard adaptor.append(frame,withPresentationTime:CMTime(value:Int64(i),timescale:24)) else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
  }
  input.markAsFinished();writer.endSession(atSourceTime:CMTime(value:24,timescale:24))
  let sem=DispatchSemaphore(value:0);writer.finishWriting{sem.signal()}
  guard sem.wait(timeout:.now()+10) == .success,writer.status == .completed else{throw writer.error ?? CocoaError(.fileWriteUnknown)}
  let meta=try VideoPreview.inspect(source)
  guard abs(meta.duration-1)<0.08 else{throw VideoRender.fail("Incorrect source duration")}
  let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!,buf=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:48000)!
  buf.frameLength=48000;for i in 0..<48000{buf.floatChannelData![0][i]=Float(0.03*sin(2*Double.pi*437*Double(i)/48000))}
  do{let f=try AVAudioFile(forWriting:audio,settings:format.settings);try f.write(from:buf)}
  let fast=try VideoRender.mux(video:source,audio:audio,to:target,cancel:{false})
  func compressedFrames(_ url:URL)throws->[Data]{
    let asset=AVURLAsset(url:url),track=asset.tracks(withMediaType:.video).first!,reader=try AVAssetReader(asset:asset)
    let output=AVAssetReaderTrackOutput(track:track,outputSettings:nil);reader.add(output)
    guard reader.startReading() else{throw reader.error ?? CocoaError(.fileReadUnknown)}
    var frames=[Data]()
    while let sample=output.copyNextSampleBuffer(){if let block=CMSampleBufferGetDataBuffer(sample){let length=CMBlockBufferGetDataLength(block);var data=Data(count:length);let result=data.withUnsafeMutableBytes{CMBlockBufferCopyDataBytes(block,atOffset:0,dataLength:length,destination:$0.baseAddress!)};guard result==kCMBlockBufferNoErr else{throw CocoaError(.fileReadUnknown)};frames.append(data)}}
    return frames
  }
  let originalFrames=try compressedFrames(source),exportedFrames=try compressedFrames(target)
  guard fast,!originalFrames.isEmpty,originalFrames==exportedFrames else{throw VideoRender.fail("Fast remux did not preserve the compressed video frames.")}
  print("Fast MP4 remux: \(originalFrames.count) byte-identical compressed video frames; hardware encoders \(VideoRender.hardwareEncoders())")
  let final=AVURLAsset(url:target)
  guard !final.tracks(withMediaType:.audio).isEmpty,!final.tracks(withMediaType:.video).isEmpty,abs(CMTimeGetSeconds(final.duration)-1)<0.1 else{throw VideoRender.fail("Output tracks missing")}
  try VideoRender.extractAudio(from:target,to:extracted,cancel:{false})
  let extractedAudio=try AVAudioFile(forReading:extracted)
  guard extractedAudio.length>1000 else{throw VideoRender.fail("No extracted audio")}
  let lib=root.appendingPathComponent("Library");try FileManager.default.createDirectory(at:lib,withIntermediateDirectories:true)
  let project=StudioProject(name:"Video fixture",text:"Caption",selected:0,speed:"1",span:5,view:0,loop:nil,tracks:[.init(clips:[],color:"#123456",flags:[false,false],eq:[0,0,0],vol:1)],video:meta,subtitles:[.init(start:0.1,end:0.8,text:"Caption")])
  let package=root.appendingPathComponent("Video.sinvox")
  try ProjectPackage.save(project,voiceID:nil,to:package,overwrite:false,resolve:{_ in audio},resolveVideo:{_ in source})
  let restored=try ProjectPackage.load(package,library:lib).project
  guard let restoredVideo=restored.video,restoredVideo.id != meta.id,restored.subtitles?.first?.text=="Caption",FileManager.default.fileExists(atPath:lib.appendingPathComponent(restoredVideo.fileName).path) else{throw VideoRender.fail("Video project roundtrip failed")}
  print("Synthetic MP4 inspected, muxed with synthetic audio, audio extracted, video and subtitles transferred in .sinvox.")
 }
}
