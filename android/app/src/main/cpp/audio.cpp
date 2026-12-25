#include "audio.h"
#include "vec.h"

void Audio::start() { std::lock_guard g(lock); if (!stream) open(); }
void Audio::stop() { std::lock_guard g(lock); if (stream) { AAudioStream_requestStop(stream); AAudioStream_close(stream); stream = nullptr; } }
void Audio::tend() { if (lost.exchange(false)) { stop(); start(); } }

void Audio::open() {
    AAudioStreamBuilder *build; if (AAudio_createStreamBuilder(&build) != AAUDIO_OK) return;
    AAudioStreamBuilder_setFormat(build, AAUDIO_FORMAT_PCM_FLOAT); AAudioStreamBuilder_setChannelCount(build, 2); AAudioStreamBuilder_setPerformanceMode(build, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    AAudioStreamBuilder_setUsage(build, AAUDIO_USAGE_GAME); AAudioStreamBuilder_setContentType(build, AAUDIO_CONTENT_TYPE_SONIFICATION);
    AAudioStreamBuilder_setDataCallback(build, [](AAudioStream *s, void *me, void *data, int32_t frames) -> aaudio_data_callback_result_t {
        static_cast<Audio *>(me)->fill(static_cast<float *>(data), frames, AAudioStream_getChannelCount(s)); return AAUDIO_CALLBACK_RESULT_CONTINUE; }, this);
    AAudioStreamBuilder_setErrorCallback(build, [](AAudioStream *, void *me, aaudio_result_t) { static_cast<Audio *>(me)->lost = true; }, this);
    if (AAudioStreamBuilder_openStream(build, &stream) != AAUDIO_OK) stream = nullptr;
    AAudioStreamBuilder_delete(build); if (!stream) return;
    int now = AAudioStream_getSampleRate(stream); for (auto &v : voices) v = {}; read = written; if (now != rate) { rate = now; render(); }
    AAudioStream_setBufferSizeInFrames(stream, AAudioStream_getFramesPerBurst(stream) * 2); AAudioStream_requestStart(stream);
}

void Audio::update(float speed, float slip, float ice, bool airborne) {
    float s = clamp(speed / 32, 0, 1); wind = s * s * 0.30f + s * 0.03f; bright = 0.03f + s * 0.16f; icy = ice;
    carve = airborne ? 0 : std::min(1.f, speed / 9) * (0.035f + std::min(slip, 9.f) * 0.030f);
}
void Audio::play(Effect e, float volume) { uint32_t n = written; queue[n % 16] = uint32_t(e) << 16 | uint32_t(clamp(volume, 0, 1) * 65535); written = n + 1; }

void Audio::fill(float *out, int frames, int channels) {
    for (uint32_t end = written; read != end; read++) { uint32_t q = queue[read % 16]; voices[nextVoice] = {&sounds[q >> 16], 0, float(q & 0xffff) / 65535}; nextVoice = (nextVoice + 1) % 8; }
    float tw = wind, tc = carve, tb = bright, ice = icy, k = 44100.f / float(rate);
    for (int i = 0; i < frames; i++) {
        seed = seed * 1664525u + 1013904223u; float white = float(int32_t(seed)) / 2147483648.f;
        w += (tw - w) * 0.0004f * k; c += (tc - c) * 0.0016f * k; b += (tb - b) * 0.0004f * k; phase += 0.000021f * k; if (phase > 1) phase -= 1;
        low += (white - low) * b; low2 += (low - low2) * b; hiss += (white - hiss) * (0.32f - 0.18f * ice);
        float gust = 1 + 0.25f * std::sin(phase * 6.2832f) * std::sin(phase * 18.85f), mix = std::tanh(low2 * w * gust * 3.4f + (white - hiss) * c * (0.55f - 0.3f * ice));
        for (auto &v : voices) if (v.sound) { mix += (*v.sound)[v.at] * v.volume; if (++v.at >= v.sound->size()) v.sound = nullptr; }
        mix = clamp(mix, -1, 1); for (int j = 0; j < channels; j++) *out++ = mix;
    }
}

void Audio::render() {
    auto make = [&](Effect e, float seconds, auto f) {
        int n = int(seconds * float(rate)); auto &s = sounds[e]; s.resize(n); uint32_t r = 99 + e;
        for (int i = 0; i < n; i++) { r = r * 1664525u + 1013904223u; float t = float(i) / float(rate); s[i] = f(t, float(int32_t(r)) / 2147483648.f) * std::min(1.f, float(n - i) / 400) * std::min(1.f, float(i) / 60); }
    };
    auto tone = [](float turns) { return std::sin(2 * PI * std::fmod(turns, 1.f)); };
    auto bell = [&](float t, float f, float start, float decay) {
        if (t < start) return 0.f; float u = t - start;
        return (tone(f * u) + 0.35f * tone(f * 2.01f * u) * std::exp(-u * 9) + 0.12f * tone(f * 3.98f * u) * std::exp(-u * 16)) * std::exp(-u * decay);
    };
    float lp = 0, k = 44100.f / float(rate); auto pass = [&](float x, float a) { lp += (x - lp) * a * k; return lp; };
    make(tick, 0.25f, [&](float t, float) { return bell(t, 660, 0, 16) * 0.3f; });
    make(go, 0.7f, [&](float t, float) { return (bell(t, 990, 0, 6) + bell(t, 1320, 0, 7)) * 0.22f; });
    make(fish, 0.5f, [&](float t, float) { return (bell(t, 1174.7f, 0, 13) + bell(t, 1760, 0.055f, 9)) * 0.17f; });
    make(jump, 0.3f, [&](float t, float x) { return pass(x, 0.08f + t * 0.9f) * std::exp(-t * 11) * 0.8f + tone(190 * t + 330 * t * t) * std::exp(-t * 13) * 0.16f; }); lp = 0;
    make(land, 0.4f, [&](float t, float x) { return tone(85 * t - 60 * t * t) * std::exp(-t * 15) * 0.8f + pass(x, 0.10f) * std::exp(-t * 9) * 1.5f; }); lp = 0;
    make(crash, 0.6f, [&](float t, float x) { return tone(120 * t - 70 * t * t) * std::exp(-t * 11) * 0.8f + pass(x, 0.24f) * std::exp(-t * 7) * 1.3f; }); lp = 0;
    make(power, 0.8f, [&](float t, float) { return (bell(t, 587.33f, 0, 7) + bell(t, 880, 0.06f, 7) + bell(t, 1174.7f, 0.12f, 7)) * 0.16f; });
    make(whoosh, 0.45f, [&](float t, float x) { float a = std::sin(std::min(1.f, t / 0.45f) * PI); return pass(x, 0.05f + 0.5f * a) * a * 0.35f; });
    make(finish, 1.8f, [&](float t, float) { return (bell(t, 523.25f, 0, 3) + bell(t, 659.25f, 0.11f, 3) + bell(t, 783.99f, 0.22f, 3) + bell(t, 1046.5f, 0.33f, 3)) * 0.15f; });
}
