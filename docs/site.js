/* Ledge's website. The MacBook at the top works: its gestures follow Sources/engine.c and
   Sources/windowgesture.c, its settings Sources/settings.c, and the panel Sources/panel.m.
   No libraries, and nothing is sent anywhere. Free software under the GPL-3.0, like the rest of Ledge. */
{
const $=id=>document.getElementById(id);
const each=(q,f,el=document)=>el.querySelectorAll(q).forEach(f);
const icon=n=>`<svg class="i" aria-hidden="true"><use href="#${n}"/></svg>`;
const clamp=(v,a,b)=>Math.min(b,Math.max(a,v));
const mmss=s=>Math.floor(s/60)+':'+String(Math.floor(s%60)).padStart(2,'0');
const wait=ms=>new Promise(r=>setTimeout(r,ms));
const still=matchMedia('(prefers-reduced-motion: reduce)'),canHover=matchMedia('(hover: hover)');

/* ---------- settings: the app's choices and defaults ---------- */
const ACTIONS=['Nothing','Mute sound','Mute microphone','Play or pause','Next song','See all windows','See this app’s windows','Show the desktop','Search with Spotlight','Take a screenshot','Screenshot an area','Lock the screen','Turn the screen off'];
const SIDE=[['volume','Volume'],['brightness','Brightness'],['off','Off']];
const ZONES={
 right:{n:'Right edge',o:SIDE},left:{n:'Left edge',o:SIDE},
 top:{n:'Top edge',o:[['keylight','Keyboard light'],['off','Off']]},
 bottom:{n:'Bottom edge',o:[['media','Play, pause and skip'],['swipe','Swipe to change song'],['off','Off']]}};
const CORNERS=['Top left corner','Top right corner','Bottom left corner','Bottom right corner'];
const NAMES={volume:'Volume',brightness:'Brightness',keylight:'Keyboard light'};
/* Window and Dock swipes are off in a new Ledge. They are on here, so that you can try them. */
const fresh=()=>({on:true,right:'volume',left:'brightness',top:'keylight',bottom:'media',corner:[0,1,0,0],
 speed:2,edge:12,vibration:2,area:0,look:0,windows:true,dock:true,login:true,exact:true,updates:true,
 hold:true,fine:true,precise:false,modifier:false,twoTaps:false,reverse:false,monitors:true,mouse:false,dividers:true,keys:false});
let S=fresh();
const L={volume:.5,brightness:.8125,keylight:.5};
let muted=false,micOff=false;
let live='';          // the edge a finger is on
let quiet=false;      // the page is showing a gesture by itself
const tried=new Set;  // what the visitor has done

/* ---------- music: three loops made note by note from the song position ---------- */
const SONGS=[
 {n:'Low Tide',len:168,bpm:84,w:'triangle',ch:[[45,57,60,64],[41,57,60,65],[48,55,60,64],[43,55,59,62]],arp:[1,2,3,2,1,3,2,3],c:['#0c56c4','#ffc07f','#08357f']},
 {n:'Strata',len:132,bpm:108,w:'square',ch:[[38,57,62,65],[46,58,62,65],[41,57,60,65],[48,55,60,64]],arp:[1,3,2,3,1,3,2,1],c:['#e2703a','#ffc07f','#7f2e1b']},
 {n:'Long Way Down',len:204,bpm:72,w:'sine',ch:[[40,55,59,64],[36,55,60,64],[43,55,59,62],[38,54,57,62]],arp:[3,2,1,2,3,2,1,1],c:['#123d3a','#8fc3f8','#0a1b2c']}];
const ART=[
 (a,b,c)=>`<circle cx="36" cy="40" r="17" fill="${b}"/><path d="M0 42q9-7 18 0t18 0 18 0 18 0v30H0z" fill="${c}"/><path d="M0 56q9-6 18 0t18 0 18 0 18 0v16H0z" fill="${a}"/>`,
 (a,b,c)=>`<path d="M0 14q36-14 72 4v12Q36 14 0 28z" fill="${b}"/><path d="M0 38q36-12 72 4v10Q36 40 0 50z" fill="${c}"/><path d="M0 60q36-10 72 4v8H0z" fill="${b}"/>`,
 (a,b,c)=>`<path d="M0 0h30l6 26-8 20 4 26H0z" fill="${c}"/><circle cx="53" cy="20" r="8" fill="${b}"/><path d="M53 36v20" stroke="${b}" stroke-width="3" stroke-linecap="round" stroke-dasharray="1 7"/>`];
let song=0,pos=47,playing=false,last=0,nextStep=0,ac,master;
const gain=()=>muted?0:L.volume**2*.55;
function note(f,t,d,type,v){
 const o=ac.createOscillator(),g=ac.createGain(),q=ac.createBiquadFilter();
 o.type=type;o.frequency.value=f;q.type='lowpass';q.frequency.value=1500;
 g.gain.setValueAtTime(0,t);g.gain.linearRampToValueAtTime(v,t+.015);g.gain.exponentialRampToValueAtTime(.0008,t+d);
 o.connect(q).connect(g).connect(master);o.start(t);o.stop(t+d+.05)}
const hz=m=>440*2**((m-69)/12),beat=()=>30/SONGS[song].bpm;
function sound(){
 if(!playing||!ac)return;
 const s=SONGS[song],d=beat();
 while(nextStep*d<pos+.18){
  const k=nextStep++,late=k*d-pos;if(late<-.05)continue;
  const t=ac.currentTime+Math.max(0,late),c=s.ch[Math.floor(k/16)%4],b=k%16;
  note(hz(c[s.arp[k%8]]+12),t,d*2.6,s.w,s.w==='square'?.07:.2);
  if(b===0||b===6||b===10)note(hz(c[0]),t,d*4,'triangle',.42);
  if(b===0)for(const m of c.slice(1))note(hz(m),t,d*16,'sine',.07)}}
function play(on){
 playing=on;
 if(on){
  try{if(!ac){ac=new(window.AudioContext||window.webkitAudioContext)();master=ac.createGain();master.gain.value=gain();master.connect(ac.destination)}ac.resume().catch(()=>{})}catch{}
  last=performance.now();nextStep=Math.ceil(pos/beat())
 }else ac?.suspend().catch(()=>{});
 media()}
function skip(d){song=(song+d+3)%3;pos=0;nextStep=0;play(true)}
function seek(p){pos=clamp(p,0,SONGS[song].len-.1);nextStep=Math.ceil(pos/beat());media()}
function media(){
 const s=SONGS[song],part=pos/s.len,z=$('bottom');
 $('song').textContent=s.n;$('at').textContent=mmss(pos);$('len').textContent=mmss(s.len);$('fill').style.transform=`scaleX(${part})`;$('state').textContent=playing?'Playing':'Paused';
 if($('art').dataset.s!=song){$('art').dataset.s=song;$('art').innerHTML=`<rect width="72" height="72" fill="${s.c[0]}"/>`+ART[song](...s.c)}
 z.setAttribute('aria-valuetext',`${s.n}, ${mmss(pos)} of ${mmss(s.len)}, ${playing?'playing':'paused'}`);z.setAttribute('aria-valuenow',Math.round(part*100));z.style.setProperty('--v',part)}
setInterval(()=>{
 if(!playing)return;
 const n=performance.now();pos+=(n-last)/1000;last=n;
 if(pos>=SONGS[song].len-.1){pos=0;nextStep=0}
 sound();media()},60);

/* ---------- levels, and the display that shows them ---------- */
let hudT;
function hud(name,v,text){
 /* At the foot of the MacBook's screen (a little lower on a phone, where the player is), or under
    the menu bar once that has scrolled away. It never covers the trackpad, which says the same. */
 const bar=Math.max(...[...document.querySelectorAll('nav')].map(n=>n.getBoundingClientRect().bottom))+16;
 const box=$('hud'),pad=$('pad').getBoundingClientRect(),y=clamp($('screen').getBoundingClientRect().bottom-(innerWidth>1000?84:34),bar,innerHeight-70);
 box.style.top=y+'px';
 $('hi').setAttribute('href','#'+name);$('hb').style.transform=`scaleX(${clamp(v,0,1)})`;$('ht').textContent=S.exact?text:'';
 box.classList.toggle('on',y+box.offsetHeight<=pad.top||y>=pad.bottom);clearTimeout(hudT);hudT=setTimeout(()=>box.classList.remove('on'),1300)}
const percent=c=>c==='volume'&&muted?'Muted':Math.round(L[c]*100)+'%';
const showLevel=c=>hud(c==='volume'&&muted?'muted':c,c==='volume'&&muted?0:L[c],percent(c));
function step(c,n,fine){
 const k=fine?64:16;L[c]=clamp(Math.round(L[c]*k)+n,0,k)/k;
 if(c==='volume'&&n>0)muted=false;
 if(!quiet&&S.vibration)try{navigator.vibrate?.([0,4,8,14][S.vibration])}catch{}
 levels();showLevel(c);did(c)}
function levels(){
 $('dim').style.opacity=Math.max(0,.8125-L.brightness)*.98;
 $('keys').style.setProperty('--k',L.keylight);
 if(master)master.gain.setTargetAtTime(gain(),ac.currentTime,.03);
 for(const id of['left','right','top']){
  const z=$(id),c=S[id];z.classList.toggle('live',live===id);if(c==='off')continue;
  const m=c==='volume'&&muted,v=m?0:L[c];
  z.style.setProperty('--v',v);
  if(id!=='top'){each('b',b=>b.textContent=m?'Mute':Math.round(v*100),z);each('use',u=>u.setAttribute('href','#'+(m?'muted':c)),z)}
  z.setAttribute('aria-valuenow',Math.round(v*100));z.setAttribute('aria-valuetext',percent(c))}
 $('bottom').classList.toggle('live',live==='bottom');
 panels.forEach(p=>p?.levels());mid()}

/* ---------- what a double-tap in a corner does ---------- */
let sayT,overT;
function say(t){$('say').textContent=t;clearTimeout(sayT);sayT=setTimeout(()=>$('say').textContent='',2200)}
function over(cls,html,ms){const o=$('over');o.className='mac '+cls;o.innerHTML=html;o.hidden=false;clearTimeout(overT);if(ms)overT=setTimeout(()=>o.hidden=true,ms)}
$('over').onclick=()=>$('over').hidden=true;
const time=()=>new Date().toLocaleTimeString([],{hour:'numeric',minute:'2-digit'});
const lock=()=>over('lock',`<b>${time()}</b>Click to unlock`);
function toggle(c){const s=$('screen');s.classList.toggle(c);s.classList.remove(c==='all'?'show-desk':'all')}

const go=id=>()=>$(id).scrollIntoView();
const toTop=()=>scrollTo({top:0});
const THINGS=[['Play or pause the music',()=>play(!playing)],['Lock the screen',()=>lock()],['Screenshot an area',()=>openArea()],['Change what each edge does',go('yours')],
 ['Next song',()=>skip(1)],['Race: hit five exact levels',()=>startRace()],['Move windows by swiping',go('windows')],['Ledge and Brink compared',go('light')],['Privacy',go('private')],['Practise installing Ledge',go('install')],['Questions and answers',go('questions')],['Download Ledge',go('end')]];
let found=[];
function openFind(){$('find').hidden=false;$('q').value='';hits();setTimeout(()=>$('q').focus({preventScroll:true}),30)}
function hits(){
 const q=$('q').value.trim().toLowerCase();
 found=(q?THINGS.filter(t=>q.split(/\s+/).every(w=>t[0].toLowerCase().includes(w))):THINGS).slice(0,4);
 $('hits').innerHTML=found.map((t,i)=>`<button data-i="${i}">${t[0]}</button>`).join('')||'<p>Nothing here by that name. Try “install” or “song”.</p>'}
const pick=i=>{$('find').hidden=true;$('q').blur();found[i]?.[1]()};
$('q').oninput=hits;
$('q').onkeydown=e=>{if(e.key==='Enter')pick(0);if(e.key==='Escape')$('find').hidden=true;e.stopPropagation()};
$('hits').onclick=e=>{const b=e.target.closest('button');if(b)pick(+b.dataset.i)};

/* A screenshot is a copy of the screen, moved and scaled until only the chosen part shows. */
const area=$('area'),box=area.querySelector('i');let from,sel=null,shotT;
function openArea(){area.hidden=false;box.hidden=true}
const inArea=e=>{const b=area.getBoundingClientRect();return[clamp(e.clientX-b.left,0,b.width),clamp(e.clientY-b.top,0,b.height)]};
area.onpointerdown=e=>{e.preventDefault();area.setPointerCapture(e.pointerId);from=inArea(e);sel=[...from,0,0]};
area.onpointermove=e=>{
 if(!sel)return;const[x,y]=inArea(e);
 sel=[Math.min(x,from[0]),Math.min(y,from[1]),Math.abs(x-from[0]),Math.abs(y-from[1])];
 box.hidden=false;['left','top','width','height'].forEach((k,i)=>box.style[k]=sel[i]+'px')};
area.onpointercancel=()=>{sel=null;area.hidden=true};
area.onpointerup=()=>{const q=sel;sel=null;area.hidden=true;if(!q||q[2]<12||q[3]<12)return say('Screenshot cancelled');shoot(q)};
function shoot([x,y,w,h]){
 $('shot')?.remove();
 const scr=$('screen'),copy=scr.cloneNode(true),k=Math.min(210/w,130/h,1),d=document.createElement('div');
 for(const id of['over','say','area','find','dim','cursor'])copy.querySelector('#'+id)?.remove();
 copy.inert=true;copy.style.cssText=`width:${scr.clientWidth}px;height:${scr.clientHeight}px;min-height:0;transform:scale(${k}) translate(${-x}px,${-y}px)`;
 d.id='shot';d.setAttribute('aria-hidden','true');d.style.width=w*k+8+'px';d.style.height=h*k+8+'px';d.append(copy);
 over('flash','',400);scr.append(d);say('Screenshot taken');clearTimeout(shotT);shotT=setTimeout(()=>d.remove(),6000)}

const DO=[()=>{},
 ()=>{muted=!muted;levels();showLevel('volume')},
 ()=>{micOff=!micOff;say(micOff?'Microphone muted':'Microphone on')},
 ()=>{play(!playing);hud('playpause',pos/SONGS[song].len,mmss(pos))},
 ()=>{skip(1);hud('next',0,mmss(0))},
 ()=>toggle('all'),()=>toggle('all'),()=>toggle('show-desk'),openFind,
 ()=>shoot([0,0,$('screen').clientWidth,$('screen').clientHeight]),openArea,lock,()=>over('sleep','',3000)];
function act(k){
 const a=S.corner[k];if(!a)return;
 if(a>4&&$('screen').getBoundingClientRect().bottom<300)toTop();
 DO[a]();did('corner')}

/* ---------- gestures: the rules and thresholds of Sources/engine.c ---------- */
const BASE_STEP=.06,SLIDE_START=.012,SWIPE=.16,TAP_MOVE=.025,TAP_TIME=280,DOUBLE_TAP=400,CORNER_X=.14,CORNER_Y=.2;
const STRIP=.185;                          // the drawn strips are taller than the real ones, and easier to hit
const reach=()=>S.edge/100+.021;           // the drawn edges start a little way in from the rim
const areaTop=()=>[1,.75,.5,.25][S.area];
const G={st:'idle',tapCorner:-1,tapAt:0,bottomTap:-1e4};
const flat=()=>G.zone==='top'||G.zone==='bottom';
function cornerAt(x,y){
 const l=x<CORNER_X,r=x>1-CORNER_X,b=y<CORNER_Y,t=y>1-CORNER_Y,k=l&&t?0:r&&t?1:l&&b?2:r&&b?3:-1;
 return k>=0&&S.corner[k]?k:-1}
function down(x,y,mods){
 G.st='spent';if(!S.on)return;
 if(S.modifier&&!mods.alt){say('Hold ⌥ while you slide');return}
 const side=x<reach()&&S.left!=='off'?'left':x>1-reach()&&S.right!=='off'?'right':null;
 G.corner=cornerAt(x,y);G.zone=null;
 if(G.corner>=0)G.zone=side&&areaTop()>=y?side:'corner';
 else if(side){if(y<=areaTop())G.zone=side}
 else if(y<STRIP&&S.bottom!=='off')G.zone='bottom';
 else if(y>1-STRIP&&S.top!=='off')G.zone='top';
 if(!G.zone)return;
 G.st='candidate';G.x=x;G.y=y;G.t=performance.now();
 if(G.zone!=='corner'){live=G.zone;if(S.hold)hold(true);levels()}}
function move(x,y,mods){
 if(G.st==='spent'||G.st==='idle')return;
 const dx=x-G.x,dy=y-G.y;
 if(G.st==='candidate'){
  if(G.zone==='corner'){if(Math.max(Math.abs(dx),Math.abs(dy))>TAP_MOVE*2)G.st='spent';return}
  const on=Math.abs(flat()?dx:dy),off=Math.abs(flat()?dy:dx);
  if(G.zone==='bottom'?off>.1&&off>on:off>S.edge/100+.05&&off>on*1.5){G.st='spent';return letGo()}
  if(G.zone==='bottom'&&S.bottom==='swipe'){
   if(on>=SWIPE){const d=(dx>0)!==S.reverse?1:-1;if(!quiet)skip(d);hud(d>0?'next':'prev',0,SONGS[song].n.split(' ')[0]);did('scrub');G.st='spent'}
   return}
  if(on<=SLIDE_START)return;
  G.st='sliding';G.last=flat()?G.x:G.y;G.acc=0}
 const at=flat()?x:y,d=at-G.last,fine=S.precise||S.fine&&mods.shift;G.last=at;
 if(G.zone==='bottom'){seek(pos+(S.reverse?-d:d)*SONGS[song].len*(fine?.25:1));hud('play',pos/SONGS[song].len,mmss(pos));did('scrub');return mid()}
 const size=BASE_STEP/S.speed/(fine?4:1);G.acc+=d;
 const n=Math.trunc(G.acc/size);if(n){G.acc-=n*size;step(S[G.zone],n,fine)}}
function letGo(){live='';hold(false);levels()}
function tapCorner(k,now){
 if(G.tapCorner===k&&now-G.tapAt<=DOUBLE_TAP){G.tapCorner=-1;act(k);return}
 G.tapCorner=k;G.tapAt=now;
 const c=document.querySelector(`.c[data-c="${k}"]`);c.classList.add('once');setTimeout(()=>c.classList.remove('once'),DOUBLE_TAP)}
function tapBottom(now){
 const second=now-G.bottomTap<=DOUBLE_TAP;G.bottomTap=second?-1e4:now;
 if(S.bottom==='swipe'){if(S.twoTaps&&second)play(!playing);return}
 let d=G.x<1/3?-1:G.x>2/3?1:0;if(S.reverse)d=-d;
 if(d)skip(d);else{if(S.twoTaps&&!second)return say('Once more, quickly');play(!playing)}
 hud(d<0?'prev':d?'next':'playpause',pos/SONGS[song].len,mmss(pos));did('media')}
function up(){
 const now=performance.now();
 if(G.st==='candidate'&&now-G.t<=TAP_TIME){if(G.corner>=0)tapCorner(G.corner,now);else if(G.zone==='bottom')tapBottom(now)}
 if(G.st==='sliding'){lastRead=reading(G.zone);readUntil=now+1100;setTimeout(mid,1120)}
 G.st='idle';letGo()}

/* ---------- fingers, mouse and keys on the pad ---------- */
const pad=$('pad'),finger=$('finger'),cur=$('cursor');let rim,pid=null,hx=null,hy,cx=.56,cy=.62;
const mods=e=>({shift:e.shiftKey,alt:e.altKey});
function hold(on){pad.classList.toggle('held',on);cur.style.opacity=on?0:1}
const where=e=>[(e.clientX-rim.left)/rim.width,1-(e.clientY-rim.top)/rim.height];
function dot(x,y,how=''){finger.className=how;finger.hidden=false;finger.style.left=clamp(x,0,1)*100+'%';finger.style.top=(1-clamp(y,0,1))*100+'%'}
function cursor(dx,dy){cx=clamp(cx+dx*.9,0,.98);cy=clamp(cy+dy*.9,.12,.95);cur.style.left=cx*100+'%';cur.style.top=cy*100+'%'}
function follow(e,b){if(hx!==null)cursor((e.clientX-hx)/b.width,(e.clientY-hy)/b.height);hx=e.clientX;hy=e.clientY}
pad.addEventListener('pointerdown',e=>{
 if(pid!==null||e.button||e.target.id==='race')return;
 stopShow();rim=pad.getBoundingClientRect();pid=e.pointerId;try{pad.setPointerCapture(pid)}catch{}
 const[x,y]=where(e);down(x,y,mods(e));dot(x,y);hx=e.clientX;hy=e.clientY});
pad.addEventListener('pointermove',e=>{
 if(pid===null){
  if(e.pointerType!=='mouse')return;
  const b=pad.getBoundingClientRect(),x=(e.clientX-b.left)/b.width,y=(e.clientY-b.top)/b.height;
  if(x>.16&&x<.84&&y>.2&&y<.8)follow(e,b);else hx=null;return}
 if(e.pointerId!==pid)return;
 if(G.st==='spent'||live&&!S.hold)follow(e,rim);
 const[x,y]=where(e);dot(x,y);move(x,y,mods(e))});
pad.addEventListener('pointerleave',()=>{if(pid===null)hx=null});
pad.addEventListener('pointerup',e=>{if(e.pointerId===pid){pid=null;up();guide()}});
pad.addEventListener('pointercancel',e=>{if(e.pointerId===pid){pid=null;G.st='idle';letGo();guide()}});
pad.addEventListener('contextmenu',e=>e.preventDefault());
pad.addEventListener('dragstart',e=>e.preventDefault());
each('.c',b=>b.addEventListener('click',e=>{if(!e.detail&&S.on){stopShow();act(+b.dataset.c);guide()}}));
for(const id of['left','right','top','bottom'])$(id).addEventListener('keydown',e=>{
 const d={ArrowUp:1,ArrowRight:1,ArrowDown:-1,ArrowLeft:-1}[e.key];if(S[id]==='off'||!S.on)return;
 if(id==='bottom'&&(e.key===' '||e.key==='Enter')){e.preventDefault();stopShow();play(!playing);did('media');guide()}
 else if(d){
  e.preventDefault();stopShow();
  if(id==='bottom'){seek(pos+d*5);hud('play',pos/SONGS[song].len,mmss(pos));did('scrub')}else step(S[id],d,e.shiftKey);
  lastRead=reading(id);readUntil=performance.now()+900;setTimeout(mid,920);guide()}});

/* ---------- the middle of the pad: the level, the next thing to try, or the race ---------- */
let want=1,lastRead=null,readUntil=0,next=null,game=null,done=null;
const edgeOf=c=>['right','left','top'].find(e=>S[e]===c);
const reading=z=>z==='bottom'?[mmss(pos),SONGS[song].n]:[percent(S[z]),NAMES[S[z]]];
function tasks(){
 const t=[];
 for(const c of['volume','brightness','keylight']){const e=edgeOf(c);if(e)t.push({k:c,z:e,how:e==='top'?'along':'up',t:`Slide along the ${e} edge`,s:`Hold and drag for ${({volume:'volume',brightness:'brightness',keylight:'the keyboard light'})[c]}`})}
 if(S.bottom==='media')t.push({k:'media',z:'bottom',how:'tap',t:'Tap the bottom edge, in the middle',s:'It plays or pauses the music'});
 if(S.bottom!=='off')t.push({k:'scrub',z:'bottom',how:'along',t:S.bottom==='media'?'Drag along the bottom edge':'Swipe along the bottom edge',s:S.bottom==='media'?'It moves through the song':'It changes the song'});
 const c=S.corner[want]?want:S.corner.findIndex(a=>a);
 if(c>=0)t.push({k:'corner',c,how:'tap',t:`Double-tap the ${CORNERS[c].toLowerCase()}`,s:`This one is set to: ${ACTIONS[S.corner[c]].toLowerCase()}`});
 return t}
function did(k){if(!quiet&&!tried.has(k)){tried.add(k);dots()}}
function dots(){$('dots').innerHTML=tasks().map(t=>`<i class="${tried.has(t.k)?'on':''}"></i>`).join('')}
function mid(){
 const r=live?reading(live):!game&&performance.now()<readUntil?lastRead:null;
 let b,s,big=false,end=false;
 if(!S.on){b='Ledge is off';s='Switch it on in its panel'}
 else if(game){b=`${NAMES[game.c]} to ${Math.round(game.k/64*100)}%`;s=clock()}
 else if(r){[b,s]=r;big=true}
 else if(quiet)b=s='';
 else if(next){b=next.t;s=next.s}
 else{b=done?.[0]||'That’s all of it';s=done?.[1]||'Now hit five exact levels, as fast as you can';end=true}
 $('mt').textContent=b;$('ms').textContent=s;$('mid').classList.toggle('num',big);
 $('dots').hidden=big||quiet||end||!S.on||!!game;
 $('race').hidden=!(end&&!big)&&!game;$('race').textContent=game?'Stop':done?'Race again':'Race the clock'}
function guide(){
 if(quiet)return;
 if(game)judge();
 const list=tasks();
 next=game||!S.on?null:want!==1&&!tried.has('corner')&&list.find(t=>t.k==='corner')||list.find(t=>!tried.has(t.k))||null;
 const z=game?edgeOf(game.c):next?.z;
 each('.z',e=>e.classList.toggle('glow',z===e.id));
 each('.c',c=>c.classList.toggle('glow',!game&&next?.c==c.dataset.c));
 if(next){
  const e=S.edge/200+.021,[x,y]=next.z?{left:[e,.5],right:[1-e,.5],top:[.5,.891],bottom:[.5,.109]}[next.z]:[[.04,.94],[.96,.94],[.04,.06],[.96,.06]][next.c];
  dot(x,y,next.how)
 }else finger.hidden=true;
 dots();mid()}

/* ---------- the race: five exact levels, checked when the finger lifts ---------- */
let best=0;try{best=+localStorage.getItem('ledge-best')||0}catch{}
const clock=()=>`${game.n+1} of 5, ${((performance.now()-game.t)/1000).toFixed(1)} s${game.small?'. Hold Shift-Option':''}`;
function aim(){
 const cs=['volume','brightness','keylight'].filter(edgeOf),c=cs[game.n%cs.length],now=L[c]*64,small=game.n===4&&canHover.matches;let k;
 do k=small?Math.floor(Math.random()*40)+18:(Math.floor(Math.random()*12)+4)*4;while(Math.abs(k-now)<10||small&&k%4===0);
 Object.assign(game,{c,k,small})}
function startRace(){
 if(game){game=null;return guide()}
 if(!S.on||!['volume','brightness','keylight'].some(edgeOf))return say('Give an edge something to do first');
 stopShow();for(const t of tasks())tried.add(t.k);
 muted=false;done=null;game={n:0,t:performance.now()};aim();levels();guide();pad.scrollIntoView({block:'nearest'})}
function judge(){
 if(Math.round(L[game.c]*64)!==game.k)return;
 if(++game.n<5)return aim();
 const t=(performance.now()-game.t)/1000,record=!best||t<best;game=null;
 if(record){best=t;try{localStorage.setItem('ledge-best',t)}catch{}}
 done=[`Five in ${t.toFixed(1)} s`,record?'That’s your best so far':`Your best is ${best.toFixed(1)} s`];readUntil=0}
setInterval(()=>{if(game)$('ms').textContent=clock()},100);
$('race').onclick=startRace;
$('player').onclick=()=>{stopShow();play(!playing)};

/* ---------- until somebody touches the pad, it shows what it does ---------- */
let show=null,kept,inView=false,ready=false,shown=false;
const glide=(a,b,ms,on)=>new Promise(end=>{
 const t0=performance.now();
 (function f(){
  if(!on())return end();
  const k=clamp((performance.now()-t0)/ms,0,1),e=k<.5?2*k*k:1-(2-2*k)**2/2,x=a[0]+(b[0]-a[0])*e,y=a[1]+(b[1]-a[1])*e;
  dot(x,y);move(x,y,{});
  k<1?requestAnimationFrame(f):end()})()});
async function startShow(){
 if(show||shown||!ready||!inView||still.matches||tried.size||game||document.hidden||pid!==null)return;
 shown=true;const me=show={},on=()=>show===me;
 kept={L:{...L},pos};quiet=true;each('.z,.c',e=>e.classList.remove('glow'));finger.hidden=true;mid();
 const e=reach()/2+.01,path={right:[[1-e,.34],[1-e,.58]],left:[[e,.62],[e,.32]],top:[[.4,.89],[.64,.89]],bottom:[[.34,.11],[.58,.11]]};
 for(let n=0;n<2&&on();n++)for(const z of['right','left','top','bottom']){
  if(!on())return;
  if(S[z]==='off'||z==='bottom'&&S[z]!=='media')continue;
  const[a,b]=path[z];
  dot(...a);await wait(420);if(!on())return;
  down(...a,{alt:true});await glide(a,b,1000,on);if(!on())return;
  await wait(520);if(!on())return;
  await glide(b,a,1000,on);if(!on())return;
  readUntil=0;up();Object.assign(L,kept.L);pos=kept.pos;levels();media();await wait(260);if(!on())return;
  finger.hidden=true;readUntil=0;mid();await wait(340)}
 if(on())stopShow()}
function stopShow(){
 if(!show)return;
 show=null;quiet=false;G.st='idle';live='';hold(false);Object.assign(L,kept.L);pos=kept.pos;readUntil=0;
 $('hud').classList.remove('on');levels();media();guide()}
document.addEventListener('visibilitychange',()=>{if(document.hidden)stopShow()});
new IntersectionObserver(([e])=>{inView=e.isIntersecting;inView?startShow():stopShow()},{threshold:.5}).observe(pad);

/* ---------- drawing the pad ---------- */
const twice=html=>`<div class="face">${html}</div><div class="face on" aria-hidden="true">${html}</div>`;
function build(){
 for(const id of['left','right']){
  const z=$(id),c=S[id],off=c==='off';z.classList.toggle('off',off);
  z.innerHTML=off?'<div class="face"><span style="margin:auto">Off</span></div>':twice(`<b></b>${icon(c)}`);
  z.setAttribute('aria-label',`${ZONES[id].n}: ${off?'off':NAMES[c]}`)}
 const t=$('top'),b=$('bottom');
 t.classList.toggle('off',S.top==='off');t.innerHTML=S.top==='off'?'<div class="face">Off</div>':twice(`<span>${icon('keylight')}Keyboard light</span>`);
 t.setAttribute('aria-label','Top edge: '+(S.top==='off'?'off':'keyboard light'));
 b.classList.toggle('off',S.bottom==='off');
 b.innerHTML=S.bottom==='off'?'<div class="face"><i></i>Off</div>':twice(icon('prev')+(S.bottom==='swipe'?'<span>Swipe</span>':icon('playpause'))+icon('next'));
 b.setAttribute('aria-label','Bottom edge: '+(S.bottom==='off'?'off':'music. Space plays or pauses'));
 each('.c',c=>{const k=+c.dataset.c,a=S.corner[k];c.classList.toggle('none',!a);c.tabIndex=a?0:-1;c.setAttribute('aria-hidden',!a);c.setAttribute('aria-label',`${CORNERS[k]}: ${ACTIONS[a]}`)});
 pad.style.setProperty('--e',S.edge);pad.classList.toggle('thin',S.edge<8);pad.classList.toggle('out',!S.on);
 levels();media();guide();panels.forEach(p=>p?.settings())}

/* ---------- Ledge's panel ---------- */
const SETTINGS=[
 ['Feel',[['slide','speed','Speed','Slow','Fast',.5,3,.25],['slide','edge','Edge size','Thin','Wide',3,15,1],['menu','vibration','Vibration',['Off','Light','Medium','Strong']]]],
 ['Windows',[['sw','windows','Move windows with two fingers','Swipe a window’s title bar: up fills the screen, left or right takes half, down puts it back'],['sw','dock','Swipe on Dock icons','Up shows an app’s windows, down hides it']]],
 ['General',[['sw','login','Open when I log in'],['menu','look','Appearance',['Same as Mac','Light','Dark']],['sw','exact','Show the exact level','Ledge’s own display instead of the Mac’s'],['sw','updates','Look for updates','Asks GitHub once a day, and nothing about you']]],
 ['While sliding',[['sw','hold','Keep the pointer still','It stays put and hides while you slide'],['sw','fine','Small steps with ⇧⌥','Hold Shift and Option while sliding'],['sw','precise','Always use small steps','For finer changes'],['sw','modifier','Only while holding Fn or ⌥','If you touch the edges by accident'],['menu','area','Slides can start on',['The whole edge','The bottom ¾','The bottom half','The bottom quarter']]],1],
 ['Music and video',[['sw','twoTaps','Two taps to play or pause','If you tap the bottom edge by accident'],['sw','reverse','Reverse the bottom edge','Left goes forward']],1],
 ['Extras',[['sw','monitors','Dim external monitors too','When the pointer is on them'],['sw','mouse','Magic Mouse','Slide along the mouse’s sides'],['sw','dividers','Resize side-by-side windows together','After placing them with two fingers'],['sw','keys','Window keyboard shortcuts','⌃⌥ with arrows, U I J K, D F G, E T or C']],1]];
const options=(list,now)=>list.map(([v,t])=>`<option value="${v}"${v==now?' selected':''}>${t}</option>`).join('');
const toggleBox=(key,label)=>`<button class="sw" role="switch" data-s="${key}" aria-label="${label}"></button>`;
function choose(zone,v){
 if(game)game=null;
 if(zone[0]==='c'){S.corner[+zone[1]]=+v;want=+zone[1];tried.delete('corner')}
 else{
  /* Giving one side what the other one does makes them trade places. */
  if(zone==='left'||zone==='right'){const o=zone==='left'?'right':'left';if(v!=='off'&&S[o]===v)S[o]=S[zone]}
  S[zone]=v;if(v!=='off')tried.delete(v==='swipe'?'scrub':v)}
 done=null;build()}
function setting(key,v){if(game)game=null;S[key]=v;build()}
function makePanel(root,uid){
 let page='main',more=false,point='';
 const el=document.createElement('div');el.className='app mac';root.append(el);
 const q=s=>el.querySelector(s);
 const nameOf=(z,v)=>ZONES[z].o.find(o=>o[0]===v)[1];
 function main(){
  el.innerHTML=`<header><div><b>Ledge</b><small></small></div>${toggleBox('on','Ledge')}</header>
  <div class="pic">${['left','right','top','bottom'].map(z=>`<div class="pz ${z}"></div>`).join('')}${[0,1,2,3].map(k=>`<div class="pc p${k}"></div>`).join('')}
   <div class="pm"><div><b></b></div><small></small></div>
   ${['left','right','top','bottom'].map(z=>`<select class="${z}" data-z="${z}" tabindex="-1" aria-hidden="true">${options(ZONES[z].o,S[z])}</select>`).join('')}
   <div class="cs">${CORNERS.map((n,k)=>`<label>${n}<select class="pop" data-z="c${k}">${options([0,1,2,3,4,5,6,7,8,9,10,11,12].map(a=>[a,ACTIONS[a]]),S.corner[k])}</select></label>`).join('')}<p>Tap a corner twice, quickly, to do this</p></div></div>
  <div class="rows">${['right','left','top','bottom'].map(z=>`<label data-row="${z}">${ZONES[z].n}<select class="pop" id="${uid}-${z}" data-z="${z}">${options(ZONES[z].o,S[z])}</select></label>`).join('')}<div>Double-tap a corner<button class="pill" data-do="corners">Choose…</button></div></div>
  <button class="mrow" data-do="help">${icon('help')}How to Use Ledge</button><button class="mrow" data-do="settings">${icon('gear')}Settings…</button><button class="mrow" data-do="quit">${icon('power')}Quit Ledge</button>`}
 const control=r=>{
  const[kind,key,name,a,b,lo,hi,by]=r;
  if(kind==='slide')return`<label class="slide"><span>${name}</span><small>${a}</small><input type="range" data-s="${key}" min="${lo}" max="${hi}" step="${by}"><small>${b}</small></label>`;
  if(kind==='menu')return`<label>${name}<select class="pop" data-s="${key}">${options(a.map((t,i)=>[i,t]),S[key])}</select></label>`;
  return`<div><span>${name}${a?`<small>${a}</small>`:''}</span>${toggleBox(key,name)}</div>`};
 function prefs(){
  const top=q('.scroller')?.scrollTop||0;
  el.innerHTML=`<div class="psets"><div class="head"><button class="back" data-do="back"><span style="display:flex;align-items:center;gap:.3em">${icon('back')}Back</span></button><b>Settings</b></div><div class="scroller">
   ${SETTINGS.filter(s=>more||!s[2]).map(([n,rows])=>`<h4>${n}</h4><div class="rows">${rows.map(control).join('')}</div>`).join('')}
   <div class="foot"><button class="pill" data-do="more">${more?'Fewer Options':'More Options'}</button>${more?'<button class="pill" data-do="reset">Reset All Settings</button>':''}<p>Ledge collects nothing about you. Version 1.6, based on Brink by MuhammadaliMS. Free software (GPL-3.0).</p></div></div></div>`;
  q('.scroller').scrollTop=top}
 const api={
  levels(){
   if(page!=='main'||!el.isConnected||!q('.pz'))return;
   for(const z of['left','right']){const c=S[z],e=q('.pz.'+z);if(c==='off')continue;const m=c==='volume'&&muted,v=m?0:L[c];e.querySelector('u').style.transform=`scaleY(${v})`;e.querySelector('b').textContent=m?'Mute':Math.round(v*100)}
   const r=live?reading(live):point?[nameOf(point,S[point]),ZONES[point].n]:['',S.on?'Click a part to change it':'Ledge is off'];
   q('.pm b').textContent=r[0];q('.pm small').textContent=r[1];
   for(const z of['left','right','top','bottom'])q('.pz.'+z).classList.toggle('glow',point===z||live===z)},
  settings(){
   el.classList.toggle('light',S.look==1);el.classList.toggle('dark',S.look==2);
   if(page==='main'){
    for(const z of['left','right']){const c=S[z],e=q('.pz.'+z);e.classList.toggle('off',c==='off');e.innerHTML=c==='off'?'<b>Off</b>':`<u></u><b></b>${icon(c)}`}
    q('.pz.top').classList.toggle('off',S.top==='off');q('.pz.top').innerHTML=`${icon('keylight')}<b>Keyboard light</b>`;
    q('.pz.bottom').classList.toggle('off',S.bottom==='off');q('.pz.bottom').innerHTML=icon('prev')+(S.bottom==='swipe'?'<b>Swipe</b>':icon('playpause'))+icon('next');
    S.corner.forEach((a,k)=>q('.p'+k).hidden=!a);
    each('select[data-z]',s=>s.value=s.dataset.z[0]==='c'?S.corner[+s.dataset.z[1]]:S[s.dataset.z],el);
    q('header small').textContent=S.on?'On. Slide the edges of your trackpad':'Off';api.levels()
   }else each('select[data-s],input[data-s]',s=>s.value=S[s.dataset.s],el);
   each('.sw',s=>s.setAttribute('aria-checked',!!S[s.dataset.s]),el)}};
 /* The settings scroll inside the height the first page has. */
 const open=p=>{el.style.height=p==='main'?'':el.offsetHeight+'px';page=p;point='';p==='main'?main():prefs();api.settings()};
 el.addEventListener('change',e=>{
  const t=e.target;stopShow();
  if(t.dataset.z){choose(t.dataset.z,t.value);if(t.dataset.z[0]!=='c'){point=t.dataset.z;api.levels()}}
  else if(t.dataset.s)setting(t.dataset.s,+t.value)});
 el.addEventListener('input',e=>{if(e.target.type==='range'){stopShow();setting(e.target.dataset.s,+e.target.value)}});
 el.addEventListener('click',e=>{
  const s=e.target.closest('.sw'),d=e.target.closest('[data-do]')?.dataset.do;
  if(s){stopShow();setting(s.dataset.s,!S[s.dataset.s])}
  if(d==='corners'){const on=q('.pic').classList.toggle('corners');q('[data-do=corners]').textContent=on?'Done':'Choose…'}
  if(d==='help'){tried.clear();want=1;done=null;toTop();guide()}
  if(d==='settings'||d==='back'){open(d==='back'?'main':'set');q(d==='back'?'[data-do=settings]':'.back').focus({preventScroll:true})}
  if(d==='more'){more=!more;prefs();api.settings();q('[data-do=more]').focus({preventScroll:true})}
  if(d==='quit')setting('on',false);
  if(d==='reset'){S=fresh();want=1;build()}});
 const over=e=>{const z=e.target.closest?.('[data-z],[data-row]'),n=z?.dataset.row||z?.dataset.z||'';const p=ZONES[n]?n:'';if(p!==point){point=p;api.levels()}};
 el.addEventListener('pointerover',e=>{if(e.pointerType==='mouse')over(e)});
 el.addEventListener('pointerleave',()=>{if(point){point='';api.levels()}});
 el.addEventListener('focusin',over);
 open('main');
 return api}
const panels=[];

$('tryit').onclick=()=>{if(want===1)tried.clear();done=null;toTop();guide()};

/* ---------- day and night ---------- */
/* look() is at the top of index.html, where it runs before anything is drawn. The other version
   spreads over the page from what was clicked: the switch in the bar, or the sun itself. */
let turning;
each('.turn,#sun circle',b=>b.onclick=e=>{
 const page=document.documentElement,r=b.getBoundingClientRect(),x=r.left+r.width/2,y=r.top+r.height/2;
 const swap=()=>{look(!page.classList.contains('black'));if(!e.detail)each('.turn',t=>{if(t.offsetWidth)t.focus()})};
 if(!document.startViewTransition||still.matches)return swap();
 const far=Math.hypot(Math.max(x,innerWidth-x),Math.max(y,innerHeight-y));
 for(const[k,v]of[['--x',x],['--y',y],['--r',far]])page.style.setProperty(k,v+'px');
 page.classList.add('turning');const mine=turning=document.startViewTransition(swap);
 mine.ready.catch(()=>{});mine.finished.finally(()=>{if(mine===turning)page.classList.remove('turning')})});

/* ---------- the keyboard ---------- */
/* The US layout, left to right: code, label, width in keys, where the label sits.
   Codes are KeyboardEvent.code, so the visitor's own keys press these. */
const ROWS=[
 [['Escape','esc',1.5,'l'],...[...Array(12)].map((_,i)=>['F'+(i+1),'F'+(i+1),1,'f']),['','',1]],
 [['Backquote','~ `'],...['! 1','@ 2','# 3','$ 4','% 5','^ 6','&amp; 7','* 8','( 9',') 0'].map(t=>['Digit'+t.at(-1),t]),['Minus','_ -'],['Equal','+ ='],['Backspace','delete',1.5,'r']],
 [['Tab','tab',1.5,'l'],...[...'QWERTYUIOP'].map(c=>['Key'+c,c]),['BracketLeft','{ ['],['BracketRight','} ]'],['Backslash','| \\']],
 [['CapsLock','caps lock',1.75,'l'],...[...'ASDFGHJKL'].map(c=>['Key'+c,c]),['Semicolon',': ;'],['Quote','” ’'],['Enter','return',1.75,'r']],
 [['ShiftLeft','shift',2.25,'l'],...[...'ZXCVBNM'].map(c=>['Key'+c,c]),['Comma','&lt; ,'],['Period','&gt; .'],['Slash','? /'],['ShiftRight','shift',2.25,'r']],
 [['Fn','fn'],['ControlLeft','control',1,'l in','⌃'],['AltLeft','option',1,'l in','⌥'],['MetaLeft','command',1.25,'l in','⌘'],['Space','',5],['MetaRight','command',1.25,'r in','⌘'],['AltRight','option',1,'r in','⌥']]];
const ARROWS=[['ArrowUp','▲'],['ArrowLeft','◀'],['ArrowDown','▼'],['ArrowRight','▶']];
const GLOBE='<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="6.5"/><path d="M1.5 8h13M8 1.5q-6 6.5 0 13M8 1.5q6 6.500 0 13"/></svg>';
function keyCap([code,t,w=1,at='',top],x){
 const pair=!at&&t.includes(' ')?t.split(' '):null,d=Math.abs(x+w/2-7.25).toFixed(1);
 const label=code==='Fn'?'<b>fn</b>'+GLOBE:pair?`<span>${pair[0]}</span><span>${pair[1]}</span>`:at==='f'?`<small>${t}</small>`:at?`${top?`<b>${top}</b>`:''}<small>${t}</small>`:t;
 return`<div class="k ${code==='Fn'?'l':at}${pair?' two2':''}" data-k="${code}" style="--d:${d}${w===1?'':`;--w:${w}`}">${label}</div>`}
$('keys').innerHTML=ROWS.map((r,i)=>{
 let x=0;const caps=r.map(k=>{const h=keyCap(k,x);x+=k[2]||1;return h}).join('');
 return`<div>${caps}${i===5?`<div class="arrows">${ARROWS.map((a,j)=>keyCap(a,[12.5,11.5,12.5,13.5][j])).join('')}</div>`:''}</div>`}).join('');
const keyOf={};each('.k',k=>{if(k.dataset.k)keyOf[k.dataset.k]=k});
const allUp=()=>Object.values(keyOf).forEach(k=>k.classList.remove('hit'));
addEventListener('keydown',e=>keyOf[e.code]?.classList.add('hit'),true);
/* macOS sends no keyup for a letter let go while Command is down. */
addEventListener('keyup',e=>{if(e.key==='Meta')allUp();keyOf[e.code]?.classList.remove('hit')},true);
addEventListener('blur',allUp);

/* ---------- window swipes: thresholds of Sources/windowgesture.c ---------- */
const SPOTS={up:[0,0,100,100,'Fill screen'],left:[0,0,50,100,'Left half'],right:[50,0,50,100,'Right half'],upleft:[0,0,50,50,'Top left'],upright:[50,0,50,50,'Top right'],downleft:[0,50,50,50,'Bottom left'],downright:[50,50,50,50,'Bottom right']},HOME=[19,13,62,62];
const SHOWS=.07,HIDES=.05,DOCK_SWIPE=.12,DIAGONAL=.58,TALL=300;   // TALL: how many pixels stand for the height of a trackpad
const win=$('win'),ghost=$('ghost'),tb=$('tb'),spread=$('spread'),dock=$('dock');
let placed=null,small=false,dir=null,app=0,toldT,touched=false;
const photo=v=>`<svg class="photo" viewBox="${v}" preserveAspectRatio="xMidYMid slice"><use href="#scene" width="1600" height="700"/></svg>`;
const notes=a=>`<ul>${a.map(t=>`<li class="p">${t}</li>`).join('')}</ul>`;
const APPS=[
 {n:'Ledge',i:'app',at:0,w:[['Swipe here',`<ul>${[[0,'Up fills the screen'],[90,'Left or right takes half'],[45,'A diagonal takes a quarter'],[180,'Down goes back, or minimizes']].map(([d,t])=>`<li><svg class="i" style="rotate:${d}deg"><use href="#arrow"/></svg>${t}</li>`).join('')}</ul>`]]},
 {n:'Notes',i:'notes',at:0,w:[['Groceries',notes(['Bread','Lemons','Olive oil','Something for Sunday'])],['Packing list',notes(['Boots','Rain jacket','Head torch','Charger'])],['Songs to learn',notes(['Low Tide','Strata','Long Way Down'])]]},
 {n:'Pictures',i:'pics',at:0,w:[['Three pines',photo('980 205 300 210')],['The house',photo('1180 76 290 203')],['The bay',photo('470 300 560 392')]]}];
function told(t){$('told').textContent=t;clearTimeout(toldT);toldT=setTimeout(()=>$('told').textContent='',2000)}
const put=(el,[x,y,w,h],m)=>Object.assign(el.style,{left:`calc(${x}% + ${m}px)`,top:`calc(${y}% + ${m}px)`,width:`calc(${w}% - ${2*m}px)`,height:`calc(${h}% - ${2*m}px)`});
const straight=(dx,dy)=>Math.abs(dy)>=Math.abs(dx)?dy>0?'up':'down':dx>0?'right':'left';
function direction(dx,dy){
 const ax=Math.abs(dx),ay=Math.abs(dy);
 return Math.min(ax,ay)>=Math.max(ax,ay)*DIAGONAL?(dy>0?'up':'down')+(dx>0?'right':'left'):straight(dx,dy)}
function preview(d){
 if(d===dir)return;
 dir=d;const was=ghost.hidden;ghost.hidden=!d;if(!d)return;
 ghost.style.transition=was?'none':'';
 const s=SPOTS[d],away=d==='down'&&!placed;
 ghost.className='mac'+(away?' away':'');put(ghost,s||(away?[42,78,16,18]:HOME),s?6:0);
 ghost.textContent=s?s[4]:away?'Minimize':'Put back'}
function place(d){
 preview(null);if(!d)return;
 if(d==='down'&&!placed)small=true;else{small=false;placed=d==='down'?null:d}
 draw()}
function draw(){
 put(win,placed?SPOTS[placed]:HOME,0);
 win.style.transform=small?'translateY(60%) scale(.08)':'';win.style.opacity=small?0:1;win.style.pointerEvents=small?'none':'';win.inert=small;
 const a=APPS[app],w=a.w[a.at];$('tt').textContent=w[0];$('body').innerHTML=w[1];
 each('button',b=>b.setAttribute('aria-pressed',+b.dataset.i===app&&!small),dock)}
function swipe(dx,dy){const t=Math.hypot(dx,dy);preview(t>=SHOWS*TALL||dir&&t>=HIDES*TALL?direction(dx,dy):null)}
function dockSwipe(i,d){
 const a=APPS[i],same=i===app&&!small;spread.hidden=true;
 if(d&&!S.dock)return told('Dock swipes are switched off');
 if(d==='down'){if(same){small=true;told(a.n+' is hidden')}else told(a.n+' is already out of sight')}
 else if(d==='up'){
  app=i;small=false;spread.hidden=false;
  spread.innerHTML=a.w.map((w,k)=>`<button data-k="${k}"><b>${w[0]}</b><div>${w[1]}</div></button>`).join('');
  told(a.w.length>1?`${a.n}: ${a.w.length} windows`:`${a.n} has one window`)
 }else{
  if(same&&d)a.at=(a.at+(d==='left'?a.w.length-1:1))%a.w.length;
  app=i;small=false;told(!d?a.n:a.w.length>1?`${a.n}: ${a.w[a.at][0]}`:`${a.n} has one window`)}
 draw()}
spread.onclick=e=>{const b=e.target.closest('button');if(b)APPS[app].at=+b.dataset.k;spread.hidden=true;draw()};
dock.innerHTML=APPS.map((a,i)=>`<button data-i="${i}" aria-label="${a.n}. Arrow keys swipe"><svg aria-hidden="true"><use href="#${a.i}"/></svg></button>`).join('');
let dk=null;
dock.addEventListener('pointerdown',e=>{const b=e.target.closest('button');touched=true;if(!b||e.button)return;dk={i:+b.dataset.i,x:e.clientX,y:e.clientY,id:e.pointerId,fired:false};b.setPointerCapture(e.pointerId)});
dock.addEventListener('pointermove',e=>{if(!dk||dk.fired||e.pointerId!==dk.id)return;const dx=e.clientX-dk.x,dy=dk.y-e.clientY;if(Math.hypot(dx,dy)>=DOCK_SWIPE*TALL){dk.fired=true;dockSwipe(dk.i,straight(dx,dy))}});
dock.addEventListener('click',e=>{const b=e.target.closest('button'),was=dk;dk=null;if(b&&!was?.fired)dockSwipe(+b.dataset.i,null)});
dock.addEventListener('pointercancel',()=>dk=null);
dock.addEventListener('keydown',e=>{const d={ArrowUp:'up',ArrowDown:'down',ArrowLeft:'left',ArrowRight:'right'}[e.key],b=e.target.closest('button');if(d&&b){e.preventDefault();touched=true;dockSwipe(+b.dataset.i,d)}});
let sx,sy,drag=null;
const swipesOff=()=>{if(S.windows)return false;told('Window swipes are switched off');return true};
tb.addEventListener('pointerdown',e=>{touched=true;if(drag!==null||e.button||swipesOff())return;drag=e.pointerId;tb.setPointerCapture(drag);sx=e.clientX;sy=e.clientY});
tb.addEventListener('pointermove',e=>{if(e.pointerId===drag)swipe(e.clientX-sx,sy-e.clientY)});
tb.addEventListener('pointerup',e=>{if(e.pointerId===drag){drag=null;place(dir)}});
tb.addEventListener('pointercancel',()=>{drag=null;preview(null)});
/* A real two-finger swipe arrives as scrolling. Only one that starts on a title bar or a Dock icon
   counts, so scrolling past doesn't move anything. */
let lastWheel=-1e4,mine=false,onDock=-1,wx=0,wy=0,spent=false,wheelT;
addEventListener('wheel',e=>{
 const first=e.timeStamp-lastWheel>200;lastWheel=e.timeStamp;
 if(first){
  const t=e.target.closest?.('#tb,#dock button');onDock=t&&t.id!=='tb'?+t.dataset.i:-1;
  mine=!!t&&!e.ctrlKey&&(onDock<0?S.windows:S.dock);wx=wy=0;spent=false;if(mine)touched=true}
 if(!mine)return;
 e.preventDefault();const k=e.deltaMode?16:1;
 if(!spent){
  wx-=e.deltaX*k;wy+=e.deltaY*k;
  if(onDock<0)swipe(wx,wy);else if(Math.hypot(wx,wy)>=DOCK_SWIPE*TALL){spent=true;dockSwipe(onDock,straight(wx,wy))}}
 clearTimeout(wheelT);wheelT=setTimeout(()=>{if(!spent&&onDock<0)place(dir);spent=true},130)},{passive:false});
const DIRS=['upleft','up','upright','left','','right','downleft','down','downright'],TURN={up:0,upright:45,right:90,downright:135,down:180,downleft:225,left:270,upleft:315};
$('dirs').innerHTML=DIRS.map(d=>d?`<button data-d="${d}" aria-label="${d==='down'?'Put back or minimize':SPOTS[d][4]}"><svg class="i" style="rotate:${TURN[d]}deg"><use href="#arrow"/></svg></button>`:'<span>Or pick a way</span>').join('');
$('dirs').onclick=e=>{const d=e.target.closest('button')?.dataset.d;if(!d)return;touched=true;if(small&&d!=='down')small=false;if(!small)place(d)};
/* The two switches are the ones in the panel's settings. */
$('offs').innerHTML=`<div><label>Move windows with two fingers${toggleBox('windows','Move windows with two fingers')}</label><label>Swipe on Dock icons${toggleBox('dock','Swipe on Dock icons')}</label></div><p>In the Dock, up shows an app’s windows, down hides it, and left or right goes to its next window. Both switches are off when you install Ledge.</p>`;
$('offs').onclick=e=>{const s=e.target.closest('.sw');if(s)setting(s.dataset.s,!S[s.dataset.s])};
panels.push({levels(){},settings(){each('.sw',s=>s.setAttribute('aria-checked',!!S[s.dataset.s]),$('offs'))}});

/* The first time it comes into view, the window shows one swipe by itself. */
new IntersectionObserver(async([e],io)=>{
 if(!e.isIntersecting)return;
 io.disconnect();if(still.matches)return;
 const t=$('touch'),free=()=>!touched&&!placed&&!small;
 const go=async(dx,dy)=>{
  const d=$('desktop').getBoundingClientRect(),b=tb.getBoundingClientRect(),x=b.left-d.left+b.width/2,y=b.top-d.top+b.height/2,t0=performance.now();
  t.hidden=false;
  for(let k=0;k<1&&!touched;){k=clamp((performance.now()-t0)/700,0,1);const s=k*k*(3-2*k);t.style.left=x+dx*s+'px';t.style.top=y-dy*s+'px';swipe(dx*s,dy*s);await new Promise(requestAnimationFrame)}
  if(touched){t.hidden=true;if(drag===null)preview(null);return false}
  await wait(420);t.hidden=true;if(touched)return false;place(dir);return true};
 await wait(700);if(!free())return;
 if(await go(80,64)){await wait(1500);if(!touched&&placed==='upright')await go(0,-70)}
},{threshold:.55}).observe($('desktop'));

/* ---------- a drop for every time each app would have woken up since the page opened ---------- */
const sea=$('sea'),ctx=sea.getContext('2d');let seaOn=false,W=0,H=0,rings=[],lastB=0,lastL=0,stacked=false;
const PER_SECOND=20,secs=()=>performance.now()/1000;
function count(){
 const t=secs(),l=Math.floor(t/60);
 $('nb').textContent=Math.floor(t*PER_SECOND).toLocaleString('en');$('nl').textContent=l;$('left60').textContent=`The next time is in ${60-Math.floor(t)%60} s.`}
function sizeSea(){
 const r=sea.getBoundingClientRect(),d=Math.min(2,devicePixelRatio||1);W=r.width;H=r.height;
 sea.width=Math.round(W*d);sea.height=Math.round(H*d);ctx.setTransform(d,0,0,d,0,0);if(still.matches)frozen()}
/* Where drops fall: below the heading, each app in its own half. Nearer the bottom is nearer to you. */
const seaTop=()=>document.querySelector('.halves').offsetTop;
const spot=right=>{const top=seaTop()+20,y=top+Math.random()**.8*(H-top-14);return[W/2*(right?1:0)+20+Math.random()*(W/2-40),y]};
const near=y=>.45+.85*clamp((y-seaTop())/(H-seaTop()),0,1);
function ring(r,now){
 const age=(now-r.t)/1000,s=near(r.y);
 if(age<0){                                         // still falling
  const h=-age*900;ctx.globalAlpha=.6;ctx.lineWidth=2*s;ctx.beginPath();ctx.moveTo(r.x,r.y-h);ctx.lineTo(r.x,r.y-h-22*s);ctx.stroke();return true}
 const life=r.big?5.5:1.7;if(age>life)return false;
 for(let i=0;i<(r.big?4:2);i++){
  const a=age-i*(r.big?.5:.16);if(a<0)continue;
  const k=a/life,rad=(r.big?360:96)*(1-(1-k)**2)*s;
  ctx.globalAlpha=(1-k)**1.5*(r.big?.95:.7);ctx.lineWidth=(r.big?3:2.2)*s;
  ctx.beginPath();ctx.ellipse(r.x,r.y,rad,rad*.3,0,0,7);ctx.stroke()}
 return true}
function paint(){
 ctx.clearRect(0,0,W,H);ctx.strokeStyle='#fff';ctx.lineCap='round';
 const now=performance.now();
 /* Each half keeps its own water. */
 for(const right of[false,true]){ctx.save();ctx.beginPath();ctx.rect(right?W/2:0,0,W/2,H);ctx.clip();rings=rings.filter(r=>r.right!==right||ring(r,now));ctx.restore()}
 ctx.globalAlpha=1}
function wave(){
 if(!seaOn)return;
 const t=secs(),b=Math.floor(t*PER_SECOND),l=Math.floor(t/60);
 for(let i=Math.max(lastB,b-40);i<b;i++){const[x,y]=spot(true);rings.push({x,y,right:true,t:i*1000/PER_SECOND+150})}
 if(l>lastL){const top=seaTop();rings.push({x:W*.27,y:top+(H-top)*.42,right:false,big:true,t:performance.now()+150})}
 lastB=b;lastL=l;paint();requestAnimationFrame(wave)}
function frozen(){rings=[];for(let i=0;i<34;i++){const[x,y]=spot(true);rings.push({x,y,right:true,t:performance.now()-i*50})}paint()}
setInterval(count,100);
new ResizeObserver(sizeSea).observe(sea);
new IntersectionObserver(([e])=>{
 const was=seaOn;seaOn=e.isIntersecting&&!still.matches;
 if(seaOn&&!was){lastB=Math.floor(secs()*PER_SECOND);lastL=Math.floor(secs()/60);requestAnimationFrame(wave)}}).observe(sea);

/* ---------- practising the install ---------- */
/* The pages of this little Mac, and the step beside it that each belongs to. */
const PAGES=['dmg','apps','blocked','desk','system','privacy','sure','touch','open'],STEP_OF=[0,1,2,3,4,5,6,6,7];
const stage=$('stage');let at='dmg',helpT;
const GLYPHS={
 wifi:'<path d="M3.5 10q8.5-7 17 0M6.8 13.7q5.2-4.4 10.4 0"/><circle class="s" cx="12" cy="17.3" r="1.7"/>',
 net:'<circle cx="12" cy="12" r="8"/><path d="M4 12h16M12 4q-6 8 0 16M12 4q6 8 0 16"/>',
 batt:'<rect x="3" y="8" width="15" height="8" rx="2.5"/><path d="M20.5 11v2M6.5 11v2M10 11v2"/>',
 gear:'<circle cx="12" cy="12" r="5"/><path d="M12 3.5v3M12 17.5v3M3.5 12h3M17.5 12h3M6 6l2.1 2.1M15.9 15.9L18 18M18 6l-2.1 2.1M8.1 15.9L6 18"/>',
 person:'<circle class="s" cx="12" cy="5.8" r="1.9"/><path d="M6 9.5l4.5 1.3v3.2l-2 5.5M18 9.5l-4.5 1.3v3.2l2 5.5M10.5 11h3"/>',
 half:'<circle cx="12" cy="12" r="7.5"/><path class="s" d="M12 4.5a7.5 7.5 0 0 1 0 15z"/>',
 dock:'<rect x="3.5" y="5" width="17" height="14" rx="2.5"/><path d="M8 15.5h8"/>',
 screen:'<rect x="3.5" y="4.5" width="17" height="11.5" rx="2"/><path d="M9 20h6M12 16v4"/>',
 flower:'<circle cx="12" cy="12" r="2"/><path d="M12 4v4M12 16v4M4 12h4M16 12h4M6.3 6.3l2.9 2.9M14.8 14.8l2.9 2.9M17.7 6.3l-2.9 2.9M9.2 14.8l-2.9 2.9"/>',
 bell:'<path d="M6.5 16.5q1.5-1.5 1.5-5a4 4 0 0 1 8 0q0 3.5 1.5 5zM10.5 19.5h3"/>',
 vol:'<path class="s" d="M4 9.5v5h3l4 3.5V6L7 9.5z"/><path d="M14.5 9.5q2 2.5 0 5M17 7q4 5 0 10"/>',
 moon:'<path class="s" d="M14.5 4.5a8 8 0 1 0 5 10.5 7 7 0 0 1-5-10.5z"/>',
 glass:'<path d="M7 4h10M7 20h10M8 4q0 5 4 8 4-3 4-8M8 20q0-5 4-8 4 3 4 8"/>',
 lock:'<rect class="s" x="6" y="11" width="12" height="8.5" rx="2"/><path d="M8.5 11V8.5a3.5 3.5 0 0 1 7 0V11"/>',
 hand:'<path class="s" d="M7 12.5v-5a1.3 1.3 0 0 1 2.6 0V5.3a1.3 1.3 0 0 1 2.6 0v-.5a1.3 1.3 0 0 1 2.6 0v1.5a1.3 1.3 0 0 1 2.6 0V15q0 5-5 5-3 0-4.6-2.3l-3-4.2q-.6-1.2.4-1.7 1-.4 1.8.7z"/>',
 print:'<path d="M7 10a5 5 0 0 1 10 0v3q0 3-1 5.5M9.5 19q1-2.5 1-6v-2.5a1.5 1.5 0 0 1 3 0V13q0 4-1.3 7M7 13.5q0 2-.8 3.8"/>',
 keys:'<rect x="3" y="7" width="18" height="10.5" rx="2"/><path d="M6.5 10.5h.01M10 10.5h.01M13.5 10.5h.01M17 10.5h.01M8 14h8"/>',
 pad:'<rect x="3.5" y="5.5" width="17" height="13" rx="2.5"/><path d="M17 9v6"/>',
 pin:'<path class="s" d="M12 4a5.5 5.5 0 0 1 5.5 5.5q0 4-5.5 10.5-5.5-6.5-5.5-10.5A5.5 5.5 0 0 1 12 4z"/>',
 cal:'<rect x="4.5" y="5.5" width="15" height="14" rx="2"/><path d="M4.5 10h15M8.5 3.5v3M15.5 3.5v3"/>',
 people:'<circle class="s" cx="12" cy="8.5" r="3.3"/><path class="s" d="M5.5 19q.5-6 6.5-6t6.5 6z"/>',
 fold:'<path class="s" d="M3.5 7.5q0-2 2-2h4l2 2h7q2 0 2 2v7q0 2-2 2h-13q-2 0-2-2z"/>',
 disk:'<rect x="5" y="4" width="14" height="16" rx="2.5"/><path d="M8 16.5h4"/>',
 list:'<path d="M9 7h10M9 12h10M9 17h10M5 7h.01M5 12h.01M5 17h.01"/>',
 cam:'<rect class="s" x="3.5" y="7.5" width="11.5" height="9" rx="2"/><path class="s" d="M16.5 11l4-2.5v7l-4-2.5z"/>',
 mic:'<rect class="s" x="9.5" y="4" width="5" height="9.5" rx="2.5"/><path d="M6.5 11.5a5.5 5.5 0 0 0 11 0M12 17v3"/>',
 chart:'<path d="M5.5 19v-5M10 19V9M14.5 19v-7M19 19V5"/>'};
const BLUE='#0a7aff',GREY='#85878d',INK='#2c2d31',RED='#f0443a',PINK='#f2447a',PLUM='#5b59d0';
const glyph=(n,c)=>`<span class="gly" style="background:${c}"><svg viewBox="0 0 24 24" aria-hidden="true">${GLYPHS[n]}</svg></span>`;
const SIDEBAR=[['wifi','Wi-Fi',BLUE],['net','Network',BLUE],['batt','Battery','#34b455'],0,['gear','General',GREY],['person','Accessibility',BLUE],['half','Appearance',INK],['dock','Desktop &amp; Dock',INK],['screen','Displays',BLUE],['flower','Wallpaper','#31a5d8'],0,['bell','Notifications',RED],['vol','Sound',PINK],['moon','Focus',PLUM],['glass','Screen Time',PLUM],0,['lock','Lock Screen',INK],['hand','Privacy &amp; Security',BLUE],['print','Touch ID &amp; Password',PINK],0,['keys','Keyboard',GREY],['pad','Trackpad',GREY]];
const GENERAL=[['gear','About',GREY],['gear','Software Update',GREY],['disk','Storage',GREY],['cal','Date &amp; Time',BLUE],['net','Language &amp; Region',BLUE],['list','Login Items &amp; Extensions',GREY],['people','Sharing',GREY]];
const PRIVACY=[[['pin','Location Services',BLUE],['cal','Calendars',RED],['people','Contacts','#a8774f'],['fold','Files &amp; Folders',BLUE],['disk','Full Disk Access',GREY],['flower','Photos',PINK],['list','Reminders',GREY]],[['person','Accessibility',BLUE],['gear','Automation',GREY],['cam','Camera',GREY],['keys','Input Monitoring',GREY],['mic','Microphone','#ef8b32'],['screen','Screen &amp; System Audio Recording',BLUE]],[['chart','Analytics &amp; Improvements',GREY]]];
const rows=list=>`<div class="set">${list.map(([g,n,c])=>`<div class="ln">${glyph(g,c)}<span>${n}</span><svg class="i go" aria-hidden="true"><use href="#chev"/></svg></div>`).join('')}</div>`;
const lights='<i></i><i></i><i></i>';
const ledgeIcon=next=>`<button class="ico" id="li"${next?' data-next':''}><svg aria-hidden="true"><use href="#app"/></svg>Ledge</button>`;
const warns='Apple could not verify “Ledge” is free of malware that may harm your Mac or compromise your privacy.';
const dialog=(title,text,buttons,art='<svg class="art" aria-hidden="true"><use href="#app"/></svg>')=>`<div class="w dlg" role="dialog" aria-label="${title}"><div>${art}<strong>${title}</strong><p>${text}</p><div class="choices">${buttons}</div></div></div>`;
let chosen='General';
function system(){
 const here=at!=='system',name=here?'Privacy &amp; Security':chosen;
 const body=here?`<div class="about">${glyph('hand',BLUE)}<span><strong>Privacy &amp; Security</strong>Which apps may use your files, your camera and more.</span></div>${PRIVACY.map(rows).join('')}
   <h5 id="sec">Security</h5><div class="set"><div class="ln"><span>Allow applications from</span><span class="val">App Store &amp; Known Developers</span></div>
   <div class="ln tall"><span>“Ledge” was blocked to protect your Mac.</span><button class="btn2" id="any" data-next>Open Anyway</button></div></div>
   <div class="set"><div class="ln"><span>FileVault</span><span class="val">On</span></div><div class="ln"><span>Lockdown Mode</span><span class="val">Off</span></div></div>`
  :chosen==='General'?`<div class="about">${glyph('gear',GREY)}<span><strong>General</strong>Your Mac’s overall setup.</span></div>${rows(GENERAL)}`
  :`<p class="wrong">Nothing to change here. Click Privacy &amp; Security in the list.</p>`;
 return`<div class="w sys${here?' in':''}" role="dialog" aria-label="System Settings"${at==='sure'||at==='touch'?' inert':''}><div class="side"><div class="lights">${lights}</div><div class="srch">Search</div>
  ${SIDEBAR.map(s=>s?`<button data-page="${s[1]}"${name===s[1]?' aria-current="page"':''}${s[1]==='Privacy &amp; Security'&&!here?' data-next':''}>${glyph(s[0],s[2])}${s[1]}</button>`:'<hr>').join('')}</div>
  <div class="pane" id="pane"><div class="ttl"><button id="backto" aria-label="Back to the list"><svg class="i" aria-hidden="true"><use href="#back"/></svg></button><b>${name}</b></div>${body}</div>
  ${at==='privacy'?'<div class="down" id="down" aria-hidden="true">Scroll down<svg class="i"><use href="#arrow"/></svg></div>':''}</div>`}
const VIEWS={
 dmg:()=>`<div class="w" style="overflow:visible"><b class="tt" style="border-radius:13px 13px 0 0">${lights}Install Ledge</b><div class="drag">${ledgeIcon(1)}<svg class="i arr" aria-hidden="true"><use href="#arrow"/></svg><div id="apps"><svg aria-hidden="true"><use href="#folder"/></svg>Applications</div></div></div>`,
 apps:()=>`<div class="w"><b class="tt">${lights}Applications</b><div class="drag">${ledgeIcon(1)}</div></div>`,
 blocked:()=>dialog('“Ledge” Not Opened',warns,'<button class="yes" id="ok" data-next>Done</button><button class="no" id="bin">Move to Trash</button>'),
 desk:()=>'<div></div>',
 system,privacy:system,
 sure:()=>system()+`<div class="veil">${dialog('Open “Ledge”?',warns+' Don’t open this unless you are certain it is from a trustworthy source.','<button class="yes" id="sure" data-next>Open Anyway</button><button class="no" id="notnow">Done</button>')}</div>`,
 touch:()=>system()+`<div class="veil">${dialog('Privacy &amp; Security','Touch ID or enter your password to allow this.','<button class="yes" id="touch1" data-next>Use Touch ID</button><button class="no" id="notnow">Cancel</button>',`<span class="finger">${`<svg viewBox="0 0 24 24" aria-hidden="true">${GLYPHS.print}</svg>`}</span>`)}</div>`,
 open:()=>dialog('Welcome to Ledge','The edges of your trackpad are now controls. Slide a finger along them to change the volume, the brightness and more.','<button class="yes" id="start">Get Started</button><button class="no" id="again">Practise again</button>')};
function walk(page,note='',focus=false){
 const from=at,moved=page!==at,keep=$('pane')?.scrollTop||0,list=stage.querySelector('.side')?.scrollTop||0,n=PAGES.indexOf(page);
 at=page;if(n<4)chosen='General';
 stage.innerHTML=`<svg class="scene" aria-hidden="true"><use href="#scene"/></svg><div class="mb">${page==='open'?icon('tray'):''}${icon('wifi')}<span>${time()}</span></div>${VIEWS[page]()}
  <div class="sdock"><span><svg aria-hidden="true"><use href="#notes"/></svg></span><span><svg aria-hidden="true"><use href="#pics"/></svg></span><button id="sys" aria-label="System Settings"${page==='desk'?' data-next':''}><svg aria-hidden="true"><use href="#settings"/></svg></button></div><p class="note" role="status">${note}</p>`;
 const over=p=>p==='sure'||p==='touch';
 if($('pane')&&(!moved||over(page)||over(from)))$('pane').scrollTop=keep;
 const side=stage.querySelector('.side');if(side)side.scrollTop=list;
 [...$('steps').children].forEach((l,i)=>l.className=i===STEP_OF[n]?'now':i<STEP_OF[n]?'ok':'');
 /* Nobody gets stuck: after a while the thing to click gets a ring. */
 stage.classList.remove('help');clearTimeout(helpT);helpT=setTimeout(()=>{
  stage.classList.add('help');const next=stage.querySelector('.side [data-next]');
  if(next&&side)side.scrollTo({top:next.offsetTop-side.clientHeight*.6,behavior:still.matches?'auto':'smooth'})},moved||n===0?2600:900);
 const pane=$('pane');
 if(page==='privacy'&&pane){const sign=$('down'),button=$('any'),see=()=>sign.hidden=button.getBoundingClientRect().bottom<pane.getBoundingClientRect().bottom+4;pane.onscroll=see;see()}
 if(focus)(stage.querySelector('.veil [data-next]')||stage.querySelector('.w [data-next]')||stage.querySelector('[data-next],.w button'))?.focus({preventScroll:page!=='system'&&page!=='privacy'})}
stage.addEventListener('click',e=>{
 const b=e.target.closest('button'),id=b?.id,keys=!e.detail;if(!b)return;
 if(id==='li'&&(at==='apps'||keys&&at==='dmg'))walk(at==='dmg'?'apps':'blocked','',keys);
 if(id==='ok')walk('desk','',keys);
 if(id==='bin')walk('dmg','That threw Ledge away. Drag it over again.',keys);
 if(id==='sys'){if(PAGES.indexOf(at)<3)walk(at,at==='blocked'?'Click Done on the warning first.':'Open Ledge first. Only then does your Mac offer to let it through.',keys);else if(at==='desk')walk('system','',keys)}
 if(b.dataset.page){const p=b.dataset.page.replace('&','&amp;');if(p==='Privacy &amp; Security')walk('privacy','',keys);else{chosen=p;walk('system','',false);$('stage').querySelector('.sys').classList.add('in');if(keys)stage.querySelector('.side [aria-current]')?.focus({preventScroll:true})}}
 if(id==='backto'){chosen='General';walk('system','',keys)}
 if(id==='any')walk('sure','',keys);
 if(id==='sure')walk('touch','',keys);
 if(id==='touch1')walk('open','',keys);
 if(id==='notnow')walk('privacy','',keys);
 if(id==='again')walk('dmg','',keys);
 if(id==='start'){tried.clear();want=1;done=null;toTop();guide()}});
let ld=null;
const onApps=e=>{const r=$('apps').getBoundingClientRect();return e.clientX>r.left-20&&e.clientX<r.right+20&&e.clientY>r.top-20&&e.clientY<r.bottom+20};
stage.addEventListener('pointerdown',e=>{const b=e.target.closest('#li');if(!b||at!=='dmg'||e.button)return;ld={x:e.clientX,y:e.clientY,id:e.pointerId,b};b.setPointerCapture(e.pointerId)});
stage.addEventListener('pointermove',e=>{if(ld?.id!==e.pointerId)return;ld.b.style.transform=`translate(${e.clientX-ld.x}px,${e.clientY-ld.y}px)`;$('apps').className=onApps(e)?'in2':''});
stage.addEventListener('pointerup',e=>{if(ld?.id!==e.pointerId)return;const yes=onApps(e);ld.b.style.transform='';ld=null;$('apps').className='';if(yes)setTimeout(()=>walk('apps'),0)});
stage.addEventListener('pointercancel',()=>{if(ld)ld.b.style.transform='';ld=null});

/* ---------- start ---------- */
const tick=()=>each('.clock',c=>c.textContent=time());tick();setInterval(tick,5000);
const scrolled=()=>document.body.classList.toggle('scrolled',scrollY>24);scrolled();addEventListener('scroll',scrolled,{passive:true});
new IntersectionObserver(([e])=>document.body.classList.toggle('top',e.isIntersecting)).observe($('screen'));
panels.push(makePanel($('shown'),'s'));
walk('dmg');cursor(0,0);draw();count();build();
setTimeout(()=>{ready=true;startShow()},1500);
}
