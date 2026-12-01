const $ = (id) => document.getElementById(id);
const NS = "http://www.w3.org/2000/svg";
const state = {model:null,pending:false,selection:new Set(),networkVariant:"result",playing:false,variant:"result",engine:"browser",anchor:0,tidalCycle:0,tidalAt:0,synced:false,generation:0,nextRound:0};
let context=null,master=null,audioTimer=null,requestTimer=null,resizeTimer=null,polling=false;
const oscillators=new Set();
let sampleMarks=[],noteMarks=[],networkMarks=[],rollCursor=null,rollScale=null;
function message(text,error=false) {
  $("message").textContent=text;$("message").classList.toggle("error",error);
  $("message").setAttribute("role",error?"alert":"status");
}
async function api(path,body) {
  const response=await fetch(path,body ? {method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)} : {cache:"no-store"});
  const result=await response.json();
  if(!response.ok) throw new Error(result.error || "The mathematical music server could not complete that request.");
  return result;
}
function svg(tag,attrs={},text) {
  const element=document.createElementNS(NS,tag);
  Object.entries(attrs).forEach(([key,value])=>element.setAttribute(key,String(value)));
  if(text!==undefined)element.textContent=text;
  return element;
}
function canvas(id,height) {
  const container=$(id),width=Math.max(180,container.clientWidth);
  const element=svg("svg",{width:"100%",height,viewBox:"0 0 "+width+" "+height,role:"group"});
  container.replaceChildren(element);
  return {element,width,height};
}
function line(parent,x1,y1,x2,y2,className="grid-line") {
  parent.append(svg("line",{x1,y1,x2,y2,class:className}));
}
function pitchName(pitch) {
  return ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"][((pitch%12)+12)%12]+(Math.floor(pitch/12)-1);
}
function fmt(value) {
  if(Number.isInteger(value))return String(value);
  for(const d of [2,4,8,16,32,64])if(Math.abs(Math.round(value*d)/d-value)<0.00001)return Math.round(value*d)+"/"+d;
  return value.toFixed(2);
}
function selectable(element,label,onSelect) {
  element.setAttribute("role","button");element.setAttribute("tabindex","0");element.setAttribute("aria-label",label);
  element.addEventListener("click",onSelect);
  element.addEventListener("keydown",event=>{
    if(event.key==="Enter" || event.key===" "){event.preventDefault();onSelect();}
  });
}
function configFromUI() {
  return {source:$("source").value,samples:Number($("samples").value),turns:Number($("turns").value),
    transpose:Number($("transpose").value),reverse:$("reverse").checked,
    stretch:Number($("stretch").value),harmony:Number($("harmony").value)};
}
function hydrate(config) {
  $("source").value=config.source;$("samples").value=config.samples;$("turns").value=config.turns;
  $("transpose").value=config.transpose;$("reverse").checked=config.reverse;
  $("stretch").value=config.stretch;$("harmony").value=config.harmony;
  controlLabels();
}
function controlLabels() {
  const shift=Number($("transpose").value);
  $("transpose-value").textContent=(shift>0?"+":"")+shift+" semitones";
  $("turns-value").textContent=$("source").value==="recurrence" ? "discrete steps" : $("turns").value;
  $("turns").disabled=$("source").value==="recurrence";
}
function controls() {
  const disabled=state.pending || !state.model;
  $("play-original").disabled=disabled;$("play-result").disabled=disabled;
  $("stop").disabled=!state.playing;
  $("play-original").setAttribute("aria-pressed",String(state.playing&&state.variant==="original"));
  $("play-result").setAttribute("aria-pressed",String(state.playing&&state.variant==="result"));
}
function chooseSources(indices) {
  state.selection=new Set(indices);
  if(!state.selection.size) {
    $("trace-detail").textContent="Select a sample, note, or network pitch to trace the same material across the three views.";
    return;
  }
  const samples=state.model.samples.filter(sample=>state.selection.has(sample.index));
  const first=samples[0];
  if(!first)return;
  const outputs=state.model.result.notes.filter(note=>note.sourceIndex===first.index);
  $("trace-detail").textContent="Sample "+(first.index+1)+" at t="+fmt(first.t)+": f(t)="+first.value.toFixed(3)+
    " → original "+first.name+" (MIDI "+first.pitch+"). Result: "+
    outputs.map(note=>note.name+" at "+fmt(note.start)+" cycles").join(" + ")+
    (state.selection.size>1 ? ". "+state.selection.size+" source samples share this network pitch." : ".");
}
function renderCurve() {
  const {element,width,height}=canvas("curve",$("curve").clientHeight || 180);
  element.setAttribute("aria-label","Mathematical function with "+state.model.samples.length+" sampled values mapped to musical notes.");
  const pad={l:32,r:13,t:15,b:29},w=width-pad.l-pad.r,h=height-pad.t-pad.b;
  const x=t=>pad.l+t*w,y=value=>pad.t+(1-value)*h/2;
  [-1,0,1].forEach(value=>{line(element,pad.l,y(value),width-pad.r,y(value));element.append(svg("text",{x:pad.l-7,y:y(value)+3,"text-anchor":"end",class:"axis-text"},value));});
  [0,0.5,1].forEach(t=>element.append(svg("text",{x:x(t),y:height-11,"text-anchor":t===0?"start":t===1?"end":"middle",class:"axis-text"},t)));
  element.append(svg("text",{x:width/2,y:height-1,"text-anchor":"middle",class:"axis-title"},"t · one cycle"));
  const points=state.model.points;
  element.append(svg("path",{d:points.map((point,index)=>(index?"L":"M")+x(point.t)+" "+y(point.value)).join(" "),class:"source-line"}));
  sampleMarks=[];
  state.model.samples.forEach((sample,index)=>{
    const point=svg("circle",{cx:x(sample.t),cy:y(sample.value),r:4.1,class:"sample-dot","data-source-index":sample.index});
    const description="Sample "+(index+1)+", value "+sample.value.toFixed(3)+", note "+sample.name;
    point.append(svg("title",{},description));
    selectable(point,description,()=>chooseSources([sample.index]));
    element.append(point);sampleMarks.push({element:point,index:sample.index});
    if(index%Math.max(1,Math.ceil(state.model.samples.length/8))===0) {
      const offset=sample.value>0.65?14:-8;
      element.append(svg("text",{x:x(sample.t),y:y(sample.value)+offset,"text-anchor":index===0?"start":"middle",class:"sample-label"},sample.name));
    }
  });
}
function renderPiano() {
  const all=[...state.model.original.notes,...state.model.result.notes];
  const low=Math.min(...all.map(note=>note.pitch))-2,high=Math.max(...all.map(note=>note.pitch))+2;
  const row=13,height=Math.max(290,(high-low+1)*row+48);
  const {element,width}=canvas("piano",height);
  element.setAttribute("aria-label","Piano roll: time in cycles on the horizontal axis and pitch on the vertical axis. Original notes are gray; transformed notes are green.");
  const pad={l:41,r:11,t:15,b:32},w=width-pad.l-pad.r,h=height-pad.t-pad.b;
  const span=Math.max(state.model.original.span,state.model.result.span);
  const x=time=>pad.l+time/span*w,y=pitch=>pad.t+(high-pitch)/(high-low+1)*h;
  const noteHeight=h/(high-low+1);
  for(let pitch=low;pitch<=high;pitch++) {
    const black=[1,3,6,8,10].includes(((pitch%12)+12)%12);
    element.append(svg("rect",{x:pad.l,y:y(pitch),width:w,height:noteHeight,fill:black?"#141e24":"#1e2a31"}));
    if(!black)element.append(svg("text",{x:pad.l-7,y:y(pitch)+noteHeight*0.7,"text-anchor":"end",class:"axis-text"},pitchName(pitch)));
    line(element,pad.l,y(pitch)+noteHeight,width-pad.r,y(pitch)+noteHeight);
  }
  [0,0.25,0.5,0.75,1].forEach(fraction=>{
    const time=fraction*span;
    line(element,x(time),pad.t,x(time),height-pad.b);
    element.append(svg("text",{x:x(time),y:height-16,"text-anchor":fraction===0?"start":fraction===1?"end":"middle",class:"axis-text"},fmt(time)));
  });
  element.append(svg("text",{x:width/2,y:height-2,"text-anchor":"middle",class:"axis-title"},"Time · cycles (1 cycle = 2 seconds)"));
  noteMarks=[];
  for(const variant of ["original","result"]) {
    if(variant==="original"&&!$("show-original").checked)continue;
    for(const note of state.model[variant].notes) {
      const rectWidth=Math.max(2,note.duration/span*w-2),rectY=y(note.pitch)+1;
      const rect=svg("rect",{x:x(note.start)+1,y:rectY,width:rectWidth,height:Math.max(5,noteHeight-2),rx:2,
        class:"note-rect "+variant+(note.voice===1?" harmony":""),"data-source-index":note.sourceIndex,"data-pitch":note.pitch});
      const label=variant+" "+note.name+", "+fmt(note.start)+" cycles, source sample "+(note.sourceIndex+1);
      rect.append(svg("title",{},label));
      selectable(rect,label,()=>chooseSources([note.sourceIndex]));
      element.append(rect);noteMarks.push({element:rect,note,variant});
      if(rectWidth>24)element.append(svg("text",{x:x(note.start)+5,y:rectY+noteHeight*0.68,class:"note-text"+(variant==="original"?" original-note-text":"")},note.name));
    }
  }
  rollCursor=svg("line",{x1:pad.l,y1:pad.t,x2:pad.l,y2:height-pad.b,class:"playhead",visibility:"hidden"});
  element.append(rollCursor);rollScale={x,span};
}
function renderNetwork() {
  const variant=state.networkVariant,network=state.model[variant].network;
  $("network-original").setAttribute("aria-pressed",String(variant==="original"));
  $("network-result").setAttribute("aria-pressed",String(variant==="result"));
  $("network-summary").textContent=network.nodes.length+" pitches · "+network.edges.length+" connections. ";
  const {element,width,height}=canvas("network",$("network").clientHeight || 260);
  element.setAttribute("aria-label",variant+" note transition network. Nodes are pitches and arrows connect consecutive notes.");
  const cx=width/2,cy=height/2,radius=Math.max(42,Math.min(width,height)/2-39),r=Math.min(18,Math.max(12,(2*Math.PI*radius/Math.max(1,network.nodes.length)-8)/2));
  const positions=new Map();
  network.nodes.forEach((node,index)=>{
    const angle=-Math.PI/2+index/network.nodes.length*Math.PI*2;
    positions.set(node.pitch,{x:cx+radius*Math.cos(angle),y:cy+radius*Math.sin(angle)});
  });
  const defs=svg("defs"),marker=svg("marker",{id:"note-arrow",viewBox:"0 0 8 8",refX:7,refY:4,markerWidth:5,markerHeight:5,orient:"auto"});
  marker.append(svg("path",{d:"M0 0 L8 4 L0 8 z",fill:"#789b9d"}));defs.append(marker);element.append(defs);
  for(const edge of network.edges) {
    const from=positions.get(edge.from),to=positions.get(edge.to);
    let path,tx,ty;
    if(edge.from===edge.to) {
      path="M "+(from.x-10)+" "+(from.y-r+3)+" C "+(from.x-42)+" "+(from.y-44)+", "+(from.x+42)+" "+(from.y-44)+", "+(from.x+10)+" "+(from.y-r+3);
      tx=from.x;ty=from.y-35;
    } else {
      const dx=to.x-from.x,dy=to.y-from.y,d=Math.hypot(dx,dy);
      const sx=from.x+dx/d*(r+2),sy=from.y+dy/d*(r+2),ex=to.x-dx/d*(r+5),ey=to.y-dy/d*(r+5);
      tx=(sx+ex)/2-dy/d*22;ty=(sy+ey)/2+dx/d*22;
      path="M "+sx+" "+sy+" Q "+tx+" "+ty+" "+ex+" "+ey;
    }
    element.append(svg("path",{d:path,class:"network-edge","marker-end":"url(#note-arrow)","stroke-width":1+Math.log2(edge.count+1)*0.5}));
    if(edge.count>1)element.append(svg("text",{x:tx,y:ty-3,"text-anchor":"middle",class:"edge-count"},edge.count+"×"));
  }
  networkMarks=[];
  for(const node of network.nodes) {
    const position=positions.get(node.pitch),group=svg("g",{class:"network-node","data-pitch":node.pitch});
    group.append(svg("circle",{cx:position.x,cy:position.y,r}));
    group.append(svg("text",{x:position.x,y:position.y+4,"text-anchor":"middle"},node.name));
    const indices=state.model[variant].notes.filter(note=>note.pitch===node.pitch).map(note=>note.sourceIndex);
    selectable(group,node.name+", "+node.count+" notes in the "+variant+" phrase",()=>chooseSources(indices));
    element.append(group);networkMarks.push({element:group,pitch:node.pitch,indices});
  }
}
function render() {
  if(!state.model)return;
  $("formula").textContent=state.model.formula;
  $("note-summary").textContent=state.model.original.notes.length+" notes → "+state.model.result.notes.length+" notes";
  $("duration-summary").textContent=(state.model.original.span*2).toFixed(2)+" s → "+(state.model.result.span*2).toFixed(2)+" s";
  $("functional-code").textContent=state.model.code;
  renderCurve();renderPiano();renderNetwork();controls();
}
async function refresh() {
  await stop();
  const generation=++state.generation;state.pending=true;controls();controlLabels();
  try {
    const model=await api("/api/model",{config:configFromUI()});
    if(generation!==state.generation)return;
    state.model=model;state.selection=new Set();render();chooseSources([]);message("");
  } catch(error) {message(error.message,true);}
  finally {if(generation===state.generation){state.pending=false;controls();}}
}
function requestRefresh() {
  controlLabels();state.pending=true;controls();if(state.playing)stop();clearTimeout(requestTimer);requestTimer=setTimeout(refresh,140);
}
function audioContext() {
  if(!context) {
    const Constructor=window.AudioContext || window.webkitAudioContext;
    if(!Constructor)throw new Error("This browser does not expose audio synthesis. Try Chrome or choose Tidal / SuperDirt.");
    context=new Constructor();master=context.createGain();master.gain.value=0.6;master.connect(context.destination);
  }
  return context;
}
function schedulePhrase(start,variant) {
  const phrase=state.model[variant],voices=state.model.config.harmony&&variant==="result"?2:1;
  for(const note of phrase.notes) {
    const osc=context.createOscillator(),gain=context.createGain();
    const at=start+note.start*2,duration=Math.max(0.04,note.duration*2*0.83);
    osc.type="triangle";osc.frequency.setValueAtTime(440*Math.pow(2,(note.pitch-69)/12),at);
    gain.gain.setValueAtTime(0.0001,at);gain.gain.exponentialRampToValueAtTime(0.09/Math.sqrt(voices),at+0.009);
    gain.gain.exponentialRampToValueAtTime(0.0001,at+duration);
    osc.connect(gain);gain.connect(master);osc.start(at);osc.stop(at+duration+0.02);
    oscillators.add(osc);osc.onended=()=>{oscillators.delete(osc);osc.disconnect();gain.disconnect();};
  }
}
function cycleNow() {
  if(!state.playing)return 0;
  if(state.engine==="browser")return Math.max(0,(context.currentTime-state.anchor)/2);
  return state.synced?Math.max(0,state.tidalCycle+(performance.now()-state.tidalAt)/1000*0.5):0;
}
async function stop() {
  const wasTidal=state.playing&&state.engine==="tidal";
  state.generation++;state.playing=false;state.synced=false;
  clearInterval(audioTimer);audioTimer=null;
  oscillators.forEach(osc=>{try{osc.stop();}catch{} });oscillators.clear();
  $("playing-label").textContent="Ready";controls();message("");
  if(wasTidal) {
    try {await api("/api/transport",{action:"stop"});}catch(error){message(error.message,true);}
  }
}
async function play(variant) {
  try {
    if(state.pending||!state.model)return;
    const engine=$("engine").value;
    if(engine==="browser"){audioContext();await context.resume();}
    await stop();
    state.variant=variant;state.engine=engine;state.networkVariant=variant;
    state.playing=true;state.synced=false;const generation=++state.generation;renderNetwork();controls();
    if(engine==="browser") {
      state.anchor=context.currentTime+0.06;state.nextRound=state.anchor+state.model[variant].span*2;
      schedulePhrase(state.anchor,variant);
      audioTimer=setInterval(()=>{
        if(!state.playing)return;
        const span=state.model[state.variant].span,elapsed=cycleNow();
        if(!$("loop").checked && elapsed>=span){stop();return;}
        if($("loop").checked&&state.nextRound<context.currentTime+0.15) {
          schedulePhrase(state.nextRound,state.variant);state.nextRound+=span*2;
        }
      },60);
      message("Playing the "+variant+" notes shown in musical space.");
    } else {
      message("Connecting the "+variant+" phrase to SuperDirt…");
      const result=await api("/api/transport",{action:"play",variant,config:state.model.config,host:$("host").value.trim(),port:Number($("port").value)});
      if(generation===state.generation)applyClock(result);
    }
  } catch(error) {await stop();message(error.message,true);}
}
function applyClock(status) {
  if(!state.playing||state.engine!=="tidal")return;
  if(status.cycle!==null) {
    state.tidalCycle=status.cycle+(status.clockAge||0)*0.5;state.tidalAt=performance.now();state.synced=true;
  }
  if(status.connected)message("SuperDirt connected. Playing the same Haskell-generated notes through Tidal.");
}
async function poll() {
  if(polling||!state.playing||state.engine!=="tidal")return;
  polling=true;
  try {
    const status=await api("/api/status");
    if(!state.playing||state.engine!=="tidal")return;
    if(!status.playing)throw new Error("The Tidal player stopped. Check output/math-player.log.");
    applyClock(status);
    if(!$("loop").checked&&cycleNow()>=state.model[state.variant].span)await stop();
  } catch(error){await stop();message(error.message,true);}
  finally{polling=false;}
}
function frame() {
  let active=[],time=0;
  if(state.playing&&state.model) {
    const phrase=state.model[state.variant],cycle=cycleNow();
    time=$("loop").checked ? cycle%phrase.span : Math.min(cycle,phrase.span);
    active=phrase.notes.filter(note=>time>=note.start&&time<note.start+note.duration);
    $("playing-label").textContent=(state.variant==="original"?"Original":"Result")+" · "+time.toFixed(2)+" / "+fmt(phrase.span)+" cycle";
  }
  const indices=new Set(active.map(note=>note.sourceIndex)),pitches=new Set(active.map(note=>note.pitch));
  sampleMarks.forEach(mark=>{mark.element.classList.toggle("selected",state.selection.has(mark.index));mark.element.classList.toggle("active",indices.has(mark.index));});
  noteMarks.forEach(mark=>{
    mark.element.classList.toggle("selected",state.selection.has(mark.note.sourceIndex));
    mark.element.classList.toggle("active",state.playing&&mark.variant===state.variant&&active.includes(mark.note));
  });
  networkMarks.forEach(mark=>{
    mark.element.classList.toggle("selected",mark.indices.some(index=>state.selection.has(index)));
    mark.element.classList.toggle("active",state.playing&&state.networkVariant===state.variant&&pitches.has(mark.pitch));
  });
  if(rollCursor&&rollScale) {
    rollCursor.setAttribute("visibility",state.playing?"visible":"hidden");
    rollCursor.setAttribute("x1",rollScale.x(time));rollCursor.setAttribute("x2",rollScale.x(time));
  }
  requestAnimationFrame(frame);
}
["source","samples","turns","transpose","reverse","stretch","harmony"].forEach(id=>{
  $(id).addEventListener(id==="transpose"||id==="turns"?"input":"change",requestRefresh);
});
$("show-original").addEventListener("change",()=>{if(state.model)renderPiano();});
$("network-original").addEventListener("click",()=>{state.networkVariant="original";renderNetwork();});
$("network-result").addEventListener("click",()=>{state.networkVariant="result";renderNetwork();});
$("play-original").addEventListener("click",()=>play("original"));
$("play-result").addEventListener("click",()=>play("result"));
$("stop").addEventListener("click",stop);
$("engine").addEventListener("change",async()=>{
  await stop();const tidal=$("engine").value==="tidal";$("tidal-settings").hidden=!tidal;$("loop").disabled=tidal;if(tidal)$("loop").checked=true;
  $("engine-help").textContent=tidal?"Tidal repeats until Stop. Use the updated Windows backend for pitched notes.":"Audio plays directly in this browser. No SuperCollider setup needed.";
  message("");
});
window.addEventListener("resize",()=>{clearTimeout(resizeTimer);resizeTimer=setTimeout(render,120);});
window.addEventListener("pagehide",()=>{
  oscillators.forEach(osc=>{try{osc.stop();}catch{}});
  if(state.playing&&state.engine==="tidal")navigator.sendBeacon("/api/transport",new Blob([JSON.stringify({action:"stop"})],{type:"application/json"}));
});
async function init() {
  try {
    const [model,status]=await Promise.all([api("/api/model"),api("/api/status")]);
    state.model=model;hydrate(model.config);$("host").value=status.host;$("port").value=status.port;
    render();message("");
  }catch(error){message("Could not load the mathematical experiment. "+error.message,true);}
}
await init();requestAnimationFrame(frame);setInterval(poll,350);
