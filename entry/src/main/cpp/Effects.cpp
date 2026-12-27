// The preset names, filter responses and 10 ms wet/dry transition follow Audnext Android 0.0.32.
#include "Effects.h"

#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <vector>

namespace audnext {

Effect parseEffect(const std::string &key)
{
    static const char *const names[] = { "original", "bass", "clear", "level", "quiet", "sleep", "focus",
        "bright", "warm", "wide", "live", "theater", "valley", "suspense" };
    for (size_t i = 0; i < std::size(names); ++i) {
        if (key == names[i]) return static_cast<Effect>(i);
    }
    return Effect::Original;
}

namespace {
constexpr double PI = 3.14159265358979323846;

class Filter final {
public:
    Filter(double b0, double b1, double b2, double a0, double a1, double a2)
        : b0_(b0/a0), b1_(b1/a0), b2_(b2/a0), a1_(a1/a0), a2_(a2/a0) {}

    double run(double in)
    {
        const double out = in * b0_ + z1_;
        z1_ = in * b1_ - out * a1_ + z2_;
        z2_ = in * b2_ - out * a2_;
        return out;
    }

private:
    double b0_, b1_, b2_, a1_, a2_;
    double z1_ = 0, z2_ = 0;
};

Filter highPass(int rate, double hz)
{
    const double angle = 2 * PI * hz / rate;
    const double a = std::sin(angle) / std::sqrt(2.0);
    const double c = std::cos(angle);
    return { (1 + c) / 2, -1 - c, (1 + c) / 2, 1 + a, -2 * c, 1 - a };
}

Filter peak(int rate, double hz, double db)
{
    const double angle = 2 * PI * hz / rate;
    const double alpha = std::sin(angle) / 1.6;
    const double a = std::pow(10.0, db / 40);
    const double c = -2 * std::cos(angle);
    return { 1 + alpha * a, c, 1 - alpha * a, 1 + alpha / a, c, 1 - alpha / a };
}

Filter shelf(int rate, double hz, double lowDb, double highDb)
{
    const double k = std::tan(PI * std::min(hz, rate * .38) / rate);
    const double low = k * std::pow(10.0, lowDb / 20);
    const double high = std::pow(10.0, highDb / 20);
    return { low + high, low - high, 0, 1 + k, k - 1, 0 };
}

struct Delay {
    std::vector<float> samples;
    size_t cursor = 0;
    double tap = 0;
};

class Channel final {
public:
    Channel(Effect effect, int rate, bool right)
    {
        const auto room = [&](double wet, double feedback, std::initializer_list<int> delays) {
            wet_ = wet;
            feedback_ = feedback;
            damping_ = 1 - std::exp(-2 * PI * 4100 / rate);
            for (const int ms : delays) {
                const auto frames = static_cast<size_t>(std::lround(rate * (ms + (right ? 1.7 : 0)) / 1000));
                lines_.push_back({ std::vector<float>(std::max<size_t>(frames, 1)) });
            }
        };
        switch (effect) {
            case Effect::Bass: filters_ = {shelf(rate, 145, 7, 0)}; break;
            case Effect::Clear:
                filters_ = {highPass(rate, 85), peak(rate, 290, -2.4), peak(rate, 2550, 3.6)};
                break;
            case Effect::Quiet: filters_ = {highPass(rate, 70)}; break;
            case Effect::Sleep: filters_ = {shelf(rate, 2400, 0, -9)}; break;
            case Effect::Focus:
                filters_ = {highPass(rate, 125), peak(rate, 1800, 2.6), shelf(rate, 5200, 0, -5)};
                break;
            case Effect::Bright: filters_ = {shelf(rate, 3700, 0, 5)}; break;
            case Effect::Warm: filters_ = {peak(rate, 205, 3.2), shelf(rate, 3100, 0, -3.5)}; break;
            case Effect::Wide: room(.13, 0, {13, 19}); break;
            case Effect::Live: room(.25, .28, {11, 17, 23, 31}); break;
            case Effect::Theater: room(.32, .67, {37, 43, 53, 61}); break;
            case Effect::Valley: room(.36, .42, {163, 241}); break;
            case Effect::Suspense:
                filters_ = {shelf(rate, 680, 2, -4)};
                room(.29, .57, {73, 127, 181});
                break;
            default: break;
        }
    }

    double run(double value)
    {
        for (auto &filter : filters_) value = filter.run(value);
        if (lines_.empty()) return value;
        double sum = 0;
        for (auto &line : lines_) {
            line.tap += (line.samples[line.cursor] - line.tap) * damping_;
            sum += line.tap;
        }
        const double mean = sum / lines_.size();
        for (auto &line : lines_) {
            line.samples[line.cursor] = static_cast<float>(value + feedback_ * (2 * mean - line.tap));
            if (++line.cursor == line.samples.size()) line.cursor = 0;
        }
        return value * (1 - wet_ * .35) + wet_ * mean;
    }

private:
    double wet_ = 0, feedback_ = 0, damping_ = 0;
    std::vector<Filter> filters_;
    std::vector<Delay> lines_;
};

int16_t mix(double dry, double processed, double wet)
{
    const double excess = std::abs(processed) - .84;
    const double limited = excess <= 0 ? processed :
        std::copysign(.84 + .16 * excess / (.16 + excess), processed);
    return static_cast<int16_t>(std::clamp(std::lround((dry + wet * (limited - dry)) * 32768), -32768L, 32767L));
}

} // namespace

class Preset final {
public:
    const Effect effect;

    Preset(Effect selection, int rate, bool stereo)
        : effect(selection), left_(selection, rate, false),
          right_(stereo ? std::make_unique<Channel>(selection, rate, true) : nullptr),
          release_(std::exp(-1.0 / (rate * .12))), attack_(1 - std::exp(-1.0 / (rate * .002))),
          recovery_(1 - std::exp(-1.0 / (rate * .07))) {}

    Sample run(Sample input, double wet)
    {
        const double left = input.left / 32768.0;
        const double right = right_ ? input.right / 32768.0 : left;
        const double width = effect == Effect::Focus ? .26 : effect == Effect::Wide ? 1.5 : 1;
        const double side = (left - right) * .5 * (width - 1);
        const double a = left_.run(left + side);
        const double b = right_ ? right_->run(right - side) : a;
        const double gain = dynamics(std::max(std::abs(a), std::abs(b)));
        return {mix(left, a * gain, wet), mix(right, b * gain, wet)};
    }

private:
    double dynamics(double peak)
    {
        if (effect != Effect::Level && effect != Effect::Sleep && effect != Effect::Quiet) return 1;
        envelope_ = std::max(peak, envelope_ * release_);
        double target = std::min(1.8, .7 / (.3 + envelope_));
        if (effect == Effect::Sleep) target = std::min(.83, .45 / (.29 + envelope_));
        if (effect == Effect::Quiet) target = .2 + .8 * std::clamp((envelope_ - .002) / .011, 0.0, 1.0);
        const bool fast = effect == Effect::Quiet ? target > gain_ : target < gain_;
        gain_ += (target - gain_) * (fast ? attack_ : recovery_);
        return gain_;
    }

    Channel left_;
    std::unique_ptr<Channel> right_;
    double release_, attack_, recovery_, envelope_ = 0, gain_ = 1;
};

Effects::Effects(int rate, int channels) : rate_(rate), stereo_(channels == 2), ramp_(std::max(1, rate / 100)) {}
Effects::~Effects() = default;

Sample Effects::process(Sample input, Effect selection)
{
    if (!preset_) {
        if (selection == Effect::Original) return input;
        preset_ = std::make_unique<Preset>(selection, rate_, stereo_);
    }
    wet_ = preset_->effect == selection ? std::min(wet_ + 1, ramp_) : wet_ - 1;
    const Sample out = preset_->run(input, static_cast<double>(wet_) / ramp_);
    if (!wet_) preset_.reset();
    return out;
}

Silence::Silence(int rate) : minimum_(rate / 4), interval_(std::max(1, rate / 100)) {}

bool Silence::keep(Sample sample, bool enabled)
{
    if (!enabled || std::max(std::abs(static_cast<int>(sample.left)), std::abs(static_cast<int>(sample.right))) > 96) {
        quiet_ = phase_ = 0;
        return true;
    }
    if (quiet_ < minimum_) {
        ++quiet_;
        return true;
    }
    // Retain one ten-millisecond block in five. This leaves natural pauses and bounds
    // the amount of audio decoded per output frame, even on a completely silent track.
    if (++phase_ == interval_ * 5) phase_ = 0;
    return phase_ >= interval_ * 4;
}

} // namespace audnext
