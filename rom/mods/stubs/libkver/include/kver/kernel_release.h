// twoyi: minimal android::kver::KernelRelease (see Android.bp).
#pragma once

#include <stdint.h>

#include <optional>
#include <string>

namespace android {
namespace kver {

class KernelRelease {
  public:
    // Parses "w.x.y-androidR-K..." (GKI release strings).
    static std::optional<KernelRelease> Parse(const std::string& str, bool allow_suffix = false);

    uint64_t version() const { return version_; }
    uint64_t patch_level() const { return patch_level_; }
    uint64_t sub_level() const { return sub_level_; }
    uint64_t android_release() const { return android_release_; }
    uint64_t generation() const { return generation_; }
    std::string string() const { return string_; }

  private:
    uint64_t version_ = 0;
    uint64_t patch_level_ = 0;
    uint64_t sub_level_ = 0;
    uint64_t android_release_ = 0;
    uint64_t generation_ = 0;
    std::string string_;
};

}  // namespace kver
}  // namespace android
