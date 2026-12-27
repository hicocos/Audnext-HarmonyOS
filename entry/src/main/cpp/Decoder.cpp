#include "Decoder.h"
#include "Pcm.h"
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avdemuxer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avsource.h>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostreambuilder.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <condition_variable>
#include <cstring>
#include <deque>
#include <fcntl.h>
#include <mutex>
#include <thread>
#include <unistd.h>

namespace audnext {
namespace {
using namespace std::chrono_literals;
using Format = std::unique_ptr<OH_AVFormat, decltype(&OH_AVFormat_Destroy)>;
using Clock = std::chrono::steady_clock;
std::atomic<int> workers{0};

struct Packet {
    uint32_t id;
    OH_AVBuffer *buffer;
};

bool localAddress(const std::string &uri)
{
    constexpr char prefix[] = "http://127.0.0.1:";
    if (uri.find(prefix) != 0) return false;
    const auto slash = uri.find('/', sizeof(prefix) - 1);
    if (slash == std::string::npos || slash < sizeof(prefix) || slash > sizeof(prefix) + 4) return false;
    for (auto i = sizeof(prefix) - 1; i < slash; ++i) {
        if (uri[i] < '0' || uri[i] > '9') return false;
    }
    return uri.find("..", slash) == std::string::npos &&
        uri.find_first_not_of("/abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.", slash) ==
            std::string::npos;
}

class Stream final : public Decoder {
public:
    Stream(std::string uri, int fd, int64_t length, int64_t offset)
        : uri_(std::move(uri)), fd_(fd), length_(length), seekUs_(offset * 1000) {}

    ~Stream() override
    {
        if (fd_ >= 0) ::close(fd_);
    }

    void run();
    void stop() override;
    bool configure(const Configuration &options) override;
    bool play(bool audible) override;
    AudioState inspect(bool meter) override;

private:
    std::string uri_;
    const int fd_;
    const int64_t length_, seekUs_;
    int64_t originUs_ = 0, nextFrame_ = -1;
    int32_t track_ = -1, rate_ = 0, channels_ = 0;
    OH_AVSource *source_ = nullptr;
    OH_AVDemuxer *demux_ = nullptr;
    OH_AVCodec *codec_ = nullptr;
    OH_AudioRenderer *renderer_ = nullptr;
    std::unique_ptr<Effects> effects_;
    std::unique_ptr<Silence> silence_;
    std::unique_ptr<AudioQueue> audio_;
    std::atomic<int> format_{SAMPLE_S16LE};
    std::atomic<Effect> effect_{Effect::Original};
    std::atomic<bool> skip_{false}, configured_{false}, closed_{false}, failed_{false}, muted_{true};
    std::atomic<bool> ready_{false}, done_{false}, starved_{false};
    std::atomic<unsigned int> interrupts_{0};
    std::atomic<bool> meter_{false};
    std::atomic<int64_t> drainedAt_{0};
    std::mutex packets_, control_;
    std::condition_variable available_;
    std::deque<Packet> inputs_, outputs_;
    bool started_ = false, inputEnd_ = false;
    float speed_ = 1, volume_ = 1;

    bool prepare();
    bool startCodec(OH_AVFormat *format, const char *mime);
    bool setupOutput();
    bool raw();
    bool decode();
    bool process(OH_AVBuffer *buffer);
    void shutdown();
    bool cancelled() const { return closed_ || failed_; }
    void error();
    void enqueue(bool output, Packet packet);
    int32_t write(void *target, int32_t length);
};

int64_t nowMillis()
{
    return std::chrono::duration_cast<std::chrono::milliseconds>(Clock::now().time_since_epoch()).count();
}

void Stream::stop()
{
    closed_ = true;
    muted_ = true;
    available_.notify_all();
}

void Stream::error()
{
    failed_ = true;
    available_.notify_all();
}

bool Stream::configure(const Configuration &options)
{
    if (cancelled()) return false;
    effect_ = options.effect;
    skip_ = options.skipSilence;
    std::lock_guard<std::mutex> guard(control_);
    if (renderer_ && ((speed_ != options.speed && OH_AudioRenderer_SetSpeed(renderer_, options.speed) != AUDIOSTREAM_SUCCESS) ||
        (volume_ != options.volume && OH_AudioRenderer_SetVolume(renderer_, options.volume) != AUDIOSTREAM_SUCCESS))) {
        return false;
    }
    speed_ = options.speed;
    volume_ = options.volume;
    configured_ = true;
    available_.notify_all();
    return true;
}

bool Stream::play(bool audible)
{
    std::lock_guard<std::mutex> guard(control_);
    if (!ready_ || cancelled() || !renderer_) return false;
    OH_AudioStream_State state = AUDIOSTREAM_STATE_INVALID;
    if (OH_AudioRenderer_GetCurrentState(renderer_, &state) != AUDIOSTREAM_SUCCESS) return false;
    muted_ = !audible;
    if (audible) {
        available_.notify_all();
        return state == AUDIOSTREAM_STATE_RUNNING || OH_AudioRenderer_Start(renderer_) == AUDIOSTREAM_SUCCESS;
    }
    if (state != AUDIOSTREAM_STATE_RUNNING) return true;
    return OH_AudioRenderer_Pause(renderer_) == AUDIOSTREAM_SUCCESS;
}

AudioState Stream::inspect(bool meter)
{
    AudioState result;
    meter_.store(meter, std::memory_order_relaxed);
    result.events = interrupts_.exchange(0);
    if (cancelled()) result.status = AudioState::Error;
    else if (ready_) {
        result.position = std::max(seekUs_, audio_->position()) / 1000;
        if (meter) result.levels = audio_->levels();
        const auto ended = drainedAt_.load();
        if (ended > 0 && nowMillis() - ended >= 160) result.status = AudioState::Completed;
        else if (starved_ && !done_) result.status = AudioState::Buffering;
        else result.status = AudioState::Ready;
    }
    return result;
}

// Real-time path: no allocations, locks, network operations, decoder calls or ArkTS callbacks.
int32_t Stream::write(void *target, int32_t length)
{
    if (!target || length <= 0) return 0;
    if (muted_ || cancelled() || length % (channels_ * 2) != 0) {
        std::memset(target, 0, length);
        return 0;
    }
    const size_t frames = static_cast<size_t>(length / (channels_ * 2));
    if (starved_ && !done_ && audio_->buffered() < static_cast<size_t>(rate_ / 6)) {
        std::memset(target, 0, length);
        return 0;
    }
    const size_t window = meter_.load(std::memory_order_relaxed) ? static_cast<size_t>(rate_ / 40) : 0;
    const size_t read = audio_->render(static_cast<int16_t *>(target), frames, window);
    starved_ = read < frames && !done_;
    if (done_ && !audio_->buffered() && !drainedAt_.load()) drainedAt_ = nowMillis();
    return 0;
}

bool Stream::setupOutput()
{
    OH_AudioStreamBuilder *builder = nullptr;
    if (OH_AudioStreamBuilder_Create(&builder, AUDIOSTREAM_TYPE_RENDERER) != AUDIOSTREAM_SUCCESS) return false;
    std::unique_ptr<OH_AudioStreamBuilder, decltype(&OH_AudioStreamBuilder_Destroy)> release(builder,
        OH_AudioStreamBuilder_Destroy);
    OH_AudioRenderer_Callbacks callbacks{};
    callbacks.OH_AudioRenderer_OnWriteData = [](OH_AudioRenderer *, void *user, void *data, int32_t size) {
        return static_cast<Stream *>(user)->write(data, size);
    };
    callbacks.OH_AudioRenderer_OnStreamEvent = [](OH_AudioRenderer *, void *, OH_AudioStream_Event) { return 0; };
    callbacks.OH_AudioRenderer_OnInterruptEvent = [](OH_AudioRenderer *, void *user, OH_AudioInterrupt_ForceType,
                                                     OH_AudioInterrupt_Hint hint) {
        auto self = static_cast<Stream *>(user);
        if (hint == AUDIOSTREAM_INTERRUPT_HINT_STOP || hint == AUDIOSTREAM_INTERRUPT_HINT_PAUSE) self->muted_ = true;
        if (hint >= AUDIOSTREAM_INTERRUPT_HINT_RESUME && hint <= AUDIOSTREAM_INTERRUPT_HINT_UNDUCK) {
            self->interrupts_.fetch_or(1U << hint);
        }
        return 0;
    };
    callbacks.OH_AudioRenderer_OnError = [](OH_AudioRenderer *, void *user, OH_AudioStream_Result) {
        static_cast<Stream *>(user)->error();
        return 0;
    };
    auto device = [](OH_AudioRenderer *, void *user, OH_AudioStream_DeviceChangeReason reason) {
        if (reason == REASON_OLD_DEVICE_UNAVAILABLE) {
            auto self = static_cast<Stream *>(user);
            self->muted_ = true;
            self->interrupts_.fetch_or(64U);
        }
    };
    if (OH_AudioStreamBuilder_SetSamplingRate(builder, rate_) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetChannelCount(builder, channels_) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetSampleFormat(builder, AUDIOSTREAM_SAMPLE_S16LE) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetEncodingType(builder, AUDIOSTREAM_ENCODING_TYPE_RAW) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetRendererInfo(builder, AUDIOSTREAM_USAGE_AUDIOBOOK) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetRendererInterruptMode(builder, AUDIOSTREAM_INTERRUPT_MODE_INDEPENDENT) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetRendererCallback(builder, callbacks, this) != AUDIOSTREAM_SUCCESS ||
        OH_AudioStreamBuilder_SetRendererOutputDeviceChangeCallback(builder, device, this) != AUDIOSTREAM_SUCCESS) return false;
    OH_AudioRenderer *output = nullptr;
    if (OH_AudioStreamBuilder_GenerateRenderer(builder, &output) != AUDIOSTREAM_SUCCESS) return false;
    std::lock_guard<std::mutex> guard(control_);
    renderer_ = output;
    return OH_AudioRenderer_SetSpeed(output, speed_) == AUDIOSTREAM_SUCCESS &&
        OH_AudioRenderer_SetVolume(output, volume_) == AUDIOSTREAM_SUCCESS;
}

bool Stream::prepare()
{
    source_ = fd_ >= 0 ? OH_AVSource_CreateWithFD(fd_, 0, length_) : OH_AVSource_CreateWithURI(uri_.data());
    if (!source_ || cancelled()) return false;
    Format description(OH_AVSource_GetSourceFormat(source_), OH_AVFormat_Destroy);
    int32_t tracks = 0;
    if (!description || !OH_AVFormat_GetIntValue(description.get(), OH_MD_KEY_TRACK_COUNT, &tracks) ||
        tracks < 1 || tracks > 128) return false;
    Format format(nullptr, OH_AVFormat_Destroy);
    for (int i = 0; i < tracks; ++i) {
        format.reset(OH_AVSource_GetTrackFormat(source_, i));
        int32_t type = -1;
        if (format && OH_AVFormat_GetIntValue(format.get(), OH_MD_KEY_TRACK_TYPE, &type) && type == MEDIA_TYPE_AUD) {
            track_ = i;
            break;
        }
    }
    const char *mime = nullptr;
    if (track_ < 0 || !OH_AVFormat_GetStringValue(format.get(), OH_MD_KEY_CODEC_MIME, &mime) || !mime ||
        !OH_AVFormat_GetIntValue(format.get(), OH_MD_KEY_AUD_SAMPLE_RATE, &rate_) ||
        !OH_AVFormat_GetIntValue(format.get(), OH_MD_KEY_AUD_CHANNEL_COUNT, &channels_) ||
        channels_ < 1 || channels_ > 2 || rate_ < 8000 || rate_ > 192000) return false;
    if (!OH_AVFormat_GetLongValue(format.get(), OH_MD_KEY_TRACK_START_TIME, &originUs_)) {
        OH_AVFormat_GetLongValue(description.get(), OH_MD_KEY_START_TIME, &originUs_);
    }
    if (originUs_ < -1000000000000LL || originUs_ > 1000000000000LL) originUs_ = 0;
    demux_ = OH_AVDemuxer_CreateWithSource(source_);
    if (!demux_ || OH_AVDemuxer_SelectTrackByID(demux_, track_) != AV_ERR_OK) return false;
    if (seekUs_ > 0 && OH_AVDemuxer_SeekToTime(demux_, seekUs_ / 1000, SEEK_MODE_PREVIOUS_SYNC) != AV_ERR_OK)
        return false;
    audio_ = std::make_unique<AudioQueue>(rate_ * 3 / 4, channels_);
    effects_ = std::make_unique<Effects>(rate_, channels_);
    silence_ = std::make_unique<Silence>(rate_);
    if (cancelled() || !setupOutput()) return false;
    if (std::strcmp(mime, "audio/raw") == 0) {
        int32_t sample = SAMPLE_S16LE;
        if (!OH_AVFormat_GetIntValue(format.get(), OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &sample)) return false;
        format_ = sample;
        return true;
    }
    return startCodec(format.get(), mime);
}

void Stream::enqueue(bool output, Packet packet)
{
    if (cancelled()) return;
    std::lock_guard<std::mutex> guard(packets_);
    auto &fifo = output ? outputs_ : inputs_;
    if (!packet.buffer || fifo.size() >= 128) {
        error();
        return;
    }
    fifo.push_back(packet);
    available_.notify_one();
}

bool Stream::startCodec(OH_AVFormat *format, const char *mime)
{
    codec_ = OH_AudioCodec_CreateByMime(mime, false);
    if (!codec_) return false;
    OH_AVCodecCallback callbacks{};
    callbacks.onError = [](OH_AVCodec *, int32_t, void *user) {
        static_cast<Stream *>(user)->error();
    };
    callbacks.onStreamChanged = [](OH_AVCodec *, OH_AVFormat *format, void *user) {
        auto self = static_cast<Stream *>(user);
        int32_t rate = self->rate_, channels = self->channels_;
        int32_t sample = SAMPLE_S16LE;
        if (format) {
            OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_SAMPLE_RATE, &rate);
            OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUD_CHANNEL_COUNT, &channels);
            OH_AVFormat_GetIntValue(format, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, &sample);
        }
        if (rate != self->rate_ || channels != self->channels_ || sample < SAMPLE_U8 || sample > SAMPLE_F32P) {
            self->error();
        } else self->format_ = sample;
    };
    callbacks.onNeedInputBuffer = [](OH_AVCodec *, uint32_t index, OH_AVBuffer *buffer, void *user) {
        static_cast<Stream *>(user)->enqueue(false, {index, buffer});
    };
    callbacks.onNewOutputBuffer = [](OH_AVCodec *, uint32_t index, OH_AVBuffer *buffer, void *user) {
        static_cast<Stream *>(user)->enqueue(true, {index, buffer});
    };
    OH_AVFormat_SetIntValue(format, OH_MD_KEY_AUDIO_SAMPLE_FORMAT, SAMPLE_S16LE);
    if (OH_AudioCodec_RegisterCallback(codec_, callbacks, this) != AV_ERR_OK ||
        OH_AudioCodec_Configure(codec_, format) != AV_ERR_OK || OH_AudioCodec_Prepare(codec_) != AV_ERR_OK) return false;
    started_ = OH_AudioCodec_Start(codec_) == AV_ERR_OK;
    return started_;
}

bool Stream::process(OH_AVBuffer *buffer)
{
    OH_AVCodecBufferAttr attr{};
    if (OH_AVBuffer_GetBufferAttr(buffer, &attr) != AV_ERR_OK) return false;
    if (attr.size > 0 && !(attr.flags & AVCODEC_BUFFER_FLAGS_DISCARD)) {
        auto *data = OH_AVBuffer_GetAddr(buffer);
        const int32_t capacity = OH_AVBuffer_GetCapacity(buffer);
        if (!data || attr.offset < 0 || capacity < attr.offset || attr.size > capacity - attr.offset) return false;
        Samples samples(data + attr.offset, attr.size, format_.load(), channels_);
        if (!samples.frames()) return false;
        // Use only the first decoded PTS to establish the sample clock. Packet timestamps can
        // be rounded or repeated. The remaining positions follow exact decoded frame counts.
        if (nextFrame_ < 0) {
            if (attr.pts < -1000000000000LL || attr.pts > 10000000000000LL) return false;
            const auto first = std::max<int64_t>(0, attr.pts - originUs_);
            if (first > seekUs_ + 3000000 || first < seekUs_ - 30000000) return false;
            nextFrame_ = first * rate_ / 1000000;
        }
        const auto effect = effect_.load();
        const auto skip = skip_.load();
        for (size_t i = 0; i < samples.frames(); ++i) {
            if (cancelled()) return false;
            const int64_t positionUs = ++nextFrame_ * 1000000 / rate_;
            if (positionUs <= seekUs_) continue;
            const auto sample = samples.at(i);
            if (!silence_->keep(sample, skip)) continue;
            const auto value = effects_->process(sample, effect);
            while (!audio_->write(value, positionUs)) {
                if (cancelled()) return false;
                if (muted_) {
                    std::unique_lock<std::mutex> lock(packets_);
                    available_.wait_for(lock, 500ms, [&] { return !muted_ || cancelled(); });
                } else {
                    std::this_thread::sleep_for(4ms);
                }
            }
            if (!ready_ && audio_->buffered() >= static_cast<size_t>(rate_ / 4)) ready_ = true;
        }
    }
    if (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) {
        done_ = true;
        if (!ready_ && audio_->buffered() == 0) return false;
        ready_ = true;
    }
    return true;
}

bool Stream::raw()
{
    std::unique_ptr<OH_AVBuffer, decltype(&OH_AVBuffer_Destroy)> packet(OH_AVBuffer_Create(512 * 1024), OH_AVBuffer_Destroy);
    if (!packet) return false;
    while (!cancelled() && !done_) {
        if (OH_AVDemuxer_ReadSampleBuffer(demux_, track_, packet.get()) != AV_ERR_OK || !process(packet.get())) return false;
    }
    return !cancelled();
}

bool Stream::decode()
{
    if (!codec_) return raw();
    while (!cancelled() && !done_) {
        Packet packet{};
        bool output = false;
        {
            std::unique_lock<std::mutex> lock(packets_);
            if (!available_.wait_for(lock, 15s, [&] {
                return cancelled() || !outputs_.empty() || (!inputEnd_ && !inputs_.empty());
            }) || cancelled()) return false;
            output = !outputs_.empty();
            auto &queue = output ? outputs_ : inputs_;
            packet = queue.front();
            queue.pop_front();
        }
        if (output) {
            const bool ok = process(packet.buffer);
            if (OH_AudioCodec_FreeOutputBuffer(codec_, packet.id) != AV_ERR_OK || !ok) return false;
        } else {
            OH_AVCodecBufferAttr attr{};
            if (OH_AVDemuxer_ReadSampleBuffer(demux_, track_, packet.buffer) != AV_ERR_OK || cancelled() ||
                OH_AVBuffer_GetBufferAttr(packet.buffer, &attr) != AV_ERR_OK) return false;
            inputEnd_ = (attr.flags & AVCODEC_BUFFER_FLAGS_EOS) != 0;
            if (OH_AudioCodec_PushInputBuffer(codec_, packet.id) != AV_ERR_OK) return false;
        }
    }
    return !cancelled();
}

void Stream::shutdown()
{
    OH_AudioRenderer *renderer = nullptr;
    {
        std::lock_guard<std::mutex> guard(control_);
        renderer = renderer_;
        renderer_ = nullptr;
    }
    if (renderer) {
        OH_AudioRenderer_Stop(renderer);
        OH_AudioRenderer_Release(renderer);
    }
    if (codec_) {
        if (started_) OH_AudioCodec_Stop(codec_);
        OH_AudioCodec_Destroy(codec_);
    }
    if (demux_) OH_AVDemuxer_Destroy(demux_);
    if (source_) OH_AVSource_Destroy(source_);
}

void Stream::run()
{
    try {
        {
            std::unique_lock<std::mutex> guard(packets_);
            available_.wait_for(guard, 2s, [&] { return configured_ || cancelled(); });
        }
        if (configured_ && !cancelled() && prepare() && decode()) {
            std::unique_lock<std::mutex> guard(packets_);
            while (!cancelled()) available_.wait_for(guard, 1s);
        }
    } catch (...) {
        // Allocation failures and decoder setup errors are recoverable by the AVPlayer path.
    }
    failed_ = true;
    shutdown();
    --workers;
}
} // namespace

std::shared_ptr<Decoder> Decoder::create(const std::string &uri, int fd, int64_t length, int64_t offsetMs)
{
    if (offsetMs < 0 || offsetMs > 1000000000LL || (fd >= 0 ? !uri.empty() || length <= 0 : !localAddress(uri)))
        return {};
    if (++workers > 4) {
        --workers;
        return {};
    }
    int copy = fd < 0 ? -1 : fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (fd >= 0 && copy < 0) {
        --workers;
        return {};
    }
    try {
        auto stream = std::make_shared<Stream>(uri, copy, length, offsetMs);
        copy = -1;
        std::thread([stream] { stream->run(); }).detach();
        return stream;
    } catch (...) {
        if (copy >= 0) ::close(copy);
        --workers;
        return {};
    }
}
} // namespace audnext
