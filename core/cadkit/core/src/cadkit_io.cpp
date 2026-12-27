#include "cadkit_internal.hpp"
#include <gp_Ax2.hxx>
#include <gp_Ax3.hxx>
#include <BRep_Builder.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepLib.hxx>
#include <BRepTools.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <BinTools.hxx>
#include <BinTools_FormatVersion.hxx>
#include <Standard_Version.hxx>
#include <DESTEP_ConfigurationNode.hxx>
#include <DESTEP_Provider.hxx>
#include <IFSelect_ReturnStatus.hxx>
#include <Message.hxx>
#include <Message_Messenger.hxx>
#include <Message_PrinterOStream.hxx>
#include <STEPControl_Reader.hxx>
#include <STEPControl_Writer.hxx>
#include <APIHeaderSection_MakeHeader.hxx>
#include <StepData_StepModel.hxx>
#include <StepBasic_Product.hxx>
#include <StepRepr_NextAssemblyUsageOccurrence.hxx>
#include <TCollection_HAsciiString.hxx>
#include <XSControl_WorkSession.hxx>
#include <cerrno>
#include <cstdlib>
#include <ctime>
#include <gp_Ax1.hxx>
#include <gp_Trsf.hxx>
#include <Standard_Failure.hxx>
#include <TopAbs_Orientation.hxx>
#include <TopAbs_ShapeEnum.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <TCollection_AsciiString.hxx>
#include <TopoDS.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Shape.hxx>
#include <TopoDS_Shell.hxx>
#include <TopoDS_Solid.hxx>
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <exception>
#include <fstream>
#include <limits>
#include <mutex>
#include <new>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
#include "naming_adapters.hpp"

using namespace cadkit_internal;

namespace {

// OCCT reports STEP transfers on standard output, which belongs to the program: a server may speak a protocol there.
void report_on_standard_error() {
    static std::once_flag once;
    std::call_once(once, [] {
        const auto& messenger = Message::DefaultMessenger();
        messenger->RemovePrinters(STANDARD_TYPE(Message_PrinterOStream));
        messenger->AddPrinter(new Message_PrinterOStream("cerr", false));
    });
}

} // namespace

namespace cadkit_internal {

cad_result import_step_shape(const char* path, cad_shape* out_shape) {
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP path must not be null or empty");
    }

    try {
        report_on_standard_error();
        TopoDS_Shape imported;
        DESTEP_Provider provider(new DESTEP_ConfigurationNode());
        if (!provider.Read(TCollection_AsciiString(path), imported) || imported.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP import failed");
        }
        return insert_shape(std::move(imported), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

cad_result export_step_shape(cad_shape handle, const char* path) {
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP path must not be null or empty");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(handle, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        // Reproducible exports use the same public build timestamp convention as other artifacts.
        // Without SOURCE_DATE_EPOCH, preserve OCCT's normal creation-time header.
        char timestamp[32] = {};
        const char* epoch_text = std::getenv("SOURCE_DATE_EPOCH");
        if (epoch_text != nullptr && epoch_text[0] != '\0') {
            char* end = nullptr;
            errno = 0;
            const auto seconds = std::strtoll(epoch_text, &end, 10);
            const auto epoch = static_cast<std::time_t>(seconds);
            if (errno != 0 || end == epoch_text || *end != '\0' || seconds < 0 ||
                static_cast<long long>(epoch) != seconds) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "Invalid SOURCE_DATE_EPOCH for STEP export");
            }
            std::tm utc = {};
#ifdef _WIN32
            const bool valid_time = gmtime_s(&utc, &epoch) == 0;
#else
            const bool valid_time = gmtime_r(&epoch, &utc) != nullptr;
#endif
            if (!valid_time || std::strftime(timestamp, sizeof(timestamp), "%Y-%m-%dT%H:%M:%S", &utc) == 0) {
                return fail(CAD_ERROR_INVALID_ARGUMENT, "SOURCE_DATE_EPOCH is outside STEP timestamp range");
            }
        }
        report_on_standard_error();
        DESTEP_Provider provider(new DESTEP_ConfigurationNode());
        Handle(XSControl_WorkSession) session;
        if (!provider.Write(TCollection_AsciiString(path), source, session)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP export failed");
        }
        if (timestamp[0] != '\0') {
            // Retain the provider's units, transfer settings and model. OCCT also uses
            // process-global counters for generated product/usage ids; number these per file.
            STEPControl_Writer writer(session, false);
            const auto model = writer.Model();
            int product_id = 0, occurrence_id = 0;
            for (int index = 1; index <= model->NbEntities(); ++index) {
                const auto entity = model->Value(index);
                const auto product = occ::down_cast<StepBasic_Product>(entity);
                if (!product.IsNull()) {
                    const auto name = new TCollection_HAsciiString(("Product " + std::to_string(++product_id)).c_str());
                    product->SetId(name);
                    product->SetName(name);
                }
                const auto occurrence = occ::down_cast<StepRepr_NextAssemblyUsageOccurrence>(entity);
                if (!occurrence.IsNull()) {
                    occurrence->SetId(new TCollection_HAsciiString(std::to_string(++occurrence_id).c_str()));
                }
            }
            APIHeaderSection_MakeHeader header(model);
            header.SetTimeStamp(new TCollection_HAsciiString(timestamp));
            header.Apply(writer.Model());
            if (writer.Write(path) != IFSelect_RetDone) {
                return fail(CAD_ERROR_OPERATION_FAILED, "Reproducible STEP export failed");
            }
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

} // namespace cadkit_internal

extern "C" CADKIT_API cad_result cad_step_import(
    const char* path,
    cad_shape* out_shape) {
    clear_error();
    return import_step_shape(path, out_shape);
}

extern "C" CADKIT_API cad_result cad_step_import_text(
    const char* text,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (text == nullptr || text[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STEP text must not be null or empty");
    }

    try {
        report_on_standard_error();
        std::istringstream stream(text);
        STEPControl_Reader reader;
        if (reader.ReadStream("cadkit-memory.step", stream) != IFSelect_RetDone) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text import failed");
        }
        if (reader.TransferRoots() == 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text contains no transferable roots");
        }
        auto imported = reader.OneShape();
        if (imported.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STEP text import produced an empty shape");
        }
        return insert_shape(std::move(imported), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_step_export(
    cad_shape shape,
    const char* path) {
    clear_error();
    return export_step_shape(shape, path);
}

extern "C" CADKIT_API cad_result cad_brep_import(
    const char* path,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "BREP path must not be null or empty");
    }

    try {
        std::ifstream file(path, std::ios::in | std::ios::binary);
        if (!file.is_open()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "BREP file could not be opened");
        }
        BRep_Builder builder;
        TopoDS_Shape imported;
        BRepTools::Read(imported, file, builder);
        if (imported.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "BREP import failed");
        }
        return insert_shape(std::move(imported), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_brep_export(
    cad_shape shape,
    const char* path) {
    clear_error();
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "BREP path must not be null or empty");
    }

    TopoDS_Shape source;
    const auto copy_result = copy_shape(shape, source);
    if (copy_result != CAD_OK) {
        return copy_result;
    }

    try {
        if (!BRepTools::Write(source, path)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "BREP export failed");
        }
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

namespace {

struct StlTri {
    double v[3][3];
};

struct QuantizedVertexKey {
    std::int64_t x;
    std::int64_t y;
    std::int64_t z;

    bool operator==(const QuantizedVertexKey& o) const {
        return x == o.x && y == o.y && z == o.z;
    }
};

struct QuantizedVertexHash {
    std::size_t operator()(const QuantizedVertexKey& k) const {
        std::size_t h = static_cast<std::size_t>(k.x) * 73856093ull;
        h ^= static_cast<std::size_t>(k.y) * 19349663ull;
        h ^= static_cast<std::size_t>(k.z) * 83492791ull;
        return h;
    }
};

struct UndirectedEdgeKey {
    std::uint32_t a;
    std::uint32_t b;

    bool operator==(const UndirectedEdgeKey& o) const {
        return a == o.a && b == o.b;
    }
};

struct UndirectedEdgeHash {
    std::size_t operator()(const UndirectedEdgeKey& k) const {
        return (static_cast<std::size_t>(k.a) << 32u) ^ static_cast<std::size_t>(k.b);
    }
};

float read_f32_le(const std::uint8_t* ptr) {
    std::uint32_t bits = 0;
    for (int i = 0; i < 4; ++i) {
        bits |= static_cast<std::uint32_t>(ptr[i]) << (8 * i);
    }
    float out = 0.0f;
    std::memcpy(&out, &bits, sizeof(float));
    return out;
}

bool parse_stl_triangles(const std::vector<std::uint8_t>& bytes, std::vector<StlTri>& out_tris) {
    out_tris.clear();
    if (bytes.size() >= 84u) {
        std::uint32_t tri_count = 0;
        for (int i = 0; i < 4; ++i) {
            tri_count |= static_cast<std::uint32_t>(bytes[80u + i]) << (8 * i);
        }
        const std::uint64_t expected_size = 84ull + static_cast<std::uint64_t>(tri_count) * 50ull;
        if (tri_count > 0u && expected_size == bytes.size()) {
            out_tris.reserve(tri_count);
            for (std::uint32_t t = 0; t < tri_count; ++t) {
                const std::uint8_t* rec = bytes.data() + 84u + static_cast<std::size_t>(t) * 50u;
                StlTri tri{};
                bool finite = true;
                for (int v = 0; v < 3; ++v) {
                    const std::uint8_t* vp = rec + 12u + static_cast<std::size_t>(v) * 12u;
                    for (int c = 0; c < 3; ++c) {
                        const double val = static_cast<double>(read_f32_le(vp + static_cast<std::size_t>(c) * 4u));
                        if (!std::isfinite(val)) finite = false;
                        tri.v[v][c] = val;
                    }
                }
                if (!finite) return false;
                out_tris.push_back(tri);
            }
            return !out_tris.empty();
        }
    }

    // ASCII STL parser.
    std::string text(reinterpret_cast<const char*>(bytes.data()), bytes.size());
    std::istringstream iss(text);
    std::string token;
    std::vector<double> loop_coords;
    loop_coords.reserve(9);
    while (iss >> token) {
        std::string lower;
        lower.reserve(token.size());
        for (unsigned char ch : token) lower.push_back(static_cast<char>(std::tolower(ch)));
        if (lower == "vertex") {
            double x = 0.0, y = 0.0, z = 0.0;
            if (!(iss >> x >> y >> z)) return false;
            if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return false;
            loop_coords.push_back(x);
            loop_coords.push_back(y);
            loop_coords.push_back(z);
            if (loop_coords.size() == 9u) {
                StlTri tri{};
                for (int v = 0; v < 3; ++v) {
                    tri.v[v][0] = loop_coords[static_cast<std::size_t>(v * 3 + 0)];
                    tri.v[v][1] = loop_coords[static_cast<std::size_t>(v * 3 + 1)];
                    tri.v[v][2] = loop_coords[static_cast<std::size_t>(v * 3 + 2)];
                }
                out_tris.push_back(tri);
                loop_coords.clear();
            }
        }
    }
    return loop_coords.empty() && !out_tris.empty();
}

} // namespace

extern "C" CADKIT_API cad_result cad_stl_import(
    const char* path,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    if (path == nullptr || path[0] == '\0') {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "STL path must not be null or empty");
    }

    try {
        std::ifstream file(path, std::ios::in | std::ios::binary | std::ios::ate);
        if (!file.is_open()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL file could not be opened");
        }
        const auto end_pos = file.tellg();
        if (end_pos <= 0) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL file is empty");
        }
        std::vector<std::uint8_t> bytes(static_cast<std::size_t>(end_pos));
        file.seekg(0, std::ios::beg);
        if (!file.read(reinterpret_cast<char*>(bytes.data()), static_cast<std::streamsize>(bytes.size()))) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL file could not be read");
        }

        std::vector<StlTri> tris;
        if (!parse_stl_triangles(bytes, tris)) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL file contains no valid triangles");
        }

        constexpr double kQuantScale = 1e6;
        std::unordered_map<QuantizedVertexKey, std::uint32_t, QuantizedVertexHash> vertex_map;
        std::vector<TopoDS_Vertex> vertices;
        std::unordered_map<UndirectedEdgeKey, TopoDS_Edge, UndirectedEdgeHash> edge_map;

        auto intern_vertex = [&](const double p[3]) -> std::uint32_t {
            const QuantizedVertexKey key{
                static_cast<std::int64_t>(std::llround(p[0] * kQuantScale)),
                static_cast<std::int64_t>(std::llround(p[1] * kQuantScale)),
                static_cast<std::int64_t>(std::llround(p[2] * kQuantScale))
            };
            const auto it = vertex_map.find(key);
            if (it != vertex_map.end()) return it->second;
            const auto idx = static_cast<std::uint32_t>(vertices.size());
            vertices.push_back(BRepBuilderAPI_MakeVertex(gp_Pnt(p[0], p[1], p[2])).Vertex());
            vertex_map.emplace(key, idx);
            return idx;
        };

        auto intern_edge = [&](std::uint32_t a, std::uint32_t b, TopoDS_Edge& out_edge) -> bool {
            if (a == b) return false;
            const bool forward = a < b;
            const UndirectedEdgeKey key{forward ? a : b, forward ? b : a};
            const auto it = edge_map.find(key);
            if (it != edge_map.end()) {
                out_edge = forward ? it->second : TopoDS::Edge(it->second.Reversed());
                return true;
            }
            BRepBuilderAPI_MakeEdge mk(vertices[key.a], vertices[key.b]);
            if (!mk.IsDone()) return false;
            const TopoDS_Edge base_edge = mk.Edge();
            edge_map.emplace(key, base_edge);
            out_edge = forward ? base_edge : TopoDS::Edge(base_edge.Reversed());
            return true;
        };

        BRepBuilderAPI_Sewing sewing(1e-5);
        std::size_t added_faces = 0;
        for (const auto& tri : tris) {
            const double ux = tri.v[1][0] - tri.v[0][0];
            const double uy = tri.v[1][1] - tri.v[0][1];
            const double uz = tri.v[1][2] - tri.v[0][2];
            const double vx = tri.v[2][0] - tri.v[0][0];
            const double vy = tri.v[2][1] - tri.v[0][1];
            const double vz = tri.v[2][2] - tri.v[0][2];
            const double cx = uy * vz - uz * vy;
            const double cy = uz * vx - ux * vz;
            const double cz = ux * vy - uy * vx;
            if (cx * cx + cy * cy + cz * cz <= 1e-24) continue;

            const std::uint32_t i0 = intern_vertex(tri.v[0]);
            const std::uint32_t i1 = intern_vertex(tri.v[1]);
            const std::uint32_t i2 = intern_vertex(tri.v[2]);
            if (i0 == i1 || i1 == i2 || i2 == i0) continue;

            TopoDS_Edge e0, e1, e2;
            if (!intern_edge(i0, i1, e0) || !intern_edge(i1, i2, e1) || !intern_edge(i2, i0, e2)) continue;
            BRepBuilderAPI_MakeWire wire_maker(e0, e1, e2);
            if (!wire_maker.IsDone()) continue;
            BRepBuilderAPI_MakeFace face_maker(wire_maker.Wire(), true);
            if (!face_maker.IsDone()) continue;
            sewing.Add(face_maker.Face());
            ++added_faces;
        }
        if (added_faces == 0u) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL file produced no non-degenerate faces");
        }

        sewing.Perform();
        const TopoDS_Shape sewed = sewing.SewedShape();
        if (sewed.IsNull()) {
            return fail(CAD_ERROR_OPERATION_FAILED, "STL sewing produced an empty shape");
        }

        std::vector<TopoDS_Solid> solids;
        for (TopExp_Explorer exp(sewed, TopAbs_SHELL); exp.More(); exp.Next()) {
            TopoDS_Shell shell = TopoDS::Shell(exp.Current());
            if (!BRep_Tool::IsClosed(shell)) continue;
            BRepBuilderAPI_MakeSolid solid_maker(shell);
            if (!solid_maker.IsDone()) continue;
            TopoDS_Solid solid = solid_maker.Solid();
            BRepLib::OrientClosedSolid(solid);
            solids.push_back(solid);
        }

        TopoDS_Shape result;
        if (solids.size() == 1u) {
            result = solids[0];
        } else if (solids.size() > 1u) {
            BRep_Builder builder;
            TopoDS_Compound compound;
            builder.MakeCompound(compound);
            for (const auto& s : solids) builder.Add(compound, s);
            result = compound;
        } else {
            result = sewed;
        }
        ShapeUpgrade_UnifySameDomain unifier(result, true, true, false);
        unifier.Build();
        if (!unifier.Shape().IsNull()) {
            result = unifier.Shape();
        }
        return insert_shape(std::move(result), out_shape);
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

namespace {

// Bytes of a shape: magic, format, naming scheme, OCCT version text, name and B-rep section sizes, the sections, and an
// FNV-1a checksum of everything before it. Little-endian. See cadkit.h.
constexpr char kShapeMagic[4] = {'C', 'K', 'S', 'H'};
constexpr std::uint32_t kShapeFormat = 1;

std::uint64_t shape_checksum(const std::uint8_t* data, std::size_t size) {
    std::uint64_t hash = 1469598103934665603ull;
    for (std::size_t i = 0; i < size; ++i) {
        hash ^= data[i];
        hash *= 1099511628211ull;
    }
    return hash;
}

void put_u32(std::vector<std::uint8_t>& out, std::uint32_t value) {
    for (int i = 0; i < 4; ++i) out.push_back(static_cast<std::uint8_t>((value >> (8 * i)) & 0xffu));
}

void put_u64(std::vector<std::uint8_t>& out, std::uint64_t value) {
    for (int i = 0; i < 8; ++i) out.push_back(static_cast<std::uint8_t>((value >> (8 * i)) & 0xffu));
}

void put_text(std::vector<std::uint8_t>& out, const std::string& text) {
    put_u32(out, static_cast<std::uint32_t>(text.size()));
    out.insert(out.end(), text.begin(), text.end());
}

void put_texts(std::vector<std::uint8_t>& out, const std::vector<std::string>& texts) {
    put_u32(out, static_cast<std::uint32_t>(texts.size()));
    for (const auto& text : texts) put_text(out, text);
}

void put_text_lists(std::vector<std::uint8_t>& out, const std::vector<std::vector<std::string>>& lists) {
    put_u32(out, static_cast<std::uint32_t>(lists.size()));
    for (const auto& list : lists) put_texts(out, list);
}

struct ByteReader {
    const std::uint8_t* data;
    std::size_t size;
    std::size_t position = 0;

    bool u32(std::uint32_t& value) {
        if (size - position < 4) return false;
        value = 0;
        for (int i = 0; i < 4; ++i) value |= static_cast<std::uint32_t>(data[position + i]) << (8 * i);
        position += 4;
        return true;
    }
    bool text(std::string& value) {
        std::uint32_t length = 0;
        if (!u32(length) || size - position < length) return false;
        value.assign(reinterpret_cast<const char*>(data + position), length);
        position += length;
        return true;
    }
    bool texts(std::vector<std::string>& values) {
        std::uint32_t count = 0;
        // Every entry takes at least four bytes, so a count beyond that is damage, not a reason to allocate.
        if (!u32(count) || count > (size - position) / 4) return false;
        values.resize(count);
        for (auto& value : values) if (!text(value)) return false;
        return true;
    }
    bool text_lists(std::vector<std::vector<std::string>>& values) {
        std::uint32_t count = 0;
        if (!u32(count) || count > (size - position) / 4) return false;
        values.resize(count);
        for (auto& value : values) if (!texts(value)) return false;
        return true;
    }
};

std::string brep_bytes(const TopoDS_Shape& shape) {
    std::ostringstream stream(std::ios::out | std::ios::binary);
    BinTools::Write(shape, stream, false, false, BinTools_FormatVersion_CURRENT);
    return stream.str();
}

TopoDS_Shape brep_from_bytes(const char* data, std::size_t size) {
    std::istringstream stream(std::string(data, size), std::ios::in | std::ios::binary);
    TopoDS_Shape restored;
    BinTools::Read(restored, stream);
    return restored;
}

// OCCT's reader does not return what the writer was given: it rebuilds every location with gp_Trsf::SetValues (divide by the
// cube root of the determinant, then Gram-Schmidt) and every surface placement with gp_Ax3 (Y recomputed as N x X), which
// moves last bits and flips signed zeros. Round-off makes that converge over a few passes instead of one (a box with all its
// edges chamfered takes five). The bytes handed out are the fixed point, so reading them and writing again gives them back
// exactly, and everything built from a restored shape (meshes included) is the same whether it came from this process or a
// cache. The bound is generous: no shape has needed more than six writes.
constexpr int kCanonicalPasses = 32;

std::string canonical_brep_bytes(const TopoDS_Shape& shape) {
    std::vector<std::string> seen;
    auto bytes = brep_bytes(shape);
    for (int pass = 0; pass < kCanonicalPasses; ++pass) {
        const auto restored = brep_from_bytes(bytes.data(), bytes.size());
        auto next = brep_bytes(restored);
        if (next == bytes) return bytes;
        seen.push_back(std::move(bytes));
        const auto it = std::find(seen.begin(), seen.end(), next);
        if (it != seen.end()) {
            // If libm/OCCT enters a short floating-point round-trip cycle (e.g. a 1-ULP or signed-zero toggle), pick the
            // lexicographically smallest state in the cycle so write(read(b)) == b still holds deterministically.
            return *std::min_element(it, seen.end());
        }
        bytes = std::move(next);
    }
    throw std::runtime_error("shape did not reach a canonical form");
}

int subshape_count(const TopoDS_Shape& shape, TopAbs_ShapeEnum type) {
    naming::ShapeIndex index;
    TopExp::MapShapes(shape, type, index);
    return index.Extent();
}

}  // namespace

extern "C" CADKIT_API cad_result cad_shape_write_bytes(
    cad_shape shape,
    std::uint8_t* output,
    std::uint32_t* byte_capacity) {
    clear_error();
    if (byte_capacity == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "byte_capacity must not be null");
    }
    // An unnamed shape writes an empty names section (a named one always writes its counts), and reads back unnamed.
    const bool unnamed = all_unnamed({shape});
    naming::NamedShape named;
    const auto copied = copy_named_shape(shape, named, !unnamed);
    if (copied != CAD_OK) return copied;
    try {
        const auto brep = canonical_brep_bytes(named.shape);

        std::vector<std::uint8_t> names;
        if (!unnamed) {
            put_texts(names, named.names->faces);
            put_texts(names, named.names->edges);
            put_texts(names, named.names->vertices);
            put_texts(names, named.names->solids);
            put_text_lists(names, named.names->face_aliases);
            put_text_lists(names, named.names->solid_aliases);
        }

        if (brep.size() > 0x7fffffffu || names.size() > 0x7fffffffu) {
            return fail(CAD_ERROR_OUT_OF_MEMORY, "shape exceeds 32-bit range");
        }
        std::vector<std::uint8_t> bytes;
        bytes.reserve(brep.size() + names.size() + 128);
        bytes.insert(bytes.end(), kShapeMagic, kShapeMagic + 4);
        put_u32(bytes, kShapeFormat);
        put_u32(bytes, naming::kSchemeVersion);
        put_text(bytes, OCC_VERSION_STRING_EXT);
        put_u32(bytes, static_cast<std::uint32_t>(names.size()));
        put_u32(bytes, static_cast<std::uint32_t>(brep.size()));
        bytes.insert(bytes.end(), names.begin(), names.end());
        bytes.insert(bytes.end(), brep.begin(), brep.end());
        put_u64(bytes, shape_checksum(bytes.data(), bytes.size()));

        if (bytes.size() > 0xffffffffu) return fail(CAD_ERROR_OUT_OF_MEMORY, "shape exceeds 32-bit range");
        const auto required = static_cast<std::uint32_t>(bytes.size());
        const auto capacity = *byte_capacity;
        *byte_capacity = required;
        if (capacity < required || output == nullptr) {
            return fail(CAD_ERROR_BUFFER_TOO_SMALL, "shape output buffer is too small");
        }
        std::memcpy(output, bytes.data(), bytes.size());
        return CAD_OK;
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}

extern "C" CADKIT_API cad_result cad_shape_read_bytes(
    const std::uint8_t* data,
    std::uint32_t byte_count,
    cad_shape* out_shape) {
    clear_error();
    if (out_shape == nullptr) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "out_shape must not be null");
    }
    *out_shape = 0;
    // magic, format, scheme, text length, names size, B-rep size, checksum
    constexpr std::size_t kMinimum = 4 + 4 + 4 + 4 + 4 + 4 + 8;
    if (data == nullptr || byte_count < kMinimum) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are truncated");
    }
    if (std::memcmp(data, kShapeMagic, 4) != 0) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "not shape bytes");
    }
    const std::size_t body = byte_count - 8;
    std::uint64_t stored = 0;
    for (int i = 0; i < 8; ++i) stored |= static_cast<std::uint64_t>(data[body + i]) << (8 * i);
    if (stored != shape_checksum(data, body)) {
        return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are damaged (checksum mismatch)");
    }
    try {
        ByteReader reader{data, body, 4};
        std::uint32_t format = 0, scheme = 0, names_size = 0, brep_size = 0;
        std::string occt;
        if (!reader.u32(format) || !reader.u32(scheme) || !reader.text(occt) || !reader.u32(names_size) ||
            !reader.u32(brep_size)) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes are truncated");
        }
        if (format != kShapeFormat) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes have an unsupported format version");
        if (scheme != naming::kSchemeVersion) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes use another naming scheme");
        if (occt != OCC_VERSION_STRING_EXT) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes were written by another OCCT version");
        if (body - reader.position != static_cast<std::uint64_t>(names_size) + brep_size) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes have inconsistent section sizes");
        }

        if (names_size == 0) {
            // An unnamed shape (see cad_shape_write_bytes).
            TopoDS_Shape restored =
                brep_from_bytes(reinterpret_cast<const char*>(data + reader.position), brep_size);
            if (restored.IsNull()) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes hold no shape");
            return insert_shape(std::move(restored), out_shape, naming::unnamed_marker());
        }
        ByteReader names_reader{data + reader.position, names_size, 0};
        auto names = std::make_shared<naming::ElementMap>();
        if (!names_reader.texts(names->faces) || !names_reader.texts(names->edges) || !names_reader.texts(names->vertices) ||
            !names_reader.texts(names->solids) || !names_reader.text_lists(names->face_aliases) ||
            !names_reader.text_lists(names->solid_aliases) || names_reader.position != names_size) {
            return fail(CAD_ERROR_INVALID_ARGUMENT, "shape name section is damaged");
        }

        TopoDS_Shape restored =
            brep_from_bytes(reinterpret_cast<const char*>(data + reader.position + names_size), brep_size);
        if (restored.IsNull()) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape bytes hold no shape");

        const bool consistent =
            names->faces.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_FACE)) &&
            names->edges.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_EDGE)) &&
            names->vertices.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_VERTEX)) &&
            names->solids.size() == static_cast<std::size_t>(subshape_count(restored, TopAbs_SOLID)) &&
            names->face_aliases.size() == names->faces.size() && names->solid_aliases.size() == names->solids.size();
        if (!consistent) return fail(CAD_ERROR_INVALID_ARGUMENT, "shape names do not match the shape");
        return insert_shape(std::move(restored), out_shape, naming::ElementMapPtr(std::move(names)));
    } catch (const Standard_Failure& error) {
        return fail_occt(CAD_ERROR_OPERATION_FAILED, error);
    } catch (const std::bad_alloc& error) {
        return fail(CAD_ERROR_OUT_OF_MEMORY, error);
    } catch (const std::exception& error) {
        return fail(CAD_ERROR_OPERATION_FAILED, error);
    } catch (...) {
        return fail(CAD_ERROR_OPERATION_FAILED, "unknown native exception");
    }
}
