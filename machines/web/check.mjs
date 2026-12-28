// End-to-end Node V8 Wasm-GC + Manifold-WASM verification for all 20 machines.
// Usage: node machines/web/check.mjs [--wasm-gc-only] [path/to/configurator.wasm] [path/to/manifold-preview.wasm]
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import {
  CAD_FEATURE_OP_BOX,
  CAD_FEATURE_OP_CIRCULAR_PATTERN,
  CAD_FEATURE_OP_CUT,
  CAD_FEATURE_OP_CYLINDER,
  CAD_FEATURE_OP_DRAFT,
  CAD_FEATURE_OP_EXTRUDE,
  CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT,
  CAD_FEATURE_OP_FLAG_LOFT_RULED,
  CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL,
  CAD_FEATURE_OP_FUSE,
  CAD_FEATURE_OP_HOLE,
  CAD_FEATURE_HOLE_FLAG_COUNTERBORE,
  CAD_FEATURE_HOLE_FLAG_COUNTERSINK,
  CAD_FEATURE_OP_IMPORT_MESH,
  CAD_FEATURE_OP_LINEAR_PATTERN,
  CAD_FEATURE_OP_LOFT,
  CAD_FEATURE_OP_MIRROR,
  CAD_FEATURE_OP_REVOLVE,
  CAD_FEATURE_OP_RIB,
  CAD_FEATURE_OP_SHELL,
  CAD_FEATURE_OP_SPLIT,
  CAD_FEATURE_OP_SWEEP,
  CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE,
  CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE,
  CAD_FEATURE_FACE_SELECT_TOP,
  CAD_FEATURE_OP_FLAG_SWEEP_CLOSED,
  CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS,
  CAD_FEATURE_RIB_FLAG_OPEN_WEB,
  FEATURE_GRAPH_FLAGS,
  loadConfigurator,
  loadManifoldEngine,
} from "./site/runtime.js";
import { buildBinaryStl, computeMeshWorldBounds } from "./site/stl.js";
import {
  cameraRay,
  faceIndexOfTriangle,
  featureBadgeText,
  featureOfTriangle,
  isClipped,
  NO_CLIP_PLANE,
  opIndexRanges,
  raycastMeshes,
  sectionFrameCorners,
  sectionOffsetMm,
  sectionPlane,
} from "./site/inspect.js";
import { applyShareState, decodeShareHash, encodeShareHash, extractShareState } from "./site/share.js";

function assert(cond, msg) {
  if (!cond) throw new Error(`Assertion failed: ${msg}`);
}

function findOccPose(snap, occId) {
  const occ = snap.previewScene.occurrences.find((o) => o.id === occId);
  assert(occ, `occurrence "${occId}" not found in previewScene`);
  return occ.pose;
}

function findOccParam(snap, occId, paramName) {
  const occ = snap.params.occurrences.find((o) => o.id === occId);
  assert(occ, `occurrence "${occId}" not found in params`);
  const param = occ.params.find((p) => p.name === paramName);
  assert(param, `param "${paramName}" not found on #${occId}`);
  return param;
}

function assertMeshValid(mesh, label) {
  assert(mesh.vertexCount > 0, `${label}: expected vertexCount > 0`);
  assert(mesh.triangleCount > 0, `${label}: expected triangleCount > 0`);
  assert(mesh.watertight === true, `${label}: expected watertight Manifold mesh`);
  assert(Number.isFinite(mesh.volume) && mesh.volume > 0, `${label}: expected positive finite volume, got ${mesh.volume}`);
  const { positions, normals, indices } = mesh.geometry;
  assert(positions.length === mesh.vertexCount * 3, `${label}: positions length mismatch`);
  assert(normals.length === mesh.vertexCount * 3, `${label}: normals length mismatch`);
  assert(indices.length === mesh.triangleCount * 3, `${label}: indices length mismatch`);
  for (let i = 0; i < positions.length; i++) {
    assert(Number.isFinite(positions[i]), `${label}: non-finite vertex position at ${i}`);
    assert(Number.isFinite(normals[i]), `${label}: non-finite vertex normal at ${i}`);
  }
  for (let i = 0; i < indices.length; i++) {
    assert(indices[i] < mesh.vertexCount, `${label}: triangle index out of range`);
  }
}

const cliArgs = process.argv.slice(2);
const wasmGcOnly = cliArgs.includes("--wasm-gc-only");
const posArgs = cliArgs.filter((a) => !a.startsWith("--"));
const argCfgPath = posArgs[0];
const argManifoldPath = posArgs[1];
const defaultCfgSite = fileURLToPath(new URL("site/configurator.wasm", import.meta.url));
const fallbackCfgBuild = fileURLToPath(new URL("build/configurator.wasm", import.meta.url));
const defaultManifoldSite = fileURLToPath(new URL("site/manifold-preview.wasm", import.meta.url));

const cfgPath = argCfgPath || (existsSync(defaultCfgSite) ? defaultCfgSite : fallbackCfgBuild);
const manifoldPath = argManifoldPath || defaultManifoldSite;

assert(existsSync(cfgPath), `configurator.wasm not found at ${cfgPath} (run ./machines/web/build.sh)`);
if (!wasmGcOnly) {
  assert(existsSync(manifoldPath), `manifold-preview.wasm not found at ${manifoldPath} (run ./machines/web/build.sh)`);
}

const cfg = await loadConfigurator(readFileSync(cfgPath));
const manifold = wasmGcOnly ? null : await loadManifoldEngine(readFileSync(manifoldPath));
const plainManifold = wasmGcOnly ? null : await loadManifoldEngine(readFileSync(manifoldPath));

// 1. Verify all 20 machines load cleanly, pinned, with BOM, previewScene, AND real watertight Manifold meshes
const catalog = cfg.listMachines();
assert(catalog.ok === true, "listMachines failed");
assert(catalog.count === 20 && catalog.machines.length === 20, `expected 20 machines, got ${catalog.machines.length}`);

let totalPrimitives = 0;
let totalBomLines = 0;
let totalParts = 0;
let totalWatertightParts = 0;
let totalTriangles = 0;
let totalVertices = 0;
let totalCompileMs = 0;
let totalCompiles = 0;
let totalCacheHits = 0;

for (const entry of catalog.machines) {
  assert(entry.lockfileStatus === "pinned", `${entry.id}: expected pinned lockfile, got ${entry.lockfileStatus}`);
  const snap = cfg.openMachine(entry.id);
  assert(snap.ok === true, `${entry.id}: openMachine failed: ${snap.error}`);
  const errors = snap.diagnostics.filter((d) => d.severity === "error");
  assert(errors.length === 0, `${entry.id}: unexpected errors: ${JSON.stringify(errors)}`);
  assert(snap.lockfile.clean === true, `${entry.id}: lockfile not clean`);
  assert(snap.bom.length >= 3, `${entry.id}: expected >= 3 BOM lines, got ${snap.bom.length}`);
  assert(snap.previewScene.primitives.length >= 3, `${entry.id}: expected >= 3 preview primitives`);
  assert(Array.isArray(snap.previewScene.parts) && snap.previewScene.parts.length >= 2, `${entry.id}: expected >= 2 FeatureGraph parts`);
  assert(snap.assemblySource.includes("assembly "), `${entry.id}: invalid assemblySource`);

  totalPrimitives += snap.previewScene.primitives.length;
  totalBomLines += snap.bom.length;

  if (manifold) {
    const built = manifold.buildSceneMeshes(snap.previewScene, 32);
    assert(built.meshes.length === snap.previewScene.parts.length, `${entry.id}: every part must produce a Manifold mesh`);
    assert(built.stats.allWatertight === true, `${entry.id}: expected all parts watertight`);
    assert(built.stats.totalTriangles > 0 && built.stats.totalVertices > 0, `${entry.id}: expected non-empty triangle meshes`);

    for (const m of built.meshes) {
      assertMeshValid(m, `${entry.id}:${m.occurrenceId}`);
    }

    totalParts += built.stats.partCount;
    totalWatertightParts += built.stats.watertightCount;
    totalTriangles += built.stats.totalTriangles;
    totalVertices += built.stats.totalVertices;
    totalCompileMs += built.stats.compileMs;
    totalCompiles += built.stats.compileCount;
    totalCacheHits += built.stats.cacheHits;
  } else {
    totalParts += snap.previewScene.parts.length;
  }
}

if (manifold) {
  console.log(
    `Wasm-GC + Manifold catalog OK: 20/20 machines pinned ` +
      `(${totalParts}/${totalWatertightParts} watertight part meshes, ${totalTriangles.toLocaleString()} triangles, ` +
      `${totalVertices.toLocaleString()} vertices, ${totalCompiles} compiles / ${totalCacheHits} cache hits, ` +
      `${totalCompileMs.toFixed(1)}ms Manifold total, ${totalPrimitives} fallback solids, ${totalBomLines} BOM lines)`
  );
} else {
  console.log(
    `Wasm-GC catalog OK (--wasm-gc-only): 20/20 machines pinned ` +
      `(${totalParts} FeatureGraph part programs, ${totalPrimitives} fallback solids, ${totalBomLines} BOM lines)`
  );
}

// 2. Verify real CSG subtraction on .part.hxon parts (holes & cavity cutouts) + parameter edits update volume & bounds
const cncBefore = cfg.openMachine("cnc-router");
let plateBefore = null;
if (manifold) {
  const cncMeshesBefore = manifold.buildSceneMeshes(cncBefore.previewScene, 32);
  plateBefore = cncMeshesBefore.meshes.find((m) => m.occurrenceId === "mount_plate");
  assert(plateBefore, "cnc-router mount_plate Manifold mesh missing");
  // Plate 110x90x18 = 178200 mm^3 minus pilot recess and 4 M5 counterbored through-holes!
  assert(plateBefore.volume < 110 * 90 * 18 - 3000, `mount_plate expected real CSG holes subtracted, got vol=${plateBefore.volume}`);
  assert(plateBefore.watertight === true, "mount_plate must be watertight");
}

const inchSnap = cfg.setParam("cnc-router", "mount_plate", "thickness", "1.5in");
assert(inchSnap.ok === true, `1.5in edit failed: ${inchSnap.error}`);
assert(Math.abs(findOccParam(inchSnap, "mount_plate", "thickness").value - 38.1) < 1e-3, "1.5in did not convert to 38.1mm");
assert(inchSnap.lockfile.status === "drifted", "expected drifted lockfile after param edit");
if (manifold) {
  const cncMeshesAfter = manifold.buildSceneMeshes(inchSnap.previewScene, 32);
  const plateAfter = cncMeshesAfter.meshes.find((m) => m.occurrenceId === "mount_plate");
  assert(plateAfter && plateAfter.watertight, "updated mount_plate mesh must be watertight");
  assert(plateAfter.volume > plateBefore.volume * 1.8, `expected mount_plate volume to grow after 18mm->38.1mm edit`);
  assert(Math.abs(plateAfter.bounds.max[2] - plateAfter.bounds.min[2] - 38.1) < 1e-2, "updated mount_plate Z span must be 38.1mm");
  // All OTHER unchanged cnc-router parts should be cache hits!
  assert(cncMeshesAfter.stats.compileCount === 1, `expected only 1 part recompiled on single-part edit, got ${cncMeshesAfter.stats.compileCount}`);
}

// Verify xyz-stage frame width edit updates real Manifold mesh bounds & volume
const xyzBefore = cfg.openMachine("xyz-stage");
const xyzFrameBefore = manifold
  ? manifold.buildSceneMeshes(xyzBefore.previewScene, 32).meshes.find((m) => m.occurrenceId === "frame")
  : null;
if (manifold) assert(xyzFrameBefore, "xyz-stage frame mesh missing");
const mmSnap = cfg.setParam("xyz-stage", "frame", "width", "800mm");
assert(mmSnap.ok === true, `800mm edit failed: ${mmSnap.error}`);
assert(Math.abs(findOccParam(mmSnap, "frame", "width").value - 800.0) < 1e-3, "800mm edit mismatch");
if (manifold) {
  const xyzFrameAfter = manifold.buildSceneMeshes(mmSnap.previewScene, 32).meshes.find((m) => m.occurrenceId === "frame");
  assert(xyzFrameAfter && xyzFrameAfter.watertight, "updated xyz-stage frame must be watertight");
  assert(xyzFrameAfter.volume !== xyzFrameBefore.volume, "expected xyz-stage frame volume to change after width edit");
  const spanXBefore = xyzFrameBefore.bounds.max[0] - xyzFrameBefore.bounds.min[0];
  const spanXAfter = xyzFrameAfter.bounds.max[0] - xyzFrameAfter.bounds.min[0];
  assert(Math.abs(spanXAfter - spanXBefore) > 50, `expected xyz-stage frame X bounds to change (${spanXBefore} -> ${spanXAfter})`);
}

const wattSnap = cfg.setParam("sheet-router", "spindle", "powerW", "3000W");
assert(wattSnap.ok === true, `3000W edit failed: ${wattSnap.error}`);
assert(Math.abs(findOccParam(wattSnap, "spindle", "powerW").value - 3000.0) < 1e-3, "3000W edit mismatch");

const badUnit = cfg.setParam("xyz-stage", "frame", "width", "400W");
assert(badUnit.ok === false, "expected 400W on length param to be rejected");
assert(badUnit.error.includes("Incompatible unit"), `unexpected unit error: ${badUnit.error}`);

// 3. Top-level assembly param formula propagation -> rigid mate re-solving + pedestal mesh growth
const armBefore = cfg.openMachine("robot-arm");
const armBeforeZ = findOccPose(armBefore, "arm").oz;
const pedBefore = manifold
  ? manifold.buildSceneMeshes(armBefore.previewScene, 32).meshes.find((m) => m.occurrenceId === "pedestal")
  : null;
const armUpdated = cfg.setAssemblyParam("robot-arm", "pedestal_height", "900mm");
assert(armUpdated.ok === true, `setAssemblyParam failed: ${armUpdated.error}`);
const armAfterZ = findOccPose(armUpdated, "arm").oz;
assert(Math.abs(armAfterZ - armBeforeZ - 200.0) < 1e-3, `expected +200mm Z delta, got ${armAfterZ - armBeforeZ}`);
if (manifold) {
  const pedAfter = manifold.buildSceneMeshes(armUpdated.previewScene, 32).meshes.find((m) => m.occurrenceId === "pedestal");
  assert(pedAfter && pedAfter.watertight && pedAfter.volume > pedBefore.volume, "pedestal mesh did not grow after pedestal_height edit");
}

// 4. Live kinematic FK joint scrubbing: world transforms update with ZERO Manifold recompiles!
const psBefore = cfg.openMachine("picking-station");
if (manifold) {
  const psMeshesBefore = manifold.buildSceneMeshes(psBefore.previewScene, 32);
  const toteMesh = psMeshesBefore.meshes.find((m) => m.occurrenceId === "tote_shuttle");
  assert(toteMesh && toteMesh.watertight, "picking-station tote mesh missing");
  // Outer tote is 220x180x90 = 3,564,000 mm^3; cavity cutout removes 200x160x80 = 2,560,000 mm^3 -> ~1,004,000 mm^3!
  assert(Math.abs(toteMesh.volume - 1004000) < 1000, `expected hollowed tote volume ~1,004,000 mm^3, got ${toteMesh.volume}`);
}

const toteBeforeX = findOccPose(psBefore, "tote_shuttle").ox;
const psMoved = cfg.setJointValue("picking-station", "j_tote_shuttle", 150);
assert(psMoved.ok === true, `picking-station joint failed: ${psMoved.error}`);
const toteAfterX = findOccPose(psMoved, "tote_shuttle").ox;
assert(Math.abs(toteAfterX - toteBeforeX - 150.0) < 1e-3, `expected +150mm X delta, got ${toteAfterX - toteBeforeX}`);
assert(psMoved.assemblySource === psBefore.assemblySource, "setJointValue must not modify assemblySource");
if (manifold) {
  const psMeshesAfter = manifold.buildSceneMeshes(psMoved.previewScene, 32);
  assert(psMeshesAfter.stats.compileCount === 0, `expected 0 Manifold recompiles on picking-station joint drag, got ${psMeshesAfter.stats.compileCount}`);
  assert(psMeshesAfter.stats.cacheHits === psMeshesAfter.stats.partCount, "expected 100% cache hits on picking-station joint drag");
}

const mtBefore = cfg.openMachine("machine-tending");
if (manifold) manifold.buildSceneMeshes(mtBefore.previewScene, 32);
const drawerBeforeY = findOccPose(mtBefore, "tending_drawer").oy;
const mtMoved = cfg.setJointValue("machine-tending", "j_tending_drawer", 100);
assert(mtMoved.ok === true, `machine-tending joint failed: ${mtMoved.error}`);
const drawerAfterY = findOccPose(mtMoved, "tending_drawer").oy;
assert(Math.abs(drawerAfterY - drawerBeforeY - 100.0) < 1e-3, `expected +100mm Y delta, got ${drawerAfterY - drawerBeforeY}`);
assert(mtMoved.assemblySource === mtBefore.assemblySource, "setJointValue must not modify assemblySource");
if (manifold) {
  const mtMeshesAfter = manifold.buildSceneMeshes(mtMoved.previewScene, 32);
  assert(mtMeshesAfter.stats.compileCount === 0, `expected 0 Manifold recompiles on machine-tending joint drag, got ${mtMeshesAfter.stats.compileCount}`);
  assert(mtMeshesAfter.stats.cacheHits === mtMeshesAfter.stats.partCount, "expected 100% cache hits on machine-tending joint drag");
}

// 5. Verify Extrude (with inner hole loop) & Revolve profile side-tables directly on manifold-preview.wasm
if (manifold) {
const extrudeRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: 12,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 15,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 2,
      },
    ],
    profileXy: [
      0, 0, 40, 0, 40, 30, 0, 30,
      10, 10, 10, 20, 30, 20, 30, 10,
    ],
    profileLoopCounts: [4, 4],
  },
  32
);
assert(extrudeRes.geometry.watertight === true, "extrude with hole must be watertight");
assert(Math.abs(extrudeRes.geometry.volume - (40 * 30 - 20 * 10) * 15) < 1e-2, `unexpected extrude volume ${extrudeRes.geometry.volume}`);

const revolveRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_REVOLVE,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [1, 0, 0],
        p0: 360,
        p1: 32,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: [10, 0, 20, 0, 20, 10, 10, 10],
    profileLoopCounts: [4],
  },
  32
);
assert(revolveRes.geometry.watertight === true, "revolve ring must be watertight");
const expectedRingVol = Math.PI * (20 * 20 - 10 * 10) * 10;
assert(Math.abs(revolveRes.geometry.volume - expectedRingVol) / expectedRingVol < 0.02, `unexpected revolve volume ${revolveRes.geometry.volume}`);

// 5b. Verify LinearPattern (mounting ribs), CircularPattern (6-hole bolt circle + no-orient),
//     rounded_rect, slot, and bulge-arc extrusions directly on manifold-preview.wasm
const linearPatternRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: 3,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [-60, -30, 0],
        b: [120, 60, 8],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [-4, -20, 8],
        b: [8, 40, 15],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_LINEAR_PATTERN,
        flags: 0,
        target: 1,
        tool: -1,
        a: [30, 0, 0],
        b: [0, 0, 0],
        c: [-45, 0, 0],
        p0: 4,
        p1: 1,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_FUSE,
        flags: 0,
        target: 0,
        tool: 2,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
  },
  32
);
assert(linearPatternRes.geometry.watertight === true, "linear_pattern ribs must be watertight");
const expectedRibVol = 120 * 60 * 8 + 4 * (8 * 40 * 15);
assert(
  Math.abs(linearPatternRes.geometry.volume - expectedRibVol) < 1e-1,
  `unexpected linear_pattern volume ${linearPatternRes.geometry.volume} (expected ${expectedRibVol})`
);
assert(
  Math.abs(linearPatternRes.geometry.bounds.min[0] - -60) < 1e-3 &&
    Math.abs(linearPatternRes.geometry.bounds.max[0] - 60) < 1e-3 &&
    Math.abs(linearPatternRes.geometry.bounds.max[2] - 23) < 1e-3,
  `unexpected linear_pattern bounds ${JSON.stringify(linearPatternRes.geometry.bounds)}`
);

const boltCircleRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: 3,
    ops: [
      {
        opcode: CAD_FEATURE_OP_CYLINDER,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [0, 0, 0],
        p0: 0,
        p1: 12,
        p2: 45,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_CYLINDER,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, -2],
        b: [0, 0, 1],
        c: [0, 0, 0],
        p0: 0,
        p1: 16,
        p2: 4,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_CIRCULAR_PATTERN,
        flags: 0,
        target: 1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [1, 0, 0],
        p0: 6,
        p1: 360,
        p2: 0,
        p3: 30,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_CUT,
        flags: 0,
        target: 0,
        tool: 2,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
  },
  64
);
assert(boltCircleRes.geometry.watertight === true, "6-hole bolt circle flange must be watertight");
const expectedFlangeVol = Math.PI * (45 * 45 - 6 * 4 * 4) * 12;
assert(
  Math.abs(boltCircleRes.geometry.volume - expectedFlangeVol) / expectedFlangeVol < 0.01,
  `unexpected bolt circle flange volume ${boltCircleRes.geometry.volume} (expected ${expectedFlangeVol})`
);
assert(
  Math.abs(boltCircleRes.geometry.bounds.max[2] - 12) < 1e-3 &&
    Math.abs(boltCircleRes.geometry.bounds.min[2] - 0) < 1e-3,
  `unexpected bolt circle flange Z bounds ${JSON.stringify(boltCircleRes.geometry.bounds)}`
);

const noOrientRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: 1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [-5, -2, 0],
        b: [10, 4, 6],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_CIRCULAR_PATTERN,
        flags: CAD_FEATURE_OP_FLAG_CIRCULAR_NO_ORIENT,
        target: 0,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [1, 0, 0],
        p0: 4,
        p1: 360,
        p2: 0,
        p3: 20,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
  },
  32
);
assert(noOrientRes.geometry.watertight === true, "circular_pattern no-orient must be watertight");
assert(Math.abs(noOrientRes.geometry.volume - 4 * 10 * 4 * 6) < 1e-2, `unexpected no-orient volume ${noOrientRes.geometry.volume}`);
assert(
  Math.abs(noOrientRes.geometry.bounds.max[0] - 25) < 1e-3 &&
    Math.abs(noOrientRes.geometry.bounds.max[1] - 22) < 1e-3,
  `expected non-oriented orbital bounds max=[25,22,6], got ${JSON.stringify(noOrientRes.geometry.bounds.max)}`
);

function tessellateRoundedRect(w, h, r, segs = 64) {
  const hx = w * 0.5;
  const hy = h * 0.5;
  const qSegs = Math.max(2, Math.round(segs / 4));
  const corners = [
    { cx: hx - r, cy: -hy + r, a0: -Math.PI * 0.5 },
    { cx: hx - r, cy: hy - r, a0: 0 },
    { cx: -hx + r, cy: hy - r, a0: Math.PI * 0.5 },
    { cx: -hx + r, cy: -hy + r, a0: Math.PI },
  ];
  const xy = [];
  for (const c of corners) {
    for (let k = 0; k <= qSegs; k++) {
      const a = c.a0 + (Math.PI * 0.5) * (k / qSegs);
      xy.push(c.cx + r * Math.cos(a), c.cy + r * Math.sin(a));
    }
  }
  return xy;
}

function tessellateSlot(length, width, segs = 64) {
  const r = width * 0.5;
  const c = (length - width) * 0.5;
  const halfSegs = Math.max(4, ((segs + 3) >> 2) * 2);
  const xy = [];
  for (let k = 0; k <= halfSegs; k++) {
    const a = -Math.PI * 0.5 + Math.PI * (k / halfSegs);
    xy.push(c + r * Math.cos(a), r * Math.sin(a));
  }
  for (let k = 0; k <= halfSegs; k++) {
    const a = Math.PI * 0.5 + Math.PI * (k / halfSegs);
    xy.push(-c + r * Math.cos(a), r * Math.sin(a));
  }
  return xy;
}

function tessellateBulgeLoop(rawPts, segs = 64) {
  const xy = [];
  const n = rawPts.length;
  for (let i = 0; i < n; i++) {
    const p0 = rawPts[i];
    const p1 = rawPts[(i + 1) % n];
    xy.push(p0[0], p0[1]);
    const b = p0[2] || 0;
    if (Math.abs(b) <= 1e-9) continue;
    const dx = p1[0] - p0[0];
    const dy = p1[1] - p0[1];
    const chord = Math.hypot(dx, dy);
    const sweep = 4 * Math.atan(b);
    const radius = (chord * (1 + b * b)) / (4 * Math.abs(b));
    const mx = (p0[0] + p1[0]) * 0.5;
    const my = (p0[1] + p1[1]) * 0.5;
    const d = (chord * (1 - b * b)) / (4 * b);
    const cx = mx + (-dy / chord) * d;
    const cy = my + (dx / chord) * d;
    const a0 = Math.atan2(p0[1] - cy, p0[0] - cx);
    const steps = Math.max(2, Math.ceil((Math.abs(sweep) / (2 * Math.PI)) * segs));
    for (let k = 1; k < steps; k++) {
      const ang = a0 + sweep * (k / steps);
      xy.push(cx + radius * Math.cos(ang), cy + radius * Math.sin(ang));
    }
  }
  return xy;
}

const rrXy = tessellateRoundedRect(60, 40, 8, 64);
const innerSlotXy = tessellateSlot(20, 6, 32);
const rrRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_EXTRUDE,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 10,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 2,
      },
    ],
    profileXy: [...rrXy, ...innerSlotXy],
    profileLoopCounts: [rrXy.length / 2, innerSlotXy.length / 2],
  },
  64
);
assert(rrRes.geometry.watertight === true, "rounded_rect with slot hole must be watertight");
const expectedRrVol = (60 * 40 - (4 - Math.PI) * 64 - ((20 - 6) * 6 + Math.PI * 9)) * 10;
assert(
  Math.abs(rrRes.geometry.volume - expectedRrVol) / expectedRrVol < 0.01,
  `unexpected rounded_rect volume ${rrRes.geometry.volume} (expected ${expectedRrVol})`
);
assert(
  Math.abs(rrRes.geometry.bounds.min[0] - -30) < 1e-3 &&
    Math.abs(rrRes.geometry.bounds.max[0] - 30) < 1e-3 &&
    Math.abs(rrRes.geometry.bounds.min[1] - -20) < 1e-3 &&
    Math.abs(rrRes.geometry.bounds.max[1] - 20) < 1e-3,
  `unexpected rounded_rect bounds ${JSON.stringify(rrRes.geometry.bounds)}`
);

const slotXy = tessellateSlot(50, 16, 64);
const slotRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_EXTRUDE,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 8,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: slotXy,
    profileLoopCounts: [slotXy.length / 2],
  },
  64
);
assert(slotRes.geometry.watertight === true, "slot extrusion must be watertight");
const expectedSlotVol = ((50 - 16) * 16 + Math.PI * 64) * 8;
assert(
  Math.abs(slotRes.geometry.volume - expectedSlotVol) / expectedSlotVol < 0.01,
  `unexpected slot volume ${slotRes.geometry.volume} (expected ${expectedSlotVol})`
);
assert(
  Math.abs(slotRes.geometry.bounds.min[0] - -25) < 1e-3 &&
    Math.abs(slotRes.geometry.bounds.max[0] - 25) < 1e-3 &&
    Math.abs(slotRes.geometry.bounds.min[1] - -8) < 1e-3 &&
    Math.abs(slotRes.geometry.bounds.max[1] - 8) < 1e-3,
  `unexpected slot bounds ${JSON.stringify(slotRes.geometry.bounds)}`
);

const bulgeXy = tessellateBulgeLoop(
  [
    [-10, -8, 0],
    [10, -8, 1],
    [10, 8, 0],
    [-10, 8, 1],
  ],
  64
);
const bulgeRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_EXTRUDE,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 10,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: bulgeXy,
    profileLoopCounts: [bulgeXy.length / 2],
  },
  64
);
assert(bulgeRes.geometry.watertight === true, "bulge-arc extrusion must be watertight");
const expectedBulgeVol = (20 * 16 + Math.PI * 64) * 10;
assert(
  Math.abs(bulgeRes.geometry.volume - expectedBulgeVol) / expectedBulgeVol < 0.01,
  `unexpected bulge-arc volume ${bulgeRes.geometry.volume} (expected ${expectedBulgeVol})`
);
assert(
  Math.abs(bulgeRes.geometry.bounds.min[0] - -18) < 1e-3 &&
    Math.abs(bulgeRes.geometry.bounds.max[0] - 18) < 1e-3 &&
    Math.abs(bulgeRes.geometry.bounds.min[1] - -8) < 1e-3 &&
    Math.abs(bulgeRes.geometry.bounds.max[1] - 8) < 1e-3,
  `unexpected bulge-arc bounds ${JSON.stringify(bulgeRes.geometry.bounds)}`
);

// 5c. Verify multi-section Loft (square-to-circle transition + 5-section non-uniform loft)
//     directly on manifold-preview.wasm in Node V8!
const circle64 = [];
for (let k = 0; k < 64; k++) {
  const ang = (2 * Math.PI * k) / 64;
  circle64.push(15 * Math.cos(ang), 15 * Math.sin(ang));
}
const sqToCircRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_LOFT,
        flags: CAD_FEATURE_OP_FLAG_LOFT_RULED,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 2,
      },
    ],
    profileXy: [-20, -20, 20, -20, 20, 20, -20, 20, ...circle64],
    profileLoopCounts: [4, 64],
    profileLoopZ: [0, 50],
  },
  64
);
assert(sqToCircRes.geometry.watertight === true, "square-to-circle loft must be watertight in manifold-preview.wasm");
assert(
  sqToCircRes.geometry.volume > 45000 && sqToCircRes.geometry.volume < 60000,
  `unexpected square-to-circle loft volume ${sqToCircRes.geometry.volume}`
);
assert(
  Math.abs(sqToCircRes.geometry.bounds.min[0] - -20) < 1e-3 &&
    Math.abs(sqToCircRes.geometry.bounds.max[0] - 20) < 1e-3 &&
    Math.abs(sqToCircRes.geometry.bounds.min[1] - -20) < 1e-3 &&
    Math.abs(sqToCircRes.geometry.bounds.max[1] - 20) < 1e-3 &&
    Math.abs(sqToCircRes.geometry.bounds.min[2] - 0) < 1e-3 &&
    Math.abs(sqToCircRes.geometry.bounds.max[2] - 50) < 1e-3,
  `unexpected square-to-circle loft bounds ${JSON.stringify(sqToCircRes.geometry.bounds)}`
);

// 5-section arbitrary non-uniform loft (z = [0, 6, 15, 32, 50])
const multiStations = [0, 6, 15, 32, 50];
const multiHalves = [20, 18, 14, 16, 10];
const multiXy = [];
const multiCounts = [];
let expectedMultiVol = 0;
for (let k = 0; k < multiStations.length; k++) {
  const h = multiHalves[k];
  multiXy.push(-h, -h, h, -h, h, h, -h, h);
  multiCounts.push(4);
  if (k + 1 < multiStations.length) {
    const dz = multiStations[k + 1] - multiStations[k];
    const a0 = 4 * h * h;
    const h1 = multiHalves[k + 1];
    const a1 = 4 * h1 * h1;
    expectedMultiVol += (dz / 3) * (a0 + a1 + Math.sqrt(a0 * a1));
  }
}
const multiLoftRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_LOFT,
        flags: CAD_FEATURE_OP_FLAG_LOFT_RULED,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: multiStations.length,
      },
    ],
    profileXy: multiXy,
    profileLoopCounts: multiCounts,
    profileLoopZ: multiStations,
  },
  64
);
assert(multiLoftRes.geometry.watertight === true, "5-section non-uniform loft must be watertight");
assert(
  Math.abs(multiLoftRes.geometry.volume - expectedMultiVol) < 1e-1,
  `unexpected 5-section loft volume ${multiLoftRes.geometry.volume} (expected ${expectedMultiVol})`
);

// 5d. Verify watertight 90-deg hollow circular pipe Sweep (outer R=10, inner bore R=7)
//     AND Shell B-Rep pass-through directly on manifold-preview.wasm in Node V8!
const pipeSegs = 48;
const pipeOuterXy = [];
const pipeInnerXy = [];
for (let k = 0; k < pipeSegs; k++) {
  const ang = (2 * Math.PI * k) / pipeSegs;
  pipeOuterXy.push(10 * Math.cos(ang), 10 * Math.sin(ang));
  pipeInnerXy.push(7 * Math.cos(-ang), 7 * Math.sin(-ang));
}
const pipeSweepRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_SWEEP,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 3,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 2,
      },
    ],
    profileXy: [...pipeOuterXy, ...pipeInnerXy],
    profileLoopCounts: [pipeSegs, pipeSegs],
    profileLoopZ: [0, 0],
    pathXyz: [0, 0, 0, 60, 0, 0, 60, 50, 0],
    pathPointCounts: [3],
  },
  48
);
assert(pipeSweepRes.geometry.watertight === true, "90-deg hollow pipe Sweep must be watertight in manifold-preview.wasm");
const expectedPipeArea =
  0.5 * pipeSegs * Math.sin((2 * Math.PI) / pipeSegs) * (10 * 10 - 7 * 7);
const expectedPipeVol = expectedPipeArea * (60 + 50);
assert(
  Math.abs(pipeSweepRes.geometry.volume - expectedPipeVol) / expectedPipeVol < 0.005,
  `unexpected 90-deg hollow pipe Sweep volume ${pipeSweepRes.geometry.volume} (expected ${expectedPipeVol})`
);
assert(
  Math.abs(pipeSweepRes.geometry.bounds.min[0] - 0) < 1e-2 &&
    Math.abs(pipeSweepRes.geometry.bounds.max[0] - 70) < 1e-1 &&
    Math.abs(pipeSweepRes.geometry.bounds.min[1] - -10) < 1e-1 &&
    Math.abs(pipeSweepRes.geometry.bounds.max[1] - 50) < 1e-2,
  `unexpected 90-deg hollow pipe Sweep bounds ${JSON.stringify(pipeSweepRes.geometry.bounds)}`
);

// Closed rectangular frame Sweep
const closedFrameRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_SWEEP,
        flags: CAD_FEATURE_OP_FLAG_SWEEP_CLOSED,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 4,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: [-4, -4, 4, -4, 4, 4, -4, 4],
    profileLoopCounts: [4],
    profileLoopZ: [0],
    pathXyz: [0, 0, 0, 80, 0, 0, 80, 60, 0, 0, 60, 0],
    pathPointCounts: [4],
  },
  32
);
assert(closedFrameRes.geometry.watertight === true, "closed rectangular frame Sweep must be watertight");
assert(
  Math.abs(closedFrameRes.geometry.volume - 64 * 280) < 1e-1,
  `unexpected closed frame Sweep volume ${closedFrameRes.geometry.volume}`
);

// Shell pass-through in Manifold-WASM increments skippedBrepOps and preserves watertight box
const shellPassRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [60, 40, 30],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_SHELL,
        flags: CAD_FEATURE_FACE_SELECT_TOP,
        target: 0,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 3,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
    profileLoopZ: [],
    pathXyz: [],
    pathPointCounts: [],
  },
  32
);
assert(
  shellPassRes.geometry.watertight === true && shellPassRes.geometry.skippedBrepOps === 0,
  `expected watertight Manifold Shell with skippedBrepOps=0, got ${JSON.stringify(shellPassRes.geometry)}`
);

// 5e. Verify watertight Mirror (KEEP_ORIGINAL symmetric L-bracket & 45-deg tilted plane),
//     watertight tapered drafted Extrude (solid & holed frustum), and Draft pass-through in Node V8!
const mirrorJoinRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [30, 12, 10],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [18, 0, 10],
        b: [12, 12, 20],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_FUSE,
        flags: 0,
        target: 0,
        tool: 1,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_MIRROR,
        flags: CAD_FEATURE_OP_FLAG_MIRROR_KEEP_ORIGINAL,
        target: 2,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
    profileLoopZ: [],
    pathXyz: [],
    pathPointCounts: [],
  },
  32
);
const expectedMirrorJoinVol = 2 * (30 * 12 * 10 + 12 * 12 * 20);
assert(
  mirrorJoinRes.geometry.watertight === true,
  "Mirror+KEEP_ORIGINAL L-bracket must be watertight in manifold-preview.wasm"
);
assert(
  Math.abs(mirrorJoinRes.geometry.volume - expectedMirrorJoinVol) / expectedMirrorJoinVol < 1e-4,
  `unexpected Mirror+KEEP_ORIGINAL volume ${mirrorJoinRes.geometry.volume} (expected ${expectedMirrorJoinVol})`
);
assert(
  Math.abs(mirrorJoinRes.geometry.bounds.min[0] - -30) < 1e-3 &&
    Math.abs(mirrorJoinRes.geometry.bounds.max[0] - 30) < 1e-3 &&
    Math.abs(mirrorJoinRes.geometry.bounds.max[2] - 30) < 1e-3,
  `unexpected Mirror+KEEP_ORIGINAL bounds ${JSON.stringify(mirrorJoinRes.geometry.bounds)}`
);

const draftH = 20;
const draftT = draftH * Math.tan((10 * Math.PI) / 180);
const a1Out = 40 * 40;
const a2Out = (40 - 2 * draftT) * (40 - 2 * draftT);
const vOutFrustum = (draftH / 3) * (a1Out + a2Out + Math.sqrt(a1Out * a2Out));
const a1Hole = 10 * 10;
const a2Hole = (10 + 2 * draftT) * (10 + 2 * draftT);
const vHoleFrustum = (draftH / 3) * (a1Hole + a2Hole + Math.sqrt(a1Hole * a2Hole));
const draftedExtRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_EXTRUDE,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: draftH,
        p1: 10,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 2,
      },
    ],
    profileXy: [-20, -20, 20, -20, 20, 20, -20, 20, -5, -5, -5, 5, 5, 5, 5, -5],
    profileLoopCounts: [4, 4],
    profileLoopZ: [0, 0],
    pathXyz: [],
    pathPointCounts: [],
  },
  32
);
assert(
  draftedExtRes.geometry.watertight === true,
  "Drafted holed Extrude must be watertight in manifold-preview.wasm"
);
assert(
  Math.abs(draftedExtRes.geometry.volume - (vOutFrustum - vHoleFrustum)) / (vOutFrustum - vHoleFrustum) < 1e-4,
  `unexpected drafted holed Extrude volume ${draftedExtRes.geometry.volume} (expected ${vOutFrustum - vHoleFrustum})`
);

const draftPassRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [60, 40, 20],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_DRAFT,
        flags: 0,
        target: 0,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [0, 0, 0],
        p0: 5,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
    profileLoopZ: [],
    pathXyz: [],
    pathPointCounts: [],
  },
  32
);
assert(
  draftPassRes.geometry.watertight === true && draftPassRes.geometry.skippedBrepOps === 0,
  `expected watertight Manifold Draft with skippedBrepOps=0, got ${JSON.stringify(draftPassRes.geometry)}`
);

// 5h. Wave 4: Parametric 3D Helix Sweep + Structural Rib (closed gusset & drafted open L-web) in Manifold-WASM
const helixPath = [];
const helixTurns = 3;
const helixSteps = helixTurns * 24;
for (let k = 0; k <= helixSteps; k++) {
  const u = k / helixSteps;
  const th = 2 * Math.PI * helixTurns * u;
  helixPath.push(15 * Math.cos(th), 15 * Math.sin(th), 30 * u);
}
const wireXy = [];
for (let k = 0; k < 16; k++) {
  const ang = (2 * Math.PI * k) / 16;
  wireXy.push(2 * Math.cos(ang), 2 * Math.sin(ang));
}
const helixRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_SWEEP,
        flags: 0,
        target: -1,
        tool: -1,
        a: [1, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: helixSteps + 1,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: wireXy,
    profileLoopCounts: [16],
    profileLoopZ: [0],
    pathXyz: helixPath,
    pathPointCounts: [helixSteps + 1],
  },
  32
);
const expectedWireArea = 0.5 * 16 * 4 * Math.sin((2 * Math.PI) / 16);
const expectedHelixVol = expectedWireArea * 3 * Math.hypot(2 * Math.PI * 15, 10);
assert(
  helixRes.geometry.watertight === true &&
    Math.abs(helixRes.geometry.volume - expectedHelixVol) / expectedHelixVol < 0.03,
  `unexpected Manifold-WASM helix volume ${helixRes.geometry.volume} (expected ~${expectedHelixVol})`
);

const ribRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [-10, -10, -5],
        b: [60, 50, 5],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_RIB,
        flags: CAD_FEATURE_RIB_FLAG_OPEN_WEB,
        target: 0,
        tool: -1,
        a: [0, 0, 0],
        b: [1, 0, 0],
        c: [0, 0, 1],
        p0: 4,
        p1: 12,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
    ],
    profileXy: [0, 0, 30, 0, 30, 25],
    profileLoopCounts: [3],
    profileLoopZ: [0],
    pathXyz: [],
    pathPointCounts: [],
  },
  32
);
const expectedRibTotalVol = 60 * 50 * 5 + (30 + 25) * 4 * 12;
assert(
  ribRes.geometry.watertight === true &&
    ribRes.geometry.skippedBrepOps === 0 &&
    Math.abs(ribRes.geometry.volume - expectedRibTotalVol) < 1e-2,
  `unexpected Manifold-WASM open-web Rib volume ${ribRes.geometry.volume} (expected ${expectedRibTotalVol})`
);

// 5i. Wave 5: Native Counterbore, Countersink, and Physical M8x1.25 External Thread in Manifold-WASM!
const cboreCsinkRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_BOX,
        flags: 0,
        target: -1,
        tool: -1,
        a: [-30, -20, 0],
        b: [60, 40, 16],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_HOLE,
        flags: CAD_FEATURE_HOLE_FLAG_COUNTERBORE,
        target: 0,
        tool: -1,
        a: [-15, 0, 16],
        b: [0, 0, -1],
        c: [5, 0.5, 0],
        p0: -0.5,
        p1: 16.5,
        p2: 3,
        p3: 6,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_HOLE,
        flags: CAD_FEATURE_HOLE_FLAG_COUNTERSINK,
        target: 1,
        tool: -1,
        a: [15, 0, 16],
        b: [0, 0, -1],
        c: [90, 0.5, 0],
        p0: -0.5,
        p1: 16.5,
        p2: 3,
        p3: 7,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: [],
    profileLoopCounts: [],
    profileLoopZ: [],
    pathXyz: [],
    pathPointCounts: [],
  },
  64
);
const expectedCbVol = Math.PI * 36 * 5 + Math.PI * 9 * 11;
const expectedCsVol = (Math.PI / 3) * 4 * (49 + 21 + 9) + Math.PI * 9 * 12;
const expectedPlateVol = 60 * 40 * 16 - expectedCbVol - expectedCsVol;
assert(
  cboreCsinkRes.geometry.watertight === true &&
    cboreCsinkRes.geometry.skippedBrepOps === 0 &&
    Math.abs(cboreCsinkRes.geometry.volume - expectedPlateVol) / expectedPlateVol < 0.005,
  `unexpected Manifold-WASM counterbore+countersink volume ${cboreCsinkRes.geometry.volume} (expected ~${expectedPlateVol})`
);

const m8Pitch = 1.25;
const m8RMaj = 4.0;
const m8RMin = 0.5 * (8.0 - 1.0825317547305482 * m8Pitch);
const m8H = m8RMaj - m8RMin;
const m8WRoot = 0.25 * m8Pitch;
const m8WSurf = 0.875 * m8Pitch;
const m8Clr = Math.max(0.05, 0.15 * m8H);
const m8Len = 7.5;
const m8Turns = m8Len / m8Pitch;
const m8Steps = Math.ceil(m8Turns * 24);
const m8Path = [];
for (let k = 0; k <= m8Steps; k++) {
  const u = k / m8Steps;
  const th = 2 * Math.PI * m8Turns * u;
  m8Path.push(m8RMaj * Math.cos(th), m8RMaj * Math.sin(th), m8Len * u);
}
const m8Groove = [
  -m8H, -0.5 * m8WRoot,
  0.0, -0.5 * m8WSurf,
  m8Clr, -0.5 * m8WSurf,
  m8Clr, 0.5 * m8WSurf,
  0.0, 0.5 * m8WSurf,
  -m8H, 0.5 * m8WRoot,
];
const m8ThreadRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [
      {
        opcode: CAD_FEATURE_OP_CYLINDER,
        flags: 0,
        target: -1,
        tool: -1,
        a: [0, 0, 0],
        b: [0, 0, 1],
        c: [0, 0, 0],
        p0: 0,
        p1: m8Len,
        p2: m8RMaj,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
      {
        opcode: CAD_FEATURE_OP_SWEEP,
        flags: CAD_FEATURE_OP_FLAG_SWEEP_LOCK_AXIS,
        target: -1,
        tool: -1,
        a: [1, 0, 0],
        b: [0, 0, 1],
        c: [0, 0, 0],
        p0: 0,
        p1: m8Steps + 1,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 1,
      },
      {
        opcode: CAD_FEATURE_OP_CUT,
        flags: 0,
        target: 0,
        tool: 1,
        a: [0, 0, 0],
        b: [0, 0, 0],
        c: [0, 0, 0],
        p0: 0,
        p1: 0,
        p2: 0,
        p3: 0,
        profileLoopOffset: 0,
        profileLoopCount: 0,
      },
    ],
    profileXy: m8Groove,
    profileLoopCounts: [6],
    profileLoopZ: [0],
    pathXyz: m8Path,
    pathPointCounts: [m8Steps + 1],
  },
  64
);
const m8ShaftVol = Math.PI * m8RMaj * m8RMaj * m8Len;
const m8CoreVol = Math.PI * m8RMin * m8RMin * m8Len;
assert(
  m8ThreadRes.geometry.watertight === true &&
    m8ThreadRes.geometry.skippedBrepOps === 0 &&
    m8ThreadRes.geometry.volume > m8CoreVol &&
    m8ThreadRes.geometry.volume < m8ShaftVol,
  `unexpected Manifold-WASM M8x1.25 thread volume ${m8ThreadRes.geometry.volume} (expected in (${m8CoreVol}, ${m8ShaftVol}))`
);

// 5j. Wave 6: Split/Trim by Datum Plane + through_all + 6-Hole Counterbored Bolt-Circle Flange in Manifold-WASM!
const splitOpsPos = [
  {
    opcode: CAD_FEATURE_OP_BOX,
    flags: 0,
    target: -1,
    tool: -1,
    a: [-20, -15, 0],
    b: [40, 30, 20],
    c: [0, 0, 0],
    p0: 0,
    p1: 0,
    p2: 0,
    p3: 0,
    profileLoopOffset: 0,
    profileLoopCount: 0,
  },
  {
    opcode: CAD_FEATURE_OP_SPLIT,
    flags: CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE,
    target: 0,
    tool: -1,
    a: [0, 0, 7],
    b: [0, 0, 1],
    c: [0, 0, 0],
    p0: 0,
    p1: 0,
    p2: 0,
    p3: 0,
    profileLoopOffset: 0,
    profileLoopCount: 0,
  },
];
const splitPosRes = manifold.executeFeatureGraph({ outputOpIndex: -1, ops: splitOpsPos }, 64);
assert(
  splitPosRes.geometry.watertight === true &&
    splitPosRes.geometry.skippedBrepOps === 0 &&
    Math.abs(splitPosRes.geometry.volume - 40 * 30 * 13) < 1e-2 &&
    Math.abs(splitPosRes.geometry.bounds.min[2] - 7.0) < 1e-3 &&
    Math.abs(splitPosRes.geometry.bounds.max[2] - 20.0) < 1e-3,
  `unexpected Manifold-WASM split positive volume/bounds: vol=${splitPosRes.geometry.volume}`
);

const splitNegRes = manifold.executeFeatureGraph(
  {
    outputOpIndex: -1,
    ops: [splitOpsPos[0], { ...splitOpsPos[1], flags: CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE }],
  },
  64
);
assert(
  splitNegRes.geometry.watertight === true &&
    Math.abs(splitNegRes.geometry.volume - 40 * 30 * 7) < 1e-2 &&
    Math.abs(splitNegRes.geometry.bounds.min[2] - 0.0) < 1e-3 &&
    Math.abs(splitNegRes.geometry.bounds.max[2] - 7.0) < 1e-3,
  `unexpected Manifold-WASM split negative volume/bounds: vol=${splitNegRes.geometry.volume}`
);

const flangeOps = [
  {
    opcode: CAD_FEATURE_OP_CYLINDER,
    flags: 0,
    target: -1,
    tool: -1,
    a: [0, 0, 0],
    b: [0, 0, 1],
    c: [0, 0, 0],
    p0: 0,
    p1: 12,
    p2: 40,
    p3: 0,
    profileLoopOffset: 0,
    profileLoopCount: 0,
  },
];
for (let k = 0; k < 6; k++) {
  const ang = (k * 60 * Math.PI) / 180;
  flangeOps.push({
    opcode: CAD_FEATURE_OP_HOLE,
    flags: CAD_FEATURE_HOLE_FLAG_COUNTERBORE,
    target: k,
    tool: -1,
    a: [28 * Math.cos(ang), 28 * Math.sin(ang), 12.5],
    b: [0, 0, -1],
    c: [4, 0.5, 0],
    p0: 0,
    p1: 13,
    p2: 3,
    p3: 5.5,
    profileLoopOffset: 0,
    profileLoopCount: 0,
  });
}
flangeOps.push({
  opcode: CAD_FEATURE_OP_SPLIT,
  flags: CAD_FEATURE_SPLIT_FLAG_KEEP_POSITIVE,
  target: 6,
  tool: -1,
  a: [0, 0, 0],
  b: [0, 1, 0],
  c: [0, 0, 0],
  p0: 0,
  p1: 0,
  p2: 0,
  p3: 0,
  profileLoopOffset: 0,
  profileLoopCount: 0,
});
const flangeRes = manifold.executeFeatureGraph({ outputOpIndex: -1, ops: flangeOps }, 64);
const expectedHalfFlangeVol =
  0.5 * (Math.PI * 1600 * 12 - 6 * (Math.PI * 30.25 * 4 + Math.PI * 9 * 8));
assert(
  flangeRes.geometry.watertight === true &&
    flangeRes.geometry.skippedBrepOps === 0 &&
    Math.abs(flangeRes.geometry.volume - expectedHalfFlangeVol) / expectedHalfFlangeVol < 0.005 &&
    Math.abs(flangeRes.geometry.bounds.min[1] - 0.0) < 1e-2 &&
    Math.abs(flangeRes.geometry.bounds.max[1] - 40.0) < 1e-2,
  `unexpected Manifold-WASM bolt-circle flange+split volume ${flangeRes.geometry.volume} (expected ~${expectedHalfFlangeVol})`
);
}

// 6. Reset restores clean pinned lockfile & default parameters
const resetSnap = cfg.resetMachine("cnc-router");
assert(resetSnap.ok === true && resetSnap.lockfile.clean === true, "resetMachine did not restore pinned lockfile");
assert(Math.abs(findOccParam(resetSnap, "mount_plate", "thickness").value - 18.0) < 1e-3, "reset value mismatch");

// 7. Client-side Binary STL export end-to-end verification (full assembly, kinematic FK shift, & single-part STL)
let stlStatsLog = "";
if (manifold) {
  // 5k. Track Z1: Pre-tessellated watertight imported mesh (CAD_FEATURE_OP_IMPORT_MESH) + scale + placement
  //     + downstream counterbored HOLE + datum SPLIT boolean cut in browser manifold-preview.wasm!
  const rawBlankXyz = [
    0, 0, 0,   20, 0, 0,   20, 15, 0,   0, 15, 0,
    0, 0, 10,  20, 0, 10,  20, 15, 10,  0, 15, 10,
  ];
  const rawBlankIndices = [
    0, 2, 1,  0, 3, 2,
    4, 5, 6,  4, 6, 7,
    0, 1, 5,  0, 5, 4,
    2, 3, 7,  2, 7, 6,
    0, 4, 7,  0, 7, 3,
    1, 2, 6,  1, 6, 5,
  ];
  const importMachinedRes = manifold.executeFeatureGraph(
    {
      outputOpIndex: -1,
      ops: [
        {
          opcode: CAD_FEATURE_OP_IMPORT_MESH,
          flags: 0,
          target: -1,
          tool: -1,
          a: [5, 0, 0],
          b: [0, 0, 0],
          c: [0, 0, 0],
          p0: 0,
          p1: 2.0,
          p2: 0,
          p3: 0,
          profileLoopOffset: 0,
          profileLoopCount: 0,
        },
        {
          opcode: CAD_FEATURE_OP_HOLE,
          flags: 0,
          target: 0,
          tool: -1,
          a: [25, 15, 20.5],
          b: [0, 0, -1],
          c: [0, 0, 0],
          p0: 0,
          p1: 21,
          p2: 5,
          p3: 0,
          profileLoopOffset: 0,
          profileLoopCount: 0,
        },
        {
          opcode: CAD_FEATURE_OP_SPLIT,
          flags: CAD_FEATURE_SPLIT_FLAG_KEEP_NEGATIVE,
          target: 1,
          tool: -1,
          a: [0, 0, 14],
          b: [0, 0, 1],
          c: [0, 0, 0],
          p0: 0,
          p1: 0,
          p2: 0,
          p3: 0,
          profileLoopOffset: 0,
          profileLoopCount: 0,
        },
      ],
      profileXy: [],
      profileLoopCounts: [],
      profileLoopZ: [],
      pathXyz: [],
      pathPointCounts: [],
      importedMeshes: [
        {
          sha256: "z1_test_blank_mesh_sha256",
          xyz: rawBlankXyz,
          indices: rawBlankIndices,
        },
      ],
    },
    64
  );
  const expectedImportMachinedVol = (40 * 30 - Math.PI * 25) * 14;
  const importRelErr =
    Math.abs(importMachinedRes.geometry.volume - expectedImportMachinedVol) / expectedImportMachinedVol;
  assert(
    importMachinedRes.geometry.watertight === true &&
      importMachinedRes.geometry.skippedBrepOps === 0 &&
      importRelErr < 0.005 &&
      Math.abs(importMachinedRes.geometry.bounds.min[0] - 5) < 1e-3 &&
      Math.abs(importMachinedRes.geometry.bounds.max[0] - 45) < 1e-3 &&
      Math.abs(importMachinedRes.geometry.bounds.max[2] - 14) < 1e-3,
    `unexpected Manifold-WASM IMPORT_MESH+HOLE+SPLIT result: vol=${importMachinedRes.geometry.volume} (expected ${expectedImportMachinedVol}, relErr=${importRelErr})`
  );

  // 5l. Prefix-cached drags: only the dragged op runs, and the mesh and its face ops are those of a full run.
  {
    const flags = FEATURE_GRAPH_FLAGS.LOD_PREVIEW | FEATURE_GRAPH_FLAGS.FACE_OP_IDS;
    const drilled = (depth) => ({
      outputOpIndex: -1,
      ops: [
        { opcode: CAD_FEATURE_OP_BOX, b: [60, 40, 10] },
        ...[10, 30, 50].map((x, k) => ({
          opcode: CAD_FEATURE_OP_HOLE, target: k, a: [x, 20, 11], b: [0, 0, -1], p0: 0, p1: k === 2 ? depth : 12, p2: 3,
        })),
      ],
    });
    manifold.clearPrefixCache();
    for (const [step, depth] of [4, 5, 6].entries()) {
      const cached = manifold.executeFeatureGraph(drilled(depth), 0, { flags, useCache: true });
      // The mesh cache would answer a second identical call, so the full run comes from another engine.
      const full = plainManifold.executeFeatureGraph(drilled(depth), 0, { flags });
      assert(cached.reusedOps === (step === 0 ? 0 : 3), `drag step ${step} reused ${cached.reusedOps} ops`);
      assert(cached.executedOps === (step === 0 ? 4 : 1), `drag step ${step} executed ${cached.executedOps} ops`);
      assert(full.reusedOps === 0 && full.executedOps === 4, "a run without the cache executes every op");
      for (const stream of ["positions", "normals", "indices", "faceOpIds"]) {
        assert(
          cached.geometry[stream].length > 0 &&
            cached.geometry[stream].every((value, i) => value === full.geometry[stream][i]) &&
            cached.geometry[stream].length === full.geometry[stream].length,
          `drag step ${step}: cached ${stream} differ from a full run`
        );
      }
      assert(cached.geometry.volume === full.geometry.volume, `drag step ${step}: cached volume differs`);
      assert(cached.geometry.faceOpIds.length === cached.geometry.faceRanges.length, "one op per face");
      assert([0, 1, 2, 3].every((op) => cached.geometry.faceOpIds.includes(op)), "every op has faces");
    }
  }

  // 6n. Wave 7: Sketch primitives (`polygon` across_flats + rotated `slot` + `ellipse` cutouts) in Manifold-WASM
  {
    const plateOuter = [-60, -30, 60, -30, 60, 30, -60, 30];
    // CW regular hex (across_flats = 16 -> circumradius = 16 / (2*cos(pi/6)))
    const hexR = 16 / (2 * Math.cos(Math.PI / 6));
    const hexHole = [];
    for (let k = 5; k >= 0; k--) {
      const a = (2 * Math.PI * k) / 6;
      hexHole.push(hexR * Math.cos(a), hexR * Math.sin(a));
    }
    // CW 90-deg rotated slot (length = 24, width = 8) centered at (-38, 0)
    const slotHole = [];
    const sr = 4;
    const sc = 8;
    const halfSegs = 32;
    const slotPts = [];
    for (let k = 0; k <= halfSegs; k++) {
      const a = -Math.PI / 2 + (Math.PI * k) / halfSegs;
      const lx = sc + sr * Math.cos(a);
      const ly = sr * Math.sin(a);
      slotPts.push([-38 - ly, lx]);
    }
    for (let k = 0; k <= halfSegs; k++) {
      const a = Math.PI / 2 + (Math.PI * k) / halfSegs;
      const lx = -sc + sr * Math.cos(a);
      const ly = sr * Math.sin(a);
      slotPts.push([-38 - ly, lx]);
    }
    for (let i = slotPts.length - 1; i >= 0; i--) {
      slotHole.push(slotPts[i][0], slotPts[i][1]);
    }
    // CW ellipse (rx = 12, ry = 7) centered at (+38, 0)
    const ellHole = [];
    const ellSegs = 64;
    for (let k = ellSegs - 1; k >= 0; k--) {
      const a = (2 * Math.PI * k) / ellSegs;
      ellHole.push(38 + 12 * Math.cos(a), 7 * Math.sin(a));
    }
    const wave7PlateRes = manifold.executeFeatureGraph(
      {
        outputOpIndex: 0,
        ops: [
          {
            opcode: CAD_FEATURE_OP_EXTRUDE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [0, 0, 0],
            b: [1, 0, 0],
            c: [0, 0, 1],
            p0: 8,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 0,
            profileLoopCount: 4,
          },
        ],
        profileXy: [...plateOuter, ...hexHole, ...slotHole, ...ellHole],
        profileLoopCounts: [4, 6, slotPts.length, ellSegs],
        profileLoopZ: [0, 0, 0, 0],
        pathXyz: [],
        pathPointCounts: [],
      },
      64
    );
    const expectedWave7PlateVol =
      (120 * 60 - (Math.sqrt(3) / 2) * 16 * 16 - (Math.PI * 16 + 16 * 8) - Math.PI * 12 * 7) * 8;
    const plateRelErr =
      Math.abs(wave7PlateRes.geometry.volume - expectedWave7PlateVol) / expectedWave7PlateVol;
    assert(
      wave7PlateRes.geometry.watertight === true &&
        wave7PlateRes.geometry.skippedBrepOps === 0 &&
        plateRelErr < 0.005,
      `unexpected Wave 7 Manifold-WASM plate primitives result: vol=${wave7PlateRes.geometry.volume} (expected ${expectedWave7PlateVol}, relErr=${plateRelErr})`
    );
  }

  // 6o. Wave 7: Sheet-metal U-bracket (base 100x60x2 + 2x 90deg revolved bends R=2 + 2x 30mm flanges + slot cut) in Manifold-WASM
  {
    const baseLoop = [-50, -30, 50, -30, 50, 30, -50, 30];
    const bendMeridian = [2, -60, 4, -60, 4, 0, 2, 0];
    const flangeLoop = [0, 0, 30, 0, 30, 60, 0, 60];
    // Horizontal slot 26x8 centered at (0, 0)
    const slotCutLoop = [];
    const sr = 4;
    const sc = 9;
    const halfSegs = 32;
    for (let k = 0; k <= halfSegs; k++) {
      const a = -Math.PI / 2 + (Math.PI * k) / halfSegs;
      slotCutLoop.push(sc + sr * Math.cos(a), sr * Math.sin(a));
    }
    for (let k = 0; k <= halfSegs; k++) {
      const a = Math.PI / 2 + (Math.PI * k) / halfSegs;
      slotCutLoop.push(-sc + sr * Math.cos(a), sr * Math.sin(a));
    }
    const slotVertCount = slotCutLoop.length / 2;

    const uBracketRes = manifold.executeFeatureGraph(
      {
        outputOpIndex: 10,
        ops: [
          // 0: base wall (z in [-2, 0])
          {
            opcode: CAD_FEATURE_OP_EXTRUDE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [0, 0, 0],
            b: [1, 0, 0],
            c: [0, 0, 1],
            p0: -2,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 0,
            profileLoopCount: 1,
          },
          // 1: right bend revolve at x=+50 (edge (50,-30)->(50,30), outward=+X, tangent=+Y, axis=-Y, radial=-Z)
          {
            opcode: CAD_FEATURE_OP_REVOLVE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [50, -30, 2],
            b: [0, -1, 0],
            c: [0, 0, -1],
            p0: 90,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 1,
            profileLoopCount: 1,
          },
          // 2: right flange wall (origin (52,-30,2), xAxis=(0,0,1), normal=(-1,0,0), extrude -2 -> +X [52..54])
          {
            opcode: CAD_FEATURE_OP_EXTRUDE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [52, -30, 2],
            b: [0, 0, 1],
            c: [-1, 0, 0],
            p0: -2,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 2,
            profileLoopCount: 1,
          },
          // 3: fuse base + right bend
          { opcode: CAD_FEATURE_OP_FUSE, flags: 0, target: 0, tool: 1, a: [0, 0, 0], b: [0, 0, 0], c: [0, 0, 0], p0: 0, p1: 0, p2: 0, p3: 0, profileLoopOffset: 0, profileLoopCount: 0 },
          // 4: fuse + right flange
          { opcode: CAD_FEATURE_OP_FUSE, flags: 0, target: 3, tool: 2, a: [0, 0, 0], b: [0, 0, 0], c: [0, 0, 0], p0: 0, p1: 0, p2: 0, p3: 0, profileLoopOffset: 0, profileLoopCount: 0 },
          // 5: left bend revolve at x=-50 (edge (-50,30)->(-50,-30), outward=-X, tangent=-Y, axis=+Y, radial=-Z)
          {
            opcode: CAD_FEATURE_OP_REVOLVE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [-50, 30, 2],
            b: [0, 1, 0],
            c: [0, 0, -1],
            p0: 90,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 3,
            profileLoopCount: 1,
          },
          // 6: left flange wall (origin (-52,30,2), xAxis=(0,0,1), normal=(1,0,0), extrude -2 -> -X [-54..-52])
          {
            opcode: CAD_FEATURE_OP_EXTRUDE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [-52, 30, 2],
            b: [0, 0, 1],
            c: [1, 0, 0],
            p0: -2,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 4,
            profileLoopCount: 1,
          },
          // 7: fuse + left bend
          { opcode: CAD_FEATURE_OP_FUSE, flags: 0, target: 4, tool: 5, a: [0, 0, 0], b: [0, 0, 0], c: [0, 0, 0], p0: 0, p1: 0, p2: 0, p3: 0, profileLoopOffset: 0, profileLoopCount: 0 },
          // 8: fuse + left flange
          { opcode: CAD_FEATURE_OP_FUSE, flags: 0, target: 7, tool: 6, a: [0, 0, 0], b: [0, 0, 0], c: [0, 0, 0], p0: 0, p1: 0, p2: 0, p3: 0, profileLoopOffset: 0, profileLoopCount: 0 },
          // 9: slot cut tool through base
          {
            opcode: CAD_FEATURE_OP_EXTRUDE,
            flags: 0,
            target: -1,
            tool: -1,
            a: [0, 0, 0.5],
            b: [1, 0, 0],
            c: [0, 0, 1],
            p0: -3,
            p1: 0,
            p2: 0,
            p3: 0,
            profileLoopOffset: 5,
            profileLoopCount: 1,
          },
          // 10: cut slot from U-bracket
          { opcode: CAD_FEATURE_OP_CUT, flags: 0, target: 8, tool: 9, a: [0, 0, 0], b: [0, 0, 0], c: [0, 0, 0], p0: 0, p1: 0, p2: 0, p3: 0, profileLoopOffset: 0, profileLoopCount: 0 },
        ],
        profileXy: [...baseLoop, ...bendMeridian, ...flangeLoop, ...bendMeridian, ...flangeLoop, ...slotCutLoop],
        profileLoopCounts: [4, 4, 4, 4, 4, slotVertCount],
        profileLoopZ: [0, 0, 0, 0, 0, 0],
        pathXyz: [],
        pathPointCounts: [],
      },
      64
    );
    const expectedUBracketVol =
      (100 * 60 + 2 * 30 * 60) * 2 +
      2 * (Math.PI / 2) * 0.5 * (16 - 4) * 60 -
      (Math.PI * 16 + 18 * 8) * 2;
    const uRelErr = Math.abs(uBracketRes.geometry.volume - expectedUBracketVol) / expectedUBracketVol;
    assert(
      uBracketRes.geometry.watertight === true &&
        uBracketRes.geometry.skippedBrepOps === 0 &&
        uRelErr < 0.01 &&
        Math.abs(uBracketRes.geometry.bounds.min[0] - -54) < 0.2 &&
        Math.abs(uBracketRes.geometry.bounds.max[0] - 54) < 0.2 &&
        Math.abs(uBracketRes.geometry.bounds.min[2] - -2) < 0.1 &&
        Math.abs(uBracketRes.geometry.bounds.max[2] - 32) < 0.2,
      `unexpected Wave 7 Manifold-WASM Sheet U-Bracket result: vol=${uBracketRes.geometry.volume} (expected ${expectedUBracketVol}, relErr=${uRelErr}), bounds=${JSON.stringify(uBracketRes.geometry.bounds)}`
    );
  }

  function verifyBinaryStlBytes(bytes, label) {
    assert(bytes instanceof Uint8Array, `${label}: expected Uint8Array`);
    assert(bytes.byteLength >= 84, `${label}: STL too small (${bytes.byteLength} bytes)`);
    const header = new TextDecoder().decode(bytes.subarray(0, 80)).replace(/\0+$/, "");
    assert(!/^solid/i.test(header), `${label}: binary STL header must never start with "solid", got "${header}"`);
    assert(
      header.startsWith("Materia Web Configurator Binary STL: "),
      `${label}: unexpected binary STL header "${header}"`
    );

    const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
    const triCount = view.getUint32(80, true);
    assert(triCount > 0, `${label}: expected triCount > 0`);
    assert(
      bytes.byteLength === 84 + 50 * triCount,
      `${label}: byteLength mismatch (${bytes.byteLength} !== ${84 + 50 * triCount})`
    );

    let minX = Infinity, minY = Infinity, minZ = Infinity;
    let maxX = -Infinity, maxY = -Infinity, maxZ = -Infinity;
    let unitNormals = 0;

    for (let t = 0; t < triCount; t++) {
      const off = 84 + t * 50;
      const nx = view.getFloat32(off + 0, true);
      const ny = view.getFloat32(off + 4, true);
      const nz = view.getFloat32(off + 8, true);
      assert(Number.isFinite(nx) && Number.isFinite(ny) && Number.isFinite(nz), `${label}: non-finite normal at tri ${t}`);
      const nLen = Math.hypot(nx, ny, nz);
      assert(nLen === 0 || Math.abs(nLen - 1.0) < 1e-3, `${label}: non-unit normal length ${nLen} at tri ${t}`);
      if (nLen > 0.5) unitNormals++;

      for (let v = 0; v < 3; v++) {
        const vx = view.getFloat32(off + 12 + v * 12, true);
        const vy = view.getFloat32(off + 16 + v * 12, true);
        const vz = view.getFloat32(off + 20 + v * 12, true);
        assert(Number.isFinite(vx) && Number.isFinite(vy) && Number.isFinite(vz), `${label}: non-finite vertex at tri ${t}`);
        if (vx < minX) minX = vx; if (vx > maxX) maxX = vx;
        if (vy < minY) minY = vy; if (vy > maxY) maxY = vy;
        if (vz < minZ) minZ = vz; if (vz > maxZ) maxZ = vz;
      }

      const attr = view.getUint16(off + 48, true);
      assert(attr === 0, `${label}: expected 0 attribute byte count at tri ${t}, got ${attr}`);
    }
    assert(unitNormals > 0, `${label}: expected non-degenerate unit normals`);

    return {
      header,
      triCount,
      byteLength: bytes.byteLength,
      bounds: { min: [minX, minY, minZ], max: [maxX, maxY, maxZ] },
    };
  }

  // 7a. Configured cnc-router full assembly STL after mount_plate thickness edit (1.5in = 38.1mm)
  const cncStlSnap = cfg.setParam("cnc-router", "mount_plate", "thickness", "1.5in");
  assert(cncStlSnap.ok === true, "cnc-router thickness edit for STL test failed");
  const cncStlMeshes = manifold.buildSceneMeshes(cncStlSnap.previewScene, 32);
  const cncFullStl = buildBinaryStl(cncStlMeshes.meshes, { name: "cnc-router", applyPose: true });
  const cncParsed = verifyBinaryStlBytes(cncFullStl.bytes, "cnc-router full STL");
  assert(
    cncParsed.triCount === cncStlMeshes.stats.totalTriangles,
    `cnc-router STL triangle count mismatch (${cncParsed.triCount} !== ${cncStlMeshes.stats.totalTriangles})`
  );

  // 7b. Single-part STL export for selected occurrence `mount_plate` (both world-transformed and local)
  const plateMesh = cncStlMeshes.meshes.find((m) => m.occurrenceId === "mount_plate");
  assert(plateMesh, "cnc-router mount_plate mesh missing for single-part STL");
  const plateWorldStl = buildBinaryStl(cncStlMeshes.meshes, {
    name: "cnc-router/mount_plate",
    occurrenceId: "mount_plate",
    applyPose: true,
  });
  const plateWorldParsed = verifyBinaryStlBytes(plateWorldStl.bytes, "cnc-router mount_plate world STL");
  assert(plateWorldParsed.triCount === plateMesh.triangleCount, "mount_plate world STL triangle count mismatch");
  const plateWorldBounds = computeMeshWorldBounds(cncStlMeshes.meshes, { occurrenceId: "mount_plate", applyPose: true });
  for (let axis = 0; axis < 3; axis++) {
    assert(
      Math.abs(plateWorldParsed.bounds.min[axis] - plateWorldBounds.min[axis]) < 1e-2 &&
        Math.abs(plateWorldParsed.bounds.max[axis] - plateWorldBounds.max[axis]) < 1e-2,
      `mount_plate world STL bounds mismatch on axis ${axis}`
    );
  }

  const plateLocalStl = buildBinaryStl(cncStlMeshes.meshes, {
    name: "cnc-router/mount_plate-local",
    occurrenceId: "mount_plate",
    applyPose: false,
  });
  const plateLocalParsed = verifyBinaryStlBytes(plateLocalStl.bytes, "cnc-router mount_plate local STL");
  assert(plateLocalParsed.triCount === plateMesh.triangleCount, "mount_plate local STL triangle count mismatch");
  assert(
    Math.abs(plateLocalParsed.bounds.max[2] - plateLocalParsed.bounds.min[2] - 38.1) < 1e-2,
    `expected mount_plate local STL Z span 38.1mm, got ${plateLocalParsed.bounds.max[2] - plateLocalParsed.bounds.min[2]}`
  );

  // 7c. picking-station STL before & after scrubbing kinematic joint `j_tote_shuttle` (+150mm on X)
  const psHomeSnap = cfg.resetMachine("picking-station");
  assert(psHomeSnap.ok === true, "picking-station reset for STL test failed");
  const psHomeMeshes = manifold.buildSceneMeshes(psHomeSnap.previewScene, 32);
  const psHomeFullStl = buildBinaryStl(psHomeMeshes.meshes, { name: "picking-station", applyPose: true });
  const psHomeFullParsed = verifyBinaryStlBytes(psHomeFullStl.bytes, "picking-station home full STL");
  const toteHomeStl = buildBinaryStl(psHomeMeshes.meshes, {
    name: "picking-station/tote_shuttle",
    occurrenceId: "tote_shuttle",
    applyPose: true,
  });
  const toteHomeParsed = verifyBinaryStlBytes(toteHomeStl.bytes, "picking-station tote home STL");

  const psScrubSnap = cfg.setJointValue("picking-station", "j_tote_shuttle", 150);
  assert(psScrubSnap.ok === true, "picking-station joint scrub for STL test failed");
  const psScrubMeshes = manifold.buildSceneMeshes(psScrubSnap.previewScene, 32);
  const psScrubFullStl = buildBinaryStl(psScrubMeshes.meshes, { name: "picking-station", applyPose: true });
  const psScrubFullParsed = verifyBinaryStlBytes(psScrubFullStl.bytes, "picking-station scrubbed full STL");
  assert(psScrubFullParsed.triCount === psHomeFullParsed.triCount, "scrubbed picking-station STL triangle count changed");

  const toteScrubStl = buildBinaryStl(psScrubMeshes.meshes, {
    name: "picking-station/tote_shuttle",
    occurrenceId: "tote_shuttle",
    applyPose: true,
  });
  const toteScrubParsed = verifyBinaryStlBytes(toteScrubStl.bytes, "picking-station tote scrubbed STL");
  assert(toteScrubParsed.triCount === toteHomeParsed.triCount, "tote_shuttle STL triangle count changed on joint scrub");
  assert(
    Math.abs(toteScrubParsed.bounds.min[0] - toteHomeParsed.bounds.min[0] - 150.0) < 1e-2 &&
      Math.abs(toteScrubParsed.bounds.max[0] - toteHomeParsed.bounds.max[0] - 150.0) < 1e-2 &&
      Math.abs(toteScrubParsed.bounds.min[1] - toteHomeParsed.bounds.min[1]) < 1e-2 &&
      Math.abs(toteScrubParsed.bounds.min[2] - toteHomeParsed.bounds.min[2]) < 1e-2,
    `expected tote_shuttle STL bounds to shift by exact +150mm on X, got delta=[` +
      `${(toteScrubParsed.bounds.min[0] - toteHomeParsed.bounds.min[0]).toFixed(3)}, ` +
      `${(toteScrubParsed.bounds.min[1] - toteHomeParsed.bounds.min[1]).toFixed(3)}, ` +
      `${(toteScrubParsed.bounds.min[2] - toteHomeParsed.bounds.min[2]).toFixed(3)}]`
  );

  stlStatsLog =
    `Binary STL OK (cnc-router=${cncParsed.triCount} tris/${cncParsed.byteLength}B, ` +
    `mount_plate=${plateWorldParsed.triCount} tris/${plateWorldParsed.byteLength}B, ` +
    `picking-station=${psScrubFullParsed.triCount} tris/${psScrubFullParsed.byteLength}B, ` +
    `tote FK shift=+150.00mm X)`;
  console.log(stlStatsLog);
  cfg.resetMachine("cnc-router");
  cfg.resetMachine("picking-station");
}

// 8. Shareable URL-hash round-trip & graceful degradation verification against a fresh Wasm-GC instance
const freshCfg = await loadConfigurator(readFileSync(cfgPath));

// 8a. Clean default link stays compact (`#m=cnc-router`)
const cleanCncDefault = cfg.resetMachine("cnc-router");
const cleanCncHash = encodeShareHash(extractShareState(cleanCncDefault, cleanCncDefault, "metric"));
assert(cleanCncHash === "#m=cnc-router", `expected compact default hash "#m=cnc-router", got "${cleanCncHash}"`);

// 8b. Full combined state round-trip: machine + assembly param + occurrence param + kinematic joint + imperial units
const psDefault = cfg.resetMachine("picking-station");
let psConfigured = cfg.setAssemblyParam("picking-station", "shuttle_travel", "320mm");
assert(psConfigured.ok === true, `picking-station assembly param edit failed: ${psConfigured.error}`);
psConfigured = cfg.setParam("picking-station", "bench", "widthMm", "1600mm");
assert(psConfigured.ok === true, `picking-station occ param edit failed: ${psConfigured.error}`);
psConfigured = cfg.setJointValue("picking-station", "j_tote_shuttle", 175);
assert(psConfigured.ok === true, `picking-station joint edit failed: ${psConfigured.error}`);

const psShareState = extractShareState(psConfigured, psDefault, "imperial");
const psShareHash = encodeShareHash(psShareState);
assert(psShareHash.startsWith("#m=picking-station"), `unexpected share hash prefix: ${psShareHash}`);
assert(psShareHash.includes("&u=in"), `expected imperial unit flag in hash: ${psShareHash}`);
assert(psShareHash.includes("a=shuttle_travel:320mm"), `expected assembly param in hash: ${psShareHash}`);
assert(psShareHash.includes("p=bench.widthMm:1600mm"), `expected occurrence param in hash: ${psShareHash}`);
assert(psShareHash.includes("j=j_tote_shuttle:175"), `expected joint value in hash: ${psShareHash}`);

const psDecoded = decodeShareHash(psShareHash);
assert(psDecoded.machineId === "picking-station", "decoded machineId mismatch");
assert(psDecoded.unitSystem === "imperial", "decoded unitSystem mismatch");
assert(psDecoded.assemblyParams.shuttle_travel === "320mm", "decoded assembly param mismatch");
assert(psDecoded.occParams.bench?.widthMm === "1600mm", "decoded occurrence param mismatch");
assert(psDecoded.joints.j_tote_shuttle === 175, "decoded joint value mismatch");

const psRestored = applyShareState(freshCfg, psDecoded, "cnc-router");
assert(psRestored.ok === true && psRestored.warnings.length === 0, `applyShareState failed: ${JSON.stringify(psRestored.warnings)}`);
assert(psRestored.machineId === "picking-station" && psRestored.unitSystem === "imperial", "restored machine/unit mismatch");
assert(psRestored.applied.assemblyParams === 1 && psRestored.applied.occParams === 1 && psRestored.applied.joints === 1, "restored counts mismatch");

// Assert identical evaluated assembly params, occurrence params, joint values, BOM, and scene bounds!
assert(
  JSON.stringify(psRestored.snapshot.params.assembly) === JSON.stringify(psConfigured.params.assembly),
  "restored assembly params do not match original"
);
assert(
  JSON.stringify(psRestored.snapshot.params.occurrences) === JSON.stringify(psConfigured.params.occurrences),
  "restored occurrence params do not match original"
);
assert(
  JSON.stringify(psRestored.snapshot.joints) === JSON.stringify(psConfigured.joints),
  "restored joints do not match original"
);
assert(
  JSON.stringify(psRestored.snapshot.bom) === JSON.stringify(psConfigured.bom),
  "restored BOM does not match original"
);
for (let axis = 0; axis < 3; axis++) {
  assert(
    Math.abs(psRestored.snapshot.previewScene.bounds.min[axis] - psConfigured.previewScene.bounds.min[axis]) < 1e-6 &&
      Math.abs(psRestored.snapshot.previewScene.bounds.max[axis] - psConfigured.previewScene.bounds.max[axis]) < 1e-6,
    `restored scene bounds mismatch on axis ${axis}`
  );
}

// 8c. Malformed / unknown URL hashes degrade gracefully without crashing
for (const weirdHash of ["", "#", "#???", "#%E0%A4%A=bad&unknown=1&u=furlongs&p=no_dot:5&j=bad:NaN"]) {
  const d = decodeShareHash(weirdHash);
  assert(d && typeof d === "object" && d.machineId === null, `malformed hash "${weirdHash}" did not degrade cleanly`);
}

const unknownMachineRes = applyShareState(
  freshCfg,
  decodeShareHash("#m=nonexistent-machine&p=foo.bar:99&j=nope:10"),
  "cnc-router"
);
assert(
  unknownMachineRes.ok === true && unknownMachineRes.machineId === "cnc-router" && unknownMachineRes.warnings.length > 0,
  "unknown machine hash did not fall back gracefully"
);

const partialBadRes = applyShareState(
  freshCfg,
  decodeShareHash(
    "#m=picking-station&u=in&a=no_such_param:5mm&p=rack.widthMm:400W&p=bench.no_such:1&j=no_such:10&j=j_tote_shuttle:99999&p=bench.widthMm:1500mm"
  ),
  "cnc-router"
);
assert(
  partialBadRes.ok === true &&
    partialBadRes.machineId === "picking-station" &&
    partialBadRes.unitSystem === "imperial" &&
    partialBadRes.warnings.length === 5 &&
    Math.abs(findOccParam(partialBadRes.snapshot, "bench", "widthMm").value - 1500.0) < 1e-3,
  `partial bad hash did not gracefully ignore all 5 invalid overrides while keeping valid ones: ${JSON.stringify(partialBadRes.warnings)}`
);

console.log(`Shareable URL-hash OK (compact default="${cleanCncHash}", full round-trip="${psShareHash}", malformed hashes degraded cleanly)`);

// 9. Verify all 10 declarative `.job.hxon` project variants, 3D overlay geometry, live envelope checks, & URL persistence
const EXPECTED_JOB_MACHINES = [
  { id: "cnc-router", variant: "mount-plate", kind: "machining-job" },
  { id: "printer", variant: "calibration-cube", kind: "print-job" },
  { id: "foam-cutter", variant: "airfoil-cut", kind: "wirecut-job" },
  { id: "robot-welder", variant: "seam-weld", kind: "robot-mission" },
  { id: "robot-screwdriver", variant: "fastener-grid", kind: "robot-mission" },
  { id: "gantry-picker", variant: "bin-pick", kind: "robot-mission" },
  { id: "picking-station", variant: "tray-sort", kind: "robot-mission" },
  { id: "mobile-base", variant: "aisle-patrol", kind: "robot-mission" },
  { id: "machine-tending", variant: "cnc-tend", kind: "robot-mission" },
  { id: "press-brake", variant: "u-channel", kind: "press-brake-job" },
];

let totalOverlaySegments = 0;
let totalOverlayPoints = 0;

for (const spec of EXPECTED_JOB_MACHINES) {
  const vars = cfg.listVariants(spec.id);
  assert(vars.ok === true, `${spec.id}: listVariants failed: ${vars.error}`);
  assert(vars.defaultVariant === spec.variant, `${spec.id}: expected defaultVariant "${spec.variant}", got "${vars.defaultVariant}"`);
  assert(vars.variants.length >= 2 && vars.variants[0].id === "assembly", `${spec.id}: expected assembly + declared variants`);

  const snap = cfg.resetMachine(spec.id);
  assert(snap.ok === true, `${spec.id}: resetMachine failed`);
  const ov = snap.jobOverlay;
  assert(ov && typeof ov === "object", `${spec.id}: missing jobOverlay for default variant "${spec.variant}"`);
  assert(ov.variantId === spec.variant, `${spec.id}: jobOverlay variantId mismatch`);
  assert(ov.kind === spec.kind, `${spec.id}: expected job kind "${spec.kind}", got "${ov.kind}"`);
  assert(ov.valid === true && ov.errors.length === 0, `${spec.id}: expected valid jobOverlay, errors=${JSON.stringify(ov.errors)}`);
  assert(ov.stockBox && ov.stockBox.origin.length === 3 && ov.stockBox.size.length === 3, `${spec.id}: invalid stockBox`);
  assert(Array.isArray(ov.summaryMetrics) && ov.summaryMetrics.length >= 3, `${spec.id}: missing summaryMetrics`);
  assert(Array.isArray(ov.segments) && ov.segments.length >= 2, `${spec.id}: expected >= 2 overlay segments`);

  for (const seg of ov.segments) {
    assert(Array.isArray(seg.points) && seg.points.length >= 2, `${spec.id}: segment "${seg.label}" has < 2 points`);
    for (const pt of seg.points) {
      assert(pt.length === 3 && pt.every((n) => Number.isFinite(n)), `${spec.id}: non-finite coordinate in segment "${seg.label}"`);
      totalOverlayPoints++;
    }
    totalOverlaySegments++;
  }

  // Bare assembly emits null jobOverlay
  const bareSnap = cfg.setVariant(spec.id, "assembly");
  assert(bareSnap.ok === true && bareSnap.jobOverlay === null, `${spec.id}: bare assembly must emit null jobOverlay`);
  const evalDirect = cfg.evaluateJobOverlay(spec.id, spec.variant);
  assert(evalDirect.ok === true && evalDirect.jobOverlay && evalDirect.jobOverlay.valid === true, `${spec.id}: evaluateJobOverlay failed`);
  cfg.setVariant(spec.id, spec.variant);
}

// Live envelope validation failure checks in Wasm-GC
const pbShrunk = cfg.setAssemblyParam("press-brake", "bend_width", "600mm");
assert(pbShrunk.ok === true, "press-brake bend_width edit failed");
assert(pbShrunk.jobOverlay && pbShrunk.jobOverlay.valid === false, "expected press-brake jobOverlay.valid === false at 600mm bend_width");
assert(
  pbShrunk.jobOverlay.errors.some((e) => e.includes("bendWidthMm")),
  `expected bendWidthMm envelope diagnostic, got ${JSON.stringify(pbShrunk.jobOverlay.errors)}`
);
cfg.resetMachine("press-brake");

assert(cfg.setParam("cnc-router", "x_gantry", "position", "40mm").ok === true, "cnc-router x_gantry position edit failed");
const cncShrunk = cfg.setParam("cnc-router", "x_gantry", "travel", "80mm");
assert(cncShrunk.ok === true, "cnc-router x_gantry travel edit failed");
assert(cncShrunk.jobOverlay && cncShrunk.jobOverlay.valid === false, "expected cnc-router jobOverlay.valid === false at 80mm x_gantry travel");
assert(
  cncShrunk.jobOverlay.errors.some((e) => e.includes('Axis "x"')),
  `expected Axis "x" envelope diagnostic, got ${JSON.stringify(cncShrunk.jobOverlay.errors)}`
);
cfg.resetMachine("cnc-router");

// Shareable URL-hash persistence for variant & jobOverlay toggle
const cncDef = cfg.resetMachine("cnc-router");
const cncBare = cfg.setVariant("cnc-router", "assembly");
const bareHash = encodeShareHash(extractShareState(cncBare, cncDef, "metric", { jobOverlayVisible: true }));
assert(bareHash === "#m=cnc-router&variant=assembly", `expected variant hash, got "${bareHash}"`);
const restoredBare = applyShareState(freshCfg, decodeShareHash(bareHash), "cnc-router");
assert(restoredBare.ok === true && restoredBare.snapshot.jobOverlay === null, "variant=assembly did not restore bare assembly");

const hiddenOverlayHash = encodeShareHash(extractShareState(cncDef, cncDef, "metric", { jobOverlayVisible: false }));
assert(hiddenOverlayHash === "#m=cnc-router&jobOverlay=0", `expected jobOverlay=0 hash, got "${hiddenOverlayHash}"`);
const restoredHidden = applyShareState(freshCfg, decodeShareHash(hiddenOverlayHash), "cnc-router");
assert(restoredHidden.ok === true && restoredHidden.jobOverlayVisible === false, "jobOverlay=0 did not restore hidden state");
cfg.resetMachine("cnc-router");

console.log(
  `Declarative .job.hxon overlays OK (10/10 job machines valid, ${totalOverlaySegments} 3D segments, ` +
    `${totalOverlayPoints} finite waypoints, bare-assembly toggle, live envelope diagnostics, URL variant/overlay persistence)`
);

// 10. Verify client-side Wasm-GC CAM post-processing across all 5 job kinds + out-of-envelope refusal
const CAM_EXPORT_SPECS = [
  { id: "cnc-router", variant: "mount-plate", format: "grbl", ext: "nc", marker: "G21 G90" },
  { id: "printer", variant: "calibration-cube", format: "klipper", ext: "gcode", marker: "START_PRINT" },
  { id: "foam-cutter", variant: "airfoil-cut", format: "xyuv", ext: "nc", marker: "U" },
  { id: "robot-welder", variant: "seam-weld", format: "urscript", ext: "script", marker: "def " },
  { id: "press-brake", variant: "u-channel", format: "bend-csv", ext: "csv", marker: "station,label,angle_deg" },
];

let totalCamLines = 0;
for (const spec of CAM_EXPORT_SPECS) {
  cfg.resetMachine(spec.id);
  const cam = cfg.exportCam(spec.id, spec.variant, "auto");
  assert(cam.ok === true, `${spec.id}: exportCam failed: ${cam.error}`);
  assert(cam.format === spec.format, `${spec.id}: expected CAM format "${spec.format}", got "${cam.format}"`);
  assert(cam.extension === spec.ext, `${spec.id}: expected extension "${spec.ext}", got "${cam.extension}"`);
  assert(cam.lineCount > 5, `${spec.id}: expected > 5 CAM lines, got ${cam.lineCount}`);
  assert(cam.estimatedCycleTimeSec > 0, `${spec.id}: expected positive estimatedCycleTimeSec`);
  assert(
    typeof cam.programText === "string" && cam.programText.includes(spec.marker),
    `${spec.id}: CAM programText missing "${spec.marker}"`
  );
  totalCamLines += cam.lineCount;
}

// Verify out-of-envelope refusal in configurator.wasm
assert(cfg.setAssemblyParam("press-brake", "bend_width", "600mm").ok === true, "press-brake shrink failed");
const camRefused = cfg.exportCam("press-brake", "u-channel", "auto");
assert(camRefused.ok === false, "expected exportCam to refuse out-of-envelope press-brake job");
assert(
  typeof camRefused.error === "string" && camRefused.error.includes("bendWidthMm"),
  `expected bendWidthMm refusal message, got ${JSON.stringify(camRefused.error)}`
);
cfg.resetMachine("press-brake");

console.log(
  `Client-side Wasm-GC CAM export OK (5/5 post-processors: GRBL, Klipper, XYUV, URScript, bend-CSV; ${totalCamLines} lines generated; out-of-envelope refusal verified)`
);

// Verify unified geometric mate solver (coaxial + planar face_to_face) inside configurator.wasm (Wasm-GC)
const geomAsm = `assembly "Wasm-GC Geometric Mate Check" #gm_wasm {
  length_unit = "mm"
  use "plate" { component = "parts/nema-mount-plate" version = "1.0.0" }
  component "Base Plate" #base {
    of = "plate"
    grounded = true
    x = 10mm
    y = -20mm
    z = 0mm
    set "thickness" { value = 24mm }
  }
  component "Mated Plate" #top {
    of = "plate"
    grounded = false
    x = 180mm
    y = 95mm
    z = 5mm
  }
  mate "FaceSeat" #m_seat {
    from = "base.mount_face"
    to = "top.base"
    kind = "planar"
    align = "face_to_face"
  }
  mate "BoreAlign" #m_bore {
    from = "base.mount_face"
    to = "top.base"
    kind = "coaxial"
  }
}`;
const geomRes = cfg.evaluateAssembly(geomAsm);
assert(geomRes.ok === true && geomRes.hasErrors === false, `Wasm-GC geometric mate solve failed: ${JSON.stringify(geomRes)}`);
assert(geomRes.freeDofs === 1, `expected freeDofs === 1 for planar+coaxial, got ${geomRes.freeDofs}`);
assert(geomRes.diagnostics.length === 0, `expected 0 diagnostics for planar+coaxial, got ${JSON.stringify(geomRes.diagnostics)}`);
assert(
  geomRes.movableOccurrences.length === 1 && geomRes.movableOccurrences[0] === "top",
  `expected movableOccurrences === ["top"], got ${JSON.stringify(geomRes.movableOccurrences)}`
);
const topEntry = geomRes.poses.find((p) => p.id === "top");
assert(topEntry && topEntry.pose.length === 12, "missing solved pose for #top");
assert(
  Math.abs(topEntry.pose[0] - 10) < 1e-3 &&
    Math.abs(topEntry.pose[1] - -20) < 1e-3 &&
    Math.abs(topEntry.pose[2] - 24) < 1e-3 &&
    Math.abs(topEntry.pose[11] - -1) < 1e-4,
  `unexpected #top pose in Wasm-GC: ${JSON.stringify(topEntry.pose)}`
);
console.log("Wasm-GC geometric mate solver OK (coaxial + planar face_to_face, freeDofs=1, 0 diagnostics, <1e-3mm residual)");

// Verify linear kinematic couplings (CoreXY A = X + Y, B = X - Y & Dual-Z sync) inside configurator.wasm (Wasm-GC)
const coupledAsm = `assembly "Wasm-GC Coupled Joints Check" #cpl_wasm {
  length_unit = "mm"
  use "plate" { component = "parts/nema-mount-plate" version = "1.0.0" }
  component "Frame" #frame { of = "plate" x = 0mm y = 0mm z = 0mm }
  component "X Axis" #x_axis { of = "plate" }
  component "Y Axis" #y_axis { of = "plate" }
  component "Belt A" #belt_a { of = "plate" }
  component "Belt B" #belt_b { of = "plate" }
  component "Z Left" #z_left { of = "plate" }
  component "Z Right" #z_right { of = "plate" }

  mate "X" #j_x { from = "frame.mount_face" to = "x_axis.base" kind = "prismatic" axis = "x" min = 0mm max = 200mm value = 0mm }
  mate "Y" #j_y { from = "frame.mount_face" to = "y_axis.base" kind = "prismatic" axis = "y" min = 0mm max = 200mm value = 0mm }
  mate "Belt A" #j_a { from = "frame.mount_face" to = "belt_a.base" kind = "prismatic" axis = "x" min = -400mm max = 400mm value = 0mm }
  mate "Belt B" #j_b { from = "frame.mount_face" to = "belt_b.base" kind = "prismatic" axis = "x" min = -400mm max = 400mm value = 0mm }
  mate "Z Left" #j_z_left { from = "frame.mount_face" to = "z_left.base" kind = "prismatic" axis = "z" min = 0mm max = 100mm value = 0mm }
  mate "Z Right" #j_z_right { from = "frame.mount_face" to = "z_right.base" kind = "prismatic" axis = "z" min = 0mm max = 100mm value = 0mm }

  couple "CoreXY A" #c_a {
    driven = #j_a
    term { joint = #j_x ratio = 1.0 }
    term { joint = #j_y ratio = 1.0 }
  }
  couple "CoreXY B" #c_b {
    driven = #j_b
    term { joint = #j_x ratio = 1.0 }
    term { joint = #j_y ratio = -1.0 }
  }
  couple "Dual Z" #c_z {
    driven = #j_z_right
    driver = #j_z_left
    ratio = 1.0
  }
}`;
const cplRes = cfg.evaluateAssembly(coupledAsm, { j_x: 30, j_y: 10, j_z_left: 40 });
assert(cplRes.ok === true && cplRes.hasErrors === false, `Wasm-GC coupled joint eval failed: ${JSON.stringify(cplRes)}`);
assert(Array.isArray(cplRes.couples) && cplRes.couples.length === 3, `expected 3 couples, got ${JSON.stringify(cplRes.couples)}`);
const jByKey = Object.fromEntries(cplRes.joints.map((j) => [j.key, j]));
assert(Math.abs(jByKey.j_a.value - 40) < 1e-6 && jByKey.j_a.coupled === true, `expected j_a=40 coupled, got ${JSON.stringify(jByKey.j_a)}`);
assert(Math.abs(jByKey.j_b.value - 20) < 1e-6 && jByKey.j_b.coupled === true, `expected j_b=20 coupled, got ${JSON.stringify(jByKey.j_b)}`);
assert(Math.abs(jByKey.j_z_right.value - 40) < 1e-6 && jByKey.j_z_right.coupled === true, `expected j_z_right=40 coupled, got ${JSON.stringify(jByKey.j_z_right)}`);
const pById = Object.fromEntries(cplRes.poses.map((p) => [p.id, p.pose]));
assert(Math.abs(pById.belt_a[0] - 40) < 1e-4, `expected belt_a ox=40, got ${pById.belt_a[0]}`);
assert(Math.abs(pById.belt_b[0] - 20) < 1e-4, `expected belt_b ox=20, got ${pById.belt_b[0]}`);
assert(Math.abs(pById.z_right[2] - 58) < 1e-4, `expected z_right oz=58, got ${pById.z_right[2]}`);
console.log("Wasm-GC linear kinematic couplings OK (CoreXY A=X+Y / B=X-Y & Dual-Z sync live)");

// Section-plane equations: X/Y/Z, flip and mm offset about the bounds centre.
{
  const bounds = { min: [-10, 0, 0], max: [30, 20, 50] };
  assert(sectionOffsetMm(bounds, "z", 25) === 12.5, "25% of a 50mm Z span is +12.5mm");
  assert(sectionOffsetMm(bounds, "x", -50) === -20, "-50% of a 40mm X span is -20mm");
  for (const [i, axis] of ["x", "y", "z"].entries()) {
    const centre = (bounds.min[i] + bounds.max[i]) / 2;
    const above = [0, 0, 0];
    const below = [0, 0, 0];
    above[i] = centre + 3 + 1;
    below[i] = centre + 3 - 1;
    const plane = sectionPlane(axis, 3, bounds);
    assert(isClipped(above, plane) && !isClipped(below, plane), `section ${axis} must discard the side above`);
    const flipped = sectionPlane(axis, 3, bounds, true);
    assert(!isClipped(above, flipped) && isClipped(below, flipped), `flipped section ${axis} must discard below`);
    const frame = sectionFrameCorners(axis, 3, bounds);
    assert(frame.length === 4 && frame.every((c) => c[i] === centre + 3), `section ${axis} frame must lie on the plane`);
  }
  assert(sectionPlane(null, 0, bounds).join() === NO_CLIP_PLANE.join(), "no axis must clip nothing");

  // Triangle -> face -> op lookup on a hand-made geometry: faces of 2, 1 and 1 triangles.
  const geometry = {
    faceRanges: [
      { firstIndex: 0, indexCount: 6 },
      { firstIndex: 6, indexCount: 3 },
      { firstIndex: 9, indexCount: 3 },
    ],
    faceOpIds: [0, 2, 0],
  };
  assert([0, 1, 2, 3].map((t) => faceIndexOfTriangle(geometry.faceRanges, t)).join() === "0,0,1,2", "triangle->face");
  assert(faceIndexOfTriangle(geometry.faceRanges, 4) === -1, "triangle past the last face");
  assert(featureOfTriangle(geometry, [], 2).opIdx === 2, "triangle 2 belongs to op 2");
  assert(opIndexRanges(geometry, 0).length === 2, "op 0 owns two separate ranges");
  assert(opIndexRanges(geometry, 2)[0].firstIndex === 6, "op 2 range start");
}

// Part Lab: prefix-cached preview builds with FACE_OP_IDS on a filleted, shelled, drafted and chamfered part.
if (manifold) {
  const { presets } = cfg.listPartPresets();
  const tray = presets.find((p) => p.id === "finished-enclosure");
  assert(tray, "finished-enclosure preset missing");
  const flags = FEATURE_GRAPH_FLAGS.FACE_OP_IDS | FEATURE_GRAPH_FLAGS.LOD_PREVIEW;
  const build = (params, buildFlags = flags) => {
    const ev = cfg.evaluatePartHxon(tray.source, params);
    assert(ev.ok === true, `tray evaluate failed: ${ev.error}`);
    assert(ev.opFeatures.length === ev.program.ops.length, "one opFeatures entry per op");
    const res = manifold.executeFeatureGraph(ev.program, 0, { flags: buildFlags, useCache: true });
    return { ev, ...res };
  };
  manifold.clearPrefixCache();
  manifold.clearCache();
  const first = build(null);
  const tail = build({ chamfer: 2 });
  assert(tail.reusedOps > 0 && tail.reusedOps === tail.ev.program.ops.length - 1, `tail edit must reuse the prefix, reused ${tail.reusedOps}`);
  assert(tail.executedOps === 1, `tail edit must execute one op, executed ${tail.executedOps}`);
  for (const { geometry, ev } of [first, tail, build(null, FEATURE_GRAPH_FLAGS.FACE_OP_IDS | FEATURE_GRAPH_FLAGS.LOD_QUALITY)]) {
    assert(geometry.watertight === true, "tray must be watertight");
    assert(geometry.skippedBrepOps === 0, `tray must mesh every op, skipped ${geometry.skippedBrepOps}`);
    assert(geometry.faceRanges.length > 0 && geometry.faceOpIds.length === geometry.faceRanges.length, "faceOpIds match faceRanges");
    assert(geometry.faceOpIds.every((op) => op < ev.program.ops.length), "faceOpIds index program.ops");
    const covered = ev.program.ops.flatMap((_, op) => opIndexRanges(geometry, op));
    assert(covered.reduce((n, r) => n + r.indexCount, 0) === geometry.indices.length, "every triangle has an op");
  }

  // A ray straight down into the open tray hits the cavity floor made by the shell.
  const mesh = { geometry: tail.geometry, pose: null };
  const down = { origin: [1, 2, 200], direction: [0, 0, -1] };
  const hit = raycastMeshes([mesh], down);
  assert(hit, "ray into the tray must hit");
  const feature = featureOfTriangle(tail.geometry, tail.ev.opFeatures, hit.triangle);
  assert(feature.featureId === "cavity", `cavity floor must be #cavity, got ${feature.featureId}`);
  assert(featureBadgeText(feature) === "#cavity · Shell", featureBadgeText(feature));
  assert(tray.source.split("\n")[feature.line - 1].includes("#cavity"), "feature line must be the block header");
  // A section below the floor clips it, leaving the outside bottom face.
  const cut = sectionPlane("z", -12.5, tail.geometry.bounds);
  const under = raycastMeshes([mesh], down, cut);
  assert(under && under.point[2] < 1.5, `clipped ray must pass the floor, hit z=${under?.point[2]}`);
  // The viewport's camera ray through the canvas centre points along the view direction.
  const ray = cameraRay({ eye: [0, 0, 9], forward: [0, 0, -1], right: [1, 0, 0], up: [0, 1, 0] }, 50, 50, 100, 100);
  assert(ray.direction.join() === "0,0,-1", `centre ray direction ${ray.direction}`);

  console.log(
    `Part Lab inspection OK (tail edit reused ${tail.reusedOps}/${tail.ev.program.ops.length} ops in ${tail.compileMs.toFixed(1)}ms, ` +
      `${tail.geometry.faceRanges.length} attributed faces, 0 skipped ops, ray pick ${featureBadgeText(feature)}, section X/Y/Z math)`
  );
}

console.log(
  manifold
    ? "Wasm-GC + Manifold-WASM end-to-end checks PASSED (all 20 machines watertight, 10/10 .job.hxon overlays, CSG holes/cutouts, extrude/revolve profiles, units, formulas, 0-recompile FK joints, Binary STL export, shareable URL hash, BOM, lockfile, reset)"
    : "Wasm-GC end-to-end checks PASSED (--wasm-gc-only: all 20 machines pinned, 10/10 .job.hxon overlays, FeatureGraph programs, units, formulas, FK joints, shareable URL hash, BOM, lockfile, reset)"
);
