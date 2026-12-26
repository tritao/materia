// End-to-end Node V8 Wasm-GC smoke test for the 20-machine pure-data configurator.
// Usage: node machines/web/check.mjs [path/to/configurator.wasm]
import { existsSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { loadConfigurator } from "./site/runtime.js";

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

const argPath = process.argv[2];
const defaultSitePath = fileURLToPath(new URL("site/configurator.wasm", import.meta.url));
const fallbackBuildPath = fileURLToPath(new URL("build/configurator.wasm", import.meta.url));
const wasmPath = argPath || (existsSync(defaultSitePath) ? defaultSitePath : fallbackBuildPath);

assert(existsSync(wasmPath), `configurator.wasm not found at ${wasmPath} (run ./machines/web/build.sh)`);
const bytes = readFileSync(wasmPath);
const cfg = await loadConfigurator(bytes);

// 1. Verify all 20 machines load cleanly, pinned, with BOM, previewScene, and .assembly.hxon
const catalog = cfg.listMachines();
assert(catalog.ok === true, "listMachines failed");
assert(catalog.count === 20 && catalog.machines.length === 20, `expected 20 machines, got ${catalog.machines.length}`);

let totalPrimitives = 0;
let totalBomLines = 0;
for (const entry of catalog.machines) {
  assert(entry.lockfileStatus === "pinned", `${entry.id}: expected pinned lockfile, got ${entry.lockfileStatus}`);
  const snap = cfg.openMachine(entry.id);
  assert(snap.ok === true, `${entry.id}: openMachine failed: ${snap.error}`);
  const errors = snap.diagnostics.filter((d) => d.severity === "error");
  assert(errors.length === 0, `${entry.id}: unexpected errors: ${JSON.stringify(errors)}`);
  assert(snap.lockfile.clean === true, `${entry.id}: lockfile not clean`);
  assert(snap.bom.length >= 3, `${entry.id}: expected >= 3 BOM lines, got ${snap.bom.length}`);
  assert(snap.previewScene.primitives.length >= 3, `${entry.id}: expected >= 3 preview primitives`);
  assert(snap.assemblySource.includes("assembly "), `${entry.id}: invalid assemblySource`);
  totalPrimitives += snap.previewScene.primitives.length;
  totalBomLines += snap.bom.length;
}
console.log(
  `Wasm-GC catalog OK: 20/20 machines pinned (${totalPrimitives} preview solids, ${totalBomLines} total BOM lines)`
);

// 2. Typed physical unit edits ("1.5in", "800mm", "3000W") + dimension mismatch rejection ("400W" on length)
const inchSnap = cfg.setParam("cnc-router", "mount_plate", "thickness", "1.5in");
assert(inchSnap.ok === true, `1.5in edit failed: ${inchSnap.error}`);
assert(
  Math.abs(findOccParam(inchSnap, "mount_plate", "thickness").value - 38.1) < 1e-3,
  "1.5in did not convert to 38.1mm"
);
assert(inchSnap.lockfile.status === "drifted", "expected drifted lockfile after param edit");

const mmSnap = cfg.setParam("xyz-stage", "frame", "width", "800mm");
assert(mmSnap.ok === true, `800mm edit failed: ${mmSnap.error}`);
assert(Math.abs(findOccParam(mmSnap, "frame", "width").value - 800.0) < 1e-3, "800mm edit mismatch");

const wattSnap = cfg.setParam("sheet-router", "spindle", "powerW", "3000W");
assert(wattSnap.ok === true, `3000W edit failed: ${wattSnap.error}`);
assert(Math.abs(findOccParam(wattSnap, "spindle", "powerW").value - 3000.0) < 1e-3, "3000W edit mismatch");

const badUnit = cfg.setParam("xyz-stage", "frame", "width", "400W");
assert(badUnit.ok === false, "expected 400W on length param to be rejected");
assert(badUnit.error.includes("Incompatible unit"), `unexpected unit error: ${badUnit.error}`);

// 3. Top-level assembly param formula propagation -> rigid mate re-solving in previewScene
const armBefore = cfg.openMachine("robot-arm");
const armBeforeZ = findOccPose(armBefore, "arm").oz;
const armUpdated = cfg.setAssemblyParam("robot-arm", "pedestal_height", "900mm");
assert(armUpdated.ok === true, `setAssemblyParam failed: ${armUpdated.error}`);
const armAfterZ = findOccPose(armUpdated, "arm").oz;
assert(Math.abs(armAfterZ - armBeforeZ - 200.0) < 1e-3, `expected +200mm Z delta, got ${armAfterZ - armBeforeZ}`);

// 4. Live kinematic FK joint scrubbing on picking-station & machine-tending (without mutating assemblySource)
const psBefore = cfg.openMachine("picking-station");
const toteBeforeX = findOccPose(psBefore, "tote_shuttle").ox;
const psMoved = cfg.setJointValue("picking-station", "j_tote_shuttle", 150);
assert(psMoved.ok === true, `picking-station joint failed: ${psMoved.error}`);
const toteAfterX = findOccPose(psMoved, "tote_shuttle").ox;
assert(Math.abs(toteAfterX - toteBeforeX - 150.0) < 1e-3, `expected +150mm X delta, got ${toteAfterX - toteBeforeX}`);
assert(psMoved.assemblySource === psBefore.assemblySource, "setJointValue must not modify assemblySource");

const mtBefore = cfg.openMachine("machine-tending");
const drawerBeforeY = findOccPose(mtBefore, "tending_drawer").oy;
const mtMoved = cfg.setJointValue("machine-tending", "j_tending_drawer", 100);
assert(mtMoved.ok === true, `machine-tending joint failed: ${mtMoved.error}`);
const drawerAfterY = findOccPose(mtMoved, "tending_drawer").oy;
assert(
  Math.abs(drawerAfterY - drawerBeforeY - 100.0) < 1e-3,
  `expected +100mm Y delta, got ${drawerAfterY - drawerBeforeY}`
);
assert(mtMoved.assemblySource === mtBefore.assemblySource, "setJointValue must not modify assemblySource");

// 5. Reset restores clean pinned lockfile & default parameters
const resetSnap = cfg.resetMachine("cnc-router");
assert(resetSnap.ok === true && resetSnap.lockfile.clean === true, "resetMachine did not restore pinned lockfile");
assert(Math.abs(findOccParam(resetSnap, "mount_plate", "thickness").value - 18.0) < 1e-3, "reset value mismatch");

console.log("Wasm-GC end-to-end checks PASSED (units, formulas, FK joints, BOM, lockfile, reset)");
