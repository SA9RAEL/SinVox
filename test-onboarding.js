
(async()=>{
 const delay=ms=>new Promise(r=>setTimeout(r,ms));
 const wait=async(pred,why)=>{for(let i=0;i<80;i++){if(pred())return;await delay(50)}throw Error(why)}
 try {
   await wait(()=>modelOfferDialog.open,'Missing model first-launch prompt');
   modelOfferDialog.close();
   if(modelDownloadDialog.open)throw Error('Declining started download');
   send('modelStatus','qwen-large');await delay(150);
   if(modelOfferDialog.open)throw Error('Prompt repeated on same launch');
   acceptModelOffer();
   await wait(()=>modelDownloadDialog.open,'Missing real progress modal');
   await wait(()=>Number(modelDownloadBar.value)>=160000000,'No progress from partial file');
   await wait(()=>!modelDownloadDialog.open,'Download did not finish');
   send('modelStatus','qwen-large');await delay(200);
   if(modelOfferDialog.open||modelRepair.disabled||!modelInfo.textContent.includes('локальная модель установлена'))throw Error('Model readiness not restored');
   send('testOK','ONBOARDING OK: prompt, decline, explicit download, partial progress, ready state');
 }catch(e){send('testOK','ERROR ONBOARDING '+e.message)}
})();
