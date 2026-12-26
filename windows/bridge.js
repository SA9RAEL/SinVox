// QWebChannel adapter for the original macOS editor protocol. No remote content.
const windowsQueue=[];
let windowsNative=null;
window.webkit={messageHandlers:{studio:{postMessage(args){
  const payload=JSON.stringify(args);if(windowsNative)windowsNative.post(payload);else windowsQueue.push(payload)
}}}};
new QWebChannel(qt.webChannelTransport,channel=>{
  windowsNative=channel.objects.sinvox;
  windowsNative.event.connect(text=>{const invoke=()=>{if(typeof receive==='function')receive(...JSON.parse(text));else setTimeout(invoke,20)};invoke()});
  while(windowsQueue.length)windowsNative.post(windowsQueue.shift());
});
