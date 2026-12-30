#pragma once

#include <cstdlib>
#include <optional>
#include <string>

namespace nkscene::render_internal {

inline std::optional<std::string> env_value(const char *name) {
#ifdef _WIN32
    char *raw = nullptr;
    std::size_t len = 0;
    if (_dupenv_s(&raw, &len, name) != 0 || !raw)
        return std::nullopt;
    std::string value(raw);
    std::free(raw);
    if (value.empty())
        return std::nullopt;
    return value;
#else
    const char *raw = std::getenv(name);
    if (!raw || !*raw)
        return std::nullopt;
    return std::string(raw);
#endif
}

inline bool env_flag(const char *name, bool default_value = false) {
    const auto value = env_value(name);
    if (!value)
        return default_value;
    return *value != "0";
}

} // namespace nkscene::render_internal
