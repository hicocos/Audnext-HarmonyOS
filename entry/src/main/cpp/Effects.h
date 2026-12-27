#pragma once

#include <cstdint>
#include <memory>
#include <string>

namespace audnext {

enum class Effect { Original, Bass, Clear, Level, Quiet, Sleep, Focus, Bright, Warm, Wide, Live, Theater, Valley, Suspense };
Effect parseEffect(const std::string &key);

struct Sample {
    int16_t left;
    int16_t right;
};

class Preset;

// Used only by the decode worker. The system audio callback consumes ready-to-play PCM.
class Effects final {
public:
    Effects(int sampleRate, int channels);
    ~Effects();
    Sample process(Sample sample, Effect selection);

private:
    const int rate_;
    const bool stereo_;
    const int ramp_;
    int wet_ = 0;
    std::unique_ptr<Preset> preset_;
};

class Silence final {
public:
    explicit Silence(int rate);
    bool keep(Sample sample, bool enabled);

private:
    const int minimum_;
    const int interval_;
    int quiet_ = 0;
    int phase_ = 0;
};

} // namespace audnext
