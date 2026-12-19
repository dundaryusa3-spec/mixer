#pragma once
#include <stdint.h>
#ifdef __APPLE__
#include <AudioToolbox/AudioToolbox.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct SCDevice SCDevice;
typedef struct {
    uint64_t rendered, missing, underruns, tapDrops, invalidBuffers, maxTicks;
    uint32_t queued;
    float peak;
} SCStats;
SCDevice *sc_create(double sampleRate);
void sc_destroy(SCDevice *);
void sc_gain(SCDevice *, float linear);
// One interleaved stereo producer. Returns accepted stereo frames.
uint32_t sc_push(SCDevice *, const float *, uint32_t frames);
uint32_t sc_tracks(SCDevice*,const float *interleaved8,uint32_t frames);
void sc_channel(SCDevice*,uint32_t channel,float level,float pan,float send);
void sc_color(SCDevice*,float x,float y);
// All controls are normalized. z=0 and width=0.5 match sc_color(x,y).
void sc_morph(SCDevice*,float x,float y,float z,float width);
// Dedicated offline device only. Writes 1..512 stereo frames, including underrun
// fade/silence. Returns frames consumed or 0 for invalid arguments.
uint32_t sc_offline(SCDevice*,float *outInterleavedStereo,uint32_t frames);
int sc_edit(float* dry,const float* wet,int frames,int start,int end,int fade,float low,float high,float hz);
int sc_voice(float* stereo,int frames,float pitch,float formant);
uint32_t sc_space(SCDevice *);
SCStats sc_stats(SCDevice *);
#ifdef __APPLE__
// Install before AudioUnitInitialize, remove by stopping and disposing the unit.
OSStatus sc_install(SCDevice *, AudioUnit);
double sc_ticks_us(uint64_t ticks);
typedef struct SCAnalyzer SCAnalyzer;
SCAnalyzer *sc_analyzer_create(void);
void sc_analyzer_destroy(SCAnalyzer *);
// Single consumer. Output 1025 relative amplitudes and 1024 waveform pairs.
int sc_spectrum(SCDevice *, SCAnalyzer *, float *magnitudes, float *wave, uint64_t *endingFrame);
#endif
#ifdef __cplusplus
}
#endif
