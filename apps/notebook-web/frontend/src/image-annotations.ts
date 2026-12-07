import { documentJSON } from './document-json'
export interface AnnotationAttribute { id: string; title: string; type: 'text'|'number'|'boolean'|'choice'; options: string[] }
export interface AnnotationClass { id: string; title: string; attributes: AnnotationAttribute[] }
export interface ImageVertex { x:number; y:number }
export interface ImageShape { id:string; kind:'point'|'rect'|'polygon'; label:string; x:number; y:number; width?:number; height?:number; points?:ImageVertex[]; classes?:string[]; attributes?:Record<string,Record<string,unknown>>; [key:string]:unknown }
export interface ImageAnnotations { version:1; asset:string; channel:string; width:number; height:number; classes?:AnnotationClass[]; shapes:ImageShape[]; frames?:ImageAnnotations[]; [key:string]:unknown }
export function annotationSample(value:ImageAnnotations|undefined,asset:string):ImageAnnotations|undefined {
  const found=value?.asset===asset?value:value?.frames?.find(frame=>frame.asset===asset)
  if(!found)return undefined
  const {frames:_,...sample}=found
  return sample
}
export interface AnnotationImage { data:string; extension:string; name:string }
const bytes=(s:string)=>new TextEncoder().encode(s).length
const text=(s:unknown,limit:number,required=false):s is string=>typeof s==='string'&&!s.includes('\0')&&bytes(s)<=limit&&(!required||!!s.trim())
export function annotationNumber(value:unknown) {
  try { const token=documentJSON(value); if(/^-?\d+$/.test(token))return BigInt(token)>=-9223372036854775808n&&BigInt(token)<=9223372036854775807n;return /^-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?$/.test(token)&&Number.isFinite(Number(token)) }catch{return false}
}
export function annotationClassesError(classes: AnnotationClass[]) {
  if(!Array.isArray(classes)||classes.length>32)return 'Use up to 32 annotation classes.'
  const ids=new Set<string>()
  for(const c of classes){
    if(!text(c.id,64,true)||ids.has(c.id)||!text(c.title,128,true)||!Array.isArray(c.attributes)||c.attributes.length>16)return 'Classes need unique IDs, titles and at most 16 attributes.'
    ids.add(c.id);const keys=new Set<string>()
    for(const a of c.attributes){
      if(!text(a.id,64,true)||keys.has(a.id)||!text(a.title,128,true)||!['text','number','boolean','choice'].includes(a.type)||!Array.isArray(a.options)||a.options.length>64||new Set(a.options).size!==a.options.length||a.options.some(o=>!text(o,128,true))||(a.type==='choice')!==(a.options.length>0))return 'Attributes need unique IDs, titles, valid types and unique choice options.'
      keys.add(a.id)
    }
  }
  return ''
}
export function annotationError(value: ImageAnnotations):string {
  if(value.version!==1||!/^[a-f0-9]{64}$/.test(value.asset)||!text(value.channel,256,true)||![value.width,value.height].every(n=>Number.isInteger(n)&&n>0&&n<=8192)||value.width*value.height>16000000)return 'Invalid image identity or dimensions.'
  const classes=value.classes||[], invalid=annotationClassesError(classes);if(invalid)return invalid
  if(value.shapes.length>500)return 'An image permits up to 500 regions.'
  const ids=new Set<string>()
  for(const shape of value.shapes){
    if(!text(shape.id,64,true)||ids.has(shape.id)||!text(shape.label,128)||!['point','rect','polygon'].includes(shape.kind))return 'Regions need unique IDs and labels up to 128 UTF-8 bytes.'
    ids.add(shape.id)
    if(![shape.x,shape.y].every(Number.isInteger)||shape.x<0||shape.y<0||shape.x>=value.width||shape.y>=value.height)return 'Coordinates must be whole source pixels inside the image.'
    if(shape.kind==='rect'&&(![shape.width,shape.height].every(n=>Number.isInteger(n)&&n!>0)||shape.x+shape.width!>value.width||shape.y+shape.height!>value.height))return 'Rectangles need positive whole sizes inside the source image.'
    if(shape.kind==='polygon'){
      const invalid=polygonError(shape.points,value.width,value.height);if(invalid)return invalid
      const bounds=polygonBounds(shape.points!)
      if(shape.x!==bounds.x||shape.y!==bounds.y||shape.width!==bounds.width||shape.height!==bounds.height)return 'Polygon bounds must match its vertices.'
    }
    const assigned=shape.classes||[]
    if(new Set(assigned).size!==assigned.length||assigned.some(id=>!classes.some(c=>c.id===id)))return 'Choose only configured classes.'
    for(const [id,values] of Object.entries(shape.attributes||{})){
      const c=classes.find(c=>c.id===id);if(!c||!assigned.includes(id)||!values||typeof values!=='object')return 'Attributes require an assigned class.'
      for(const [key,entry] of Object.entries(values)){
        const a=c.attributes.find(a=>a.id===key);if(!a)return 'Unknown class attribute.'
        if(a.type==='text'&&!text(entry,2048)||a.type==='choice'&&!a.options.includes(String(entry))||a.type==='boolean'&&typeof entry!=='boolean'||a.type==='number'&&!annotationNumber(entry))return `Invalid ${a.title} value.`
      }
    }
  }
  if(value.frames!==undefined){
    if(!Array.isArray(value.frames)||value.frames.length>63)return 'Use at most 64 annotated image samples.'
    const assets=new Set([value.asset])
    for(const frame of value.frames){
      if(frame.frames!==undefined||frame.channel!==value.channel||assets.has(frame.asset))return 'Annotation samples need distinct assets in the same channel, without nesting.'
      const error=annotationError(frame);if(error)return error
      assets.add(frame.asset)
    }
  }
  return bytes(documentJSON(value))>256*1024?'Annotations exceed 256 KiB.':''
}
export function polygonBounds(points:ImageVertex[]) {
  const x=Math.min(...points.map(p=>p.x)),y=Math.min(...points.map(p=>p.y))
  return {x,y,width:Math.max(...points.map(p=>p.x))-x,height:Math.max(...points.map(p=>p.y))-y}
}
export function movedPolygonVertex(shape:ImageShape,index:number,to:ImageVertex,width:number,height:number):ImageShape|null {
  if(shape.kind!=='polygon'||!shape.points||!Number.isInteger(index)||index<0||index>=shape.points.length||![to.x,to.y].every(Number.isFinite))return null
  const points=shape.points.map((p,i)=>i===index?{x:Math.max(0,Math.min(width,Math.round(to.x))),y:Math.max(0,Math.min(height,Math.round(to.y)))}:{...p})
  return {...shape,...polygonBounds(points),points}
}
export function polygonError(points:ImageVertex[]|undefined,width:number,height:number) {
  if(!Array.isArray(points)||points.length<3||points.length>512)return 'Polygons need 3 to 512 vertices.'
  if(points.some(p=>!p||![p.x,p.y].every(Number.isInteger)||p.x<0||p.y<0||p.x>width||p.y>height))return 'Polygon vertices must be whole pixel boundaries inside the image.'
  if(new Set(points.map(p=>`${p.x},${p.y}`)).size!==points.length)return 'Polygon vertices must be distinct.'
  const cross=(a:ImageVertex,b:ImageVertex,c:ImageVertex)=>(b.x-a.x)*(c.y-a.y)-(b.y-a.y)*(c.x-a.x)
  const on=(a:ImageVertex,b:ImageVertex,p:ImageVertex)=>cross(a,b,p)===0&&p.x>=Math.min(a.x,b.x)&&p.x<=Math.max(a.x,b.x)&&p.y>=Math.min(a.y,b.y)&&p.y<=Math.max(a.y,b.y)
  let area=0
  for(let i=0;i<points.length;i++){
    const a=points[i]!,b=points[(i+1)%points.length]!,previous=points[(i+points.length-1)%points.length]!
    area+=a.x*b.y-b.x*a.y
    if(cross(previous,a,b)===0&&(previous.x-a.x)*(b.x-a.x)+(previous.y-a.y)*(b.y-a.y)>0)return 'Polygon edges must not overlap.'
    for(let j=i+2;j<points.length;j++){
      if(i===0&&j+1===points.length)continue
      const c=points[j]!,d=points[(j+1)%points.length]!
      if(cross(a,b,c)*cross(a,b,d)<0&&cross(c,d,a)*cross(c,d,b)<0||on(a,b,c)||on(a,b,d)||on(c,d,a)||on(c,d,b))return 'Polygon edges must not intersect.'
    }
  }
  return area===0?'Polygons need a nonzero area.':''
}
export function drawnPolygon(points:ImageVertex[],width:number,height:number):ImageShape|null {
  if(points.some(p=>![p.x,p.y].every(Number.isFinite)))return null
  const snapped=points.map(p=>({x:Math.max(0,Math.min(width,Math.round(p.x))),y:Math.max(0,Math.min(height,Math.round(p.y)))}))
  if(polygonError(snapped,width,height))return null
  return {id:crypto.randomUUID(),kind:'polygon',label:'',...polygonBounds(snapped),points:snapped,classes:[],attributes:{}}
}
export function drawnShape(kind:'point'|'rect',from:{x:number;y:number},to:{x:number;y:number},width:number,height:number):ImageShape|null {
  if(![from.x,from.y,to.x,to.y,width,height].every(Number.isFinite))return null
  const clamp=(n:number,max:number)=>Math.max(0,Math.min(max,n))
  if(kind==='point')return {id:crypto.randomUUID(),kind,label:'',x:clamp(Math.floor(from.x),width-1),y:clamp(Math.floor(from.y),height-1),classes:[],attributes:{}}
  const x1=clamp(Math.round(from.x),width),y1=clamp(Math.round(from.y),height),x2=clamp(Math.round(to.x),width),y2=clamp(Math.round(to.y),height)
  return x1===x2||y1===y2?null:{id:crypto.randomUUID(),kind,label:'',x:Math.min(x1,x2),y:Math.min(y1,y2),width:Math.abs(x2-x1),height:Math.abs(y2-y1),classes:[],attributes:{}}
}
export async function imageIdentity(image:AnnotationImage) {
  const raw=Uint8Array.from(atob(image.data),c=>c.charCodeAt(0)),blob=new Blob([raw],{type:image.extension==='png'?'image/png':'image/jpeg'})
  const bitmap=await createImageBitmap(blob)
  try {
    if(bitmap.width>8192||bitmap.height>8192||bitmap.width*bitmap.height>16000000)throw new Error('Image exceeds annotation dimensions.')
    const digest=await crypto.subtle.digest('SHA-256',raw)
    return {asset:Array.from(new Uint8Array(digest),b=>b.toString(16).padStart(2,'0')).join(''),width:bitmap.width,height:bitmap.height}
  }finally{bitmap.close()}
}
