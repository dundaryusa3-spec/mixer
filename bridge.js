(() => {
  const native = body => window.webkit.messageHandlers.ace.postMessage(body);
  const jobs = new Map();
  const user = {id:'local',username:localStorage.username || 'iPhone',isAdmin:false};
  const token='on-device', model='acestep-v15-turbo';
  const songs=()=>JSON.parse(localStorage.aceSongs||'[]');
  const save=list=>localStorage.aceSongs=JSON.stringify(list);
  const previous=window.fetch.bind(window);
  const response=(value,status=200)=>new Response(JSON.stringify(value),{status,headers:{'Content-Type':'application/json'}});
  async function route(path,method,b){
    if(path.startsWith('/api/auth/')){
      if(b.username) localStorage.username=user.username=b.username;
      return {user,token};
    }
    if(path==='/api/generate/models')return {models:[{name:model,is_active:true}]};
    if(path==='/api/generate/limits')return {max_duration_with_lm:120,max_duration_without_lm:120};
    if(path==='/api/generate/history')return {jobs:Array.from(jobs.values())};
    if(path.startsWith('/api/generate/status/'))return jobs.get(path.split('/').pop())||{status:'failed',error:'Session ended'};
    if(path==='/api/generate' && method==='POST'){
      if([...jobs.values()].some(j=>j.status==='running'))throw Error('Wait for the current track.');
      if((b.taskType && b.taskType!=='text2music')||b.referenceAudioUrl||b.sourceAudioUrl)throw Error('Only text-to-music is available on iPhone.');
      const caption=(b.customMode?b.style:b.songDescription)||b.prompt||b.style||b.songDescription;
      if(!caption)throw Error('Enter a description or style.');
      const duration=Number(b.duration)||30;
      if(duration>120||duration<1)throw Error('Choose 1–120 seconds.');
      const id=crypto.randomUUID(),ext=b.audioFormat==='wav'?'wav':'mp3';
      const request={caption,lyrics:b.instrumental?'[Instrumental]':b.lyrics||'',duration,
        bpm:Number(b.bpm)||0,keyscale:b.keyScale||'',timesignature:String(b.timeSignature||'').split('/')[0],
        vocal_language:b.instrumental?'unknown':b.vocalLanguage||'',inference_steps:Number(b.inferenceSteps)||8,
        guidance_scale:Number(b.guidanceScale)||1,shift:Number(b.shift)||3,seed:b.randomSeed===false?Number(b.seed):-1,
        lm_temperature:Number(b.lmTemperature)||0.85,output_format:ext};
      const job={jobId:id,id,status:'running',params:b,created_at:new Date().toISOString(),stage:'ACE-Step · iPhone'};
      jobs.set(id,job);
      native({request,id,ext,thinking:b.thinking!==false}).then(file=>{
        save([{id,title:b.title||caption.slice(0,55),style:caption,lyrics:request.lyrics,tags:[],duration,
          audio_url:file,created_at:job.created_at,user_id:user.id,creator:user.username,ditModel:model,
          is_public:false,generation_params:b},...songs()]);
        Object.assign(job,{status:'succeeded',result:{audioUrls:[file],duration}});
      }).catch(e=>Object.assign(job,{status:'failed',error:String(e)}));
      return job;
    }
    if(path==='/api/songs'&&method==='GET')return {songs:songs()};
    if(path==='/api/songs/liked/list')return {songs:songs().filter(s=>s.liked)};
    if(path.startsWith('/api/songs/public'))return {songs:[]};
    if(path.startsWith('/api/songs/')){
      const [, , ,id,action]=path.split('/'),list=songs(),song=list.find(s=>s.id===id);
      if(!song)throw Error('Unknown track');
      if(method==='DELETE'&&!action){await native({remove:id,ext:song.audio_url.split('.').pop()});save(list.filter(s=>s.id!==id));return {success:true}}
      if(action==='like'){song.liked=!song.liked;song.like_count=Number(song.liked)}
      if(method==='PATCH'&&!action)for(const k of ['title','lyrics','style','tags'])if(k in b)song[k]=b[k];
      if(action==='privacy'||(action==='comments'&&method==='POST'))throw Error('Offline library');
      save(list);return {song,liked:song.liked,likeCount:song.like_count,comments:[]};
    }
    if(method==='GET'&&path==='/api/playlists')return {playlists:[]};
    if(method==='GET'&&path==='/api/reference-tracks')return {tracks:[]};
    throw Error('Unavailable on iPhone: '+path);
  }
  window.fetch=async(input,opts={})=>{
    const path=String(input).split('?')[0];
    if(!path.startsWith('/api/'))return previous(input,opts);
    try{return response(await route(path,opts.method||'GET',typeof opts.body==='string'?JSON.parse(opts.body):{}))}
    catch(e){return response({error:e.message},400)}
  };
})();
