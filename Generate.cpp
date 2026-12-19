#include "Mixer.h"
#include "MorphCurve.hpp"
#include "pipeline-lm.h"
#include "pipeline-synth.h"
#include "pipeline-synth-impl.h"
#include "yyjson.h"
#include <algorithm>
#include "model-store.h"
#include "audio-io.h"
#include <memory>
#include <atomic>
#include <cmath>
#include <filesystem>
using namespace std;
static atomic<bool> stopFlag{false};
static atomic<int> stage{0};
extern "C" void resetMixer(){stopFlag=false;stage=0;}
extern "C" void cancelMixer(){stopFlag=true;}
extern "C" int mixerStage(){return stage.load();}
static bool cancelled(void*){return stopFlag.load();}
struct Input {
    int length=0;
    unique_ptr<float,decltype(&free)> samples{nullptr,free};
    bool load(const char* path) {
        if(!*path)return true;
        unique_ptr<float,decltype(&free)> pcm(audio_read_48k(path,&length),free);
        if(!pcm || length<4800 || length>48000*301)return false;
        samples.reset(audio_planar_to_interleaved(pcm.get(),length));
        return samples!=nullptr;
    }
};
extern "C" int renderSong(const char* folder,const char* json,const char* destination,bool thinking,const char* source,const char* reference,const char* adapter) try {
    AceRequest r; request_init(&r);
    if(!request_parse_json(&r,json)||r.caption.empty()||!isfinite(r.duration)||r.duration<1||r.duration>300||r.inference_steps<0||r.inference_steps>100)return 1;
    const bool stems=r.task_type=="lego"||r.task_type=="extract"||r.task_type=="complete";
    if(r.task_type!="text2music"&&!*source)return 8;
    if(stems&&r.synth_model!="base")return 9;
    if(r.task_type=="repaint"&&r.repainting_end>=0&&r.repainting_end<=r.repainting_start)return 10;
    r.synth_batch_size=r.lm_batch_size=1;
    request_resolve_seed(&r); request_resolve_lm_seed(&r);
    string base=string(folder)+"/";
    string variant=(r.synth_model=="base"||r.synth_model=="sft")?r.synth_model:"turbo";
    string emb=base+"Qwen3-Embedding-0.6B-Q8_0.gguf",lm=base+(r.lm_model=="pro"?"acestep-5Hz-lm-1.7B-Q8_0.gguf":"acestep-5Hz-lm-0.6B-Q8_0.gguf"),dit=base+"acestep-v15-"+variant+"-Q6_K.gguf",vae=base+"vae-BF16.gguf";
    for(auto &s:{emb,dit,vae,lm}) if(!filesystem::is_regular_file(s))return 2;
    using Store=unique_ptr<ModelStore,decltype(&store_free)>;
    int mode=r.lm_mode=="inspire"?LM_MODE_INSPIRE:r.lm_mode=="format"?LM_MODE_FORMAT:LM_MODE_GENERATE;
    if(mode!=LM_MODE_GENERATE||(thinking&&r.task_type=="text2music")){
        stage=1;
        Store store(store_create(EVICT_STRICT),store_free);
    if (!store) return 13;
        AceLmParams p; ace_lm_default_params(&p);
        p.model_path=lm.c_str(); p.max_batch=1; p.use_batch_cfg=false;
        unique_ptr<AceLm,decltype(&ace_lm_free)> model(ace_lm_load(store.get(),&p),ace_lm_free);
        AceRequest result; request_init(&result);
        if(!model||ace_lm_generate(model.get(),&r,1,&result,nullptr,nullptr,cancelled,nullptr,mode)!=0)return 3;
        if(mode!=LM_MODE_GENERATE)return request_write(&result,destination)?0:6;
        result.duration=r.duration;
        r=result;
    }
    if(stopFlag)return 11;
    stage=2;
    Input src,ref;
    if(!src.load(source)||!ref.load(reference))return 8;
    Store store(store_create(EVICT_STRICT),store_free);
    if (!store) return 13;
    AceSynthParams p; ace_synth_default_params(&p);
    p.text_encoder_path=emb.c_str();p.dit_path=dit.c_str();p.vae_path=vae.c_str();
    p.adapter_path=*adapter?adapter:nullptr;p.adapter_scale=r.adapter_scale;
    p.use_batch_cfg=false;
    p.vae_chunk=256; // Bound decoder scratch memory while retaining the 64-frame overlap.
    unique_ptr<AceSynth,decltype(&ace_synth_free)> model(ace_synth_load(store.get(),&p),ace_synth_free);
    if(!model)return 4;
    stage=3;
    unique_ptr<AceSynthJob,decltype(&ace_synth_job_free)> job(ace_synth_job_run_dit(model.get(),&r,src.samples.get(),src.length,nullptr,0,ref.samples.get(),ref.length,nullptr,0,1,cancelled,nullptr),ace_synth_job_free);
    if(!job)return 5;
    studio::Curve curve;
    if(r.task_type=="text2music" || r.task_type=="cover" || r.task_type=="cover-nofsq"){
        unique_ptr<yyjson_doc,decltype(&yyjson_doc_free)> doc(yyjson_read(json,strlen(json),0),yyjson_doc_free);
        if(!doc)return 1;
        auto root=yyjson_doc_get_root(doc.get());
        auto value=[root](const char* name,double fallback){
            auto node=yyjson_obj_get(root,name);
            return yyjson_is_num(node)?clamp(yyjson_get_num(node),0.,1.):fallback;
        };
        curve.base={value("morphX",.5),value("morphY",.5),value("morphZ",0.),value("morphWidth",.5)};
        curve.span=clamp(yyjson_get_num(yyjson_obj_get(root,"motionSeconds")),0.,300.);
        auto keys=yyjson_obj_get(root,"motionKeys");
        if(yyjson_arr_size(keys)>301)return 1;
        size_t index,count;yyjson_val *entry;
        yyjson_arr_foreach(keys,index,count,entry){
            if(!yyjson_is_uint(entry)||yyjson_get_uint(entry)>UINT32_MAX)return 1;
            const auto bits=uint32_t(yyjson_get_uint(entry));
            auto part=[bits](unsigned shift){return double((bits>>shift)&255)/255.;};
            curve.keys.push_back({part(24),part(16),part(8),part(0)});
        }
        auto b=yyjson_get_str(yyjson_obj_get(root,"morphCaption"));
        if(b&&*b){
            AceRequest alt=r;alt.caption=b;
            auto second=unique_ptr<AceSynthJob,decltype(&ace_synth_job_free)>(
                ace_synth_job_run_dit(model.get(),&alt,src.samples.get(),src.length,nullptr,0,ref.samples.get(),ref.length,nullptr,0,1,cancelled,nullptr),ace_synth_job_free);
            if(!second||stopFlag)return 11;
            auto &a=job->state;auto &other=second->state;
            if(a.T!=other.T||a.Oc!=other.Oc||a.output.size()!=other.output.size()||
               a.output.size()!=size_t(a.T)*a.Oc)return 12;
            // Same noise, duration and semantic-code grid. X is the global blend,
            // Y bends the per-frame trajectory around X, keeping endpoints exact.
            for(int t=0;t<a.T;t++){
                double u=double(t)/max(1,a.T-1);
                double w=curve.at(double(t)/25.).mix(u);
                for(int c=0;c<a.Oc;c++){
                    auto i=size_t(t)*a.Oc+c;
                    a.output[i]+=float(w)*(other.output[i]-a.output[i]);
                }
            }
        }
    }
    src.samples.reset();
    ref.samples.reset();
    if (stopFlag) return 11;
    stage=4;
    AceAudio audio{};
    bool mp3=false;WavFormat fmt=WAV_S16;
    if(!audio_parse_format(r.output_format.c_str(),mp3,fmt))return 6;
    bool ok=ace_synth_job_run_vae(model.get(),job.get(),&audio,cancelled,nullptr)==0 && audio.samples;
    job.reset(); model.reset(); store.reset();
    if(ok&&!stopFlag){
        curve.space(audio.samples,audio.n_samples);
        ok=audio_write(destination,audio.samples,audio.n_samples,48000,r.mp3_bitrate,fmt);
    } else ok=false;
    ace_audio_free(&audio);
    return ok?0:6;
} catch(...){return 7;}

