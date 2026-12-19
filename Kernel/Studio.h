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
