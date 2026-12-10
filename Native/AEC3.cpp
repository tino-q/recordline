#include "AEC3.h"
#include "modules/audio_processing/include/audio_processing.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <memory>
#include <vector>

namespace {
constexpr int renderRate = 48000;
constexpr int block = renderRate / 100;
constexpr int history = renderRate; // Covers one second of callback skew.
struct Reference { int64_t tick = -1; float left = 0, right = 0; };
}

struct RLAEC {
    rtc::scoped_refptr<webrtc::AudioProcessing> apm{webrtc::AudioProcessingBuilder().Create()};
    std::array<Reference, history> reference{};
    std::vector<float> pending;
    int rate = 0, used = 0;
    int64_t start = 0;
};

RLAEC *rl_aec_create() {
    auto state = std::make_unique<RLAEC>();
    if (!state->apm) { return nullptr; }
    webrtc::AudioProcessing::Config config;
    config.echo_canceller.enabled = true;
    config.echo_canceller.mobile_mode = false; // Desktop EchoCanceller3, not AECM.
    config.pipeline.multi_channel_render = true;
    state->apm->ApplyConfig(config);
    return state.release();
}
void rl_aec_destroy(RLAEC *s) { delete s; }

void rl_aec_render(RLAEC *s, int64_t tick, int frames, const float *left, const float *right, int stride) {
    for (int i = 0; i < frames; ++i) {
        const auto t = tick + i;
        s->reference[static_cast<uint64_t>(t) % history] = {t, left[i * stride], right[i * stride]};
    }
}

int rl_aec_capture(RLAEC *s, int64_t tick, int rate, int frames, const float *mic, float *out, int64_t *first_tick) {
    if (rate < 8000 || rate > 384000 || rate % 100 != 0) { return webrtc::AudioProcessing::kBadSampleRateError; }
    const int n = rate / 100;
    const auto ticks = [rate](int frames) { return std::llround(double(frames) * renderRate / rate); };
    if (s->rate != rate) { s->rate = rate; s->pending.resize(n); s->used = 0; }
    if (s->used && std::abs(tick - (s->start + ticks(s->used))) > 48) { s->used = 0; }
    int consumed = 0, written = 0;
    const webrtc::StreamConfig capture(rate, 1), render(renderRate, 2);
    while (consumed < frames) {
        if (!s->used) { s->start = tick + ticks(consumed); }
        const auto count = std::min(frames - consumed, n - s->used);
        std::copy_n(mic + consumed, count, s->pending.data() + s->used);
        consumed += count;
        s->used += count;
        if (s->used == n) {
            float left[block], right[block];
            for (int i = 0; i < block; ++i) {
                const auto t = s->start + i;
                const auto& ref = s->reference[static_cast<uint64_t>(t) % history];
                left[i] = ref.tick == t ? ref.left : 0;
                right[i] = ref.tick == t ? ref.right : 0;
            }
            const float *channels[] = {left, right};
            int status = s->apm->AnalyzeReverseStream(channels, render);
            if (status != 0) { return status; }
            // Paired by capture time, not dispatch time. AEC3 estimates the acoustic delay.
            status = s->apm->set_stream_delay_ms(0);
            if (status != 0) { return status; }
            const float *input = s->pending.data();
            float *output = out + written;
            status = s->apm->ProcessStream(&input, capture, capture, &output);
            if (status != 0) { return status; }
            if (!written) { *first_tick = s->start; }
            written += n;
            s->used = 0;
        }
    }
    return written;
}
