// Buffer jitter audio stereo 16-bit: satu penulis (jaringan), satu pembaca (thread audio realtime, tanpa lock).
#pragma once
#include <atomic>
#include <cstdint>
#include <cstring>
#include <vector>

namespace idd {

class PcmRing {
public:
    PcmRing() : buf_(kCap * 2) {}
    void write(const int16_t *s, size_t frames) {
        size_t w = w_.load(std::memory_order_relaxed), r = r_.load(std::memory_order_acquire);
        if (w - r + frames > kCap) return;  // pembaca berhenti (mis. ada telepon): buang
        for (size_t i = 0; i < frames; i++, w++) memcpy(&buf_[(w % kCap) * 2], s + i * 2, 4);
        w_.store(w, std::memory_order_release);
    }
    void read(int16_t *out, size_t frames) {
        size_t r = r_.load(std::memory_order_relaxed), w = w_.load(std::memory_order_acquire), have = w - r;
        if (!playing_ && have < kStart) { memset(out, 0, frames * 4); return; }
        playing_ = true;
        if (have > kMax) { r = w - kStart; have = kStart; }  // kejar ketertinggalan setelah jaringan tersendat
        size_t n = have < frames ? have : frames;
        for (size_t i = 0; i < n; i++, r++) memcpy(out + i * 2, &buf_[(r % kCap) * 2], 4);
        if (n < frames) { memset(out + n * 2, 0, (frames - n) * 4); playing_ = false; }
        r_.store(r, std::memory_order_release);
    }
    static constexpr size_t kStart = 48 * 50, kMax = 48 * 200, kCap = 48 * 1000;  // 50 / 200 / 1000 ms
private:
    std::vector<int16_t> buf_;
    std::atomic<size_t> w_{0}, r_{0};
    bool playing_ = false;
};

}  // namespace idd
