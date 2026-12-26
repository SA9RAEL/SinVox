// Integration fixture for a disposable copy of SinVox.app
async function verify(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<100&&(!ready||waiting.size||!ins.options.length);i++)await new Promise(r=>setTimeout(r,50))
 check(ready&&buffers.has('sample'),'demo')
 check(ins.options.length>1&&outs.options.length>1,'devices')
 if(library.projects.length===1){
  projectMenu(document.querySelector('.drop'));check(popup.childElementCount>4,'menu');closeMenu()
  nameProject('Сохранить копию');titleField.value='Test';rename.querySelector('form').requestSubmit()
  chosen=tracks[0].clips[0];seek(1);editClip('cut');check(tracks[0].clips[1].in===1,'split')
  editClip('copy');editClip('delete');undo();check(tracks[0].clips.length===3,'undo');undo(false)
  let lane=tracks[0].lane,rect=lane.getBoundingClientRect()
  let before=snapshot().tracks
  dragClip({target:{dataset:{edge:'left'}},button:0,stopPropagation(){},clientX:rect.left},tracks[0],tracks[0].clips[0])
  window.onpointermove({clientX:rect.left+lane.clientWidth*.5/span});window.onpointerup()
  check(Math.abs(tracks[0].clips[0].len-.5)<.001,'trim')
  undo()
  check(JSON.stringify(snapshot().tracks)===JSON.stringify(before),'undo trim')
  tracks[0].color='#abcdef'
  settings();hz.value='48000';prefs.onchange();prefs.close()
  send('testVoice');for(let n=0;n<100&&!details.open;n++)await new Promise(r=>setTimeout(r,25));check(details.open,'voice');words.value='Тест';updateVoice()
  setLoop(true,[.5,1.5]);persist();send('testOK','first')
 }else{
  check(project.textContent==='Test'&&tracks[0].clips.length===2&&tracks[0].color==='#abcdef','project')
  check(profiles[selected][2]!=='demo'&&profiles[selected][1]==='Тест'&&library.settings.hz==='48000','settings')
  check(library.projects[0].tracks[0].clips.length===1,'independent copy')
  check(loop.enabled&&bounds()[0]===.5&&bounds()[1]===1.5,'loop restore')
  check((await mixWav(true)).length===44+48000*4,'one second loop')
  let wav=await mixWav(false)
  check(wav&&wav.length===44+48000*4*3.6,'mix '+wav?.length)
  send('testOK','second')
 }
}
verify().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
