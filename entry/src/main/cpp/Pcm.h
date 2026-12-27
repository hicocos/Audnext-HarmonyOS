#pragma once

#include "Effects.h"
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <vector>

namespace audnext {

// Interleaved and planar formats from OH_BitsPerSample, normalized to signed interleaved PCM.
class Samples final {
public:
    Samples(const uint8_t *source, size_t bytes, int format, int channels);
    size_t frames() const { return frames_; }
    Sample at(size_t i) const;

private:
    int16_t value(size_t i) const;
    const uint8_t *data_;
    int layout_;
    bool planar_;
    int channels_;
    size_t frames_ = 0;
};

// Exactly one writer (decoder) and one reader (system audio callback). Source timestamps
// travel with their samples so skipped silence never shifts chapter boundaries.
class AudioQueue final {
public:
    AudioQueue(size_t capacity, int channels);
    size_t buffered() const;
    bool write(Sample sample, int64_t positionUs);
    size_t render(int16_t *target, size_t frames, size_t meterWindow = 0);
    uint64_t levels() const { return levels_.load(std::memory_order_relaxed); }
    int64_t position() const { return positionUs_.load(std::memory_order_acquire); }

private:
    struct Entry {
        Sample sample;
        int64_t position;
    };
    std::vector<Entry> ring_;
    const int channels_;
    std::atomic<uint64_t> head_{0}, tail_{0};
    std::atomic<int64_t> positionUs_{0};
    // Only the renderer touches the partial RMS window. Inspection reads
    // the eight finished bytes without touching the source audio.
    uint64_t squares_ = 0;
    size_t samples_ = 0;
    std::atomic<uint64_t> levels_{0};
};
} // namespace audnext
