#pragma once
#include <string>
#include <cstdlib>
#include <fstream>
#include <vector>
#include <algorithm>
#include <sys/utsname.h>
#include <sys/types.h>
#include <sys/sysctl.h>

/// Pure C++ path/OS utilities — no ObjC/Foundation dependency.
namespace PathUtils {

inline std::string normalizeIndexPath(const std::string& input) {
    std::string path = input;
    while (path.size() > 1 && path.back() == '/') path.pop_back();
    const std::string dataPrefix = "/System/Volumes/Data/";
    if (path.compare(0, dataPrefix.size(), dataPrefix) != 0) return path;
    static const auto firmlinks = [] {
        std::vector<std::pair<std::string, std::string>> mappings;
        std::ifstream file("/usr/share/firmlinks");
        std::string logical, physical;
        while (file >> logical >> physical) {
            if (logical.empty() || logical[0] != '/' || physical.empty() || physical[0] == '/') continue;
            mappings.emplace_back("/System/Volumes/Data/" + physical, logical);
        }
        std::sort(mappings.begin(), mappings.end(), [](const auto& a, const auto& b) {
            return a.first.size() > b.first.size();
        });
        return mappings;
    }();
    for (const auto& [physical, logical] : firmlinks) {
        if (path == physical || (path.size() > physical.size() &&
            path.compare(0, physical.size(), physical) == 0 && path[physical.size()] == '/')) {
            return logical + path.substr(physical.size());
        }
    }
    return path;
}

/// Get "~/Library/Caches/com.maceverything.app" expanded.
inline std::string getDefaultCachePath() {
    const char* home = std::getenv("HOME");
    if (!home) home = "/tmp";
    return std::string(home) + "/Library/Caches/com.maceverything.app";
}

/// Get "~/Library/Logs/MacEverything" expanded.
inline std::string getDefaultLogPath() {
    const char* home = std::getenv("HOME");
    if (!home) home = "/tmp";
    return std::string(home) + "/Library/Logs/MacEverything";
}

/// Get macOS version string via sysctl (e.g. "15.3.0").
/// Uses ProductVersion from kern.osproductversion (macOS 10.13.4+).
inline std::string getOSVersionString() {
    // Try kern.osproductversion first (available macOS 10.13.4+)
    char buf[64] = {};
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osproductversion", buf, &len, nullptr, 0) == 0) {
        return std::string(buf);
    }
    // Fallback to uname
    struct utsname info;
    if (uname(&info) == 0) {
        return std::string(info.release);
    }
    return "unknown";
}

} // namespace PathUtils
