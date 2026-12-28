// Annex-B -> format yang diminta VideoToolbox (SPS/PPS terpisah, NAL berawalan panjang 4 byte).
#pragma once
#include <cstdint>
#include <cstddef>
#include <utility>
#include <vector>

namespace idd {

using Nal = std::pair<const uint8_t *, size_t>;

inline std::vector<Nal> splitAnnexB(const uint8_t *p, size_t n) {
    std::vector<Nal> r;
    const uint8_t *start = nullptr;
    size_t i = 0;
    for (; i + 3 <= n; i++) {
        if (p[i] || p[i + 1] || p[i + 2] != 1) continue;
        if (start) {
            const uint8_t *e = p + i;
            while (e > start && e[-1] == 0) e--;  // nol milik start code 4-byte / trailing_zero
            r.push_back({start, (size_t)(e - start)});
        }
        start = p + i + 3;
        i += 2;
    }
    if (start) r.push_back({start, (size_t)(p + n - start)});
    return r;
}

inline std::vector<uint8_t> toAvcc(const std::vector<Nal> &nals) {
    std::vector<uint8_t> o;
    for (auto &x : nals) {
        int t = x.second ? x.first[0] & 31 : 0;
        if (t == 0 || t == 7 || t == 8 || t == 9) continue;  // SPS/PPS/AUD tidak ikut di dalam sampel
        for (int s = 24; s >= 0; s -= 8) o.push_back(uint8_t(x.second >> s));
        o.insert(o.end(), x.first, x.first + x.second);
    }
    return o;
}

}  // namespace idd
