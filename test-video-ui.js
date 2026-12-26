async function verifyVideo(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<150&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,20))
 check(ready,'initialized')
 tab(2);await new Promise(r=>setTimeout(r,80))
 const r=videoSurface.getBoundingClientRect(),x=r.left+r.width/2,y=r.top+r.height/2
 check(nativeVideoDropTarget(x,y,true)===true&&videoSurface.classList.contains('drop-video-target'),'Finder video hover target')
 const token=nativeVideoDropTarget(x,y,false)
 check(typeof token==='string'&&videoJob===token&&!videoSurface.classList.contains('drop-video-target'),'Finder video route starts import')
 send('testVideo',token)
 for(let i=0;i<100&&!videoAsset;i++)await new Promise(r=>setTimeout(r,25))
 check(videoAsset&&videoAsset.duration>.8&&panelIndex===2,'video imported')
 const parsed=parseSRT('1\n00:00:00,100 --> 00:00:00,350\nПервая реплика\n\n2\n00:00:00,600 --> 00:00:00,900\nВторая реплика\n')
 check(parsed.length===2&&Math.abs(parsed[1].start-.6)<.001,'SRT parse')
 check(JSON.stringify(parseSRT(formatSRT(parsed)))===JSON.stringify(parsed),'SRT roundtrip')
 subtitles=parsed;persist();seek(.15);syncVideo(true)
 check(videoCaption.textContent==='Первая реплика','caption at playhead')
 setLoop(false,null);seek(0);toggle()
 for(let i=0;i<100&&!running;i++)await new Promise(r=>setTimeout(r,25))
 check(running,'audio and video sync start')
 let synced=false
 for(let i=0;i<100&&!synced;i++){
  syncVideo(true);await new Promise(r=>setTimeout(r,100));window.fixtureVideoTime=null;send('testProbeVideo')
  for(let j=0;j<10&&window.fixtureVideoTime==null;j++)await new Promise(r=>setTimeout(r,20))
  const expected=Math.min(position(),videoAsset.duration-.035)
  if(window.fixtureVideoTime>=.10&&window.fixtureVideoTime<=videoAsset.duration+.05&&Math.abs(window.fixtureVideoTime-expected)<.30)synced=true
 }
 check(synced,'video clock '+window.fixtureVideoTime+' vs '+position())
 stop();const save=snapshot();load(save);check(videoAsset&&subtitles.length===2,'project video/subtitle state')
 startSubtitleDub();check(aiMode.value==='dub'&&aiLines.querySelectorAll('.ai-row').length===2,'SRT dubbing rows')
 startAIStudio()
 for(let i=0;i<200&&!takesDialog.open;i++)await new Promise(r=>setTimeout(r,30))
 check(takesDialog.open&&readyTakes.length===2&&Math.abs(readyTakes[0].at-.1)<.001&&Math.abs(readyTakes[1].at-.6)<.001,'timed fake dubbing takes')
 const count=tracks.length;insertAllTakes();const track=tracks.at(-1)
 check(tracks.length===count+1&&track.name==='Дубляж SRT'&&Math.abs(track.clips[0].at-.1)<.001&&Math.abs(track.clips[1].at-.6)<.001,'placed into separate dubbing lane')
 send('testOK','VIDEO UI OK: actual video import and playback, SRT roundtrip, captions, project restoration, timed placeholder dub')
}
verifyVideo().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
