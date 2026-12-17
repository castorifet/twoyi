// twoyi: minimal GKI kernel release parser (see Android.bp).
#include <kver/kernel_release.h>

#include <stdio.h>

namespace android {
namespace kver {

std::optional<KernelRelease> KernelRelease::Parse(const std::string& str, bool allow_suffix) {
    KernelRelease r;
    unsigned long long v, p, s, a, g;
    int consumed = 0;
    if (sscanf(str.c_str(), "%llu.%llu.%llu-android%llu-%llu%n", &v, &p, &s, &a, &g, &consumed) !=
        5) {
        return std::nullopt;
    }
    if (!allow_suffix && static_cast<size_t>(consumed) != str.size()) return std::nullopt;
    r.version_ = v;
    r.patch_level_ = p;
    r.sub_level_ = s;
    r.android_release_ = a;
    r.generation_ = g;
    r.string_ = str.substr(0, consumed);
    return r;
}

}  // namespace kver
}  // namespace android
