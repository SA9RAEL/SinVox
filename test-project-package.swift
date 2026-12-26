import Foundation
@main struct ProjectPackageTest {
 static func main() throws {
   let fm=FileManager.default,root=fm.temporaryDirectory.appendingPathComponent("SinVox-project-"+UUID().uuidString)
   let lib=root.appendingPathComponent("Library")
   try fm.createDirectory(at:lib,withIntermediateDirectories:true);defer {try? fm.removeItem(at:root)}
   let id=UUID().uuidString,input=lib.appendingPathComponent(id+".wav")
   try Data(repeating:0,count:100).write(to:input)
   let track=StudioProject.Track(clips:[.init(id:id,at:0,start:0.2,len:1,name:"clip",fadeIn:0.2,fadeOut:0.3,gainDb:-6)],color:"#123456",flags:[false,false],eq:[0,0,0],vol:0.8)
   let p=StudioProject(name:"Test",text:"Test script",selected:1,speed:"1",span:5,view:0,loop:.init(enabled:true,range:[0.5,1.5]),tracks:[track,track,track,track],markers:[.init(id:"m1",name:"Scene",start:0.25,end:1.25,color:"#66aabb")])
   let doc=root.appendingPathComponent("Test.sinvox")
   try ProjectPackage.save(p,voiceID:"demo",to:doc,overwrite:false){_ in input}
   let result=try ProjectPackage.load(doc,library:lib)
   precondition(result.voiceID=="demo" && result.project.loop?.range==[0.5,1.5] && result.project.text==p.text && result.project.tracks[0].clips[0].fadeIn==0.2 && result.project.tracks[0].clips[0].gainDb == -6 && result.project.tracks.count==4 && result.project.markers?.first?.name=="Scene")
   let new=result.project.tracks[0].clips[0].id
   precondition(new != id && result.project.tracks[1].clips[0].id==new)
   let media=try fm.contentsOfDirectory(atPath:doc.appendingPathComponent("Media").path)
   precondition(media==[id+".wav"])
   do {try ProjectPackage.save(p,voiceID:nil,to:doc,overwrite:false){_ in input};fatalError("Overwrite not blocked")}catch {}
   print("Portable project roundtrip, media deduplication, loop, clean import and overwrite guard passed.")
 }
}
