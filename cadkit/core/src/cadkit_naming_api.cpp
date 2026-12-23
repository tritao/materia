#include "cadkit_internal.hpp"
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#include "naming_adapters.hpp"

using namespace cadkit_internal;

namespace {
bool element_kind(cad_shape_kind kind, naming::ElementKind& out_kind) {
    switch (kind) {
    case CAD_SHAPE_FACE: out_kind = naming::ElementKind::Face; return true;
    case CAD_SHAPE_EDGE: out_kind = naming::ElementKind::Edge; return true;
    case CAD_SHAPE_VERTEX: out_kind = naming::ElementKind::Vertex; return true;
    case CAD_SHAPE_SOLID: out_kind = naming::ElementKind::Solid; return true;
    default: return false;
    }
}
std::vector<std::string> split_lines(const std::string& text) {
    std::vector<std::string> lines;
    std::string current;
    for (char c : text) {
        if (c == '\n') { lines.push_back(current); current.clear(); }
        else current += c;
    }
    lines.push_back(current);
    return lines;
}
}  // namespace

extern "C" CADKIT_API cad_result cad_naming_scheme_version(uint32_t* out_version) {
    clear_error();
    if (out_version == nullptr) return fail(CAD_ERROR_INVALID_ARGUMENT, "out_version must not be null");
    *out_version = naming::kSchemeVersion;
    return CAD_OK;
}

extern "C" CADKIT_API cad_result cad_shape_copy_element_names_bytes(
    cad_shape shape, cad_shape_kind kind, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        const auto text = naming::joined_names(named.shape, *named.names, element);
        require_model(text.size() <= std::numeric_limits<uint32_t>::max(), "names exceed 32-bit range");
        const auto required = static_cast<uint32_t>(text.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "name output buffer is too small");
        if (required != 0) std::memcpy(output, text.data(), required);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_shape_seed_names(
    cad_shape shape, cad_shape_kind kind, const char* names, cad_shape* out_shape) {
    if (out_shape) *out_shape = 0;
    return model_guard([&]() {
        require_model(out_shape != nullptr && names != nullptr, "names and out_shape must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        auto seeds = split_lines(names);
        naming::ShapeIndex index;
        TopExp::MapShapes(named.shape, kind == CAD_SHAPE_FACE ? TopAbs_FACE : kind == CAD_SHAPE_EDGE ? TopAbs_EDGE
            : kind == CAD_SHAPE_SOLID ? TopAbs_SOLID : TopAbs_VERTEX, index);
        require_model(seeds.size() == static_cast<std::size_t>(index.Extent()) || (index.Extent() == 0 && seeds.size() == 1 && seeds[0].empty()),
                      "seed names must give one line per subshape");
        if (index.Extent() == 0) seeds.clear();
        auto seeded = naming::seed(named.shape, *named.names, element, seeds);
        return insert_shape(named.shape, out_shape, std::move(seeded));
    });
}

extern "C" CADKIT_API cad_result cad_shape_stamp_names(
    cad_shape shape, const char* tag, const cad_shape_ref* inputs, uint32_t input_count, cad_shape* out_shape) {
    if (out_shape) *out_shape = 0;
    return model_guard([&]() {
        require_model(out_shape != nullptr && tag != nullptr && tag[0] != 0, "a tag and out_shape are required");
        require_model(input_count == 0 || inputs != nullptr, "inputs array is null");
        auto named = model_named(shape);
        std::vector<naming::NamedShape> sources;
        for (uint32_t i = 0; i < input_count; ++i) sources.push_back(model_named(inputs[i].shape));
        auto stamped = naming::stamp(named.shape, *named.names, tag, sources);
        return insert_shape(named.shape, out_shape, std::move(stamped));
    });
}

extern "C" CADKIT_API cad_result cad_element_name_match_bytes(
    const char* reference, const char* candidates, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(reference != nullptr && candidates != nullptr && byte_capacity != nullptr,
                      "reference, candidates and byte_capacity must not be null");
        // One 16-byte record per candidate: uint32 grade, uint32 reserved, double overlap.
        std::vector<uint8_t> records;
        if (candidates[0] != 0) {
            for (const auto& candidate : split_lines(candidates)) {
                const auto match = naming::match_name(reference, candidate);
                const uint32_t grade = static_cast<uint32_t>(match.grade), reserved = 0;
                uint8_t record[16];
                std::memcpy(record, &grade, 4);
                std::memcpy(record + 4, &reserved, 4);
                std::memcpy(record + 8, &match.overlap, 8);
                records.insert(records.end(), record, record + 16);
            }
        }
        const auto required = static_cast<uint32_t>(records.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "match output buffer is too small");
        if (required != 0) std::memcpy(output, records.data(), required);
        return CAD_OK;
    });
}

extern "C" CADKIT_API cad_result cad_element_name_tag_bytes(const char* name, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(name != nullptr && byte_capacity != nullptr, "name and byte_capacity must not be null");
        const auto tag = naming::creator_tag(name);
        const auto required = static_cast<uint32_t>(tag.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || (required != 0 && output == nullptr))
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "tag output buffer is too small");
        if (required != 0) std::memcpy(output, tag.data(), required);
        return CAD_OK;
    });
}

namespace {
cad_result copy_text(const std::string& text, uint8_t* output, uint32_t* byte_capacity) {
    require_model(text.size() <= std::numeric_limits<uint32_t>::max(), "text exceeds 32-bit range");
    const auto required = static_cast<uint32_t>(text.size());
    const auto capacity = *byte_capacity;
    *byte_capacity = required;
    if (capacity < required || (required != 0 && output == nullptr))
        return fail(CAD_ERROR_BUFFER_TOO_SMALL, "text output buffer is too small");
    if (required != 0) std::memcpy(output, text.data(), required);
    return CAD_OK;
}
}  // namespace

extern "C" CADKIT_API cad_result cad_shape_copy_element_aliases_bytes(
    cad_shape shape, cad_shape_kind kind, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(byte_capacity != nullptr, "byte_capacity must not be null");
        naming::ElementKind element;
        require_model(element_kind(kind, element), "names exist for faces, edges, vertices and solids");
        auto named = model_named(shape);
        std::string text;
        const auto& aliases = named.names->aliases(element);
        for (std::size_t index = 0; index < aliases.size(); ++index)
            for (const auto& alias : aliases[index]) text += std::to_string(index) + "\t" + alias + "\n";
        return copy_text(text, output, byte_capacity);
    });
}

extern "C" CADKIT_API cad_result cad_element_name_label_bytes(const char* name, uint8_t* output, uint32_t* byte_capacity) {
    return model_guard([&]() {
        require_model(name != nullptr && byte_capacity != nullptr, "name and byte_capacity must not be null");
        return copy_text(naming::label(name), output, byte_capacity);
    });
}
