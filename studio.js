const icon=path=>'<svg viewBox="0 0 24 24"><path d="'+path+'"/></svg>'
const mic=icon('M9 5a3 3 0 0 1 6 0v8a3 3 0 0 1-6 0ZM5 11v2a7 7 0 0 0 14 0v-2M12 20v3M9 23h6')
const wave=icon('M2 10v4M7 6v12M12 2v20M17 5v14M22 10v4')
rec.innerHTML=mic+'<span class=rec-full>Записать</span><span class=rec-short>Записать</span>'
const send=(...args)=>webkit.messageHandlers.studio.postMessage(args.map(String))
const ctx=new AudioContext(), profiles=[['Milena · демо','Сегодня прекрасный день для прогулки по городу.','demo']]
let selected=0,span=5,offset=0,start=0,running=false
const palette=['#75adff','#af8cff','#818aff','#6dc8b1','#dc9d5b','#d47aab','#8bb8c7']
const names=['Голос','Музыка','Фон']
const signedDb=n=>n>0?'+'+Number(n).toFixed(1):Number(n).toFixed(1)
const faderDb=g=>g<=0?-60:Math.min(6,Math.max(-60,20*Math.log10(g)))
const faderGain=db=>db<=-60?0:Math.pow(10,Math.min(6,db)/20)
const faderPercent=db=>100*(db+60)/66
let nativeTrackMeters=null
const defaultFX=()=>({frequency:[180,1200,6500],bandwidth:1,compressor:false,threshold:-20,headroom:5,attack:.01,release:.15,limiter:false,limiterGain:0,delay:false,delayTime:.25,delayFeedback:25,delayMix:15,reverb:false,reverbMix:15,noiseGate:false,gateThreshold:-48,gateRatio:3,deesser:false,deessFrequency:6000,deessThreshold:-28,duck:false,duckDb:-12,duckThreshold:-42,plugin:null})
const trackFX=t=>({...defaultFX(),...(t.fx||{})})
let auOptions=[],auJob=null,auLoading=false

const trackIcons=[mic,icon('M9 18V5l11-2v12M9 18a3 2.5 0 1 1-6 0a3 2.5 0 1 1 6 0M20 15a3 2.5 0 1 1-6 0a3 2.5 0 1 1 6 0M9 9l11-2'),icon('M3 10v4M7 7v10M12 4v16M17 7v10M21 10v4')]
let armedTrack=0,captureMode=null,capturePending=false,captureSaving=false,captureInfo=null,capturePeaks=[],voiceDraft=null,pendingVoiceDraft=null,liveRecordElement=null,liveRecordPaintKey=""
const tracks=[]
const defaultTrack=(i)=>({name:names[i]||'Дорожка '+(i+1),nameCustomized:false,clips:[],color:palette[i%palette.length],vol:.8,flags:[false,false],eq:[0,0,0],fx:defaultFX()})
const safeText=v=>{const x=document.createElement('span');x.textContent=v;return x.innerHTML}
function rebuildTracks(states=tracks.map(({name,nameCustomized,clips,color,vol,flags,eq,fx})=>({name,nameCustomized,clips,color,vol,flags,eq,fx}))){
 const previous=channel.selectedIndex
 mix.replaceChildren();timeline.querySelectorAll('.track,.lane').forEach(x=>x.remove());channel.replaceChildren()
 tracks.splice(0,tracks.length,...states.map((v,i)=>({...defaultTrack(i),...v,i})))
 timeline.style.setProperty('--track-count',tracks.length)
 tracks.forEach((t,i)=>{
  let label=(trackIcons[i]||wave)+' <span '+(t.nameCustomized?'data-user-text':'data-track-default')+'>'+safeText(t.name)+'</span>'
  let buttons='<div class=mini>'+['M','S'].map((x,j)=>'<button class="b'+i+j+(t.flags[j]?' on':'')+'" data-action="'+(j===0?'mute':'solo')+'" aria-label="'+(j===0?'Mute':'Solo')+'" aria-pressed="'+t.flags[j]+'" onclick="switcher('+i+','+j+')">'+x+'</button>').join('')
  mix.insertAdjacentHTML('beforeend',`<div class=channel><div class=mixer-channel-heading>${label}</div><div class="meter grow"><div class=db>${[6,0,-6,-12,-24,-36,-60].map(x=>'<span style="bottom:'+faderPercent(x)+'%">'+(x===-60?'−∞':x>0?'+'+x:String(x).replace('-','−'))+' –</span>').join('')}</div><input class="vertical v${i}" type=range min=-60 max=6 step=.1 value="${faderDb(t.vol)}" aria-label="Track fader dB" oninput="volume(${i},this.value)" ondblclick="volume(${i},0)"><div class=bars><div class=bar><b></b></div><div class=bar><b></b></div></div></div><div class="track-level-readout" data-fader="${i}">${t.vol<=0?"−∞":signedDb(faderDb(t.vol))} dB</div><div class="track-peak-readout" data-peak="${i}">−∞ dBFS</div><div class="track-clip-readout" data-clip-gain="${i}">CLIP —</div>${buttons}<button onclick="channel.selectedIndex=${i};tab(1)">FX</button></div></div>`)
  timeline.insertAdjacentHTML('beforeend',`<div class=track data-track-index="${i}"><div class=row><button class="bare drop" title="Меню дорожки" onclick="armRecordingTrack(${i});trackMenu(this,${i})">${label}</button><span class=grow></span>${buttons}<button class=arm-record data-arm="${i}" title="Запись на дорожку" aria-label="Запись на дорожку" aria-pressed="false" onclick="toggleLaneRecording(${i})">●</button></div></div><input type=range min=-60 max=6 step=.1 value="${faderDb(t.vol)}" class=v${i} oninput="volume(${i},this.value)" ondblclick="volume(${i},0)" style="--v:${faderPercent(faderDb(t.vol))}%"></div><div class=lane data-lane-index="${i}"><button class=bare onclick="event.stopPropagation();send('open',${i})">＋ Добавить аудио</button><canvas hidden></canvas></div>`)
  mix.lastElementChild.querySelector('.mixer-channel-heading').title=t.name;
  t.lane=timeline.querySelectorAll('.lane')[i];t.lane.previousElementSibling.querySelector('.drop').title=t.name;channel.add(new Option(t.name))
  const header=t.lane.previousElementSibling
  header.oncontextmenu=e=>{e.preventDefault();e.stopPropagation();armRecordingTrack(i);trackMenu(header.querySelector('.drop'),i)}
 })
 channel.selectedIndex=Math.max(0,Math.min(tracks.length-1,previous));armedTrack=Math.min(Math.max(0,armedTrack),tracks.length-1);updateRecordTarget()
}
rebuildTracks(names.map((_,i)=>defaultTrack(i)))
function addTrack(){
 if(tracks.length>=64)return flash('64 дорожки — лимит этой сборки')
 checkpoint();tracks.push(defaultTrack(tracks.length));rebuildTracks();tab(panelIndex);draw();persist();tracks.at(-1).lane.scrollIntoView({block:'nearest'});flash('Дорожка добавлена')
}
function renameTrack(t){
 nameTitle.textContent='Переименовать дорожку';titleField.value=t.name
 rename.querySelector('form').onsubmit=e=>{e.preventDefault();const name=titleField.value.trim();if(!name)return;checkpoint();t.name=name;t.nameCustomized=true;rename.close();rebuildTracks();tab(panelIndex);draw();persist()}
 rename.showModal();titleField.select()
}
function removeTrack(t){
 if(captureMode||capturePending||captureSaving||splitJob)return flash('Сначала завершите запись или обработку')
 if(t.i===0)return flash('Основная голосовая дорожка остаётся')
 checkpoint();tracks.splice(t.i,1);chosen=null;rebuildTracks();tab(panelIndex);draw();persist();flash('Дорожка удалена · ⌘Z для отмены')
}
let panelIndex=0,fxSpectrum=null,fxRedraw=null,fxTrackIndex=-1
function tab(n){
 panelIndex=n;mix.hidden=n!==0;masterReadout.hidden=n!==0;fx.hidden=n!==1;videoPanel.hidden=n!==2
 document.querySelectorAll('nav button').forEach((b,i)=>b.classList.toggle('active',i===n))
 if(n!==1){fxSpectrum=null;fxRedraw=null;fxTrackIndex=-1;send('spectrumTrack',-1);if(n===2){updateVideoUI();syncVideo(true)}return}
 let t=tracks[channel.selectedIndex]||tracks[0]
 if(!t)return
 const f=trackFX(t);t.fx=f;fxSpectrum=null;fxTrackIndex=t.i;fxTrackDot.style.background=t.color;send('spectrumTrack',t.i)
 eq.replaceChildren()
 const card=document.createElement('div');card.className='fx-graph-card';const legend=document.createElement('div');legend.className='fx-graph-legend';legend.innerHTML='<span>● '+translateUI('Кривая EQ')+'</span><span>● '+translateUI('Спектр дорожки')+'</span>';card.append(legend)
 const canvas=document.createElement('canvas');canvas.className='eq-graph';canvas.setAttribute('aria-label','EQ L/M/H');canvas.tabIndex=0;card.append(canvas);const status=document.createElement('div');status.className='fx-spectrum-status';card.append(status);eq.append(card)
 const eqFields=[],bandNames=['L','M','H'],bandColors=['#75adff','#af8cff','#63d4ba']
 let eqPoints=[],eqDrag=-1,eqPointer=null,eqBounds=null
 const redraw=()=>{
  const c=prepare(canvas),w=canvas.width,h=canvas.height
  const freq=Float32Array.from({length:180},(_,i)=>30*Math.pow(16000/30,i/179))
  let magn=Float32Array.from(freq,()=>1)
  f.frequency.forEach((hz,i)=>{const bi=ctx.createBiquadFilter();bi.type=['lowshelf','peaking','highshelf'][i];bi.frequency.value=hz;bi.Q.value=1/(2*Math.sinh(Math.LN2*f.bandwidth/2));bi.gain.value=t.eq[i];const m=new Float32Array(freq.length),phase=new Float32Array(freq.length);bi.getFrequencyResponse(freq,m,phase);for(let j=0;j<magn.length;j++)magn[j]*=m[j];bi.disconnect()})
  const light=document.body.dataset.theme==='light',px=w/Math.max(1,canvas.clientWidth),left=28*px,right=w-5*px,top=8*px,bottom=h-20*px
  const xFor=hz=>left+Math.log(hz/30)/Math.log(16000/30)*(right-left)
  const eqY=db=>top+(18-db)/36*(bottom-top);eqBounds={left: left/px,right:right/px,top:top/px,bottom:bottom/px};eqPoints=[]
  c.fillStyle=light?'#eef3fa':'#161b25';c.fillRect(0,0,w,h)
  c.font=(10*px)+'px sans-serif';c.textAlign='right'
  for(const db of [-12,0,12]){const y=eqY(db);c.strokeStyle=db===0?(light?'#9eadc4':'#59657d'):(light?'#d8e1ee':'#303949');c.lineWidth=px;c.beginPath();c.moveTo(left,y);c.lineTo(right,y);c.stroke();c.fillStyle=light?'#51627b':'#a8b5ca';c.fillText((db>0?'+':'')+db,left-4*px,y+3*px)}
  c.textAlign='center'
  for(const hz of [50,100,300,1000,3000,10000]){const x=xFor(hz);c.strokeStyle=light?'#d8e1ee':'#303949';c.beginPath();c.moveTo(x,top);c.lineTo(x,bottom);c.stroke();c.fillStyle=light?'#51627b':'#a8b5ca';c.fillText(hz<1000?hz:hz/1000+'k',x,h-5*px)}
  if(fxSpectrum&&fxSpectrum.length>1&&running){
   const values=fxSpectrum,signalY=db=>bottom-clamp((db+94)/94,0,1)*(bottom-top)
   c.fillStyle=light?'#31a98d35':'#67d9b52b';c.beginPath();c.moveTo(left,bottom);values.forEach((db,i)=>c.lineTo(left+i/(values.length-1)*(right-left),signalY(db)));c.lineTo(right,bottom);c.closePath();c.fill()
   c.strokeStyle=light?'#15936c':'#68d5b1';c.lineWidth=1.6*px;c.beginPath();values.forEach((db,i)=>{const x=left+i/(values.length-1)*(right-left),y=signalY(db);i?c.lineTo(x,y):c.moveTo(x,y)});c.stroke()
  }
  c.strokeStyle=light?'#2865bd':'#92bfff';c.lineWidth=2.2*px;c.beginPath();magn.forEach((v,i)=>{const x=left+i*(right-left)/(magn.length-1),y=clamp(eqY(20*Math.log10(Math.max(.001,v))),top,bottom);i?c.lineTo(x,y):c.moveTo(x,y)});c.stroke()
  f.frequency.forEach((hz,i)=>{
   const x=xFor(hz),y=eqY(t.eq[i]);eqPoints.push({x:x/px,y:y/px,i});
   c.fillStyle=bandColors[i];c.beginPath();c.arc(x,y,(eqDrag===i?8:7)*px,0,2*Math.PI);c.fill();c.lineWidth=px;c.strokeStyle=light?'#23405e':'#121927';c.stroke()
   c.fillStyle='#111927';c.textAlign='center';c.textBaseline='middle';c.font='bold '+(9*px)+'px sans-serif';c.fillText(bandNames[i],x,y+.2*px);c.textBaseline='alphabetic'
  })
  status.textContent=translateUI(!running?'Начните воспроизведение':!livePreview?'Спектр доступен в обычном воспроизведении':fxSpectrum&&fxSpectrum.some(v=>v>-90)?'Спектр дорожки':'Нет сигнала выбранной дорожки')

 }
 function slider(root,label,min,max,step,get,set,unit=''){
  const row=document.createElement('label'),v=document.createElement('small'),input=document.createElement('input')
  row.className='fx-row';row.append(document.createTextNode(label));input.type='range';input.min=min;input.max=max;input.step=step;input.value=get();v.textContent=Number(get()).toFixed(step<1?2:0)+unit;row.append(input,v);root.append(row)
  input.oninput=()=>{set(+input.value);v.textContent=Number(input.value).toFixed(step<1?2:0)+unit;redraw();levels()}
 }
 function group(label,key,controls){
  const root=document.createElement('details'),summary=document.createElement('summary'),toggle=document.createElement('input')
  toggle.type='checkbox';toggle.checked=f[key];toggle.onclick=e=>e.stopPropagation();toggle.onchange=()=>{f[key]=toggle.checked;levels()}
  summary.append(document.createTextNode(label),toggle);root.append(summary);controls(root);eq.append(root)
 }
 const setBand=(i,hz,db)=>{
  if(!Number.isFinite(hz)||!Number.isFinite(db))return
  f.frequency[i]=clamp(Math.round(hz),30,16000);t.eq[i]=clamp(Math.round(db*10)/10,-12,12)
  const fields=eqFields[i];if(fields){fields.hz.value=f.frequency[i];fields.db.value=t.eq[i]}
  redraw();levels()
 }
 const point=(e)=>{const r=canvas.getBoundingClientRect();return {x:e.clientX-r.left,y:e.clientY-r.top}}
 const nearest=(p)=>eqPoints.reduce((best,q)=>Math.hypot(p.x-q.x,p.y-q.y)<(best?.distance??15)?{i:q.i,distance:Math.hypot(p.x-q.x,p.y-q.y)}:best,null)
 canvas.addEventListener('pointerdown',e=>{
  if(e.button!==0||!eqBounds)return
  const hit=nearest(point(e));if(!hit)return
  e.preventDefault();e.stopPropagation();eqDrag=hit.i;eqPointer=e.pointerId;try{canvas.setPointerCapture(e.pointerId)}catch{}
  canvas.style.cursor='grabbing';redraw()
 })
 canvas.addEventListener('pointermove',e=>{
  const p=point(e)
  if(eqDrag<0){canvas.style.cursor=nearest(p)?'grab':'default';return}
  if(e.pointerId!==eqPointer)return
  e.preventDefault();const b=eqBounds,ratio=clamp((p.x-b.left)/Math.max(1,b.right-b.left),0,1)
  setBand(eqDrag,30*Math.pow(16000/30,ratio),18-36*clamp((p.y-b.top)/Math.max(1,b.bottom-b.top),0,1))
 })
 const endDrag=e=>{if(eqDrag<0||e.pointerId!==eqPointer)return;eqDrag=-1;eqPointer=null;canvas.style.cursor='grab';redraw();persist()}
 canvas.addEventListener('pointerup',endDrag);canvas.addEventListener('pointercancel',endDrag);canvas.addEventListener('lostpointercapture',endDrag)
 const bands=document.createElement('div');bands.className='eq-band-grid';eq.append(bands)
 bandNames.forEach((label,i)=>{
  const row=document.createElement('div');row.className='eq-band';row.style.setProperty('--band-color',bandColors[i])
  const tag=document.createElement('b');tag.textContent=label;const hz=document.createElement('input'),db=document.createElement('input')
  for(const [input,min,max,step,value,unit] of [[hz,30,16000,1,f.frequency[i],'Hz'],[db,-12,12,.1,t.eq[i],'dB']]){
   input.type='number';input.min=min;input.max=max;input.step=step;input.value=value;input.dataset.band=String(i);input.dataset.param=unit;input.setAttribute('aria-label',label+' '+unit)
   const field=document.createElement('label');field.className='eq-band-field';field.append(input,document.createTextNode(unit));row.append(field)
   input.addEventListener('change',()=>{if(!input.value.trim()||!Number.isFinite(Number(input.value))){hz.value=f.frequency[i];db.value=t.eq[i];return}setBand(i,Number(hz.value),Number(db.value))})
   input.addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();input.blur()}else if(e.code==='Space')e.stopPropagation()})
  }
  row.prepend(tag);bands.append(row);eqFields[i]={hz,db}
 })
 const reset=document.createElement('button');reset.type='button';reset.className='eq-reset';reset.textContent=translateUI('Сбросить EQ');reset.onclick=()=>{const defaults=defaultFX();f.frequency=defaults.frequency.slice();f.bandwidth=defaults.bandwidth;t.eq=[0,0,0];eqFields.forEach((field,i)=>{field.hz.value=f.frequency[i];field.db.value=0});levels();tab(1)};eq.append(reset)
 slider(eq,'Ширина полосы',.25,4,.05,()=>f.bandwidth,v=>f.bandwidth=v,' oct')
 group('Компрессор','compressor',g=>{
  slider(g,'Threshold',-40,0,1,()=>f.threshold,v=>f.threshold=v,' dB');slider(g,'Headroom',.1,40,.1,()=>f.headroom,v=>f.headroom=v,' dB')
  slider(g,'Attack',.001,.2,.001,()=>f.attack,v=>f.attack=v,' s');slider(g,'Release',.01,3,.01,()=>f.release,v=>f.release=v,' s')
 })
 group('Noise Gate / Expander','noiseGate',g=>{slider(g,'Порог',-80,-10,1,()=>f.gateThreshold,v=>f.gateThreshold=v,' dB');slider(g,'Expansion',1,12,.25,()=>f.gateRatio,v=>f.gateRatio=v,'×')})
 group('De-Esser · High band','deesser',g=>{slider(g,'Частота',3000,10000,100,()=>f.deessFrequency,v=>f.deessFrequency=v,' Hz');slider(g,'Threshold',-60,-6,1,()=>f.deessThreshold,v=>f.deessThreshold=v,' dB')})
 if(t.i!==0)group('Ducking · голос','duck',g=>{slider(g,'Приглушение',-30,0,1,()=>f.duckDb,v=>f.duckDb=v,' dB');slider(g,'Порог речи',-65,-15,1,()=>f.duckThreshold,v=>f.duckThreshold=v,' dB')})
 group('Delay','delay',g=>{slider(g,'Время',.01,2,.01,()=>f.delayTime,v=>f.delayTime=v,' s');slider(g,'Feedback',0,85,1,()=>f.delayFeedback,v=>f.delayFeedback=v,'%');slider(g,'Mix',0,100,1,()=>f.delayMix,v=>f.delayMix=v,'%')})
 group('Reverb · Room','reverb',g=>slider(g,'Mix',0,100,1,()=>f.reverbMix,v=>f.reverbMix=v,'%'))
 group('Peak Limiter','limiter',g=>slider(g,'Pre-gain',-12,12,.5,()=>f.limiterGain,v=>f.limiterGain=v,' dB'))
 const au=document.createElement('details'),auTitle=document.createElement('summary'),auSelect=document.createElement('select'),auButton=document.createElement('button'),auRemove=document.createElement('button')
 auTitle.textContent='Audio Units';au.append(auTitle);auSelect.add(new Option('Выберите установленный эффект',''))
 for(const choice of auOptions)auSelect.add(new Option(choice.name,choice.type+':'+choice.subtype+':'+choice.manufacturer))
 if(f.plugin)auSelect.value=f.plugin.type+':'+f.plugin.subtype+':'+f.plugin.manufacturer
 auButton.textContent=f.plugin?'Подтвердить / загрузить':'Подключить';auButton.type='button';auButton.onclick=()=>{const choice=auOptions.find(x=>x.type+':'+x.subtype+':'+x.manufacturer===auSelect.value);if(!choice)return flash('Выберите Audio Unit');stop();const job=Date.now().toString(36);auJob={job,track:t};send('chooseAudioUnit',job,JSON.stringify(choice))}
 auRemove.textContent='Убрать';auRemove.type='button';auRemove.hidden=!f.plugin;auRemove.onclick=()=>{checkpoint();f.plugin=null;tab(1);persist()}
 au.append(auSelect,auButton,auRemove)
 for(const param of (f.plugin?.parameters||[]).slice(0,128)){
  const step=Math.max(.0001,(param.max-param.min)/200)
  slider(au,param.name,param.min,param.max,step,()=>param.value,v=>{param.value=v},'')
 }
 au.ontoggle=()=>{if(au.open&&auOptions.length===0&&!auLoading){auLoading=true;send('listAudioUnits')}}
 eq.append(au)
 fxRedraw=redraw;requestAnimationFrame(redraw)

}
function volume(i,v){const db=clamp(Number(v),-60,6);if(!Number.isFinite(db))return;tracks[i].vol=faderGain(db);document.querySelectorAll('.v'+i).forEach(x=>{x.value=db;x.style.setProperty('--v',faderPercent(db)+'%')});const label=document.querySelector('[data-fader="'+i+'"]');if(label)label.textContent=(db<=-60?'−∞':signedDb(db))+' dB';levels()}
function switcher(i,j){let f=tracks[i].flags;f[j]=!f[j];document.querySelectorAll('.b'+i+j).forEach(x=>{x.classList.toggle('on',f[j]);x.setAttribute('aria-pressed',String(f[j]))});levels()}
function gain(t){return t.flags[0]||(!t.flags[1]&&tracks.some(x=>x.flags[1]))?0:t.vol}
let library={projects:[],current:0,profiles,settings:{input:'',output:'',auto:true,snap:'0',hz:'44100',theme:'dark', locale:'ru',welcome:false,scriptFont:100}}
let loop={enabled:false,range:null},markers=[],videoAsset=null,subtitles=[],videoJob=null
let ready=false,view=0,chosen=null,multiSelection=new Set(),anchor,flashTimer,undoStack=[],redoStack=[],serial=0,pending=false
const buffers=new Map(),waiting=new Set(),pcmWaiting=new Map(),waveDetails=new Map(),detailWaiting=new Set()
function requestPCM(id){
 const cached=buffers.get(id);if(cached?.getChannelData)return Promise.resolve(cached)
 if(pcmWaiting.has(id))return pcmWaiting.get(id).promise
 let resolve,reject;const promise=new Promise((r,j)=>{resolve=r;reject=j});pcmWaiting.set(id,{promise,resolve,reject})
 send('assetPCM',id);return promise
}
function pruneBuffers(){
 const ids=new Set(tracks.flatMap(t=>t.clips.map(c=>c.id)))
 for(const id of buffers.keys())if(!ids.has(id))buffers.delete(id)
 waveDetails.clear();detailWaiting.clear()
}
const clone=x=>JSON.parse(JSON.stringify(x))
function snapshot(){
 return {name:project.textContent,text:script.value,selected,speed:speed.value,span,view,loop:clone(loop),
 video:videoAsset?clone(videoAsset):null,subtitles:clone(subtitles),markers:clone(markers),tracks:tracks.map(({name,nameCustomized,clips,color,flags,eq,vol,fx})=>clone({name,nameCustomized,clips,color,flags,eq,vol,fx}))}
}
function persist(manual=false){
 if(!ready)return
 library.projects[library.current]=snapshot()
 send('save',JSON.stringify(library),manual===true?'yes':'no')
}
function flash(s){toast.textContent=translateUI(s);toast.hidden=false;clearTimeout(flashTimer);flashTimer=setTimeout(()=>toast.hidden=true,2300)}
function error(s){msg.textContent=translateUI(s);if(!notice.open)notice.showModal()}
function load(p){
 stop();offset=0;chosen=null;multiSelection.clear()
 loop=clone(p.loop||{enabled:false,range:null});project.textContent=p.name;script.value=p.text;selected=p.selected;speed.value=p.speed;span=p.span;view=p.view
 markers=clone(p.markers||[]);videoAsset=p.video?clone(p.video):null;subtitles=clone(p.subtitles||[]);if(videoAsset)send("loadVideo",JSON.stringify(videoAsset));else send("clearVideo");updateVideoUI()
 const states=Array.isArray(p.tracks)&&p.tracks.length?p.tracks:names.map((_,i)=>defaultTrack(i))
 rebuildTracks(states.map((t,i)=>({...defaultTrack(i),...clone(t)})));pruneBuffers()
 for(const t of tracks)for(const c of t.clips)if(!buffers.has(c.id)&&!waiting.has(c.id)){waiting.add(c.id);send('asset',c.id)}
 showVoices();tab(panelIndex);draw()
}
function switchProject(i){
 if(captureMode||capturePending||captureSaving||splitJob||cleanupJob||videoJob||videoTranscriptJob)return flash("Дождитесь завершения импорта/обработки")
 if(render.disabled)return flash('Дождитесь завершения синтеза')
 persist();library.current=i;undoStack=[];redoStack=[];load(library.projects[i]);persist()
}
function closeMenu(){popup.hidden=true;anchor?.setAttribute('aria-expanded','false');anchor=null}
function menu(btn,items){
 const same=anchor===btn;closeMenu();if(same)return
 anchor=btn;btn.setAttribute('aria-expanded','true');popup.replaceChildren()
 for(let [label,action,shortcut,userText] of items){
  if(label instanceof HTMLElement){popup.append(label);continue}
  let el=document.createElement(action?'button':'small')
  let title=document.createElement('span');title.className='menu-label';title.textContent=label;if(userText)title.dataset.userText='true'
  el.append(title)
  if(shortcut){const key=document.createElement('kbd');key.className='shortcut';key.textContent=shortcut;el.append(key)}
  if(action)el.onclick=()=>{closeMenu();action()}
  popup.append(el)
 }
 popup.hidden=false
 let r=btn.getBoundingClientRect()
 popup.style.left=Math.min(r.left,innerWidth-popup.offsetWidth-8)+'px'
 popup.style.top=(r.bottom+popup.offsetHeight+10>innerHeight?Math.max(5,r.top-popup.offsetHeight-5):r.bottom+5)+'px'
}
document.addEventListener('pointerdown',e=>{if(!popup.contains(e.target)&&!anchor?.contains(e.target))closeMenu()})
function nameProject(mode){
 if(document.querySelector("dialog[open]"))return
 if(render.disabled)return flash('Дождитесь завершения синтеза')
 nameTitle.textContent=mode;titleField.value=mode==='Новый проект'?translateUI('Новый проект'):project.textContent+(mode==='Сохранить копию'?' — копия':'')
 rename.querySelector('form').onsubmit=e=>{
  e.preventDefault();let name=titleField.value.trim();if(!name)return
  rename.close()
  if(mode==='Переименовать'){project.textContent=name;persist(true);return}
  let p=snapshot();p.name=name
  if(mode==='Новый проект'){
   p.loop={enabled:false,range:null};p.text='';p.span=10;p.view=0;p.speed='1'
   p.markers=[];p.video=null;p.subtitles=[];p.tracks=names.map((_,i)=>defaultTrack(i))
  }
  library.projects.push(p);switchProject(library.projects.length-1)
 }
 rename.showModal();titleField.select()
}
function projectMenu(btn){
 menu(btn,[['Новый проект',()=>nameProject('Новый проект'),'⌘ N'],['Сохранить',()=>persist(true),'⌘ S'],['Сохранить копию',()=>nameProject('Сохранить копию')],['Переименовать',()=>nameProject('Переименовать')],['Сохранить файл .sinvox…',()=>{if(!render.disabled)send('saveProjectFile',JSON.stringify(snapshot()),profiles[selected]?.[2]||'');else flash('Дождитесь завершения синтеза')}],['Открыть файл .sinvox…',()=>{if(!render.disabled)send('openProjectFile');else flash('Дождитесь завершения синтеза')}],['Последние проекты',()=>openWelcome()],['Горячие клавиши',()=>openShortcuts(),'⌘ /'],['Открыть проект'],...library.projects.map((p,i)=>[(library.current===i?'✓  ':'')+p.name,()=>switchProject(i),null,true])])
}
function trackMenu(btn,i){
 let t=tracks[i],l=document.createElement('label'),field=document.createElement('input')
 l.textContent='Цвет дорожки';field.type='color';field.value=t.color;l.append(field)
 field.oninput=()=>{t.color=field.value;draw();persist()}
 menu(btn,[[t.name,null,null,true],['Добавить аудио…',()=>send('open',i)],[l],['Вернуть исходный цвет',()=>{t.color=palette[i%palette.length];draw();persist()}],['Переименовать',()=>renameTrack(t)],['Эквалайзер',()=>{channel.selectedIndex=i;tab(1)}],...(i>0?[['Удалить дорожку',()=>removeTrack(t)]]:[])])
}
function route(){let s=library.settings;send('devices',s.input,s.output,s.auto)}
function settings(){if(!document.querySelector("dialog[open]")){route();send('micPermission');refreshASRSettings();prefs.showModal()}}
function refreshASRSettings(){const supported=!asrEngineSelect.querySelector('option[value=external]')?.disabled;asrEngineSelect.value=library.settings.asrEngine==='external'&&supported?'external':'whisper';if(!supported)library.settings.asrEngine='whisper'}
function asrOptions(){return [library.settings.asrEngine==='external'?'external':'whisper']}
function deviceList(list,active,activeInput){
 let s=library.settings
 voiceNatural.checked=s.naturalVoice!==false;voiceCleanMode.value=s.voiceCleanMode||'tone';themeSelect.value=s.theme||'dark';localeSelect.value=s.locale||'ru';welcomeCheck.checked=s.welcome===true
 for(let [el,key,n] of [[ins,'input',2],[outs,'output',3]]){
  el.replaceChildren(new Option('Системный',''))
  for(let d of list)if(d[n])el.add(new Option(d[1],d[0]))
  if(s[key]&&![...el.options].some(o=>o.value===s[key]))el.add(new Option('Отключено',s[key]))
  el.value=s[key]
 }
 actual.textContent=translateUI('Активный вход')+' · '+(activeInput||'—')+'\n'+translateUI('Активный выход')+' · '+active;automatic.checked=s.auto;outs.disabled=s.auto
 snap.value=s.snap;hz.value=s.hz;magnet.checked=s.magnet!==false;crossfade.checked=s.crossfade!==false
}
prefs.onchange=()=>{
 library.settings={...library.settings,input:ins.value,output:outs.value,auto:automatic.checked,snap:snap.value,hz:hz.value,magnet:magnet.checked,crossfade:crossfade.checked,theme:themeSelect.value,locale:localeSelect.value,welcome:welcomeCheck.checked,naturalVoice:voiceNatural.checked,voiceCleanMode:voiceCleanMode.value,asrEngine:asrEngineSelect.value}
 outs.disabled=automatic.checked;refreshASRSettings();applyAppearance();persist();route()
}
// Voice list: do not rebuild its DOM on selection, so native dblclick works.
function selectVoice(i){
 if(!profiles[i])return false
 selected=i
 ;[...voices.children].forEach((button,j)=>{button.classList.toggle('active',j===i);button.setAttribute('aria-pressed',String(j===i))})
 persist();return true
}
function showVoices(){
 voices.replaceChildren()
 profiles.forEach(([name],i)=>{
  const b=document.createElement('button');b.type='button';b.innerHTML=wave;b.append(document.createTextNode(name))
  b.className=i===selected?'active':'';b.setAttribute('aria-pressed',String(i===selected));b.setAttribute('aria-haspopup','menu');b.setAttribute('aria-expanded','false')
  b.onclick=()=>selectVoice(i)
  b.ondblclick=()=>{if(selectVoice(i))edit()}
  b.oncontextmenu=e=>{e.preventDefault();e.stopPropagation();if(selectVoice(i))showVoiceMenu(b,i)}
  b.onkeydown=e=>{if(e.key==='ContextMenu'||(e.shiftKey&&e.key==='F10')){e.preventDefault();e.stopPropagation();if(selectVoice(i))showVoiceMenu(b,i)}}
  voices.append(b)
 })
}
function showVoiceMenu(btn,i){
 if(!profiles[i])return
 const p=profiles[i],id=p[2]
 const exportAction=()=>{if(['demo','sample'].includes(id))return flash('Выберите импортированный образец');send('exportVoice',id,p[0])}
 menu(btn,[[p[0],null,null,true],['Прослушать',()=>{if(captureMode||capturePending||captureSaving)return flash('Сначала завершите запись');stop();send('previewTake',id)}],['Редактировать / переименовать',()=>{if(profiles[i]===p&&selectVoice(i))edit()}],['Выгрузить WAV',exportAction],['Добавить в дорожку',()=>addVoiceToTrack(p)],['Удалить профиль',()=>confirmRemoveVoice(p)]])
}
function confirmRemoveVoice(p){
 if(!profiles.includes(p)||document.querySelector('dialog[open]'))return
 if(render.disabled||transcriptionJob)return flash('Дождитесь завершения синтеза')
 const dialog=document.getElementById('removeVoiceDialog')
 document.getElementById('removeVoiceName').textContent=p[0]
 document.getElementById('removeVoiceConfirm').onclick=()=>{
  const i=profiles.indexOf(p)
  if(i!==-1){
   if(render.disabled||transcriptionJob){dialog.close();return flash('Дождитесь завершения синтеза')}
   profiles.splice(i,1)
   // Stored project selections are indexes; preserve unrelated selections.
   const remap=n=>n>i?n-1:n===i?Math.min(i,Math.max(0,profiles.length-1)):Math.max(0,n||0)
   selected=remap(selected)
   for(const project of library.projects)project.selected=remap(project.selected)
   // Do not delete the WAV, even when a timeline clip uses this asset.
   showVoices();persist();flash('Профиль удалён. Аудиофайл сохранён.')
  }
  dialog.close()
 }
 dialog.showModal()
}
async function addVoiceToTrack(p){
 if(captureMode||capturePending||captureSaving||render.disabled)return flash('Сначала завершите запись или синтез')
 const id=p[2],target=tracks[armedTrack]||tracks[0],projectIndex=library.current
 if(!target)return
 if(!buffers.has(id)){
  if(!waiting.has(id)){waiting.add(id);send('asset',id)}
  const end=Date.now()+30000
  while(!buffers.has(id)&&waiting.has(id)&&Date.now()<end)await new Promise(resolve=>setTimeout(resolve,50))
 }
 const buf=buffers.get(id)
 if(!buf||!Number.isFinite(buf.duration)||buf.duration<=0)return flash('Не удалось загрузить образец')
 if(library.current!==projectIndex||!tracks.includes(target)||!profiles.includes(p)||captureMode||capturePending||captureSaving||render.disabled)return flash('Проект изменился. Повторите добавление.')
 checkpoint()
 const at=Math.max(0,...target.clips.map(c=>c.at+c.len/rate(target)))
 chosen={id,at,in:0,len:buf.duration,name:p[0],gainDb:0,fadeIn:0,fadeOut:0}
 target.clips.push(chosen);fit();offset=at;draw();persist();flash('Добавлено на таймлайн')
}
let transcriptionJob=null
function updateRecordTarget(){
 for(const [i,t] of tracks.entries()){
  const on=i===armedTrack,el=t.lane.previousElementSibling
  const active=!!captureMode&&on;el?.classList.toggle('armed',active);t.lane.classList.toggle('armed',active);el?.classList.toggle('recording-active',active);t.lane.classList.toggle('recording-active',active);el?.classList.toggle('record-target',on&&!active);el?.querySelector('.arm-record')?.setAttribute('aria-pressed',String(active))
 }
 const el=document.getElementById('recordStatus'),track=tracks[armedTrack]
 if(el){el.classList.toggle('active',!!captureMode||captureSaving);let seconds=captureInfo?.elapsed||0;el.textContent=(captureSaving?translateUI('Сохранение записи…'):captureMode?'REC '+new Date(seconds*1000).toISOString().slice(14,22):translateUI('Запись на:'))+' '+(track?track.name:'')}
}
function armRecordingTrack(i){
 if(captureMode||capturePending||captureSaving)return
 if(!tracks[i])return
 armedTrack=i;updateRecordTarget()
}
function toggleRecording(mode){
 if(capturePending||captureSaving)return
 if(captureMode&&captureMode!==mode)return flash('Сначала завершите текущую запись')
 if(!captureMode){
  if(rate(tracks[armedTrack])!==1)return flash('Для записи выберите скорость 1,0× или другую дорожку')
  stop();captureInfo={track:armedTrack,at:Math.max(0,position()),elapsed:0,mode};capturePeaks=[]
 }
 if(!captureMode&&gain(tracks[armedTrack])===0)flash('Дорожка заглушена: для прослушивания выключите Mute или Solo другой дорожки')
 capturePending=true;send('record',mode,armedTrack,captureInfo?.at||0)
}
function toggleVoiceRecord(){toggleRecording(captureMode||'track')}
function toggleTrackRecord(){toggleRecording(captureMode||'track')}
function toggleLaneRecording(i){
 if(capturePending||captureSaving)return
 if(captureMode){if(captureInfo?.track!==i)return flash('Сначала остановите текущую запись');toggleTrackRecord();return}
 armRecordingTrack(i);toggleTrackRecord()
}
function nativeVideoDropTarget(x,y,hover=false){
 clearNativeDrop()
 if(panelIndex!==2||videoPanel.hidden||videoJob||captureMode||capturePending||captureSaving||document.querySelector('dialog[open]'))return null
 const el=document.elementFromPoint(x,y)?.closest('#videoSurface');if(!el)return null
 if(hover){videoSurface.classList.add('drop-video-target');return true}
 const token='drop-video-'+Date.now().toString(36);videoJob=token;flash('Импорт видео…');return token
}
function nativeDropTarget(x,y,hover=false){
 videoSurface.classList.remove('drop-video-target')
 timeline.querySelectorAll('.drop-audio-target').forEach(el=>el.classList.remove('drop-audio-target'))
 if(captureMode||capturePending||captureSaving||document.querySelector('dialog[open]'))return null
 const el=document.elementFromPoint(x,y)?.closest('.lane'),idx=tracks.findIndex(t=>t.lane===el)
 if(idx<0)return null
 const rect=el.getBoundingClientRect(),at=Math.max(0,view+clamp((x-rect.left)/Math.max(1,rect.width),0,1)*span)
 if(hover){el.classList.add('drop-audio-target');el.style.setProperty('--drop-at',100*(at-view)/span+'%')}
 return [idx,at,rate(tracks[idx]),library.current]
}
function clearNativeDrop(){timeline.querySelectorAll('.drop-audio-target').forEach(el=>el.classList.remove('drop-audio-target'));videoSurface.classList.remove('drop-video-target')}
const pendingDrops=new Map()
function drawPendingDrops(){
 timeline.querySelectorAll('.pending-drop-clip').forEach(el=>el.remove())
 for(const [id,p] of pendingDrops){
  if(p.project!==library.current||!tracks[p.track])continue
  const from=Math.max(view,p.at),to=Math.min(view+span,p.at+Math.max(p.duration||span*.12,.08))
  if(to<=from)continue
  const el=document.createElement('div');el.className='pending-drop-clip';el.style.left=100*(from-view)/span+'%';el.style.width=100*(to-from)/span+'%'
  let label=document.createElement('span');label.textContent=p.name+' · '+translateUI('Импорт')+(p.progress==null?'…':' '+Math.round(p.progress*100)+'%');el.append(label);tracks[p.track].lane.append(el)
 }
}


function renderRecordButton(active){rec.classList.toggle('recording',active);rec.innerHTML=active?'<span class=rec-lit>●</span><span>'+translateUI('Остановить')+'</span>':mic+'<span class=rec-full>'+translateUI('Записать')+'</span><span class=rec-short>'+translateUI('Записать')+'</span>';rec.setAttribute('aria-pressed',String(active))}
function displayedCaptureElapsed(now=performance.now()){
 if(!captureInfo)return 0
 const elapsed=captureInfo.elapsed||0
 if(!captureMode)return elapsed
 const next=Math.max(elapsed,Math.min(elapsed+.12,elapsed+Math.max(0,now-(captureInfo.receivedAt||now))/1000));captureInfo.visualElapsed=Math.max(captureInfo.visualElapsed||0,next);return captureInfo.visualElapsed
}
function drawRecording(paint=true){
 if(!captureInfo||(!captureMode&&!captureSaving)||!tracks[captureInfo.track]){
  liveRecordElement?.remove();liveRecordElement=null;liveRecordPaintKey='';return
 }
 const t=tracks[captureInfo.track],elapsed=displayedCaptureElapsed(),from=Math.max(view,captureInfo.at),end=captureInfo.at+Math.max(.035,elapsed),to=Math.min(view+span,end)
 if(to<=from){if(liveRecordElement)liveRecordElement.hidden=true;return}
 if(!liveRecordElement||liveRecordElement.parentNode!==t.lane){
  liveRecordElement?.remove();liveRecordElement=document.createElement('div');liveRecordElement.className='live-recording';liveRecordElement.innerHTML='<canvas></canvas><small></small>';t.lane.append(liveRecordElement);liveRecordPaintKey=''
 }
 const el=liveRecordElement;el.hidden=false;el.style.left=100*(from-view)/span+'%';el.style.width=100*(to-from)/span+'%'
 const label=captureSaving?translateUI('Сохранение записи…'):'● REC '+elapsed.toFixed(1)+' s'
 if(el.lastChild.textContent!==label)el.lastChild.textContent=label
 if(!paint)return
 const key=[capturePeaks.length,view,span,Math.round(elapsed*10),t.lane.clientWidth,t.lane.clientHeight].join(':')
 if(key===liveRecordPaintKey)return
 liveRecordPaintKey=key
 const canvas=el.firstChild,ctx=prepare(canvas),w=canvas.width,h=canvas.height
 ctx.fillStyle='#ffb0b9'
 for(let x=0;x<w;x++){const at=from-captureInfo.at+(to-from)*x/Math.max(1,w);const i=Math.min(capturePeaks.length-1,Math.floor(at/Math.max(.001,captureInfo.elapsed)*capturePeaks.length));const v=Math.max(1,Math.min(h*.43,Math.sqrt(capturePeaks[i]||0)*h*.55));ctx.fillRect(x,h/2-v,1,v*2)}
}
function startVoiceDraft(id,name,transcript='',index=null,auto=false){
 voiceDraft={id,name,index};nickname.value=name||translateUI('Голос');words.value=transcript
 voiceClipName.textContent=name||translateUI('Аудиозапись');const summary=buffers.get(id)
 voiceClipLength.textContent=summary?.duration?summary.duration.toFixed(2)+' s · WAV · '+translateUI('локально'):'WAV · '+translateUI('локально')
 transcribeButton.disabled=false;transcribeButton.textContent=translateUI('Расшифровать локально');transcriptStatus.classList.remove('error');transcriptStatus.textContent=translateUI('Проверьте распознанный текст перед сохранением. Аудио не отправляется в облако.')
 if(!details.open)details.showModal()
 if(auto&&!transcript)requestTranscript()
}
function edit(){if(!profiles[selected])return flash('Добавьте образец голоса');const p=profiles[selected];startVoiceDraft(p[2],p[0],p[1],selected,false)}
function previewVoiceDraft(){if(voiceDraft)send('previewTake',voiceDraft.id)}
function exportVoiceSample(){if(!voiceDraft||['demo','sample'].includes(voiceDraft.id))return flash('Выберите импортированный образец');send('exportVoice',voiceDraft.id,nickname.value.trim()||voiceDraft.name)}
function requestTranscript(){
 if(transcriptionJob)return flash('Расшифровка уже выполняется')
 if(!voiceDraft)return
 const options=asrOptions();if(!options)return
 const job=Date.now().toString(36)+Math.random(),profile=voiceDraft.id
 transcriptionJob={job,profile,locale:transcribeLanguage.value};transcribeButton.disabled=true;transcribeButton.textContent=translateUI('Распознаю локально…');transcriptStatus.classList.remove('error');transcriptStatus.textContent=translateUI(options[0]==='external'?'TinyASR · подготовка или локальное распознавание…':'Распознаю локально…')
 send('transcribe',profile,transcribeLanguage.value,job,...options)
}
function cancelVoiceDraft(){voiceDraft=null;details.close();send('stop');flash('Аудиозапись сохранена')}
details.addEventListener('close',()=>{voiceDraft=null})
function updateVoice(){
 if(!voiceDraft)return
 if(!words.value.trim()){transcriptStatus.textContent=translateUI('Введите точную расшифровку или повторите распознавание.');transcriptStatus.classList.add('error');return}
 const entry=[nickname.value.trim()||translateUI('Голос'),words.value.trim(),voiceDraft.id]
 selected=voiceDraft.index==null?profiles.push(entry)-1:voiceDraft.index;profiles[selected]=entry
 voiceDraft=null;details.close();send('stop');showVoices();persist(true)
}
function synth(){
 if(!script.value.trim())return error('Введите текст сценария')
 if(!profiles[selected])return flash('Добавьте образец голоса')
 if(!profiles[selected][1])return edit()
 render.disabled=true;render.textContent='Синтез…'
 send('render',script.value,profiles[selected][2],profiles[selected][1],'qwen-large',library.settings.naturalVoice!==false,library.settings.voiceTemperature||.65,library.settings.voiceCleanMode||'tone')
}
let lastVideoSync=0,lastVideoLayout=''
function updateVideoUI(){
 videoPlaceholder.hidden=!!videoAsset;videoInfo.textContent=videoAsset?videoAsset.name+' · '+videoAsset.duration.toFixed(1)+(library.settings.locale==='en'?' s · original audio muted':' с · без исходного звука'):translateUI('Видео не выбрано')
 if(!videoAsset)videoCaption.textContent=''
}
videoSurface.addEventListener('click',()=>importVideo())
videoSurface.addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();importVideo()}})
function importVideo(){
 if(captureMode||capturePending||captureSaving||document.querySelector('dialog[open]'))return
 if(videoJob)return flash('Видео импортируется')
 const token=Date.now().toString(36);videoJob=token;send('importVideo',token);flash('Импорт видео…')
}
function removeVideo(){
 if(videoJob||videoTranscriptJob)return flash('Дождитесь завершения обработки видео')
 if(!videoAsset)return
 stop();videoAsset=null;send('clearVideo');updateVideoUI();fit();draw();persist();flash('Видео убрано из проекта; файл сохранён')
}
function syncVideo(force=false){
 if(!videoAsset){if(force)send('videoLayout',0,0,0,0,false);return}
 const now=performance.now()
 if(!force&&now-lastVideoSync<180)return
 lastVideoSync=now
 const visible=panelIndex===2&&!document.querySelector('dialog[open]')&&!videoPanel.hidden
 const rect=videoSurface.getBoundingClientRect(),layout=[rect.x,rect.y,rect.width,rect.height,visible]
 const key=JSON.stringify(layout)
 if(force||key!==lastVideoLayout){lastVideoLayout=key;send('videoLayout',...layout)}
 const p=position();send('videoSync',p,visible&&running&&!pending)
 videoCaption.textContent=subtitles.filter(c=>p>=c.start&&p<c.end).map(c=>c.text).join('\n')
}
function parseSRT(raw){
 const clean=raw.replace(/^\uFEFF/,'').replace(/\r\n?/g,'\n').trim()
 const result=[]
 const stamp=x=>{let m=x.match(/^(\d{1,2}):(\d{2}):(\d{2})[,.](\d{3})$/);if(!m)return NaN;return +m[1]*3600+ +m[2]*60+ +m[3]+ +m[4]/1000}
 for(const block of clean.split(/\n\s*\n/)){
  const lines=block.split('\n'),i=lines.findIndex(l=>l.includes('-->'));if(i<0)continue
  const [a,b]=lines[i].trim().split(/\s+-->\s+/),start=stamp(a),end=stamp((b||'').split(/\s+/)[0]),text=lines.slice(i+1).join('\n').trim()
  if(Number.isFinite(start)&&Number.isFinite(end)&&end>start&&start>=0&&end<=28800&&text&&text.length<=16000)result.push({start,end,text})
 }
 return result.sort((a,b)=>a.start-b.start).slice(0,10000)
}
function formatSRT(cues){
 const stamp=x=>{let n=Math.max(0,Math.round(x*1000)),h=Math.floor(n/3600000),m=Math.floor(n/60000)%60,s=Math.floor(n/1000)%60;return [h,m,s].map(v=>String(v).padStart(2,'0')).join(':')+','+String(n%1000).padStart(3,'0')}
 return cues.map((c,i)=>[i+1,stamp(c.start)+' --> '+stamp(c.end),c.text].join('\n')).join('\n\n')+'\n'
}
function exportSRT(){if(!subtitles.length)return flash('Нет субтитров для экспорта');send('saveSRT',formatSRT(subtitles))}
function appendSubtitleRow(cue){
 const row=document.createElement('div');row.className='ai-row'
 const top=document.createElement('div');top.className='row'
 const a=document.createElement('input'),b=document.createElement('input');a.type=b.type='number';a.min=b.min=0;a.step=b.step=.001;a.value=cue.start;b.value=cue.end
 const remove=document.createElement('button');remove.textContent='Удалить';remove.onclick=()=>row.remove()
 const text=document.createElement('textarea');text.value=cue.text;text.rows=2;top.append('От ',a,'До ',b,remove);row.append(top,text);subtitleList.append(row)
}
function openSubtitles(){
 subtitleList.replaceChildren();subtitles.forEach(appendSubtitleRow)
 if(!subtitles.length)appendSubtitleRow({start:position(),end:position()+2,text:''})
 subtitlesDialog.showModal();syncVideo(true)
}
function saveSubtitles(){
 const list=[]
 for(const row of subtitleList.querySelectorAll('.ai-row')){
  const [a,b]=row.querySelectorAll('input'),text=row.querySelector('textarea').value.trim(),start=+a.value,end=+b.value
  if(!text)continue
  if(!Number.isFinite(start)||!Number.isFinite(end)||start<0||end<=start||end>28800)return flash('Проверьте границы субтитров')
  list.push({start,end,text})
 }
 subtitles=list.sort((a,b)=>a.start-b.start);subtitlesDialog.close();persist();syncVideo(true);flash('Субтитры сохранены')
}
let videoTranscriptJob=null
function transcribeVideo(){
 if(!videoAsset)return flash('Сначала импортируйте видео')
 if(videoTranscriptJob)return flash('Распознавание уже выполняется')
 const options=asrOptions();if(!options)return
 videoTranscriptJob=Date.now().toString(36);send('videoTranscribe',JSON.stringify(videoAsset),videoLanguage.value,videoTranscriptJob,...options);flash(options[0]==='external'?'TinyASR · подготовка или локальное распознавание…':'Распознавание на Mac…')
}
function importVideoAudio(){if(!videoAsset)return flash('Сначала импортируйте видео');if(videoJob)return flash('Импорт уже выполняется');const token='audio-'+Date.now().toString(36);videoJob=token;send('videoAudio',JSON.stringify(videoAsset),token);flash('Извлекаю аудиодорожку…')}
function exportVideo(){
 if(!videoAsset||!audioDuration())return flash('Добавьте видео и озвучку')
 send('exportVideo',JSON.stringify(videoAsset),JSON.stringify(makePlan(0)))
}
function startSubtitleDub(){
 if(!subtitles.length)return flash('Сначала импортируйте или создайте SRT')
 if(subtitles.length>24)return flash('Выберите до 24 субтитров за один запуск')
 openAIStudio();aiMode.value='dub';renderStudioLines()
}
const uiTranslations={"Остановить":"Stop","Аудиозапись сохранена":"Recording saved","Локальный профиль":"Local profile","Аудиозапись":"Audio recording","локально":"local","Прослушать":"Listen","Имя профиля":"Profile name","Точная расшифровка речи":"Exact reference transcript","Произнесённый в записи текст":"Words spoken in the recording","Язык записи":"Recording language","Расшифровать локально":"Transcribe locally","Проверьте распознанный текст перед сохранением. Аудио не отправляется в облако.":"Review the transcript before saving. Audio stays local.","Сохранить профиль":"Save profile","Запись на:":"Record to:","Сохранение записи…":"Saving recording…","Запись микрофона":"Microphone recording","Выбрать дорожку для записи":"Arm track for recording","Мой голос":"My voice","Использовать как образец голоса":"Use as voice reference","Введите точную расшифровку или повторите распознавание.":"Enter the exact transcript or transcribe again.","Движок голоса":"Voice engine","локальная модель установлена":"local model installed","ГБ":"GB","Модель не найдена":"Model not installed","Загрузка отсутствующих файлов модели…":"Downloading missing model files…","Разрезать на курсоре":"Split at playhead","Новый маркер":"New marker","Уменьшить":"Zoom out","Увеличить":"Zoom in","Дорожка эффектов":"Effects track","Дорожки":"Tracks","Кривая EQ":"EQ curve","Спектр дорожки":"Track spectrum","Начните воспроизведение":"Start playback","Спектр доступен в обычном воспроизведении":"Spectrum available in normal playback","Нет сигнала выбранной дорожки":"No signal on selected track","Размер текста сценария":"Script font size","Разделить голос и фон":"Separate voice and background","Разделяю голос и фон локально…":"Separating voice and background locally…","Музыкальный фон":"Background music","Голос и фон разделены · ⌘Z для отмены":"Voice and background separated · ⌘Z to undo","Записать образец":"Record sample","Записать на дорожку":"Record to track","Импорт образца аудио":"Import audio sample","Выгрузить WAV":"Export WAV","Размер текста сценария":"Script font size","Уменьшить текст":"Decrease font","Увеличить текст":"Increase font","Сбросить размер текста":"Reset font size","Голоса":"Voices","Сценарий":"Script","Микшер":"Mixer","Эффекты":"Effects","Видео":"Video","Голос":"Voice","Музыка":"Music","Фон":"Background","Записать":"Record","■ Остановить":"■ Stop","Скорость":"Speed","Озвучить":"Generate","Озвучка…":"Generating…","Синтез…":"Synthesizing…","ИИ-студия":"AI Studio","⇧　Экспорт":"⇧  Export","Экспорт":"Export","Новый проект":"New Project","Сохранить":"Save","Сохранить копию":"Save a Copy","Переименовать":"Rename","Сохранить файл .sinvox…":"Save .sinvox File…","Открыть файл .sinvox…":"Open .sinvox File…","Открыть проект":"Open Project","Последние проекты":"Recent Projects","Горячие клавиши":"Keyboard Shortcuts","Добавить аудио…":"Import Audio…","＋ Добавить аудио":"＋ Import Audio","Цвет дорожки":"Track Color","Вернуть исходный цвет":"Reset Color","Эквалайзер":"Equalizer","Удалить дорожку":"Remove Track","Переименовать дорожку":"Rename Track","Новый маркер / область":"New Marker / Region","Изменить маркер / область":"Edit Marker / Region","Название":"Name","Начало, секунды":"Start, seconds","Конец (пусто для маркера)":"End (blank for marker)","Цвет":"Color","Отмена":"Cancel","Готово":"Done","Удалить":"Delete","Закрыть":"Close","Вставить":"Insert","Заменить":"Replace","Громкость":"Volume","Сбросить громкость":"Reset Volume","Сбросить ручные Fade":"Reset Manual Fades","Fade In 0.5 с":"Fade In 0.5 s","Fade Out 0.5 с":"Fade Out 0.5 s","Шумоподавление · обработать копию":"Noise Reduction · Process Copy","Ослабить дыхание в Loop (−18 dB)":"Reduce Breath in Loop (−18 dB)","Студийные эффекты":"Studio Effects","НЧ · Gain":"Low · Gain","СЧ · Gain":"Mid · Gain","ВЧ · Gain":"High · Gain","НЧ · Hz":"Low · Hz","СЧ · Hz":"Mid · Hz","ВЧ · Hz":"High · Hz","Ширина полосы":"Bandwidth","Компрессор":"Compressor","Порог":"Threshold","Время":"Time","Частота":"Frequency","Приглушение":"Attenuation","Порог речи":"Voice Threshold","Ducking · голос":"Ducking · Voice","Выберите установленный эффект":"Choose an Installed Effect","Подтвердить / загрузить":"Approve / Load","Подключить":"Connect","Убрать":"Remove","Дорожка добавлена":"Track Added","Основная голосовая дорожка остаётся":"The primary voice track is retained","Размеры панелей восстановлены":"Panel Sizes Reset","Настройки SinVox":"SinVox Settings","Интерфейс":"Interface","Тема":"Appearance","Тёмная":"Dark","Светлая":"Light","Системная":"System","Язык":"Language","Показывать последние проекты при запуске":"Show Recent Projects on Launch","Сбросить панели":"Reset Panels","Аудиоустройства":"Audio Devices","Вход":"Input","Выход":"Output","Системный":"System Default","Отключено":"Disconnected","Переключаться на внешние устройства":"Switch to External Devices","Монтаж и экспорт":"Editing and Export","Магнитная привязка":"Magnetic Snapping","Автоматический Crossfade":"Automatic Crossfade","Привязка к сетке":"Grid Snapping","Свободно":"Off","50 мс":"50 ms","100 мс":"100 ms","500 мс":"500 ms","WAV · стерео, 16 бит":"WAV · Stereo, 16-bit","Библиотека":"Library","Проекты и голоса сохраняются автоматически на этом Mac. Вход применяется при следующей записи.":"Projects and voices are saved automatically on this Mac. Input applies to the next recording.","Показать в Finder":"Show in Finder","Образец голоса":"Voice Reference","Имя":"Name","Что звучит в записи":"Exact Spoken Transcript","Расшифровать на Mac":"Transcribe on Mac","Распознаю локально…":"Transcribing Locally…","Проверьте распознанный текст перед сохранением. Он не отправляется в облако.":"Review the transcription before saving. It is not sent to the cloud.","ИИ-студия озвучки":"AI Voice Studio","Проверка локальной модели…":"Checking Local Model…","Проверить":"Check","Папка модели":"Model Folder","Восстановить":"Repair","Режим":"Mode","Предложение / выделение":"Sentence / Selection","Диалог по строкам":"Dialogue by Line","Дубляж по SRT":"SRT Dubbing","Русский":"Russian","Авто":"Auto","Варианты":"Takes","Вариативность":"Variation","Сгенерировать":"Generate","Qwen3-TTS Base воспроизводит характер согласованного образца. Команды эмоций отдельной строкой не поддерживаются этой моделью. Тег [pause:0.5] добавляет точную паузу; ударения в тексте могут зависеть от модели.":"Qwen3-TTS Base follows the consenting reference voice. This model does not support separate emotion prompts. [pause:0.5] adds an exact pause; stress marks may depend on the model.","Пауза после реплики, сек.":"Pause After Line, s","Текст реплики":"Line Text","+ пауза 0,5 с":"+ 0.5 s Pause","+ ударение":"+ Stress Mark","Готовые варианты":"Generated Takes","Прослушайте и выберите нужные клипы. Оригиналы проекта не заменяются автоматически.":"Preview and choose the takes you want. Existing clips are not replaced automatically.","Добавить все по порядку":"Insert All in Order","Видео не выбрано":"No Video Selected","Импортируйте видео для предпросмотра":"Import Video to Preview","Импорт SRT":"Import SRT","Экспорт SRT":"Export SRT","Субтитры":"Subtitles","ИИ-дубляж SRT":"AI SRT Dubbing","Извлечь звук":"Extract Audio","Распознать видео локально":"Transcribe Video Locally","Экспорт MP4":"Export MP4","Начало и конец в секундах, текст на нужном языке.":"Start and end in seconds; text in the desired language.","＋ Реплика":"＋ Caption","От":"From","До":"To","Ваша локальная студия":"Your Local Studio","Открыть .sinvox":"Open .sinvox","Продолжить":"Continue","Нажмите на сочетание, чтобы его изменить. Системные команды сохранения и отмены остаются стандартными.":"Click a shortcut to edit it. System save and undo shortcuts remain standard.","Сбросить настройки":"Reset Shortcuts","Воспроизведение / пауза":"Play / Pause","Повтор фрагмента":"Loop","Разрез клипа":"Split Clip","Маркер":"Marker","Цветная область":"Region","Удалить клип":"Delete Clip","Дублировать":"Duplicate","Увеличить масштаб":"Zoom In","Уменьшить масштаб":"Zoom Out","Отменить":"Undo","Повторить":"Redo","Настройки":"Settings","0,8×":"0.8×","1,0×":"1.0×","1,2×":"1.2×","44,1 кГц":"44.1 kHz","48 кГц":"48 kHz","24 кГц":"24 kHz","Редактировать голос":"Edit Voice","Добавить WAV":"Import WAV","Меню дорожки":"Track Menu","Убрать видео из проекта":"Remove Video from Project","Ии-студия":"AI Studio","Язык интерфейса":"Interface Language","Размер левой панели":"Left Panel Width","Размер правой панели":"Right Panel Width","Высота таймлайна":"Timeline Height","Ширина дорожек":"Track Header Width","Предложения, варианты, диалоги и модель":"Sentences, takes, dialogues and model","Настройки · ⌘,":"Settings · ⌘,","Повтор · L. Выделите участок на линейке. Двойной щелчок по линейке сбрасывает границы.":"Loop · L. Drag on the ruler to select a region. Double-click to clear the selection.","Потяните для повтора фрагмента · Двойной щелчок для сброса":"Drag to loop a region · Double-click to reset","Добавить дорожку":"Add Track","Новый маркер · M / область · Shift+M":"New Marker · M / Region · Shift+M","Разрезать на курсоре · B":"Split at Playhead · B","Дублировать · ⌘D":"Duplicate · ⌘D","Удалить · ⌫":"Delete · ⌫","Уменьшить":"Zoom Out","Увеличить":"Zoom In","Добавить знак ударения после курсора; модель может интерпретировать его по-разному":"Insert a stress mark at the cursor; interpretation depends on the model.","Сочетание уже занято":"Shortcut already in use","Проект сохранён":"Project Saved","Дождитесь завершения синтеза":"Wait for synthesis to finish","Дождитесь завершения озвучки":"Wait for narration to finish","Дождитесь обработки клипа":"Wait for clip processing","Обработка уже выполняется":"Processing is in progress","Модель не найдена":"Model Not Found","Модель проверена и восстановлена":"Model Checked and Repaired","Подключение отменено.":"Connection Cancelled.","Audio Unit подключён":"Audio Unit Connected","Нет субтитров для экспорта":"No Subtitles to Export","Сначала импортируйте видео":"Import a Video First","Добавьте видео и озвучку":"Add Video and Narration","Добавьте аудио":"Add Audio","Добавьте звук или видео":"Add Audio or Video","Добавлено на таймлайн":"Added to Timeline","Проверьте расшифровку и сохраните":"Review and Save the Transcript","Субтитры сохранены":"Subtitles Saved","Встроенный":"Built-in","Пауза отменена":"Pause Cancelled","Выберите клип для замены":"Choose a Clip to Replace","Поставьте курсор внутри клипа":"Place the Playhead Inside the Clip","Выберите клип на дорожке":"Select a Clip on the Timeline","Введите текст сценария":"Enter Script Text","Проверьте имя и границы":"Check Name and Boundaries","Проверьте границы субтитров":"Check Subtitle Timing","Нет аудио":"No Audio","Текст":"Text","Сохранено":"Saved"}
Object.assign(uiTranslations,{'Распознавание речи':'Speech recognition','Движок распознавания':'Recognition engine','Штатный (Whisper / Apple Speech)':'Built-in (Whisper / Apple Speech)','TinyASR · внешний локальный':'TinyASR · external local','Провайдер не выбран':'No provider selected','Выбрать файл…':'Choose file…','Только доверенный локальный исполнитель. При сбое используется штатное распознавание.':'Use a trusted local executable only. Built-in recognition is the fallback.','Выберите внешний исполнитель в настройках':'Choose the external executable in Settings'})
const originalText=new WeakMap(),originalAttrs=new WeakMap()
let appliedLocale=null
Object.assign(uiTranslations,{'Разделение аудио':'Separating audio','Минусовка':'Instrumental','Вокал':'Vocals','Разделить голос и фон · HQ (GPU)':'Separate vocals and instrumental · HQ (GPU)','Создать минусовку · HQ (GPU)':'Create instrumental · HQ (GPU)','Оставить только вокал · HQ (GPU)':'Isolate vocals · HQ (GPU)','Разделить голос и фон · MDX':'Separate vocals and instrumental · MDX','Сбросить EQ':'Reset EQ','Нажмите или перетащите видео MP4 / MOV':'Click or drop MP4 / MOV video','Импорт или замена видео':'Import or replace video','Прошло':'Elapsed','Очистка готового голоса':'Generated Voice Cleanup','Естественный тембр (рекомендуется)':'Natural Voice (recommended)','Без обработки · сухой голос':'Dry Voice · No Processing','Бережная очистка':'Gentle Cleanup','Более выраженная чистота':'Extra Clarity','Очистить голос · мягко (копия)':'Clean Voice · Gentle (Copy)','Очистить голос · усиленно (копия)':'Clean Voice · Clarity (Copy)','Экспорт аудио':'Export Audio','Диапазон экспорта':'Export Range','Что экспортировать':'Export Range','Весь проект':'Whole Project','Только Loop':'Loop Only','Свой диапазон':'Custom Range','Начало, сек.':'Start (s)','Конец, сек.':'End (s)','Добавить хвосты эффектов после проекта':'Include Effect Tails','Формат и качество':'Format & Quality','Формат':'Format','Частота дискретизации':'Sample Rate','Разрядность':'Bit Depth','Битрейт':'Bitrate','Каналы':'Channels','Стерео':'Stereo','Моно':'Mono','Примерный размер':'Estimated Size','Экспортировать':'Export','Экспорт проекта':'Exporting Project','Подготовка…':'Preparing…','Сведение дорожек…':'Rendering Mix…','Кодирование MP3…':'Encoding MP3…','Кодирование видео…':'Encoding Video…','Сохранение файла…':'Saving File…','Экспорт завершён':'Export Complete','Файл сохранён':'File Saved','Отменяю…':'Cancelling…','Экспорт отменён':'Export Cancelled','Видео сохранено':'Video Saved','Видео сохранено без перекодирования':'Video Saved Without Re-encoding','Естественное произношение':'Natural pronunciation','Синтез речи':'Voice synthesis','Произношение дефисных частиц исправляется без изменения исходного текста. В режиме «Без обработки» звук модели не фильтруется.':'Clitic pronunciation is corrected without editing the script. Dry mode preserves the model audio without filtering.','Выбрано клипов:':'Selected clips:','Удалено клипов:':'Removed clips:','Выделить все клипы':'Select All Clips','Импорт аудио':'Import Audio','Повторить':'Redo','Удалить выбранные клипы':'Delete Selected Clips','Горизонтальный масштаб':'Horizontal Zoom','Высота дорожек':'Track Height','Сбросить высоту':'Reset Height','Доступ к микрофону разрешён':'Microphone access granted','Разрешение будет запрошено при первой записи':'Permission will be requested on first recording','Доступ к микрофону закрыт':'Microphone access denied','Разрешения macOS':'macOS Permissions','Импорт':'Import','Активный вход':'Active input','Активный выход':'Active output',"Язык изменён. Повторите распознавание.":"Language changed. Transcribe again.","Аудиозапись сохранена. Создайте голосовой профиль из меню клипа.":"Recording saved. Create a voice profile from the clip menu.","Речь распознана ненадёжно. Прослушайте запись и введите точный текст вручную.":"Speech recognition was uncertain. Listen and enter the exact text manually."})
Object.assign(uiTranslations,{'Редактировать / переименовать':'Edit / Rename','Добавить в дорожку':'Add to Track','Удалить профиль':'Remove Profile','Удалить голосовой профиль?':'Remove voice profile?','Аудиофайл и клипы сохранятся.':'The audio file and clips will be retained.','Профиль удалён. Аудиофайл сохранён.':'Profile removed. The audio file was retained.','Сначала завершите запись':'Finish recording first.','Сначала завершите запись или синтез':'Finish recording or synthesis first.','Не удалось загрузить образец':'Could not load the voice reference','Проект изменился. Повторите добавление.':'The project changed. Please try adding again.','Выберите импортированный образец':'Select an imported sample'})
function translateUI(value,locale=library.settings.locale||'ru'){
 const s=String(value)
 if(locale!=='en')return s
 if(Object.hasOwn(uiTranslations,s))return uiTranslations[s]
 const track=s.match(/^Дорожка (\d+)$/);if(track)return 'Track '+track[1]
 const prefixes=[['Озвучка ','Generating '],['Сохранено: ','Saved: '],['Экспорт MP4 · ','Export MP4 · '],['Видео сохранено: ','Video Saved: '],['Субтитры сохранены: ','Subtitles Saved: '],['Субтитры: ','Subtitles: '],['Распознано ','Recognized '],['Дорожки изменились','Tracks Changed'],['Активный выход · ','Active Output · '],['Не удалось','Could not'],['Резервное воспроизведение: ','Fallback Playback: ']]
 for(const [a,b] of prefixes)if(s.startsWith(a)&&!s.includes('Could not'))return b+s.slice(a.length)
 return s
}
function localize(root=document.body){
 const locale=library.settings.locale||'ru'
 const skip='textarea,input,script,style,#project,#voices,.clip-info,.take-name,#videoCaption,#videoInfo,[data-user-text],#clock,#masterPeak,#masterLufs'
 function nodeText(node){
  const parent=node.parentElement
  if(!parent||parent.closest(skip))return
  const value=node.data,trim=value.trim();if(!trim)return
  let base=originalText.get(node)
  if(!base||(trim!==base&&trim!==translateUI(base,'en')))base=trim
  originalText.set(node,base)
  const next=translateUI(base,locale)
  if(trim!==next)node.data=value.replace(trim,next)
 }
 if(root.nodeType===Node.TEXT_NODE){nodeText(root);return}
 if(root.nodeType!==Node.ELEMENT_NODE&&root!==document.body)return
 if(root.closest?.(skip))return
 const walker=document.createTreeWalker(root,NodeFilter.SHOW_TEXT)
 while(walker.nextNode())nodeText(walker.currentNode)
 const attrs=[root,...root.querySelectorAll('[title],[placeholder],[aria-label]')]
 for(const el of attrs){
  if(el.closest?.('[data-user-text]'))continue
  for(const name of ['title','placeholder','aria-label']){
   const value=el.getAttribute?.(name);if(!value)continue
   let known=originalAttrs.get(el)||{},base=known[name]
   if(!base||(value!==base&&value!==translateUI(base,'en')))base=value
   known[name]=base;originalAttrs.set(el,known)
   const next=translateUI(base,locale);if(value!==next)el.setAttribute(name,next)
  }
 }
}
function applyLanguage(){
 const locale=library.settings.locale||'ru'
 document.documentElement.lang=locale;localeToggle.textContent=locale.toUpperCase()
 if(appliedLocale!==locale){appliedLocale=locale;send('language',locale)}
 localize();updateVideoUI();if(shortcutsDialog.open)drawShortcuts()
}
const localizationObserver=new MutationObserver(records=>{
 for(const record of records){
  if(record.type==='characterData')localize(record.target)
  else if(record.type==='childList')for(const node of record.addedNodes)localize(node)
  else if(record.type==='attributes')localize(record.target)
 }
})
localizationObserver.observe(document.body,{subtree:true,childList:true,characterData:true,attributes:true,attributeFilter:['title','placeholder','aria-label']})
const initialLayout={left:19.4,right:33,tracks:23.3,main:.51}
const layoutValues=()=>({...initialLayout,...(library.settings.layout||{})})
function applyLayout(){
 const x=layoutValues(),w=document.body.style
 const left=clamp(x.left,14,32),right=clamp(x.right,21,Math.min(48,72-left))
 w.setProperty('--left-pane',left+'%');w.setProperty('--right-pane',right+'%');w.setProperty('--track-width',clamp(x.tracks,15,36)+'%')
 w.setProperty('--main-height',Math.max(175,(innerHeight-document.querySelector('header').getBoundingClientRect().height)*clamp(x.main,.30,.70))+'px');applyTimelineHeight()
}
function resetLayout(){library.settings.layout={...initialLayout};applyLayout();draw();persist();flash('Размеры панелей восстановлены')}
function installSplitters(){
 for(const el of document.querySelectorAll('[data-split]')){
  el.onpointerdown=e=>{
   if(e.button!==0)return;e.preventDefault();el.classList.add('dragging');try{el.setPointerCapture(e.pointerId)}catch(_){}
   let state=layoutValues()
   el.onpointermove=m=>{
    if(!el.classList.contains('dragging'))return
    const rect=document.querySelector('main').getBoundingClientRect(),width=window.innerWidth
    if(el.dataset.split==='left')state.left=clamp(m.clientX/width*100,14,Math.min(32,72-state.right))
    if(el.dataset.split==='right')state.right=clamp((1-m.clientX/width)*100,21,Math.min(48,72-state.left))
    if(el.dataset.split==='tracks')state.tracks=clamp(m.clientX/width*100,15,36)
    if(el.dataset.split==='main')state.main=clamp((m.clientY-rect.top)/(innerHeight-rect.top),.3,.7)
    library.settings.layout={...state};applyLayout();draw();syncVideo(true)
   }
   const end=()=>{el.classList.remove('dragging');el.onpointermove=el.onpointerup=el.onpointercancel=null;persist()}
   el.onpointerup=end;el.onpointercancel=end
  }
 }
}
function applyScriptFont(){
 const value=Math.max(80,Math.min(180,Number(library.settings.scriptFont)||100))
 script.style.setProperty('--script-font',(14*value/100)+'px')
 scriptFontReset.textContent=value+'%';scriptFontMinus.disabled=value<=80;scriptFontPlus.disabled=value>=180
}
function changeScriptFont(delta){
 const value=Number(library.settings.scriptFont)||100
 library.settings.scriptFont=delta===0?100:Math.max(80,Math.min(180,value+delta))
 applyScriptFont();persist()
}
function applyAppearance(){
 const theme=library.settings.theme||'dark',resolved=theme==='system'?(matchMedia('(prefers-color-scheme: light)').matches?'light':'dark'):theme
 document.body.dataset.theme=resolved;send('theme',theme);applyScriptFont()
 localeToggle.textContent=(library.settings.locale||'ru').toUpperCase()
 if(typeof applyLanguage==='function')applyLanguage()
 draw()
}
matchMedia('(prefers-color-scheme: light)').addEventListener('change',()=>{if(library.settings.theme==='system')applyAppearance()})
function switchLanguage(){library.settings.locale=library.settings.locale==='en'?'ru':'en';applyAppearance();persist()}
function openWelcome(){
 if(document.querySelector('dialog[open]'))return
 recentProjects.replaceChildren()
 const indices=[library.current,...library.projects.map((_,i)=>i).reverse().filter(i=>i!==library.current)].slice(0,12)
 for(const i of indices){
  const p=library.projects[i],row=document.createElement('div');row.className='recent-row';const button=document.createElement('button');button.dataset.userText='true';button.textContent=p.name
  button.onclick=()=>{welcomeDialog.close();switchProject(i)};const detail=document.createElement('small');detail.textContent=p.tracks.length+' '+(library.settings.locale==='en'?'tracks':'дорожек');row.append(button,detail);recentProjects.append(row)
 }
 welcomeDialog.showModal();syncVideo(true)
}
const shortcutDefaults={play:'Space',loop:'KeyL',cut:'KeyB',marker:'KeyM',region:'Shift+KeyM',remove:'Delete',duplicate:'Mod+KeyD',zoomIn:'Equal',zoomOut:'Minus'}
const shortcutNames={play:['Воспроизведение / пауза','Play / pause'],loop:['Повтор фрагмента','Loop'],cut:['Разрез клипа','Split clip'],marker:['Маркер','Marker'],region:['Цветная область','Region'],remove:['Удалить клип','Delete clip'],duplicate:['Дублировать','Duplicate clip'],zoomIn:['Увеличить масштаб','Zoom in'],zoomOut:['Уменьшить масштаб','Zoom out']}
const bindings=()=>({...shortcutDefaults,...(library.settings.shortcuts||{})})
function signature(e){
 const mod=e.metaKey||e.ctrlKey,shift=e.shiftKey,alt=e.altKey
 return [mod?'Mod':'',alt?'Alt':'',shift?'Shift':'',e.code].filter(Boolean).join('+')
}
const prettyKey=key=>key.replace('Mod+','⌘ ').replace('Alt+','⌥ ').replace('Shift+','⇧ ').replace('Key','').replace('Digit','').replace('Space','Space').replace('Equal','+').replace('Minus','−').replace('Delete','⌫')
let listeningKey=null
function openShortcuts(){
 if(document.querySelector('dialog[open]'))return
 drawShortcuts();shortcutsDialog.showModal()
}
function drawShortcuts(){
 shortcutList.replaceChildren()
 const current=bindings()
 for(const [id,names] of Object.entries(shortcutNames)){
  const row=document.createElement('div'),label=document.createElement('span'),button=document.createElement('button')
  row.className='shortcut-row';label.textContent=names[library.settings.locale==='en'?1:0];button.textContent=listeningKey===id?'…':prettyKey(current[id]);button.classList.toggle('listening',listeningKey===id)
  button.onclick=()=>{listeningKey=id;drawShortcuts()};row.append(label,button);shortcutList.append(row)
 }
 for(const [label,key] of [['Сохранить','⌘ S'],['Новый проект','⌘ N'],['Импорт аудио','⌘ I'],['Экспорт','⌘ E'],['Выделить все клипы','⌘ A'],['Отменить','⌘ Z'],['Повторить','⇧ ⌘ Z'],['Настройки','⌘ ,'],['Горячие клавиши','⌘ /']]){
  const row=document.createElement('div');row.className='shortcut-row';const name=document.createElement('span');name.textContent=label;const k=document.createElement('kbd');k.className='shortcut';k.textContent=key;row.append(name,k);shortcutList.append(row)
 }
}
function resetShortcuts(){library.settings.shortcuts={...shortcutDefaults};listeningKey=null;drawShortcuts();persist()}
shortcutsDialog.addEventListener('close',()=>{listeningKey=null})
let readyTakes=[],studioMode='sentence'
function sentenceAt(text,pos){
 let start=Math.max(0,Math.min(text.length,pos)),end=start
 while(start>0&&!/[.!?…\n]/.test(text[start-1]))start--
 while(end<text.length&&!/[.!?…\n]/.test(text[end]))end++
 if(end<text.length&&text[end]!=='\n')end++
 return text.slice(start,end).trim()
}
function openAIStudio(){
 if(render.disabled)return flash('Дождитесь завершения озвучки')
 aiMode.value='sentence';aiVariants.value='2';voiceEngineSelect.value='qwen-large';aiTemperature.value=library.settings.voiceTemperature||'.65';aiTemperatureValue.textContent=Number(aiTemperature.value).toFixed(2);renderStudioLines();send('modelStatus',voiceEngineSelect.value);aiStudio.showModal()
}
function chooseVoiceEngine(){library.settings.voiceEngine='qwen-large';persist();send('modelStatus','qwen-large')}
aiMode.onchange=()=>renderStudioLines()
aiTemperature.oninput=()=>{aiTemperatureValue.textContent=Number(aiTemperature.value).toFixed(2);library.settings.voiceTemperature=+aiTemperature.value;persist()}
function renderStudioLines(){
 const dialogue=aiMode.value!=='sentence',dub=aiMode.value==='dub'
 aiVariants.disabled=dialogue;if(dialogue)aiVariants.value='1'
 const text=script.value,selection=text.slice(script.selectionStart,script.selectionEnd).trim()
 let rows=dub?subtitles.map(x=>x.text):dialogue?(selection||text).split(/\n+/).map(x=>x.trim()).filter(Boolean).slice(0,24):[selection||sentenceAt(text,script.selectionStart)||text.trim()]
 if(!rows.length)rows=['']
 aiLines.replaceChildren()
 rows.forEach((line,i)=>{
  let chosen=selected,content=line
  const colon=line.indexOf(':')
  if(dialogue&&colon>0){let index=profiles.findIndex(x=>x[0].toLowerCase()===line.slice(0,colon).trim().toLowerCase());if(index>=0){chosen=index;content=line.slice(colon+1).trim()}}
  const row=document.createElement('div');row.className='ai-row';if(dub)row.dataset.at=String(subtitles[i].start)
  const top=document.createElement('div');top.className='row'
  const select=document.createElement('select');profiles.forEach(([name],idx)=>select.add(new Option(name,idx)));select.value=String(chosen)
  const label=document.createElement('label');label.textContent='Пауза после реплики, сек. '
  const pause=document.createElement('input');pause.type='number';pause.min=0;pause.max=10;pause.step=.1;pause.value=dialogue&&!dub&&i<rows.length-1?.3:0;label.append(pause);label.hidden=!dialogue||dub
  const area=document.createElement('textarea');area.value=content;area.rows=3;area.placeholder='Текст реплики'
  const pauseButton=document.createElement('button');pauseButton.textContent='+ пауза 0,5 с';pauseButton.type='button';pauseButton.onclick=()=>{const p=area.selectionStart;area.setRangeText('[pause:0.5]',p,area.selectionEnd,'end');area.focus()}
  const stressButton=document.createElement('button');stressButton.type='button';stressButton.textContent='+ ударение';stressButton.title='Добавить знак ударения после курсора; модель может интерпретировать его по-разному';stressButton.onclick=()=>{const p=area.selectionStart;area.setRangeText('\u0301',p,area.selectionEnd,'end');area.focus()}
  top.append(select,label,pauseButton,stressButton);row.append(top,area);aiLines.append(row)
 })
}
function startAIStudio(){
 const rows=[...aiLines.querySelectorAll('.ai-row')],dialogue=aiMode.value!=='sentence',dub=aiMode.value==='dub',jobs=[]
 for(let i=0;i<rows.length;i++){
  const row=rows[i],text=row.querySelector('textarea').value.trim(),p=profiles[+row.querySelector('select').value],pause=Number(row.querySelector('input').value)||0
  if(!text||!p?.[1])return flash('Заполните текст и точную расшифровку каждого голоса')
  for(let n=0;n<(dialogue?1:+aiVariants.value);n++)jobs.push({text,profile:p[2],transcript:p[1],language:aiLanguage.value,temperature:+aiTemperature.value,engine:'qwen-large',natural:library.settings.naturalVoice!==false,clean:library.settings.voiceCleanMode||'tone',name:dialogue?'Реплика '+(i+1)+' · '+p[0].slice(0,75):'Вариант '+(n+1)+' · '+text.slice(0,75),pause:dialogue?pause:0,at:dub?Number(row.dataset.at):null})
 }
 if(jobs.length>24)return flash('До 24 реплик за один запуск')
 studioMode=aiMode.value;readyTakes=[];render.disabled=true;render.textContent='Озвучка…';aiStudio.close();send('renderBatch',JSON.stringify(jobs))
}
function showTakes(list){
 readyTakes=list;takesList.replaceChildren()
 for(const take of list){
  let row=document.createElement('div');row.className='ai-row row'
  let label=document.createElement('div');label.className='take-name';label.textContent=take.name+' · '+take.duration.toFixed(1)+' c'
  const make=(label,action)=>{let b=document.createElement('button');b.textContent=label;b.onclick=action;return b}
  row.append(label,make('▶',()=>{stop();send('previewTake',take.id)}),make('Вставить',()=>insertTakes([take],false)),make('Заменить',()=>insertTakes([take],true)));takesList.append(row)
 }
 if(!takesDialog.open)takesDialog.showModal()
}
function insertTakes(list,replace=false){
 if(!list.length)return
 let target=replace?tracks.find(t=>t.clips.includes(chosen)):tracks[0]
 if(!target)return flash('Выберите клип для замены')
 checkpoint()
 if(!replace&&list.some(t=>t.at!=null)&&tracks.length<64){tracks.push({...defaultTrack(tracks.length),name:'Дубляж SRT'});rebuildTracks();target=tracks.at(-1);tab(panelIndex)}
 let at=replace?chosen.at:Math.max(0,...target.clips.map(x=>x.at+x.len/rate(target)))
 for(const take of list){
  if(!buffers.has(take.id)&&!waiting.has(take.id)){waiting.add(take.id);send('asset',take.id)}
  const previous=replace?chosen:null
  let clip={id:take.id,at:!replace&&take.at!=null?take.at:at,in:0,len:take.duration,name:take.name,gainDb:previous?.gainDb||0,fadeIn:Math.min(previous?.fadeIn||0,take.duration),fadeOut:Math.min(previous?.fadeOut||0,take.duration)}
  if(previous)target.clips.splice(target.clips.indexOf(previous),1,clip);else target.clips.push(clip)
  chosen=clip;at+=take.duration/rate(target)+take.pause
 }
 fit();draw();persist();takesDialog.close();const timed=list.filter(x=>x.at!=null).sort((a,b)=>a.at-b.at);const overlap=timed.some((x,i)=>i+1<timed.length&&x.at+x.duration>timed[i+1].at);flash(overlap?'Добавлено. Некоторые реплики пересекаются: отрегулируйте длину/скорость.':'Добавлено на таймлайн')
}
function insertAllTakes(){insertTakes(readyTakes,false)}
async function receive(type,a,b,c,d){
 if(type==='init'){
  if(a){
   let data=JSON.parse(a);profiles.splice(0,profiles.length,...data.profiles);library={...data,profiles};delete library.settings.asrProviderPath
  }else{
   if(!b)profiles.splice(0,profiles.length)
   if(c)tracks[0].clips.push({id:'sample',at:0,in:0,len:3.6,name:'Демо'})
   if(!b&&!c){project.textContent='Новый проект';script.value=''}
   library.projects.push(snapshot())
  }
  library.settings.voiceEngine='qwen-large';applyLayout();applyAppearance();load(library.projects[library.current]);ready=true;persist();route();if(library.settings.welcome===true)openWelcome();send('modelStatus','qwen-large');return
 }
 if(type==='micPermission'){const e=document.getElementById('micPermission');e.textContent=translateUI(a==='authorized'?'Доступ к микрофону разрешён':a==='undetermined'?'Разрешение будет запрошено при первой записи':'Доступ к микрофону закрыт');document.getElementById('micPrivacyButton').hidden=a==='authorized';return}
 if(type==='modelUnloaded'){flash('Модель выгружена из памяти');return}
 if(type==='modelDownloadProgress'){
   if(!modelDownloadDialog.open){if(modelOfferDialog.open)modelOfferDialog.close();modelDownloadDialog.showModal()}
   const downloaded=Math.min(Number(a)||0,Number(b)||2331531515),total=Number(b)||2331531515
   modelDownloadBar.max=total;modelDownloadBar.value=downloaded
   modelDownloadBytes.textContent=(downloaded/1e9).toFixed(2)+' / '+(total/1e9).toFixed(2)+' GB · '+Math.floor(downloaded/total*100)+'%'
   return
 }
 if(type==='modelDownloadFailed'){if(modelDownloadDialog.open)modelDownloadDialog.close();return}
 if(type==='modelStatus'){const engine=arguments[6]||'qwen-large',title=engine==='chatterbox'?'Chatterbox Multilingual V3':engine==='qwen-large'?'Qwen3-TTS 1.7B Base 4-bit':'Qwen3-TTS 0.6B Base 4-bit';modelInfo.textContent=d?translateUI('Загрузка отсутствующих файлов модели…'):a?title+' · '+translateUI('локальная модель установлена')+' · '+(Number(b)/1e9).toFixed(2)+' '+translateUI('ГБ'):' '+translateUI('Модель не найдена');aiStart.disabled=!a||d;modelRepair.disabled=d;if(engine==='qwen-large'&&!a&&!d&&!modelOfferSeen){modelOfferSeen=true;modelOfferDialog.showModal()}return}
 if(type==='modelRepairDone'){if(modelDownloadDialog.open)modelDownloadDialog.close();flash('Модель проверена и восстановлена');return}
 if(type==='transcriptDone'||type==='transcriptError'){
  const job=transcriptionJob;if(!job||job.job!==a)return
  transcriptionJob=null;transcribeButton.disabled=false;transcribeButton.textContent=translateUI('Расшифровать локально')
  if(details.open&&voiceDraft?.id===job.profile){
   if(type==='transcriptError'){transcriptStatus.classList.add('error');transcriptStatus.textContent=translateUI(b);return}
   if(job.locale!==transcribeLanguage.value){transcriptStatus.textContent=translateUI('Язык изменён. Повторите распознавание.');return}
   words.value=b;transcriptStatus.classList.remove('error');transcriptStatus.textContent=translateUI('Проверьте расшифровку и сохраните')+(c?' · '+c:'')
  }else if(type==='transcriptDone')flash('Расшифровка готова; профиль уже закрыт')
  return
 }
 if(type==='batchProgress'){render.disabled=true;render.textContent='Озвучка '+a+'/'+b;return}
 if(type==='batchError'){render.disabled=false;render.textContent='Озвучить';error(a);return}
 if(type==='batchDone'){render.disabled=false;render.textContent='Озвучить';const list=JSON.parse(a);if(list.length)showTakes(list);if(b)flash('Не все варианты готовы: '+b);if(!list.length)error(b||'Нет аудио');return}
 if(type==='videoAudioDone'){if(videoJob===a){videoJob=null;await receive('audioMeta',0,b,c,d)}return}
 if(type==='videoAudioError'){if(videoJob===a){videoJob=null;error(b)}return}
 if(type==='videoImportCancelled'){if(videoJob===a)videoJob=null;return}
 if(type==='videoTranscriptDone'){if(videoTranscriptJob===a){videoTranscriptJob=null;const list=JSON.parse(b);if(list.length){subtitles=list;persist();syncVideo(true);flash('Распознано '+list.length+' реплик'+(c?' · '+c:'')+'; проверьте текст и тайминг')}else flash('Речь не распознана')}return}
 if(type==='videoTranscriptError'){if(videoTranscriptJob===a){videoTranscriptJob=null;error(b)}return}
 if(type==='videoExportProgress'){setExportProgress('videoMux',a);return}
 if(type==='videoExportDone'){finishExportProgress(a,translateUI(b==='passthrough'?'Видео сохранено без перекодирования':'Видео сохранено'));return}
 if(type==='videoExportError'){exportBusy=false;closeExportProgress();error(a);return}
 if(type==='videoImported'){if(videoJob===a){videoJob=null;stop();videoAsset=JSON.parse(b);send('loadVideo',JSON.stringify(videoAsset));updateVideoUI();fit();draw();persist();tab(2);syncVideo(true)}return}
 if(type==='videoImportError'){if(videoJob===a){videoJob=null;error(b)}return}
 if(type==='srtImported'){const list=parseSRT(a);if(!list.length)return error('Не найдены корректные субтитры');subtitles=list;persist();syncVideo(true);flash('Субтитры: '+list.length);return}
 if(type==='srtSaved'){flash('Субтитры сохранены: '+a);return}
 if(type==='saved')return flash('Проект сохранён')
 if(type==='dropImportQueued'){pendingDrops.set(a,{track:Number(b),at:Number(c),project:Number(d),name:arguments[5],duration:0,progress:null});drawPendingDrops();return}
 if(type==='dropImportProgress'){const p=pendingDrops.get(a);if(p){p.at=Number(b);p.duration=Number(c);p.progress=Number(d);drawPendingDrops()}return}
 if(type==='dropImportError'){pendingDrops.delete(a);drawPendingDrops();return error(b)}
 if(type==='droppedAudioMeta'){
  if(arguments[7])pendingDrops.delete(arguments[7]);drawPendingDrops();
  if(Number(arguments[6])!==library.current)return flash('Проект изменился; перетащите файл повторно')
  await receive('audioMeta',a,b,c,d,arguments[5]);return
 }
 if(type==='recordingSaved'){const peak=capturePeaks.reduce((m,v)=>Math.max(m,v),0);captureSaving=false;captureInfo=null;capturePeaks=[];updateRecordTarget();draw();pendingVoiceDraft=null;flash(peak<.025?'Запись сохранена, но сигнал очень тихий. Проверьте вход и уровень микрофона.':'Аудиозапись сохранена. Создайте голосовой профиль из меню клипа.');return}
 if(type==='projectFileSaved')return flash('Сохранено: '+a)
 if(type==='openedProject'){
  const p=JSON.parse(a),idx=profiles.findIndex(x=>x[2]===b)
  p.selected=Math.max(0,idx);persist();library.projects.push(p);switchProject(library.projects.length-1);flash('Проект открыт');return
 }
 if(type==='devices')return deviceList(a,b,c)
 if(type==='playing'){if(+a===serial){nativeTrackMeters=null;pending=false;running=true;start=performance.now()+1000*(Number(b)||0);play.textContent='Ⅱ';fxRedraw?.();syncVideo(true)}return}
 if(type==='previewFallback'){if(+a===serial&&pending){livePreview=false;flash('Резервное воспроизведение: '+b);legacyPreview(serial)}return}
 if(type==='auList'){auLoading=false;auOptions=JSON.parse(a);if(!fx.hidden){tab(1);const item=eq.querySelector('details:last-child');if(item)item.open=true}return}
 if(type==='auReady'){if(auJob?.job===a){const job=auJob;auJob=null;const track=tracks[job.track.i];if(track===job.track){track.fx=trackFX(track);track.fx.plugin=JSON.parse(b);persist();tab(1);const item=eq.querySelector('details:last-child');if(item)item.open=true;flash('Audio Unit подключён')}}return}
 if(type==='auError'){if(auJob?.job===a){auJob=null;error(b)}return}
 if(type==='stemsProgress'){if(splitJob?.job===a)flash(translateUI('Разделение аудио')+' · '+Math.round(Number(b)/Math.max(1,Number(c))*100)+'%');return}
 if(type==='stemsError'){if(splitJob?.job===a){splitJob=null;error(b)}return}
 if(type==='stemsDone'){
  const job=splitJob;if(!job||job.job!==a)return
  splitJob=null
  try{
   const t=tracks.find(x=>x.clips.includes(job.clip)),voice=JSON.parse(c),bed=JSON.parse(arguments[5])
   if(!t||(job.mode==='both'&&tracks.length>=64)||rate(t)!==1)return flash('Клип изменился; исходник сохранён')
   const old=job.clip,base=clone(old)
   checkpoint();if(b)buffers.set(b,voice);if(d)buffers.set(d,bed)
   if(job.mode==='instrumental'){
    old.id=d;old.name=base.name+' · '+translateUI('Минусовка');old.len=Math.min(old.len,bed.duration-old.in);chosen=old
   }else{
    old.id=b;old.name=base.name+' · '+translateUI('Вокал');old.len=Math.min(old.len,voice.duration-old.in)
    if(job.mode==='both'){
     const background=defaultTrack(tracks.length);background.name=translateUI('Минусовка');background.nameCustomized=true;background.vol=t.vol
     background.clips=[{...base,id:d,name:base.name+' · '+translateUI('Минусовка'),len:Math.min(base.len,bed.duration-base.in)}]
     tracks.push(background)
    }
   }
   rebuildTracks();tab(panelIndex);draw();persist();flash('Голос и фон разделены · ⌘Z для отмены')
  }catch(e){error('Не удалось открыть разделённые дорожки')}
  return
 }
 if(type==='cleanupError'){if(cleanupJob?.job===a){cleanupJob=null;error(b)}return}
 if(type==='cleanupDone'){
  const job=cleanupJob;if(!job||job.job!==a)return
  cleanupJob=null
  try{
   const buffer=JSON.parse(c)
   const t=tracks.find(t=>t.clips.includes(job.clip));if(!t){flash('Клип изменился; исходник сохранён');return}
   buffers.set(b,buffer);checkpoint();job.clip.id=b;job.clip.len=Math.min(job.clip.len,buffer.duration-job.clip.in);job.clip.name+=job.mode==='breath'?' · Breath':job.mode==='voice-clarity'?' · Clarity':' · Clean';chosen=job.clip;draw();persist();flash('Готово · оригинал сохранён, ⌘Z для отмены')
  }catch(e){error('Не удалось открыть обработанный результат')}
  return
 }
 if(type==='exportStarted'){startExportProgress(a,b,c,d,arguments[5],arguments[6],arguments[7]);return}
 if(type==='exportProgress'){setExportProgress(a,b);return}
 if(type==='exportWarning'){flash(a);return}
 if(type==='exportDone'){finishExportProgress(a,'Peak '+Number(b).toFixed(1)+' dBFS · '+(Number(d)>-100?Number(d).toFixed(1)+' LUFS':'LUFS —'));return}
 if(type==='spectrum'){if(panelIndex===1&&a===fxTrackIndex&&Array.isArray(b)){fxSpectrum=b;fxRedraw?.()}return}
 if(type==='trackMeters'){nativeTrackMeters=a;return}
 if(type==='meter'){masterPeak.textContent=Number(a)<-100?'−∞':Number(a).toFixed(1);masterLufs.textContent=Number(c)<=-100?'—':Number(c).toFixed(1);return}
 if(type==='exportCancelled'){exportBusy=false;closeExportProgress();flash('Экспорт отменён');return}
 if(type==='mixError'){if(a==='export'){exportBusy=false;closeExportProgress();error(b)}else if(+a===serial){stop();error(b)}return}
 if(type==='routeChanged'){if(running||pending){stop();toggle()}return}
 if(type==='record'){
  capturePending=false;captureSaving=false;captureMode=a
  captureInfo={mode:a,track:Number.isInteger(b)?b:armedTrack,at:Number.isFinite(c)?c:Math.max(0,position()),elapsed:0,receivedAt:performance.now()};armedTrack=captureInfo.track;capturePeaks=[]
  renderRecordButton(true)
  recordTrack.textContent='■';recordTrack.setAttribute('aria-pressed','true');updateRecordTarget();drawRecording();return
 }
 if(type==='recordProgress'){
  if(!captureMode||!captureInfo)return
  captureInfo.elapsed=Math.max(captureInfo.elapsed,Number(a)||0);captureInfo.receivedAt=performance.now();if(Array.isArray(b))capturePeaks.push(...b)
  const end=captureInfo.at+captureInfo.elapsed;clock.textContent=new Date(end*1000).toISOString().slice(11,23)
  if(end>view+span*.94){view=Math.max(0,end-span*.7);draw()}else drawRecording()
  updateRecordTarget();return
 }
 if(type==='recordStopped'||type==='recordFailed'){
  capturePending=false;captureSaving=type==='recordStopped';captureMode=null
  if(!captureSaving){captureInfo=null;capturePeaks=[];pendingVoiceDraft=null;drawRecording()}
  renderRecordButton(false);recordTrack.textContent='●';recordTrack.setAttribute('aria-pressed','false');updateRecordTarget();drawRecording();return
 }
 if(type==='recordWarning'){flash(a);return}
 if(type==='voiceExported'){flash('Экспорт: '+a);return}
 if(type==='voice'){startVoiceDraft(b,a,'',null,false);return}
 if(type==='missing'){waiting.delete(a);return error('Не найден аудиофайл библиотеки '+a)}
 if(type==='assetPCM'||type==='assetPCMError'){const job=pcmWaiting.get(a);if(!job)return;pcmWaiting.delete(a);if(type==='assetPCMError'){job.reject(Error(b));return}try{job.resolve(await ctx.decodeAudioData(Uint8Array.from(atob(b),x=>x.charCodeAt(0)).buffer))}catch(e){job.reject(e)}return}
 if(type==='waveformDetail'){detailWaiting.delete(a);waveDetails.set(a,JSON.parse(b));if(waveDetails.size>24)waveDetails.delete(waveDetails.keys().next().value);draw();return}
 if(type==='waveformDetailError'){detailWaiting.delete(a);return}
 if(type==='error'||type==='audio'||type==='audioMeta'){render.disabled=false;render.textContent='Озвучить'}
 if(type==='error'){stop();return error(a)}
 let id=(type==='asset'||type==='assetMeta')?a:b
 try{
  let buf=type==='assetMeta'||type==='audioMeta'?JSON.parse(type==='assetMeta'?b:c):await ctx.decodeAudioData(Uint8Array.from(atob(type==='asset'?b:c),x=>x.charCodeAt(0)).buffer)
  buffers.set(id,buf)
  if(type==='audio'||type==='audioMeta'){
   let t=tracks[a];if(!t)return flash('Дорожка больше не существует')
   checkpoint()
   if(t.clips.length===1&&t.clips[0].id==='sample'&&t.clips[0].at===0&&t.clips[0].len===3.6)t.clips=[]
   let place=arguments[5],at=typeof place==='number'&&Number.isFinite(place)&&place>=0?place:Math.max(0,...t.clips.map(x=>x.at+x.len/rate(t)))
   const recordMode=arguments[6];chosen={id,at,in:0,len:buf.duration,name:recordMode?translateUI('Запись микрофона'):d};t.clips.push(chosen);offset=at;fit()
   if(recordMode&&ready){pendingVoiceDraft=null;library.projects[library.current]=snapshot();send('save',JSON.stringify(library),'recording')}
   else{persist();if(captureSaving){captureSaving=false;captureInfo=null;capturePeaks=[];updateRecordTarget()}}
  }
  draw()
 }catch(e){error('Не удалось прочитать аудио '+(d||id))}
 finally{waiting.delete(id)}
}
const rate=t=>t.i===0?+speed.value:1
// Fades are expressed in source seconds. Automatic crossfades apply only to
// partial intersections on the same lane; fully contained clips remain layers.
const clamp=(x,a,b)=>Math.min(b,Math.max(a,x))
function clipFades(c,t){
 let a=clamp(Number(c.fadeIn)||0,0,c.len),b=clamp(Number(c.fadeOut)||0,0,c.len),r=rate(t)
 if(library.settings.crossfade!==false){
  const end=c.at+c.len/r
  for(const d of t.clips){
   if(d===c)continue
   const otherEnd=d.at+d.len/r
   if(d.at<c.at&&otherEnd>c.at&&otherEnd<end)a=Math.max(a,(otherEnd-c.at)*r)
   if(c.at<d.at&&end>d.at&&end<otherEnd)b=Math.max(b,(end-d.at)*r)
  }
 }
 return {fadeIn:Math.min(a,c.len),fadeOut:Math.min(b,c.len),gainDb:clamp(Number(c.gainDb)||0,-36,6)}
}
function envelope(f,len,x){
 const a=f.fadeIn>0?x/f.fadeIn:1,b=f.fadeOut>0?(len-x)/f.fadeOut:1
 return clamp(Math.min(a,b),0,1)
}
function envelopePoints(f,len,skip){
 const points=[skip,len,f.fadeIn,len-f.fadeOut]
 if(f.fadeIn+f.fadeOut>len&&f.fadeIn>0&&f.fadeOut>0)points.push(len*f.fadeIn/(f.fadeIn+f.fadeOut))
 return [...new Set(points.filter(x=>x>=skip&&x<=len))].sort((a,b)=>a-b)
}
function magnetic(value,t,c,width,mode,bypass=false){
 const step=+library.settings.snap,grid=step?Math.round(value/step)*step:value
 if(bypass||library.settings.magnet===false)return bypass?value:grid
 const radius=8*span/Math.max(1,width)
 let best=grid,dist=radius,r=rate(t)
 const edges=[0,offset,...markers.flatMap(m=>[m.start,...(m.end!=null?[m.end]:[])]),...t.clips.filter(x=>x!==c).flatMap(x=>[x.at,x.at+x.len/r])]
 for(const edge of edges){
  for(const target of mode==='move'?[edge,edge-c.len/r]:[edge]){
   const d=Math.abs(target-value)
   if(d<dist){best=target;dist=d}
  }
 }
 return Math.max(0,best)
}
let splitJob=null
function splitClip(t,c,engine="quality",mode="both"){
 if(splitJob||cleanupJob)return flash('Обработка уже выполняется')
 if(mode==='both'&&tracks.length>=64)return flash('64 дорожки — лимит этой сборки')
 if(rate(t)!==1)return flash('Перед разделением установите скорость 1,0×')
 stop();const job=Date.now().toString(36);splitJob={job,clip:c,track:t,mode,engine}
 send('splitClip',job,c.id,engine,mode);flash('Разделяю голос и фон локально…')
}
let cleanupJob=null
function cleanupClip(t,c,mode){
 if(cleanupJob||splitJob)return flash('Обработка уже выполняется')
 const range=loop.range
 let a=-1,b=-1
 if(range){
  a=c.in+Math.max(0,range[0]-c.at)*rate(t);b=c.in+Math.min(c.len,(range[1]-c.at)*rate(t))
  if(b<=a){a=-1;b=-1}
 }
 if(mode==='breath'&&(a<0||b-a<.015))return flash('Выделите область дыхания на линейке (Loop)')
 const job=String(Date.now())+Math.random();stop();cleanupJob={job,clip:c,mode}
 send('cleanupClip',job,c.id,mode,a,b)
 flash(mode==='breath'?'Ослабляю выделённое дыхание…':'Локально очищаю копию клипа…')
}
function clipMenu(el,t,c){
 const gainLabel=document.createElement('label'),slider=document.createElement('input'),number=document.createElement('b')
 slider.type='range';slider.min=-36;slider.max=6;slider.step=.5;slider.value=Number(c.gainDb)||0
 gainLabel.textContent='Громкость';number.textContent=signedDb(+slider.value)+' dB';gainLabel.append(slider,number)
 slider.oninput=()=>number.textContent=signedDb(+slider.value)+' dB'
 slider.onchange=()=>{checkpoint();c.gainDb=+slider.value;draw();persist()}
 menu(el,[[c.name,null,null,true],[gainLabel],['Fade In 0.5 с',()=>{checkpoint();c.fadeIn=Math.min(c.len,.5*rate(t));draw();persist()}],['Fade Out 0.5 с',()=>{checkpoint();c.fadeOut=Math.min(c.len,.5*rate(t));draw();persist()}],['Сбросить ручные Fade',()=>{checkpoint();c.fadeIn=0;c.fadeOut=0;draw();persist()}],['Сбросить громкость',()=>{checkpoint();c.gainDb=0;draw();persist()}],['Удалить выбранные клипы',()=>editClip('delete')],['Использовать как образец голоса',()=>startVoiceDraft(c.id,c.name,'',null,true)],['Разделить голос и фон · HQ (GPU)',()=>splitClip(t,c,'quality','both')],['Создать минусовку · HQ (GPU)',()=>splitClip(t,c,'quality','instrumental')],['Оставить только вокал · HQ (GPU)',()=>splitClip(t,c,'quality','vocals')],['Разделить голос и фон · MDX',()=>splitClip(t,c,'fast','both')],['Очистить голос · мягко (копия)',()=>cleanupClip(t,c,'voice-gentle')],['Очистить голос · усиленно (копия)',()=>cleanupClip(t,c,'voice-clarity')],['Шумоподавление · обработать копию',()=>cleanupClip(t,c,'noise')],['Ослабить дыхание в Loop (−18 dB)',()=>cleanupClip(t,c,'breath')]])
}

const audioDuration=()=>Math.max(0,...tracks.flatMap(t=>t.clips.map(c=>c.at+c.len/rate(t))))
const duration=()=>Math.max(audioDuration(),videoAsset?.duration||0)
function fit(){view=0;span=Math.max(5,duration()*1.08)}
function checkpoint(){
 stop();undoStack.push({tracks:snapshot().tracks,markers:clone(markers)});if(undoStack.length>60)undoStack.shift();redoStack=[]
}
function undo(back=true){
 let from=back?undoStack:redoStack,to=back?redoStack:undoStack
 if(!from.length)return
 to.push({tracks:snapshot().tracks,markers:clone(markers)});load({...snapshot(),...from.pop()});persist()
}
function getClipSelection(){
 const valid=tracks.flatMap(t=>t.clips)
 if(chosen&&!multiSelection.has(chosen))return valid.includes(chosen)?[chosen]:[]
 return [...multiSelection].filter(c=>valid.includes(c))
}
function syncMixerClipGain(){const selectedSet=new Set(getClipSelection());for(let i=0;i<tracks.length;i++){const label=document.querySelector('[data-clip-gain="'+i+'"]');if(!label)continue;const clips=tracks[i].clips.filter(c=>selectedSet.has(c));const values=[...new Set(clips.map(c=>Number(c.gainDb)||0))];label.textContent=values.length===1?'CLIP '+signedDb(values[0])+' dB':values.length?'CLIP ×'+clips.length:'CLIP —'}}
function paintSelection(){
 const selectedSet=new Set(getClipSelection());syncMixerClipGain()
 timeline.querySelectorAll('.clip').forEach(el=>el.classList.toggle('selected',selectedSet.has(el._clip)))
}
function selectClipSet(items){
 multiSelection=new Set(items);chosen=items.at(-1)||null;paintSelection()
}
function pick(c){multiSelection.clear();chosen=c;if(c)multiSelection.add(c);paintSelection()}
function toggleClipSelection(c){
 const set=new Set(getClipSelection());if(set.has(c))set.delete(c);else set.add(c);selectClipSet([...set])
}
function selectAllClipsFromShortcut(){
 const active=document.activeElement
 if(active?.matches('textarea,input[type=text],input:not([type]),[contenteditable=true]')){if(active.select)active.select();else document.execCommand('selectAll');return}
 if(document.querySelector('dialog[open]')||captureMode||captureSaving)return
 selectClipSet(tracks.flatMap(t=>t.clips));if(chosen)flash(translateUI('Выбрано клипов:')+' '+getClipSelection().length)
}
// Select actual visible clip rectangles, not whole track rows. In particular a
// drag begun in the upper gutter of Music can select Voice without Music.
function clipsInsideMarquee(left,right,top,bottom){
 const viewport=timeline.getBoundingClientRect(),inside=[]
 for(const el of timeline.querySelectorAll('.clip')){
  const r=el.getBoundingClientRect(),lane=el.closest('.lane')?.getBoundingClientRect()
  if(!lane||!el._clip)continue
  const l=Math.max(r.left,lane.left,viewport.left), rr=Math.min(r.right,lane.right,viewport.right)
  const t=Math.max(r.top,lane.top,viewport.top), bb=Math.min(r.bottom,lane.bottom,viewport.bottom)
  if(rr>l&&bb>t&&rr>left&&l<right&&bb>top&&t<bottom)inside.push(el._clip)
 }
 return inside
}
function beginMarquee(e){
 if(e.button!==0||captureMode||capturePending||captureSaving||e.target.closest('.clip,input,.splitter'))return
 const lane=e.target.closest('.lane');if(!lane)return
 const addButton=e.target.closest('.lane > button')
 const track=tracks.find(t=>t.lane===lane);if(!track)return
 if(!addButton)e.preventDefault()
 e.stopPropagation();armRecordingTrack(track.i)
 const startX=e.clientX,startY=e.clientY,previous=getClipSelection(),initial=(e.shiftKey||e.metaKey||e.ctrlKey)?previous:[]
 let moved=false,box=document.createElement('div');box.className='clip-marquee';box.hidden=true;document.body.append(box)
 const move=m=>{
   if(Math.hypot(m.clientX-startX,m.clientY-startY)<4&&!moved)return
   moved=true;if(m.cancelable)m.preventDefault()
   box.hidden=false;const left=Math.min(startX,m.clientX),right=Math.max(startX,m.clientX),top=Math.min(startY,m.clientY),bottom=Math.max(startY,m.clientY)
   Object.assign(box.style,{left:left+'px',top:top+'px',width:(right-left)+'px',height:(bottom-top)+'px'})
   selectClipSet([...new Set([...initial,...clipsInsideMarquee(left,right,top,bottom)])])
 }
 const end=m=>{
   window.removeEventListener('pointermove',move);window.removeEventListener('pointerup',end);window.removeEventListener('pointercancel',end);box.remove()
   if(m.type==='pointercancel'){selectClipSet(previous);return}
   if(!moved){if(addButton)return;if(!initial.length)pick(null);const rect=lane.getBoundingClientRect();seek(view+clamp((startX-rect.left)/rect.width,0,1)*span)}
   else{
    // A completed drag starting on the empty-lane add button is selection,
    // never a request to open the file picker.
    if(addButton){const suppress=ev=>{ev.preventDefault();ev.stopImmediatePropagation()};addButton.addEventListener('click',suppress,{capture:true,once:true});setTimeout(()=>addButton.removeEventListener('click',suppress,true),0)}
    if(getClipSelection().length)flash(translateUI('Выбрано клипов:')+' '+getClipSelection().length)
   }
 }
 window.addEventListener('pointermove',move,{passive:false});window.addEventListener('pointerup',end);window.addEventListener('pointercancel',end)
}
timeline.addEventListener('pointerdown',beginMarquee)

function editClip(action){
 if(captureMode||capturePending||captureSaving)return flash('Сначала завершите запись')
 const groups=getClipSelection()
 if(action==='delete'&&groups.length){
  checkpoint();const remove=new Set(groups)
  tracks.forEach(t=>t.clips=t.clips.filter(c=>!remove.has(c)))
  chosen=null;multiSelection.clear();draw();persist();flash(translateUI('Удалено клипов:')+' '+groups.length);return
 }
 if(groups.length>1)return flash('Выберите один клип для этой операции')
 let t=tracks.find(t=>t.clips.includes(chosen))
 if(!t)return flash('Выберите клип на дорожке')
 let c=chosen,part=(position()-c.at)*rate(t)
 if(action==='cut'&&(part<.015||part>c.len-.015))return flash('Поставьте курсор внутри клипа')
 checkpoint()
 if(action==='cut'){
  chosen={...c,at:offset,in:c.in+part,len:c.len-part,fadeIn:0,fadeOut:Math.min(Number(c.fadeOut)||0,c.len-part)};c.len=part;c.fadeIn=Math.min(Number(c.fadeIn)||0,part);c.fadeOut=0;t.clips.push(chosen)
 }else if(action==='copy'){
  chosen={...c,at:c.at+c.len/rate(t)};t.clips.push(chosen);if(duration()>span+view)fit()
 }else{t.clips.splice(t.clips.indexOf(c),1);chosen=null}
 draw();persist()
}
function dragClip(e,t,c){
 e.stopPropagation();if(e.button!==0)return
 stop();pick(c)
 let mode=e.target.dataset.edge,x=e.clientX,origin={...c},r=rate(t),changed=false,width=t.lane.clientWidth
 const grid=(v,ev,mode)=>magnetic(v,t,c,width,mode,ev.altKey)
 offset=Math.max(0,view+(x-t.lane.getBoundingClientRect().left)/width*span);draw()
 window.onpointermove=ev=>{
  if(!changed&&Math.abs(ev.clientX-x)<3)return
  if(!changed){checkpoint();changed=true;document.body.classList.add('dragging-clip')}
  let delta=(ev.clientX-x)/width*span
  if(mode==='fade-in'){
   c.fadeIn=clamp((Number(origin.fadeIn)||0)+delta*r,0,c.len)
  }else if(mode==='fade-out'){
   c.fadeOut=clamp((Number(origin.fadeOut)||0)-delta*r,0,c.len)
  }else if(mode==='left'){
   let diff=Math.max(-origin.at,-origin.in/r,Math.min((origin.len-.02)/r,grid(origin.at+delta,ev,'trim')-origin.at))
   c.at=origin.at+diff;c.in=origin.in+diff*r;c.len=origin.len-diff*r;c.fadeIn=clamp((Number(origin.fadeIn)||0)-Math.max(0,diff*r),0,c.len);c.fadeOut=Math.min(Number(origin.fadeOut)||0,c.len)
  }else if(mode==='right'){
   c.len=Math.max(.02,Math.min(buffers.get(c.id).duration-c.in,(grid(origin.at+origin.len/r+delta,ev,'trim')-origin.at)*r));c.fadeIn=Math.min(Number(origin.fadeIn)||0,c.len);c.fadeOut=clamp((Number(origin.fadeOut)||0)-Math.max(0,origin.len-c.len),0,c.len)
  }else{
   c.at=Math.max(0,grid(origin.at+delta,ev,'move'))
   let target=tracks.find(z=>{let rect=z.lane.getBoundingClientRect();return ev.clientY>=rect.top&&ev.clientY<rect.bottom})
   if(target&&target!==t){t.clips.splice(t.clips.indexOf(c),1);target.clips.push(c);t=target}
  }
  draw()
 }
 window.onpointerup=window.onpointercancel=()=>{
  window.onpointermove=window.onpointerup=window.onpointercancel=null;document.body.classList.remove('dragging-clip')
  if(changed){if(duration()>view+span)fit();persist();draw()}
 }
}
function graph(context,t,c,pos,destination=context.destination,pcm=buffers.get(c.id)){
 let src=context.createBufferSource();src.buffer=pcm;src.playbackRate.value=rate(t)
 const f=clipFades(c,t),skip=Math.max(0,pos-c.at)*rate(t),when=Math.max(0,c.at-pos),clipGain=context.createGain(),scale=Math.pow(10,f.gainDb/20)
 if(skip>=c.len)return
 const points=envelopePoints(f,c.len,skip)
 clipGain.gain.setValueAtTime(scale*envelope(f,c.len,skip),when)
 for(const x of points.slice(1))clipGain.gain.linearRampToValueAtTime(scale*envelope(f,c.len,x),when+(x-skip)/rate(t))
 src.connect(clipGain);clipGain.connect(destination)
 src.start(when,c.in+skip);src.stop(when+(c.len-skip)/rate(t))
}
// This is the portable WebAudio fallback/Loop/export graph. Native preview
// uses Apple Audio Units; parameter mapping is close, not bit-identical.
function trackGraph(context,t){
 let input=context.createGain(),last=input,f=trackFX(t)
 input.gain.value=gain(t)
 f.frequency.forEach((hz,i)=>{let eq=context.createBiquadFilter();eq.type=['lowshelf','peaking','highshelf'][i];eq.frequency.value=hz;eq.Q.value=1/(2*Math.sinh(Math.LN2*f.bandwidth/2));eq.gain.value=t.eq[i];last.connect(eq);last=eq})
 if(f.compressor){let comp=context.createDynamicsCompressor();comp.threshold.value=f.threshold;comp.knee.value=4;comp.ratio.value=clamp(1+(40-f.headroom)/5,1,12);comp.attack.value=f.attack;comp.release.value=f.release;last.connect(comp);last=comp}
 if(f.delay&&f.delayMix>0){
  let dry=context.createGain(),wet=context.createGain(),d=context.createDelay(2),feedback=context.createGain(),sum=context.createGain()
  d.delayTime.value=f.delayTime;feedback.gain.value=f.delayFeedback/100;dry.gain.value=1-f.delayMix/100;wet.gain.value=f.delayMix/100
  last.connect(dry);dry.connect(sum);last.connect(d);d.connect(feedback);feedback.connect(d);d.connect(wet);wet.connect(sum);last=sum
 }
 if(f.reverb&&f.reverbMix>0){
  let dry=context.createGain(),wet=context.createGain(),conv=context.createConvolver(),sum=context.createGain(),frames=Math.ceil(context.sampleRate*1.3)
  const ir=context.createBuffer(2,frames,context.sampleRate)
  for(let ch=0;ch<2;ch++){let state=12345+ch*113,buf=ir.getChannelData(ch);for(let j=0;j<frames;j++){state=(Math.imul(state,1664525)+1013904223)>>>0;buf[j]=(state/4294967296*2-1)*Math.pow(1-j/frames,3)}}
  conv.buffer=ir;dry.gain.value=1-f.reverbMix/100;wet.gain.value=f.reverbMix/100
  last.connect(dry);dry.connect(sum);last.connect(conv);conv.connect(wet);wet.connect(sum);last=sum
 }
 if(f.limiter){let g=context.createGain(),lim=context.createDynamicsCompressor();g.gain.value=Math.pow(10,f.limiterGain/20);lim.threshold.value=-1;lim.knee.value=0;lim.ratio.value=20;lim.attack.value=.001;lim.release.value=.06;last.connect(g);g.connect(lim);last=lim}
 last.connect(context.destination);return input
}
function bounds(){
 const end=duration(),[a,b]=loop.range||[0,end]
 return a<Math.min(b,end)?[a,Math.min(b,end)]:[0,end]
}
function position(){
 const p=offset+(running?Math.max(0,performance.now()-start)/1000:0)
 if(!running||!loop.enabled)return p
 const [a,b]=bounds()
 return b>a?a+(p-a)%(b-a):0
}
function setLoop(enabled,range){
 const resume=running||pending
 stop();loop={enabled,range}
 if(enabled)offset=bounds()[0]
 draw();persist()
 if(resume)toggle()
}
function toggleLoop(){setLoop(!loop.enabled,loop.range)}
function stop(){offset=position();running=false;pending=false;serial++;play.textContent='▶';fxSpectrum=null;fxRedraw?.();send('stop')}
function toggle(){
 if(running||pending)return stop()
 if(!duration())return flash('Добавьте звук или видео')
 if(offset>=duration())offset=0
 if(loop.enabled){const [a,b]=bounds();if(offset<a||offset>=b)offset=a}
 if(videoAsset&&!tracks.some(t=>t.clips.some(c=>c.at+c.len/rate(t)>offset))){running=true;pending=false;start=performance.now();play.textContent='Ⅱ';serial++;syncVideo(true);return}
 pending=true;play.textContent='…';const token=++serial
 livePreview=!loop.enabled
 if(!livePreview){saveMix(true,token);return}
 // Use the native realtime preview graph, retaining the offline path for loop/export.
 const plan=makePlan(offset)
 send('preview',JSON.stringify(plan),token)
}
let restart,livePreview=false
function levels(){
 persist()
 if((running||pending)&&livePreview){
  send('previewLevels',JSON.stringify(tracks.map(t=>({gain:gain(t),eq:t.eq,fx:trackFX(t)}))))
  return
 }
 if(running||pending){
  clearTimeout(restart);let token=serial
  restart=setTimeout(()=>{if(token===serial){stop();toggle()}},150)
 }
}
function changeSpeed(){if(duration()>view+span)fit();seek(position());persist()}
function seek(p){let resume=running||pending;stop();offset=p;if(p<view||p>view+span)view=Math.max(0,p-span/2);draw();if(resume)toggle()}
function zoomLimit(){return Math.max(320,duration()*2)}
function zoomAt(f,x){
 const rect=tracks[0]?.lane.getBoundingClientRect(),ratio=rect?clamp((x-rect.left)/rect.width,0,1):.5
 const time=view+ratio*span;span=clamp(span*f,.25,zoomLimit());view=clamp(time-ratio*span,0,Math.max(0,duration()-span));draw()
}
function zoom(f){span=clamp(span*f,.25,zoomLimit());view=Math.max(0,position()-span/2);draw();persist()}
function applyTimelineHeight(){
 const v=Number(library.settings.timelineHeight)||0
 timeline.classList.toggle('custom-lane-height',v>=64)
 if(v>=64)timeline.style.setProperty('--lane-height',clamp(v,64,300)+'px')
 else timeline.style.removeProperty('--lane-height')
}
function setVerticalZoom(v,save=true){
 library.settings.timelineHeight=clamp(Number(v)||88,64,300);applyTimelineHeight();draw();if(save)persist()
}
function syncZoomControls(){
 const x=document.getElementById('zoomX'),y=document.getElementById('zoomY')
 if(!x||!y)return
 x.min=String(-Math.log2(zoomLimit()));x.max='2';x.value=String(-Math.log2(span))
 y.value=String(clamp(Number(library.settings.timelineHeight)||tracks[0]?.lane.clientHeight||88,64,300))
 const v=document.getElementById('zoomVertical');v.style.height=Math.max(66,Math.min(164,timeline.clientHeight-45))+'px'
}
function resetVerticalZoom(){delete library.settings.timelineHeight;applyTimelineHeight();draw();persist()}

function openMarker(existing=null,region=false){
 if(document.querySelector('dialog[open]'))return
 const pos=position(),range=loop.range||[pos,Math.max(pos+.1,duration())],m=existing||{id:Date.now().toString(36)+Math.random().toString(36).slice(2,8),name:region?'Область':'Маркер',start:region?range[0]:pos,end:region?range[1]:null,color:'#e7b44c'}
 markerTitle.textContent=existing?'Изменить маркер / область':'Новый маркер / область'
 markerName.value=m.name;markerStart.value=m.start.toFixed(3);markerEnd.value=m.end==null?'':m.end.toFixed(3);markerColor.value=m.color;markerDelete.hidden=!existing
 markerDialog.querySelector('form').onsubmit=e=>{
  e.preventDefault();let from=Number(markerStart.value),to=markerEnd.value===''?null:Number(markerEnd.value),name=markerName.value.trim()
  if(!name||!Number.isFinite(from)||from<0||(to!=null&&(!Number.isFinite(to)||to<=from)))return flash('Проверьте имя и границы')
  checkpoint();const saved={id:m.id,name,start:from,end:to,color:markerColor.value}
  if(existing)markers[markers.findIndex(x=>x.id===m.id)]=saved;else markers.push(saved)
  markerDialog.close();draw();persist()
 }
 markerDelete.onclick=()=>{checkpoint();markers=markers.filter(x=>x.id!==m.id);markerDialog.close();draw();persist()}
 markerDialog.showModal();markerName.select()
}
function markerMenu(e){
 e.preventDefault();const rect=ruler.getBoundingClientRect(),time=view+(e.clientX-rect.left)/rect.width*span
 const selected=markers.find(m=>Math.abs(m.start-time)<12*span/rect.width||(m.end!=null&&time>=m.start&&time<=m.end))
 if(selected)return openMarker(selected)
 seek(clamp(time,0,Math.max(duration(),time)));openMarker()
}
function prepare(el){
 el.width=el.clientWidth*2;el.height=el.clientHeight*2
 return el.getContext('2d')
}
function draw(){
 syncZoomControls();const selectedSet=new Set(getClipSelection());let r=prepare(ruler)
 cycle.classList.toggle('on',loop.enabled)
 cycle.setAttribute('aria-pressed',String(loop.enabled))
 if(loop.enabled||loop.range){
  const [a,b]=bounds(),x=(a-view)*ruler.width/span,w=(b-a)*ruler.width/span
  r.fillStyle=loop.enabled?'#e7b44c44':'#ffffff13';r.fillRect(x,0,w,ruler.height)
  r.fillStyle=loop.enabled?'#e7b44c':'#7c8496';r.fillRect(x,0,w,7)
 }
 for(const m of markers){
  const x=(m.start-view)*ruler.width/span,end=m.end==null?x:(m.end-view)*ruler.width/span
  if(m.end!=null){r.fillStyle=m.color+'38';r.fillRect(x,0,end-x,ruler.height)}
  if(x>=0&&x<=ruler.width){r.fillStyle=m.color;r.fillRect(x,0,3,ruler.height);r.font='20px sans-serif';r.fillText(m.name,Math.min(x+6,ruler.width-100),21,Math.max(0,ruler.width-x-6))}
 }
 r.fillStyle=document.body.dataset.theme==='light'?'#43516a':'#ddd';r.font='23px sans-serif'
 for(let i=0;i<=40;i++){let x=i*ruler.width/40;r.fillRect(x,ruler.height,2,i%5?-12:-28);if(i%5===0)r.fillText(+(view+span*i/40).toFixed(2)+(library.settings.locale==='en'?'s':'с'),Math.min(x+6,ruler.width-80),ruler.height-35)}
 scrollTime.hidden=duration()<=span&&!view;scrollTime.max=Math.max(view,duration()-span);scrollTime.value=view
 for(let t of tracks){
  t.lane.previousElementSibling.style.setProperty('--tint',t.color)
  t.lane.querySelectorAll('.clip,.marker-region').forEach(x=>x.remove())
  for(const m of markers){
   const from=Math.max(view,m.start),to=Math.min(view+span,m.end??m.start)
   if(m.end==null||to<=from)continue
   let area=document.createElement('div');area.className='marker-region';area.style.left=100*(from-view)/span+'%';area.style.width=100*(to-from)/span+'%';area.style.background=m.color+'1f';t.lane.append(area)
  }
  t.lane.querySelector('button').hidden=!!t.clips.length
  for(let clip of t.clips){
   let from=Math.max(view,clip.at),to=Math.min(view+span,clip.at+clip.len/rate(t))
   if(to<=from)continue
   let box=document.createElement('div');box.className='clip'+(selectedSet.has(clip)?' selected':'');box._clip=clip
   box.title=clip.name+' · Перетащите клип или потяните за край'
   box.style.setProperty('--color',t.color);box.style.left=100*(from-view)/span+'%';box.style.width=100*(to-from)/span+'%'
   box.innerHTML='<canvas></canvas><span data-edge="left"></span><span data-edge="right"></span><i class="fade-handle" data-edge="fade-in" title="Fade In"></i><i class="fade-handle right" data-edge="fade-out" title="Fade Out"></i><div class="fade-area in"></div><div class="fade-area out"></div><small class="clip-info"></small>'
   const f=clipFades(clip,t),shownLen=(to-from)*rate(t)
   const leftCut=(from-clip.at)*rate(t),rightCut=Math.max(0,clip.len-(to-clip.at)*rate(t))
   box.children[1].hidden=from>clip.at;box.children[2].hidden=to<clip.at+clip.len/rate(t)
   box.children[3].hidden=from>clip.at;box.children[4].hidden=to<clip.at+clip.len/rate(t)
   box.children[3].style.left=clamp((Number(clip.fadeIn)||0)/shownLen*100,0,96)+'%'
   box.children[4].style.right=clamp((Number(clip.fadeOut)||0)/shownLen*100,0,96)+'%'
   box.children[5].style.width=clamp((f.fadeIn-leftCut)/shownLen*100,0,100)+'%'
   box.children[6].style.width=clamp((f.fadeOut-rightCut)/shownLen*100,0,100)+'%'
   box.children[7].textContent=clip.name+(f.gainDb?' · '+(f.gainDb>0?'+':'')+f.gainDb+' dB':'')
   box.onpointerdown=e=>{armRecordingTrack(t.i);if(!captureMode&&!captureSaving&&e.button===0){if(e.shiftKey||e.metaKey||e.ctrlKey){e.preventDefault();e.stopPropagation();toggleClipSelection(clip)}else if(buf)dragClip(e,t,clip);else pick(clip)}};box.onclick=e=>e.stopPropagation()
   box.oncontextmenu=e=>{e.preventDefault();e.stopPropagation();if(!getClipSelection().includes(clip))pick(clip);clipMenu(box,t,clip)}
   t.lane.append(box)
   let buf=buffers.get(clip.id);if(!buf){box.style.opacity=.4;continue}
   let el=box.firstChild,c=prepare(el),h=el.height,w=el.width
   const sourceStart=clip.in+(from-clip.at)*rate(t),sourceEnd=clip.in+(to-clip.at)*rate(t)
   let arr,base,stride
   if(buf.getChannelData){arr=buf.getChannelData(0);base=sourceStart*buf.sampleRate;stride=(sourceEnd-sourceStart)*buf.sampleRate/w}
   else{
    let detail=buf,key=clip.id+':'+sourceStart.toFixed(3)+':'+sourceEnd.toFixed(3)+':'+Math.min(4096,Math.ceil(w))
    const available=buf.peaks[0].length*(sourceEnd-sourceStart)/Math.max(.001,buf.end-buf.start)
    if(available<w/2&&sourceEnd-sourceStart>.005){
     if(waveDetails.has(key))detail=waveDetails.get(key)
     else if(!detailWaiting.has(key)&&detailWaiting.size<8){detailWaiting.add(key);send('waveformRange',clip.id,key,Math.max(0,sourceStart),Math.min(buf.duration,sourceEnd),Math.min(4096,Math.ceil(w)))}
    }
    arr=detail.peaks[0];const scale=arr.length/Math.max(.001,detail.end-detail.start);base=(sourceStart-detail.start)*scale;stride=(sourceEnd-sourceStart)*scale/Math.max(1,w)
   }
   c.fillStyle=t.color
   for(let x=0;x<w;x++){let v=0;for(let j=Math.max(0,Math.floor(base+x*stride));j<base+(x+1)*stride&&j<arr.length;j+=Math.max(1,Math.floor(stride/60)))v=Math.max(v,Math.abs(arr[j]));if(stride<1&&arr.length)v=Math.max(v,Math.abs(arr[Math.min(arr.length-1,Math.max(0,Math.floor(base+x*stride)))]));v=Math.min(.46,v*.45)*h;c.fillRect(x,h/2-v,1,2*v+1)}
  }
 }
 drawRecording();drawPendingDrops();syncZoomControls();syncMixerClipGain()
}
function frame(){
 if(running&&position()>=duration()){stop();offset=0;view=0;draw()}
 let p=captureMode&&captureInfo?captureInfo.at+displayedCaptureElapsed():position()
 if(captureMode&&captureInfo){if(p>view+span*.94){view=Math.max(0,p-span*.7);draw()}else drawRecording(false)}
 if(running&&(p>view+span||p<view)){view=p;draw()}
 clock.textContent=new Date(p*1000).toISOString().slice(11,23)
 head.hidden=p<view||p>view+span;const trackBoundary=tracks[0]?.lane.getBoundingClientRect().left-timeline.getBoundingClientRect().left;head.style.left=(trackBoundary+(tracks[0]?.lane.getBoundingClientRect().width||timeline.clientWidth-trackBoundary)*(p-view)/span)+'px';head.style.height=Math.max(0,timeline.scrollHeight-ruler.clientHeight-tools.clientHeight-14)+'px'
 tracks.forEach(t=>{
  const bars=document.querySelectorAll('.bars')[t.i]?.children;if(!bars)return
  const measured=running&&livePreview&&Array.isArray(nativeTrackMeters?.[t.i])?nativeTrackMeters[t.i]:null
  const peaks=[]
  for(let i=0;i<2;i++){
   let amplitude=0
   if(measured){peaks.push(Number(measured[i]??-100))}
   else{
    if(running)for(let c of t.clips){
     let buf=buffers.get(c.id),local=(p-c.at)*rate(t)
     if(!buf||local<0||local>=c.len)continue
     let v=0
     if(buf.getChannelData){let arr=buf.getChannelData(Math.min(i,buf.numberOfChannels-1)),n=Math.floor((c.in+local)*buf.sampleRate);for(let j=n;j<n+600&&j<arr.length;j++)v=Math.max(v,Math.abs(arr[j]))}
     else{let arr=buf.peaks[Math.min(i,buf.numberOfChannels-1)],n=Math.floor((c.in+local-buf.start)*arr.length/Math.max(.001,buf.end-buf.start));v=arr[clamp(n,0,arr.length-1)]||0}
     const f=clipFades(c,t);amplitude+=Math.abs(v)*10**(f.gainDb/20)*envelope(f,c.len,local)*gain(t)
    }
    peaks.push(amplitude>0?20*Math.log10(amplitude):-100)
   }
   const db=peaks[i];bars[i].firstChild.style.height=clamp(faderPercent(db),0,100)+'%';bars[i].classList.toggle('peak-over',db>0)
  }
  const label=document.querySelector('[data-peak="'+t.i+'"]'),peak=Math.max(...peaks)
  if(label){label.textContent=(peak<=-60?'−∞':signedDb(peak))+' dBFS';label.classList.toggle('peak-over',peak>0)}
 })
 syncVideo();requestAnimationFrame(frame)
}
async function mixWav(preview){
 if(!duration())throw Error("Добавьте звук для экспорта")
 if(tracks.some(t=>{const f=trackFX(t);return f.noiseGate||f.deesser||f.duck||f.plugin}))throw Error('Этот эффект требует нативного аудиодвижка. Резервное воспроизведение не обходится без его отключения.')
 let freq=+library.settings.hz,[pos,end]=preview&&loop.enabled?bounds():[preview?offset:0,duration()]
 let offline=new OfflineAudioContext(2,Math.ceil((end-pos)*freq),freq)
 for(let t of tracks){
  const bus=trackGraph(offline,t)
  for(let c of t.clips){
   if(!buffers.has(c.id))throw Error('Не все аудиофайлы доступны')
   graph(offline,t,c,pos,bus,await requestPCM(c.id))
  }
 }
 let buf=await offline.startRendering(),data=new Uint8Array(44+buf.length*4),v=new DataView(data.buffer)
 for(let [n,s] of [[0,'RIFF'],[8,'WAVEfmt '],[36,'data']])data.set(new TextEncoder().encode(s),n)
 for(let [n,x] of [[4,data.length-8],[16,16],[24,freq],[28,freq*4],[40,data.length-44]])v.setUint32(n,x,true)
 for(let [n,x] of [[20,1],[22,2],[32,4],[34,16]])v.setUint16(n,x,true)
 for(let k=0;k<2;k++){let a=buf.getChannelData(k);for(let j=0;j<a.length;j++)v.setInt16(44+4*j+2*k,32767*Math.max(-1,Math.min(1,a[j])),true)}
 let s='';for(let i=0;i<data.length;i+=16384)s+=String.fromCharCode(...data.subarray(i,i+16384))
 return s
}
async function legacyPreview(token){
 try {const data=await mixWav(true);if(token===serial)send('play',btoa(data),token,loop.enabled,Math.max(0,offset-bounds()[0]))}
 catch(e){if(token===serial){stop();error(e.message)}}
}
function importShortcut(){if(captureMode||capturePending||captureSaving||document.querySelector('dialog[open]'))return;send('open',armedTrack)}
function exportShortcut(){if(document.querySelector('dialog[open]'))return;exportMenu(document.getElementById('exportButton'))}
function exportMenu(button){
 if(exportBusy||exportProgressDialog.open)return flash('Экспорт уже выполняется')
 if(document.querySelector('dialog[open]'))return
 closeMenu()
 const options=library.settings.exportOptions||{}
 exportFormat.value=options.format||'wav';exportBits.value=String(options.bits||24);exportBitrate.value=String(options.bitrate||320);exportChannels.value=String(options.channels||2)
 const haveLoop=!!loop.range&&bounds()[1]>bounds()[0]
 exportRange.querySelector('option[value=loop]').disabled=!haveLoop
 exportRange.value=haveLoop&&loop.enabled?'loop':'project';exportStart.value='0';exportEnd.value=duration().toFixed(3);exportTail.checked=options.tail===true
 exportFullVideo.hidden=!videoAsset;exportFullSRT.hidden=!subtitles.length
 fillExportRates(Number(options.rate)||Number(library.settings.hz)||48000);updateExportRange(true);exportDialog.showModal()
}
function fillExportRates(preferred){
 const rates=exportFormat.value==='mp3'?[44100,48000]:[24000,44100,48000,88200,96000]
 exportRate.replaceChildren(...rates.map(x=>new Option((x/1000).toString().replace('.',library.settings.locale==='en'?'.':',')+' kHz',x)))
 exportRate.value=String(rates.includes(preferred)?preferred:48000)
}
const exportTime=t=>{const ms=Math.max(0,Math.round(t*1000)),h=Math.floor(ms/3600000),m=Math.floor(ms/60000)%60,s=Math.floor(ms/1000)%60;return [h,m,s].map(v=>String(v).padStart(2,'0')).join(':')+'.'+String(ms%1000).padStart(3,'0')}
function currentExportRange(){
 const max=duration(),mode=exportRange.value
 if(mode==='loop'){const [start,end]=bounds();return loop.range&&end>start?[start,end]:null}
 if(mode==='project')return [0,max+(exportTail.checked?effectTail():0)]
 const start=Number(exportStart.value),end=Number(exportEnd.value)
 if(!exportStart.value.trim()||!exportEnd.value.trim()||!Number.isFinite(start)||!Number.isFinite(end)||start<0||end<=start||end>max+.001)return null
 return [start,end]
}
function updateExportRange(reset=false){
 const mode=exportRange.value;exportStart.disabled=exportEnd.disabled=mode!=='custom';exportTail.disabled=mode!=='project'
 if(reset||mode!=='custom'){const range=currentExportRange();if(range){exportStart.value=range[0].toFixed(3);exportEnd.value=range[1].toFixed(3)}}
 const range=currentExportRange(),mp3=exportFormat.value==='mp3'
 exportBitsLabel.hidden=mp3;exportBitrateLabel.hidden=!mp3
 exportConfirm.disabled=!range||range[1]<=range[0]||!audioDuration()||range[1]-range[0]>28800
 exportErrorText.hidden=!exportConfirm.disabled;exportErrorText.textContent=translateUI('Проверьте границы и наличие аудио для экспорта.')
 if(!range){exportRangeText.textContent='—';exportDurationText.textContent='—';exportEstimate.textContent='—';return}
 const [start,end]=range,seconds=end-start
 exportRangeText.textContent=exportTime(start)+' → '+exportTime(end);exportDurationText.textContent=exportTime(seconds)
 const bytes=mp3?seconds*Number(exportBitrate.value)*125:seconds*Number(exportRate.value)*Number(exportBits.value)/8*Number(exportChannels.value)+44
 exportEstimate.textContent=translateUI('Примерный размер')+' · '+(bytes/1e6).toFixed(2)+' MB'
}
for(const el of [exportRange,exportStart,exportEnd,exportTail,exportRate,exportBits,exportBitrate,exportChannels])el.addEventListener('input',()=>updateExportRange(el===exportRange))
exportFormat.onchange=()=>{fillExportRates(Number(exportRate.value));updateExportRange()}
function confirmAudioExport(){
 const range=currentExportRange();if(!range||exportConfirm.disabled)return
 const options={format:exportFormat.value,rate:Number(exportRate.value),bits:Number(exportBits.value),channels:Number(exportChannels.value),bitrate:Number(exportBitrate.value),tail:exportTail.checked}
 library.settings.exportOptions=options;persist();exportDialog.close()
 saveMix(false,0,options.format,{...options,range})
}
let exportElapsedTimer=null,exportStartedAt=0
function stopExportClock(){if(exportElapsedTimer!==null){clearInterval(exportElapsedTimer);exportElapsedTimer=null}}
function startExportProgress(file,length,format,rate,bits,channels,bitrate){
 exportBusy=true;exportProgressTitle.textContent=translateUI('Экспорт проекта');exportProgressFile.textContent=file
 exportProgressPhase.textContent=translateUI('Подготовка…');exportProgressPercent.textContent='0%';exportProgressBar.value=0;exportProgressFill.className='';exportProgressFill.style.width='0%';stopExportClock();exportStartedAt=performance.now();exportProgressElapsed.textContent=translateUI('Прошло')+' · 00:00';exportElapsedTimer=setInterval(()=>{const sec=Math.floor((performance.now()-exportStartedAt)/1000);exportProgressElapsed.textContent=translateUI('Прошло')+' · '+String(Math.floor(sec/60)).padStart(2,'0')+':'+String(sec%60).padStart(2,'0')},250)
 exportProgressDialog.dataset.format=format;exportProgressDetail.textContent=exportTime(length)+' · '+format.toUpperCase()+' · '+(format==='mp3'?bitrate+' kbps':bits+' bit')+' · '+(rate/1000)+' kHz · '+(channels===1?'Mono':'Stereo')
 exportCancel.hidden=false;exportCancel.disabled=false;exportCancel.textContent=translateUI('Отменить');exportFinish.hidden=true;exportShowFile.hidden=true;exportSpinner.hidden=false
 if(!exportProgressDialog.open)exportProgressDialog.showModal()
}
function setExportProgress(phase,fraction){
 if(!exportProgressDialog.open)return
 const f=clamp(Number(fraction)||0,0,1)
 if(phase==='render'||phase==='videoAudio'||phase==='videoMux'){
  const val=phase==='videoAudio'?f*.4:phase==='videoMux'?.4+f*.6:exportProgressDialog.dataset.format==='mp3'?f*.9:f*.98
  exportProgressBar.value=val;exportProgressFill.className='';exportProgressFill.style.width=(val*100)+'%';exportProgressPercent.textContent=Math.floor(val*100)+'%';exportProgressPhase.textContent=translateUI(phase==='videoMux'?'Кодирование видео…':'Сведение дорожек…')
 }else{exportProgressBar.removeAttribute('value');exportProgressFill.className='indeterminate';exportProgressPercent.textContent='…';exportProgressPhase.textContent=translateUI(phase==='encode'?'Кодирование MP3…':'Сохранение файла…')}
}
function closeExportProgress(){stopExportClock();if(exportProgressDialog.open)exportProgressDialog.close()}
function finishExportProgress(file,info=''){
 exportBusy=false;stopExportClock();if(!exportProgressDialog.open)return
 exportProgressTitle.textContent=translateUI('Экспорт завершён');exportProgressFile.textContent=file;exportProgressPhase.textContent=translateUI('Файл сохранён');exportProgressPercent.textContent='100%';exportProgressBar.value=1;exportProgressFill.className='complete';exportProgressFill.style.width='100%';exportProgressDetail.textContent=info
 exportCancel.hidden=true;exportFinish.hidden=false;exportShowFile.hidden=false;exportSpinner.hidden=true
}
function cancelAudioExport(){if(!exportBusy){closeExportProgress();return}exportCancel.disabled=true;exportCancel.textContent=translateUI('Отменяю…');send('cancelExport')}
exportProgressDialog.addEventListener('cancel',e=>{if(exportBusy){e.preventDefault();cancelAudioExport()}})

let exportBusy=false
function makePlan(position){return {position,tracks:tracks.map(t=>({gain:gain(t),eq:t.eq,fx:trackFX(t),rate:rate(t),clips:t.clips.map(c=>({id:c.id,at:c.at,start:c.in,length:c.len,...clipFades(c,t)}))}))}}
function effectTail(){
 let tail=0
 for(const t of tracks){if(gain(t)<=0||!t.clips.length)continue
  const f=trackFX(t)
  if(f.reverb&&f.reverbMix>0)tail=Math.max(tail,2)
  if(f.delay&&f.delayMix>0){const feedback=f.delayFeedback/100;tail=Math.max(tail,Math.min(12,f.delayTime*(feedback>0?Math.ceil(Math.log(.001)/Math.log(feedback)):1)))}
 }
 return tail
}
async function saveMix(preview=false,token=0,format="wav",options=null){
 if(!audioDuration()){if(preview)stop();else flash('Добавьте аудио');return}
 if(!preview&&exportBusy)return flash('Экспорт уже выполняется')
 const [pos,end]=preview&&loop.enabled?bounds():options?.range||[preview?offset:0,duration()+(preview?0:effectTail())]
 if(!preview)exportBusy=true
 send('nativeMix',JSON.stringify(makePlan(pos)),end,options?.rate||library.settings.hz,preview?'loop':'export',preview?token:'export',preview?Math.max(0,offset-pos):0,format,options?.bitrate||256,options?.bits||16,options?.channels||2)
}
function hideToolTip(){toolTip.hidden=true}
function tool(title,path,fn,action=null,fixed=null){
 const b=document.createElement('button');b.className='bare';b.dataset.tool=action||title;b.innerHTML=icon(path);b.onclick=()=>{hideToolTip();fn()};b.setAttribute('aria-label',title)
 const show=()=>{
  const key=action?prettyKey(bindings()[action]):fixed
  toolTip.querySelector('span').textContent=translateUI(title)
  const k=toolTip.querySelector('kbd');k.textContent=key||'';k.hidden=!key
  toolTip.hidden=false;const r=b.getBoundingClientRect(),tip=toolTip.getBoundingClientRect()
  toolTip.style.left=clamp(r.left+r.width/2-tip.width/2,6,innerWidth-tip.width-6)+'px'
  toolTip.style.top=(r.top-tip.height-6>3?r.top-tip.height-6:r.bottom+6)+'px'
 }
 b.onmouseenter=show;b.onmouseleave=hideToolTip;b.onfocus=show;b.onblur=hideToolTip;tools.append(b)
}
const toolDivider=()=>{let x=document.createElement('i');x.className='tool-divider';x.setAttribute('aria-hidden','true');tools.append(x)}
tool('Разрезать на курсоре','M6 3a3 3 0 1 0 0 6a3 3 0 1 0 0 -6M6 15a3 3 0 1 0 0 6a3 3 0 1 0 0 -6M8.5 8L21 20M8.5 16L14 10.8M15.8 9L21 4',()=>editClip('cut'),'cut')
tool('Дублировать','M9 9H21V21H9ZM5 15H3V3H15V5',()=>editClip('copy'),'duplicate')
tool('Удалить','M3 6H21M6 6L7 21H17L18 6M9 6V3H15V6M10 10V17M14 10V17',()=>editClip('delete'),'remove')
toolDivider()
tool('Отменить','M9 4L3 10L9 16M3 10H14Q21 10 21 19',()=>undo(),null,'⌘ Z')
tool('Повторить','M15 4L21 10L15 16M21 10H10Q3 10 3 19',()=>undo(false),null,'⇧ ⌘ Z')
toolDivider()
tool('Добавить дорожку','M12 5V19M5 12H19',addTrack)
tool('Новый маркер','M5 22V3H20L16 8L20 13H5',()=>openMarker(),'marker')
ruler.oncontextmenu=markerMenu
toolDivider()
for(let f of [2,.5])tool(f===2?'Уменьшить':'Увеличить','M17 10a7 7 0 1 1-14 0a7 7 0 1 1 14 0M15 15L22 22M6 10H14'+(f===2?'':'M10 6V14'),()=>zoom(f),f===2?'zoomOut':'zoomIn')
const recordStatus=document.createElement('div');recordStatus.id='recordStatus';recordStatus.className='record-status';recordStatus.dataset.userText='true';tools.append(recordStatus);updateRecordTarget()
ruler.onpointerdown=e=>{
 if(e.button!==0)return
 const rect=ruler.getBoundingClientRect(),origin=view
 const timeAt=x=>Math.min(duration(),Math.max(0,origin+span*(x-rect.left)/rect.width))
 const a=timeAt(e.clientX),old=clone(loop),resume=running||pending
 stop();ruler.setPointerCapture(e.pointerId)
 const range=x=>[a,timeAt(x)].sort((x,y)=>x-y)
 ruler.onpointermove=m=>{if(Math.abs(m.clientX-e.clientX)>3){loop={enabled:true,range:range(m.clientX)};draw()}}
 ruler.onpointerup=ruler.onpointercancel=m=>{
  ruler.onpointermove=ruler.onpointerup=ruler.onpointercancel=null
  loop=old
  const [lo,hi]=range(m.clientX)
  if(m.type==='pointercancel')draw()
  else if(Math.abs(m.clientX-e.clientX)>3&&hi-lo>=.03)setLoop(true,[lo,hi])
  else seek(a)
  if(resume)toggle()
 }
}
ruler.ondblclick=()=>setLoop(false,null)
script.oninput=()=>persist()
document.onkeydown=e=>{
 if(e.code==='Space'&&captureMode&&!e.metaKey&&!e.ctrlKey&&!e.altKey&&!e.shiftKey){e.preventDefault();if(!e.repeat&&!capturePending&&!captureSaving)toggleTrackRecord();return}
 if(e.key==='Escape')closeMenu()
 if(shortcutsDialog.open&&listeningKey){
  e.preventDefault();if(e.key==='Escape'){listeningKey=null;drawShortcuts();return}
  if(['MetaLeft','MetaRight','ControlLeft','ControlRight','ShiftLeft','ShiftRight','AltLeft','AltRight'].includes(e.code))return
  const key=signature(e),fixed=['Mod+KeyS','Mod+KeyN','Mod+KeyI','Mod+KeyE','Mod+KeyA','Mod+KeyZ','Mod+Shift+KeyZ','Mod+Comma','Mod+Slash']
  if(fixed.includes(key)||Object.entries(bindings()).some(([id,k])=>id!==listeningKey&&k===key)){flash('Сочетание уже занято');return}
  library.settings.shortcuts={...bindings(),[listeningKey]:key};listeningKey=null;drawShortcuts();persist();return
 }
 if(document.querySelector('dialog[open]'))return
 let cmd=e.metaKey||e.ctrlKey
 if(cmd&&!e.shiftKey&&!e.altKey&&e.code==='KeyI'){e.preventDefault();importShortcut();return}
 if(cmd&&!e.shiftKey&&!e.altKey&&e.code==='KeyE'){e.preventDefault();exportShortcut();return}
 if(cmd&&!e.shiftKey&&!e.altKey&&e.code==='KeyA'&&!e.target?.matches?.('textarea,input,[contenteditable=true]')){e.preventDefault();selectAllClipsFromShortcut();return}
 if(cmd&&e.code==='KeyS'){e.preventDefault();persist(true);return}
 if(cmd&&e.code==='Comma'){e.preventDefault();settings();return}
 if(cmd&&e.code==='Slash'){e.preventDefault();openShortcuts();return}
 if(e.target?.matches?.('textarea,input,select,[contenteditable=true]'))return
 if(cmd&&e.code==='KeyZ'){e.preventDefault();undo(!e.shiftKey);return}
 if(cmd&&e.code==='KeyN'){e.preventDefault();nameProject('Новый проект');return}
 const actions={play:toggle,loop:toggleLoop,marker:()=>openMarker(),region:()=>openMarker(null,true),cut:()=>editClip('cut'),remove:()=>editClip('delete'),duplicate:()=>editClip('copy'),zoomIn:()=>zoom(.5),zoomOut:()=>zoom(2)}
 let key=signature(e)
 if(key==='Backspace'&&bindings().remove==='Delete')key='Delete'
 const id=Object.entries(bindings()).find(([_,v])=>v===key)?.[0]
 if(id&&actions[id]){e.preventDefault();actions[id]()}
}
let pinchSpan=0,pinchTime=0,pinchRatio=.5,pinchHeight=0,pinchVertical=false,zoomSaveTimer
function deferZoomSave(){clearTimeout(zoomSaveTimer);zoomSaveTimer=setTimeout(()=>persist(),160)}
timeline.addEventListener('gesturestart',e=>{
 if(!e.target.closest('.lane,.ruler-wrap'))return
 e.preventDefault();pinchSpan=span;const r=tracks[0]?.lane.getBoundingClientRect();pinchRatio=r?clamp((e.clientX-r.left)/r.width,0,1):.5;pinchTime=view+span*pinchRatio;pinchVertical=e.altKey||e.shiftKey;pinchHeight=Number(library.settings.timelineHeight)||tracks[0]?.lane.clientHeight||88
},{passive:false})
timeline.addEventListener('gesturechange',e=>{
 if(!pinchSpan)return;e.preventDefault()
 if(pinchVertical){setVerticalZoom(pinchHeight*Math.max(.1,e.scale),false);return}
 span=clamp(pinchSpan/Math.max(.05,e.scale),.25,zoomLimit());view=clamp(pinchTime-span*pinchRatio,0,Math.max(0,duration()-span));draw()
},{passive:false})
timeline.addEventListener('gestureend',e=>{if(!pinchSpan)return;e.preventDefault();pinchSpan=0;persist()},{passive:false})
timeline.addEventListener('wheel',e=>{
 if(!e.target.closest('.lane,.ruler-wrap'))return
 if(e.altKey){e.preventDefault();setVerticalZoom((Number(library.settings.timelineHeight)||tracks[0]?.lane.clientHeight||88)*Math.exp(-e.deltaY*.004),false);deferZoomSave()}
 else if(e.ctrlKey||e.metaKey){e.preventDefault();zoomAt(Math.exp(e.deltaY*.006),e.clientX);deferZoomSave()}
 else if(Math.abs(e.deltaX)>Math.abs(e.deltaY)*.75&&Math.abs(e.deltaX)>0){e.preventDefault();view=clamp(view+e.deltaX*span/Math.max(1,tracks[0]?.lane.clientWidth||450),0,Math.max(0,duration()-span));draw();deferZoomSave()}
},{passive:false})
document.getElementById('zoomX').oninput=e=>{const newSpan=Math.pow(2,-Number(e.target.value));zoomAt(newSpan/span,tracks[0]?.lane.getBoundingClientRect().left+tracks[0]?.lane.clientWidth/2);deferZoomSave()}
document.getElementById('zoomY').oninput=e=>{setVerticalZoom(e.target.value,false);deferZoomSave()}

onresize=()=>{closeMenu();applyLayout();draw()};installSplitters();draw();frame();send('init')

let modelOfferSeen=false;
modelDownloadDialog.addEventListener('cancel',e=>e.preventDefault());
function acceptModelOffer(){modelOfferSeen=true;modelOfferDialog.close();send('modelRepair','confirmed')}
