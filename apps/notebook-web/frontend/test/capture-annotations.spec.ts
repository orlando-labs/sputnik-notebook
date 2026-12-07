import { expect, test, type Page } from '@playwright/test'
import net from 'node:net'
import { deflateSync } from 'node:zlib'
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
const created = new WeakMap<Page,string[]>()
async function login(page:Page,user='Alice') { await page.goto('/'); await page.getByRole('button',{name:'Continue with GitHub'}).click(); await page.getByRole('button',{name:`Sign in as ${user}`}).click(); await expect(page.getByTestId('account-name')).toHaveText(user) }
async function request(page:Page,path:string,method='GET',data?:unknown) { const token=(await page.context().cookies()).find(cookie=>cookie.name==='orbit-csrf')?.value; return page.request.fetch(path,{method,data,headers:{Accept:'application/json',Origin:new URL(page.url()).origin,...(token?{'X-CSRF-Token':decodeURIComponent(token)}:{})}}) }
const base=(id:string)=>`/api/projects/${id}`, endpoint=(id:string)=>base(id)+'/notebook'
async function registry(page:Page,id:string) { return (await (await request(page,base(id)+'/execution')).json()) }
async function rpc(method:string,params={}) : Promise<any> { return new Promise((resolve,reject)=>{ const socket=net.createConnection(`${process.env.NOTEBOOK_WEB_TEST_CORE_ROOT}/agent.sock`); let text=''; socket.setTimeout(30000,()=>socket.destroy(new Error('Core timeout'))); socket.on('error',reject); socket.on('connect',()=>socket.write(JSON.stringify({method,params})+'\n')); socket.on('data',chunk=>{text+=chunk;if(!text.includes('\n'))return;socket.end();const value=JSON.parse(text.split('\n')[0]!);value.status===200?resolve(value.data):reject(new Error(JSON.stringify(value)))}) }) }
function wav(seconds=3,bits=16) { const rate=8000, frames=Math.round(seconds*rate), width=bits/8, bytes=Buffer.alloc(44+frames*width);bytes.write('RIFF');bytes.writeUInt32LE(bytes.length-8,4);bytes.write('WAVEfmt ',8);bytes.writeUInt32LE(16,16);bytes.writeUInt16LE(1,20);bytes.writeUInt16LE(1,22);bytes.writeUInt32LE(rate,24);bytes.writeUInt32LE(rate*width,28);bytes.writeUInt16LE(width,32);bytes.writeUInt16LE(bits,34);bytes.write('data',36);bytes.writeUInt32LE(frames*width,40);for(let i=0;i<frames;i++){const value=Math.sin(i*2*Math.PI*440/rate);if(bits===16)bytes.writeInt16LE(Math.round(value*4000),44+i*2);else bytes[44+i]=Math.round(128+value*30)}return bytes }
const wave=wav(), chunk=wave.subarray(44), init='from audio import AudioTrack\n'
const track=(bytes=wave)=>`AudioTrack.from_data(Base64.decode("${bytes.toString('base64')}"), format: "wav")`
async function book(page:Page,source:string,options:{components?:any[];ui?:any;cells?:any[]}={}) {
 const project=(await(await request(page,'/api/projects','POST',{title:'Audio '+crypto.randomUUID()})).json()).project;const owned=created.get(page)||[];owned.push(project.id);created.set(page,owned)
 const initial=(await(await request(page,endpoint(project.id),'POST',{})).json()).notebook, document=JSON.parse(initial.document)
 const audio=await readFile('../../../../sputnik-lang/packages/notebook_ui/src/audio.s','utf8')
 const module=audio
 Object.assign(document,{version:4,inputs:[{id:'dataset',title:'Dataset',type:'string',default:''}],dependencies:[],modules:[{id:'audio',path:'modules/audio.s'}],sheets:[{id:'main',title:'Main',cells:options.cells||[{id:'1',kind:'code',mode:'manual',source,...(options.ui?{cell_ui:options.ui}:{})}]}],boards:[{id:'audio',title:'Audio board',sheet:'main',columns:2,rows:[{id:'r'},{id:'r2'},{id:'r3'}],components:options.components||[{id:'file',kind:'file_input',title:'Dataset input',input:'dataset',p1:{extensions:'csv,txt'},row:'r',span:12},{id:'mic',kind:'audio_input',title:'Clip input',audio_id:'clip',row:'r3',span:12},{id:'gallery',kind:'image_carousel',title:'Gallery input',image_id:'gallery',image_allow_load:true,image_allow_read:true,image_allow_save:true,image_annotator:true,annotation_id:'labels',annotation_classes:[{id:'object',title:'Object',attributes:[{id:'note',title:'Note',type:'text',options:[]},{id:'amount',title:'Amount',type:'number',options:[]},{id:'good',title:'Reviewed',type:'boolean',options:[]},{id:'color',title:'Color',type:'choice',options:['Red','Blue']}]}],row:'r2',span:12}]}],future:'__exact__'})
 const saved=await request(page,endpoint(project.id),'PUT',{command_id:crypto.randomUUID(),base_revision:initial.revision,document:JSON.stringify(document).replace('"__exact__"','9223372036854775807'),changes:{'modules/audio.s':{encoding:'utf8',data:module}}});expect(saved.status(),await saved.text()).toBe(200)
 await page.goto(`/projects/${project.id}`); await expect(page.getByLabel('Code cell 1',{exact:true})).toBeVisible();await page.getByRole('navigation',{name:'Boards',exact:true}).getByRole('button',{name:'Audio board',exact:true}).click();return project
}
async function run(page:Page,id:string,all=false) { const before=(await registry(page,id)).runs.at(-1)?.id;await page.getByRole('button',{name:'Run Sheet',exact:true}).click();await expect.poll(async()=>{const run=(await registry(page,id)).runs.at(-1);return run?.id!==before?run?.state:''},{timeout:20000}).toMatch(/^(succeeded|failed)$/);const current=(await registry(page,id)).runs.at(-1);const response=await request(page,base(id)+`/execution/runs/${current.id}`);expect(response.status()).toBe(200);return(await response.json()).run }
async function save(page:Page,source:string) { await page.getByLabel('Code cell 1',{exact:true}).fill(source);await page.getByRole('button',{name:'Save notebook',exact:true}).click();await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved') }
const player=(page:Page,channel='tone')=>page.locator(`[data-testid="audio-player"][data-channel="${channel}"]`)
async function downloaded(page:Page,name:string,scope=player(page)) {const waiting=page.waitForEvent('download');await scope.getByRole('button',{name,exact:true}).click();return readFile((await(await waiting).path())!)}
test.afterEach(async({page})=>{for(const id of created.get(page)||[]){const response=await request(page,base(id)+'/execution');if(response.status()!==200)continue;const state=await response.json();for(const value of state.runs.filter((r:any)=>!['succeeded','failed','cancelled','force-stopped','interrupted'].includes(r.state))){await request(page,base(id)+`/execution/runs/${value.id}/stop`,'POST',{command_id:crypto.randomUUID(),runtime_epoch:value.runtime_epoch,force:true});await expect.poll(async()=>(await registry(page,id)).runs.find((r:any)=>r.id===value.id)?.state).toMatch(/^(succeeded|failed|cancelled|force-stopped|interrupted)$/)}for(const runtime of state.runtimes.filter((r:any)=>!state.reset_epochs.includes(r.runtime_epoch)))expect((await request(page,base(id)+'/execution/restart','POST',{command_id:crypto.randomUUID(),sheet_id:runtime.sheet_id,runtime_epoch:runtime.runtime_epoch})).status()).toBe(200)}})


const input=(page:Page,title='Dataset input')=>page.getByRole('region',{name:title+' media input',exact:true})
async function pick(page:Page,name:string,bytes:Buffer,title='Dataset input') { await input(page,title).getByLabel('Choose '+title,{exact:true}).setInputFiles({name,mimeType:'application/octet-stream',buffer:bytes});await expect(input(page,title)).toContainText('Draft · not applied') }
async function applyMedia(page:Page,id:string,title='Dataset input') { const before=(await(await request(page,endpoint(id))).json()).notebook.revision;await input(page,title).getByRole('button',{name:'Apply media',exact:true}).click();await expect.poll(async()=>(await(await request(page,endpoint(id))).json()).notebook.revision).not.toBe(before);await expect(input(page,title).getByRole('button',{name:'Apply media',exact:true})).toBeDisabled();return(await(await request(page,endpoint(id))).json()).notebook }
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==','base64')
async function state(page:Page,id:string){return(await(await request(page,base(id)+'/inputs')).json())}
async function command(page:Page,id:string,component='file',data=Buffer.from('alpha,beta\n1,2\n'),extension='csv') {const saved=(await(await request(page,endpoint(id))).json()).notebook,values=await state(page,id);return {command_id:crypto.randomUUID(),revision:saved.revision,base_version:values.version,board_id:'audio',component_id:component,operation:'replace',extension,name:'sample.'+extension,data:data.toString('base64')}}


test.use({ launchOptions: { ...(process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH ? { executablePath: process.env.PLAYWRIGHT_CHROMIUM_EXECUTABLE_PATH } : {}), args:['--use-fake-device-for-media-stream','--use-fake-ui-for-media-stream'] } })
const rec=(page:Page)=>input(page,'Clip input').getByTestId('audio-recorder')
async function microphone(page:Page){await page.context().grantPermissions(['microphone']);await page.addInitScript(()=>{(window as any).capturedStreams=[];const get=navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);navigator.mediaDevices.getUserMedia=async constraints=>{const stream=await get(constraints);(window as any).capturedStreams.push(stream);return stream}})}
async function tracksStopped(page:Page){return page.evaluate(()=>(window as any).capturedStreams.every((s:MediaStream)=>s.getTracks().every(t=>t.readyState==='ended')))}
async function stopRecording(page:Page){await expect.poll(async()=>Number((await rec(page).getByLabel('Recording duration',{exact:true}).innerText()).split('/')[0]),{timeout:8000}).toBeGreaterThan(.2);await rec(page).getByRole('button',{name:'Stop recording',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','idle');await expect(input(page,'Clip input')).toContainText('Recording.wav');expect(await tracksStopped(page)).toBe(true)}
async function downloadedAudio(page:Page){const wait=page.waitForEvent('download');await input(page,'Clip input').getByRole('button',{name:'Save original…',exact:true}).click();return readFile((await(await wait).path())!)}
function imagePNG(width=80,height=60){const crc=(b:Buffer)=>{let c=0xffffffff;for(const v of b){c^=v;for(let i=0;i<8;i++)c=c&1?0xedb88320^(c>>>1):c>>>1}return(c^0xffffffff)>>>0};const chunk=(kind:string,data:Buffer)=>{const all=Buffer.concat([Buffer.from(kind),data]),out=Buffer.alloc(data.length+12);out.writeUInt32BE(data.length);all.copy(out,4);out.writeUInt32BE(crc(all),out.length-4);return out};const header=Buffer.alloc(13);header.writeUInt32BE(width);header.writeUInt32BE(height,4);header[8]=8;header[9]=6;const data=Buffer.alloc((width*4+1)*height);for(let y=0;y<height;y++)for(let x=0;x<width;x++){const at=y*(width*4+1)+1+x*4;data[at]=x*3;data[at+1]=y*3;data[at+2]=120;data[at+3]=255}return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',header),chunk('IDAT',deflateSync(data)),chunk('IEND',Buffer.alloc(0))])}
const picture=imagePNG(),editor=(page:Page)=>page.getByRole('dialog',{name:'Image annotations',exact:true})
async function labels(page:Page,id:string){return JSON.parse((await(await request(page,endpoint(id))).json()).notebook.document).boards[0].components.find((c:any)=>c.id==='gallery').annotations}
async function imageBook(page:Page,source='notebook.annotations("labels")\n'){const p=await book(page,source);await pick(page,'canvas.png',picture,'Gallery input');await applyMedia(page,p.id,'Gallery input');return p}
async function annotate(page:Page){await input(page,'Gallery input').getByRole('button',{name:'Annotate image…',exact:true}).click();await expect(editor(page)).toBeVisible()}
async function applyLabels(page:Page,id:string){await editor(page).getByRole('button',{name:'Apply annotations',exact:true}).click();await expect(editor(page)).not.toBeVisible();await expect.poll(async()=>await labels(page,id)).not.toBeNull()}

test('explicit fake microphone capture creates PCM WAV locally, then Apply accepts exact bytes without a run',async({page})=>{
 await microphone(page);await login(page);const p=await book(page,init+'track = AudioTrack.from_input("clip")\nnotebook.player(track, id: "recorded")\n42\n');expect(await page.evaluate(()=>(window as any).capturedStreams.length)).toBe(0);await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','recording');for(const colorScheme of ['light','dark']as const){await page.emulateMedia({colorScheme});await page.setViewportSize({width:colorScheme==='light'?1280:375,height:900});await page.screenshot({path:`../build/audio-recording-${colorScheme}.png`,fullPage:true})}await stopRecording(page);const bytes=await downloadedAudio(page);expect(bytes.toString('ascii',0,4)).toBe('RIFF');expect(bytes.readUInt16LE(20)).toBe(1);expect(bytes.readUInt32LE(24)).toBe(48000);expect(bytes.length).toBeGreaterThan(100);expect(bytes.length).toBeLessThan(16*1024*1024);expect((await registry(page,p.id)).runs).toEqual([]);const before=(await(await request(page,endpoint(p.id))).json()).notebook;await applyMedia(page,p.id,'Clip input');const after=(await(await request(page,endpoint(p.id))).json()).notebook;expect(after.revision).not.toBe(before.revision);expect((await registry(page,p.id)).runs).toEqual([]);const result=await run(page,p.id,true);expect(result.state,JSON.stringify(result)).toBe('succeeded');expect(Buffer.from(result.cells[0].audio[0].data,'base64')).toEqual(bytes)
})

test('cancel, hidden view and interrupted tracks release recording without replacing the previous draft',async({page})=>{
 await microphone(page);await login(page);const p=await book(page,'42\n');await pick(page,'existing.wav',wave,'Clip input');const before=await downloadedAudio(page);await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','recording');await rec(page).getByRole('button',{name:'Cancel recording',exact:true}).click();expect(await tracksStopped(page)).toBe(true);expect(await downloadedAudio(page)).toEqual(before)
 await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','recording');await rec(page).evaluate(e=>(e as HTMLElement).style.display='none');await expect(rec(page)).toHaveAttribute('data-phase','idle');expect(await tracksStopped(page)).toBe(true);await rec(page).evaluate(e=>(e as HTMLElement).style.display='');await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','recording');await page.evaluate(()=>(window as any).capturedStreams.at(-1).getAudioTracks()[0].dispatchEvent(new Event('ended')));await expect(rec(page)).toContainText('microphone disconnected');expect(await tracksStopped(page)).toBe(true);expect(await downloadedAudio(page)).toEqual(before);expect((await registry(page,p.id)).runs).toEqual([])
})

test('denied and late permission results never leak a microphone or mutate accepted input',async({page})=>{
 await microphone(page);await login(page);const p=await book(page,'42\n');await page.evaluate(()=>{const get=navigator.mediaDevices.getUserMedia.bind(navigator.mediaDevices);(window as any).savedGet=get;navigator.mediaDevices.getUserMedia=()=>Promise.reject(new DOMException('denied','NotAllowedError'))});await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toContainText('access was denied');await page.evaluate(()=>{navigator.mediaDevices.getUserMedia=async c=>{const s=await(window as any).savedGet(c);await new Promise<void>(resolve=>(window as any).releasePermission=resolve);return s}});await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect.poll(async()=>page.evaluate(()=>!!(window as any).releasePermission)).toBe(true);await rec(page).getByRole('button',{name:'Cancel recording',exact:true}).click();await page.evaluate(()=>(window as any).releasePermission());await expect.poll(()=>tracksStopped(page)).toBe(true);await expect(input(page,'Clip input')).toContainText('No accepted media');expect((await registry(page,p.id)).runs).toEqual([])
})

test('image regions use exact pixels, typed configured attributes and independent draft Undo/Redo',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page);const d=editor(page);await d.getByRole('button',{name:'Add rectangle',exact:true}).click();await d.getByLabel('Region x',{exact:true}).fill('10');await d.getByLabel('Region y',{exact:true}).fill('12');await d.getByLabel('Region width',{exact:true}).fill('25');await d.getByLabel('Region height',{exact:true}).fill('20');await d.getByLabel('Region label',{exact:true}).fill('<script>literal</script>');await d.getByLabel('Assign Object',{exact:true}).check();await d.getByLabel('Note',{exact:true}).fill('Reviewed');await d.getByLabel('Amount',{exact:true}).fill('9223372036854775807');await d.getByLabel('Reviewed',{exact:true}).check();await d.getByLabel('Color',{exact:true}).selectOption('Blue');await d.getByRole('button',{name:'Add point',exact:true}).click();await d.getByRole('button',{name:'Undo',exact:true}).click();await expect(d.getByLabel('Selected region',{exact:true}).locator('option')).toHaveCount(2);await d.getByRole('button',{name:'Redo',exact:true}).click();await d.getByLabel('Region x',{exact:true}).fill('79');await d.getByLabel('Region y',{exact:true}).fill('59');await applyLabels(page,p.id);const value=await labels(page,p.id);expect(value.asset).toBe(createHash('sha256').update(picture).digest('hex'));expect(value.shapes[0]).toMatchObject({x:10,y:12,width:25,height:20,label:'<script>literal</script>',classes:['object']});const saved=(await(await request(page,endpoint(p.id))).json()).notebook.document;expect(saved).toContain('9223372036854775807');expect(value.shapes).toHaveLength(2);expect((await registry(page,p.id)).runs).toEqual([]);const result=await run(page,p.id,true);expect(result.state,JSON.stringify(result)).toBe('succeeded');expect(result.cells[0].result).toContain('Reviewed');await annotate(page);await expect(editor(page).getByLabel('Selected region',{exact:true}).locator('option')).toHaveCount(3);for(const scheme of ['light','dark']as const)for(const width of [1280,375]){await page.emulateMedia({colorScheme:scheme});await page.setViewportSize({width,height:900});expect(await editor(page).evaluate(e=>e.scrollWidth<=e.clientWidth)).toBe(true);await page.screenshot({path:`../build/image-annotations-${scheme}-${width}.png`})}await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})

test('pointer drawing handles reverse rectangles, invalid coordinates block Apply, and Discard is inert',async({page})=>{
 await login(page);const p=await imageBook(page),before=(await(await request(page,endpoint(p.id))).json()).notebook;await annotate(page);const d=editor(page),canvas=d.getByRole('img',{name:'Annotation canvas',exact:true});await d.getByRole('button',{name:'Zoom out',exact:true}).click();await canvas.scrollIntoViewIfNeeded();const box=(await canvas.boundingBox())!;await page.mouse.move(box.x+box.width*.8,box.y+box.height*.8);await page.mouse.down();await page.mouse.move(box.x+box.width*.2,box.y+box.height*.2);await page.mouse.up();await expect(d.getByLabel('Region width',{exact:true})).toHaveValue('48');await d.getByLabel('Region x',{exact:true}).fill('0.5');await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeDisabled();await d.getByLabel('Region x',{exact:true}).fill('80');await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeDisabled();await d.getByRole('button',{name:'Discard',exact:true}).click();expect((await(await request(page,endpoint(p.id))).json()).notebook).toEqual(before)
})

test('segmentation polygons draw, edit vertices, undo and persist beside bounding boxes',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page)
 const d=editor(page),canvas=d.getByRole('img',{name:'Annotation canvas',exact:true})
 await d.getByRole('button',{name:'Add rectangle',exact:true}).click()
 await d.getByLabel('Annotation tool',{exact:true}).selectOption('polygon')
 await d.getByRole('button',{name:'Zoom out',exact:true}).click()
 await canvas.scrollIntoViewIfNeeded();const box=(await canvas.boundingBox())!
 const click=async(x:number,y:number)=>page.mouse.click(box.x+x/80*box.width,box.y+y/60*box.height)
 await click(8,6);await click(64,6)
 await expect(d.getByRole('button',{name:'Finish polygon',exact:true})).toBeDisabled()
 await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeDisabled()
 await click(64,48);await click(32,30);await click(8,48);await click(8,6)
 await expect(canvas.locator('polygon')).toHaveCount(1)
 await d.getByLabel('Region label',{exact:true}).fill('segmented object')
 await d.getByLabel('Vertex 1 x',{exact:true}).fill('8.5')
 await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeDisabled()
 await d.getByLabel('Vertex 1 x',{exact:true}).fill('9')
 await d.getByLabel('Insert after vertex 1',{exact:true}).click()
 await expect(d.getByLabel('Vertex 6 x',{exact:true})).toBeVisible()
 await d.getByLabel('Delete vertex 2',{exact:true}).click()
 await expect(d.getByLabel('Vertex 6 x',{exact:true})).toHaveCount(0)
 await d.getByRole('button',{name:'Undo',exact:true}).click()
 await expect(d.getByLabel('Vertex 6 x',{exact:true})).toBeVisible()
 await d.getByRole('button',{name:'Redo',exact:true}).click()
 await d.getByLabel('Assign Object',{exact:true}).check()
 await d.getByLabel('Note',{exact:true}).fill('polygon class')
 await applyLabels(page,p.id)
 const value=await labels(page,p.id)
 expect(value.shapes).toHaveLength(2);expect(value.shapes[0].kind).toBe('rect')
 expect(value.shapes[1]).toMatchObject({kind:'polygon',label:'segmented object',x:8,y:6,width:56,height:42,points:[{x:9,y:6},{x:64,y:6},{x:64,y:48},{x:32,y:30},{x:8,y:48}],classes:['object'],attributes:{object:{note:'polygon class'}}})
 expect((await registry(page,p.id)).runs).toEqual([])
 const result=await run(page,p.id,true);expect(result.state,JSON.stringify(result)).toBe('succeeded');expect(result.cells[0].result).toContain('polygon')
 await annotate(page);await d.getByLabel('Selected region',{exact:true}).selectOption(value.shapes[1].id)
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('9')
 await page.screenshot({path:'../build/image-segmentation.png'})
 const wait=page.waitForEvent('download');await d.getByRole('button',{name:'Export JSON…',exact:true}).click()
 const exported=JSON.parse(await readFile((await(await wait).path())!,'utf8'));expect(exported.shapes[1].points).toEqual(value.shapes[1].points)
 await d.getByLabel('Annotation tool',{exact:true}).selectOption('polygon');await canvas.scrollIntoViewIfNeeded();const current=(await canvas.boundingBox())!
 await page.mouse.click(current.x+current.width*.5,current.y+current.height*.5)
 await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeDisabled()
 await d.getByRole('button',{name:'Cancel polygon',exact:true}).click()
 await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeEnabled()
 await d.getByRole('button',{name:'Discard',exact:true}).click()
 expect(await labels(page,p.id)).toEqual(value)
})

test('annotation source and schema mismatches are rejected by Core, with exact-receipt replay',async({page})=>{
 await login(page);const p=await imageBook(page),baseBody=await command(page,p.id,'gallery',Buffer.from('{}'),'json');const value={version:1,asset:createHash('sha256').update(picture).digest('hex'),channel:'gallery',width:80,height:60,classes:[{id:'object',title:'Object',attributes:[{id:'note',title:'Note',type:'text',options:[]},{id:'amount',title:'Amount',type:'number',options:[]},{id:'good',title:'Reviewed',type:'boolean',options:[]},{id:'color',title:'Color',type:'choice',options:['Red','Blue']}]}],shapes:[{id:'rect',kind:'rect',label:'',x:1,y:2,width:3,height:4,classes:[],attributes:{}}]},body={...baseBody,operation:'annotations',data:Buffer.from(JSON.stringify(value)).toString('base64')};for(const change of [{asset:'a'.repeat(64)},{width:81},{channel:'other'},{classes:[]},{shapes:[{...value.shapes[0],x:.5}]}]){const r=await request(page,base(p.id)+'/media-inputs','POST',{...body,command_id:crypto.randomUUID(),data:Buffer.from(JSON.stringify({...value,...change})).toString('base64')});expect(r.status(),await r.text()).toBe(422)}const response=await request(page,base(p.id)+'/media-inputs','POST',body);expect(response.status(),await response.text()).toBe(200);expect((await request(page,base(p.id)+'/media-inputs','POST',body)).status()).toBe(200);expect((await request(page,base(p.id)+'/media-inputs','POST',{...body,command_id:crypto.randomUUID()})).status()).toBe(409)
})

test('stale annotation draft cannot retarget after a saved source update and can still export',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page);await editor(page).getByRole('button',{name:'Add point',exact:true}).click();const current=(await(await request(page,endpoint(p.id))).json()).notebook;const document=JSON.parse(current.document);document.title+=' changed';expect((await request(page,endpoint(p.id),'PUT',{command_id:crypto.randomUUID(),base_revision:current.revision,document:JSON.stringify(document)})).status()).toBe(200);await editor(page).getByRole('button',{name:'Apply annotations',exact:true}).click();await expect(editor(page)).toContainText('not confirmed');const wait=page.waitForEvent('download');await editor(page).getByRole('button',{name:'Export JSON…',exact:true}).click();const value=JSON.parse(await readFile((await(await wait).path())!,'utf8'));expect(value.asset).toBe(createHash('sha256').update(picture).digest('hex'));expect(value.shapes).toHaveLength(1);expect(await labels(page,p.id)).toBeUndefined();await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})

test('replacing accepted image invalidates old labels while keeping their repair data in the notebook',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page);await editor(page).getByRole('button',{name:'Add point',exact:true}).click();await applyLabels(page,p.id);const previous=await labels(page,p.id);await pick(page,'replacement.png',imagePNG(40,30),'Gallery input');await applyMedia(page,p.id,'Gallery input');expect(await labels(page,p.id)).toEqual(previous);const result=await run(page,p.id,true);expect(result.state,JSON.stringify(result)).toBe('succeeded');expect(result.cells[0].result).toBe('null');await annotate(page);await expect(editor(page).getByLabel('Selected region',{exact:true}).locator('option')).toHaveCount(1);await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})

test('designer owns annotation classes and recording permission without opening a microphone',async({page})=>{
 await microphone(page);await login(page);const p=await book(page,'42\n');await page.getByRole('button',{name:'Design board Audio board',exact:true}).click();const d=page.getByRole('dialog',{name:'Board Designer',exact:true});await d.getByRole('button',{name:'Select Clip input',exact:true}).click();await d.getByLabel('Allow microphone recording',{exact:true}).uncheck();await d.getByRole('button',{name:'Select Gallery input',exact:true}).click();await d.getByText('Classes & attributes',{exact:true}).click();await d.getByLabel('Class 1 title',{exact:true}).fill('Reviewed object');await d.getByRole('button',{name:'Add class',exact:true}).click();await d.getByLabel('Class 2 title',{exact:true}).fill('Background');await d.getByRole('button',{name:'Update notebook draft',exact:true}).click();await page.getByRole('button',{name:'Save notebook',exact:true}).click();await expect(page.getByTestId('notebook-save-status')).toHaveText('All changes saved');await expect(rec(page)).toHaveCount(0);expect(await page.evaluate(()=>(window as any).capturedStreams.length)).toBe(0);const components=JSON.parse((await(await request(page,endpoint(p.id))).json()).notebook.document).boards[0].components;expect(components.find((c:any)=>c.id==='mic').audio_recording).toBe(false);expect(components.find((c:any)=>c.id==='gallery').annotation_classes.map((c:any)=>c.title)).toEqual(['Reviewed object','Background']);expect((await registry(page,p.id)).runs).toEqual([])
})

test('revoked access stops a live microphone and prevents annotation acceptance for viewers',async({page,browser,baseURL})=>{
 await microphone(page);await login(page);const p=await imageBook(page),context=await browser.newContext({baseURL,permissions:['microphone']}),bob=await context.newPage();try{await microphone(bob);await login(bob,'Bob');const account=(await(await request(bob,'/api/session')).json()).account.id;await request(page,base(p.id)+'/memberships','POST',{account_id:account,role:'editor'});await bob.goto(`/projects/${p.id}`);await bob.getByRole('navigation',{name:'Boards',exact:true}).getByRole('button',{name:'Audio board',exact:true}).click();await rec(bob).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(bob)).toHaveAttribute('data-phase','recording');await request(page,base(p.id)+`/memberships/${account}`,'DELETE');await expect.poll(()=>tracksStopped(bob)).toBe(true);await request(page,base(p.id)+'/memberships','POST',{account_id:account,role:'viewer'});await bob.reload();await bob.getByRole('navigation',{name:'Boards',exact:true}).getByRole('button',{name:'Audio board',exact:true}).click();await expect(rec(bob).getByRole('button',{name:'Record',exact:true})).toBeDisabled();await expect(input(bob,'Gallery input').getByRole('button',{name:'Annotate image…',exact:true})).toBeDisabled();const body=await command(page,p.id,'gallery',Buffer.from('null'),'json');expect((await request(bob,base(p.id)+'/media-inputs','POST',{...body,operation:'annotations'})).status()).toBe(403)}finally{await context.close()}
})

test('recording stops itself at 30 seconds, closes tracks and retains only a bounded WAV draft',async({page})=>{
 test.setTimeout(45000);await microphone(page);await login(page);const p=await book(page,'42\n');await rec(page).getByRole('button',{name:'Record',exact:true}).click();await expect(rec(page)).toHaveAttribute('data-phase','recording');await expect(rec(page)).toHaveAttribute('data-phase','idle',{timeout:34000});expect(await tracksStopped(page)).toBe(true);const wav=await downloadedAudio(page),rate=wav.readUInt32LE(24),channels=wav.readUInt16LE(22);expect(wav.readUInt32LE(40)/(channels*2)).toBe(rate*30);expect(wav.length).toBeLessThan(16*1024*1024);expect((await registry(page,p.id)).runs).toEqual([]);await expect(input(page,'Clip input')).toContainText('Draft · not applied')
})

test('microphone policy permits only this origin and retains CSP and other standard protections',async({page})=>{
 await login(page);const response=await request(page,'/'),headers=response.headers();expect(headers['permissions-policy']).toBe('geolocation=(), microphone=(self), camera=()');expect(headers['x-frame-options']).toBe('DENY');expect(headers['x-content-type-options']).toBe('nosniff');expect(headers['cross-origin-opener-policy']).toBe('same-origin');expect(headers['content-security-policy']).toContain("media-src blob:");expect(headers['content-security-policy']).not.toContain('unsafe-eval')
})

test('image annotator switches samples, saves by asset and restores every sample after reopen',async({page})=>{
 await login(page);const p=await imageBook(page)
 const second=imagePNG(40,30)
 await input(page,'Gallery input').getByLabel('Append to collection',{exact:true}).check()
 await pick(page,'second.png',second,'Gallery input');await applyMedia(page,p.id,'Gallery input')
 await annotate(page);const d=editor(page)
 await expect(d.getByLabel('Annotation sample',{exact:true}).locator('option')).toHaveCount(2)
 await d.getByRole('button',{name:'Add point',exact:true}).click();await d.getByLabel('Region label',{exact:true}).fill('sample A')
 await d.getByRole('button',{name:'Next sample',exact:true}).click()
 await expect(d.getByLabel('Annotation sample',{exact:true})).toHaveValue('1')
 await expect(d).toContainText('40 × 30 source pixels')
 await expect(d.getByLabel('Selected region',{exact:true}).locator('option')).toHaveCount(1)
 await d.getByRole('button',{name:'Add point',exact:true}).click();await d.getByLabel('Region label',{exact:true}).fill('sample B')
 await d.getByRole('button',{name:'Previous sample',exact:true}).click()
 await expect(d.getByLabel('Annotation sample',{exact:true})).toHaveValue('0')
 await expect(d.getByLabel('Region label',{exact:true})).toHaveValue('sample A')
 await d.getByLabel('Region x',{exact:true}).fill('.5')
 await expect(d.getByRole('button',{name:'Next sample',exact:true})).toBeDisabled()
 await expect(d.getByLabel('Annotation sample',{exact:true})).toBeDisabled()
 await d.getByLabel('Region x',{exact:true}).fill('7')
 await d.getByLabel('Annotation sample',{exact:true}).selectOption('1')
 await expect(d.getByLabel('Region label',{exact:true})).toHaveValue('sample B')
 await applyLabels(page,p.id)
 const saved=await labels(page,p.id),all=[saved,...saved.frames]
 expect(all).toHaveLength(2)
 expect(all.find(v=>v.asset===createHash('sha256').update(picture).digest('hex')).shapes[0]).toMatchObject({label:'sample A',x:7})
 expect(all.find(v=>v.asset===createHash('sha256').update(second).digest('hex')).shapes[0].label).toBe('sample B')
 expect((await registry(page,p.id)).runs).toEqual([])
 await page.reload();await page.getByRole('navigation',{name:'Boards',exact:true}).getByRole('button',{name:'Audio board',exact:true}).click()
 await annotate(page);await expect(editor(page).getByLabel('Region label',{exact:true})).toHaveValue('sample A')
 await expect(editor(page).getByLabel('Region x',{exact:true})).toHaveValue('7')
 await editor(page).getByRole('button',{name:'Next sample',exact:true}).click()
 await expect(editor(page).getByLabel('Region label',{exact:true})).toHaveValue('sample B')
 await page.screenshot({path:'../build/image-annotation-samples.png'})
 await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})

test('polygon vertex dragging snaps to source pixels with one undo step, rejects invalid drops and persists',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page)
 const d=editor(page),canvas=d.getByRole('img',{name:'Annotation canvas',exact:true})
 await d.getByLabel('Annotation tool',{exact:true}).selectOption('polygon')
 await d.getByRole('button',{name:'Zoom out',exact:true}).click()
 await canvas.scrollIntoViewIfNeeded();let box=(await canvas.boundingBox())!
 for(const [x,y]of [[10,10],[60,10],[60,45],[10,45]])await page.mouse.click(box.x+x/80*box.width,box.y+y/60*box.height)
 await d.getByRole('button',{name:'Finish polygon',exact:true}).click()
 await d.getByRole('button',{name:'Fit',exact:true}).click()
 const drag=async(index:number,x:number,y:number)=>{
   const handle=canvas.locator(`.vertex-handles [data-vertex="${index}"]`)
   await handle.scrollIntoViewIfNeeded();const h=(await handle.boundingBox())!;box=(await canvas.boundingBox())!
   await page.mouse.move(h.x+h.width/2,h.y+h.height/2);await page.mouse.down()
   await page.mouse.move(box.x+x/80*box.width,box.y+y/60*box.height,{steps:5});await page.mouse.up()
 }
 await expect(canvas.locator('.vertex-handles circle')).toHaveCount(4)
 await drag(0,12.4,14.7)
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('12')
 await expect(d.getByLabel('Vertex 1 y',{exact:true})).toHaveValue('15')
 await d.getByRole('button',{name:'Undo',exact:true}).click()
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('10')
 await expect(d.getByLabel('Vertex 1 y',{exact:true})).toHaveValue('10')
 await d.getByRole('button',{name:'Redo',exact:true}).click()
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('12')
 await d.getByRole('button',{name:'Zoom in',exact:true}).click()
 await drag(0,17.6,18.3)
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('18')
 await expect(d.getByLabel('Vertex 1 y',{exact:true})).toHaveValue('18')
 await d.getByRole('button',{name:'Fit',exact:true}).click()
 await drag(0,60,45)
 await expect(d).toContainText('Vertex move cancelled')
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('18')
 await expect(d.getByLabel('Vertex 1 y',{exact:true})).toHaveValue('18')
 await expect(d.getByRole('button',{name:'Apply annotations',exact:true})).toBeEnabled()
 await d.getByRole('button',{name:'Undo',exact:true}).click()
 await expect(d.getByLabel('Vertex 1 x',{exact:true})).toHaveValue('12')
 await d.getByRole('button',{name:'Redo',exact:true}).click()
 await page.screenshot({path:'../build/image-vertex-drag.png'})
 await applyLabels(page,p.id)
 const saved=await labels(page,p.id)
 expect(saved.shapes).toHaveLength(1)
 expect(saved.shapes[0]).toMatchObject({kind:'polygon',x:10,y:10,width:50,height:35,points:[{x:18,y:18},{x:60,y:10},{x:60,y:45},{x:10,y:45}]})
 await annotate(page);await expect(editor(page).getByLabel('Vertex 1 x',{exact:true})).toHaveValue('18')
 await expect(editor(page).getByLabel('Vertex 1 y',{exact:true})).toHaveValue('18')
 await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})

test('clicking a vertex reveals and highlights its coordinate editor without changing geometry or history',async({page})=>{
 await login(page);const p=await imageBook(page);await annotate(page)
 const d=editor(page),canvas=d.getByRole('img',{name:'Annotation canvas',exact:true})
 const points=[[65,30],[60,42],[48,49],[32,49],[20,42],[15,30],[20,18],[32,11],[48,11],[60,18]]
 await d.getByLabel('Annotation tool',{exact:true}).selectOption('polygon')
 await d.getByRole('button',{name:'Zoom out',exact:true}).click()
 await canvas.scrollIntoViewIfNeeded();const box=(await canvas.boundingBox())!
 for(const [x,y]of points)await page.mouse.click(box.x+x!/80*box.width,box.y+y!/60*box.height)
 await d.getByRole('button',{name:'Finish polygon',exact:true}).click()
 await d.getByRole('button',{name:'Fit',exact:true}).click()
 const list=d.locator('.annotation-vertices'),row=list.locator('[data-vertex-editor="9"]')
 const last=canvas.locator('.vertex-handles [data-vertex="9"]')
 const expectRevealed=async()=>{
   await expect(row).toHaveClass(/focused/)
   await expect(last).toHaveAttribute('aria-current','true')
   await expect(d.getByLabel('Vertex 10 x',{exact:true})).toBeInViewport()
   await expect.poll(async()=>{const r=(await row.boundingBox())!,v=(await list.boundingBox())!;return r.y>=v.y-1&&r.y+r.height<=v.y+v.height+1}).toBe(true)
 }
 await last.click();await expectRevealed()
 await list.evaluate(node=>{node.scrollTop=0})
 await last.click();await expectRevealed()
 await page.screenshot({path:'../build/image-vertex-focus.png'})
 await d.getByRole('button',{name:'Undo',exact:true}).click()
 await expect(canvas.locator('.vertex-handles circle')).toHaveCount(0)
 await d.getByRole('button',{name:'Redo',exact:true}).click()
 await last.click();await expectRevealed()
 await canvas.locator('.vertex-handles [data-vertex="1"]').click()
 await expect(list.locator('[data-vertex-editor="1"]')).toHaveClass(/focused/)
 await expect(row).not.toHaveClass(/focused/)
 await expect(d.getByLabel('Vertex 2 x',{exact:true})).toBeInViewport()
 await applyLabels(page,p.id)
 expect((await labels(page,p.id)).shapes[0].points).toEqual(points.map(([x,y])=>({x,y})))
 await annotate(page)
 await expect(editor(page).locator('.annotation-vertices .focused')).toHaveCount(0)
 await editor(page).getByRole('button',{name:'Discard',exact:true}).click()
})
