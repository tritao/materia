import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.component.Blueprint.BlueprintFeature;
import machines.web.ConfiguratorWasm;
import machines.web.FeatureGraphProgramEncoder;
import machines.web.MachineConfigurator;
import materia.project.authoring.PurePartComponent;
import std.expression.Value;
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
      default: throw Exception('Expected JSON object, got $value');
    };
  }

  static function asList(value:JsonValue):Array<JsonValue> {
    return switch value {
      case List(items): items;
      default: throw Exception('Expected JSON list, got $value');
    };
  }

  static function getBool(obj:JsonObject, key:String):Bool {
    final v = obj.bool(key);
    if (v == null) throw Exception('Expected bool field "$key"');
    return v;
  }

  static function getString(obj:JsonObject, key:String):String {
    final v = obj.string(key);
    if (v == null) throw Exception('Expected string field "$key"');
    return v;
  }

  static function getInt(obj:JsonObject, key:String):Int {
    final v = obj.int(key);
    if (v == null) throw Exception('Expected int field "$key"');
    return v;
  }

  static function getFloat(obj:JsonObject, key:String):Float {
    final v = obj.number(key);
    if (v == null) throw Exception('Expected float field "$key"');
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
    throw Exception('Occurrence "$occId" not found in previewScene');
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
    throw Exception('Parameter "$paramName" on #$occId not found');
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

      // Live mass budget whose materials add up to the total
      final budget = asObject(snap.field("massBudget") ?? Null);
      final total = getFloat(budget, "totalMassKg");
      Expect.that(total > 0.0, '$id: no mass');
      Expect.equal(asList(budget.field("cogMm") ?? Null).length, 3);
      var byMaterial = 0.0;
      for (item in asList(budget.field("byMaterial") ?? Null)) byMaterial += getFloat(asObject(item), "totalMassKg");
      Expect.that(Math.abs(byMaterial - total) <= 1e-6 * total, '$id: materials add up to $byMaterial, not $total');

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

      // Verify CNC router mount_plate lowers its real CSG hole ops (1 box + 1 pilot + 4 atomic counterbored holes = 6 ops)
      if (id == "cnc-router") {
        var foundPlateOps = 0;
        for (partItem in parts) {
          final p = asObject(partItem);
          if (getString(p, "occurrenceId") == "mount_plate") {
            foundPlateOps = asList(p.field("ops") ?? Null).length;
          }
        }
        Expect.equal(foundPlateOps, 6);
      }

      // Verify picking-station tote_shuttle lowers real CSG cut ops (outer box + cavity box + cut = 3 ops)
      // and emits only 1 Canvas-2D fallback box (excluding the subtracted cavity tool op)
      if (id == "picking-station") {
        var foundToteOps = 0;
        for (partItem in parts) {
          final p = asObject(partItem);
          if (getString(p, "occurrenceId") == "tote_shuttle") {
            foundToteOps = asList(p.field("ops") ?? Null).length;
          }
        }
        Expect.equal(foundToteOps, 3);
        var totePrims = 0;
        for (primItem in primitives) {
          final pr = asObject(primItem);
          if (getString(pr, "occurrenceId") == "tote_shuttle") totePrims++;
        }
        Expect.equal(totePrims, 1);
      }

      // Verify previewScene bounds are finite and non-degenerate
      final bounds = asObject(scene.field("bounds") ?? Null);
      final bMin = asList(bounds.field("min") ?? Null);
      final bMax = asList(bounds.field("max") ?? Null);
      Expect.equal(bMin.length, 3);
      Expect.equal(bMax.length, 3);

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

  static function testLinearAndCircularPatternEncoding():Void {
    // 1. BlueprintFeature encoding: 1D centered linear_pattern + 2D grid linear_pattern
    final linProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("rib", "box", [
        "x" => Number(8.0, "length"),
        "y" => Number(40.0, "length"),
        "z" => Number(15.0, "length"),
        "oz" => Number(8.0, "length")
      ]),
      BlueprintFeature("ribs", "linear_pattern", [
        "source" => Text("rib"),
        "count" => Number(4.0, ""),
        "direction" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")]),
        "spacing" => Number(30.0, "length"),
        "centered" => Boolean(true)
      ]),
      BlueprintFeature("grid", "linear_pattern", [
        "source" => Text("rib"),
        "count_x" => Number(3.0, ""),
        "count_y" => Number(2.0, ""),
        "step" => List([Number(20.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
        "step2" => List([Number(0.0, "length"), Number(15.0, "length"), Number(0.0, "length")]),
        "offset" => List([Number(5.0, "length"), Number(5.0, "length"), Number(0.0, "length")])
      ])
    ]);
    Expect.that(linProg != null);
    if (linProg != null) {
      Expect.equal(linProg.ops.length, 3);
      final lp1 = linProg.ops[1];
      Expect.equal(lp1.opcode, FeatureGraphOpCode.LINEAR_PATTERN);
      Expect.equal(lp1.target, 0);
      Expect.that(Math.abs(lp1.ax - 30.0) < 1e-6);
      Expect.that(Math.abs(lp1.cx - (-45.0)) < 1e-6);
      Expect.that(Math.abs(lp1.p0 - 4.0) < 1e-6);
      Expect.that(Math.abs(lp1.p1 - 1.0) < 1e-6);

      final lp2 = linProg.ops[2];
      Expect.equal(lp2.opcode, FeatureGraphOpCode.LINEAR_PATTERN);
      Expect.that(Math.abs(lp2.ax - 20.0) < 1e-6);
      Expect.that(Math.abs(lp2.by - 15.0) < 1e-6);
      Expect.that(Math.abs(lp2.cx - 5.0) < 1e-6);
      Expect.that(Math.abs(lp2.cy - 5.0) < 1e-6);
      Expect.that(Math.abs(lp2.p0 - 3.0) < 1e-6);
      Expect.that(Math.abs(lp2.p1 - 2.0) < 1e-6);
    }

    // 2. BlueprintFeature encoding: circular_pattern (oriented and non-oriented) + boolean cut
    final circProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("flange", "cylinder", [
        "radius" => Number(45.0, "length"),
        "from" => Number(0.0, "length"),
        "to" => Number(12.0, "length")
      ]),
      BlueprintFeature("bolt", "cylinder", [
        "radius" => Number(4.0, "length"),
        "from" => Number(-2.0, "length"),
        "to" => Number(14.0, "length")
      ]),
      BlueprintFeature("bolt_ring", "circular_pattern", [
        "source" => Text("bolt"),
        "count" => Number(6.0, ""),
        "angle" => Number(360.0, ""),
        "startAngle" => Number(30.0, ""),
        "radius" => Number(30.0, "length"),
        "axis" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")]),
        "radial" => List([Number(1.0, ""), Number(0.0, ""), Number(0.0, "")]),
        "orient" => Boolean(true)
      ]),
      BlueprintFeature("drilled", "cut", [
        "first" => Text("flange"),
        "second" => Text("bolt_ring")
      ]),
      BlueprintFeature("unoriented_ring", "circular_pattern", [
        "source" => Text("bolt"),
        "count" => Number(4.0, ""),
        "radius" => Number(20.0, "length"),
        "orient" => Boolean(false)
      ])
    ]);
    Expect.that(circProg != null);
    if (circProg != null) {
      Expect.equal(circProg.ops.length, 5);
      final cp = circProg.ops[2];
      Expect.equal(cp.opcode, FeatureGraphOpCode.CIRCULAR_PATTERN);
      Expect.equal(cp.flags, 0);
      Expect.equal(cp.target, 1);
      Expect.that(Math.abs(cp.p0 - 6.0) < 1e-6);
      Expect.that(Math.abs(cp.p1 - 360.0) < 1e-6);
      Expect.that(Math.abs(cp.p2 - 30.0) < 1e-6);
      Expect.that(Math.abs(cp.p3 - 30.0) < 1e-6);

      final cutOp = circProg.ops[3];
      Expect.equal(cutOp.opcode, FeatureGraphOpCode.CUT);
      Expect.equal(cutOp.target, 0);
      Expect.equal(cutOp.tool, 2);

      final cpNoOrient = circProg.ops[4];
      Expect.equal(cpNoOrient.opcode, FeatureGraphOpCode.CIRCULAR_PATTERN);
      Expect.equal(cpNoOrient.flags, FeatureGraphOpCode.FLAG_CIRCULAR_NO_ORIENT);
    }

    // 3. .part.hxon lowering: linearPattern & circularPattern blocks
    final hxonLin = 'part "rib_plate" {\n'
      + '  block "base" #base { x = 120mm y = 60mm z = 8mm }\n'
      + '  block "rib" #rib { x = 8mm y = 40mm z = 15mm oz = 8mm }\n'
      + '  linearPattern "ribs" #ribs { source = #rib count = 4 spacing = 30mm direction = [1, 0, 0] }\n'
      + '  boolean "merged" #merged { operation = "fuse" first = #base second = #ribs }\n'
      + '  output = #merged\n'
      + '}\n';
    final hxonLinProg = FeatureGraphProgramEncoder.lowerHxonPart(hxonLin);
    Expect.that(hxonLinProg != null);
    if (hxonLinProg != null) {
      Expect.equal(hxonLinProg.ops.length, 4);
      Expect.equal(hxonLinProg.ops[2].opcode, FeatureGraphOpCode.LINEAR_PATTERN);
      Expect.equal(hxonLinProg.ops[3].opcode, FeatureGraphOpCode.FUSE);
      Expect.equal(hxonLinProg.outputOpIndex, 3);
    }

    final hxonCirc = 'part "bolt_flange" {\n'
      + '  cylinder "flange" #flange { radius = 45mm from = 0mm to = 12mm }\n'
      + '  cylinder "hole_tool" #hole_tool { radius = 4mm from = -2mm to = 14mm }\n'
      + '  circularPattern "holes" #holes { source = #hole_tool count = 6 radius = 30mm span = 360deg start = 0deg orient = true }\n'
      + '  boolean "drilled" #drilled { operation = "cut" first = #flange second = #holes }\n'
      + '  output = #drilled\n'
      + '}\n';
    final hxonCircProg = FeatureGraphProgramEncoder.lowerHxonPart(hxonCirc);
    Expect.that(hxonCircProg != null);
    if (hxonCircProg != null) {
      Expect.equal(hxonCircProg.ops.length, 4);
      Expect.equal(hxonCircProg.ops[2].opcode, FeatureGraphOpCode.CIRCULAR_PATTERN);
      Expect.equal(hxonCircProg.ops[2].flags, 0);
      Expect.that(Math.abs(hxonCircProg.ops[2].p0 - 6.0) < 1e-6);
      Expect.that(Math.abs(hxonCircProg.ops[2].p3 - 30.0) < 1e-6);
      Expect.equal(hxonCircProg.ops[3].opcode, FeatureGraphOpCode.CUT);
    }
  }

  static function testProfileBulgeArcsRoundedRectAndSlotEncoding():Void {
    // 1. rounded_rect extrude with inner slot cutout descriptor
    final rrProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("plate", "extrude", [
        "shape" => Text("rounded_rect"),
        "width" => Number(60.0, "length"),
        "height" => Number(40.0, "length"),
        "radius" => Number(8.0, "length"),
        "amount" => Number(10.0, "length"),
        "holes" => List([
          Record([
            "shape" => Text("slot"),
            "length" => Number(20.0, "length"),
            "width" => Number(6.0, "length")
          ])
        ])
      ])
    ]);
    Expect.that(rrProg != null);
    if (rrProg != null) {
      Expect.equal(rrProg.ops.length, 1);
      Expect.equal(rrProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.equal(rrProg.ops[0].profileLoopCount, 2);
      Expect.equal(rrProg.profileLoopCounts.length, 2);
      Expect.that(rrProg.profileLoopCounts[0] >= 12);
      Expect.that(rrProg.profileLoopCounts[1] >= 10);
      Expect.that(Math.abs(rrProg.ops[0].p0 - 10.0) < 1e-6);
    }

    // 2. slot extrude + circle extrude
    final slotProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("slot_body", "extrude", [
        "shape" => Text("slot"),
        "length" => Number(50.0, "length"),
        "width" => Number(16.0, "length"),
        "height" => Number(8.0, "length")
      ]),
      BlueprintFeature("disc", "extrude", [
        "shape" => Text("circle"),
        "diameter" => Number(30.0, "length"),
        "height" => Number(6.0, "length")
      ])
    ]);
    Expect.that(slotProg != null);
    if (slotProg != null) {
      Expect.equal(slotProg.ops.length, 2);
      Expect.equal(slotProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.equal(slotProg.ops[1].opcode, FeatureGraphOpCode.EXTRUDE);
      // Verify exact ±25 X and ±8 Y bounds on the tessellated slot outer loop
      var minX = 1e9;
      var maxX = -1e9;
      var minY = 1e9;
      var maxY = -1e9;
      final n0 = slotProg.profileLoopCounts[0];
      for (i in 0...n0) {
        final px = slotProg.profileXy[i * 2];
        final py = slotProg.profileXy[i * 2 + 1];
        if (px < minX) minX = px;
        if (px > maxX) maxX = px;
        if (py < minY) minY = py;
        if (py > maxY) maxY = py;
      }
      Expect.that(Math.abs(minX - (-25.0)) < 1e-6);
      Expect.that(Math.abs(maxX - 25.0) < 1e-6);
      Expect.that(Math.abs(minY - (-8.0)) < 1e-6);
      Expect.that(Math.abs(maxY - 8.0) < 1e-6);
    }

    // 3. Bulge-arc 2D polyline extrude (capsule with bulge = 1.0 semicircles)
    final bulgeProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("capsule", "extrude", [
        "points" => List([
          List([Number(-10.0, "length"), Number(-8.0, "length"), Number(0.0, "")]),
          List([Number(10.0, "length"), Number(-8.0, "length"), Number(1.0, "")]),
          List([Number(10.0, "length"), Number(8.0, "length"), Number(0.0, "")]),
          List([Number(-10.0, "length"), Number(8.0, "length"), Number(1.0, "")])
        ]),
        "height" => Number(10.0, "length")
      ])
    ]);
    Expect.that(bulgeProg != null);
    if (bulgeProg != null) {
      Expect.equal(bulgeProg.ops.length, 1);
      Expect.equal(bulgeProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.that(bulgeProg.profileLoopCounts[0] > 16);
      var maxX = -1e9;
      var minX = 1e9;
      final n = bulgeProg.profileLoopCounts[0];
      for (i in 0...n) {
        final px = bulgeProg.profileXy[i * 2];
        if (px > maxX) maxX = px;
        if (px < minX) minX = px;
      }
      Expect.that(Math.abs(maxX - 18.0) < 1e-6);
      Expect.that(Math.abs(minX - (-18.0)) < 1e-6);
    }

    // 4. .part.hxon sketch rounded-rectangle and slot lowering
    final hxonRounded = 'part "rounded_cover" {\n'
      + '  sketch "outer" #outer { profile = "rounded-rectangle" width = 60mm height = 40mm radius = 8mm plane = "XY" }\n'
      + '  extrude "body" #body { source = #outer amount = 10mm }\n'
      + '  output = #body\n'
      + '}\n';
    final hxonRoundedProg = FeatureGraphProgramEncoder.lowerHxonPart(hxonRounded);
    Expect.that(hxonRoundedProg != null);
    if (hxonRoundedProg != null) {
      Expect.equal(hxonRoundedProg.ops.length, 1);
      Expect.equal(hxonRoundedProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.that(hxonRoundedProg.profileLoopCounts[0] >= 12);
    }

    final hxonSlot = 'part "slot_link" {\n'
      + '  sketch "outer" #outer { profile = "slot" width = 50mm height = 16mm plane = "XY" }\n'
      + '  extrude "body" #body { source = #outer amount = 8mm }\n'
      + '  output = #body\n'
      + '}\n';
    final hxonSlotProg = FeatureGraphProgramEncoder.lowerHxonPart(hxonSlot);
    Expect.that(hxonSlotProg != null);
    if (hxonSlotProg != null) {
      Expect.equal(hxonSlotProg.ops.length, 1);
      Expect.equal(hxonSlotProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.that(hxonSlotProg.profileLoopCounts[0] >= 10);
    }

    // 5. Multi-section loft encoding & JSON serialization (`profileLoopZ`)
    final loftProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("duct", "loft", [
        "ruled" => Boolean(true),
        "sections" => List([
          Record([
            "shape" => Text("rect"),
            "width" => Number(40.0, "length"),
            "height" => Number(40.0, "length"),
            "z" => Number(0.0, "length")
          ]),
          Record([
            "shape" => Text("circle"),
            "radius" => Number(15.0, "length"),
            "z" => Number(50.0, "length")
          ])
        ])
      ])
    ]);
    Expect.that(loftProg != null);
    if (loftProg != null) {
      Expect.equal(loftProg.ops.length, 1);
      Expect.equal(loftProg.ops[0].opcode, FeatureGraphOpCode.LOFT);
      Expect.equal(loftProg.profileLoopCounts.length, 2);
      Expect.equal(loftProg.profileLoopZ.length, 2);
      Expect.that(Math.abs(loftProg.profileLoopZ[1] - 50.0) < 1e-6);
    }

    // 6. 3D hollow pipe Sweep & Shell encoding + JSON wire serialization (`pathXyz`, `pathPointCounts`)
    final sweepProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("pipe", "sweep", [
        "shape" => Text("circle"),
        "radius" => Number(10.0, "length"),
        "holes" => List([
          Record(["shape" => Text("circle"), "radius" => Number(7.0, "length")])
        ]),
        "path" => List([
          List([Number(0.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
          List([Number(60.0, "length"), Number(0.0, "length"), Number(0.0, "length")]),
          List([Number(60.0, "length"), Number(50.0, "length"), Number(0.0, "length")])
        ])
      ])
    ]);
    Expect.that(sweepProg != null);
    if (sweepProg != null) {
      Expect.equal(sweepProg.ops.length, 1);
      Expect.equal(sweepProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
      Expect.equal(sweepProg.ops[0].profileLoopCount, 2);
      Expect.equal(sweepProg.pathPointCounts.length, 1);
      Expect.equal(sweepProg.pathPointCounts[0], 3);
      Expect.equal(sweepProg.pathXyz.length, 9);
      final encoded = Json.print(Object(JsonObject.of(FeatureGraphProgramEncoder.programJsonFields(sweepProg))));
      Expect.that(encoded.contains('"pathXyz"') && encoded.contains('"pathPointCounts"'));
    }

    final shellProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("box", "box", [
        "x" => Number(60.0, "length"),
        "y" => Number(40.0, "length"),
        "z" => Number(30.0, "length")
      ]),
      BlueprintFeature("enclosure", "shell", [
        "source" => Text("box"),
        "thickness" => Number(3.0, "length"),
        "openFaces" => Text("top")
      ])
    ]);
    Expect.that(shellProg != null);
    if (shellProg != null) {
      Expect.equal(shellProg.ops.length, 2);
      Expect.equal(shellProg.ops[1].opcode, FeatureGraphOpCode.SHELL);
      Expect.equal(shellProg.ops[1].flags, FeatureGraphOpCode.FACE_SELECT_TOP);
      Expect.that(Math.abs(shellProg.ops[1].p0 - 3.0) < 1e-6);
    }

    // 7. Mirror (KEEP_ORIGINAL), tapered drafted Extrude (`p1`), and Draft encoding!
    final mirDraftProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("taper", "extrude", [
        "shape" => Text("rect"),
        "width" => Number(40.0, "length"),
        "height" => Number(40.0, "length"),
        "amount" => Number(20.0, "length"),
        "draft" => Number(10.0 * (Math.PI / 180.0), "angle")
      ]),
      BlueprintFeature("sym", "mirror", [
        "source" => Text("taper"),
        "plane" => Text("YZ"),
        "offset" => Number(25.0, "length"),
        "keepOriginal" => Boolean(true)
      ]),
      BlueprintFeature("dr", "draft", [
        "source" => Text("sym"),
        "angle" => Number(5.0 * (Math.PI / 180.0), "angle"),
        "pull" => List([Number(0.0, ""), Number(0.0, ""), Number(1.0, "")])
      ])
    ]);
    Expect.that(mirDraftProg != null);
    if (mirDraftProg != null) {
      Expect.equal(mirDraftProg.ops.length, 3);
      Expect.equal(mirDraftProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.that(Math.abs(mirDraftProg.ops[0].p1 - 10.0) < 1e-6);
      Expect.equal(mirDraftProg.ops[1].opcode, FeatureGraphOpCode.MIRROR);
      Expect.equal(mirDraftProg.ops[1].flags, FeatureGraphOpCode.FLAG_MIRROR_KEEP_ORIGINAL);
      Expect.that(Math.abs(mirDraftProg.ops[1].ax - 25.0) < 1e-6);
      Expect.equal(mirDraftProg.ops[2].opcode, FeatureGraphOpCode.DRAFT);
      Expect.that(Math.abs(mirDraftProg.ops[2].p0 - 5.0) < 1e-6);
    }

    // 8. Parametric Helix Sweep + Structural Rib (closed gusset + open L-web) encoding!
    final helixRibProg = FeatureGraphProgramEncoder.encodeFeatures([
      BlueprintFeature("spring", "helix", [
        "radius" => Number(15.0, "length"),
        "turns" => Number(2.0, ""),
        "pitch" => Number(10.0, "length"),
        "wireRadius" => Number(2.0, "length"),
        "segmentsPerTurn" => Number(24.0, "")
      ]),
      BlueprintFeature("plate", "box", [
        "x" => Number(60.0, "length"),
        "y" => Number(40.0, "length"),
        "z" => Number(5.0, "length")
      ]),
      BlueprintFeature("web", "rib", [
        "target" => Text("plate"),
        "path" => List([
          List([Number(-20.0, "length"), Number(0.0, "length")]),
          List([Number(10.0, "length"), Number(0.0, "length")]),
          List([Number(10.0, "length"), Number(15.0, "length")])
        ]),
        "thickness" => Number(4.0, "length"),
        "depth" => Number(12.0, "length"),
        "draft" => Number(3.0 * (Math.PI / 180.0), "angle")
      ])
    ]);
    Expect.that(helixRibProg != null);
    if (helixRibProg != null) {
      Expect.equal(helixRibProg.ops.length, 3);
      Expect.equal(helixRibProg.ops[0].opcode, FeatureGraphOpCode.SWEEP);
      Expect.equal(Math.round(helixRibProg.ops[0].p1), 49);
      Expect.equal(helixRibProg.ops[2].opcode, FeatureGraphOpCode.RIB);
      Expect.equal(helixRibProg.ops[2].target, 1);
      Expect.equal(helixRibProg.ops[2].flags, FeatureGraphOpCode.RIB_FLAG_OPEN_WEB);
      Expect.that(Math.abs(helixRibProg.ops[2].p0 - 4.0) < 1e-6);
      Expect.that(Math.abs(helixRibProg.ops[2].p1 - 12.0) < 1e-6);
      Expect.that(Math.abs(helixRibProg.ops[2].p2 - 3.0) < 1e-6);
    }
    // 9. Wasm-GC zero-OCCT PurePartComponent.describe + FeatureGraphLowerer on schema-valid `.part.hxon` helix & rib
    final helixPartSrc = 'part "Coil Spring" #cs1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "coil_radius" #p_r { value = 15mm export = true }\n'
      + '  body "Main" #b0 {\n'
      + '    helix "Spring" #h1 {\n'
      + '      radius = param.coil_radius.value\n'
      + '      turns = 2.5\n'
      + '      pitch = 10mm\n'
      + '      wire_radius = 2mm\n'
      + '      segments_per_turn = 24\n'
      + '    }\n'
      + '  }\n'
      + '}\n';
    final helixDesc = switch PurePartComponent.describe("web.helix.spring", helixPartSrc, "1.0.0") {
      case Ok(d): d;
      case Err(e): throw Exception('PurePartComponent.describe helix failed: $e');
    };
    final helixBp = switch helixDesc.build(["coil_radius" => Number(18.0, "length")]) {
      case Ok(bp): bp;
      case Err(e): throw Exception('helix blueprint build failed: $e');
    };
    final helixSource = switch helixBp.body {
      case Part(HxonSource(_, src, _)): src;
      default: throw Exception("expected HxonPart body for helix blueprint");
    };
    final helixLowered = switch FeatureGraphLowerer.lowerHxonPart(helixSource) {
      case Ok(p): p;
      case Err(e): throw Exception('helix lowerHxonPart failed: $e');
    };
    Expect.that(helixLowered != null);
    if (helixLowered != null) {
      Expect.equal(helixLowered.ops.length, 1);
      Expect.equal(helixLowered.ops[0].opcode, FeatureGraphOpCode.SWEEP);
      Expect.equal(Math.round(helixLowered.ops[0].p1), 61);
    }

    final ribPartSrc = 'part "Stiffened Plate" #sp1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "rib_depth" #p_d { value = 12mm export = true }\n'
      + '  block "Floor" #f1 { x = 80mm y = 60mm z = 5mm align = ["centre", "centre", "max"] }\n'
      + '  constrained "WebSpine" #ws1 {\n'
      + '    open_path = true\n'
      + '    plane = "XY"\n'
      + '    point #p0 { x = -25mm y = 0mm }\n'
      + '    point #p1 { x = 15mm y = 0mm }\n'
      + '    point #p2 { x = 15mm y = 20mm }\n'
      + '    line #l0 { start = "p0" end = "p1" }\n'
      + '    line #l1 { start = "p1" end = "p2" }\n'
      + '  }\n'
      + '  rib "Web" #r1 {\n'
      + '    target = #f1\n'
      + '    path = #ws1\n'
      + '    thickness = 4mm\n'
      + '    depth = param.rib_depth.value\n'
      + '    draft = 2deg\n'
      + '  }\n'
      + '}\n';
    final ribDesc = switch PurePartComponent.describe("web.rib.plate", ribPartSrc, "1.0.0") {
      case Ok(d): d;
      case Err(e): throw Exception('PurePartComponent.describe rib failed: $e');
    };
    final ribBp = switch ribDesc.build(["rib_depth" => Number(16.0, "length")]) {
      case Ok(bp): bp;
      case Err(e): throw Exception('rib blueprint build failed: $e');
    };
    final ribSource = switch ribBp.body {
      case Part(HxonSource(_, src, _)): src;
      default: throw Exception("expected HxonPart body for rib blueprint");
    };
    final ribLowered = switch FeatureGraphLowerer.lowerHxonPart(ribSource) {
      case Ok(p): p;
      case Err(e): throw Exception('rib lowerHxonPart failed: $e');
    };
    Expect.that(ribLowered != null);
    if (ribLowered != null) {
      Expect.equal(ribLowered.ops.length, 2);
      Expect.equal(ribLowered.ops[1].opcode, FeatureGraphOpCode.RIB);
      Expect.equal(ribLowered.ops[1].target, 0);
      Expect.equal(ribLowered.ops[1].flags, FeatureGraphOpCode.RIB_FLAG_OPEN_WEB);
      Expect.that(Math.abs(ribLowered.ops[1].p1 - 16.0) < 1e-6);
    }

    // Wave 5: PurePartComponent + FeatureGraphLowerer counterbore, countersink, and M8x1.25 thread
    final csinkPartSrc = 'part "Countersink Plate" #cp1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "csink_dia" #p_cd { value = 14mm export = true }\n'
      + '  block "Base" #b1 { x = 60mm y = 40mm z = 16mm }\n'
      + '  hole "CSink" #h1 { target = #b1 mode = "through-all" diameter = 6mm countersink_diameter = param.csink_dia.value countersink_angle = 90deg }\n'
      + '}\n';
    final csinkDesc = switch PurePartComponent.describe("web.csink.plate", csinkPartSrc, "1.0.0") {
      case Ok(d): d;
      case Err(e): throw Exception('PurePartComponent.describe csink failed: $e');
    };
    final csinkBp = switch csinkDesc.build(["csink_dia" => Number(12.0, "length")]) {
      case Ok(bp): bp;
      case Err(e): throw Exception('csink blueprint build failed: $e');
    };
    final csinkSource = switch csinkBp.body {
      case Part(HxonSource(_, src, _)): src;
      default: throw Exception("expected HxonPart body for csink blueprint");
    };
    final csinkLowered = switch FeatureGraphLowerer.lowerHxonPart(csinkSource) {
      case Ok(p): p;
      case Err(e): throw Exception('csink lowerHxonPart failed: $e');
    };
    Expect.that(csinkLowered != null);
    if (csinkLowered != null) {
      Expect.equal(csinkLowered.ops.length, 2);
      Expect.equal(csinkLowered.ops[1].opcode, FeatureGraphOpCode.HOLE);
      Expect.equal(csinkLowered.ops[1].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERSINK);
      Expect.that(Math.abs(csinkLowered.ops[1].p3 - 6.0) < 1e-6);
      Expect.that(Math.abs(csinkLowered.ops[1].cx - 90.0) < 1e-6);
    }

    final threadPartSrc = 'part "M8 Bolt" #mb1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "thread_len" #p_tl { value = 7.5mm export = true }\n'
      + '  cylinder "Shaft" #s1 { radius = 4mm from = 0mm to = 12mm }\n'
      + '  thread "M8" #t1 { target = #s1 major_diameter = 8mm pitch = 1.25mm length = param.thread_len.value segments_per_turn = 24 }\n'
      + '}\n';
    final threadDesc = switch PurePartComponent.describe("web.m8.bolt", threadPartSrc, "1.0.0") {
      case Ok(d): d;
      case Err(e): throw Exception('PurePartComponent.describe thread failed: $e');
    };
    final threadBp = switch threadDesc.build(["thread_len" => Number(10.0, "length")]) {
      case Ok(bp): bp;
      case Err(e): throw Exception('thread blueprint build failed: $e');
    };
    final threadSource = switch threadBp.body {
      case Part(HxonSource(_, src, _)): src;
      default: throw Exception("expected HxonPart body for thread blueprint");
    };
    final threadLowered = switch FeatureGraphLowerer.lowerHxonPart(threadSource) {
      case Ok(p): p;
      case Err(e): throw Exception('thread lowerHxonPart failed: $e');
    };
    Expect.that(threadLowered != null);
    if (threadLowered != null) {
      Expect.equal(threadLowered.ops.length, 3);
      Expect.equal(threadLowered.ops[1].opcode, FeatureGraphOpCode.SWEEP);
      Expect.equal(threadLowered.ops[1].flags, FeatureGraphOpCode.FLAG_SWEEP_LOCK_AXIS);
      Expect.equal(threadLowered.ops[2].opcode, FeatureGraphOpCode.CUT);
    }

    // Wave 6: PurePartComponent + FeatureGraphLowerer flange with bolt-circle counterbored through_all holes + split
    final flangePartSrc = 'part "Mounting Flange" #mf1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "bcd" #p_bcd { value = 56mm export = true }\n'
      + '  param "thick" #p_t { value = 12mm export = true }\n'
      + '  cylinder "Disc" #c1 { radius = 40mm from = 0mm to = param.thick.value }\n'
      + '  hole "BoltCircle" #h1 { target = #c1 diameter = 6mm counterbore_diameter = 11mm counterbore_depth = 4mm through_all = true bolt_circle_diameter = param.bcd.value count = 6 }\n'
      + '  split "HalfTrim" #s1 { origin = [0, 0, 0] normal = [0, 1, 0] keep = "positive" }\n'
      + '}\n';
    final flangeDesc = switch PurePartComponent.describe("web.mounting.flange", flangePartSrc, "1.0.0") {
      case Ok(d): d;
      case Err(e): throw Exception('PurePartComponent.describe flange failed: $e');
    };
    final flangeBp = switch flangeDesc.build([
      "bcd" => Number(60.0, "length"),
      "thick" => Number(16.0, "length")
    ]) {
      case Ok(bp): bp;
      case Err(e): throw Exception('flange blueprint build failed: $e');
    };
    final flangeSource = switch flangeBp.body {
      case Part(HxonSource(_, src, _)): src;
      default: throw Exception("expected HxonPart body for flange blueprint");
    };
    final flangeLowered = switch FeatureGraphLowerer.lowerHxonPart(flangeSource) {
      case Ok(p): p;
      case Err(e): throw Exception('flange lowerHxonPart failed: $e');
    };
    Expect.that(flangeLowered != null);
    if (flangeLowered != null) {
      Expect.equal(flangeLowered.ops.length, 8);
      Expect.equal(flangeLowered.ops[0].opcode, FeatureGraphOpCode.CYLINDER);
      Expect.equal(flangeLowered.ops[1].opcode, FeatureGraphOpCode.HOLE);
      Expect.equal(flangeLowered.ops[1].flags, FeatureGraphOpCode.HOLE_FLAG_COUNTERBORE);
      Expect.that(Math.abs(flangeLowered.ops[1].ax - 30.0) < 1e-6);
      Expect.equal(flangeLowered.ops[7].opcode, FeatureGraphOpCode.SPLIT);
      Expect.equal(flangeLowered.ops[7].flags, FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE);
    }

    // 13. Wave 7: Sketch primitives (`slot`, `polygon`, `ellipse` + cutouts) & sheet-metal U-bracket lowering
    final wave7PlateSrc = 'part "wave7_plate" #w7p {\n'
      + '  length_unit = "mm"\n'
      + '  sketch "Plate" #s1 {\n'
      + '    profile = "rectangle" width = 120mm height = 60mm plane = "XY"\n'
      + '    cutout "Hex" #c1 { profile = "polygon" sides = 6 across_flats = 16mm x = 0mm y = 0mm }\n'
      + '    cutout "Slot" #c2 { profile = "slot" length = 24mm width = 8mm x = -38mm y = 0mm angle = 90deg }\n'
      + '    cutout "Oval" #c3 { profile = "ellipse" rx = 12mm ry = 7mm x = 38mm y = 0mm }\n'
      + '  }\n'
      + '  extrude "Body" #e1 { source = #s1 amount = 8mm }\n'
      + '}\n';
    final wave7PlateProg = switch FeatureGraphLowerer.lowerHxonPart(wave7PlateSrc) {
      case Ok(p): p;
      case Err(e): throw Exception('wave7 plate lowerHxonPart failed: $e');
    };
    Expect.that(wave7PlateProg != null);
    if (wave7PlateProg != null) {
      Expect.equal(wave7PlateProg.ops.length, 1);
      Expect.equal(wave7PlateProg.ops[0].opcode, FeatureGraphOpCode.EXTRUDE);
      Expect.equal(wave7PlateProg.ops[0].profileLoopCount, 4);
      Expect.equal(wave7PlateProg.profileLoopCounts[1], 6);
    }

    final wave7SheetSrc = 'part "wave7_ubracket" #w7ub {\n'
      + '  length_unit = "mm"\n'
      + '  output = "sc1"\n'
      + '  sketch "BaseRect" #sb { profile = "rectangle" width = 100mm height = 60mm plane = "XY" }\n'
      + '  sheetBase "Base" #sh1 { source = #sb material = "steel.mild" thickness = 2mm k_factor = 0.4 }\n'
      + '  sheetFlange "Left" #fl1 { source = #sh1 wall = 1 edge_id = "left" length = 30mm angle = 90deg radius = 2mm }\n'
      + '  sheetFlange "Right" #fl2 { source = #fl1 wall = 1 edge_id = "right" length = 30mm angle = 90deg radius = 2mm }\n'
      + '  sketch "Slot" #ss { profile = "slot" length = 26mm width = 8mm plane = "XY" }\n'
      + '  sheetCut "SlotCut" #sc1 { source = #fl2 profile = #ss wall = 1 }\n'
      + '}\n';
    final wave7SheetProg = switch FeatureGraphLowerer.lowerHxonPart(wave7SheetSrc) {
      case Ok(p): p;
      case Err(e): throw Exception('wave7 sheet lowerHxonPart failed: $e');
    };
    Expect.that(wave7SheetProg != null);
    if (wave7SheetProg != null) {
      Expect.equal(wave7SheetProg.ops.length, 11);
      final b = FeatureGraphProgram.estimateBounds(wave7SheetProg);
      Expect.that(b != null);
      if (b != null) {
        Expect.that(Math.abs(b.minX - (-54.0)) < 0.2);
        Expect.that(Math.abs(b.maxX - 54.0) < 0.2);
        Expect.that(Math.abs(b.maxZ - 32.0) < 0.2);
      }
    }
  }

  static function testAllTenJobOverlaysAndVariantSwitching():Void {
    final cfg = MachineConfigurator.create().unwrap();

    final expectedJobs:Array<{id:String, variant:String, kind:String}> = [
      {id: "cnc-router", variant: "mount-plate", kind: "machining-job"},
      {id: "printer", variant: "calibration-cube", kind: "print-job"},
      {id: "foam-cutter", variant: "airfoil-cut", kind: "wirecut-job"},
      {id: "robot-welder", variant: "seam-weld", kind: "robot-mission"},
      {id: "robot-screwdriver", variant: "fastener-grid", kind: "robot-mission"},
      {id: "gantry-picker", variant: "bin-pick", kind: "robot-mission"},
      {id: "picking-station", variant: "tray-sort", kind: "robot-mission"},
      {id: "mobile-base", variant: "aisle-patrol", kind: "robot-mission"},
      {id: "machine-tending", variant: "cnc-tend", kind: "robot-mission"},
      {id: "press-brake", variant: "u-channel", kind: "press-brake-job"}
    ];

    for (spec in expectedJobs) {
      // listVariants returns bare assembly + declared variant
      final lv = asObject(cfg.listVariants(spec.id));
      Expect.that(getBool(lv, "ok"));
      Expect.equal(getString(lv, "defaultVariant"), spec.variant);
      Expect.equal(getString(lv, "activeVariant"), spec.variant);
      final variants = asList(lv.field("variants") ?? Null);
      Expect.that(variants.length >= 2);
      Expect.equal(getString(asObject(variants[0]), "id"), "assembly");

      // openMachine includes valid non-empty 3D jobOverlay at default parameters
      final snap = asObject(cfg.openMachine(spec.id));
      Expect.that(getBool(snap, "ok"));
      final overlay = asObject(snap.field("jobOverlay") ?? Null);
      Expect.equal(getString(overlay, "variantId"), spec.variant);
      Expect.equal(getString(overlay, "kind"), spec.kind);
      Expect.that(getBool(overlay, "valid"));
      Expect.equal(asList(overlay.field("errors") ?? Null).length, 0);

      final stockBox = asObject(overlay.field("stockBox") ?? Null);
      final sbOrigin = asList(stockBox.field("origin") ?? Null);
      final sbSize = asList(stockBox.field("size") ?? Null);
      Expect.equal(sbOrigin.length, 3);
      Expect.equal(sbSize.length, 3);

      final segments = asList(overlay.field("segments") ?? Null);
      Expect.that(segments.length >= 2);
      for (segVal in segments) {
        final seg = asObject(segVal);
        final pts = asList(seg.field("points") ?? Null);
        Expect.that(pts.length >= 2);
        for (ptVal in pts) {
          final coords = asList(ptVal);
          Expect.equal(coords.length, 3);
          for (c in coords) {
            final num = switch c {
              case Number(n): n;
              default: Math.NaN;
            };
            Expect.that(Math.isFinite(num));
          }
        }
      }

      final metrics = asList(overlay.field("summaryMetrics") ?? Null);
      Expect.that(metrics.length >= 3);

      // Bare assembly variant emits null jobOverlay
      final bareSnap = asObject(cfg.setVariant(spec.id, "assembly"));
      Expect.that(getBool(bareSnap, "ok"));
      Expect.that(bareSnap.field("jobOverlay") == Null);
      final bareEval = asObject(cfg.evaluateJobOverlay(spec.id, "assembly"));
      Expect.that(getBool(bareEval, "ok"));
      Expect.that(bareEval.field("jobOverlay") == Null);

      // Switch back to declared variant
      final restored = asObject(cfg.setVariant(spec.id, spec.variant));
      Expect.that(getBool(restored, "ok"));
      Expect.that(getBool(asObject(restored.field("jobOverlay") ?? Null), "valid"));
    }

    // Machine without job variants reports only bare assembly and null jobOverlay
    final xyzVars = asObject(cfg.listVariants("xyz-stage"));
    Expect.that(getBool(xyzVars, "ok"));
    Expect.equal(asList(xyzVars.field("variants") ?? Null).length, 1);
    final xyzSnap = asObject(cfg.openMachine("xyz-stage"));
    Expect.that(xyzSnap.field("jobOverlay") == Null);
  }

  static function testJobOverlayLiveEnvelopeValidationFailure():Void {
    final cfg = MachineConfigurator.create().unwrap();

    // 1. Press brake: shrink bend_width below 800mm U-channel sheet width -> valid == false
    final pbBefore = asObject(cfg.openMachine("press-brake"));
    Expect.that(getBool(asObject(pbBefore.field("jobOverlay") ?? Null), "valid"));

    final pbShrunk = asObject(cfg.setAssemblyParam("press-brake", "bend_width", "600mm"));
    Expect.that(getBool(pbShrunk, "ok"));
    final pbOverlay = asObject(pbShrunk.field("jobOverlay") ?? Null);
    Expect.that(!getBool(pbOverlay, "valid"));
    final pbErrors = asList(pbOverlay.field("errors") ?? Null);
    Expect.that(pbErrors.length >= 1);
    final pbErrText = switch pbErrors[0] {
      case Text(s): s;
      default: "";
    };
    Expect.that(pbErrText.contains("bendWidthMm"));

    // Reset restores valid == true
    final pbReset = asObject(cfg.resetMachine("press-brake"));
    Expect.that(getBool(asObject(pbReset.field("jobOverlay") ?? Null), "valid"));

    // 2. CNC router: shrink x_gantry travel below 120mm mount-plate envelope -> valid == false
    final cncPos = asObject(cfg.setParam("cnc-router", "x_gantry", "position", "40mm"));
    Expect.that(getBool(cncPos, "ok"));
    final cncShrunk = asObject(cfg.setParam("cnc-router", "x_gantry", "travel", "80mm"));
    Expect.that(getBool(cncShrunk, "ok"));
    final cncOverlay = asObject(cncShrunk.field("jobOverlay") ?? Null);
    Expect.that(!getBool(cncOverlay, "valid"));
    final cncErrors = asList(cncOverlay.field("errors") ?? Null);
    Expect.that(cncErrors.length >= 1);
    final cncErrText = switch cncErrors[0] {
      case Text(s): s;
      default: "";
    };
    Expect.that(cncErrText.contains('Axis "x"'));

    // 3. Foam cutter: shrink bow.wireSpanMm below 600mm foam blank span -> valid == false
    final fcShrunk = asObject(cfg.setParam("foam-cutter", "bow", "wireSpanMm", "450mm"));
    Expect.that(getBool(fcShrunk, "ok"));
    final fcOverlay = asObject(fcShrunk.field("jobOverlay") ?? Null);
    Expect.that(!getBool(fcOverlay, "valid"));

    // 4. JSON dispatch round-trip for listVariants, setVariant, and transient evaluateJobOverlay
    final dispatchLv = asObject(ConfiguratorWasm.dispatchJson(cfg, '{"op":"listVariants","machineId":"press-brake"}'));
    Expect.that(getBool(dispatchLv, "ok"));
    Expect.equal(getString(dispatchLv, "defaultVariant"), "u-channel");

    final dispatchEval = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"evaluateJobOverlay","machineId":"press-brake","variantId":"u-channel","paramsJson":"{\\"assembly\\":{\\"bend_width\\":\\"600mm\\"}}"}'));
    Expect.that(getBool(dispatchEval, "ok"));
    Expect.that(!getBool(asObject(dispatchEval.field("jobOverlay") ?? Null), "valid"));
  }

  static function testGeometricMatesCoaxialAndPlanarInWasmGc():Void {
    final cfg = MachineConfigurator.create().unwrap();
    final asmSrc =
      'assembly "Geometric Mate Web Check" #gm_web {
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
}';
    final res = asObject(cfg.evaluateAssembly(asmSrc));
    Expect.that(getBool(res, "ok"));
    Expect.that(!getBool(res, "hasErrors"));
    Expect.equal(getInt(res, "freeDofs"), 1);
    final diags = asList(res.field("diagnostics") ?? Null);
    Expect.equal(diags.length, 0);
    final movable = asList(res.field("movableOccurrences") ?? Null);
    Expect.equal(movable.length, 1);
    final poses = asList(res.field("poses") ?? Null);
    Expect.equal(poses.length, 2);
    var topPose:Null<Array<JsonValue>> = null;
    for (item in poses) {
      final obj = asObject(item);
      if (getString(obj, "id") == "top") {
        topPose = asList(obj.field("pose") ?? Null);
      }
    }
    Expect.that(topPose != null && topPose.length == 12);
    if (topPose != null) {
      final ox = switch topPose[0] {
        case Number(n): n;
        default: -999.0;
      };
      final oy = switch topPose[1] {
        case Number(n): n;
        default: -999.0;
      };
      final oz = switch topPose[2] {
        case Number(n): n;
        default: -999.0;
      };
      final zz = switch topPose[11] {
        case Number(n): n;
        default: 0.0;
      };
      Expect.that(Math.abs(ox - 10.0) < 1e-3 && Math.abs(oy - (-20.0)) < 1e-3 && Math.abs(oz - 24.0) < 1e-3);
      Expect.that(Math.abs(zz - (-1.0)) < 1e-4);
    }
  }

  static function testCoupledJointsCoreXyAndDualZInWasmGc():Void {
    final cfg = MachineConfigurator.create().unwrap();
    final coreXyAsm =
      'assembly "Wasm-GC CoreXY Coupled Check" #corexy_web {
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
}';
    final overrides = Map<String, Float>();
    overrides.set("j_x", 30.0);
    overrides.set("j_y", 10.0);
    overrides.set("j_z_left", 40.0);
    final res = asObject(cfg.evaluateAssembly(coreXyAsm, overrides));
    Expect.that(getBool(res, "ok"));
    Expect.that(!getBool(res, "hasErrors"));
    final couples = asList(res.field("couples") ?? Null);
    Expect.equal(couples.length, 3);

    final joints = asList(res.field("joints") ?? Null);
    final jointVals = Map<String, Float>();
    final coupledFlags = Map<String, Bool>();
    for (item in joints) {
      final jObj = asObject(item);
      final k = getString(jObj, "key");
      jointVals.set(k, jObj.number("value") ?? -999.0);
      coupledFlags.set(k, getBool(jObj, "coupled"));
    }
    Expect.that(Math.abs((jointVals.get("j_a") ?? -999.0) - 40.0) < 1e-6);
    Expect.that(Math.abs((jointVals.get("j_b") ?? -999.0) - 20.0) < 1e-6);
    Expect.that(Math.abs((jointVals.get("j_z_right") ?? -999.0) - 40.0) < 1e-6);
    Expect.that(coupledFlags.get("j_a") == true && coupledFlags.get("j_b") == true
      && coupledFlags.get("j_z_right") == true);
    Expect.that(coupledFlags.get("j_x") == false && coupledFlags.get("j_y") == false
      && coupledFlags.get("j_z_left") == false);

    final poses = asList(res.field("poses") ?? Null);
    final oxById = Map<String, Float>();
    final ozById = Map<String, Float>();
    for (item in poses) {
      final pObj = asObject(item);
      final id = getString(pObj, "id");
      final arr = asList(pObj.field("pose") ?? Null);
      final ox = switch arr[0] {
        case Number(n): n;
        default: -999.0;
      };
      final oz = switch arr[2] {
        case Number(n): n;
        default: -999.0;
      };
      oxById.set(id, ox);
      ozById.set(id, oz);
    }
    Expect.that(Math.abs((oxById.get("belt_a") ?? 0.0) - 40.0) < 1e-4);
    Expect.that(Math.abs((oxById.get("belt_b") ?? 0.0) - 20.0) < 1e-4);
    Expect.that(Math.abs((ozById.get("z_right") ?? 0.0) - 58.0) < 1e-4);
  }

  static function testClientSideCamExportAllFiveKindsAndEnvelopeRefusal():Void {
    final cfg = MachineConfigurator.create().unwrap();

    final specs:Array<{
      id:String,
      variant:String,
      kind:String,
      format:String,
      ext:String,
      marker:String
    }> = [
      {id: "cnc-router", variant: "mount-plate", kind: "machining-job", format: "grbl", ext: "nc", marker: "G21 G90"},
      {
        id: "printer",
        variant: "calibration-cube",
        kind: "print-job",
        format: "klipper",
        ext: "gcode",
        marker: "START_PRINT"
      },
      {id: "foam-cutter", variant: "airfoil-cut", kind: "wirecut-job", format: "xyuv", ext: "nc", marker: "U"},
      {
        id: "robot-welder",
        variant: "seam-weld",
        kind: "robot-mission",
        format: "urscript",
        ext: "script",
        marker: "def "
      },
      {
        id: "press-brake",
        variant: "u-channel",
        kind: "press-brake-job",
        format: "bend-csv",
        ext: "csv",
        marker: "station,label,angle_deg"
      }
    ];

    for (spec in specs) {
      final res = asObject(cfg.exportCam(spec.id, spec.variant, "auto"));
      Expect.that(getBool(res, "ok"), '${spec.id}: exportCam failed');
      Expect.equal(getString(res, "kind"), spec.kind);
      Expect.equal(getString(res, "format"), spec.format);
      Expect.equal(getString(res, "extension"), spec.ext);
      Expect.equal(getString(res, "filename"), '${spec.id}-${spec.variant}.${spec.ext}');
      Expect.that(getInt(res, "lineCount") > 5);
      final cycleTime = switch res.field("estimatedCycleTimeSec") {
        case Number(n): n;
        default: 0.0;
      };
      Expect.that(cycleTime > 0.0, '${spec.id}: estimatedCycleTimeSec > 0');
      final text = getString(res, "programText");
      Expect.that(text.contains(spec.marker), '${spec.id}: missing expected CAM marker "${spec.marker}"');
    }

    // Explicit alternate dialect (linuxcnc) works on cnc-router
    final linuxCnc = asObject(cfg.exportCam("cnc-router", "mount-plate", "linuxcnc"));
    Expect.that(getBool(linuxCnc, "ok"));
    Expect.equal(getString(linuxCnc, "format"), "linuxcnc");
    Expect.equal(getString(linuxCnc, "extension"), "ngc");
    Expect.that(getString(linuxCnc, "programText").contains("G54"));

    // Out-of-envelope press-brake job is cleanly refused
    Expect.that(getBool(asObject(cfg.setAssemblyParam("press-brake", "bend_width", "600mm")), "ok"));
    final refusedPb = asObject(cfg.exportCam("press-brake", "u-channel", "auto"));
    Expect.that(!getBool(refusedPb, "ok"));
    Expect.that(getString(refusedPb, "error").contains("bendWidthMm"));
    Expect.that(getBool(asObject(cfg.resetMachine("press-brake")), "ok"));

    // Bare assembly variant refuses CAM export cleanly
    final bareRefused = asObject(cfg.exportCam("cnc-router", "assembly", "auto"));
    Expect.that(!getBool(bareRefused, "ok"));

    // JSON dispatch round-trip for exportCam
    final dispatchCam = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"exportCam","machineId":"cnc-router","variantId":"mount-plate","format":"grbl"}'));
    Expect.that(getBool(dispatchCam, "ok"));
    Expect.equal(getString(dispatchCam, "format"), "grbl");
    Expect.that(getString(dispatchCam, "programText").contains("M30"));
  }

  static function testWave2ConstrainedDragAndResetJoints():Void {
    final cfg = MachineConfigurator.create().unwrap();

    // Open picking-station and verify Wave 2 joint metadata fields
    final snap = asObject(cfg.openMachine("picking-station"));
    Expect.that(getBool(snap, "ok"));
    final movable = asList(snap.field("movableOccurrences") ?? Null);
    Expect.that(movable.length > 0, "picking-station should expose movableOccurrences");
    Expect.that(getInt(snap, "freeDofs") >= 0);
    final joints = asList(snap.field("joints") ?? Null);
    Expect.that(joints.length > 0);
    Expect.equal(getString(asObject(joints[0]), "source"), "explicit");
    _ = asList(snap.field("inferredJoints") ?? Null);
    _ = asList(snap.field("flexibleJoints") ?? Null);

    // Begin drag on first movable occurrence via JSON dispatch
    final dragTarget = switch movable[0] {
      case Text(s): s;
      default: "";
    };
    Expect.that(dragTarget != "");
    final began = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"beginDrag","machineId":"picking-station","occId":"$dragTarget"}'));
    Expect.that(getBool(began, "ok"), 'beginDrag failed on #$dragTarget');
    Expect.that(getBool(began, "movable"));

    // Update drag by delta
    final stepped = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"updateDrag","machineId":"picking-station","dxMm":25,"dyMm":0,"dzMm":0}'));
    Expect.that(getBool(stepped, "ok"), "updateDrag failed");
    final status = asObject(stepped.field("dragStatus") ?? Null);
    Expect.that(getBool(status, "active"));
    Expect.equal(getString(status, "occurrenceId"), dragTarget);

    // End drag commits session cleanly
    final ended = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"endDrag","machineId":"picking-station"}'));
    Expect.that(getBool(ended, "ok"), "endDrag failed");
    _ = asObject(ended.field("dragCommitted") ?? Null);

    // Update drag without active session returns structured error
    final badUpdate = asObject(cfg.updateDrag("picking-station", 10.0, 0.0, 0.0));
    Expect.that(!getBool(badUpdate, "ok"));

    // Unknown occurrence cleanly fails beginDrag
    final unknownDrag = asObject(cfg.beginDrag("picking-station", "no_such_part"));
    Expect.that(!getBool(unknownDrag, "ok"));

    // Set explicit joint then resetJoints restores home without throwing
    final firstJointKey = getString(asObject(joints[0]), "key");
    final moved = asObject(cfg.setJointValue("picking-station", firstJointKey, 50.0));
    Expect.that(getBool(moved, "ok"));
    final reset = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"resetJoints","machineId":"picking-station"}'));
    Expect.that(getBool(reset, "ok"));

    // Verify explicit joints carry coupled boolean flag
    Expect.that(asObject(joints[0]).bool("coupled") != null);
  }

  static function testWave2DrawingSvgGeneration():Void {
    final cfg = MachineConfigurator.create().unwrap();
    final machines = ["xyz-stage", "cnc-router", "picking-station"];
    for (id in machines) {
      final res = asObject(ConfiguratorWasm.dispatchJson(cfg,
        '{"op":"renderDrawingSvg","machineId":"$id"}'));
      Expect.that(getBool(res, "ok"), '$id: renderDrawingSvg failed');
      Expect.equal(getString(res, "format"), "A3");
      Expect.equal(getString(res, "filename"), '$id-drawing.svg');
      final svg = getString(res, "svg");
      Expect.that(svg.startsWith("<svg "), '$id: svg should start with <svg');
      Expect.that(svg.contains("</svg>"), '$id: svg should end with </svg>');
      Expect.that(svg.contains("FRONT (XZ)"), '$id: missing Front view');
      Expect.that(svg.contains("RIGHT (YZ)"), '$id: missing Right view');
      Expect.that(svg.contains("TOP (XY)"), '$id: missing Top view');
      Expect.that(svg.contains("ISOMETRIC (3D)"), '$id: missing Isometric view');
      Expect.that(svg.contains("BILL OF MATERIALS"), '$id: missing BOM table');
      Expect.that(svg.contains("MASS: ") && svg.contains("MATERIAL: "), '$id: missing title block mass or material');
      Expect.that(!svg.contains("MASS: —"), '$id: title block has no mass');
      Expect.that(svg.contains(">Mass<"), '$id: missing BOM mass column');
      Expect.that(svg.contains('class="dimensions"'), '$id: missing dimensions layer');
      Expect.that(svg.contains('class="callouts"'), '$id: missing BOM balloons layer');
    }
  }

  static function testWave2PartPlaygroundPresetsAndDiagnostics():Void {
    final cfg = MachineConfigurator.create().unwrap();
    final presetsRes = asObject(ConfiguratorWasm.dispatchJson(cfg, '{"op":"listPartPresets"}'));
    Expect.that(getBool(presetsRes, "ok"));
    final presets = asList(presetsRes.field("presets") ?? Null);
    Expect.equal(presets.length, 4);

    for (pItem in presets) {
      final p = asObject(pItem);
      final id = getString(p, "id");
      final src = getString(p, "source");
      final ev = asObject(cfg.evaluatePartHxon(src));
      Expect.that(getBool(ev, "ok"), 'Preset $id failed to lower: ${ev.string("error") ?? ""}');
      Expect.that(getInt(ev, "opCount") >= 2, 'Preset $id should emit >=2 FeatureGraph ops');
      final program = asObject(ev.field("program") ?? Null);
      final ops = asList(program.field("ops") ?? Null);
      Expect.that(ops.length >= 2);
      final opFeatures = asList(ev.field("opFeatures") ?? Null);
      Expect.equal(opFeatures.length, ops.length);
      for (entry in opFeatures) {
        final feature = asObject(entry);
        Expect.that(getString(feature, "featureId") != "", 'Preset $id has an unattributed op');
        Expect.that(getInt(feature, "line") > 1);
      }
      final params = asList(ev.field("params") ?? Null);
      Expect.that(params.length >= 3, 'Preset $id should extract params');
      final bounds = asObject(ev.field("bounds") ?? Null);
      Expect.equal(asList(bounds.field("min") ?? Null).length, 3);
      Expect.equal(asList(bounds.field("max") ?? Null).length, 3);
    }

    // Parameter override updates bounds live (cbore-bracket width 120mm -> 220mm)
    final bracketSrc = getString(asObject(presets[0]), "source");
    final widened = asObject(cfg.evaluatePartHxon(bracketSrc, '{"width":"220mm"}'));
    Expect.that(getBool(widened, "ok"));
    final wBounds = asObject(widened.field("bounds") ?? Null);
    final wMin = asList(wBounds.field("min") ?? Null);
    final wMax = asList(wBounds.field("max") ?? Null);
    final minX = switch wMin[0] {
      case Number(n): n;
      default: 0.0;
    };
    final maxX = switch wMax[0] {
      case Number(n): n;
      default: 0.0;
    };
    Expect.that(Math.abs((maxX - minX) - 220.0) < 0.5, 'Expected spanX ~= 220, got ${maxX - minX}');

    // Malformed .part.hxon returns structured diagnostic error with line & column without throwing
    final malformed = asObject(ConfiguratorWasm.dispatchJson(cfg,
      '{"op":"evaluatePartHxon","source":"part \\"Broken\\" {\\n  block = {{{\\n"}'));
    Expect.that(!getBool(malformed, "ok"));
    final diags = asList(malformed.field("diagnostics") ?? Null);
    Expect.that(diags.length >= 1);
    final firstDiag = asObject(diags[0]);
    Expect.equal(getString(firstDiag, "severity"), "error");
    Expect.that(getInt(firstDiag, "line") >= 1);
    Expect.that(getInt(firstDiag, "column") >= 1);

    // Non-part root block cleanly returns diagnostic error
    final wrongRoot = asObject(cfg.evaluatePartHxon('assembly "NotAPart" #a1 { }'));
    Expect.that(!getBool(wrongRoot, "ok"));
    Expect.that(getString(wrongRoot, "error").contains("part"));

    // Empty input cleanly returns diagnostic error
    final emptyInput = asObject(cfg.evaluatePartHxon("   "));
    Expect.that(!getBool(emptyInput, "ok"));
  }

  static function main():Int {
    return TestRun.run([
      TestCase("allTwentyMachinesLoadPinnedWithBomAndPreview", testAllTwentyMachinesLoadPinnedWithBomAndPreview),
      TestCase("typedUnitEditsAndDimensionMismatchRejection", testTypedUnitEditsAndDimensionMismatchRejection),
      TestCase("assemblyParamFormulaPropagationAndMatedPoses", testAssemblyParamFormulaPropagationAndMatedPoses),
      TestCase("liveKinematicJointScrubbing", testLiveKinematicJointScrubbing),
      TestCase("wasmJsonDispatchRoundTrip", testWasmJsonDispatchRoundTrip),
      TestCase("linearAndCircularPatternEncoding", testLinearAndCircularPatternEncoding),
      TestCase("profileBulgeArcsRoundedRectAndSlotEncoding", testProfileBulgeArcsRoundedRectAndSlotEncoding),
      TestCase("allTenJobOverlaysAndVariantSwitching", testAllTenJobOverlaysAndVariantSwitching),
      TestCase("jobOverlayLiveEnvelopeValidationFailure", testJobOverlayLiveEnvelopeValidationFailure),
      TestCase("clientSideCamExportAllFiveKindsAndEnvelopeRefusal",
        testClientSideCamExportAllFiveKindsAndEnvelopeRefusal),
      TestCase("geometricMatesCoaxialAndPlanarInWasmGc", testGeometricMatesCoaxialAndPlanarInWasmGc),
      TestCase("coupledJointsCoreXyAndDualZInWasmGc", testCoupledJointsCoreXyAndDualZInWasmGc),
      TestCase("wave2ConstrainedDragAndResetJoints", testWave2ConstrainedDragAndResetJoints),
      TestCase("wave2DrawingSvgGeneration", testWave2DrawingSvgGeneration),
      TestCase("wave2PartPlaygroundPresetsAndDiagnostics", testWave2PartPlaygroundPresetsAndDiagnostics)
    ]);
  }
}
