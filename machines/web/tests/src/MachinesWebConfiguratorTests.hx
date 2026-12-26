import machines.web.ConfiguratorWasm;
import machines.web.MachineConfigurator;
import std.json.Json;
import std.json.JsonObject;
import std.json.JsonValue;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

/**
 * Pure-data Host + Wasm-GC test suite for the 20-machine web configurator (`machines/web/`).
 *
 * Exercises all 20 embedded ADR-006 machines, typed physical unit editing & mismatch rejection,
 * top-level `#id.field` assembly parameter propagation to mated occurrences & `previewScene`,
 * live kinematic joint FK on `picking-station` and `machine-tending`, unified BOM export,
 * lockfile drift/reset, and the JSON dispatch protocol.
 */
class MachinesWebConfiguratorTests {
  static function asObject(value:JsonValue):JsonObject {
    return switch value {
      case Object(o): o;
      default: throw new Exception('Expected JSON object, got $value');
    };
  }

  static function asList(value:JsonValue):Array<JsonValue> {
    return switch value {
      case List(items): items;
      default: throw new Exception('Expected JSON list, got $value');
    };
  }

  static function getBool(obj:JsonObject, key:String):Bool {
    final v = obj.bool(key);
    if (v == null) throw new Exception('Expected bool field "$key"');
    return v;
  }

  static function getString(obj:JsonObject, key:String):String {
    final v = obj.string(key);
    if (v == null) throw new Exception('Expected string field "$key"');
    return v;
  }

  static function getInt(obj:JsonObject, key:String):Int {
    final v = obj.int(key);
    if (v == null) throw new Exception('Expected int field "$key"');
    return v;
  }

  static function getFloat(obj:JsonObject, key:String):Float {
    final v = obj.number(key);
    if (v == null) throw new Exception('Expected float field "$key"');
    return v;
  }

  static function findOccurrencePose(snapshot:JsonObject, occId:String):JsonObject {
    final scene = asObject(snapshot.field("previewScene") ?? Null);
    final occs = asList(scene.field("occurrences") ?? Null);
    for (item in occs) {
      final o = asObject(item);
      if (getString(o, "id") == occId) {
        return asObject(o.field("pose") ?? Null);
      }
    }
    throw new Exception('Occurrence "$occId" not found in previewScene');
  }

  static function findOccParam(snapshot:JsonObject, occId:String, paramName:String):JsonObject {
    final paramsObj = asObject(snapshot.field("params") ?? Null);
    final occs = asList(paramsObj.field("occurrences") ?? Null);
    for (occItem in occs) {
      final occ = asObject(occItem);
      if (getString(occ, "id") != occId) continue;
      for (pItem in asList(occ.field("params") ?? Null)) {
        final p = asObject(pItem);
        if (getString(p, "name") == paramName) return p;
      }
    }
    throw new Exception('Parameter "$paramName" on #$occId not found');
  }

  static function testAllTwentyMachinesLoadPinnedWithBomAndPreview():Void {
    final cfg = MachineConfigurator.create().unwrap();
    final list = asObject(cfg.listMachines());
    Expect.that(getBool(list, "ok"));
    final machines = asList(list.field("machines") ?? Null);
    Expect.equal(machines.length, 20);

    for (entry in machines) {
      final m = asObject(entry);
      final id = getString(m, "id");
      Expect.equal(getString(m, "lockfileStatus"), "pinned");
      Expect.that(getInt(m, "occurrenceCount") >= 2);

      final snap = asObject(cfg.openMachine(id));
      Expect.that(getBool(snap, "ok"));

      // Zero errors in diagnostics
      final diags = asList(snap.field("diagnostics") ?? Null);
      for (d in diags) {
        Expect.that(getString(asObject(d), "severity") != "error");
      }

      // Lockfile clean & pinned
      final lock = asObject(snap.field("lockfile") ?? Null);
      Expect.that(getBool(lock, "clean"));
      Expect.equal(getString(lock, "status"), "pinned");
      Expect.equal(getInt(lock, "driftedCount"), 0);
      Expect.equal(getInt(lock, "brokenCount"), 0);

      // Non-empty BOM
      final bom = asList(snap.field("bom") ?? Null);
      Expect.that(bom.length >= 3);

      // Non-empty previewScene with valid primitives AND exact FeatureGraph part programs
      final scene = asObject(snap.field("previewScene") ?? Null);
      final primitives = asList(scene.field("primitives") ?? Null);
      Expect.that(primitives.length >= 3);
      final parts = asList(scene.field("parts") ?? Null);
      Expect.that(parts.length >= 2);
      for (partItem in parts) {
        final p = asObject(partItem);
        final ops = asList(p.field("ops") ?? Null);
        Expect.that(ops.length >= 1);
      }

      // Verify CNC router mount_plate lowers its real CSG hole ops (1 box + 1 pilot + 4 counterbored holes = 10 ops)
      if (id == "cnc-router") {
        var foundPlateOps = 0;
        for (partItem in parts) {
          final p = asObject(partItem);
          if (getString(p, "occurrenceId") == "mount_plate") {
            foundPlateOps = asList(p.field("ops") ?? Null).length;
          }
        }
        Expect.equal(foundPlateOps, 10);
      }

      // Verify picking-station tote_shuttle lowers real CSG cut ops (outer box + cavity box + cut = 3 ops)
      if (id == "picking-station") {
        var foundToteOps = 0;
        for (partItem in parts) {
          final p = asObject(partItem);
          if (getString(p, "occurrenceId") == "tote_shuttle") {
            foundToteOps = asList(p.field("ops") ?? Null).length;
          }
        }
        Expect.equal(foundToteOps, 3);
      }

      // Non-empty valid assemblySource
      final source = getString(snap, "assemblySource");
      Expect.that(source.contains("assembly "));

      // Verify sub-assembly expansion renders nested robot children for robot-welder & machine-tending
      if (id == "machine-tending") {
        final armPose = findOccurrencePose(snap, "robot_arm_unit/arm");
        Expect.that(getFloat(armPose, "oz") > 600.0);
      }
      if (id == "robot-welder") {
        final armPose = findOccurrencePose(snap, "robot_unit/arm");
        Expect.that(getFloat(armPose, "oz") > 600.0);
      }
    }
  }

  static function testTypedUnitEditsAndDimensionMismatchRejection():Void {
    final cfg = MachineConfigurator.create().unwrap();

    // 1. Edit length in inches ("1.5in" == 38.1mm) on cnc-router mount_plate.thickness
    final inchEdit = asObject(cfg.setParam("cnc-router", "mount_plate", "thickness", "1.5in"));
    Expect.that(getBool(inchEdit, "ok"));
    final thicknessParam = findOccParam(inchEdit, "mount_plate", "thickness");
    Expect.that(Math.abs(getFloat(thicknessParam, "value") - 38.1) < 1e-3);
    // Lockfile now reports BlueprintDrift
    final lockAfter = asObject(inchEdit.field("lockfile") ?? Null);
    Expect.that(!getBool(lockAfter, "clean"));
    Expect.equal(getString(lockAfter, "status"), "drifted");

    // 2. Edit length in millimetres ("800mm") on xyz-stage frame.width
    final mmEdit = asObject(cfg.setParam("xyz-stage", "frame", "width", "800mm"));
    Expect.that(getBool(mmEdit, "ok"));
    Expect.that(Math.abs(getFloat(findOccParam(mmEdit, "frame", "width"), "value") - 800.0) < 1e-3);

    // 3. Edit power in watts ("3000W") on sheet-router spindle.powerW and ("200W") on cabinet-assembly assembly param drive_power
    final wattEdit = asObject(cfg.setParam("sheet-router", "spindle", "powerW", "3000W"));
    Expect.that(getBool(wattEdit, "ok"));
    Expect.that(Math.abs(getFloat(findOccParam(wattEdit, "spindle", "powerW"), "value") - 3000.0) < 1e-3);

    final asmWattEdit = asObject(cfg.setAssemblyParam("cabinet-assembly", "drive_power", "200W"));
    Expect.that(getBool(asmWattEdit, "ok"));
    Expect.that(Math.abs(getFloat(findOccParam(asmWattEdit, "drive_x", "power"), "value") - 200.0) < 1e-3);

    // 4. Reject dimension mismatch ("400W" on a length parameter)
    final badUnit = asObject(cfg.setParam("xyz-stage", "frame", "width", "400W"));
    Expect.that(!getBool(badUnit, "ok"));
    final errMsg = getString(badUnit, "error");
    Expect.that(errMsg.contains("Incompatible unit"));

    // Session state remains intact after rejected edit (still 800mm)
    final stillGood = asObject(cfg.openMachine("xyz-stage"));
    Expect.that(Math.abs(getFloat(findOccParam(stillGood, "frame", "width"), "value") - 800.0) < 1e-3);

    // 5. Reset restores defaults and clean pinned lockfile
    final resetSnap = asObject(cfg.resetMachine("cnc-router"));
    Expect.that(getBool(resetSnap, "ok"));
    Expect.that(getBool(asObject(resetSnap.field("lockfile") ?? Null), "clean"));
    Expect.that(Math.abs(getFloat(findOccParam(resetSnap, "mount_plate", "thickness"), "value") - 18.0) < 1e-3);
  }

  static function testAssemblyParamFormulaPropagationAndMatedPoses():Void {
    final cfg = MachineConfigurator.create().unwrap();

    // In machines/robot-arm, top-level param `pedestal_height` (#p_pedestal_height) drives pedestal height,
    // which moves `pedestal.top_flange`, which rigid-mate-solves `arm` and `gripper` upward by the exact delta!
    final before = asObject(cfg.openMachine("robot-arm"));
    final armBeforeZ = getFloat(findOccurrencePose(before, "arm"), "oz");
    final gripperBeforeZ = getFloat(findOccurrencePose(before, "gripper"), "oz");

    final updated = asObject(cfg.setAssemblyParam("robot-arm", "pedestal_height", "900mm"));
    Expect.that(getBool(updated, "ok"));
    final armAfterZ = getFloat(findOccurrencePose(updated, "arm"), "oz");
    final gripperAfterZ = getFloat(findOccurrencePose(updated, "gripper"), "oz");

    Expect.that(Math.abs((armAfterZ - armBeforeZ) - 200.0) < 1e-3);
    Expect.that(Math.abs((gripperAfterZ - gripperBeforeZ) - 200.0) < 1e-3);

    // Also test dimension mismatch rejection on top-level assembly param
    final badAsmParam = asObject(cfg.setAssemblyParam("robot-arm", "pedestal_height", "500W"));
    Expect.that(!getBool(badAsmParam, "ok"));
  }

  static function testLiveKinematicJointScrubbing():Void {
    final cfg = MachineConfigurator.create().unwrap();

    // 1. picking-station: j_tote_shuttle = 150mm along +X
    final psBefore = asObject(cfg.openMachine("picking-station"));
    final psSourceBefore = getString(psBefore, "assemblySource");
    final toteBeforeX = getFloat(findOccurrencePose(psBefore, "tote_shuttle"), "ox");
    final toteBeforeZ = getFloat(findOccurrencePose(psBefore, "tote_shuttle"), "oz");

    final psMoved = asObject(cfg.setJointValue("picking-station", "j_tote_shuttle", 150.0));
    Expect.that(getBool(psMoved, "ok"));
    final toteAfterX = getFloat(findOccurrencePose(psMoved, "tote_shuttle"), "ox");
    final toteAfterZ = getFloat(findOccurrencePose(psMoved, "tote_shuttle"), "oz");
    Expect.that(Math.abs((toteAfterX - toteBeforeX) - 150.0) < 1e-3);
    Expect.that(Math.abs(toteAfterZ - toteBeforeZ) < 1e-3);
    // Live joint FK does NOT mutate .assembly.hxon source
    Expect.equal(getString(psMoved, "assemblySource"), psSourceBefore);

    // Over-limit joint value is rejected cleanly
    final psOver = asObject(cfg.setJointValue("picking-station", "j_tote_shuttle", 300.0));
    Expect.that(!getBool(psOver, "ok"));

    // 2. machine-tending: j_tending_drawer = 100mm along +Y
    final mtBefore = asObject(cfg.openMachine("machine-tending"));
    final mtSourceBefore = getString(mtBefore, "assemblySource");
    final drawerBeforeY = getFloat(findOccurrencePose(mtBefore, "tending_drawer"), "oy");
    final drawerBeforeZ = getFloat(findOccurrencePose(mtBefore, "tending_drawer"), "oz");

    final mtMoved = asObject(cfg.setJointValue("machine-tending", "j_tending_drawer", 100.0));
    Expect.that(getBool(mtMoved, "ok"));
    final drawerAfterY = getFloat(findOccurrencePose(mtMoved, "tending_drawer"), "oy");
    final drawerAfterZ = getFloat(findOccurrencePose(mtMoved, "tending_drawer"), "oz");
    Expect.that(Math.abs((drawerAfterY - drawerBeforeY) - 100.0) < 1e-3);
    Expect.that(Math.abs(drawerAfterZ - drawerBeforeZ) < 1e-3);
    Expect.equal(getString(mtMoved, "assemblySource"), mtSourceBefore);
  }

  static function testWasmJsonDispatchRoundTrip():Void {
    final cfg = MachineConfigurator.create().unwrap();

    final listRes = asObject(ConfiguratorWasm.dispatchJson(cfg, '{"op":"listMachines"}'));
    Expect.that(getBool(listRes, "ok"));
    Expect.equal(getInt(listRes, "count"), 20);

    final openRes = asObject(ConfiguratorWasm.dispatchJson(cfg, '{"op":"openMachine","machineId":"picking-station"}'));
    Expect.that(getBool(openRes, "ok"));
    final joints = asList(openRes.field("joints") ?? Null);
    Expect.equal(joints.length, 1);

    final jointRes = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"setJointValue","machineId":"picking-station","jointKey":"j_tote_shuttle","value":150}'));
    Expect.that(getBool(jointRes, "ok"));
    final encoded = Json.print(Object(jointRes));
    Expect.that(encoded.contains('"j_tote_shuttle"'));

    final badOp = asObject(ConfiguratorWasm.dispatchJson(cfg, '{"op":"nonexistent"}'));
    Expect.that(!getBool(badOp, "ok"));
  }

  static function main():Int {
    return TestRun.run([
      new TestCase("allTwentyMachinesLoadPinnedWithBomAndPreview", testAllTwentyMachinesLoadPinnedWithBomAndPreview),
      new TestCase("typedUnitEditsAndDimensionMismatchRejection", testTypedUnitEditsAndDimensionMismatchRejection),
      new TestCase("assemblyParamFormulaPropagationAndMatedPoses", testAssemblyParamFormulaPropagationAndMatedPoses),
      new TestCase("liveKinematicJointScrubbing", testLiveKinematicJointScrubbing),
      new TestCase("wasmJsonDispatchRoundTrip", testWasmJsonDispatchRoundTrip)
    ]);
  }
}
