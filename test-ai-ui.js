async function verifyAI(){
 const check=(ok,label)=>{if(!ok)throw Error(label)}
 for(let i=0;i<150&&(!ready||waiting.size);i++)await new Promise(r=>setTimeout(r,20))
 check(ready,'initialized')
 script.value='Первое предложение. Второе предложение!'
 const start=script.value.indexOf('Второе');script.setSelectionRange(start,script.value.length)
 openAIStudio()
 for(let i=0;i<100&&modelInfo.textContent.includes('Проверка');i++)await new Promise(r=>setTimeout(r,30))
 check(modelInfo.textContent.includes('установлена'),'model metadata')
 check(aiLines.querySelector('textarea').value==='Второе предложение!','selected sentence')
 aiLines.querySelector('textarea').value+=' [pause:0.5]'
 aiVariants.value='2';aiLanguage.value='russian';aiTemperature.value='.75'
 startAIStudio()
 for(let i=0;i<200&&!takesDialog.open;i++)await new Promise(r=>setTimeout(r,30))
 check(takesDialog.open&&readyTakes.length===2,'two takes')
 const before=tracks[0].clips.length;insertTakes([readyTakes[0]],false)
 check(tracks[0].clips.length===before+1,'insert take')
 profiles.push(['Actor','Пример','demo']);script.value='Milena · демо: Первая реплика.\\nActor: Вторая реплика.'.replace('\\n','\n')
 script.setSelectionRange(0,script.value.length);openAIStudio();aiMode.value='dialogue';renderStudioLines()
 check(aiLines.querySelectorAll('.ai-row').length===2&&aiVariants.disabled,'dialogue lines')
 check(+aiLines.querySelectorAll('select')[1].value===profiles.length-1,'speaker assignment')
 startAIStudio()
 for(let i=0;i<200&&!takesDialog.open;i++)await new Promise(r=>setTimeout(r,30))
 check(takesDialog.open&&readyTakes.length===2&&Math.abs(readyTakes[0].pause-.3)<.001,'dialogue pauses')
 insertAllTakes()
 const c=tracks[0].clips.at(-2),d=tracks[0].clips.at(-1)
 check(Math.abs(d.at-(c.at+c.len/rate(tracks[0]))-.3)<.01,'timeline dialog spacing')
 tab(1);const au=eq.querySelector('details:last-child');au.open=true
 for(let i=0;i<120&&auOptions.length===0;i++)await new Promise(r=>setTimeout(r,25))
 check(auOptions.length>0,'catalog enumerated without load')
 check(transcribeButton&&transcribeLanguage,'local transcript controls')
 send('testOK','AI UI OK: selected sentence, two placeholder takes, dialogue profiles/pauses, model state, plugin catalog and transcription controls')
}
verifyAI().catch(e=>send('testOK','ERROR '+e.message+' '+e.stack))
