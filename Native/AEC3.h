#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
struct RLAEC;
struct RLAEC *rl_aec_create(void);
void rl_aec_destroy(struct RLAEC *aec);
// System audio: 48 kHz float PCM. Both timestamps use 48 kHz capture-clock ticks.
void rl_aec_render(struct RLAEC *aec, int64_t tick, int frames, const float *left, const float *right, int stride);
// Output capacity must be at least frames + rate/100. Returns frames written or a negative APM error.
int rl_aec_capture(struct RLAEC *aec, int64_t tick, int rate, int frames, const float *mic, float *out, int64_t *first_tick);
#ifdef __cplusplus
}
#endif
