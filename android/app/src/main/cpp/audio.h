#pragma once
#include <aaudio/AAudio.h>
#include <atomic>
#include <mutex>
#include <vector>

/// All sound is synthesised: continuous wind and carving, plus short effects. A port of App/Audio.swift.
class Audio {
public:
    enum Effect { tick, go, jump, land, crash, fish, finish, power, whoosh, count };
    ~Audio() { stop(); }
    void start(); void stop();
    void update(float speed, float slip, float ice, bool airborne);
    void play(Effect, float volume = 1);
    /// Reopens the stream after headphones are plugged in or removed. Cheap; called every frame.
    void tend();
private:
    struct Voice { const std::vector<float> *sound = nullptr; size_t at = 0; float volume = 1; } voices[8]; int nextVoice = 0;
    std::vector<float> sounds[count]; int rate = 0; AAudioStream *stream = nullptr; std::mutex lock; std::atomic<bool> lost{false};
    std::atomic<float> wind{0}, carve{0}, bright{0.1f}, icy{0};         // written by the game, smoothed by the audio thread
    std::atomic<uint32_t> written{0}; uint32_t read = 0; std::atomic<uint32_t> queue[16]{};
    uint32_t seed = 12345; float low = 0, low2 = 0, hiss = 0, w = 0, c = 0, b = 0.1f, phase = 0;
    void open(); void render(); void fill(float *out, int frames, int channels);
};
