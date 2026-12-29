# Open-time cache

**Goal.** Opening a generated project after a code change costs about the compile plus assembling the machine from cached
parts, not a full rebuild of every solid. Status: plan, 2026-11-07.

## Measured (flexspline hobber, cold open after a source change, 2026-11-07)

About 240 s, with the HashLink sampler (`hl --diagnostics PORT` + `hlprof-live`, report with `scripts/hlprof-report.py`):

| Phase | Time | Dominated by |
|---|---|---|
| Compile (haxeon) | ~36 s | |
| Machine build (`new FlexsplineHobber`) | ~29 s | foundation sizing building casting solids |
| Enclosure fit and assembly | ~38 s | casting solids built for bounding boxes |
| Scene export (`runtimeScene`) | ~134 s | the hob's detailed display mesh (~53 %, `HobMesh`/`HobSolid`: loft, fuse, gash cuts), castings again (~20 %), face descriptors (~14 %) |

`d5b770ed6` memoizes casting solids within one run (export 134 → 88 s). Everything else is rebuilt on every cold open,
because today's scene cache is all-or-nothing on the source fingerprint: one edit to `FlexsplineHobber.hx` rebuilds every
solid even though none changed.

## Design

A **content-addressed cache of pure derived values**: a value is a function of its inputs and of the code and native build that
computed it, and the key says exactly that, so a hit equals a recomputation.

- **Code identity from haxeon.** The build records, per module, a fingerprint of its transitive dependency closure (source,
  imports, compiler version) and exposes it at runtime (`CodeIdentity.of`). Module closures, not per-function hashing; the
  interface stays coarse enough to refine later. Clean and incremental builds must agree.
- **Native identity from the build.** haxeon already fingerprints native actions; the CadKit and OCCT build hash is exposed at
  runtime and is part of every key (replaces the `naming` version + `MATERIA_MEMO_SALT` stand-in).
- **Persistent tier in `Memo`** (`DiskStore`, done in OC2). Opt-in per memo; key = memo name, code identity, native identity,
  input key; files under `$XDG_CACHE_HOME/materia/memo`, size cap, LRU. Verify mode (`MATERIA_MEMO_VERIFY=1`) recomputes every
  hit and fails on a difference.
- **Shapes are serializable.** CadKit gains `cad_shape_write/read` (OCCT binary BREP plus the naming and surface attributes),
  so solids are cacheable as solids and downstream booleans too. No bounding-box-only workarounds.
- **The cache boundary is the component.** `ComponentType.key(values)` is already a canonical exact-input key. Geometry per
  detail, display mesh, physical properties, bounds and anchor windows are cached per `(type, key(values), detail)`; the
  hand-keyed memos that this subsumes are deleted. In-process `Memo` stays as the fast tier in front.
- **Typed keys** from `@:wire` codecs where they exist, so a forgotten input cannot happen.
- **Scene export per part**, keyed by `geometryKey` and tessellation settings, so opening is a diff against cached parts.

Until OC1 lands there is no trustworthy code identity: `CodeIdentity.of` returns null (tier off) unless
`MATERIA_MEMO_STANDIN` is set, which is for measuring and tests only.

## Steps

- **OC2. Persistent memo tier. DONE.** `DiskStore`, `Memo.persist`, `Codecs`, verify mode; `PersistentMemoTests`
  (54 checks); first user `HobMesh.build`.
- **OC1. Code identity. DONE** (haxeon d463bd509). haxeon emits module-closure fingerprints with the build and a runtime lookup; tests: editing a module
  changes its own and its dependants' fingerprints and nothing else; identical across clean and incremental builds.
- **OC1b. Native identity. DONE.** First `CodeIdentity.nativeBuild(package)` plus a salt; since stage 9i the content of the mapped
  libraries plus the OCCT install's `occt.identity` stamp.
- **OC5. Shape serialization.** `cad_shape_write/read` with names and attributes; round-trip tests: names, volume, face and
  edge counts, tessellation byte-identical, a boolean on a restored shape equals one on the original.
- **OC3. Component-boundary cache.** Castings, hob mesh, anchor windows, sizing layouts, bounds per component; scene parts
  per `geometryKey`. Measure the hobber cold open after (a) an edit to `FlexsplineHobber.hx`, (b) an edit to
  `MineralCasting.hx`, (c) no edit; scene output byte-identical to an uncached build.
- **OC6. Verify gate.** Run the whole test suite with `MATERIA_MEMO_VERIFY=1` (and a cold store) once; fix every missing
  dependency it finds.
- **OC4. Docs.** Clearing and inspecting the cache, verify mode, the rule for adding a persistent memo.

Target: (a) about the compile plus 20 s; (b) the casting rebuilt, everything else cached; (c) unchanged.

## Using the cache

Two layers share one store (`materia.cad.cache.DiskStore`, files named by the SHA-256 of the full key):

- **Kernel cache** (`materia.cad.cache.OpCache`): pure CadKit work keyed by construction history (`Shape.key`): fuse, cut and common,
  loft, and the queries mass properties, face descriptors and tessellation. Correct by construction: a key names the inputs
  of a pure operation, the CadKit/OCCT build and the cadkit code. Haxe source edits never enter these keys.
- **Component memos** (`materia.machine.cache.Memo.persist`): masses, scene parts, anchor derivations, casting solids, the hob mesh.
  Keyed on the input key plus the code identity of the code that computes them (`CodeIdentity`) and the native build.

**Environment** (all optional)

| Variable | Effect |
|---|---|
| `MATERIA_CACHE_DIR` | Cache directory. Default `$XDG_CACHE_HOME/materia/memo`, else `~/.cache/materia/memo`. |
| `MATERIA_CACHE=off` | No persistent tier. Results are identical, only slower. |
| `MATERIA_CACHE_MAX_MB` | Size cap, default 2048. Least recently used entries are evicted past it. |
| `MATERIA_CACHE_VERIFY=1` | Recompute every hit and fail on any difference (see below). |

**Clear and inspect.** Clear: delete the cache directory (it is only a cache). Inspect: `HOBBER_PHASES=1` on the hobber scene
(`machines/flexspline-hobber/haxeon.enclosure.json`) prints the build/fit/export times, one `MEMO` line per memo
(hits, misses, how many came from disk, time spent computing) and `OPS` lines for the kernel cache (keyed and unkeyed
booleans, history booleans that cannot be cached and why, queries).

**Verify mode.** `MATERIA_CACHE_VERIFY=1` makes every disk hit recompute and compare bytes; a difference throws
`persistent memo "<name>" is stale ...`. It means the key or the identity missed an input. To find missing dependencies across
commits: fill the cache on one commit, switch to a commit that changed code, run with verify on. It is slow by design: use it as
a gate, not in everyday runs.

**Adding a persistent memo**
1. The key must name every input of the value: a component's `geometryKey` (type, exact inputs, material, detail) is the model.
   Never build keys from object identity or anything that varies between runs; a null key means "not cached".
2. If the computing code is virtual (a component's `geometry`, `massProperties`), add `CodeIdentity.ofObject(instance)` to the
   key: the memo's own identity covers only the module that owns it.
3. Give `persist` the module whose code computes the value (`CodeIdentity.of("pkg.Module")`) and exact codecs
   (`Codecs`): decode(encode(x)) must equal x to the bit.
4. Solids use `Memos.persistentParts`: the value is always the canonical form (`Shape.canonical`), on a miss, a hit and with the
   tier off, so results never depend on the cache state.
5. Test it the way `PersistentMemoTests` does: miss, hit, another identity, damaged entry, verify mode refusing a planted
   stale value.

**Adding a keyed operation** (kernel cache). Give the result a key (`ShapeKey`) built from the operation name, exact-bit
parameters and the input keys. An operation that cannot name its inputs returns a null key, which makes everything built on it
uncached (never wrong). Shapes carrying face attributes, and operations that keep their history (`Part.combine`, `subtract`), are
not cached today: see the follow-ups.

**Known limits.** Cold runs are not faster (a shared, read-only cache would be the answer). Code identity is the import closure of
a module, which in this codebase is nearly the whole program for generic modules (`AssemblyPreview`, `MachineComponent`), so an
edit to a widely imported module invalidates the component memos; the kernel cache is what makes recomputing them cheap.
Tessellation meshes an independent copy, so it never changes its input or its `bounds()`.

## Log

- 2026-11-07 OC2 done. Hob display mesh (default hob, debug build): 153 s computed, 0.09 s from the persistent tier in a new
  process, digest identical; a different parameter set is a separate entry. The mesh entry is 38 MB.
- 2026-11-07 OC1/OC1b done. Identity per module = source (64-bit) + imports' identities (cycles condensed) + compiler + defines,
  written as one generated literal per compile (<= 8 ms for 1500 modules). Persistent memos are on by default; a module's
  identity changes with its own or a dependency's edit (HobSolid edit changed HobMesh/HobSolid/Hob, which form an import cycle,
  and not Memo). Hob mesh with real identities: 142 s miss, 0.08 s hit in a new process.
- 2026-11-07 OC5 follow-up. Root cause of the non-idempotent shape bytes: OCCT's `BinTools_LocationSet::Read` rebuilds each
  location with `gp_Trsf::SetValues` (determinant normalisation, then Gram-Schmidt `Orthogonalize`) and surface placements
  through `gp_Ax3` (Y recomputed from N x X), so a read moves last bits and flips signed zeros; round-off makes it converge
  over a few passes (a fully chamfered box takes five), not one. Fix: `cad_shape_write_bytes` writes the fixed point (repeat
  write-read until the B-rep bytes stop changing), so `fromBytes(b).toBytes() == b` exactly and `Shape.canonical()` is
  `fromBytes(toBytes())`. A shape built from scratch can still differ from its canonical form in signed zeros, in the last
  bits of rotated placements, and in where a rotated cylinder's triangulation starts, so **a persistent shape memo must return
  the canonical form on a miss as well as on a hit, and also when the tier is off.** The OC5 tessellation change (-0.0 written
  as +0.0) is removed: it changed every mesh (4569 of 1.3 M values in the height-12 hob mesh) to hide the reader's signed
  zeros; the default hob digest is back to `27fd345a...`.
- 2026-11-07 Landed on local main (materia 69ccdb1db, haxeon 691ac35f; unpushed). Stages: OC2 persistent `Memo`, OC1/OC1b code and
  native identity, OC1c `CodeIdentity.ofObject` + OCCT version in the native identity, OC5 shape bytes (fixed point,
  `Shape.canonical`), component-level caches (masses, scene parts, anchor derivations, castings, hob mesh), then the kernel
  cache: stage 1 `Shape.key` + persistent fuse/cut/common, 2 spline/loft keys + `Part.combineKept`, 3 mass properties and face
  descriptors, 4 tessellation made pure (meshes an independent copy) and cached, 5 lofts cached (`Part.loftKept`).
  Hobber scene, including compile: uncached 234 s; cold 199 s; warm 27 s; edit to FlexsplineHobber.hx ~56 s; edit to
  MineralCasting.hx 103 s (was 194 s before the kernel cache; machine loaded by other sessions, timings +-20 %). Artifact digest
  `0fab9107c808d6b2` in every run, cache on or off. Verify gate (MATERIA_MEMO_VERIFY=1 on the populated cache, same code and after a
  MineralCasting edit): 4259 booleans, 333 mass, 145 face-descriptor and 198 tessellation queries recomputed and equal, no stale.
  Profile of the edit run: loft 26 % (now cached), history-keeping fuse on shapes with face attributes 15 %, `describeFaces` 11 %,
  JSON key building in InsertAnchorGeometry.derive ~13 %, `HobMesh.fromShape` array conversion < 1 %.
- Follow-ups (none scheduled): (1) key face attributes (threads, details) so attributed shapes and `Part.combine`/`subtract` history
  booleans (~17 s in the edit run) are cached; (2) a cheaper derivation key than `Json.stringify` of the rule and pose;
  (3) one mechanism: let the kernel cache carry geometry and shrink the identity-keyed memos to non-geometric data; the import closure
  of generic modules is nearly the whole program (`MachineAssemblyCodec` falls back to the full catalogue, `PrecisionErrors` imports
  `MachineAssembly`, `import machinekit.component.*` pulls the registry): cutting it was tried and abandoned (stash "catalog package
  move"); (4) a test that fails when keyed boolean coverage drops on a reference model; (5) a shared read-only cache for cold runs;
  (6) lazy shape restoration for deep chains of cached operations; (7) the display-mesh array conversion in `HobMesh`.
- 2026-11-08 Stage 6: face-attributed shapes get construction keys (key = old key + hash of the exact `FaceAttributeCodec` bytes; `ShapeKey.op`
  no longer refuses attributed inputs; `Part.joined` no longer falls back to the uncached history path), so the history-fuse path and the
  describe-faces/mass/tessellate queries on threaded fasteners and feet are cached. Landed on local main 0bd86d874 (unpushed). Hobber scene,
  including compile (load avg ~6): cache off 185 s, cold 185 s, warm 28 s, edit to MineralCasting.hx 83 s (103 s at stage 5, 194 s before the
  kernel cache). The edit run now has 5608 keyed boolean hits, 0 misses and 0 unkeyed booleans; still uncached: `Part.combine`/`subtract`
  history booleans (557, 6.9 s). Remaining edit-run memo time: anchor derivations 13.8 s, scene component parts 9.9 s, masses 7.2 s,
  hob mesh 2.8 s. The artifact digest is now `ef53215727e1edf8` in every run, cache on or off: the stage-5 baseline `0fab9107...` was stale
  because it predates merging main; with the stage-5 cadkit on the merged tree the cache-off digest is `987472b3...`, and the 10 parts that
  differ from it differ only in normals (threaded fasteners and feet, whose booleans now return the canonical form). The earlier "JSON key
  building ~13 %" was a double count: it is 7.6 % over four callers (`AssemblyDefinitionFlattener.flatten`, `BeltPoseContext`,
  `InsertHoleCodec.snapshot`, `solvedPoses`), no single fix.
- 2026-11-08 Stage 7 (landed, materia 79ccb6672 + haxeon 6c910e58): JSON was the largest non-cache cost after stage 6. Two causes: (1)
  `haxe.format.JsonPrinter.enter` scanned every active ancestor with `Dynamic ==` on each array/object (slow in HashLink: `$enum-dynamic-equal`,
  66 % of `JsonWireWriter.getString`; it affects every `JsonWire.encode`), now an identity-keyed `ObjectMap` with the same cycle semantics;
  (2) `BeltPoseContext.new` made a full JSON copy of the machine's assembly definition on every `DriveSystem.derive`/`solvedPoses`, now it
  copies only what it changes (couplings, actuators, encoders, elasticNetworks, joint limits/stop; `BeltPoseTests` keeps the old constructor as
  the oracle, 45 checks). Matched sampler profile of the MineralCasting-edit run: phases build 31/fit 10/export 26 (67 s) -> 19/6/17 (42 s),
  samples 22185 -> 14608. Artifact digest unchanged (`ef53215727e1edf8`) in all four runs; wall-clock matrix at load 10-16 is not comparable
  (cache off 208 s, cold 229 s, warm 33 s, edit 119 s). Left: `InsertHoleCodec.snapshot` 5.8 %, the flattener's JsonWire decode 3.3 %.
  NEGATIVE RESULT, do not retry: keying `anchor-derivations` by the body solid's `Shape.key` cannot make it hit after a casting code edit, because
  the memo's own identity is `InsertAnchorGeometry`'s import closure (1184 modules, whole program) and MineralCasting is reached by five
  routes (InsertAnchorGeometry -> MineralFoundation typedef; CastInsert -> registry; HobberChipCover -> HobberFoundationSizing; RadialPinionAssembly ->
  CastingVolumeAgreement; RackMesh -> RadialPinionAssembly). Only narrowing that identity (module lists / annotations, rejected) or the import
  refactor (abandoned) would change it; the same holds for the sibling anchor memos.
- 2026-11-08 Stage 8 (landed, materia 41416c65d; no haxeon change): `InsertAnchorGeometry.contained`, `HobberDrives.measureRelief` and
  `BoxMaterialVolume` only read volumes/bounds/distances, so they use `Part.combineKept` and hit the cached boolean path: `Part.combine`
  11.5 % -> 4.8 % of samples, total samples 14608 -> 13267 (-9 %, matched profile). `OpCache.construct` now tolerates a result that never reaches
  a byte-stable canonical form within the 32 write/read passes (an imported supplier motor mount intersected with a slab in `measureRelief`):
  it returns the built shape unkeyed, as the history path did, and writes a marker so later runs skip the attempt (3 results, ~0.8 s; reported
  as the unkeyed gap "did not reach a canonical form"; the OCCT location read keeps drifting for that shape, root cause not chased).
  Hobber matrix at load 3-5, digest `ef53215727e1edf8` in every run: cache off 175 s, cold 172 s, warm 22 s, edit (MineralCasting comment) 72 s;
  edit run 5849 keyed boolean hits, 0 misses. NEGATIVE RESULT, do not retry: replacing the `Json.parse(Json.stringify(raw))` normalization in
  `InsertHoleCodec.snapshot` with a dynamic walk that reproduces it (3071 oracle checks) saved 0.3 % of samples, the walk costs as much as the
  JSON (4.1 %); the remaining JSON is the wire decoder (`JsonWireReader.new` 3.2 %) and a JsonParser rewrite would gain ~2 %. Not run: the
  `haxeon.anchor-process.json` project does not compile (`box-mold/SinglePocketSetup.hx:28 Missing object field "purpose"`), existing drift in an
  example unrelated to these changes.


### Stage 9 (2026-11-08): cold opens (hobber scene 186 s -> about 114 s, digest `ef53215727e1edf8` unchanged)

Profiled cold opens with `perf` (native, call stacks) and `haxeon run --profile=instrument` (exact spans). Findings and fixes, all landed:

- `Part.loftKept` built the loft with its operation history (`cad_loft_operation`), whose collection calls `ThruSections::Generated` per sub-shape (quadratic in the sections' edges) and discarded it. It now uses the plain `cad_loft`. Export 99 s -> 80 s.
- `cad_shape_subshape_at` rebuilt the parent's four index maps (`TopExp::MapShapes`) on every call, so taking every face was quadratic (22 % of samples). `naming::restrict_to` now keeps the last parent's maps. Face descriptors 12 s -> 2.6 s.
- `DiskStore` wrote each entry durably (fsync): 57 s over 7258 writes in an instrumented cold open. Writes are now unflushed temp + rename; entries carry a length frame so a torn one is a miss.
- Canonicalising (write+read bytes) is only about 4 s of the 94 s of keyed-boolean time; OCCT's own booleans are the rest.

- Booleans run with `SetRunParallel(true)`: on 119 captured slow operand pairs the same volume and face count, fuse 33 s -> 12 s, common 15.6 -> 10.1 s, cut 3.9 -> 3.5 s; scene keyed-boolean time 80 s -> 69 s; verify mode matched all 5849 recomputed booleans. Method: dump operands of slow booleans (temporary `CADKIT_DUMP_BOOLEANS` hook, removed), then a standalone C++ bench over the pairs (flags: history, non-destructive, OBB had no effect).

Negative results (do not retry): `BRepCheck_Analyzer` in parallel mode (no gain under load, thread contention); canonicalisation tuning (4 s); Part.fuseAll is already a balanced tree.

Profiling notes: the instrumented flavor probes functions that GCC finds in headers, including a prebuilt OCCT's inline accessors (10 billion calls, 2x slower). Build it with Clang: `CC=clang CXX=clang++ haxeon run --profile=instrument --profile-min-call=20 ...` (874 million dropped calls, 1.5x). The CMake tree identity includes CC/CXX, so this gets its own tree; a `-DCMAKE_CXX_COMPILER` argument alone does not reconfigure an existing tree. `hlprof-live export --format perfetto --output F` then sum B/E spans per name (the `report` subcommand only ranks samples).

Where cold time still goes (clang-instrumented, native only): cad_fuse 49 s (1544 calls), the one hob loft 25 s, cad_common 22 s, cad_cut 11 s, write_bytes 11 s, shape_place 10 s. Next: open on display data and defer masses/anchors/containment; shared read-only cache.

### Stage 9b (2026-11-08): what the persistent component memos add

`MATERIA_MEMO_COMPONENTS=off` turns off the `Memo.persist` tier and keeps the kernel operation cache. Hobber scene, edit case (a comment appended to `MineralCasting.hx`), same cache directory as the cold run: memos on 16+6+10 = 32 s, memos off 16+6+10 = 32 s; cold 76 s vs 80 s; artifact digest `89fab112da0b8210` in all four. An edit changes the import closure of every memo (about the whole program), so each persistent memo misses and the kernel cache supplies all the reuse. The memos can only help with unchanged code and different inputs, a case the hobber project does not have (its `.mtrg` is cached by fingerprint; its entrypoint takes no document).
Also tried and reverted: splitting `HobSolid`/`HobMesh` off the `Hob` component (spec struct) to narrow the hob mesh's code identity; after an edit the hob mesh recomputes in 3.7 s from the kernel cache (40 s cold), so there is nothing to win.

### Stage 9c (2026-11-08): the persistent component-memo tier is removed

Warm, unchanged hobber (what `haxeon run` does, bypassing the `.mtrg` cache), same store: memos on 13+5+1 = 19 s; `MATERIA_MEMO_COMPONENTS=off` 16+6+10 = 32 s. The 12 s gap is `anchor-derivations` (10 s) and `anchor-confirmations` (3 s), which no kernel operation covers. One sampling profile of that run (memos off): the derivations run on several threads and about a third of their samples wait on the GC lock; 24 % of the time is `InsertHoleCodec.snapshot` (JSON round trips, replacing it measured 0.3 % in stage 8), the rest is allocation-heavy Haxe (`InsertAnchorSelection.select` sorting with `Reflect.compare`, hole records rebuilt per candidate) and `contained` (history placement 0.4 s, hole clearance). No single cheap fix, so the gap stays.

Decision: the tier goes anyway. After a code edit every persistent memo missed by construction (the closure changed), so it served only unchanged code with no `.mtrg` hit: `haxeon run` and document projects, which the next change covers. Removed: `Memo.persist/persistIn/canonicalize`, the disk fields and `diskHits`, `Codecs`, `materia.machine.cache.CodeIdentity`, the six persist sites (component masses, mineral-casting geometry, anchor derivations, hob display mesh, two scene-part memos), `PersistentMemoTests`, `HobMeshCacheProbe`, haxeon's `CodeIdentity.ofObject/className` and its test. Memo keys lost their `|code:` parts (a memo is per process now). Kept: in-memory memos, the kernel cache with `CodeIdentity.ofModule` for its queries, verify mode for kernel operations, `DiskStore`. The native `__reflect_class_name` stays (the runtime-library tests use it as their example).
After: warm hobber 32 s (digest `89fab112da0b8210`, also with `MATERIA_MEMO_VERIFY=1`).

### Stage 9d (2026-11-08): what the fingerprint analysis costs on a code-edit open

Hobber `machine` entrypoint, the two project tools run as the editor runs them, scratch cache: `MateriaProjectFingerprint` 27.6 s cold, 34.0 s after a one-line edit, 35.3 s after restoring it (no incremental reuse: it re-parses and re-analyzes the whole module graph each time); `MateriaProjectModuleBuild` 38.3 s cold, 17.0 s after the edit (the compiler is incremental; 23 functions retyped). So a code-edit open pays about 34 s of analysis before a 17 s compile, and the analysis is the module-graph walk the compile does anyway (cold compile's graph phase alone is 26 s). Having the compile write the fingerprint record would remove most of that 34 s. Not done.

### Stage 9e (2026-11-08): the compile writes the fingerprint record

`MateriaProjectFingerprint` is deleted. The compiler driver takes `--inputs-output=FILE` and writes the modules the compile read (`[name, path, sha256 of the text]`, from `CompileResult.moduleNames`); `MateriaProjectModuleBuild` derives the fingerprint (`materia-generated-artifact-v4`) and the record (version 2) from that plus the manifests, FFI files, declared inputs, compiler sources, native stamps and options, and writes `<prefix>.record.json`. `MateriaProjectRunner`: confirm the record, else compile into a temporary prefix, learn the fingerprint from the record, store the `.hl` and the record under it, and reuse an output that already exists under that fingerprint. One mechanism, no fallback. Hobber, code-edit open: 34 s analysis + 17 s compile became 12.2 s for the compile plus record (cold 36 s; the artifact digest of the generated scene is still `89fab112da0b8210`). Found on the way: the incremental compiler worker did not notice a new module in an earlier source root shadowing an already loaded one (a clean compile did, and the old analysis tool was always clean); `Compiler.hasShadowedModule` now makes `CompilerSession.prepare` start a fresh session then. Gate: `app/tests/project-loading/test-fingerprint.sh` (11 checks: stable, clean = incremental, unrelated module, module edit, shadowing module, declared input, manifest, native library stamp, compiler option) and the loading test (a warm open does not compile; a new module, corrupt record and source edit do; an unchanged or edited recipe document hits or regenerates). Not covered by a case of its own: an FFI interface or header edit (they join the fingerprint through the same declared-file set as the manifest).

### Stage 9f (2026-11-08): one store

The generated artifacts (compiled generator, fingerprint record, cached output) are entries of `materia.cad.cache.DiskStore` (`~/.cache/materia/memo`, the kernel cache's store), keyed `artifact/1\n<generator|record|output>\n...`, so they share its size cap (`MATERIA_MEMO_MAX_MB`), least-recently-used eviction and framed entries (`DiskStore.remove` added). `generated-artifacts/` and its handling are gone; the old directory was deleted. `DiskStore` is plain Haxe, so the app uses it without CadKit natives. `MATERIA_MEMO=off` now keeps no artifacts at all. `MATERIA_MEMO_VERIFY=1` regenerates a cached output and fails if the bytes differ. A compile that records modules reports the generated `CodeIdentityTable` by its file's digest (its text is rewritten by the compile, which had made the record unconfirmable for any program that reads identities; the fingerprint test now reads one). Headless open of the hobber (`OpenProbe`, the runner's `generateArtifact`): cold 135 s, warm reopen 0.2 s without compiling, digest `89fab112da0b8210`; with `MATERIA_MEMO_MAX_MB=1` the store ends empty and the next open regenerates the same digest.
Found, not fixed: a generator run by the runner executes from a temporary directory with no `native/cadkit` beside it, so `NativeIdentity` is null and the kernel cache is off in editor-driven generation (the store held only the three artifact entries after a 135 s cold open). `haxeon run` is unaffected.

### Stage 9g (2026-11-08): the kernel cache in editor-driven generation; MATERIA_CACHE_* names

`NativeIdentity` now hashes the libcadkit library the loader mapped (`CodeIdentity.loadedLibrariesContent`, from `/proc/self/maps`), wherever it was found, and a null identity prints `kernel cache off: no native identity` on stderr. Before, a generator started by the runner (a temporary directory, libraries found through the library path) had no `native/cadkit` beside it, so the kernel cache was silently off in the editor: the store held 3 entries after a cold hobber open, now 2002. Headless hobber opens through `generateArtifact` (worktree): cold 118.7 s; warm 0.3 s without compiling; one-line `MineralCasting.hx` edit 44.2 s (about 12 s compile + the scene); digest `89fab112da0b8210` in all; `MATERIA_CACHE_VERIFY=1` clean. Regression test: the project-loading test runs a small CadKit generator through the runner; the generator fails without a native identity and the store must hold kernel entries (it fails on the previous `NativeIdentity`). The variables that govern the whole store were renamed (no aliases): `MATERIA_MEMO_DIR/_MAX_MB/_VERIFY/_SALT` and `MATERIA_MEMO=off` became `MATERIA_CACHE_DIR/_MAX_MB/_VERIFY/_SALT` and `MATERIA_CACHE=off` (the log above keeps the names of its time). Follow-up plan: `app/plans/CACHE_CLEANUP.md`.

### Stage 9h (2026-11-08): CC1, each output keeps the files its run read (plan: `app/plans/CACHE_CLEANUP.md`)

`haxeon.build.InputFiles` (haxeon stdlib, the lowest package every kit already links; no new dependency) is called by `sys.io.File` and `sys.FileSystem`: when a program is started with `--record-inputs=FILE` (decided on first use, so reads during static initialization count), every read (bytes or text, with a digest), existence and directory query, directory listing and failed read is noted, so a file that was missing and is created later invalidates. Files the program writes are its output and dropped; the cache store's directory and the directories above it, `/proc`, `/sys`, `/dev` and the runner's document file are ignored. Placing the note inside the standard library means there is no call site to forget (a grep for direct reads is moot: every `File`/`FileSystem` read goes through it); what it cannot see is native code that opens a path itself: CadKit's STEP import reads the file in Haxe first, but animkit `ak_asset_load_file`, robotkit policy/inference/recording and the nativekit UI font/image/audio loaders do not, and none of them is used by a CAD generator. The generated entrypoint writes the list (`<out>.reads.json`) when it finishes; the runner keeps it as the store entry `reads/<fingerprint>/<document>` beside the output and, on lookup, asks `InputFiles.unchanged`; a missing list or any change regenerates the output without compiling. `cache.inputs` is deleted (a manifest that still has it is an error) and the manifests that had it were updated. Gates: the project-loading test has a fixture whose generator reads a file, looks for a missing one and lists a directory (edit, creation and a listed-directory change each regenerate once with no further compile; an unchanged reopen and an edit of a file inside a listed directory hit; a file the generator writes does not invalidate), and the kernel-cache fixture must hit on the next open (it caught the store directory's ancestors being noted). Hobber: cold 143.8 s, warm 0.3 s, digest `89fab112da0b8210`; appending a byte to the vallder `HGH25CA.step` regenerates without compiling ("input files changed; regenerating") and the pinned-CAD check then refuses the changed file, where before the stale artifact was served; restored, the next open hits in 0.5 s; `MATERIA_CACHE_VERIFY=1` clean.

### Stage 9i (2026-11-09): CC2, native identity is the content of what the loader mapped

`NativeIdentity` = content hash of the mapped `libcadkit*` + the `occt.identity` stamp beside the OCCT `lib` directory the mapped `libTK*` came from (written by `cad/scripts/build-occt-prefix.sh`; the existing prebuilt install was stamped once, no rebuild) + naming version. A missing piece prints `kernel cache off: no native identity (<what>)`. The record (version 4) keeps a content digest per native library and toolchain binary (Haxe, HashLink, runtime library), plus the file status (size, mtime, ctime) that only lets an unchanged file skip being read; any status difference reads the file and the digest decides. Deleted: `MATERIA_CACHE_SALT`, `CodeIdentity.nativeBuild`, the names-and-sizes OCCT list, size/mtime as identity. Why the build-written identity of CACHE_CLEANUP.md was dropped is in its CC2 section. Hobber (headless open): cold 113.5 s, warm reopen 0.3 s with the status shortcut and 0.6 s hashing every binary on every reopen, digest `89fab112da0b8210`, `MATERIA_CACHE_VERIFY=1` clean. The shortcut uses ctime instead of the inode (haxeon's `FileSystem.metadata` has no inode; ctime changes on every write or replace). Gates: `nativeIdentityTracksBuild` (project-loading test), `test-fingerprint.sh` (17 checks).

### Stage 9j (2026-11-09): CC3, a module resolves to exactly one file

`ModuleSourceLoader` rejects a module held by two source roots; no existing module was (checked on the hobber program). Source directory listings, `hasShadowedModule` and the session reset are deleted; the record is version 5. `InputFiles` got a mutex: its lists were shared between the generator's worker threads and a cold hobber open died once in six with `assert` in `InputFiles.wrote`. Details and the known incremental-session limit: `app/plans/CACHE_CLEANUP.md`, CC3.

### Stage 9k (2026-11-09): CC4, the standing verify gate

`machines/flexspline-hobber/tests/hobbing/src/CacheGateTests.hx` (workspace project `cache-gate`): a small hob built cold, warm and warm with verify on; zero unkeyed booleans, warm hits not below the baseline, verified bytes equal cold bytes, plus controls for an impure keyed operation and an unkeyed boolean. About 2 s of operations. Mutating the model to leave one cut unkeyed fails it. Details: `app/plans/CACHE_CLEANUP.md`, CC4.

### Stage 9l (2026-11-09): CC5, profile of the edit-loop scene run

One sampler profile of the warm-kernel, cold-memo hobber run: 20 % of samples are rigid shape placement (native name propagation), no Haxe function is above 3.5 %, anchor derivations are 12.9 % spread over the pattern search. A history-free placement did not help. No code changed; the placement fast path is written up in `app/plans/CACHE_CLEANUP.md`, CC5.

Follow-up to 9l (same day): rigid placement no longer runs the validity check per placement (per-handle `valid` flag), carries names by index (`naming::carry_rigid`, compared against `propagate` on the whole hobber scene first) and posed parts keep no operation history. Share of samples in `PosedParts.moved` 20 % -> 6.7 %; digest unchanged. See CC5 in `CACHE_CLEANUP.md`.
