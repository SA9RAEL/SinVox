async function verifyEditing(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 const near=(a,b)=>Math.abs(a-b)<.01
 for(let i=0;i<100&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,30))
 check(ready,'initialized')
 const t=tracks[0];speed.value='1';library.settings.crossfade=true;library.settings.magnet=true
 const a={id:'fixture-a',at:0,in:0,len:2,name:'A',gainDb:0,fadeIn:.5},b={id:'fixture-b',at:1.5,in:0,len:2,name:'B'}
 t.clips=[a,b];tracks.slice(1).forEach(x=>x.clips=[]);t.vol=1;t.flags=[false,false];t.eq=[0,0,0]
 const f=clipFades(a,t),g=clipFades(b,t)
 check(near(f.fadeIn,.5)&&near(f.fadeOut,.5)&&near(g.fadeIn,.5),'auto crossfade')
 check(near(envelope(f,2,.25),.5)&&near(envelope(f,2,1.75),.5),'envelope')
 library.settings.crossfade=false;check(clipFades(a,t).fadeOut===0,'crossfade toggle')
 library.settings.crossfade=true
 const contained={id:'contained',at:.5,in:0,len:.2,name:'Layer'};t.clips=[a,contained]
 check(clipFades(a,t).fadeOut===0&&clipFades(contained,t).fadeIn===0,'contained clip not auto-faded')
 t.clips=[a,b];span=5;offset=4;library.settings.snap='0'
 check(near(magnetic(1.51,t,a,1000,'move'),1.5),'magnet edge')
 check(near(magnetic(1.51,t,a,1000,'move',true),1.51),'alt bypass')
 for(const id of ['fixture-a','fixture-b']){
  const buf=ctx.createBuffer(1,ctx.sampleRate*2,ctx.sampleRate)
  buf.getChannelData(0).fill(.1);buffers.set(id,buf)
 }
 t.clips=[a];a.gainDb=-6;a.fadeOut=.5;library.settings.hz='48000';loop.enabled=false
 let wav=await mixWav(false)
 const sample=x=>{const n=44+4*Math.floor(x*48000);let v=wav.charCodeAt(n)|(wav.charCodeAt(n+1)<<8);return (v>32767?v-65536:v)/32767}
 check(Math.abs(sample(.25))<Math.abs(sample(1))*.65,'offline fade-in')
 check(Math.abs(sample(1.75))<Math.abs(sample(1))*.65,'offline fade-out')
 check(Math.abs(sample(1))>.02,'non-empty offline audio')
 a.gainDb=0;const normal=await mixWav(false)
 const n=44+4*48000
 let norm=normal.charCodeAt(n)|(normal.charCodeAt(n+1)<<8);if(norm>32767)norm-=65536
 check(Math.abs(sample(1))*32767/Math.abs(norm)>.48&&Math.abs(sample(1))*32767/Math.abs(norm)<.53,'clip gain -6dB')
 draw();check(t.lane.querySelectorAll('.fade-handle').length===2,'fade handles')
 const before=tracks.length;addTrack();check(tracks.length===before+1&&channel.options.length===before+1,'new track')
 const extra=tracks.at(-1);extra.name='FX test';extra.clips.push({id:'fixture-a',at:3,in:0,len:1,name:'Extra'});rebuildTracks();draw()
 check(tracks.at(-1).name==='FX test'&&tracks.at(-1).lane.querySelectorAll('.clip').length===1,'dynamic track layout')
 removeTrack(tracks.at(-1));check(tracks.length===before,'remove track')
 undo();check(tracks.length===before+1&&tracks.at(-1).name==='FX test','undo track deletion')
 markers=[{id:'m1',name:'Scene',start:.2,end:1.5,color:'#66aabb'}];draw()
 check(tracks[0].lane.querySelectorAll('.marker-region').length===1,'visible region')
 const snap=snapshot();load(snap);check(tracks.length===before+1&&markers[0].name==='Scene'&&near(markers[0].end,1.5),'marker and track restore')
 check(snapshot().tracks.at(-1).name==='FX test','named track saved')
 // Real WKWebView layout: start above the music event and sweep upward.
 const clipFor=(n)=>({id:'fixture-a',at:.5,in:0,len:1.2,name:n})
 const voiceClip=clipFor('voice'),musicClip=clipFor('music'),bgClip=clipFor('background')
 tracks[0].clips=[voiceClip];tracks[1].clips=[musicClip];tracks[2].clips=[bgClip];view=0;span=5;setVerticalZoom(64);draw()
 const lane0=tracks[0].lane,lane1=tracks[1].lane,lane2=tracks[2].lane
 const r0=lane0.querySelector('.clip').getBoundingClientRect(),r1=lane1.querySelector('.clip').getBoundingClientRect(),r2=lane2.querySelector('.clip').getBoundingClientRect()
 const m=lane1.getBoundingClientRect(),mid=(r0.left+r0.right)/2
 const event=(type,x,y)=>new PointerEvent(type,{bubbles:true,cancelable:true,button:0,buttons:type==='pointerup'?0:1,clientX:x,clientY:y,pointerId:23})
 const sweep=(el,x,y,endX,endY)=>{el.dispatchEvent(event('pointerdown',x,y));window.dispatchEvent(event('pointermove',endX,endY));window.dispatchEvent(event('pointerup',endX,endY))}
 sweep(lane1,mid,(m.top+r1.top)/2,r0.left+1,r0.top+1)
 check(getClipSelection().length===1&&getClipSelection()[0]===voiceClip,'upward marquee selects voice only')
 sweep(lane0,r0.left-2,r0.top-2,r0.right-1,r2.bottom-1)
 check(getClipSelection().length===3,'marquee across all three tracks')
 sweep(lane1,r1.right+3,r1.bottom+2,r1.left+1,r1.top+1)
 check(getClipSelection().length===1&&getClipSelection()[0]===musicClip,'reverse marquee music only')
 tracks[1].clips=[];draw()
 const add=lane1.querySelector('button'),ab=add.getBoundingClientRect()
 sweep(add,(ab.left+ab.right)/2,(ab.top+ab.bottom)/2,r0.left+1,r0.top+1)
 check(getClipSelection().includes(voiceClip)&&!getClipSelection().includes(bgClip),'drag from empty lane import control')
 send('testOK','EDITING OK: clip fades/gain/crossfade, magnetic edges, export, dynamic tracks, undo and markers')
}
verifyEditing().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
