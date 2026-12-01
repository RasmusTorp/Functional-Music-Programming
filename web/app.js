const $ = (id) => document.getElementById(id);
const colors = {source:"#91c7ed",faster:"#e8be77",reverse:"#c2a4eb",layer:"#e69caf",output:"#a2e8d3"};
const symbols = {source:"♪",faster:"×",reverse:"↶",layer:"⋈",output:"↗"};
const shortTitles = ["The original rhythm","Double the rhythm","One source, two paths","Compose transformations","Build through recursion","Two functions calling"];
const state = {data:null,demo:null,selected:"output",running:false,audio:false,anchorCycle:0,anchorTime:performance.now(),generation:0,synced:false};
let nodeElements = new Map();
let edgeElements = [];
let timelineHeads = [];
let transportQueue = Promise.resolve();
let polling = false;

function message(text, error=false) {
  $("message").textContent = text;
  $("message").classList.toggle("error",error);
}
async function api(path, body) {
  const response = await fetch(path,body ? {method:"POST",headers:{"Content-Type":"application/json"},body:JSON.stringify(body)} : {cache:"no-store"});
  if (!response.ok) {
    let detail;
    try { detail = (await response.json()).error; } catch { detail = response.statusText; }
    throw new Error(detail || "The local music server could not complete that request.");
  }
  return response.json();
}
function transport(body) {
  const result = transportQueue.then(() => api("/api/transport",body));
  transportQueue = result.catch(() => {});
  return result;
}
function elem(tag, className, text) {
  const result=document.createElement(tag);
  if(className) result.className=className;
  if(text!==undefined) result.textContent=text;
  return result;
}
function svgElem(tag, attributes) {
  const result=document.createElementNS("http://www.w3.org/2000/svg",tag);
  for(const [key,value] of Object.entries(attributes)) result.setAttribute(key,String(value));
  return result;
}
function fraction(value) {
  for(const denominator of [1,2,3,4,6,8,12,16,24,32,48,64]) {
    const numerator=Math.round(value*denominator);
    if(Math.abs(numerator/denominator-value)<0.00001) return denominator===1 ? String(numerator) : numerator+"/"+denominator;
  }
  return value.toFixed(3);
}
function cycleNow() {
  return state.anchorCycle+(state.running ? (performance.now()-state.anchorTime)/1000*0.5 : 0);
}
function updateTransport() {
  $("play-label").textContent=state.running ? (state.audio ? "Stop playback" : "Pause preview") : (state.audio ? "Play with SuperDirt" : "Start preview");
  $("play-icon").textContent=state.running ? "Ⅱ" : "▶";
  $("play").setAttribute("aria-label",$("play-label").textContent);
  $("mode").textContent=state.audio ? (state.running ? (state.synced ? "Tidal clock" : "Connecting") : "Audio enabled") : "Visual preview";
  document.body.classList.toggle("running",state.running);
}
function renderSidebar() {
  const nav=$("demo-list");
  nav.replaceChildren();
  for(const demo of state.data.demos) {
    const button=elem("button","demo-button");
    button.type="button";
    button.dataset.demo=demo.id;
    button.setAttribute("aria-current",String(demo.id===state.demo.id));
    const text=elem("span",null,shortTitles[Number(demo.id)-1]);
    text.append(elem("span","demo-subtitle",demo.concept));
    button.append(elem("span","demo-number",demo.id.padStart(2,"0")),text);
    button.addEventListener("click",()=>selectDemo(demo.id));
    nav.append(button);
  }
}
function selectDemo(id) {
  const demo=state.data.demos.find(item=>item.id===id);
  if(!demo) return;
  state.demo=demo;
  state.selected="output";
  state.anchorCycle=0;
  state.anchorTime=performance.now();
  state.synced=false;
  $("concept").textContent=demo.concept.toUpperCase();
  $("demo-title").textContent=demo.title;
  $("description").textContent=demo.description;
  $("definition").textContent=demo.code;
  $("graph-note").textContent=Number(id)>=5
    ? "Bounded recursion is expanded before playback. This graph has no feedback cycles. Equal expressions share nodes."
    : "Equal expressions share a node. Animation shows musical event activity, not Haskell evaluation.";
  renderSidebar();
  renderGraph();
  renderTimeline();
  inspect("output");
  updateTransport();
  if(state.running && state.audio) startAudio().catch(showError);
}
function renderGraph() {
  if(!state.demo) return;
  const graph=state.demo.graph;
  const viewport=$("graph-viewport"), canvas=$("graph-canvas");
  canvas.replaceChildren();
  nodeElements=new Map(); edgeElements=[];
  const levels=new Map(), positions=new Map();
  const incoming=new Map(graph.nodes.map(node=>[node.id,graph.edges.filter(edge=>edge.to===node.id)]));
  for(const node of graph.nodes) {
    const parents=incoming.get(node.id);
    levels.set(node.id,parents.length ? 1+Math.max(...parents.map(edge=>levels.get(edge.from) || 0)) : 0);
  }
  const columns=Math.max(...levels.values())+1;
  const width=56+(columns-1)*208+164;
  const scale=Math.max(0.78,Math.min(1,(viewport.clientWidth-24)/width));
  const available=Math.max(viewport.clientWidth,width*scale+24);
  canvas.style.width=available+"px";
  canvas.style.height="300px";
  const stage=elem("div","graph-stage");
  Object.assign(stage.style,{position:"absolute",width:width+"px",height:"300px",left:Math.max(12,(available-width*scale)/2)+"px",top:(300-300*scale)/2+"px",transform:"scale("+scale+")",transformOrigin:"top left"});
  const svg=svgElem("svg",{width,height:300,"aria-hidden":"true"});
  const defs=svgElem("defs",{});
  const marker=svgElem("marker",{id:"arrowhead",viewBox:"0 0 8 8",refX:7,refY:4,markerWidth:6,markerHeight:6,orient:"auto-start-reverse"});
  marker.append(svgElem("path",{d:"M 0 0 L 8 4 L 0 8 z",fill:"#718897"}));
  defs.append(marker);svg.append(defs);stage.append(svg);
  const sources=graph.nodes.filter(node=>!incoming.get(node.id).length);
  for(const node of graph.nodes) {
    const parents=incoming.get(node.id);
    let center=150;
    if(!parents.length && sources.length>1) center=80+sources.findIndex(source=>source.id===node.id)*(140/Math.max(1,sources.length-1));
    if(parents.length) center=parents.reduce((sum,edge)=>sum+positions.get(edge.from).center,0)/parents.length;
    positions.set(node.id,{x:28+levels.get(node.id)*208,y:center-43.5,center});
  }
  for(const edge of graph.edges) {
    const from=positions.get(edge.from),to=positions.get(edge.to);
    const sx=from.x+169,ex=to.x-9,cy=from.center,ey=to.center;
    const long=levels.get(edge.to)-levels.get(edge.from)>1;
    const duplicates=graph.edges.filter(other=>other.from===edge.from && other.to===edge.to);
    const index=duplicates.findIndex(other=>other.id===edge.id);
    const bend=long ? -115 : (duplicates.length>1 ? (index===0?-45:45):0);
    const path=svgElem("path",{d:"M "+sx+" "+cy+" C "+(sx+50)+" "+(cy+bend)+", "+(ex-50)+" "+(ey+bend)+", "+ex+" "+ey,class:"edge","marker-end":"url(#arrowhead)"});
    svg.append(path);edgeElements.push({element:path,from:edge.from});
  }
  for(const node of graph.nodes) {
    const position=positions.get(node.id);
    const button=elem("button","graph-node");
    button.type="button";button.dataset.node=node.id;
    button.style.left=position.x+"px";button.style.top=position.y+"px";
    button.style.setProperty("--node-color",colors[node.kind]);
    button.style.borderColor=colors[node.kind]+"88";
    button.setAttribute("aria-pressed",String(node.id===state.selected));
    button.setAttribute("aria-label",node.label+". "+node.detail+". "+node.events.length+" events per cycle.");
    const header=elem("span","node-header",node.kind==="source" ? "pattern" : node.kind==="output" ? "playback" : "transform");
    header.append(elem("span","node-symbol",symbols[node.kind]));
    button.append(header,elem("span","node-label",node.label));
    if(incoming.get(node.id).length) button.append(elem("i","node-port in"));
    if(node.id!==graph.root) button.append(elem("i","node-port out"));
    button.addEventListener("click",()=>inspect(node.id));
    stage.append(button);nodeElements.set(node.id,button);
  }
  canvas.append(stage);
  $("graph-count").textContent=graph.nodes.length+" nodes · "+graph.edges.length+" connections";
}
function inspect(id) {
  const node=state.demo.graph.nodes.find(item=>item.id===id);
  if(!node) return;
  state.selected=id;
  for(const [key,element] of nodeElements) element.setAttribute("aria-pressed",String(key===id));
  document.querySelectorAll(".timeline-row").forEach(row=>row.classList.toggle("selected",row.dataset.node===id));
  $("inspect-heading").textContent=node.label;
  $("inspect-icon").textContent=symbols[node.kind];
  $("inspect-icon").style.color=colors[node.kind];
  $("inspect-detail").textContent=node.detail;
  $("inspect-code").textContent=node.expression;
  $("event-count").textContent=node.events.length+" events";
  const list=$("event-list");list.replaceChildren();
  for(const event of [...node.events].sort((a,b)=>a.start-b.start)) {
    const chip=elem("span","event-chip",event.sample);
    chip.append(elem("span",null,"@ "+fraction(event.start)));
    list.append(chip);
  }
  if(!node.events.length) list.append(elem("span","muted","No events in this cycle."));
}
function renderTimeline() {
  const timeline=$("timeline");timeline.replaceChildren();timelineHeads=[];
  const scale=elem("div","timeline-scale"),ticks=elem("div","scale-track");
  scale.append(elem("div"),ticks);
  [0,0.25,0.5,0.75,1].forEach(value=>{
    const tick=elem("span",null,fraction(value));tick.style.left=(value*100)+"%";ticks.append(tick);
  });
  timeline.append(scale);
  for(const node of state.demo.graph.nodes) {
    const row=elem("div","timeline-row");row.dataset.node=node.id;
    row.style.setProperty("--track-color",colors[node.kind]);
    const label=elem("button","track-label");label.type="button";label.append(elem("i"),document.createTextNode(node.label));
    label.setAttribute("aria-label","Inspect "+node.label);label.addEventListener("click",()=>inspect(node.id));
    const track=elem("div","track");
    track.setAttribute("role","img");
    track.setAttribute("aria-label",node.label+": "+node.events.length+" events in one cycle.");
    const ends=[];
    for(const event of [...node.events].sort((a,b)=>a.start-b.start || a.end-b.end)) {
      let lane=ends.findIndex(end=>end<=event.start+0.000001);
      if(lane<0) lane=ends.length;
      ends[lane]=event.end;
      const block=elem("span","event-block",event.sample);
      block.style.left=(event.start*100)+"%";
      block.style.width="calc("+((event.end-event.start)*100)+"% - 3px)";
      block.style.top=(lane*23+2)+"px";
      block.setAttribute("title",event.sample+" · "+fraction(event.start)+"–"+fraction(event.end)+" cycle");
      track.append(block);
    }
    track.style.height=(Math.max(1,ends.length)*23+3)+"px";
    const head=elem("span","track-playhead");track.append(head);timelineHeads.push(head);
    row.append(label,track);timeline.append(row);
  }
}
async function startAudio() {
  const generation=++state.generation;
  state.synced=false;updateTransport();
  const result=await transport({action:"play",demo:state.demo.id,host:$("host").value.trim(),port:Number($("port").value)});
  if(generation!==state.generation) return;
  applyStatus(result);
  message("Waiting for the SuperDirt connection and Tidal clock…");
}
function applyStatus(status) {
  if(!state.audio || !state.running) return;
  if(status.cycle!==null && status.cycle!==undefined) {
    state.anchorCycle=status.cycle+(status.clockAge || 0)*status.cps;
    state.anchorTime=performance.now();state.synced=true;
  }
  if(status.connected) message("SuperDirt connected · the playhead follows Tidal's clock; device latency may offset audible hits.");
  updateTransport();
}
async function togglePlay() {
  if(!state.data) return;
  $("play").disabled=true;
  try {
    if(state.running) {
      state.anchorCycle=cycleNow();state.running=false;state.generation++;
      if(state.audio) await transport({action:"stop"});
      message("");updateTransport();
    } else {
      state.running=true;state.anchorTime=performance.now();updateTransport();
      if(state.audio) await startAudio();
      else message("");
    }
  } catch(error) { showError(error); }
  finally { $("play").disabled=false; }
}
function showError(error) {
  state.anchorCycle=cycleNow();state.running=false;state.generation++;
  message(error.message,true);updateTransport();
}
async function poll() {
  if(polling || !state.audio || !state.running) return;
  polling=true;
  try {
    const status=await api("/api/status");
    if(!state.running || !state.audio) return;
    if(!status.playing) throw new Error("The audio player stopped. Check output/visualization-player.log, then try again.");
    applyStatus(status);
  } catch(error) { showError(error); }
  finally { polling=false; }
}
function frame() {
  const cycle=cycleNow(),phase=((cycle%1)+1)%1;
  $("cycle-display").textContent=phase.toFixed(2);
  const active=new Set();
  if(state.running && state.demo && (!state.audio || state.synced)) {
    for(const node of state.demo.graph.nodes) {
      if(node.events.some(event=>((phase-event.start+1)%1)<0.055)) active.add(node.id);
    }
  }
  for(const [id,element] of nodeElements) element.classList.toggle("active",active.has(id));
  for(const edge of edgeElements) edge.element.classList.toggle("live",active.has(edge.from));
  for(const head of timelineHeads) head.style.left=(phase*100)+"%";
  requestAnimationFrame(frame);
}
$("play").addEventListener("click",togglePlay);
$("fit").addEventListener("click",()=>{renderGraph();$("graph-viewport").scrollLeft=0;});
$("audio").addEventListener("change",async()=>{
  const wasAudio=state.audio;
  state.anchorCycle=0;state.anchorTime=performance.now();state.running=false;state.synced=false;state.generation++;
  state.audio=$("audio").checked;
  $("audio-settings").hidden=!state.audio;message("");updateTransport();
  if(wasAudio) { try { await transport({action:"stop"}); } catch(error) {message(error.message,true);} }
});
$("export").addEventListener("click",()=>{
  const file=new Blob([JSON.stringify(state.demo,null,2)],{type:"application/json"});
  const url=URL.createObjectURL(file),link=elem("a");
  link.href=url;link.download="music-graph-demo-"+state.demo.id+".json";link.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
});
document.addEventListener("keydown",event=>{
  if(event.target.closest("input,textarea,select,button,a")) return;
  if(/^[1-6]$/.test(event.key) && state.data) {event.preventDefault();selectDemo(event.key);}
  if(event.code==="Space") {event.preventDefault();togglePlay();}
});
window.addEventListener("pagehide",()=>{
  if(state.audio && state.running) navigator.sendBeacon("/api/transport",new Blob([JSON.stringify({action:"stop"})],{type:"application/json"}));
});
let resizeTimer;
window.addEventListener("resize",()=>{
  clearTimeout(resizeTimer);resizeTimer=setTimeout(renderGraph,120);
});
async function init() {
  try {
    const [data,status]=await Promise.all([api("/api/demos"),api("/api/status")]);
    state.data=data;
    $("host").value=status.host;$("port").value=status.port;
    selectDemo("3");$("play").disabled=false;$("export").disabled=false;
    if(status.playing) message("An audio session is already running. Enable SuperDirt audio to control playback.");
  } catch(error) { message("Could not load the Haskell graph export. "+error.message,true); }
}
await init();
requestAnimationFrame(frame);
setInterval(poll,350);
