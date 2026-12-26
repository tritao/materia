import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import nativekit.sim.MotionType;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.PurePartComponent;
import simkit.assembly.AssemblyArticulationCompiler;
import simkit.assembly.AssemblyMjcf;
import simkit.assembly.AssemblyPoseMath;
import simkit.assembly.AssemblySimBridge;
import simkit.assembly.AssemblySimModel.AssemblyBackend;
import simkit.assembly.AssemblySimModel.AssemblyCollisionMode;
import simkit.assembly.AssemblySimModel.AssemblyJointKind;
import std.test.Expect;

private struct FleetPartBundle {
  public final id:String;
  public final source:String;
}

private struct FleetSubAssemblyBundle {
  public final id:String;
  public final source:String;
}

private struct FleetMachineBundle {
  public final id:String;
  public final assemblySource:String;
  public final lockSource:String;
  public final parts:Array<FleetPartBundle>;
  public final subAssemblies:Array<FleetSubAssemblyBundle>;
}

/**
 * Permanent 20-machine ADR-006 readiness gate exercising every machine under `machines/`
 * end-to-end through `ComponentAssembly.open` + `ComponentLockfile.verify` (Pinned) ->
 * `AssemblyArticulationCompiler.compile` + `validate()` -> `AssemblyMjcf.emit` + `validate()` ->
 * live `AssemblySimBridge` MuJoCo physics (100 steps under gravity + joint actuation).
 */
class AllMachinesMujocoFleetTests {
  // Alphabetical list of all 20 ADR-006 machines.
  static final BENCH_MILL_ASM = Embed.text("../../../../../machines/bench-mill/bench-mill.assembly.hxon");
  static final BENCH_MILL_LOCK = Embed.text("../../../../../machines/bench-mill/materia.lock.hxon");
  static final BENCH_MILL_BASE = Embed.text("../../../../../machines/bench-mill/parts/mineral-cast-base.part.hxon");

  static final CABINET_ASM = Embed.text("../../../../../machines/cabinet-assembly/cabinet-assembly.assembly.hxon");
  static final CABINET_LOCK = Embed.text("../../../../../machines/cabinet-assembly/materia.lock.hxon");
  static final CABINET_PANEL = Embed.text("../../../../../machines/cabinet-assembly/parts/din-backpanel.part.hxon");

  static final CNC_ASM = Embed.text("../../../../../machines/cnc-router/cnc-router.assembly.hxon");
  static final CNC_LOCK = Embed.text("../../../../../machines/cnc-router/materia.lock.hxon");
  static final CNC_PLATE = Embed.text("../../../../../machines/cnc-router/parts/nema-mount-plate.part.hxon");

  static final COBOT_ASM = Embed.text("../../../../../machines/cobot-arm/cobot-arm.assembly.hxon");
  static final COBOT_LOCK = Embed.text("../../../../../machines/cobot-arm/materia.lock.hxon");

  static final COREXY_ASM = Embed.text("../../../../../machines/corexy/corexy.assembly.hxon");
  static final COREXY_LOCK = Embed.text("../../../../../machines/corexy/materia.lock.hxon");

  static final FOAM_ASM = Embed.text("../../../../../machines/foam-cutter/foam-cutter.assembly.hxon");
  static final FOAM_LOCK = Embed.text("../../../../../machines/foam-cutter/materia.lock.hxon");

  static final PICKER_ASM = Embed.text("../../../../../machines/gantry-picker/gantry-picker.assembly.hxon");
  static final PICKER_LOCK = Embed.text("../../../../../machines/gantry-picker/materia.lock.hxon");
  static final PICKER_EJECTOR = Embed.text("../../../../../machines/gantry-picker/parts/vacuum-ejector.part.hxon");

  static final GWELDER_ASM = Embed.text("../../../../../machines/gantry-welder/gantry-welder.assembly.hxon");
  static final GWELDER_LOCK = Embed.text("../../../../../machines/gantry-welder/materia.lock.hxon");
  static final GWELDER_PSU = Embed.text("../../../../../machines/gantry-welder/parts/mig-power-source.part.hxon");
  static final GWELDER_GAS = Embed.text("../../../../../machines/gantry-welder/parts/gas-supply.part.hxon");

  static final TENDING_ASM = Embed.text("../../../../../machines/machine-tending/machine-tending.assembly.hxon");
  static final TENDING_LOCK = Embed.text("../../../../../machines/machine-tending/materia.lock.hxon");
  static final TENDING_CNC = Embed.text("../../../../../machines/machine-tending/parts/cnc-column-base.part.hxon");
  static final TENDING_DRAWER =
    Embed.text("../../../../../machines/machine-tending/parts/tending-drawer-tray.part.hxon");

  static final MOBILE_ASM = Embed.text("../../../../../machines/mobile-base/mobile-base.assembly.hxon");
  static final MOBILE_LOCK = Embed.text("../../../../../machines/mobile-base/materia.lock.hxon");
  static final MOBILE_DECK = Embed.text("../../../../../machines/mobile-base/parts/sensor-deck.part.hxon");

  static final OVERHEAD_ASM = Embed.text("../../../../../machines/overhead-arm/overhead-arm.assembly.hxon");
  static final OVERHEAD_LOCK = Embed.text("../../../../../machines/overhead-arm/materia.lock.hxon");
  static final OVERHEAD_PLATE =
    Embed.text("../../../../../machines/overhead-arm/parts/overhead-mount-plate.part.hxon");

  static final PICKING_ASM = Embed.text("../../../../../machines/picking-station/picking-station.assembly.hxon");
  static final PICKING_LOCK = Embed.text("../../../../../machines/picking-station/materia.lock.hxon");
  static final PICKING_TOTE = Embed.text("../../../../../machines/picking-station/parts/picking-tote.part.hxon");

  static final PRESS_ASM = Embed.text("../../../../../machines/press-brake/press-brake.assembly.hxon");
  static final PRESS_LOCK = Embed.text("../../../../../machines/press-brake/materia.lock.hxon");
  static final PRESS_FINGER = Embed.text("../../../../../machines/press-brake/parts/backgauge-finger.part.hxon");

  static final PRINTER_ASM = Embed.text("../../../../../machines/printer/printer.assembly.hxon");
  static final PRINTER_LOCK = Embed.text("../../../../../machines/printer/materia.lock.hxon");
  static final PRINTER_BED = Embed.text("../../../../../machines/printer/parts/print-bed.part.hxon");

  static final ROBOT_ARM_ASM = Embed.text("../../../../../machines/robot-arm/robot-arm.assembly.hxon");
  static final ROBOT_ARM_LOCK = Embed.text("../../../../../machines/robot-arm/materia.lock.hxon");
  static final ROBOT_ARM_PED = Embed.text("../../../../../machines/robot-arm/parts/robot-pedestal.part.hxon");

  static final SCREWDRIVER_ASM =
    Embed.text("../../../../../machines/robot-screwdriver/robot-screwdriver.assembly.hxon");
  static final SCREWDRIVER_LOCK = Embed.text("../../../../../machines/robot-screwdriver/materia.lock.hxon");
  static final SCREWDRIVER_FEEDER =
    Embed.text("../../../../../machines/robot-screwdriver/parts/screw-feeder-bowl.part.hxon");

  static final RWELDER_ASM = Embed.text("../../../../../machines/robot-welder/robot-welder.assembly.hxon");
  static final RWELDER_LOCK = Embed.text("../../../../../machines/robot-welder/materia.lock.hxon");
  static final RWELDER_UNIT =
    Embed.text("../../../../../machines/robot-welder/parts/welding-robot-unit.assembly.hxon");
  static final RWELDER_PED = Embed.text("../../../../../machines/robot-welder/parts/welder-pedestal.part.hxon");
  static final RWELDER_TORCH = Embed.text("../../../../../machines/robot-welder/parts/mig-torch-eoat.part.hxon");

  static final SHEET_ASM = Embed.text("../../../../../machines/sheet-router/sheet-router.assembly.hxon");
  static final SHEET_LOCK = Embed.text("../../../../../machines/sheet-router/materia.lock.hxon");
  static final SHEET_PLATE =
    Embed.text("../../../../../machines/sheet-router/parts/spindle-carriage-plate.part.hxon");

  static final TRACK_ASM = Embed.text("../../../../../machines/track-arm/track-arm.assembly.hxon");
  static final TRACK_LOCK = Embed.text("../../../../../machines/track-arm/materia.lock.hxon");
  static final TRACK_RISER = Embed.text("../../../../../machines/track-arm/parts/track-riser-plate.part.hxon");

  static final XYZ_ASM = Embed.text("../../../../../machines/xyz-stage/xyz-stage.assembly.hxon");
  static final XYZ_LOCK = Embed.text("../../../../../machines/xyz-stage/materia.lock.hxon");

  static function fleet():Array<FleetMachineBundle> {
    return [
      new FleetMachineBundle("bench-mill", BENCH_MILL_ASM, BENCH_MILL_LOCK,
        [new FleetPartBundle("machines.bench-mill.mineral-cast-base", BENCH_MILL_BASE)], []),
      new FleetMachineBundle("cabinet-assembly", CABINET_ASM, CABINET_LOCK,
        [new FleetPartBundle("machines.cabinet-assembly.din-backpanel", CABINET_PANEL)], []),
      new FleetMachineBundle("cnc-router", CNC_ASM, CNC_LOCK,
        [new FleetPartBundle("parts/nema-mount-plate", CNC_PLATE)], []),
      new FleetMachineBundle("cobot-arm", COBOT_ASM, COBOT_LOCK, [], []),
      new FleetMachineBundle("corexy", COREXY_ASM, COREXY_LOCK, [], []),
      new FleetMachineBundle("foam-cutter", FOAM_ASM, FOAM_LOCK, [], []),
      new FleetMachineBundle("gantry-picker", PICKER_ASM, PICKER_LOCK,
        [new FleetPartBundle("parts/vacuum-ejector", PICKER_EJECTOR)], []),
      new FleetMachineBundle("gantry-welder", GWELDER_ASM, GWELDER_LOCK, [
        new FleetPartBundle("parts/mig-power-source", GWELDER_PSU),
        new FleetPartBundle("parts/gas-supply", GWELDER_GAS)
      ], []),
      new FleetMachineBundle("machine-tending", TENDING_ASM, TENDING_LOCK, [
        new FleetPartBundle("machines.machine-tending.cnc-column-base", TENDING_CNC),
        new FleetPartBundle("machines.machine-tending.tending-drawer-tray", TENDING_DRAWER)
      ], [new FleetSubAssemblyBundle("machines.robot-arm", ROBOT_ARM_ASM)]),
      new FleetMachineBundle("mobile-base", MOBILE_ASM, MOBILE_LOCK,
        [new FleetPartBundle("project.mobile-base.sensor-deck", MOBILE_DECK)], []),
      new FleetMachineBundle("overhead-arm", OVERHEAD_ASM, OVERHEAD_LOCK,
        [new FleetPartBundle("machines.overhead-arm.overhead-mount-plate", OVERHEAD_PLATE)], []),
      new FleetMachineBundle("picking-station", PICKING_ASM, PICKING_LOCK,
        [new FleetPartBundle("machines.picking-station.picking-tote", PICKING_TOTE)], []),
      new FleetMachineBundle("press-brake", PRESS_ASM, PRESS_LOCK,
        [new FleetPartBundle("machines.press-brake.backgauge-finger", PRESS_FINGER)], []),
      new FleetMachineBundle("printer", PRINTER_ASM, PRINTER_LOCK,
        [new FleetPartBundle("project.printer.print-bed", PRINTER_BED)], []),
      new FleetMachineBundle("robot-arm", ROBOT_ARM_ASM, ROBOT_ARM_LOCK,
        [new FleetPartBundle("machines.robot-arm.robot-pedestal", ROBOT_ARM_PED)], []),
      new FleetMachineBundle("robot-screwdriver", SCREWDRIVER_ASM, SCREWDRIVER_LOCK,
        [new FleetPartBundle("machines.robot-screwdriver.screw-feeder-bowl", SCREWDRIVER_FEEDER)], []),
      new FleetMachineBundle("robot-welder", RWELDER_ASM, RWELDER_LOCK, [
        new FleetPartBundle("machines.robot-welder.welder-pedestal", RWELDER_PED),
        new FleetPartBundle("machines.robot-welder.mig-torch-eoat", RWELDER_TORCH)
      ], [new FleetSubAssemblyBundle("machines.robot-welder.welding-robot-unit", RWELDER_UNIT)]),
      new FleetMachineBundle("sheet-router", SHEET_ASM, SHEET_LOCK,
        [new FleetPartBundle("project.sheet-router.spindle-carriage-plate", SHEET_PLATE)], []),
      new FleetMachineBundle("track-arm", TRACK_ASM, TRACK_LOCK,
        [new FleetPartBundle("machines.track-arm.track-riser-plate", TRACK_RISER)], []),
      new FleetMachineBundle("xyz-stage", XYZ_ASM, XYZ_LOCK, [], [])
    ];
  }

  static function buildFullRegistry(machines:Array<FleetMachineBundle>):ComponentRegistry {
    final registry = new ComponentRegistry();
    MachineKitBlueprints.registerAll(registry).unwrap();

    final seenParts = new Map<String, Bool>();
    for (m in machines) {
      for (p in m.parts) {
        if (seenParts.exists(p.id)) continue;
        seenParts.set(p.id, true);
        registry.register(PurePartComponent.describe(p.id, p.source, "1.0.0").unwrap()).unwrap();
      }
    }

    final seenSubs = new Map<String, Bool>();
    for (m in machines) {
      for (s in m.subAssemblies) {
        if (seenSubs.exists(s.id)) continue;
        seenSubs.set(s.id, true);
        ComponentAssembly.registerSubAssembly(registry, s.id, "1.0.0", s.source).unwrap();
      }
    }
    return registry;
  }

  public static function runAll():Void {
    final machines = fleet();
    Expect.equal(machines.length, 20);
    final registry = buildFullRegistry(machines);

    testMjcfEdgeCasesAndExactProxyBounds(registry);

    println("=== 20-Machine SimKit-Assembly -> MJCF -> Live MuJoCo Fleet Gate ===");
    println("machine              | bodies | joints | act | mjcf_B | drift_mm | act_delta");
    println("---------------------+--------+--------+-----+--------+----------+----------");

    var totalBodies = 0;
    var totalJoints = 0;
    var totalActuated = 0;

    for (m in machines) {
      // 1. Open, evaluate, and verify lockfile == Pinned with 0 errors.
      final evaluated = ComponentAssembly.open(m.assemblySource, registry).unwrap();
      if (evaluated.hasErrors()) {
        throw 'Machine "${m.id}" evaluated with errors: ${evaluated.diagnostics.length} diagnostics';
      }
      Expect.equal(evaluated.unresolved.length, 0);
      Expect.that(evaluated.resolved.length >= 2);

      final lockVerify = ComponentLockfile.verify(evaluated, m.lockSource).unwrap();
      if (!lockVerify.clean || lockVerify.findings.length != 0) {
        throw 'Machine "${m.id}" lockfile is not cleanly Pinned (${lockVerify.findings.length} findings)';
      }

      // 2. Compile to pure-data AssemblySimModel & validate all physical/kinematic invariants.
      final model = AssemblyArticulationCompiler.compile(evaluated, registry).unwrap();
      Expect.that(model.bodies.length >= 1);
      model.validate().unwrap();

      for (b in model.bodies) {
        if (b.motionType == MotionType.Dynamic) {
          Expect.that(Math.isFinite(b.massKg) && b.massKg > 0.0);
          Expect.that(b.inertiaTensorKgM2[0] > 0.0 && b.inertiaTensorKgM2[4] > 0.0 && b.inertiaTensorKgM2[8] > 0.0);
        }
        if (!b.isSubAssemblyContainer) {
          final box = b.proxyBox;
          Expect.that(box != null);
          if (box != null) {
            Expect.that(box.halfX > 0.0 && box.halfY > 0.0 && box.halfZ > 0.0);
          }
        }
      }

      // 3. Emit MJCF (both NoSelfCollision and RestFiltered) & validate structural/name invariants.
      final mjcfXml = AssemblyMjcf.emit(model, {
        timestep: 0.005,
        gravity: [0.0, 0.0, -9.81],
        collisionMode: AssemblyCollisionMode.NoSelfCollision
      }).unwrap();
      final mjcfStats = AssemblyMjcf.validate(model, mjcfXml).unwrap();
      Expect.equal(mjcfStats.bodyCount, model.bodies.length);
      Expect.equal(mjcfStats.actuatorCount, model.actuatedJoints.length);

      final restFilteredXml = AssemblyMjcf.emit(model, {
        collisionMode: AssemblyCollisionMode.RestFiltered
      }).unwrap();
      AssemblyMjcf.validate(model, restFilteredXml).unwrap();

      // 4. Load into live MuJoCo physics world and step 100 ticks under gravity.
      final bridge = AssemblySimBridge.fromModel(model, AssemblyBackend.Mujoco, {
        collisionMode: AssemblyCollisionMode.NoSelfCollision
      }, {
        timestep: 0.005,
        physicsSubsteps: 2,
        gravity: [0.0, 0.0, -9.81]
      }).unwrap();
      defer bridge.dispose();

      Expect.that(bridge.isFinite());
      final initialPoses = bridge.allBodyPoses();

      bridge.step(100);
      Expect.equal(bridge.stepCount(), 100);
      Expect.that(bridge.isFinite());

      var maxDriftM = 0.0;
      for (b in model.bodies) {
        final before = initialPoses.get(b.id);
        final after = bridge.bodyPose(b.id);
        final qNorm = Math.sqrt(after.qx * after.qx + after.qy * after.qy + after.qz * after.qz
          + after.qw * after.qw);
        if (!Math.isFinite(qNorm) || Math.abs(qNorm - 1.0) > 1e-3) {
          throw 'Machine "${m.id}" body "${b.id}" quaternion drifted off unit sphere (norm=$qNorm)';
        }
        if (before != null) {
          final drift = AssemblyPoseMath.positionDistanceM(before, after);
          if (!Math.isFinite(drift)) {
            throw 'Machine "${m.id}" body "${b.id}" produced non-finite drift';
          }
          if (drift > maxDriftM) maxDriftM = drift;
        }
      }
      if (maxDriftM > 0.02) {
        throw 'Machine "${m.id}" exceeded 100-step drift bound: ${maxDriftM * 1000.0}mm > 20mm';
      }

      // 5. Verify RestFiltered collision mode is also stable in live MuJoCo (no step-1 overlap explosion).
      final rfBridge = AssemblySimBridge.fromModel(model, AssemblyBackend.Mujoco, {
        collisionMode: AssemblyCollisionMode.RestFiltered
      }, {
        timestep: 0.005,
        physicsSubsteps: 2,
        gravity: [0.0, 0.0, -9.81]
      }).unwrap();
      defer rfBridge.dispose();
      rfBridge.step(20);
      Expect.that(rfBridge.isFinite());

      // 6. For machines with movable joints, command a mid-range target & verify directed motion within limits.
      var actSummary = "-";
      if (model.actuatedJoints.length > 0) {
        final joint = model.actuatedJoints[0];
        final startPos = bridge.jointState(joint.id).position;
        final targetSi = if (joint.limited) {
          final span = joint.upperLimitSi - joint.lowerLimitSi;
          final mid = joint.lowerLimitSi + span * 0.5;
          Math.abs(mid - startPos) >= span * 0.15 ? mid : (joint.lowerLimitSi + span * 0.75);
        } else {
          startPos + (joint.kind == AssemblyJointKind.Prismatic ? 0.05 : 0.4);
        };
        final expectedDir = targetSi > startPos ? 1.0 : -1.0;

        bridge.setJointTarget(joint.id, targetSi);
        bridge.step(150);
        Expect.that(bridge.isFinite());

        final endPos = bridge.jointState(joint.id).position;
        final delta = endPos - startPos;
        if (delta * expectedDir <= 0.01) {
          throw 'Machine "${m.id}" joint "${joint.id}" failed to move toward target ($startPos -> $targetSi, got $endPos)';
        }
        if (joint.limited && (endPos < joint.lowerLimitSi - 1e-3 || endPos > joint.upperLimitSi + 1e-3)) {
          throw 'Machine "${m.id}" joint "${joint.id}" violated limits [${joint.lowerLimitSi}, ${joint.upperLimitSi}]: got $endPos';
        }
        actSummary = joint.kind == AssemblyJointKind.Prismatic
          ? '+${round2(Math.abs(delta) * 1000.0)}mm'
          : '+${round2(Math.abs(delta) * AssemblyPoseMath.RAD_TO_DEG)}deg';
      }

      totalBodies += model.bodies.length;
      totalJoints += model.joints.length;
      totalActuated += model.actuatedJoints.length;

      println('${padRight(m.id, 20)} | ${padLeft('${model.bodies.length}', 6)} | ${padLeft('${model.joints.length}', 6)} | ${padLeft('${mjcfStats.actuatorCount}', 3)} | ${padLeft('${mjcfStats.byteLength}', 6)} | ${padLeft('${round3(maxDriftM * 1000.0)}', 8)} | $actSummary');
    }

    println("---------------------+--------+--------+-----+--------+----------+----------");
    println('20/20 machines PASSED (total bodies=$totalBodies, joints=$totalJoints, actuated=$totalActuated)');
  }

  static function testMjcfEdgeCasesAndExactProxyBounds(registry:ComponentRegistry):Void {
    // 1. Verify exact .part.hxon geometry bounds are derived (no longer falling back to 40mm default cube).
    final benchEval = ComponentAssembly.open(BENCH_MILL_ASM, registry).unwrap();
    final benchModel = AssemblyArticulationCompiler.compile(benchEval, registry).unwrap();
    final benchBaseBox = benchModel.body("base")?.proxyBox;
    Expect.that(benchBaseBox != null);
    if (benchBaseBox != null) {
      // Mineral-cast base: 640x760 bed + 820mm column on 240mm bed => total Z = 1060mm (halfZ = 0.53m).
      Expect.that(Math.abs(benchBaseBox.halfX - 0.32) < 0.01);
      Expect.that(Math.abs(benchBaseBox.halfY - 0.38) < 0.01);
      Expect.that(Math.abs(benchBaseBox.halfZ - 0.53) < 0.02);
    }

    final cabEval = ComponentAssembly.open(CABINET_ASM, registry).unwrap();
    final cabModel = AssemblyArticulationCompiler.compile(cabEval, registry).unwrap();
    final panelBox = cabModel.body("backpanel")?.proxyBox;
    Expect.that(panelBox != null);
    if (panelBox != null) {
      // DIN backpanel: 780mm X, 10mm Y, 680mm Z -> halfX=0.39, halfY=0.005, halfZ=0.34.
      Expect.that(Math.abs(panelBox.halfX - 0.39) < 0.01);
      Expect.that(Math.abs(panelBox.halfZ - 0.34) < 0.01);
    }
    // ServoBlueprint uses `zMin` on boxes; verify drive_x gets full negative-Z body bounds.
    final servoBox = cabModel.body("drive_x")?.proxyBox;
    Expect.that(servoBox != null);
    if (servoBox != null) {
      Expect.that(servoBox.halfZ > 0.05);
    }

    final gwEval = ComponentAssembly.open(GWELDER_ASM, registry).unwrap();
    final gwModel = AssemblyArticulationCompiler.compile(gwEval, registry).unwrap();
    final gasBox = gwModel.body("gas_cylinder")?.proxyBox;
    Expect.that(gasBox != null);
    if (gasBox != null) {
      // Gas cylinder: radius 115mm, height 1200mm -> halfX=0.115, halfY=0.115, halfZ=0.60.
      Expect.that(Math.abs(gasBox.halfX - 0.115) < 0.01);
      Expect.that(Math.abs(gasBox.halfZ - 0.60) < 0.01);
    }

    // 2. Verify XML attribute escaping & dynamic root <freejoint> emission in AssemblyMjcf.
    final pickEval = ComponentAssembly.open(PICKING_ASM, registry).unwrap();
    final pickDynModel = AssemblyArticulationCompiler.compile(pickEval, registry, {
      rootMotionType: MotionType.Dynamic
    }).unwrap();
    final specialXml = AssemblyMjcf.emit(pickDynModel, {
      modelName: 'Pick & "Place" <Cell> \'#1\''
    }).unwrap();
    Expect.that(specialXml.contains("<freejoint "));
    Expect.that(specialXml.contains('model="Pick &amp; &quot;Place&quot; &lt;Cell&gt; &apos;#1&apos;"'));
    AssemblyMjcf.validate(pickDynModel, specialXml).unwrap();

    // 3. Verify MJCF actuator + contact exclude + joint attributes on machine-tending (sub-assembly + prismatic joint).
    final tendEval = ComponentAssembly.open(TENDING_ASM, registry).unwrap();
    final tendXml = AssemblyMjcf.emitFromEvaluated(tendEval, registry).unwrap();
    Expect.that(tendXml.contains('<body name="robot_arm_unit/pedestal"'));
    Expect.that(tendXml.contains('<body name="robot_arm_unit/arm"'));
    Expect.that(tendXml.contains('<body name="robot_arm_unit/gripper"'));
    Expect.that(tendXml.contains('<joint name="j_tending_drawer" type="slide"'));
    Expect.that(tendXml.contains('limited="true" range="0 0.2"'));
    Expect.that(tendXml.contains('<position name="act_j_tending_drawer" joint="j_tending_drawer"'));
    Expect.that(tendXml.contains("<contact>"));
    Expect.that(tendXml.contains("<exclude "));
  }

  static function round2(v:Float):Float return Math.round(v * 100.0) / 100.0;

  static function round3(v:Float):Float return Math.round(v * 1000.0) / 1000.0;

  static function padRight(s:String, width:Int):String {
    var out = s;
    while (out.byteLength() < width) out += " ";
    return out;
  }

  static function padLeft(s:String, width:Int):String {
    var out = s;
    while (out.byteLength() < width) out = " " + out;
    return out;
  }
}
