#include "Pcm.h"
#include <algorithm>
#include <cmath>
#include <cstring>

namespace audnext {

Samples::Samples(const uint8_t *source, size_t bytes, int format, int channels)
    : data_(source), layout_(format % 5), planar_(format >= 5), channels_(channels)
{
    if (!source || format < 0 || format > 9 || channels < 1 || channels > 2) return;
    const size_t stride = static_cast<size_t>(std::min(4, layout_ + 1)) * channels;
    if (bytes % stride == 0) frames_ = bytes / stride;
}

int16_t Samples::value(size_t i) const
{
    if (layout_ == 0) return static_cast<int16_t>((static_cast<int>(data_[i]) - 128) * 256);
    if (layout_ == 4) {
        float sample;
        std::memcpy(&sample, data_ + 4 * i, sizeof(sample));
        if (!std::isfinite(sample)) return 0;
        return static_cast<int16_t>(std::lround(std::clamp(sample * 32768.0f, -32768.0f, 32767.0f)));
    }
    const size_t end = (i + 1) * (layout_ + 1);
    return static_cast<int16_t>((static_cast<uint16_t>(data_[end - 1]) << 8) | data_[end - 2]);
}

Sample Samples::at(size_t i) const
{
    if (i >= frames_) return {0, 0};
    if (channels_ == 1) return {value(i), value(i)};
    return planar_ ? Sample{value(i), value(i + frames_)} : Sample{value(i * 2), value(i * 2 + 1)};
}

AudioQueue::AudioQueue(size_t capacity, int channels)
    : ring_(std::max<size_t>(1, capacity)), channels_(channels == 2 ? 2 : 1) {}

size_t AudioQueue::buffered() const
{
    const auto tail = tail_.load(std::memory_order_acquire);
    return std::min<size_t>(ring_.size(), head_.load(std::memory_order_acquire) - tail);
}

bool AudioQueue::write(Sample sample, int64_t positionUs)
{
    const auto head = head_.load(std::memory_order_relaxed);
    if (head - tail_.load(std::memory_order_acquire) >= ring_.size()) return false;
    ring_[head % ring_.size()] = {sample, positionUs};
    head_.store(head + 1, std::memory_order_release);
    return true;
}

size_t AudioQueue::render(int16_t *target, size_t frames, size_t meterWindow)
{
    const auto tail = tail_.load(std::memory_order_relaxed);
    const size_t ready = std::min<size_t>(frames, head_.load(std::memory_order_acquire) - tail);
    int64_t position = 0;
    if (!meterWindow && (samples_ || levels_.load(std::memory_order_relaxed))) {
        samples_ = 0;
        squares_ = 0;
        levels_.store(0, std::memory_order_relaxed);
    }
    for (size_t i = 0; i < ready; ++i) {
        const auto &entry = ring_[(tail + i) % ring_.size()];
        *target++ = entry.sample.left;
        if (channels_ == 2) *target++ = entry.sample.right;
        position = entry.position;
        if (meterWindow) {
            const int left = entry.sample.left;
            const int right = entry.sample.right;
            squares_ += static_cast<uint64_t>(left * left);
            if (channels_ == 2) squares_ += static_cast<uint64_t>(right * right);
            if (++samples_ >= meterWindow) {
                const auto rms = std::sqrt(static_cast<double>(squares_) / (samples_ * channels_));
                const auto value = static_cast<uint64_t>(std::min(255.0, rms * (255.0 / 32768.0) + 0.5));
                const auto previous = levels_.load(std::memory_order_relaxed);
                levels_.store((previous << 8) | value, std::memory_order_relaxed);
                squares_ = 0;
                samples_ = 0;
            }
        }
    }
    if (ready) {
        positionUs_.store(position, std::memory_order_release);
        tail_.store(tail + ready, std::memory_order_release);
    }
    if (frames > ready) std::fill_n(target, (frames - ready) * channels_, int16_t{0});
    return ready;
}

} // namespace audnext
