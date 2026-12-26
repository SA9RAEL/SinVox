async function verifyToolbarSpectrum(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<100&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,30))
 check(ready,'initialized')
 const toolButtons=[...tools.querySelectorAll('button')]
 const fit=()=>{const b=tools.getBoundingClientRect();check(toolButtons.length===9&&toolButtons.every(x=>x.getBoundingClientRect().right<=b.right&&x.getBoundingClientRect().left>=b.left),'all toolbar actions visible')}
 library.settings.layout={...layoutValues(),tracks:15};applyLayout();await new Promise(r=>setTimeout(r,70));fit()
 library.settings.layout={...layoutValues(),tracks:36};applyLayout();await new Promise(r=>setTimeout(r,70));fit()
 toolButtons[0].onmouseenter();check(!toolTip.hidden&&toolTip.querySelector('kbd').textContent==='B','separate shortcut badge')
 toolButtons[0].onmouseleave();check(toolTip.hidden,'tooltip hides')
 channel.selectedIndex=0;tab(1);await new Promise(r=>setTimeout(r,60))
 check(channel.getBoundingClientRect().height>=40&&fxTrackIndex===0&&fx.querySelector('canvas').clientHeight>=100,'wider picker, expanded graph')
 channel.selectedIndex=1;tab(1);await new Promise(r=>setTimeout(r,60))
 check(fxTrackIndex===1&&fxTrackDot.style.background,'select actual track')
 await receive('spectrum',0,Array(60).fill(-20));check(fxSpectrum===null,'ignore unselected track')
 await receive('spectrum',1,Array(60).fill(-20));check(fxSpectrum.length===60,'selected track spectrum accepted')
 send('testSnapshot','large')
 for(let i=0;i<100&&!window.snapshotReady;i++)await new Promise(r=>setTimeout(r,30))
 check(window.snapshotReady,'effects screenshot')
 send('testOK','TOOLBAR SPECTRUM OK: divider extrema, all actions, dynamic keycap, selector, graph, track routing')
}
verifyToolbarSpectrum().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
