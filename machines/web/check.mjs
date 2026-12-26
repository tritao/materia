// End-to-end Node V8 Wasm-GC + Manifold-WASM verification for all 20 machines.
// Usage: node machines/web/check.mjs [path/to/configurator.wasm] [path/to/manifold-preview.wasm]
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { loadConfigurator, loadManifoldEngine } from "./site/runtime.js";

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

const argCfgPath = process.argv[2];
const argManifoldPath = process.argv[3];
const defaultCfgSite = fileURLToPath(new URL("site/configurator.wasm", import.meta.url));
const fallbackCfgBuild = fileURLToPath(new URL("build/configurator.wasm", import.meta.url));
const defaultManifoldSite = fileURLToPath(new URL("site/manifold-preview.wasm", import.meta.url));

const cfgPath = argCfgPath || (existsSync(defaultCfgSite) ? defaultCfgSite : fallbackCfgBuild);
const manifoldPath = argManifoldPath || defaultManifoldSite;

assert(existsSync(cfgPath), `configurator.wasm not found at ${cfgPath} (run ./machines/web/build.sh)`);
assert(existsSync(manifoldPath), `manifold-preview.wasm not found at ${manifoldPath} (run ./machines/web/build.sh)`);

const cfg = await loadConfigurator(readFileSync(cfgPath));
const manifold = await loadManifoldEngine(readFileSync(manifoldPath));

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

  const built = manifold.buildSceneMeshes(snap.previewScene, 32);
  assert(built.meshes.length === snap.previewScene.parts.length, `${entry.id}: every part must produce a Manifold mesh`);
  assert(built.stats.allWatertight === true, `${entry.id}: expected all parts watertight`);
  assert(built.stats.totalTriangles > 0 && built.stats.totalVertices > 0, `${entry.id}: expected non-empty triangle meshes`);

  for (const m of built.meshes) {
    assertMeshValid(m, `${entry.id}:${m.occurrenceId}`);
  }

  totalPrimitives += snap.previewScene.primitives.length;
  totalBomLines += snap.bom.length;
  totalParts += built.stats.partCount;
  totalWatertightParts += built.stats.watertightCount;
  totalTriangles += built.stats.totalTriangles;
  totalVertices += built.stats.totalVertices;
  totalCompileMs += built.stats.compileMs;
  totalCompiles += built.stats.compileCount;
  totalCacheHits += built.stats.cacheHits;
}

console.log(
  `Wasm-GC + Manifold catalog OK: 20/20 machines pinned ` +
    `(${totalParts}/${totalWatertightParts} watertight part meshes, ${totalTriangles.toLocaleString()} triangles, ` +
    `${totalVertices.toLocaleString()} vertices, ${totalCompiles} compiles / ${totalCacheHits} cache hits, ` +
    `${totalCompileMs.toFixed(1)}ms Manifold total, ${totalPrimitives} fallback solids, ${totalBomLines} BOM lines)`
);

// 2. Verify real CSG subtraction on .part.hxon parts (holes & cavity cutouts) + parameter edits update volume & bounds
const cncBefore = cfg.openMachine("cnc-router");
const cncMeshesBefore = manifold.buildSceneMeshes(cncBefore.previewScene, 32);
const plateBefore = cncMeshesBefore.meshes.find((m) => m.occurrenceId === "mount_plate");
assert(plateBefore, "cnc-router mount_plate Manifold mesh missing");
// Plate 110x90x18 = 178200 mm^3 minus pilot recess and 4 M5 counterbored through-holes!
assert(plateBefore.volume < 110 * 90 * 18 - 3000, `mount_plate expected real CSG holes subtracted, got vol=${plateBefore.volume}`);
assert(plateBefore.watertight === true, "mount_plate must be watertight");

const inchSnap = cfg.setParam("cnc-router", "mount_plate", "thickness", "1.5in");
assert(inchSnap.ok === true, `1.5in edit failed: ${inchSnap.error}`);
assert(Math.abs(findOccParam(inchSnap, "mount_plate", "thickness").value - 38.1) < 1e-3, "1.5in did not convert to 38.1mm");
assert(inchSnap.lockfile.status === "drifted", "expected drifted lockfile after param edit");
const cncMeshesAfter = manifold.buildSceneMeshes(inchSnap.previewScene, 32);
const plateAfter = cncMeshesAfter.meshes.find((m) => m.occurrenceId === "mount_plate");
assert(plateAfter && plateAfter.watertight, "updated mount_plate mesh must be watertight");
assert(plateAfter.volume > plateBefore.volume * 1.8, `expected mount_plate volume to grow after 18mm->38.1mm edit`);
assert(Math.abs(plateAfter.bounds.max[2] - plateAfter.bounds.min[2] - 38.1) < 1e-2, "updated mount_plate Z span must be 38.1mm");
// All OTHER unchanged cnc-router parts should be cache hits!
assert(cncMeshesAfter.stats.compileCount === 1, `expected only 1 part recompiled on single-part edit, got ${cncMeshesAfter.stats.compileCount}`);

// Verify xyz-stage frame width edit updates real Manifold mesh bounds & volume
const xyzBefore = cfg.openMachine("xyz-stage");
const xyzFrameBefore = manifold.buildSceneMeshes(xyzBefore.previewScene, 32).meshes.find((m) => m.occurrenceId === "frame");
assert(xyzFrameBefore, "xyz-stage frame mesh missing");
const mmSnap = cfg.setParam("xyz-stage", "frame", "width", "800mm");
assert(mmSnap.ok === true, `800mm edit failed: ${mmSnap.error}`);
assert(Math.abs(findOccParam(mmSnap, "frame", "width").value - 800.0) < 1e-3, "800mm edit mismatch");
const xyzFrameAfter = manifold.buildSceneMeshes(mmSnap.previewScene, 32).meshes.find((m) => m.occurrenceId === "frame");
assert(xyzFrameAfter && xyzFrameAfter.watertight, "updated xyz-stage frame must be watertight");
assert(xyzFrameAfter.volume !== xyzFrameBefore.volume, "expected xyz-stage frame volume to change after width edit");
const spanXBefore = xyzFrameBefore.bounds.max[0] - xyzFrameBefore.bounds.min[0];
const spanXAfter = xyzFrameAfter.bounds.max[0] - xyzFrameAfter.bounds.min[0];
assert(Math.abs(spanXAfter - spanXBefore) > 50, `expected xyz-stage frame X bounds to change (${spanXBefore} -> ${spanXAfter})`);

const wattSnap = cfg.setParam("sheet-router", "spindle", "powerW", "3000W");
assert(wattSnap.ok === true, `3000W edit failed: ${wattSnap.error}`);
assert(Math.abs(findOccParam(wattSnap, "spindle", "powerW").value - 3000.0) < 1e-3, "3000W edit mismatch");

const badUnit = cfg.setParam("xyz-stage", "frame", "width", "400W");
assert(badUnit.ok === false, "expected 400W on length param to be rejected");
assert(badUnit.error.includes("Incompatible unit"), `unexpected unit error: ${badUnit.error}`);

// 3. Top-level assembly param formula propagation -> rigid mate re-solving + pedestal mesh growth
const armBefore = cfg.openMachine("robot-arm");
const armBeforeZ = findOccPose(armBefore, "arm").oz;
const pedBefore = manifold.buildSceneMeshes(armBefore.previewScene, 32).meshes.find((m) => m.occurrenceId === "pedestal");
const armUpdated = cfg.setAssemblyParam("robot-arm", "pedestal_height", "900mm");
assert(armUpdated.ok === true, `setAssemblyParam failed: ${armUpdated.error}`);
const armAfterZ = findOccPose(armUpdated, "arm").oz;
assert(Math.abs(armAfterZ - armBeforeZ - 200.0) < 1e-3, `expected +200mm Z delta, got ${armAfterZ - armBeforeZ}`);
const pedAfter = manifold.buildSceneMeshes(armUpdated.previewScene, 32).meshes.find((m) => m.occurrenceId === "pedestal");
assert(pedAfter && pedAfter.watertight && pedAfter.volume > pedBefore.volume, "pedestal mesh did not grow after pedestal_height edit");

// 4. Live kinematic FK joint scrubbing: world transforms update with ZERO Manifold recompiles!
const psBefore = cfg.openMachine("picking-station");
const psMeshesBefore = manifold.buildSceneMeshes(psBefore.previewScene, 32);
const toteMesh = psMeshesBefore.meshes.find((m) => m.occurrenceId === "tote_shuttle");
assert(toteMesh && toteMesh.watertight, "picking-station tote mesh missing");
// Outer tote is 220x180x90 = 3,564,000 mm^3; cavity cutout removes 200x160x80 = 2,560,000 mm^3 -> ~1,004,000 mm^3!
assert(Math.abs(toteMesh.volume - 1004000) < 1000, `expected hollowed tote volume ~1,004,000 mm^3, got ${toteMesh.volume}`);

const toteBeforeX = findOccPose(psBefore, "tote_shuttle").ox;
const psMoved = cfg.setJointValue("picking-station", "j_tote_shuttle", 150);
assert(psMoved.ok === true, `picking-station joint failed: ${psMoved.error}`);
const toteAfterX = findOccPose(psMoved, "tote_shuttle").ox;
assert(Math.abs(toteAfterX - toteBeforeX - 150.0) < 1e-3, `expected +150mm X delta, got ${toteAfterX - toteBeforeX}`);
assert(psMoved.assemblySource === psBefore.assemblySource, "setJointValue must not modify assemblySource");
const psMeshesAfter = manifold.buildSceneMeshes(psMoved.previewScene, 32);
assert(psMeshesAfter.stats.compileCount === 0, `expected 0 Manifold recompiles on picking-station joint drag, got ${psMeshesAfter.stats.compileCount}`);
assert(psMeshesAfter.stats.cacheHits === psMeshesAfter.stats.partCount, "expected 100% cache hits on picking-station joint drag");

const mtBefore = cfg.openMachine("machine-tending");
manifold.buildSceneMeshes(mtBefore.previewScene, 32);
const drawerBeforeY = findOccPose(mtBefore, "tending_drawer").oy;
const mtMoved = cfg.setJointValue("machine-tending", "j_tending_drawer", 100);
assert(mtMoved.ok === true, `machine-tending joint failed: ${mtMoved.error}`);
const drawerAfterY = findOccPose(mtMoved, "tending_drawer").oy;
assert(Math.abs(drawerAfterY - drawerBeforeY - 100.0) < 1e-3, `expected +100mm Y delta, got ${drawerAfterY - drawerBeforeY}`);
assert(mtMoved.assemblySource === mtBefore.assemblySource, "setJointValue must not modify assemblySource");
const mtMeshesAfter = manifold.buildSceneMeshes(mtMoved.previewScene, 32);
assert(mtMeshesAfter.stats.compileCount === 0, `expected 0 Manifold recompiles on machine-tending joint drag, got ${mtMeshesAfter.stats.compileCount}`);
assert(mtMeshesAfter.stats.cacheHits === mtMeshesAfter.stats.partCount, "expected 100% cache hits on machine-tending joint drag");

// 5. Verify Extrude (with inner hole loop) & Revolve profile side-tables directly on manifold-preview.wasm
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
        opcode: 13,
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

// 6. Reset restores clean pinned lockfile & default parameters
const resetSnap = cfg.resetMachine("cnc-router");
assert(resetSnap.ok === true && resetSnap.lockfile.clean === true, "resetMachine did not restore pinned lockfile");
assert(Math.abs(findOccParam(resetSnap, "mount_plate", "thickness").value - 18.0) < 1e-3, "reset value mismatch");

console.log(
  "Wasm-GC + Manifold-WASM end-to-end checks PASSED (all 20 machines watertight, CSG holes/cutouts, extrude/revolve profiles, units, formulas, 0-recompile FK joints, BOM, lockfile, reset)"
);
