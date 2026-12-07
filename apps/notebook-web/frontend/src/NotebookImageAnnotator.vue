<script setup lang="ts">
import { computed, nextTick, onBeforeUnmount, ref, watch } from 'vue'
import type { BoardComponent } from './boards'
import type { MediaRuntime } from './media-inputs'
import { annotationError, annotationNumber, annotationSample, drawnShape, drawnPolygon, movedPolygonVertex, polygonBounds, polygonError, imageIdentity, type ImageVertex, type AnnotationImage, type AnnotationClass, type ImageAnnotations, type ImageShape } from './image-annotations'
import { documentJSON, parseDocumentJSON } from './document-json'
import { download } from './rich'
const props=defineProps<{component:BoardComponent;boardId:string;runtime:MediaRuntime;image:AnnotationImage|null;images?:AnnotationImage[];disabled:boolean}>()
const emit=defineEmits<{dirty:[value:boolean]}>()
const dialog=ref<HTMLDialogElement>(),draft=ref<ImageAnnotations|null>(null),snapshot=ref<AnnotationImage|null>(null),selected=ref(''),mode=ref<'select'|'point'|'rect'|'polygon'>('rect'),zoom=ref(1),error=ref(''),opening=ref(false),saving=ref(false),open=ref(false)
const clone=<T,>(value:T)=>parseDocumentJSON(documentJSON(value)) as T
const canvas=ref<SVGSVGElement>(),canvasWidth=ref(0)
const vertexDrag=ref<{original:ImageShape;candidate:ImageShape;index:number;pointer:number;startX:number;startY:number;moved:boolean}|null>(null)
const focusedVertex=ref<number|null>(null),vertexList=ref<HTMLElement>()
const shape=computed(()=>vertexDrag.value?.candidate||draft.value?.shapes.find(s=>s.id===selected.value)), invalid=computed(()=>draft.value?annotationError(draft.value):'No source image.')
const drawnShapes=computed(()=>draft.value?.shapes.map(s=>s.id===vertexDrag.value?.original.id?vertexDrag.value.candidate:s)||[])
const handleRadius=computed(()=>5*(draft.value?.width||1)/Math.max(1,canvasWidth.value))
let canvasObserver:ResizeObserver|null=null
watch(canvas,node=>{canvasObserver?.disconnect();if(node){canvasWidth.value=node.getBoundingClientRect().width;canvasObserver=new ResizeObserver(()=>{canvasWidth.value=node.getBoundingClientRect().width});canvasObserver.observe(node)}})
const sourceImages=computed(()=>props.images?.length?props.images:props.image?[props.image]:[])
const collection=ref<AnnotationImage[]>([]),sampleIndex=ref(0)
const savedSamples=new Map<string,ImageAnnotations>()
const stale=computed(()=>open.value&&(props.runtime.revision!==frozenRevision.value || props.runtime.version!==frozenVersion.value || !props.runtime.readable || props.component.image_id!==frozenChannel || !props.component.image_annotator || sourceImages.value.length!==collection.value.length || sourceImages.value.some((image,i)=>image.data!==collection.value[i]?.data)))
const vertices=ref<ImageVertex[]>([])
const pendingError=computed(()=>draft.value?polygonError(vertices.value,draft.value.width,draft.value.height):'')
const history=ref<string[]>([]),redo=ref<string[]>([]),attributeErrors=ref<Record<string,string>>({})
const frozenRevision=ref(''),frozenVersion=ref('')
let frozenChannel:unknown,baseline='',generation=0,disposed=false,pointer:{x:number;y:number;id:number}|null=null
const dirty=computed(()=>open.value && !!draft.value && (documentJSON(draft.value)!==baseline || vertexDrag.value!==null || vertices.value.length>0 || Object.keys(attributeErrors.value).length>0))
watch(dirty,v=>emit('dirty',v),{flush:'sync'})
function checkpoint(){if(!draft.value)return;history.value.push(documentJSON(draft.value));while(history.value.length>30||history.value.reduce((s,t)=>s+t.length*2,0)>8*1024*1024)history.value.shift();redo.value=[]}
function undo(){if(vertices.value.length){vertices.value.pop();return}if(!history.value.length||!draft.value)return;redo.value.push(documentJSON(draft.value));draft.value=parseDocumentJSON(history.value.pop()!) as ImageAnnotations;attributeErrors.value={}}
function redoEdit(){if(!redo.value.length||!draft.value)return;history.value.push(documentJSON(draft.value));draft.value=parseDocumentJSON(redo.value.pop()!) as ImageAnnotations;attributeErrors.value={}}
async function show(){
  if(!props.image||opening.value||props.disabled)return
  const own=++generation, image=clone(props.image),component=clone(props.component)
  frozenRevision.value=props.runtime.revision;frozenVersion.value=props.runtime.version;frozenChannel=props.component.image_id
  opening.value=true;error.value=''
  try{
    const identity=await imageIdentity(image)
    if(disposed||own!==generation||frozenRevision.value!==props.runtime.revision||!props.runtime.readable)return
    const saved=annotationSample(component.annotations as ImageAnnotations|undefined,identity.asset), classes=(component.annotation_classes ?? saved?.classes ?? []) as AnnotationClass[]
    const value:ImageAnnotations={...(saved?.asset===identity.asset?saved:{}),version:1,...identity,channel:component.image_id||component.id,shapes:saved?.asset===identity.asset?clone(saved.shapes):[],classes:clone(classes)}
    // Changed definitions keep source geometry but remove unavailable assignments.
    for(const region of value.shapes){region.classes=(region.classes||[]).filter(id=>classes.some(c=>c.id===id));const attributes:Record<string,Record<string,unknown>>=Object.create(null);for(const id of region.classes){const c=classes.find(c=>c.id===id)!;const values:Record<string,unknown>=Object.create(null);for(const a of c.attributes){const v=region.attributes?.[id]?.[a.id];if(v!==undefined&&(a.type==='text'&&typeof v==='string'||a.type==='number'&&annotationNumber(v)||a.type==='boolean'&&typeof v==='boolean'||a.type==='choice'&&a.options.includes(String(v))))values[a.id]=v}attributes[id]=values}region.attributes=attributes}
    collection.value=clone(sourceImages.value);sampleIndex.value=Math.max(0,collection.value.findIndex(i=>i.data===image.data));savedSamples.clear()
    vertices.value=[];focusedVertex.value=null;snapshot.value=image;draft.value=value;baseline=documentJSON(value);selected.value=value.shapes[0]?.id||'';history.value=[];redo.value=[];attributeErrors.value={};zoom.value=1;open.value=true
    await nextTick();dialog.value?.showModal()
  }catch(cause){error.value=(cause as Error).message}finally{opening.value=false}
}
function close(){if(saving.value)return;vertices.value=[];vertexDrag.value=null;focusedVertex.value=null;generation++;dialog.value?.close();open.value=false;draft.value=null;snapshot.value=null;collection.value=[];savedSamples.clear();history.value=[];redo.value=[];attributeErrors.value={};pointer=null}
function point(event:PointerEvent){const box=canvas.value!.getBoundingClientRect();return{x:(event.clientX-box.left)/box.width*draft.value!.width,y:(event.clientY-box.top)/box.height*draft.value!.height}}
async function revealVertex(index:number,includeAncestors=false){
  focusedVertex.value=index
  const asset=draft.value?.asset,region=selected.value
  await nextTick()
  if(!open.value||asset!==draft.value?.asset||region!==selected.value||focusedVertex.value!==index)return
  const list=vertexList.value,row=list?.querySelector<HTMLElement>(`[data-vertex-editor="${index}"]`)
  if(!list||!row)return
  if(includeAncestors)row.scrollIntoView({block:'nearest',inline:'nearest'})
  else{
    // Keep the image still while the pointer is captured for a possible drag.
    const box=list.getBoundingClientRect(),target=row.getBoundingClientRect()
    if(target.top<box.top||target.bottom>box.bottom)list.scrollTop+=target.top-box.top-(list.clientHeight-target.height)/2
  }
}
function startVertexDrag(event:PointerEvent,index:number){
  if(event.button!==0||!draft.value||!shape.value||vertices.value.length||stale.value||props.disabled||saving.value||opening.value)return
  if(invalid.value||Object.keys(attributeErrors.value).length){void revealVertex(index,true);return}
  void revealVertex(index)
  vertexDrag.value={original:clone(shape.value),candidate:clone(shape.value),index,pointer:event.pointerId,startX:event.clientX,startY:event.clientY,moved:false};pointer=null;error.value=''
  canvas.value?.setPointerCapture(event.pointerId)
}
function moveVertex(event:PointerEvent){
  const edit=vertexDrag.value
  if(!edit||edit.pointer!==event.pointerId||!draft.value)return
  if(stale.value||props.disabled||saving.value||opening.value){vertexDrag.value=null;return}
  edit.moved ||= Math.hypot(event.clientX-edit.startX,event.clientY-edit.startY)>=3
  if(!edit.moved)return
  const candidate=movedPolygonVertex(edit.original,edit.index,point(event),draft.value.width,draft.value.height)
  if(candidate)edit.candidate=candidate
}
function cancelPointer(){vertexDrag.value=null;pointer=null}
function down(event:PointerEvent){if(!draft.value||stale.value||props.disabled||mode.value==='select'||saving.value||opening.value||event.button!==0)return;event.preventDefault();const value=point(event);pointer={...value,id:event.pointerId};(event.currentTarget as SVGElement).setPointerCapture(event.pointerId)}
function up(event:PointerEvent){
  if(vertexDrag.value){
    if(event.pointerId!==vertexDrag.value.pointer||!draft.value)return
    moveVertex(event)
    const edit=vertexDrag.value
    if(edit?.moved){
      const failure=polygonError(edit.candidate.points,draft.value.width,draft.value.height)
      if(failure)error.value='Vertex move cancelled. '+failure
      else if(documentJSON(edit.candidate)!==documentJSON(edit.original)){
        const index=draft.value.shapes.findIndex(s=>s.id===edit.original.id)
        if(index>=0){checkpoint();draft.value.shapes[index]=edit.candidate;error.value=''}
      }
    }
    cancelPointer();if(edit)void revealVertex(edit.index,true);return
  }
  if(!pointer||pointer.id!==event.pointerId||!draft.value)return;
  if(stale.value||saving.value||props.disabled){pointer=null;return}
  if(mode.value==='polygon'){
    const p=point(event),v={x:Math.max(0,Math.min(draft.value.width,Math.round(p.x))),y:Math.max(0,Math.min(draft.value.height,Math.round(p.y)))};pointer=null
    const first=vertices.value[0],box=(event.currentTarget as SVGElement).getBoundingClientRect()
    if(vertices.value.length>=3&&first&&Math.hypot((p.x-first.x)/draft.value.width*box.width,(p.y-first.y)/draft.value.height*box.height)<=6){finishPolygon();return}
    if(vertices.value.length<512)vertices.value.push(v)
    return
  }
  const value=drawnShape(mode.value==='point'?'point':'rect',pointer,point(event),draft.value.width,draft.value.height);pointer=null;if(value&&draft.value.shapes.length<500){checkpoint();draft.value.shapes.push(value);selected.value=value.id}}
function finishPolygon(){
  if(!draft.value||stale.value||saving.value||props.disabled||draft.value.shapes.length>=500)return
  const value=drawnPolygon(vertices.value,draft.value.width,draft.value.height)
  if(!value){error.value=pendingError.value;return}
  checkpoint();draft.value.shapes.push(value);selected.value=value.id;vertices.value=[];error.value=''
}
function selectRegion(event:PointerEvent,id:string){if(mode.value!=='polygon'){event.stopPropagation();selected.value=id}}
function editVertex(index:number,axis:'x'|'y',event:Event){
  if(!shape.value?.points)return
  checkpoint();const input=event.target as HTMLInputElement
  // An empty field remains invalid until the user supplies a coordinate.
  shape.value.points[index]![axis]=input.value===''?null as unknown as number:Number(input.value)
  Object.assign(shape.value,polygonBounds(shape.value.points))
}
function removeVertex(index:number){if(!shape.value?.points||shape.value.points.length<=3)return;checkpoint();shape.value.points.splice(index,1);Object.assign(shape.value,polygonBounds(shape.value.points))}
function insertVertex(index:number){
  const points=shape.value?.points;if(!points||points.length>=512)return
  const a=points[index]!,b=points[(index+1)%points.length]!,p={x:Math.round((a.x+b.x)/2),y:Math.round((a.y+b.y)/2)}
  if(points.some(v=>v.x===p.x&&v.y===p.y)){error.value='This edge is too short to insert a whole-pixel vertex.';return}
  checkpoint();points.splice(index+1,0,p);Object.assign(shape.value!,polygonBounds(points))
}
watch(mode,()=>{cancelPointer();vertices.value=[];error.value=''})
watch(selected,()=>{vertexDrag.value=null;focusedVertex.value=null})
watch(()=>shape.value?.points?.length,()=>{focusedVertex.value=null})
function add(kind:'point'|'rect'){if(!draft.value||draft.value.shapes.length>=500)return;checkpoint();const value:ImageShape={id:crypto.randomUUID(),kind,label:'',x:0,y:0,classes:[],attributes:{},...(kind==='rect'?{width:1,height:1}:{})};draft.value.shapes.push(value);selected.value=value.id}
function remove(){if(!shape.value||!draft.value)return;checkpoint();draft.value.shapes=draft.value.shapes.filter(s=>s.id!==selected.value);selected.value=draft.value.shapes[0]?.id||'';attributeErrors.value={}}
function change(key:string,value:unknown){if(!shape.value)return;checkpoint();shape.value[key]=value}
function assign(id:string,checked:boolean){if(!shape.value)return;checkpoint();shape.value.classes=checked?[...(shape.value.classes||[]),id]:(shape.value.classes||[]).filter(c=>c!==id);if(!checked&&shape.value.attributes)delete shape.value.attributes[id]}
function attribute(classId:string,id:string,type:string,event:Event){
  if(!shape.value)return
  const input=event.target as HTMLInputElement,key=shape.value.id+':'+classId+':'+id;let value:unknown=input.value
  if(type==='boolean')value=input.checked
  else if(type==='number') {try{value=parseDocumentJSON(input.value);if(!annotationNumber(value))throw new Error()}catch{attributeErrors.value[key]='Enter a finite number or Int64.';return}}
  delete attributeErrors.value[key];checkpoint();const attributes=clone(shape.value.attributes||{}),values=clone(attributes[classId]||{});Object.defineProperty(values,id,{value,writable:true,enumerable:true,configurable:true});Object.defineProperty(attributes,classId,{value:values,writable:true,enumerable:true,configurable:true});shape.value.attributes=attributes
}
function exportJSON(){if(draft.value)download(new Blob([documentJSON(draft.value)],{type:'application/json'}),'image-annotations.json')}
async function apply(closeAfter=true):Promise<boolean>{
  if(!draft.value||vertexDrag.value||vertices.value.length||invalid.value||stale.value||saving.value||opening.value||!props.runtime.canApply||props.disabled||Object.keys(attributeErrors.value).length)return false
  saving.value=true;error.value=''
  const json=documentJSON(draft.value), bytes=new TextEncoder().encode(json);let binary='';for(let i=0;i<bytes.length;i+=16384)binary+=String.fromCharCode(...bytes.subarray(i,i+16384))
  try{
    if(await props.runtime.apply({board_id:props.boardId,component_id:props.component.id,operation:'annotations',extension:'json',name:'image-annotations.json',data:btoa(binary)},{revision:frozenRevision.value,version:frozenVersion.value})){
      savedSamples.set(draft.value.asset,clone(draft.value));baseline=json
      await nextTick();frozenRevision.value=props.runtime.revision;frozenVersion.value=props.runtime.version
      saving.value=false;if(closeAfter)close();return true
    }
    error.value='Annotations were not confirmed. Keep this draft or export it; check media command status.'
  }catch(cause){error.value=(cause as Error).message}finally{saving.value=false;if(!props.runtime.readable)close()}
  return false
}
async function switchSample(index:number){
  if(index<0||index>=collection.value.length||index===sampleIndex.value||vertexDrag.value||saving.value||opening.value||stale.value||vertices.value.length||invalid.value||Object.keys(attributeErrors.value).length)return
  if(dirty.value&&!await apply(false))return
  const image=collection.value[index]!
  const own=++generation
  opening.value=true;error.value=''
  try{
    const identity=await imageIdentity(image)
    if(disposed||own!==generation||!open.value||stale.value)return
    const saved=savedSamples.get(identity.asset)||annotationSample(props.component.annotations as ImageAnnotations|undefined,identity.asset)
    const classes=clone((props.component.annotation_classes??saved?.classes??[]) as AnnotationClass[])
    const value:ImageAnnotations={version:1,...identity,channel:props.component.image_id||props.component.id,shapes:clone(saved?.shapes||[]),classes}
    for(const shape of value.shapes){
      shape.classes=(shape.classes||[]).filter(id=>classes.some(c=>c.id===id))
      shape.attributes=Object.fromEntries(shape.classes.map(id=>[id,Object.fromEntries(classes.find(c=>c.id===id)!.attributes.flatMap(a=>{
        const v=shape.attributes?.[id]?.[a.id]
        return v!==undefined&&(a.type==='text'&&typeof v==='string'||a.type==='number'&&annotationNumber(v)||a.type==='boolean'&&typeof v==='boolean'||a.type==='choice'&&a.options.includes(String(v)))?[[a.id,v]]:[]
      }))]))
    }
    sampleIndex.value=index;snapshot.value=clone(image);draft.value=value;baseline=documentJSON(value)
    selected.value=value.shapes[0]?.id||'';focusedVertex.value=null;history.value=[];redo.value=[];attributeErrors.value={};vertices.value=[];pointer=null;zoom.value=1
  }catch(cause){error.value=(cause as Error).message}finally{opening.value=false}
}
watch(()=>props.runtime.readable,v=>{if(!v&&!saving.value)close()})
onBeforeUnmount(()=>{disposed=true;generation++;canvasObserver?.disconnect();emit('dirty',false)})
</script>
<template>
  <div class="image-annotator-launch"><button :disabled="disabled || !image || opening" @click="show">{{ opening ? 'Opening image…' : 'Annotate image…' }}</button><p v-if="error && !open" class="source-error" role="status">{{ error }}</p></div>
  <dialog ref="dialog" class="notebook-dialog image-annotation-dialog" aria-label="Image annotations" @cancel.prevent="close">
    <template v-if="draft && snapshot"><header><h2>Image annotations</h2><button :disabled="saving" aria-label="Close image annotations" @click="close">Discard &amp; close</button></header><p>{{ snapshot.name }} · {{ draft.width }} × {{ draft.height }} source pixels</p><p v-if="stale" class="source-error" role="status">The source or accepted inputs changed. This draft keeps its original image. Export or discard it, then reopen before Apply.</p>
      <div v-if="collection.length>1" class="annotation-toolbar"><button :disabled="sampleIndex===0||!!vertexDrag||saving||opening||stale||!!invalid||vertices.length>0||Object.keys(attributeErrors).length>0" @click="switchSample(sampleIndex-1)">Previous sample</button><label>Sample<select :value="sampleIndex" aria-label="Annotation sample" :disabled="!!vertexDrag||saving||opening||stale||!!invalid||vertices.length>0||Object.keys(attributeErrors).length>0" @change="switchSample(Number(($event.target as HTMLSelectElement).value))"><option v-for="(item,index) in collection" :key="index" :value="index">{{ index+1 }} / {{ collection.length }} · {{ item.name }}</option></select></label><button :disabled="sampleIndex+1===collection.length||!!vertexDrag||saving||opening||stale||!!invalid||vertices.length>0||Object.keys(attributeErrors).length>0" @click="switchSample(sampleIndex+1)">Next sample</button><span>Switching saves valid edits. Discard affects the current draft.</span></div>
      <div class="annotation-toolbar" :inert="opening || !!vertexDrag"><label>Tool<select v-model="mode" aria-label="Annotation tool"><option value="select">Select</option><option value="point">Point</option><option value="rect">Rectangle</option><option value="polygon">Polygon · segmentation</option></select></label><button :disabled="saving || stale || draft.shapes.length>=500" @click="add('point')">Add point</button><button :disabled="saving || stale || draft.shapes.length>=500" @click="add('rect')">Add rectangle</button><button v-if="mode==='polygon'" :disabled="saving || stale || !!pendingError || draft.shapes.length>=500" @click="finishPolygon">Finish polygon</button><button v-if="vertices.length" :disabled="saving" @click="vertices=[]">Cancel polygon</button><button :disabled="(!history.length && !vertices.length) || saving" @click="undo">Undo</button><button :disabled="!redo.length || saving || vertices.length>0" @click="redoEdit">Redo</button><button :disabled="zoom<=.25" @click="zoom=Math.max(.25,zoom/2)">Zoom out</button><button :disabled="zoom>=16" @click="zoom=Math.min(16,zoom*2)">Zoom in</button><button @click="zoom=1">Fit</button></div>
      <p v-if="shape?.kind==='polygon' && !vertices.length" class="source-note">Drag vertex handles to reshape the segment. Vertices snap to source-pixel boundaries.</p><p v-if="mode==='polygon'" class="source-note">Click to place vertices. Click the first vertex or Finish polygon to close the contour. {{ vertices.length }} / 512 vertices.</p><p v-if="vertices.length>=3 && pendingError" class="source-error" role="status">{{ pendingError }}</p>
      <div class="annotation-layout" :inert="opening"><div class="annotation-scroll"><svg ref="canvas" :viewBox="`0 0 ${draft.width} ${draft.height}`" :style="{width:zoom*100+'%'}" role="img" aria-label="Annotation canvas" @pointerdown="down" @pointermove="moveVertex" @pointerup="up" @pointercancel="cancelPointer" @lostpointercapture="cancelPointer"><image :href="'data:image/'+(snapshot.extension==='png'?'png':'jpeg')+';base64,'+snapshot.data" :width="draft.width" :height="draft.height" /><g v-for="region in drawnShapes" :key="region.id" :class="{selected:region.id===selected}" @pointerdown="selectRegion($event,region.id)"><rect v-if="region.kind==='rect'" :x="region.x" :y="region.y" :width="region.width" :height="region.height" vector-effect="non-scaling-stroke" /><polygon v-else-if="region.kind==='polygon'" :points="region.points?.map(p=>`${p.x},${p.y}`).join(' ')" vector-effect="non-scaling-stroke" /><circle v-else :cx="region.x+.5" :cy="region.y+.5" :r="Math.max(.3,Math.min(draft.width,draft.height)/100)" vector-effect="non-scaling-stroke" /></g><g v-if="shape?.kind==='polygon' && !vertices.length" class="vertex-handles" :class="{ dragging: vertexDrag }"><circle v-for="(vertex,index) in shape.points" :key="shape.id+'-handle-'+index" :cx="vertex.x" :cy="vertex.y" :r="handleRadius" :data-vertex="index" :class="{focused:focusedVertex===index}" :aria-current="focusedVertex===index?'true':undefined" :aria-label="'Drag vertex '+(index+1)" vector-effect="non-scaling-stroke" @pointerdown.stop.prevent="startVertexDrag($event,index)" /></g><g v-if="vertices.length" class="polygon-preview" pointer-events="none"><polyline :points="vertices.map(p=>`${p.x},${p.y}`).join(' ')" fill="none" vector-effect="non-scaling-stroke" /><circle v-for="(vertex,index) in vertices" :key="index" :cx="vertex.x" :cy="vertex.y" :r="Math.max(.3,Math.min(draft.width,draft.height)/100)" vector-effect="non-scaling-stroke" /></g></svg></div>
        <fieldset class="annotation-inspector" :disabled="saving || stale || !!vertexDrag"><legend>Regions · {{ draft.shapes.length }} / 500</legend><label>Selected region<select v-model="selected" aria-label="Selected region"><option value="">Choose…</option><option v-for="(region,index) in draft.shapes" :key="region.id" :value="region.id">{{ index+1 }} · {{ region.label || region.kind }}</option></select></label>
          <template v-if="shape"><label>Label<input :value="shape.label" aria-label="Region label" maxlength="128" @input="change('label',($event.target as HTMLInputElement).value)"></label><div v-if="shape.kind!=='polygon'" class="annotation-coordinates"><label v-for="key in shape.kind==='rect'?['x','y','width','height']:['x','y']" :key="key">{{ key }}<input type="number" step="1" :value="shape[key]" :aria-label="'Region '+key" @input="change(key,($event.target as HTMLInputElement).value===''?null:Number(($event.target as HTMLInputElement).value))"></label></div>
            <div v-if="shape.kind==='polygon'" ref="vertexList" class="annotation-vertices"><div v-for="(vertex,index) in shape.points" :key="shape.id+':'+index" :data-vertex-editor="index" :class="{focused:focusedVertex===index}" :aria-current="focusedVertex===index?'true':undefined"><span>Vertex {{ index+1 }}</span><div class="annotation-coordinates"><label v-for="axis in (['x','y'] as const)" :key="axis">{{ axis }}<input type="number" step="1" min="0" :max="axis==='x'?draft.width:draft.height" :value="vertex[axis]" :aria-label="'Vertex '+(index+1)+' '+axis" @input="editVertex(index,axis,$event)"></label></div><button :disabled="(shape.points?.length || 0)>=512" :aria-label="'Insert after vertex '+(index+1)" @click="insertVertex(index)">Insert after</button><button :disabled="(shape.points?.length || 0)<=3" :aria-label="'Delete vertex '+(index+1)" @click="removeVertex(index)">Delete vertex</button></div></div>
            <div v-for="definition in draft.classes || []" :key="definition.id" class="annotation-region-class"><label><input type="checkbox" :checked="shape.classes?.includes(definition.id)" :aria-label="'Assign '+definition.title" @change="assign(definition.id,($event.target as HTMLInputElement).checked)">{{ definition.title }}</label><template v-if="shape.classes?.includes(definition.id)"><label v-for="a in definition.attributes" :key="a.id">{{ a.title }}<input v-if="a.type==='boolean'" type="checkbox" :aria-label="a.title" :checked="shape.attributes?.[definition.id]?.[a.id]===true" @change="attribute(definition.id,a.id,a.type,$event)"><select v-else-if="a.type==='choice'" :aria-label="a.title" :value="shape.attributes?.[definition.id]?.[a.id] ?? ''" @change="attribute(definition.id,a.id,a.type,$event)"><option value="" disabled>Choose…</option><option v-for="option in a.options" :key="option" :value="option">{{ option }}</option></select><input v-else :aria-label="a.title" :inputmode="a.type==='number'?'decimal':undefined" :value="a.type==='number'&&shape.attributes?.[definition.id]?.[a.id]!==undefined?documentJSON(shape.attributes[definition.id]![a.id]):shape.attributes?.[definition.id]?.[a.id]??''" @input="attribute(definition.id,a.id,a.type,$event)"></label></template></div><button @click="remove">Delete region</button>
          </template><p v-else class="source-note">Draw on the image or add a region, then edit exact source-pixel coordinates.</p>
        </fieldset></div>
      <p v-if="invalid" class="source-error" role="status">{{ invalid }}</p><p v-for="(message,key) in attributeErrors" :key="key" class="source-error">{{ message }}</p><p v-if="error" class="source-error" role="status">{{ error }}</p><footer class="dialog-actions"><button :disabled="!!vertexDrag || vertices.length>0" @click="exportJSON">Export JSON…</button><button :disabled="saving" @click="close">Discard</button><button class="primary" :disabled="!!vertexDrag || saving || stale || vertices.length>0 || !!invalid || Object.keys(attributeErrors).length>0 || disabled || !runtime.canApply" @click="apply(true)">{{ saving?'Applying…':'Apply annotations' }}</button></footer>
    </template>
  </dialog>
</template>
