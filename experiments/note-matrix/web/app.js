const $=id=>document.getElementById(id);
let model, edits=null, context, voices=[], timers=[], generation=0, requestId=0;
const fields=["source","mode","seed","limit","transpose"];
function stop(){generation++;timers.forEach(clearTimeout);timers=[];voices.forEach(v=>{try{v.stop()}catch{}});voices=[];highlight(-1);$("playstatus").textContent="Stopped."}
function highlight(index){
 document.querySelectorAll(".active").forEach(e=>e.classList.remove("active"));
 if(index<0||!model)return;
 const node=model.path[index];document.querySelector('[data-node="'+node+'"]')?.classList.add("active");
 document.querySelector('[data-step="'+index+'"]')?.classList.add("active");
 if(index>0){const a=model.path[index-1],b=node;document.querySelector('[data-edge="'+a+'-'+b+'"]')?.classList.add("active");document.querySelector('[data-cell="'+a+'-'+b+'"]')?.classList.add("active")}
}
async function generate(reset=false){
 const request=++requestId;stop();$("error").textContent="";
 if(reset)edits=null;
 const q=new URLSearchParams(Object.fromEntries(fields.map(k=>[k,$(k).value])));
 q.set("matrix",edits?edits.flat().join(","):"-");
 try{const r=await fetch("/api/model?"+q);const data=await r.json();if(request!==requestId)return;if(!r.ok)throw Error(data.error);model=data;edits=data.weights.map(r=>r.slice());render()}
 catch(e){if(request===requestId)$("error").textContent=e.message}
}
function render(){
 $("title").textContent=model.title;$("formula").textContent=model.formula;
 $("meaning").textContent=model.mode==="position"?"Each occurrence has its own state and duration. The learned chain reproduces the source exactly. Editing weights can change its route.":"Repeated pitches share a state. We count adjacent pitch pairs, normalize each row, and sample the next pitch using the seed. Phrase order is lost; this is a variation, not a faithful song model.";
 $("result").textContent=model.generated.length+" events · "+model.generatedBeats+" beats · "+model.matches+"/"+model.comparisonLength+" reference pitches matched in order · stops at "+model.stopReason+".";
 $("route").replaceChildren(...model.generated.map((e,i)=>{const s=document.createElement("span");s.className="token";s.dataset.step=i;s.textContent=e.name;s.title="Step "+(i+1)+": "+e.duration+" beats";return s}));
 drawMatrix();drawGraph();$("playstatus").textContent="Ready. Audio uses the browser bell synth; Tidal export uses SuperDirt.";
}
function inspect(a,b){
 const w=edits[a][b],total=edits[a].reduce((s,v)=>s+v,0);
 $("selection").textContent=model.nodes[a].label+" → "+model.nodes[b].label+": weight "+w+", probability "+(total?100*w/total:0).toFixed(1)+"%.";
}
function drawMatrix(){
 const probabilities=$("probability").checked, table=document.createElement("table"),head=document.createElement("tr");
 const corner=document.createElement("th");corner.textContent="FROM ↓ / TO →";head.append(corner);
 model.nodes.forEach(n=>{const th=document.createElement("th");th.textContent=n.label;head.append(th)});table.append(head);
 model.nodes.forEach((node,a)=>{const tr=document.createElement("tr"),th=document.createElement("th");th.textContent=node.label;tr.append(th);
 model.nodes.forEach((other,b)=>{const td=document.createElement("td"),input=document.createElement("input");td.dataset.cell=a+"-"+b;input.type="number";input.min=0;input.max=1000;input.step="any";
 const sum=edits[a].reduce((s,v)=>s+v,0),p=sum?edits[a][b]/sum:0;
 input.value=probabilities?p.toFixed(3):edits[a][b];input.readOnly=probabilities;input.setAttribute("aria-label",node.label+" to "+other.label+(probabilities?" probability":" weight"));
 input.style.background="rgba(88,207,164,"+(0.07+0.48*p)+")";
 input.addEventListener("focus",()=>inspect(a,b));
 input.addEventListener("change",()=>{const v=Number(input.value);if(input.value===""||!Number.isFinite(v)||v<0||v>1000){$("error").textContent="Weights must be finite numbers from 0 to 1000.";input.value=edits[a][b];return}edits[a][b]=v;$("error").textContent="Weights edited. Generate a route to hear the change.";inspect(a,b);drawGraph()});
 td.append(input);tr.append(td)});table.append(tr)});
 $("matrix").replaceChildren(table);
}
function drawGraph(){
 const svg=$("graph"),NS="http://www.w3.org/2000/svg";
 const el=(tag,attrs={},text)=>{const n=document.createElementNS(NS,tag);Object.entries(attrs).forEach(([k,v])=>n.setAttribute(k,v));if(text!==undefined)n.textContent=text;return n};
 svg.replaceChildren();const defs=el("defs"),marker=el("marker",{id:"arrow",viewBox:"0 0 10 10",refX:9,refY:5,markerWidth:5,markerHeight:5,orient:"auto-start-reverse"});marker.append(el("path",{d:"M0 0 L10 5 L0 10 Z",fill:"#9caec0"}));defs.append(marker);svg.append(defs);
 const n=model.nodes.length,positions=model.nodes.map((_,i)=>{const a=-Math.PI/2+i*2*Math.PI/n;return [320+215*Math.cos(a),275+215*Math.sin(a)]});
 edits.forEach((row,a)=>row.forEach((w,b)=>{if(w<=0)return;const [x,y]=positions[a],[xx,yy]=positions[b];let d;
 if(a===b)d="M "+(x-18)+" "+(y-22)+" C "+(x-70)+" "+(y-95)+", "+(x+70)+" "+(y-95)+", "+(x+18)+" "+(y-22);
 else{const dx=xx-x,dy=yy-y,len=Math.hypot(dx,dy),sx=x+dx/len*33,sy=y+dy/len*33,ex=xx-dx/len*36,ey=yy-dy/len*36;d="M "+sx+" "+sy+" Q "+((x+xx)/2-dy*.12)+" "+((y+yy)/2+dx*.12)+" "+ex+" "+ey}
 const edge=el("path",{d,class:"edge","data-edge":a+"-"+b,"stroke-width":Math.min(7,1+Math.log2(w+1)),"marker-end":"url(#arrow)"});edge.append(el("title",{},model.nodes[a].label+" → "+model.nodes[b].label+" · weight "+w));edge.addEventListener("click",()=>inspect(a,b));svg.append(edge)}));
 positions.forEach(([x,y],i)=>{const g=el("g",{class:"node","data-node":i,tabindex:0,role:"button","aria-label":model.nodes[i].label,transform:"translate("+x+","+y+")"});g.append(el("circle",{r:30}),el("text",{"text-anchor":"middle",dy:model.mode==="position"?-2:5,"font-size":14},model.nodes[i].name));
 if(model.mode==="position")g.append(el("text",{"text-anchor":"middle",dy:16,"font-size":10},"#"+(i+1)));
 const select=()=>{$("selection").textContent=model.nodes[i].label+" has "+edits[i].filter(w=>w>0).length+" outgoing connections. Row total: "+edits[i].reduce((a,b)=>a+b,0)+"."};g.addEventListener("click",select);g.addEventListener("keydown",e=>{if(e.key==="Enter")select()});svg.append(g)});
}
async function play(reference){
 stop();if(!model)return;const bpm=Number($("bpm").value);if(!Number.isFinite(bpm)||bpm<40||bpm>220){$("error").textContent="Tempo must be 40–220 BPM.";return}
 context??=new AudioContext();await context.resume();const run=generation,events=reference?model.reference:model.generated,now=context.currentTime+.12,seconds=60/bpm;
 events.forEach((e,i)=>{if(e.pitch!==null){const osc=context.createOscillator(),gain=context.createGain();osc.type="sine";osc.frequency.value=440*2**((e.pitch-69)/12);const t=now+e.start*seconds,d=Math.max(.08,e.duration*seconds*.85);gain.gain.setValueAtTime(0,t);gain.gain.linearRampToValueAtTime(.2,t+.008);gain.gain.exponentialRampToValueAtTime(.001,t+d);osc.connect(gain).connect(context.destination);osc.start(t);osc.stop(t+d+.04);osc.onended=()=>{osc.disconnect();gain.disconnect()};voices.push(osc)}
 timers.push(setTimeout(()=>{if(run!==generation)return;highlight(reference?-1:i);$("playstatus").textContent=(reference?"Reference":"Generated")+" · "+(i+1)+"/"+events.length+" · "+e.name},120+e.start*seconds*1000))});
 const end=events.reduce((s,e)=>s+e.duration,0)*seconds;timers.push(setTimeout(()=>{if(run===generation){highlight(-1);$("playstatus").textContent="Playback finished."}},150+end*1000));
}
function exportTidal(){
 if(!model)return;const events=model.generated,total=model.generatedBeats;
 const parts=events.map(e=>"("+e.duration+", "+(e.pitch===null?"silence":'(midinote '+e.pitch+' # sound "superpiano" # legato 0.82)')+")");
 const text='-- Generated from '+model.title+'; seed '+model.seed+'\n-- Evaluate this whole block in your Tidal session. hush stops playback.\n-- Requires SuperDirt with the superpiano synth.\ndo\n  setcps ('+$("bpm").value+'/60/4)\n  d1 $ slow ('+total+'/4) $ timeCat [\n  '+parts.join(",\n  ")+'\n  ] # gain 0.25\n';
 const url=URL.createObjectURL(new Blob([text],{type:"text/plain"})),a=document.createElement("a");a.href=url;a.download="note-matrix.tidal";a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);
}
$("generate").onclick=()=>generate();$("reset").onclick=()=>generate(true);
$("source").onchange=$("mode").onchange=()=>generate(true);
$("probability").onchange=()=>{if(model)drawMatrix()};
$("reference").onclick=()=>play(true);$("play").onclick=()=>play(false);$("stop").onclick=stop;$("export").onclick=exportTidal;
window.addEventListener("pagehide",stop);generate(true);
