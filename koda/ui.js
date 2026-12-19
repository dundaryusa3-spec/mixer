// Mixer, adapted from the Koda 5.4 Home, Library and Editorial player designs.
const $=s=>document.querySelector(s), main=$('main'),foot=$('footer'),audio=$('audio'),player=$('#player'),studio=$('#studio'),form=$('form'),ask=$('#confirmDelete');
const paths={Home:'M3 10L12 3L21 10V21H15V14H9V21H3Z',Search:'M17 10A7 7 0 1 1 3 10A7 7 0 1 1 17 10M15 15L21 21',Library:'M6 3H21V18H6ZM2 7V22H17M12 13V7L16 8M12 13A1.5 1.5 0 1 1 9 13A1.5 1.5 0 1 1 12 13',Create:'M12 4V20M4 12H20',Play:'M7 4L20 12L7 20Z',Pause:'M6 5H10V19H6ZM14 5H18V19H14Z',Next:'M5 5L16 12L5 19ZM19 5V19',Previous:'M19 5L8 12L19 19ZM5 5V19',Back:'M6 9L12 15L18 9',Like:'M12 21L3 12C-2 5 7 0 12 7C17 0 26 5 21 12Z',Repeat:'M4 10V6H20L16 2M20 14V18H4L8 22',Lyrics:'M3 5H21M3 10H16M3 15H21M3 20H13',Delete:'M3 6H21M9 3H15M6 6L7 21H17L18 6M10 10V17M14 10V17',History:'M3 4V10H9M3 10A9 9 0 1 1 4 17M12 7V12L16 14',More:'M4 12H20M14 6L20 12L14 18'};
const icon=k=>'<svg viewBox="0 0 24 24" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" fill="'+(['Play','Pause','Next','Previous'].includes(k)?'currentColor':'none')+'"><path d="'+paths[k]+'"/></svg>';
const btn=(action,i,c='')=>'<button aria-label="'+i+'" class="round '+c+'" data-go="'+action+'">'+icon(i)+'</button>';
function esc(v){let t=document.createElement('span');t.textContent=v;return t.innerHTML}
let songs=JSON.parse(localStorage.aceSongs||'[]'),page='Home',tab='All',current=null,busy=false,timer;
const save=()=>localStorage.aceSongs=JSON.stringify(songs);
const call=body=>window.webkit.messageHandlers.ace.postMessage(body);
const clock=n=>Math.floor(n/60)+':'+String(Math.floor(n%60)).padStart(2,'0');
function art(id='a',mask=false){
 const h=[...id].reduce((x,c)=>x+c.charCodeAt(0),0)%360;
 let wave='';
 for(let j=0;j<24;j++){
  let d='M0 110';
  for(let x=0;x<=100;x+=4)d+=' L'+x+' '+(48+j*2.5+8*Math.sin(x/16+j*.15+h)+3*Math.cos(x/8-j*.1)).toFixed(1);
  wave+='<path d="'+d+' L100 110Z" fill="hsl('+(260+j*2)+' 44% '+(34-j)+'%)" stroke="#ffc9ad" stroke-width=".22"/>';
 }
 let points=Array.from({length:180},(_,i)=>{let a=i*Math.PI/90,r=45+4.7*Math.cos(a*10);return (50+r*Math.sin(a))+'% '+(50-r*Math.cos(a))+'%'}).join(',');
 return '<span class="art" style="--h:'+((h-97+360)%360)+'deg;'+(mask?'clip-path:polygon('+points+')':'')+'"><svg viewBox="0 0 100 100" preserveAspectRatio="none">'+wave+'</svg></span>';
}
function notice(msg){clearTimeout(timer);$('aside').textContent=msg;timer=setTimeout(()=>$('aside').textContent='',3800)}
function meta(s){return '<span class="meta"><b>'+esc(s.title)+'</b><small>'+esc(s.style||'Mixer')+'</small></span>'}
function track(s){return '<button class="row" data-go="play" data-id="'+s.id+'">'+art(s.id)+meta(s)+'<small>'+clock(s.duration)+'</small>'+icon('Play')+'</button>'}
function menu(){
 foot.innerHTML=(current?'<button data-go="expand" class="mini">'+art(current.id)+meta(current)+icon(audio.paused?'Play':'Pause')+'</button>':'')+'<nav>'+['Home','Search','Library'].map(k=>'<button aria-label="'+k+'" data-go="'+k+'" class="'+(page===k?'active':'')+'">'+icon(k)+(page===k?k:'')+'</button>').join('')+'</nav>';
}
function list(){
 const query=$('#query')?.value.toLowerCase().trim()||'';
 let items=songs.filter(s=>(tab!=='Liked'||s.liked)&&(tab!=='History'||s.lastPlayed)&&[s.title,s.style,s.lyrics].join(' ').toLowerCase().includes(query));
 if(tab==='History')items.sort((a,b)=>b.lastPlayed-a.lastPlayed);
 if(page==='Home')items=items.slice(0,4);
 $('#list').innerHTML=items.map(track).join('')||(query?'<p>No matching tracks</p>':tab!=='All'?'<p>No tracks here yet</p>':'<button class="big" data-go="create">'+icon('Create')+'Create your first track</button>');
}
function draw(){
 const s=songs[0],plus=btn('create','Create','hot');
 if(page==='Home'){
 main.innerHTML='<header><img src="icon.svg" alt=""><b>Mixer</b>'+btn('history','History')+(s?plus:'')+'</header><section><h1>Your<br>Mix</h1>'+btn(s?'first':'create',s?'Play':'Create','hot heroBtn')+'</section><p class="meta"><small>'+esc(s?s.title:'Create music on your iPhone')+'</small></p><button aria-label="Open mix" data-go="'+(s?'first':'create')+'" class="poster"><span class="disc"></span>'+art(s?.id)+art(songs[1]?.id||'zz')+'</button><section><h3>Recent tracks</h3>'+btn('Library','More')+'</section>';
 }else{
 main.innerHTML='<header><h1>'+page+'</h1>'+plus+'</header>'+(page==='Search'?'<input type="search" id="query" placeholder="Search titles, styles and lyrics">':'')+'<div class="tabs">'+['All','Liked','History'].map(t=>'<button data-go="'+t+'" class="'+(tab===t?'active':'')+'">'+t+'</button>').join('')+'</div>'+(page==='Library'&&tab==='All'?'<button class="history" data-go="History">'+icon('History')+'<span>Listening history<br><small>'+songs.reduce((n,s)=>n+(s.plays||0),0)+' plays so far</small></span></button><h3>All tracks</h3>':'');
 }
 main.innerHTML+='<div id="list"></div>';if($('#query'))$('#query').oninput=list;
 list();menu();window.scrollTo(0,0)
}
function playerUI(){
 const s=current;
 player.innerHTML='<header>'+btn('back','Back')+btn('delete','Delete')+'</header>'+art(s.id,true)+'<div id="words" hidden>'+esc(s.lyrics||'Instrumental')+'</div><div><h2>'+esc(s.title)+'</h2><small>'+esc(s.style)+'</small></div><section><button class="big" data-go="toggle">'+(audio.paused?'PLAY':'PAUSE')+'</button>'+btn('next','Next','skip')+'</section><section>'+btn('prev','Previous','skip')+'<div style="flex:1"><input type="range" aria-label="Seek" min="0" max="1000" value="0"><section><small id="now">0:00</small><small id="end">'+clock(s.duration)+'</small></section></div></section><section>'+btn('like','Like',s.liked?'selected':'')+btn('loop','Repeat',audio.loop?'selected':'')+btn('lyrics','Lyrics')+'</section>';
 $('#player input').oninput=e=>{if(audio.duration)audio.currentTime=audio.duration*e.target.value/1000};
 audio.ontimeupdate();if(!player.open)player.showModal()
}
audio.ontimeupdate=()=>{if(!$('#now')||!audio.duration)return;$('#now').textContent=clock(audio.currentTime);$('#end').textContent=clock(audio.duration);$('#player input').value=1000*audio.currentTime/audio.duration};
audio.onplay=audio.onpause=()=>{menu();if($('#player .big'))$('#player .big').textContent=audio.paused?'PLAY':'PAUSE'};
function resume(){audio.play().catch(e=>{if(e.name!=='AbortError'){player.close();notice('Could not play this audio file.')}})}
function play(s,show=true){
 if(!s)return;current=s;audio.src=s.audio_url;audio.onplaying=()=>{s.lastPlayed=Date.now();s.plays=(s.plays||0)+1;save();audio.onplaying=null};
 if(show)playerUI();resume();menu()
}
function step(offset){play(songs[(songs.indexOf(current)+offset+songs.length)%songs.length],player.open)}
audio.onended=()=>{if(songs.length>1)step(1)};
document.addEventListener('click',async e=>{
 const b=e.target.closest('[data-go]');if(!b)return;
 const a=b.dataset.go;
 if(['Home','Search','Library','history'].includes(a)){page=a==='history'?'Library':a;tab=a==='history'?'History':'All';draw();return}
 if(['All','Liked','History'].includes(a)){tab=a;const q=$('#query')?.value;draw();if(q){$('#query').value=q;list()}return}
 switch(a){
 case 'create':studio.showModal();break;
 case 'close':studio.close();break;
 case 'first':play(songs[0]);break;
 case 'play':play(songs.find(s=>s.id===b.dataset.id));break;
 case 'expand':playerUI();break;
 case 'back':player.close();list();break;
 case 'toggle':audio.paused?resume():audio.pause();break;
 case 'prev':step(-1);break;
 case 'next':step(1);break;
 case 'like':current.liked=!current.liked;b.classList.toggle('selected',current.liked);save();break;
 case 'loop':audio.loop=!audio.loop;b.classList.toggle('selected',audio.loop);break;
 case 'lyrics':$('#words').hidden=!$('#words').hidden;$('#player .art').hidden=!$('#words').hidden;b.classList.toggle('selected');break;
 case 'delete':audio.pause();ask.showModal();break;
 case 'cancel':ask.close();break;
 case 'remove':try{await call({remove:current.id,ext:current.audio_url.split('.').pop()});songs=songs.filter(s=>s.id!==current.id);save();current=null;audio.removeAttribute('src');audio.load();ask.close();player.close();draw()}catch{ask.close();player.close();notice('Could not delete track.')}break;
 }
});
form.onsubmit=async e=>{
 e.preventDefault();if(busy)return;
 const f=Object.fromEntries(new FormData(form)),caption=f.style.trim(),id=crypto.randomUUID(),ext=f.ext.toLowerCase(),duration=Number(f.duration);
 if(!caption)return;
 const request={caption,duration,lyrics:f.lyrics.trim()||'[Instrumental]',bpm:Number(f.bpm)||0,inference_steps:8,shift:3,seed:-1,output_format:ext};
 busy=true;const button=$('button[type=submit]');button.disabled=true;button.textContent='Generating…';$('output').textContent='Keep Mixer open until the track is ready.';
 try{
 const file=await call({id,ext,request,thinking:!!f.thinking});
 songs.unshift({id,title:f.title.trim()||caption.slice(0,48),style:caption,duration,lyrics:f.lyrics.trim(),audio_url:file,created_at:new Date().toISOString()});save();
 studio.close();form.reset();$('output').textContent='';page='Home';tab='All';draw();notice('Track saved to Music');
 }catch(err){$('output').textContent=String(err);if(!studio.open)notice(String(err))}
 finally{button.disabled=false;button.textContent='Generate track';busy=false}
};
draw();
