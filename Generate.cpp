#include "pipeline-lm.h"
#include "pipeline-synth.h"
#include "model-store.h"
#include "audio-io.h"
#include <memory>
#include <cmath>
#include <filesystem>
using namespace std;
extern "C" int renderSong(const char* folder,const char* json,const char* destination,bool thinking) try {
    AceRequest r;
    request_init(&r);
    if(!request_parse_json(&r,json)||r.caption.empty()||!isfinite(r.duration)||r.duration<1||r.duration>120||r.inference_steps<0||r.inference_steps>100||r.task_type!="text2music") return 1;
    r.synth_batch_size=r.lm_batch_size=1;
    request_resolve_seed(&r);
    request_resolve_lm_seed(&r);
    string base=string(folder)+"/";
    string emb=base+"Qwen3-Embedding-0.6B-Q8_0.gguf",lm=base+"acestep-5Hz-lm-0.6B-Q8_0.gguf",dit=base+"acestep-v15-turbo-Q6_K.gguf",vae=base+"vae-BF16.gguf";
    for(auto &s:{emb,dit,vae,lm}) if(!filesystem::is_regular_file(s))return 2;
    using Store=unique_ptr<ModelStore,decltype(&store_free)>;
    if(thinking){
        Store store(store_create(EVICT_STRICT),store_free);
        AceLmParams p; ace_lm_default_params(&p);
        p.model_path=lm.c_str(); p.max_batch=1; p.use_batch_cfg=false;
        unique_ptr<AceLm,decltype(&ace_lm_free)> model(ace_lm_load(store.get(),&p),ace_lm_free);
        AceRequest result; request_init(&result);
        if(!model||ace_lm_generate(model.get(),&r,1,&result,nullptr,nullptr)!=0)return 3;
        result.duration=r.duration;
        r=result;
    }
    Store store(store_create(EVICT_STRICT),store_free);
    AceSynthParams p; ace_synth_default_params(&p);
    p.text_encoder_path=emb.c_str();p.dit_path=dit.c_str();p.vae_path=vae.c_str();
    p.use_batch_cfg=false;
    unique_ptr<AceSynth,decltype(&ace_synth_free)> model(ace_synth_load(store.get(),&p),ace_synth_free);
    if(!model)return 4;
    unique_ptr<AceSynthJob,decltype(&ace_synth_job_free)> job(ace_synth_job_run_dit(model.get(),&r,nullptr,0,nullptr,0,nullptr,0,nullptr,0,1),ace_synth_job_free);
    if(!job)return 5;
    AceAudio audio{};
    bool ok=ace_synth_job_run_vae(model.get(),job.get(),&audio)==0 && audio.samples &&
        audio_write(destination,audio.samples,audio.n_samples,48000,192,WAV_S16);
    ace_audio_free(&audio);
    return ok?0:6;
} catch(...){return 7;}
