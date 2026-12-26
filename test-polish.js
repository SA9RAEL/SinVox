async function verifyPolish(){
 // WKWebView is deliberately hidden in QA, so CSS transitions may pause.
 const qaStyle=document.createElement('style');qaStyle.textContent='*{transition:none!important;animation:none!important}';document.head.append(qaStyle)
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<150&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,20))
 function layout(){
  const brand=document.querySelector('.brand').getBoundingClientRect(),transport=document.querySelector('.transport').getBoundingClientRect(),select=speed.getBoundingClientRect()
  const logo=document.querySelector('.brand img').getBoundingClientRect();check(brand.left<35&&Math.abs((logo.top+logo.bottom)/2-(transport.top+transport.bottom)/2)<1.5&&logo.top>=35,'brand aligned in toolbar below dedicated window chrome')
  check(transport.right<=innerWidth+1,'transport width')
  check(select.width>=90&&select.height>=38,'wide speed field')
  check(document.documentElement.scrollWidth<=innerWidth+1,'no horizontal overflow')
 }
 layout()
 switcher(0,0);let m=document.querySelector('.mini button[data-action=mute].on'),col=[];for(let i=0;i<30;i++){await new Promise(r=>setTimeout(r,50));col=getComputedStyle(m).backgroundColor.match(/\d+/g).map(Number);if(col[0]>col[2]+60)break}
 check(col[0]>col[2]+60&&m.getAttribute('aria-pressed')==='true','mute red')
 projectMenu(document.querySelector('.transport .drop'))
 const key=[...popup.querySelectorAll('kbd')].find(x=>x.textContent.includes('S'))
 check(key&&key.textContent.includes('⌘')&&key.getBoundingClientRect().left>popup.getBoundingClientRect().left+80,'muted shortcut badge')
 send('testSnapshot','large')
 for(let i=0;i<100&&!window.snapshotReady;i++)await new Promise(r=>setTimeout(r,30))
 check(window.snapshotReady,'large snapshot')
 closeMenu();window.snapshotReady=false;send('testResize','960','640')
 for(let i=0;i<100&&innerWidth>970;i++)await new Promise(r=>setTimeout(r,25))
 layout()
 projectMenu(document.querySelector('.transport .drop'))
 send('testSnapshot','small')
 for(let i=0;i<100&&!window.snapshotReady;i++)await new Promise(r=>setTimeout(r,30))
 check(window.snapshotReady,'small snapshot')
 send('testOK','POLISH OK: aligned keycap, brand aligned below native controls, broad speed selector, red mute, two viewports')
}
verifyPolish().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
