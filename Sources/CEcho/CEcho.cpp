#include "CEcho.h"
#include <algorithm>
#include <cmath>
#include "api/echo_canceller3_factory.h"
#include "audio_processing/audio_buffer.h"

struct SuflerEcho {
    webrtc::Environment env;
    webrtc::AudioBuffer playback{16000,1,16000,1,16000,1};
    webrtc::AudioBuffer capture{16000,1,16000,1,16000,1};
    std::unique_ptr<webrtc::EchoControl> control;

    SuflerEcho() {
        webrtc::EchoCanceller3Config config;
        // A 40 ms render lead, with room for AEC3 to track the acoustic path.
        config.delay.default_delay = 9; // 4 ms blocks
        config.filter.initial_state_seconds = 0.5f;
        // Detect interruptions promptly and preserve high-frequency consonants
        // during double-talk, without relaxing far-end-only suppression.
        config.suppressor.dominant_nearend_detection.enr_threshold = 0.75f;
        config.suppressor.dominant_nearend_detection.trigger_threshold = 5;
        config.suppressor.nearend_tuning.mask_hf.enr_transparent = 1.09f;
        config.suppressor.nearend_tuning.mask_hf.enr_suppress = 1.1f;
        config.suppressor.nearend_tuning.max_inc_factor = 2.5f;
        control = webrtc::EchoCanceller3Factory(config).Create(env, 16000, 1, 1);
    }
};

SuflerEcho *sufler_echo_create() {
    try { return new SuflerEcho; } catch (...) { return nullptr; }
}

void sufler_echo_free(SuflerEcho *state) { delete state; }

void sufler_echo_process(SuflerEcho *state, const float *render,
                         const float *mic, float *clean) {
    // WebRTC's internal AudioBuffer contains S16 values represented as floats.
    auto *ref = state->playback.channels()[0];
    auto *in = state->capture.channels()[0];
    for (int i = 0; i < 160; ++i) {
        ref[i] = std::clamp(render[i], -1.f, 1.f) * 32767.f;
        in[i] = std::clamp(mic[i], -1.f, 1.f) * 32767.f;
    }
    state->control->AnalyzeRender(&state->playback);
    state->control->AnalyzeCapture(&state->capture);
    state->control->ProcessCapture(&state->capture, false);
    const auto *out = state->capture.channels_const()[0];
    for (int i = 0; i < 160; ++i) {
        clean[i] = std::isfinite(out[i]) ? std::clamp(out[i] / 32768.f, -1.f, 1.f) : 0;
    }
}
