#include "Decoder.h"
#include <napi/native_api.h>
#include <cmath>
#include <new>

namespace {
using audnext::Decoder;
using audnext::AudioState;
using audnext::Configuration;
using Handle = std::shared_ptr<Decoder>;

napi_value fail(napi_env env)
{
    napi_throw_error(env, nullptr, "音频处理暂不可用");
    return nullptr;
}

napi_value boolean(napi_env env, bool value)
{
    napi_value result;
    napi_get_boolean(env, value, &result);
    return result;
}

bool text(napi_env env, napi_value input, std::string &out)
{
    char data[512] = {};
    size_t size = 0;
    if (napi_get_value_string_utf8(env, input, data, sizeof(data), &size) != napi_ok ||
        size >= sizeof(data) - 1 || std::char_traits<char>::length(data) != size) return false;
    out.assign(data, size);
    return true;
}

void destroy(napi_env, void *user, void *)
{
    auto handle = static_cast<Handle *>(user);
    if (*handle) (*handle)->stop();
    delete handle;
}

Handle *unwrap(napi_env env, napi_value value)
{
    void *pointer = nullptr;
    if (napi_unwrap(env, value, &pointer) != napi_ok || !pointer) return nullptr;
    auto handle = static_cast<Handle *>(pointer);
    return *handle ? handle : nullptr;
}

napi_value openAudio(napi_env env, napi_callback_info info)
{
    size_t n = 4;
    napi_value args[4];
    napi_get_cb_info(env, info, &n, args, nullptr, nullptr);
    std::string uri;
    int32_t fd;
    int64_t length, offset;
    if (n != 4 || !text(env, args[0], uri) || napi_get_value_int32(env, args[1], &fd) != napi_ok ||
        napi_get_value_int64(env, args[2], &length) != napi_ok ||
        napi_get_value_int64(env, args[3], &offset) != napi_ok) return fail(env);
    napi_value result;
    if (napi_create_object(env, &result) != napi_ok) return fail(env);
    auto handle = new (std::nothrow) Handle();
    if (!handle) return fail(env);
    *handle = Decoder::create(uri, fd, length, offset);
    if (!*handle || napi_wrap(env, result, handle, destroy, nullptr, nullptr) != napi_ok) {
        destroy(env, handle, nullptr);
        return fail(env);
    }
    return result;
}

napi_value configure(napi_env env, napi_callback_info info)
{
    size_t n = 5;
    napi_value args[5];
    napi_get_cb_info(env, info, &n, args, nullptr, nullptr);
    auto handle = n == 5 ? unwrap(env, args[0]) : nullptr;
    std::string selection;
    bool skip;
    double speed, volume;
    if (!handle || !text(env, args[1], selection) || napi_get_value_bool(env, args[2], &skip) != napi_ok ||
        napi_get_value_double(env, args[3], &speed) != napi_ok ||
        napi_get_value_double(env, args[4], &volume) != napi_ok || !std::isfinite(speed) || !std::isfinite(volume) ||
        speed < .5 || speed > 3 || volume < 0 || volume > 1) return fail(env);
    const Configuration options{audnext::parseEffect(selection), skip, static_cast<float>(speed), static_cast<float>(volume)};
    return boolean(env, (*handle)->configure(options));
}

napi_value play(napi_env env, napi_callback_info info)
{
    size_t n = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &n, args, nullptr, nullptr);
    auto handle = n == 2 ? unwrap(env, args[0]) : nullptr;
    bool audible;
    if (!handle || napi_get_value_bool(env, args[1], &audible) != napi_ok) return fail(env);
    return boolean(env, (*handle)->play(audible));
}

napi_value inspect(napi_env env, napi_callback_info info)
{
    size_t n = 2;
    napi_value args[2];
    napi_get_cb_info(env, info, &n, args, nullptr, nullptr);
    auto handle = n >= 1 ? unwrap(env, args[0]) : nullptr;
    bool meter = false;
    if (!handle || (n == 2 && napi_get_value_bool(env, args[1], &meter) != napi_ok)) return fail(env);
    const AudioState state = (*handle)->inspect(meter);
    napi_value value, result;
    napi_create_object(env, &result);
    napi_create_int32(env, state.status, &value);
    napi_set_named_property(env, result, "status", value);
    napi_create_int64(env, state.position, &value);
    napi_set_named_property(env, result, "position", value);
    napi_create_uint32(env, state.events, &value);
    napi_set_named_property(env, result, "events", value);
    if (meter) {
        napi_create_uint32(env, static_cast<uint32_t>(state.levels >> 32), &value);
        napi_set_named_property(env, result, "older", value);
        napi_create_uint32(env, static_cast<uint32_t>(state.levels), &value);
        napi_set_named_property(env, result, "newer", value);
    }
    return result;
}

napi_value closeAudio(napi_env env, napi_callback_info info)
{
    size_t n = 1;
    napi_value arg;
    napi_get_cb_info(env, info, &n, &arg, nullptr, nullptr);
    auto handle = n == 1 ? unwrap(env, arg) : nullptr;
    if (handle) {
        (*handle)->stop();
        handle->reset();
    }
    napi_value result;
    napi_get_undefined(env, &result);
    return result;
}

napi_value initialize(napi_env env, napi_value exports)
{
    const napi_property_descriptor methods[] = {
        {"open", nullptr, openAudio, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"configure", nullptr, configure, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"play", nullptr, play, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"inspect", nullptr, inspect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"close", nullptr, closeAudio, nullptr, nullptr, nullptr, napi_default, nullptr}
    };
    napi_define_properties(env, exports, std::size(methods), methods);
    return exports;
}

napi_module module = {1, 0, nullptr, initialize, "audnext", nullptr, {nullptr}};
} // namespace

extern "C" __attribute__((constructor)) void RegisterAudnextAudio()
{
    napi_module_register(&module);
}
