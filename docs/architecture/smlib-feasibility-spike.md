# Track K3: NVIDIA SMLib (`NVIDIA-Omniverse/usd-brep`) Feasibility Spike

- **Date:** 2026-12-26
- **Upstream Audited:** [`NVIDIA-Omniverse/usd-brep`](https://github.com/NVIDIA-Omniverse/usd-brep) tag `v2.0.0`, commit `f5aa90de99424f9beaec02f78cdcabbada3d2167` (2026-12-19)
- **Target Interface:** `cadkit::FeatureGraphExecutor` (`core/cadkit/core/src/feature_graph_executor.hpp`) and `core/cadkit/core/include/cadkit.h`
- **Host Environment:** Ubuntu Linux x86_64 (16 logical cores), `g++ 13.3.0`, `clang++ 18.1.3`, `cmake 3.30.5`, `ninja`
- **Baseline Engines:** OCCT `8.0.1` (`core/cadkit/third_party/occt`), Manifold `3.5.5` (`core/cadkit/vendor/manifold`)

---

## 1. Executive Recommendation

**Recommendation: DEFER** — Do **not** vendor or adopt SMLib behind `cadkit::FeatureGraphExecutor` today. Keep Materia's two-tier stack (**OCCT 8.0.1** for exact B-Rep/STEP/naming/manufacturing queries + **Manifold 3.5.5** for interactive fast-preview CSG), and re-evaluate SMLib only when one of two concrete triggers fires:

1. **Browser/WASM Exact B-Rep Requirement:** Materia needs resolution-independent exact B-Rep evaluation inside browser Web Workers where OCCT's LGPL-2.1 static-linking rules and ~30–45 MB `opencascade.js` payload are prohibitive (SMLib's Apache-2.0 license, ~12 MB stripped native footprint, zero external dependencies, and per-worker unshared-memory model are a strong fit).
2. **All-Apache-2.0 Kernel Independence:** Materia commits to eliminating LGPL-2.1 OCCT from commercial/cloud distributions and pairs SMLib with an independent STEP AP242 translator (or standardizes on OpenUSD `PrelimBrep`).

### Summary of Empirical Verdict

SMLib **exceeded expectations on standalone buildability, licensing, binary size, and B-Rep Boolean speed**:
- **100% standalone C++17:** `source/SMLib` + `source/SM_API` compiled with **zero OpenUSD, zero TBB, zero Boost, and zero third-party runtime dependencies** (`ldd` shows only `libstdc++`, `libm`, `libgcc_s`, `libc`).
- **100% Apache-2.0:** All 490 source/header files in `source/SMLib` and `source/SM_API` carry `SPDX-License-Identifier: Apache-2.0`.
- **Fast build & compact footprint:** Compiles from scratch in **1m 12s** (`clang++ 18.1.3`, **0 warnings**) / **1m 36s** (`g++ 13.3.0`, **1 warning**), producing **12.3 MB stripped** (`clang++`) / **14.4 MB stripped** (`g++`) shared libraries — **5.1× smaller** than the **63.11 MB** of stripped OCCT `.so` toolkits linked by `libcadkit-core.so`.
- **3.0×–4.0× faster exact B-Rep Booleans than OCCT:** On Materia's 32-op multi-hole adapter plate fixture, SMLib executed exact B-Rep Booleans in **115.9 ms** (`clang++`) / **125.7 ms** (`g++`) vs **368–492 ms** for OCCT, and **180–187 ms** end-to-end with tessellation vs **402–539 ms** warm OCCT (**687.5 ms** cold) and **56 ms** Manifold. All 45 faces stayed 100% exact analytic geometry (`19 Plane`, `26 Cylinder`, `0 BSpline`, volume relative error `2.78e-10`). All 15 `cad_feature_op` opcodes were prototyped and validated.

However, **four hard architectural/product blockers prevent a near-term "Go"**:
1. **Zero STEP/IGES File Translation:** SMLib has no STEP AP214/AP242 or IGES file reader/writer (`SmSTEPSurface` is only an analytic UV evaluator; `NL_Iges` is only low-level entity math). Native I/O is `.smb` and OpenUSD `PrelimBrep`. Even upstream's own `usd_to_occt` converter currently fails `BRepCheck_Analyzer` on cylinders, spheres, and plates-with-holes ([GitHub #76]). Materia cannot drop OCCT (`TKDESTEP`) without a separate STEP translator, which would mean shipping *both* OCCT and SMLib (negating binary-size and LGPL-2.1 benefits).
2. **Process-Only Concurrency (Not Thread-Safe In-Process):** `SM_API` uses an unlocked process-global default `SmContext` with mutable traversal mark counters (`m_lCurrentMark*`). Upstream explicitly forbids concurrent `SmApi*` calls across threads in one process (`.agents/operations/concurrency.md`). Materia's `cadkit-feature-graph-smoke` and `cadkit-manifold-feature-graph-smoke` require safe in-process multi-threaded execution; serializing SMLib behind a global mutex would bottleneck multi-document/server recompute.
3. **Topological Naming (`ElementMap`) & C API Coupling:** `SM_API` does not expose OCCT-style `Modified`/`Generated`/`IsDeleted` history maps. Rebuilding `cadkit_naming::ElementMap` requires hooking kernel-level `SmContext::m_pUserNotifyCallback` (`SmTopologyChangeCallback`) + `SmAttribute` propagation (`SM_AI_REPLACE_COMPOSITES`) while defending against pointer-reuse aliasing across ~100+ additional `cadkit.h` APIs (witness rays, z-slab integration, 2D sketch/planar ops, sheet-metal bend region, canonical shape bytes).
4. **Upstream Governance & Tessellation/Fillet Maturity:** Upstream's `README.md` states *"This project is currently not accepting contributions"* (Apache-2.0 releases by NVIDIA, closed PRs — any Materia fix requires a fork or waiting on upstream). `KNOWN_ISSUES.md` lists ~30 active bugs in v2.0.0, including inside-out triangles next to fillets, sphere-pole triangle spikes, inverted triangles on thin rings/holed cylinders, cavity-union returning volume 0 ([GitHub #50]), and chained-fillet failures ([GitHub #29], reproduced in our harness).

---

## 2. Upstream Audit: Repository, Lineage, License & Dependencies

### 2.1 Repository & Activity

- **URL:** `https://github.com/NVIDIA-Omniverse/usd-brep`
- **Release Tags:** `v1.0.0`, `v1.0.1`, `v1.0.2`, `v1.1.0`, `v2.0.0` (commit `f5aa90de`, 2026-12-19). Active NVIDIA maintenance and rapid bug-fix cadence (`CHANGELOG.md` documents extensive fixes across v1.1.0 and v2.0.0, including breaking `BrepArray` → `PrelimBrep` schema alignment with AOUSD `UsdSolid`).
- **Governance:** Closed-PR open-source model (*"This project is currently not accepting contributions"*; issues/bug reports accepted via GitHub Issues).
- **Technical Lineage:** Internal code prefixes (`NL_*` / `gw_SURFACE` / `Sm*`) show SMLib is NVIDIA's modernized C++17 evolution of the Solid Modeling Solutions B-Rep + NLib NURBS kernel family (originally Piegl & Tiller's NLib + SMLib), cleaned up to compile warning-free under MSVC `/W4 /WX`, GCC `-Wall -Wshadow=local -Werror`, and Clang.
- **Upstream Build System:** Premake5 + NVIDIA Packman (`repo.sh` / `premake5.lua`). Note that full USD builds require NVIDIA's internal Artifactory for some Packman packages (`BUILDING.md`), **but the standalone kernel (`SMLib` + `SM_API`) does not use Packman, OpenUSD, or Premake5 at all** — a 25-line CMake file compiled every file cleanly offline.

### 2.2 Source Tree Breakdown

Measured from shallow clone of `v2.0.0` (total repo checkout 90 MB including test `.smb`/USD assets):

| Component | C/C++ Files | Lines of Code | Source Size | Mandatory External Deps |
|---|---:|---:|---:|---|
| **`source/SMLib`** (core B-Rep + NLib kernel) | **462** | **972,297** | **38.64 MB** | **None** (pure C++17 + libc/libm) |
| **`source/SM_API`** (high-level C-style C++ API) | **28** | **12,990** | **0.47 MB** | **`SMLib` only** |
| **Standalone Kernel Subtotal (`SMLib` + `SM_API`)** | **490** | **985,287** | **39.11 MB** | **None** |
| `source/SM_API_USD` + `BREP_SM_USD` + `BREP_USD_DATA` + `BREP_STAGING` + `USD_BREP_UTILS` | 74 | 28,545 | 1.23 MB | OpenUSD 26.08/25.11, oneTBB, Python 3.12 |
| `source/OCCT_BREP_IMPORT` + `OCCT_BREP_EXPORT` | 19 | 12,608 | 0.43 MB | OCCT, OpenUSD |
| `source/HYDRA_USD_BREP` | 10 | 1,187 | 0.04 MB | OpenUSD Imaging / Hydra, OpenSubdiv |
| `source/SmPyLib` + `SmPyDevLib` | 35 | 12,005 | 0.51 MB | pybind11, Python 3.12, OpenUSD |
| **Entire `source/` tree** | **628** | **1,039,632** | **41.33 MB** | — |

**Scale comparison against Materia's current kernels:**

| Kernel | Source Files | LOC | Source Size | License |
|---|---:|---:|---:|---|
| **OCCT 8.0.1** (`core/cadkit/third_party/occt/src`) | 13,853 | 2,854,553 | 93.51 MB | LGPL-2.1-only + OCCT Exception 1.0 |
| **SMLib + SM_API 2.0.0** (standalone kernel) | 490 | 985,287 | 39.11 MB | **Apache-2.0** |
| **Manifold 3.5.5** (`core/cadkit/vendor/manifold`) | 44 | 22,483 | 0.76 MB | **Apache-2.0** (linalg.h Unlicense) |

### 2.3 License & Dependency Audit

- **SPDX Audit of `source/SMLib` + `source/SM_API`:** Automated scan of all **490** `.h`/`.cpp` files confirmed **490 / 490** carry `SPDX-License-Identifier: Apache-2.0` (`Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES`), with **0** files missing SPDX headers and **0** third-party/proprietary subcomponents inside the kernel directories.
- **Repository-level exceptions (outside standalone kernel):** `repo.sh`, `repo.bat`, and `tools/repoman/repoman_bootstrapper.py` are MIT-licensed. OpenUSD (Tomorrow Open Source Technology License 1.0), oneTBB (Apache-2.0), MaterialX (Apache-2.0), OpenSubdiv (Modified Apache-2.0), CPython (PSF-2.0), pybind11 (BSD-3-Clause), and optional GUI tools (`PySide6-Essentials` LGPL/GPL) are **not touched** when building standalone `SMLib` + `SM_API`.
- **Header Include Audit of `source/SMLib` + `source/SM_API`:**
  - **OpenUSD:** 0 includes.
  - **Boost / Eigen / OpenMP:** 0 includes.
  - **oneTBB:** 6 includes (`SmBrep.cpp`, `SmTess.cpp`, `SmTopologyIntersector.cpp`, `NL_Util.cpp`, `SmMemory.cpp`), all strictly guarded behind `#ifdef SM_USE_TBB` or `#ifdef SM_USE_TBB_SCALABLE` (both **off** by default).
  - **OS / POSIX:** 1 `pthread.h` include (`SmThreadLocalStorage.cpp`, strictly guarded behind `#if !defined(_WIN32) && defined(SM_USE_THREADS)`, **off** by default); 4 `<windows.h>` includes (strictly `#ifdef _WIN32`).
  - **Runtime `ldd` on standalone `libSMLib.so` and `libSM_API.so`:** ONLY `libstdc++.so.6`, `libm.so.6`, `libgcc_s.so.1`, `libc.so.6`.

---

## 3. Empirical Build, Footprint & Performance Benchmarks

### 3.1 Standalone C++17 Compilation & Binary Sizes

Built offline in `/tmp/smlib-spike` via CMake + Ninja (`Release`, `-O3`, `-DNDEBUG -DNOMINMAX -DSM_NO_DEBUG_CODE -DSM_NO_GFX_OUTPUT_CODE`, C++17, 239 translation units) on a 16-core Linux x86_64 host, with zero source edits to upstream:

| Target / Toolchain | Wall Time (16 cores) | User CPU | Warnings | Static `.a` (raw) | Shared `.so` (raw) | Shared `.so` (stripped) |
|---|---:|---:|---:|---:|---:|---:|
| **SMLib + SM_API (`g++ 13.3.0`)** | **1m 35.7s** | 14m 26s | **1** (`SmCrvInVolume.cpp:1571` `-Wmismatched-new-delete`) | 37.3 MB (`36M + 1.3M`) | 15.5 MB (`15M + 478K`) | **14.4 MB** (`14M + 401K`) |
| **SMLib + SM_API (`clang++ 18.1.3`)** | **1m 12.1s** | 12m 17s | **0** (with upstream's 7 clang `-Wno-*` flags) | 27.7 MB (`27M + 665K`) | 13.3 MB (`13M + 322K`) | **12.3 MB** (`12M + 261K`) |
| **OCCT 8.0.1** (26 linked `libTK*.so` of `cadkit-core`) | ~30–60 min (full prefix) | — | — | — | 63.11 MB | **63.11 MB** (prebuilt release stripped) |
| **Manifold 3.5.5** (`libcadkit-manifold.a`) | ~4s | — | 0 | 1.8 MB | — | **1.8 MB** (static stripped) |

*Note on `-fno-exceptions` with `clang++`:** SMLib does not use exceptions for control flow or error handling (0 `catch` blocks across 985K LOC; all API errors return `SmApiStatus`). However, `source/SMLib/inc/SmConfig.h:64-66` defines `#define SM_USE_EXCEPTIONS 1` whenever `_DEBUG` is not set, which activates `throw std::bad_alloc()` on OOM in `SmMemory.h:206`, `SmMemory.cpp`, and `SmMessages.cpp`. Guarding `SM_USE_EXCEPTIONS` on `#ifdef __cpp_exceptions` (a 1-line patch) would make all 239 TUs compile cleanly under `-fno-exceptions`.

### 3.2 Head-to-Head Benchmark: 32-Op Multi-Hole Adapter Plate

A standalone C++ prototype harness mapped Materia's exact 128-byte POD `cad_feature_op` struct onto `SM_API` and ran the exact 32-op multi-hole plate fixture from `core/cadkit/tests/manifold_feature_graph_smoke.cpp` (`200 × 140 × 15 mm` plate, raised cylindrical boss `r=28, h=12`, central through-bore `r=16`, 4×4 grid of 16 mounting holes `r=3.2`, 4 counterbored dowel holes `r=4 / r=7`, and 2 rectangular side relief notches; exact analytic volume = **407,416.57 mm³**).

Tessellation parameters were matched as closely as possible: OCCT `{linear_deflection=0.2, angular_deflection=0.5 rad ≈ 28.65°}`, SMLib `{dChordHeightTol=0.2, dCurveAngleTolDeg=28.65, dSurfaceAngleTolDeg=28.65}`, Manifold `circular_segments=48`. Three consecutive runs were measured per engine on the same host:

| Engine / Mode | Exec (ms) warm | Tess (ms) warm | Total (ms) warm | Cold Run 0 (ms) | Faces / Edges | Triangles | Volume (mm³) | Rel. Error | Geometry Type |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| **OCCT 8.0.1** (unnamed) | 368.4 – 491.6 | 33.2 – 47.5 | **401.5 – 539.1** | 504.5 *(687.5 in smoke test)* | 45 / 114 | 2,892 | 407,416.57 | `< 1e-9` | Exact B-Rep |
| **OCCT 8.0.1** (named `ElementMap`) | 401.6 – 420.1 | 33.2 – 33.8 | **435.4 – 453.2** | 618.6 | 45 / 114 | 2,892 | 407,416.57 | `< 1e-9` | Exact B-Rep + Naming |
| **SMLib 2.0.0** (`clang++`, seq cuts) | **115.9** | 64.0 – 64.4 | **179.8 – 180.3** | 221.9 | **45 / 114** | 1,920 | **407,416.57** | `2.78e-10` | **Exact B-Rep (19 Plane, 26 Cyl)** |
| **SMLib 2.0.0** (`g++`, seq cuts) | **125.7 – 126.5** | 59.2 – 62.1 | **185.8 – 187.9** | 246.2 – 275.5 | **45 / 114** | 1,920 | **407,416.57** | `2.78e-10` | **Exact B-Rep (19 Plane, 26 Cyl)** |
| **SMLib 2.0.0** (`g++`, batch union-then-cut) | 163.2 – 163.5 | 61.1 – 63.6 | **224.3 – 227.0** | 224.9 | 45 / 114 | 1,920 | 407,416.57 | `2.78e-10` | Exact B-Rep |
| **Manifold 3.5.5** (`48 segs`, mesh CSG) | — | — | **55.6 – 57.0** | 56.4 *(67.6 in smoke test)* | — | 5,120 | 407,431.93 | `3.77e-5` | Faceted Mesh |

**Key benchmark takeaways:**
- **B-Rep Boolean execution:** SMLib is **~3.2×–4.0× faster** than OCCT (`115.9 ms` vs `368–492 ms`), producing the exact same topological counts (**45 faces, 114 edges**) and exact volume (`2.78e-10` rel error).
- **Tessellation:** SMLib's `SmApiTessellate` is **~1.8× slower** than OCCT's `BRepMesh` (`~62 ms` vs `~34 ms`), though producing fewer triangles (1,920 vs 2,892) at equivalent chord/angle tolerances.
- **Batch cut nuance:** `SmApiMergeBreps(arr, SM_BO_DIFFERENCE)` does **not** implement `arr[0] \ (arr[1] ∪ ... ∪ arr[n])` (testing it directly returned a `3,240 mm³` wrong body). Coalescing via `SmApiMergeBreps(tools, SM_BO_UNION)` followed by `SmApiBooleanDifference` gave the exact `407,416.57 mm³` solid, but was ~30% slower than sequential `SmApiBooleanDifference` (`163 ms` vs `126 ms`) because SMLib's sequential bbox culling skips disjoint holes cheaply.
- **Fast-preview gap:** Manifold remains **~3.2× faster** than SMLib end-to-end (`56 ms` vs `180 ms`) and is inherently thread-safe, so SMLib does not replace Manifold for interactive slider dragging.

### 3.3 Opcode & Fillet Robustness Probes

| Probe Case | SMLib 2.0.0 Result | OCCT 8.0.1 Result | Notes |
|---|---|---|---|
| `Box(30×20×10) + FilletAll(r=2)` | **PASS** (`vol=5804.70`, 26 faces, `35.1 ms`) | PASS | Exact manifold solid |
| `Box(30×20×10) + ChamferAll(d=1.5)` | **PASS** (`vol=5750.25`, 18 faces, `73.0 ms`) | PASS | Note: `SmApiChamferFillet` takes *chamfer face width* (`d * √2` for 90° edges), not leg setback! |
| `Box(30×20×10) + Hole(r=4) + FilletAll(r=1)` | **PASS** (`vol=5435.79`, 29 faces, `51.6 ms`) | **PASS** (`vol=5435.79`, `47.4 ms`) | Exact 6-digit volume match; filleted both box edges and hole rims |
| `Box(30×20×10) + FilletAll(2) + FilletAll(0.5)` | **FAIL** (`SmApiStatus=1001`) | **FAIL** (`rc=3`, `11.2 ms`) | Reproduces SMLib [GitHub #29] (filleting edge created by earlier fillet) |
| `Extrude(40×20 - 10×10 inner hole, h=10)` | **PASS** (`vol=7000.00`, 10 faces) | PASS | `SmApiCreateLinearSweep` handles outer + inner hole loops automatically |
| `Revolve(360° washer)` & `Revolve(180°)` | **PASS** (`4712.39` / `2356.19`, 4 / 6 faces) | PASS | `SmApiCreateRotationalSweep` |
| `LinearPattern(3×2 boxes)` | **PASS** (`vol=6000.00`, `4.1 ms`) | PASS | `SmApiBrepCopy` + `SmApiTranslate` + `SmApiMergeBreps(UNION)` |
| `CircularPattern(6 cylinders)` | **PASS** (`vol=3015.93`, `7.8 ms`) | PASS | `SmApiBrepCopy` + `SmApiRotate` + `SmApiMergeBreps(UNION)` |
| `Sphere(r=10) ∩ Box(octant)` | **PASS** (`vol=523.60`, `2.9 ms`) | PASS | Exact octant volume `4/3 π r³ / 8` |

---

## 4. Feature Matrix & Capability Comparison (OCCT vs Manifold vs SMLib)

### 4.1 `cad_feature_op` 15-Opcode Mapping

| Opcode | OCCT 8.0.1 (`OcctFeatureGraphExecutor`) | Manifold 3.5.5 (`ManifoldFeatureGraphExecutor`) | SMLib 2.0.0 (`SM_API` Prototype) |
|---|---|---|---|
| `BOX` | `BRepPrimAPI_MakeBox` (exact) | `Manifold::Cube` (exact mesh) | `SmApiCreateBox` (exact) |
| `CYLINDER` | `BRepPrimAPI_MakeCylinder` (exact) | `Manifold::Cylinder` (faceted) | `SmApiCreateCylinder` + `SmApiTransform` (exact) |
| `SPHERE` | `BRepPrimAPI_MakeSphere` (exact) | `Manifold::Sphere` (faceted) | `SmApiCreateSphere` (exact) |
| `HOLE` | `BRepAlgoAPI_Cut` (exact) | Coalesced `BatchBoolean(Add)` + `-` | `SmApiBooleanDifference` (exact) |
| `FUSE` | `BRepAlgoAPI_Fuse` (exact) | `+` (watertight mesh) | `SmApiBooleanUnion` (exact) |
| `CUT` | `BRepAlgoAPI_Cut` (exact) | Coalesced `-` (watertight mesh) | `SmApiBooleanDifference` (exact) |
| `COMMON` | `BRepAlgoAPI_Common` (exact) | `^` (watertight mesh) | `SmApiBooleanIntersection` (exact) |
| `TRANSLATE` | `BRepBuilderAPI_Transform` | `Manifold::Translate` | `SmApiTranslate` (mutates in-place; copy if shared) |
| `TRANSFORM` | `BRepBuilderAPI_Transform` (`gp_Ax3`) | `Manifold::Transform` (`mat3x4`) | `SmApiTransform` (`SmAxis2Placement`) |
| `FILLET_ALL` | `BRepFilletAPI_MakeFillet` (exact) | Pass-through / unsupported in strict mode | `SmApiCircularFillet` (exact; known limits on chained fillets) |
| `CHAMFER_ALL` | `BRepFilletAPI_MakeChamfer` (exact) | Pass-through / unsupported in strict mode | `SmApiChamferFillet` (exact; **API semantic mismatch**: width across chamfer face vs leg setback — needs edge-angle conversion for non-90° edges!) |
| `EXTRUDE` | `BRepBuilderAPI_MakeFace` + `MakePrism` | `Manifold::Extrude` (polygon) | `SmApiCreateLineSegment` + `SmApiCreateLinearSweep` (exact, multi-loop holes supported) |
| `REVOLVE` | `BRepBuilderAPI_MakeRevol` (exact) | `Manifold::Revolve` (faceted) | `SmApiCreateRotationalSweep` (exact; CW profiles produce inward surface normals per [GitHub #43]) |
| `LINEAR_PATTERN` | Compound / Fuse of copies | `BatchBoolean(Add)` of copies | `SmApiBrepCopy` + `SmApiTranslate` + `SmApiMergeBreps(UNION)` |
| `CIRCULAR_PATTERN` | Compound / Fuse of rotated copies | `BatchBoolean(Add)` of transformed copies | `SmApiBrepCopy` + `SmApiRotate`/`SmApiTransform` + `SmApiMergeBreps(UNION)` |

### 4.2 Beyond `FeatureGraph`: Core CAD Capability Matrix

| Capability | OCCT 8.0.1 | Manifold 3.5.5 | SMLib 2.0.0 |
|---|---|---|---|
| **STEP AP214/AP242 Import/Export** | **Full (`TKDESTEP`)** | None | **None** (`.smb` + OpenUSD `PrelimBrep` only; `usd_to_occt` bridge buggy per [GitHub #76]) |
| **IGES Import/Export** | Full (`TKDEIGES`) | None | **None** (`NL_Iges` is low-level entity math only, no file I/O) |
| **Topological Naming (`ElementMap`)** | **Full** (`Modified`/`Generated`/`IsDeleted` on `MakeShape`) | None (triangle mesh only) | **Not in `SM_API`** (requires custom kernel `SmTopologyChangeCallback` + `SmAttribute` bridge with pointer-reuse hazards) |
| **Analytic Surface Recognition** (`cad_face_surface_kind`, `cad_face_axis`) | **Full** (`BRepAdaptor_Surface`: Plane, Cylinder, Cone, Sphere, Torus, BSpline) | None (mesh only) | **Full** (`SmPlane`, `SmCylinder`, `SmCone`, `SmSphere`, `SmTorus`, `SmBSplineSurface` via `IsKindOf()` — verified 19 Plane / 26 Cyl on plate) |
| **Selected-Edge Fillet / Variable Fillet / Defeature** | Full (`BRepFilletAPI_MakeFillet`, `BRepAlgoAPI_Defeaturing`) | None | Full (`SmApiFilletEdges`, `SmApiFilletEdgesPerEdge`, `SmApiVariableRadiusFillet`, `SmApiRemoveFillet`) |
| **Shell / Offset / Loft / Sweep** | Full (`TKOffset`) | None / basic offset | Full (`SmApiShellBrepFull`, `SmApiOffsetBrepFull`, `SmApiCreateSkinPrimitive`, `SmApiCreateCurveSweep`) |
| **Sheet Metal Bend / Unbend** | Custom (`cad_sheet_bend_region_operation` in CadKit) | None | **Built-in kernel classes** (`SmSpaceBend`, `SmSpaceUnbend`, `SmBendVolume`, `SmUnbendVolume`, K-factor neutral plane) |
| **B-Rep Healing** | Full (`TKShHealing`) | Mesh repair only | Full (`SmApiHealBrep`, `SmApiStitchIntoSolid`, though known periodic-seam issues remain) |
| **Exact Distance / Closest Point / Spatial Queries** | Full (`BRepExtrema_DistShapeShape`, `BRepClass3d_SolidClassifier`, `IntCurvesFace`) | Mesh queries | Partial (`SmApiBrepClosestPoint`, `SmApiBrepDistance`, `SmApiBrepRelationship` — note [KNOWN_ISSUES] shallow-overlap bug; no drop-in replacement for CadKit's `cad_wall_witness_pairs` / `cad_z_slab_volumes`) |
| **Tessellation Quality** | Mature (`BRepMesh`, per-face triangulation & edge polygons) | Native mesh | `SmApiTessellate` → `SmPolyBrep` (retains `m_vOriginalFaces` face IDs, but `KNOWN_ISSUES.md` lists inverted triangles near fillets/rings/holed cylinders and sphere-pole spikes) |
| **In-Process Thread Safety** | **Safe** (isolated shapes/algos per thread; verified in CI) | **Safe** (immutable `Manifold` values; verified in CI) | **UNSAFE** (unlocked global `SmContext` traversal marks; process-per-worker only) |
| **License** | LGPL-2.1 + OCCT Exception | **Apache-2.0** | **Apache-2.0** |

---

## 5. WASM / Browser Cross-Compile Feasibility

SMLib is **significantly more WASM-friendly than OCCT**, though substantially heavier than Manifold:

| Criterion | Assessment | Evidence |
|---|---|---|
| **External Dependencies** | **Clean (Green)** | Zero OpenUSD, zero TBB, zero Boost, zero POSIX/pthreads when `SM_USE_THREADS` is undefined. |
| **C++ Exceptions & RTTI** | **Trivial Patch (Green)** | 0 `catch` blocks; only OOM `throw std::bad_alloc()` behind `SM_USE_EXCEPTIONS` (`SmConfig.h:65`, 1-line `#ifdef __cpp_exceptions` guard). Only 14 `dynamic_cast` sites (works with RTTI enabled or convertible to `IsKindOf()`). |
| **TLS / Threading** | **Workable (Yellow)** | `SmThreadLocalStorage.cpp:36` uses `static __thread bool s_sBeenThroughNew;` (compiles to plain static in single-threaded `wasm32`). No shared-memory pthreads (`SharedArrayBuffer`) allowed due to global `SmContext`; upstream explicitly documents running one independent `WebAssembly.Memory` instance per Web Worker (`.agents/operations/concurrency.md`). |
| **32-Bit (`ILP32`) Safety** | **Needs Audit (Yellow)** | `SmTypes.h:70` defines `typedef unsigned long ULONG;` (32-bit on `wasm32` and Win64, 64-bit on Linux x86_64). Because SMLib already builds on Win64 (`LLP64`, where `unsigned long` is 32-bit!), most `ULONG` usage is already 32-bit safe, though pointer-hash/container sizes should be smoke-tested on `wasm32-wasi` / Emscripten. |
| **Upstream Mobile/Clang Provenance** | **Strong (Green)** | Upstream already cross-compiles standalone `SMLib` + `SM_API` to `android-aarch64` with NDK Clang (`BUILDING.md`) and builds with 0 warnings under `clang++ 18.1.3`. |
| **Estimated Browser Payload** | **~8–14 MB `.wasm` (~3–4.5 MB Brotli)** | Based on **12.3 MB** stripped x86_64 Clang `.so` (`libSMLib.so` + `libSM_API.so`). ~3× smaller than `opencascade.js` (~25–45 MB uncompressed), but ~6–8× larger than Manifold (~1 MB `.wasm`). |

**Verdict on WASM:** Feasible with modest build-engineering effort (~1–2 weeks using Emscripten or Zig/Clang `wasm32-wasi`), making SMLib the single best Apache-2.0 candidate if Materia ever needs **exact NURBS/analytic B-Rep editing in the browser** without LGPL-2.1 relinking constraints.

---

## 6. `FeatureGraphExecutor` Decoupling Analysis

### Current OCCT Coupling Points

Inspecting `core/cadkit/core/src/feature_graph_executor.hpp`, `core/cadkit/core/src/cadkit_feature_graph.cpp`, `core/cadkit/core/src/cadkit_internal.hpp`, and `core/cadkit/core/src/naming.hpp` shows **five exact coupling sites**:

1. **`feature_graph_executor.hpp:6,48-54`:** Directly `#include <TopoDS_Shape.hxx>` and stores OCCT types in `FeatureGraphOutput`:
   ```cpp
   struct FeatureGraphOutput {
       TopoDS_Shape shape;
       cadkit_naming::ElementMapPtr names;
       cad_bounds bounds;
       bool has_bounds;
       std::vector<cadkit_naming::NamedShape> exported; // NamedShape also embeds TopoDS_Shape
   };
   ```
2. **`cadkit_feature_graph.cpp:1641,1711`:** C API entry points `cad_feature_graph_execute_with_profiles` and `cad_feature_graph_execute_batch_with_profiles` directly instantiate `const cadkit::OcctFeatureGraphExecutor executor;` and pass `output.shape` into `insert_shape(TopoDS_Shape, ...)`.
3. **`cadkit_internal.hpp:118-125`:** `ShapeEntry` in the global handle table stores `std::optional<TopoDS_Shape> shape;` plus an OCCT-typed `ShapeSpatialCache` (`TopoDS_Face`, `TopoDS_Solid`, `IntCurvesFace_Intersector`, `BRepClass3d_SolidClassifier`).
4. **`naming.hpp:10-12,67-73`:** `cadkit_naming::ElementMap::names(const TopoDS_Shape&, ...)` and `NamedShape` directly take `TopoDS_Shape` to map subshapes via `TopExp::MapShapes`.
5. **Already Cleanly Decoupled:** `cad_feature_op` (128-byte POD), `FeatureGraphRequest`, `validate_feature_graph_request`, `build_feature_graph_frame`, `extract_oriented_profile_loops`, and the circular pattern helpers in `feature_graph_executor.hpp` are **already 100% backend-agnostic** (proven by `ManifoldFeatureGraphExecutor`).

### Minimal Future Decoupling Sketch (When/If a Second Exact B-Rep Backend Is Added)

Do **not** abstract before a second exact B-Rep backend is funded (to avoid premature indirection on the hot OCCT path). When triggered, the minimal non-ABI-breaking refactor is:

1. **Introduce an opaque backend payload handle (`BRepPayloadPtr` / `std::variant`):**
   ```cpp
   // Abstract internal B-Rep payload owning either an OCCT TopoDS_Shape or an SMLib SmBrep.
   // Never crosses the C ABI (cad_shape remains uint32_t handle).
   struct BRepPayload {
       virtual ~BRepPayload() = default;
       virtual const char* backend_name() const = 0;
       virtual cad_result bounds(cad_bounds& out) const = 0;
       virtual cad_result volume(double& out) const = 0;
       virtual cad_result tessellate(const cad_mesh_options& opts, MeshData& out) const = 0;
       virtual cad_result subshape_count(cad_shape_kind kind, uint32_t& out) const = 0;
       virtual cad_result face_surface_kind(uint32_t face_idx, cad_surface_kind& out) const = 0;
       virtual cad_result face_axis(uint32_t face_idx, cad_axis& out) const = 0;
       // ... incrementally expand only for ops supported by both backends
   };
   ```
2. **Keep `FeatureGraphOutput` header-clean:** Replace `TopoDS_Shape shape` with `std::shared_ptr<const BRepPayload> shape` (or a tagged `std::variant<OcctShapePayload, SmlibShapePayload>` to avoid virtual dispatch on the OCCT fast path) and store `ElementMapPtr` indexed by backend-agnostic integer subshape indices (`0..N-1`) instead of calling `TopExp::MapShapes` inside `ElementMap::derive()`.
3. **Add explicit backend selector flag (or parallel C entry point):** Follow the existing `cad_feature_graph_execute_manifold_mesh` pattern (e.g., `CAD_FEATURE_GRAPH_FLAG_BACKEND_*` or `cad_feature_graph_execute_with_backend`), keeping `cad_shape` handles tagged by backend so unsupported cross-backend operations (e.g., `cad_step_export` on an SMLib handle, or `cad_fuse` across mismatched backends) fail deterministically with `CAD_ERROR_UNSUPPORTED` rather than silent conversion.

---

## 7. Concrete Next Steps

1. **No action on `core/cadkit` in this cycle:** Keep OCCT 8.0.1 + Manifold 3.5.5 as Materia's shipping geometry stack; do **not** vendor SMLib or add speculative abstractions to `FeatureGraphOutput`.
2. **Track upstream milestones quarterly** on [`NVIDIA-Omniverse/usd-brep`](https://github.com/NVIDIA-Omniverse/usd-brep):
   - Tessellation fixes for fillets, holed cylinders, and sphere poles ([GitHub #7], [#20], [#51]–[#57]).
   - Chained-fillet & cavity-union fixes ([GitHub #29], [#50]).
   - Multi-context thread safety (eliminating the unlocked default `SmContext` bottleneck) and whether NVIDIA opens external PR contributions.
   - Reliable `usd_to_occt` / STEP AP242 interoperability ([GitHub #76]).
3. **Re-open a focused Track K3b WASM spike** only if Materia prioritizes **in-browser exact B-Rep modeling** (testing `clang++ --target=wasm32-wasi` / Emscripten build of standalone `SMLib` + `SM_API` with the 1-line `SM_USE_EXCEPTIONS` guard and measuring compressed `.wasm` size + Web Worker latency).
