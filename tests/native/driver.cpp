// A deterministic implementation of the platform boundary. Uses the real SDK declarations,
// while the production decoder, DSP, queues and thread lifecycle run unchanged on the host.
#include "Decoder.h"
#include <multimedia/player_framework/native_avbuffer.h>
#include <multimedia/player_framework/native_avcodec_audiocodec.h>
#include <multimedia/player_framework/native_avdemuxer.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avsource.h>
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostreambuilder.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <chrono>
#include <cstring>
#include <iostream>
#include <thread>
#include <vector>
#include <fcntl.h>
#include <unistd.h>

using namespace audnext;
using namespace std::chrono_literals;

struct OH_AVSource { bool raw; };
struct OH_AVDemuxer { int packet = 0; };
struct OH_AVFormat { bool raw; };
struct OH_AVBuffer {
    std::vector<uint8_t> bytes;
    OH_AVCodecBufferAttr attr{};
};
struct OH_AVCodec {
    OH_AVCodecCallback callbacks{};
    OH_AVBuffer frame{std::vector<uint8_t>(4096)};
    void *user = nullptr;
};
struct OH_AudioStreamBuilderStruct {
    OH_AudioRenderer_Callbacks callbacks{};
    OH_AudioRenderer_OutputDeviceChangeCallback device = nullptr;
    void *user = nullptr;
};
struct OH_AudioRendererStruct {
    OH_AudioStreamBuilderStruct io;
    OH_AudioStream_State state = AUDIOSTREAM_STATE_PREPARED;
    float speed = 0;
    float volume = 0;
};

static std::atomic<int> sources{0};
static std::atomic<OH_AudioRenderer *> renderer{nullptr};
static std::atomic<bool> hold{false}, badFrame{false};

const char *OH_MD_KEY_TRACK_COUNT = "count";
const char *OH_MD_KEY_AUD_CHANNEL_COUNT = "channels";
const char *OH_MD_KEY_AUD_SAMPLE_RATE = "rate";
const char *OH_MD_KEY_TRACK_TYPE = "type";
const char *OH_MD_KEY_CODEC_MIME = "mime";
const char *OH_MD_KEY_AUDIO_SAMPLE_FORMAT = "format";
const char *OH_MD_KEY_TRACK_START_TIME = "track_start";
const char *OH_MD_KEY_START_TIME = "start";

OH_AVSource *OH_AVSource_CreateWithURI(char *) { ++sources; return new OH_AVSource{false}; }
OH_AVSource *OH_AVSource_CreateWithFD(int32_t fd, int64_t, int64_t)
{
    assert(fcntl(fd, F_GETFD) >= 0);
    ++sources;
    return new OH_AVSource{true};
}
OH_AVErrCode OH_AVSource_Destroy(OH_AVSource *source) { delete source; --sources; return AV_ERR_OK; }
OH_AVFormat *OH_AVSource_GetSourceFormat(OH_AVSource *source) { return new OH_AVFormat{source->raw}; }
OH_AVFormat *OH_AVSource_GetTrackFormat(OH_AVSource *source, uint32_t) { return new OH_AVFormat{source->raw}; }
void OH_AVFormat_Destroy(OH_AVFormat *format) { delete format; }
bool OH_AVFormat_GetIntValue(OH_AVFormat *, const char *key, int32_t *out)
{
    if (key == OH_MD_KEY_TRACK_COUNT) *out = 1;
    else if (key == OH_MD_KEY_TRACK_TYPE) *out = MEDIA_TYPE_AUD;
    else if (key == OH_MD_KEY_AUD_SAMPLE_RATE) *out = 48000;
    else if (key == OH_MD_KEY_AUD_CHANNEL_COUNT) *out = 2;
    else if (key == OH_MD_KEY_AUDIO_SAMPLE_FORMAT) *out = SAMPLE_S16LE;
    else return false;
    return true;
}
bool OH_AVFormat_GetLongValue(OH_AVFormat *, const char *, int64_t *out) { *out = 123000; return true; }
bool OH_AVFormat_GetStringValue(OH_AVFormat *f, const char *, const char **out)
{
    *out = f->raw ? "audio/raw" : "audio/mpeg";
    return true;
}
bool OH_AVFormat_SetIntValue(OH_AVFormat *, const char *, int32_t) { return true; }
OH_AVBuffer *OH_AVBuffer_Create(int32_t size) { return new OH_AVBuffer{std::vector<uint8_t>(size)}; }
OH_AVErrCode OH_AVBuffer_Destroy(OH_AVBuffer *b) { delete b; return AV_ERR_OK; }
uint8_t *OH_AVBuffer_GetAddr(OH_AVBuffer *b) { return b->bytes.data(); }
int32_t OH_AVBuffer_GetCapacity(OH_AVBuffer *b) { return static_cast<int32_t>(b->bytes.size()); }
OH_AVErrCode OH_AVBuffer_GetBufferAttr(OH_AVBuffer *b, OH_AVCodecBufferAttr *attr)
{
    *attr = b->attr;
    return AV_ERR_OK;
}

OH_AVDemuxer *OH_AVDemuxer_CreateWithSource(OH_AVSource *) { return new OH_AVDemuxer; }
OH_AVErrCode OH_AVDemuxer_Destroy(OH_AVDemuxer *d) { delete d; return AV_ERR_OK; }
OH_AVErrCode OH_AVDemuxer_SelectTrackByID(OH_AVDemuxer *, uint32_t) { return AV_ERR_OK; }
OH_AVErrCode OH_AVDemuxer_SeekToTime(OH_AVDemuxer *d, int64_t ms, OH_AVSeekMode mode)
{
    assert(mode == SEEK_MODE_PREVIOUS_SYNC);
    d->packet = static_cast<int>(ms / 100 * 10);
    return AV_ERR_OK;
}
OH_AVErrCode OH_AVDemuxer_ReadSampleBuffer(OH_AVDemuxer *d, uint32_t, OH_AVBuffer *b)
{
    while (hold && d->packet >= 35) std::this_thread::sleep_for(1ms);
    const int i = d->packet++;
    b->attr = {123000 + 10000LL * i, i < 150 ? 1920 : 0, badFrame ? 5000000 : 8,
        i < 150 ? AVCODEC_BUFFER_FLAGS_NONE : AVCODEC_BUFFER_FLAGS_EOS};
    std::memset(b->bytes.data(), i >= 50 && i < 120 ? 0 : 8, b->bytes.size());
    return AV_ERR_OK;
}

OH_AVCodec *OH_AudioCodec_CreateByMime(const char *, bool encoder)
{
    assert(!encoder);
    return new OH_AVCodec;
}
OH_AVErrCode OH_AudioCodec_Configure(OH_AVCodec *, const OH_AVFormat *) { return AV_ERR_OK; }
OH_AVErrCode OH_AudioCodec_Prepare(OH_AVCodec *) { return AV_ERR_OK; }
OH_AVErrCode OH_AudioCodec_RegisterCallback(OH_AVCodec *c, OH_AVCodecCallback callbacks, void *user)
{
    c->callbacks = callbacks;
    c->user = user;
    return AV_ERR_OK;
}
OH_AVErrCode OH_AudioCodec_Start(OH_AVCodec *c)
{
    OH_AVFormat format{false};
    c->callbacks.onStreamChanged(c, &format, c->user);
    c->callbacks.onNeedInputBuffer(c, 0, &c->frame, c->user);
    return AV_ERR_OK;
}
OH_AVErrCode OH_AudioCodec_Stop(OH_AVCodec *) { return AV_ERR_OK; }
OH_AVErrCode OH_AudioCodec_Destroy(OH_AVCodec *c) { delete c; return AV_ERR_OK; }
OH_AVErrCode OH_AudioCodec_PushInputBuffer(OH_AVCodec *c, uint32_t id)
{
    c->callbacks.onNewOutputBuffer(c, id, &c->frame, c->user);
    return AV_ERR_OK;
}
OH_AVErrCode OH_AudioCodec_FreeOutputBuffer(OH_AVCodec *c, uint32_t id)
{
    c->callbacks.onNeedInputBuffer(c, id, &c->frame, c->user);
    return AV_ERR_OK;
}

OH_AudioStream_Result OH_AudioStreamBuilder_Create(OH_AudioStreamBuilder **b, OH_AudioStream_Type)
{
    *b = new OH_AudioStreamBuilder;
    return AUDIOSTREAM_SUCCESS;
}
OH_AudioStream_Result OH_AudioStreamBuilder_Destroy(OH_AudioStreamBuilder *b)
{
    delete b;
    return AUDIOSTREAM_SUCCESS;
}
OH_AudioStream_Result OH_AudioStreamBuilder_SetRendererCallback(OH_AudioStreamBuilder *b,
    OH_AudioRenderer_Callbacks callbacks, void *user)
{
    b->callbacks = callbacks;
    b->user = user;
    return AUDIOSTREAM_SUCCESS;
}
OH_AudioStream_Result OH_AudioStreamBuilder_SetRendererOutputDeviceChangeCallback(OH_AudioStreamBuilder *b,
    OH_AudioRenderer_OutputDeviceChangeCallback callback, void *user)
{
    assert(b->user == user);
    b->device = callback;
    return AUDIOSTREAM_SUCCESS;
}
OH_AudioStream_Result OH_AudioStreamBuilder_SetSamplingRate(OH_AudioStreamBuilder *, int32_t rate)
{ assert(rate == 48000); return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_SetChannelCount(OH_AudioStreamBuilder *, int32_t channels)
{ assert(channels == 2); return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_SetSampleFormat(OH_AudioStreamBuilder *, OH_AudioStream_SampleFormat format)
{ assert(format == AUDIOSTREAM_SAMPLE_S16LE); return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_SetEncodingType(OH_AudioStreamBuilder *, OH_AudioStream_EncodingType)
{ return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_SetRendererInfo(OH_AudioStreamBuilder *, OH_AudioStream_Usage usage)
{ assert(usage == AUDIOSTREAM_USAGE_AUDIOBOOK); return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_SetRendererInterruptMode(OH_AudioStreamBuilder *, OH_AudioInterrupt_Mode)
{ return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioStreamBuilder_GenerateRenderer(OH_AudioStreamBuilder *b, OH_AudioRenderer **out)
{
    *out = new OH_AudioRenderer{*b};
    renderer = *out;
    return AUDIOSTREAM_SUCCESS;
}
OH_AudioStream_Result OH_AudioRenderer_GetCurrentState(OH_AudioRenderer *r, OH_AudioStream_State *value)
{ *value = r->state; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_SetVolume(OH_AudioRenderer *r, float value)
{ r->volume = value; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_SetSpeed(OH_AudioRenderer *r, float speed)
{ r->speed = speed; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_Start(OH_AudioRenderer *r)
{ r->state = AUDIOSTREAM_STATE_RUNNING; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_Pause(OH_AudioRenderer *r)
{ r->state = AUDIOSTREAM_STATE_PAUSED; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_Stop(OH_AudioRenderer *r)
{ r->state = AUDIOSTREAM_STATE_STOPPED; return AUDIOSTREAM_SUCCESS; }
OH_AudioStream_Result OH_AudioRenderer_Release(OH_AudioRenderer *r)
{
    renderer = nullptr;
    delete r;
    return AUDIOSTREAM_SUCCESS;
}

template<typename T> void waitFor(T condition)
{
    const auto until = std::chrono::steady_clock::now() + 3s;
    while (!condition()) {
        assert(std::chrono::steady_clock::now() < until);
        std::this_thread::sleep_for(1ms);
    }
}

constexpr auto LOOP = "http://127.0.0.1:49152/session/path.mp3";
const Configuration initial{Effect::Original, false, 1.15f, .75f};
using Player = std::shared_ptr<Decoder>;

Player start(bool file, bool skip, int offset = 0)
{
    const int fd = file ? ::open("/dev/null", O_RDONLY) : -1;
    auto player = Decoder::create(file ? "" : LOOP, fd, 8192, offset);
    if (file) ::close(fd);
    assert(player);
    auto options = initial;
    options.skipSilence = skip;
    assert(player->configure(options));
    waitFor([&] { return player->inspect().status == AudioState::Ready; });
    assert(renderer.load()->volume == .75f);
    assert(renderer.load()->speed == 1.15f);
    assert(player->play(true));
    return player;
}

void stop(Player &player)
{
    player->stop();
    player.reset();
    waitFor([] { return sources == 0 && renderer.load() == nullptr; });
}

bool sample()
{
    std::array<int16_t, 960> data{};
    auto output = renderer.load();
    output->io.callbacks.OH_AudioRenderer_OnWriteData(output, output->io.user, data.data(), sizeof(data));
    return std::any_of(data.begin(), data.end(), [](int16_t v) { return v != 0; });
}

void interrupted()
{
    auto player = start(false, false, 157);
    auto output = renderer.load();
    assert(sample());
    assert(player->inspect().position == 167);
    output->io.callbacks.OH_AudioRenderer_OnInterruptEvent(output, output->io.user,
        AUDIOSTREAM_INTERRUPT_FORCE, AUDIOSTREAM_INTERRUPT_HINT_PAUSE);
    assert(!sample());
    assert(player->inspect().events == 4);
    assert(player->play(false));
    output->io.callbacks.OH_AudioRenderer_OnInterruptEvent(output, output->io.user,
        AUDIOSTREAM_INTERRUPT_FORCE, AUDIOSTREAM_INTERRUPT_HINT_RESUME);
    assert(!sample());
    assert(player->inspect().events == 2);
    assert(player->play(true));
    assert(sample());
    assert(player->inspect().position == 177);
    output->io.device(output, output->io.user, REASON_OLD_DEVICE_UNAVAILABLE);
    assert(!sample());
    assert(player->inspect().events == 64);
    assert(player->inspect().position == 177);
    assert(player->configure({Effect::Sleep, true, 2, .22f}));
    assert(output->speed == 2 && output->volume == .22f);
    stop(player);
    std::cout << "PASS sample-accurate initial seek, forced pause, manual resume and unplug mute\n";
}

void stream(bool file, bool skip)
{
    auto player = start(file, skip);
    int blocks = 0;
    int64_t previous = 0;
    waitFor([&] {
        sample();
        const auto state = player->inspect();
        if (previous != state.position) ++blocks;
        assert(state.position >= previous);
        previous = state.position;
        return state.status == AudioState::Completed;
    });
    assert(previous == 1500);
    assert(blocks == (skip ? 114 : 150));
    stop(player);
    std::cout << "PASS " << (file ? "file descriptor" : "loopback") << ", "
              << blocks << " blocks, media clock " << previous << " ms\n";
}

void buffering()
{
    hold = true;
    auto player = start(false, false);
    waitFor([&] { sample(); return player->inspect().status == AudioState::Buffering; });
    const auto position = player->inspect().position;
    assert(!sample());
    assert(player->inspect().position == position);
    hold = false;
    waitFor([&] { return sample(); });
    assert(player->inspect().status == AudioState::Ready);
    stop(player);
    std::cout << "PASS starvation holds position, rebuffer resumes\n";
}

int main()
{
    assert(!Decoder::create("https://books.example/b", -1, 0, 0));
    assert(!Decoder::create("http://127.0.0.1:80@books.example/x", -1, 0, 0));
    assert(!Decoder::create("http://127.0.0.1:8743/x/../y", -1, 0, 0));
    interrupted();
    stream(true, false);
    stream(false, true);
    buffering();
    badFrame = true;
    auto driver = Decoder::create(LOOP, -1, 0, 10);
    assert(driver->configure(initial));
    waitFor([&] { return driver->inspect().status == AudioState::Error; });
    stop(driver);
    std::cout << "PASS invalid source and malformed frame rejected\n";
}
