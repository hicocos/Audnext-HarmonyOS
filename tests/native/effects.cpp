#include "Effects.h"
#include "Pcm.h"

#include <array>
#include <cassert>
#include <cmath>
#include <iostream>
#include <limits>
#include <thread>

using namespace audnext;
constexpr int RATE = 48000;

// Independent electrical test tones only, never written to an output device or asset.
double gain(Effect effect, double frequency, int amplitude = 3500, int polarity = 1)
{
    Effects engine(RATE, 2);
    double input = 0, output = 0;
    for (int i = 0; i < RATE; ++i) {
        auto a = static_cast<int16_t>(amplitude * std::sin(i * 2 * std::acos(-1.0) * frequency / RATE));
        const Sample y = engine.process({a, static_cast<int16_t>(polarity * a)}, effect);
        if (i < RATE / 2) continue;
        input += static_cast<double>(a) * a;
        output += static_cast<double>(y.left) * y.left;
    }
    return std::sqrt(output / input);
}

void presets()
{
    Effects original(RATE, 2);
    for (int i = -32768; i <= 32767; ++i) {
        const Sample x{static_cast<int16_t>(i), static_cast<int16_t>(-1 - i)};
        const Sample out = original.process(x, Effect::Original);
        assert(out.left == x.left && out.right == x.right);
    }
    assert(gain(Effect::Bass, 40) > 1.9);
    assert(gain(Effect::Clear, 2500) > 1.4);
    assert(gain(Effect::Clear, 40) < .4);
    assert(gain(Effect::Quiet, 500, 45) < .25);
    assert(gain(Effect::Level, 500, 300) > 1.5);
    assert(gain(Effect::Level, 500, 28000) < .8);
    assert(gain(Effect::Sleep, 8500) < .47);
    assert(gain(Effect::Focus, 1200, 3000, -1) < .4);
    assert(gain(Effect::Wide, 1200, 3000, -1) > 1.25);
    assert(gain(Effect::Bright, 8500) > 1.42);
    assert(gain(Effect::Warm, 200) > 1.23);
    for (auto mode : {Effect::Live, Effect::Theater, Effect::Valley, Effect::Suspense}) {
        Effects engine(RATE, 1);
        int echoes = 0;
        for (int i = 0; i < RATE; ++i) {
            const auto x = static_cast<int16_t>(i == 500 ? 20000 : 0);
            const auto out = engine.process({x, x}, mode);
            if (i > 800 && std::abs(out.left) > 120) ++echoes;
        }
        assert(echoes >= 2);
    }
    std::cout << "PASS bit-exact bypass, frequency response, linked dynamics and room reflections\n";
}

void transition()
{
    assert(parseEffect("unrecognized") == Effect::Original);
    const std::string names[] = {"original", "bass", "clear", "level", "quiet", "sleep", "focus",
        "bright", "warm", "wide", "live", "theater", "valley", "suspense"};
    for (int rate : {8000, 16000, 22050, 44100, 48000, 96000}) {
        Effects engine(rate, 2);
        for (size_t i = 0; i < std::size(names); ++i) {
            const auto effect = parseEffect(names[i]);
            assert(effect == static_cast<Effect>(i));
            for (int frame = 0; frame < rate / 5; ++frame) {
                const auto value = static_cast<int16_t>((frame & 1) ? 32767 : -32768);
                engine.process({value, -30000}, effect);
            }
            Sample out{};
            for (int frame = 0; frame <= rate / 100; ++frame)
                out = engine.process({-32768, 32767}, Effect::Original);
            assert(out.left == -32768 && out.right == 32767);
        }
    }
    std::cout << "PASS all 13 presets across six sample rates and 10 ms transition back to dry PCM\n";
}

void conversion()
{
    const uint8_t interleaved[] = {0, 128, 255, 127, 2, 0, 255, 255};
    const uint8_t planar[] = {0, 128, 2, 0, 255, 127, 255, 255};
    for (const auto view : {Samples(interleaved, 8, 1, 2), Samples(planar, 8, 6, 2)}) {
        assert(view.frames() == 2);
        assert(view.at(0).left == -32768 && view.at(0).right == 32767);
        assert(view.at(1).left == 2 && view.at(1).right == -1);
        assert(view.at(2).left == 0);
    }
    const float decoded[] = {-1.2f, .5f, 1.3f, std::numeric_limits<float>::quiet_NaN()};
    const Samples view(reinterpret_cast<const uint8_t *>(decoded), sizeof(decoded), 9, 2);
    assert(view.at(0).left == -32768 && view.at(0).right == 32767);
    assert(view.at(1).left == 16384 && view.at(1).right == 0);
    assert(!Samples(nullptr, 9, 6, 1).frames());
    assert(!Samples(interleaved, 7, 1, 2).frames());
    assert(!Samples(planar, 8, 10, 1).frames());
    assert(!Samples(planar, 8, 2, 0).frames());
    std::cout << "PASS packed and planar samples, saturation and invalid buffers\n";
}

void silence()
{
    Silence skip(RATE);
    AudioQueue queue(RATE, 1);
    size_t retained = 0;
    for (int i = 0; i < RATE; ++i) {
        const bool keep = skip.keep({0, 0}, true);
        assert(keep || i >= RATE / 4);
        if (!keep) continue;
        ++retained;
        assert(queue.write({0, 0}, (i+1)*1000000LL/RATE));
    }
    assert(retained == 19200);
    assert(skip.keep({0, 600}, true));
    assert(skip.keep({0, 0}, true));
    assert(queue.write({849, 800}, 1000021));
    assert(queue.buffered() == retained+1);
    std::vector<int16_t> result(retained+40, -1);
    assert(queue.render(result.data(), result.size()) == retained+1);
    assert(queue.position() == 1000021 && result[retained] == 849 && result.back() == 0);
    for (int i = 0; i < RATE; ++i) assert(skip.keep({0, 0}, false));
    std::cout << "PASS short pauses preserved, long silence reduced, media position accurate after skip\n";
}

void streaming()
{
    constexpr int total = 500000;
    AudioQueue queue(1793, 2);
    std::thread decoder([&] {
        for (int i = 1; i <= total; ++i) {
            const Sample value{static_cast<int16_t>(i), static_cast<int16_t>(-i)};
            while (!queue.write(value, i)) std::this_thread::yield();
        }
    });
    std::array<int16_t, 960> data{};
    int consumed = 0;
    while (consumed < total) {
        const auto count = queue.render(data.data(), 480);
        for (size_t i = 0; i < count; ++i) {
            ++consumed;
            assert(data[i*2] == static_cast<int16_t>(consumed));
            assert(data[i*2+1] == static_cast<int16_t>(-consumed));
        }
        assert(queue.position() == consumed);
    }
    decoder.join();
    assert(!queue.buffered());
    std::cout << "PASS 500000 frames concurrently decoded and rendered in order\n";
}

void levels()
{
    AudioQueue meter(12, 2);
    for (int i = 0; i < 8; ++i) assert(meter.write({-16384,16384}, i + 1));
    std::array<int16_t,16> out{};
    assert(meter.render(out.data(), 3, 2) == 3);
    assert(meter.render(out.data() + 6, 5, 2) == 5);
    assert(meter.levels() == 0x80808080ULL);
    for (size_t i = 0; i < out.size(); ++i) assert(out[i] == (i % 2 ? 16384 : -16384));
    meter.render(out.data(), 1);
    assert(!meter.levels() && meter.position() == 8);
    std::cout << "PASS optional RMS windows preserve rendered samples and position\n";
}

int main()
{
    levels();
    presets();
    transition();
    conversion();
    silence();
    streaming();
}
