async function verifyMicFontStems(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<100&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,30))
 check(ready,'initialized')
 changeScriptFont(0);const size=parseFloat(getComputedStyle(script).fontSize)
 check(Math.abs(size-parseFloat(getComputedStyle(rec).fontSize))<1,'default script size matches record sample')
 changeScriptFont(20);check(parseFloat(getComputedStyle(script).fontSize)>size*1.19&&library.settings.scriptFont===120,'font enlarge')
 changeScriptFont(-100);check(library.settings.scriptFont===80&&scriptFontMinus.disabled,'font minimum')
 changeScriptFont(1000);check(library.settings.scriptFont===180&&scriptFontPlus.disabled,'font maximum')
 changeScriptFont(0);check(library.settings.scriptFont===100,'font reset')
 await receive('record','track');check(captureMode==='track'&&recordTrack.textContent==='■','track recording state')
 await receive('recordStopped','track');check(!captureMode&&recordTrack.textContent==='●','stopped state')
 const summary=JSON.stringify({duration:3.6,sampleRate:48000,numberOfChannels:1,start:0,end:3.6,peaks:[[.1,.2,.1,.2]]})
 await receive('audioMeta',0,'record-fixture',summary,'Recorded',1.2)
 const t=tracks[0],c=t.clips.find(x=>x.id==='record-fixture')
 check(c&&Math.abs(c.at-1.2)<.01,'recording inserted at playhead')
 const count=tracks.length;splitJob={job:'fixture',clip:c,track:t,mode:'both'}
 await receive('stemsDone','fixture','vocals-fixture',summary,'bed-fixture',summary)
 check(tracks.length===count+1&&tracks[0].clips.some(x=>x.id==='vocals-fixture')&&tracks.at(-1).clips[0].id==='bed-fixture','separate voice and music')
 const c2=tracks[0].clips.find(x=>x.id==='vocals-fixture');const total=tracks.length
 splitJob={job:'minus',clip:c2,track:tracks[0],mode:'instrumental'}
 await receive('stemsDone','minus','vv',summary,'minus-only',summary)
 check(tracks.length===total&&tracks[0].clips.some(x=>x.id==='minus-only'),'instrumental only does not add a vocal track')
 send('testOK','MIC FONT STEMS OK: default, size bounds/reset, record state and placement, separated tracks')
}
verifyMicFontStems().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
