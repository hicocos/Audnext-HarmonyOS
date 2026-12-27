#pragma once
#include "Effects.h"
#include <cstdint>
#include <memory>
#include <string>

namespace audnext {

struct AudioState {
    enum Status { Error = -1, Preparing, Ready, Buffering, Completed };
    Status status = Preparing;
    int64_t position = 0;
    unsigned int events = 0;
    uint64_t levels = 0;
};

struct Configuration {
    Effect effect;
    bool skipSilence;
    float speed;
    float volume;
};

class Decoder {
public:
    static std::shared_ptr<Decoder> create(const std::string &uri, int fd, int64_t length, int64_t offsetMs);
    virtual ~Decoder() = default;
    virtual void stop() = 0;
    virtual bool configure(const Configuration &options) = 0;
    virtual bool play(bool audible) = 0;
    virtual AudioState inspect(bool meter = false) = 0;
};
} // namespace audnext
