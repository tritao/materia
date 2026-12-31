import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.authoring.PurePartComponent;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.machine.blueprints.MachineKitBlueprints;
import materia.project.authoring.ComponentAssembly;
import materia.sim.MotionType;
import materia.sim.assembly.AssemblyArticulationCompiler;
import materia.sim.assembly.AssemblyMjcf;
import materia.sim.assembly.AssemblyPoseMath;
import materia.sim.assembly.AssemblySimBridge;
import materia.sim.assembly.AssemblySimModel.AssemblyBackend;
import materia.sim.assembly.AssemblySimModel.AssemblyCollisionMode;
import materia.sim.assembly.AssemblySimModel.AssemblyJointKind;
import materia.sim.assembly.AssemblySimModel.AssemblyProxyBox;
import materia.spatial.Transform3;
import std.expression.Value;
import std.test.Expect;
import std.units.AngularVelocity;
import std.units.Speed;

/**
 * Pure-data articulation compiler + live headless SimKit/MuJoCo verification tests
 * for direct `.assembly.hxon` -> SimKit/MuJoCo simulation (zero legacy MachineKit wrappers).
 */
class AssemblySimBridgeTests {
  static final ROBOT_ARM_ASSEMBLY = Embed.text("../../../../../machines/robot-arm/robot-arm.assembly.hxon");
  static final ROBOT_ARM_PEDESTAL = Embed.text("../../../../../machines/robot-arm/parts/robot-pedestal.part.hxon");

  static final PICKING_ASSEMBLY = Embed.text("../../../../../machines/picking-station/picking-station.assembly.hxon");
  static final PICKING_TOTE = Embed.text("../../../../../machines/picking-station/parts/picking-tote.part.hxon");

  static final TENDING_ASSEMBLY = Embed.text("../../../../../machines/machine-tending/machine-tending.assembly.hxon");
  static final TENDING_CNC_BASE = Embed.text("../../../../../machines/machine-tending/parts/cnc-column-base.part.hxon");
  static final TENDING_DRAWER =
    Embed.text("../../../../../machines/machine-tending/parts/tending-drawer-tray.part.hxon");

  static function main():Void {
    testPoseMathRoundTrip();
    testSyntheticMultiJointCompileAndSim();
    testTypedUnitsBoundaryAndErrors();
    testSubAssemblyExpansionAndMotion();
    testCompiledBoundsOverridePropagation();
    testMjcfPortSitesAndValidation();
    testRedundantFixedMateAndCollisionModes();
    testRealPickingStationMujoco();
    testRealMachineTendingMujoco();
    AllMachinesMujocoFleetTests.runAll();
    println("SimKit assembly bridge tests PASSED (pose math, synthetic multi-joint, typed units, sub-assemblies, picking-station, machine-tending, 20-machine fleet)");
  }

  static function approx(a:Float, b:Float, tol:Float, msg:String):Void {
    if (!Math.isFinite(a) || !Math.isFinite(b) || Math.abs(a - b) > tol) {
      throw '$msg: expected $b (+/- $tol), got $a (diff=${Math.abs(a - b)})';
    }
  }

  static function assertPosesMatch(actual:Transform3, expectedBp:BlueprintPose, posTolM:Float, rotTolRad:Float,
      label:String):Void {
    final expected = AssemblyPoseMath.blueprintPoseToTransform3(expectedBp);
    final posErr = AssemblyPoseMath.positionDistanceM(actual, expected);
    final rotErr = AssemblyPoseMath.angularDistanceRad(actual, expected);
    if (!Math.isFinite(posErr) || posErr > posTolM) {
      throw '$label position mismatch: err=${posErr}m (tol=${posTolM}m), actual=(${actual.x}, ${actual.y}, ${actual.z}), expected=(${expected.x}, ${expected.y}, ${expected.z})';
    }
    if (!Math.isFinite(rotErr) || rotErr > rotTolRad) {
      throw '$label rotation mismatch: err=${rotErr}rad (tol=${rotTolRad}rad)';
    }
  }

  static function testPoseMathRoundTrip():Void {
    final samples:Array<BlueprintPose> = [
      BlueprintPose.identity(),
      BlueprintPose.translate(125.0, -340.0, 850.0),
      // 90 deg yaw (+Z)
      BlueprintPose(10.0, 20.0, 30.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0),
      // 180 deg about X (r00 largest branch)
      BlueprintPose(-50.0, 0.0, 100.0, 1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, -1.0),
      // 180 deg about Y (r11 largest branch)
      BlueprintPose(0.0, 75.0, -25.0, -1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, -1.0),
      // 180 deg about Z (r22 largest branch)
      BlueprintPose(300.0, 400.0, 500.0, -1.0, 0.0, 0.0, 0.0, -1.0, 0.0, 0.0, 0.0, 1.0)
    ];
    for (i in 0...samples.length) {
      final orig = samples[i];
      final t = AssemblyPoseMath.blueprintPoseToTransform3(orig);
      final back = AssemblyPoseMath.transform3ToBlueprintPose(t);
      approx(back.ox, orig.ox, 1e-6, 'sample $i ox');
      approx(back.oy, orig.oy, 1e-6, 'sample $i oy');
      approx(back.oz, orig.oz, 1e-6, 'sample $i oz');
      approx(back.xx, orig.xx, 1e-6, 'sample $i xx');
      approx(back.xy, orig.xy, 1e-6, 'sample $i xy');
      approx(back.xz, orig.xz, 1e-6, 'sample $i xz');
      approx(back.yx, orig.yx, 1e-6, 'sample $i yx');
      approx(back.yy, orig.yy, 1e-6, 'sample $i yy');
      approx(back.yz, orig.yz, 1e-6, 'sample $i yz');
      approx(back.zx, orig.zx, 1e-6, 'sample $i zx');
      approx(back.zy, orig.zy, 1e-6, 'sample $i zy');
      approx(back.zz, orig.zz, 1e-6, 'sample $i zz');
    }

    // Verify Layer 1 BlueprintPose delegation helpers on AssemblyPoseMath.
    final bpA = BlueprintPose.fromEulerDeg(10.0, 20.0, 30.0, 90.0, 0.0, 0.0);
    final bpB = BlueprintPose.translate(100.0, 0.0, 0.0);
    final composed = AssemblyPoseMath.composeBlueprintPose(bpA, bpB);
    approx(composed.ox, 10.0, 1e-6, "composeBlueprintPose ox");
    approx(composed.oy, 120.0, 1e-6, "composeBlueprintPose oy");
    approx(composed.oz, 30.0, 1e-6, "composeBlueprintPose oz");
    Expect.that(AssemblyPoseMath.blueprintPosePositionError(bpA, composed).approxEqual(100mm, 1um));
    Expect.that(AssemblyPoseMath.blueprintPoseRotationError(BlueprintPose.identity(), bpA).approxEqual(90deg, 1e-6rad));
  }

  static function testCompiledBoundsOverridePropagation():Void {
    final registry = buildSyntheticRegistry();
    // Register a part with NO explicit mass facet so we verify overridden bounds also drive mass/inertia.
    final noMassBp = Blueprint("test.cad_plate", "1.0.0",
      Blueprint.hxonBody("test.cad_plate",
      'part "Plate" { import "Body" #a1 { asset = "plate.step" sha256 = "deadbeef" } }',
      Map()), [
        BlueprintPort.datum("in", "mount", BlueprintPose.identity())
      ], [], [], [PinnedAssetRef("plate.step", "deadbeef", "step")]);
    registry.register(ComponentDescriptor({id: "test.cad_plate", label: "CAD Plate", version: "1.0.0",
      sourceKind: Code}, [], [],
      (_inputs, _host) -> Ok(noMassBp), (_inputs, _host) -> InterfaceState(Map(), []))).unwrap();

    final evaluated = ComponentAssembly.open(SYNTHETIC_CHAIN_HXON, registry).unwrap();
    final overrides:Map<String, AssemblyProxyBox> = [
      "base" => AssemblyProxyBox(0.015, -0.025, 0.06, 0.125, 0.140, 0.065),
      "link1" => AssemblyProxyBox(0.14, 0.0, 0.02, 0.16, 0.045, 0.035),
      "slider" => AssemblyProxyBox(0.0, 0.01, 0.045, 0.055, 0.050, 0.048)
    ];

    final model = AssemblyArticulationCompiler.compile(evaluated, registry, null, overrides).unwrap();
    final baseBox = model.body("base")?.proxyBox;
    Expect.that(baseBox != null);
    if (baseBox != null) {
      approx(baseBox.centerX, 0.015, 1e-9, "overridden base centerX");
      approx(baseBox.centerY, -0.025, 1e-9, "overridden base centerY");
      approx(baseBox.centerZ, 0.06, 1e-9, "overridden base centerZ");
      approx(baseBox.halfX, 0.125, 1e-9, "overridden base halfX");
      approx(baseBox.halfY, 0.140, 1e-9, "overridden base halfY");
      approx(baseBox.halfZ, 0.065, 1e-9, "overridden base halfZ");
    }
    final linkSpec = model.body("link1");
    Expect.that(linkSpec != null && linkSpec.proxyBox != null);
    if (linkSpec != null && linkSpec.proxyBox != null) {
      approx(linkSpec.proxyBox.centerX, 0.14, 1e-9, "overridden link1 centerX");
      approx(linkSpec.proxyBox.halfX, 0.16, 1e-9, "overridden link1 halfX");
      approx(linkSpec.proxyBox.halfY, 0.045, 1e-9, "overridden link1 halfY");
      approx(linkSpec.proxyBox.halfZ, 0.035, 1e-9, "overridden link1 halfZ");
      approx(linkSpec.centerOfMassM[0], 0.14, 1e-9, "overridden link1 CoM X");
      approx(linkSpec.centerOfMassM[2], 0.02, 1e-9, "overridden link1 CoM Z");
    }
    // Non-overridden occurrence falls back cleanly to heuristic deriveProxyBox.
    final wristBox = model.body("wrist")?.proxyBox;
    Expect.that(wristBox != null);
    if (wristBox != null) {
      approx(wristBox.halfX, 0.025, 1e-6, "fallback wrist halfX");
      approx(wristBox.halfZ, 0.06, 1e-6, "fallback wrist halfZ");
    }

    // Verify overridden bounds flow into live MuJoCo bridge and drive kinematics accurately.
    final bridge = AssemblySimBridge.fromEvaluated(evaluated, registry, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }, overrides).unwrap();
    defer bridge.dispose();
    final sliderBox = bridge.model.body("slider")?.proxyBox;
    Expect.that(sliderBox != null);
    if (sliderBox != null) {
      approx(sliderBox.halfX, 0.055, 1e-9, "bridge slider halfX");
      approx(sliderBox.halfY, 0.050, 1e-9, "bridge slider halfY");
      approx(sliderBox.halfZ, 0.048, 1e-9, "bridge slider halfZ");
    }
    Expect.that(bridge.driveToTargetsAuthoring(["j_yaw" => 45.0, "j_slide" => 120.0], 400, 1e-3));
    Expect.that(bridge.isFinite());

    // Verify overridden bounds drive mass & inertia when no explicit mass facet is declared.
    final plateAsm =
      '
assembly "Plate Override Mass" #plate_asm {
  length_unit = "mm"
  use "base" { component = "test.base" version = "1.0.0" }
  use "plate" { component = "test.cad_plate" version = "1.0.0" }
  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm }
  component "Plate" #plate { of = "plate" }
  mate "Hinge" #j_hinge {
    from = "base.top"
    to = "plate.in"
    kind = "revolute"
    axis = "z"
    min = -90deg
    max = 90deg
    value = 0deg
  }
}
';
    final plateEval = ComponentAssembly.open(plateAsm, registry).unwrap();
    final plateOverrides:Map<String, AssemblyProxyBox> = [
      "plate" => AssemblyProxyBox(0.05, 0.0, 0.01, 0.1, 0.05, 0.02)
    ];
    final plateModel = AssemblyArticulationCompiler.compile(plateEval, registry, {defaultDensityKgM3: 2000.0},
      plateOverrides).unwrap();
    final plateBody = plateModel.body("plate");
    Expect.that(plateBody != null && plateBody.proxyBox != null);
    if (plateBody != null && plateBody.proxyBox != null) {
      // Box volume = (0.2 * 0.1 * 0.04) m^3 = 0.0008 m^3; mass = 0.0008 * 2000 = 1.6 kg.
      approx(plateBody.massKg, 1.6, 1e-6, "plate mass derived from overridden CAD bounds");
      approx(plateBody.centerOfMassM[0], 0.05, 1e-9, "plate CoM from overridden CAD bounds");
    }
  }

  static function makeBoxComponent(id:String, sxMm:Float, syMm:Float, szMm:Float, massKg:Float,
      ports:Array<BlueprintPort>):ComponentDescriptor {
    final features = [
      BlueprintFeature("body", "box", [
        "x" => Number(sxMm, "length"),
        "y" => Number(syMm, "length"),
        "z" => Number(szMm, "length")
      ])
    ];
    final facets = [
      BlueprintFacet("machinekit.purchasing", [
        "partNumber" => Text('TEST-$id'),
        "mass" => Number(massKg, "mass")
      ])
    ];
    final bp = Blueprint(id, "1.0.0", Blueprint.featuresBody(features), ports, facets, []);
    return ComponentDescriptor({id: id, label: id, version: "1.0.0", sourceKind: Code}, [], [],
      (_inputs, _host) -> Ok(bp),
      (_inputs, _host) -> InterfaceState(Map(), []));
  }

  static function buildSyntheticRegistry():ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    registry.register(makeBoxComponent("test.base", 200.0, 200.0, 100.0, 10.0, [
      BlueprintPort.datum("top", "mount", BlueprintPose.translate(0.0, 0.0, 100.0))
    ])).unwrap();
    registry.register(makeBoxComponent("test.link", 300.0, 60.0, 60.0, 2.5, [
      BlueprintPort.datum("in", "mount", BlueprintPose.identity()),
      BlueprintPort.datum("out", "mount", BlueprintPose.translate(300.0, 0.0, 0.0))
    ])).unwrap();
    registry.register(makeBoxComponent("test.slider", 80.0, 80.0, 80.0, 1.5, [
      BlueprintPort.datum("in", "mount", BlueprintPose.identity()),
      BlueprintPort.datum("out", "mount", BlueprintPose.translate(0.0, 0.0, 80.0))
    ])).unwrap();
    registry.register(makeBoxComponent("test.wrist", 50.0, 50.0, 120.0, 1.0, [
      BlueprintPort.datum("in", "mount", BlueprintPose.identity()),
      BlueprintPort.datum("tip", "mount", BlueprintPose.translate(0.0, 0.0, 120.0))
    ])).unwrap();
    registry.register(makeBoxComponent("test.tool", 40.0, 40.0, 90.0, 0.5, [
      BlueprintPort.datum("mount", "mount", BlueprintPose.identity()),
      BlueprintPort.datum("tcp", "tcp", BlueprintPose.translate(0.0, 0.0, 90.0))
    ])).unwrap();
    return registry;
  }

  static final SYNTHETIC_CHAIN_HXON = '
assembly "Synthetic 4-Joint Kinematic Chain" #synth_chain {
  length_unit = "mm"

  use "base" { component = "test.base" version = "1.0.0" }
  use "link" { component = "test.link" version = "1.0.0" }
  use "slider" { component = "test.slider" version = "1.0.0" }
  use "wrist" { component = "test.wrist" version = "1.0.0" }
  use "tool" { component = "test.tool" version = "1.0.0" }

  component "Base Pedestal" #base {
    of = "base"
    x = 100mm
    y = -50mm
    z = 0mm
    yaw = 30deg
  }
  component "Turret Link" #link1 {
    of = "link"
  }
  component "Slide Carriage" #slider {
    of = "slider"
  }
  component "Spinning Wrist" #wrist {
    of = "wrist"
  }
  component "Fixed Tool" #end_effector {
    of = "tool"
  }

  mate "Base Yaw Revolute" #j_yaw {
    from = "base.top"
    to = "link1.in"
    kind = "revolute"
    axis = "z"
    min = -90deg
    max = 90deg
    value = 15deg
    home = 0deg
  }
  mate "Arm Prismatic Slide" #j_slide {
    from = "link1.out"
    to = "slider.in"
    kind = "prismatic"
    axis = "x"
    min = 0mm
    max = 200mm
    value = 40mm
    home = 10mm
  }
  mate "Wrist Continuous Roll" #j_spin {
    from = "slider.out"
    to = "wrist.in"
    kind = "continuous"
    axis = "y"
    value = 0deg
    home = 0deg
  }
  mate "Tool Fixed Mount" #m_tool {
    from = "wrist.tip"
    to = "end_effector.mount"
    kind = "fixed"
  }
}
';

  static function testSyntheticMultiJointCompileAndSim():Void {
    final registry = buildSyntheticRegistry();
    final evaluated = ComponentAssembly.open(SYNTHETIC_CHAIN_HXON, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.resolved.length, 5);
    Expect.equal(evaluated.mates.length, 4);

    // 1. Pure-data compilation checks.
    final model = AssemblyArticulationCompiler.compile(evaluated, registry).unwrap();
    Expect.equal(model.bodies.length, 5);
    Expect.equal(model.joints.length, 4);
    Expect.equal(model.actuatedJoints.length, 3);
    Expect.equal(model.warnings.length, 0);

    final baseSpec = model.body("base");
    Expect.that(baseSpec != null);
    if (baseSpec != null) {
      Expect.equal(baseSpec.motionType, MotionType.Static);
      approx(baseSpec.massKg, 0.0, 1e-9, "static base mass");
      Expect.that(baseSpec.proxyBox != null);
      if (baseSpec.proxyBox != null) {
        approx(baseSpec.proxyBox.halfX, 0.1, 1e-6, "base halfX");
        approx(baseSpec.proxyBox.halfY, 0.1, 1e-6, "base halfY");
        approx(baseSpec.proxyBox.halfZ, 0.05, 1e-6, "base halfZ");
      }
    }

    final linkSpec = model.body("link1");
    Expect.that(linkSpec != null);
    if (linkSpec != null) {
      Expect.equal(linkSpec.motionType, MotionType.Dynamic);
      approx(linkSpec.massKg, 2.5, 1e-6, "link1 explicit facet mass");
      // Rest pose must be at q = 0 (NOT shifted by j_yaw = 15deg)!
      final zeroEval = evaluated.withJointValues(["j_yaw" => 0.0, "j_slide" => 0.0, "j_spin" => 0.0],
        registry).unwrap();
      final zeroLink = zeroEval.occurrence("link1");
      Expect.that(zeroLink != null);
      if (zeroLink != null) assertPosesMatch(linkSpec.restWorldPose, zeroLink.pose, 1e-6, 1e-6, "link1 rest pose");
    }

    final jYaw = model.joint("j_yaw");
    Expect.that(jYaw != null);
    if (jYaw != null) {
      Expect.equal(jYaw.kind, AssemblyJointKind.Revolute);
      Expect.that(jYaw.limited);
      approx(jYaw.lowerLimitSi, -Math.PI * 0.5, 1e-9, "j_yaw lowerLimit rad");
      approx(jYaw.upperLimitSi, Math.PI * 0.5, 1e-9, "j_yaw upperLimit rad");
      approx(jYaw.initialValueSi, 15.0 * AssemblyPoseMath.DEG_TO_RAD, 1e-9, "j_yaw initial rad");
      approx(jYaw.homeValueSi, 0.0, 1e-9, "j_yaw home rad");
    }

    final jSlide = model.joint("j_slide");
    Expect.that(jSlide != null);
    if (jSlide != null) {
      Expect.equal(jSlide.kind, AssemblyJointKind.Prismatic);
      Expect.that(jSlide.limited);
      approx(jSlide.lowerLimitSi, 0.0, 1e-9, "j_slide lowerLimit m");
      approx(jSlide.upperLimitSi, 0.2, 1e-9, "j_slide upperLimit m");
      approx(jSlide.initialValueSi, 0.04, 1e-9, "j_slide initial m");
      approx(jSlide.homeValueSi, 0.01, 1e-9, "j_slide home m");
    }

    final jSpin = model.joint("j_spin");
    Expect.that(jSpin != null);
    if (jSpin != null) {
      Expect.equal(jSpin.kind, AssemblyJointKind.Continuous);
      Expect.that(!jSpin.limited);
    }

    final mTool = model.joint("m_tool");
    Expect.that(mTool != null);
    if (mTool != null) {
      Expect.equal(mTool.kind, AssemblyJointKind.Fixed);
      Expect.that(!mTool.isActuated());
    }

    // 2. Live MuJoCo execution & exact FK agreement against EvaluatedAssembly.withJointValues.
    final bridge = AssemblySimBridge.fromEvaluated(evaluated, registry, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }).unwrap();
    defer bridge.dispose();

    Expect.that(bridge.isFinite());
    // Verify initial seeded poses match EvaluatedAssembly at (j_yaw=15deg, j_slide=40mm, j_spin=0deg).
    for (occ in evaluated.resolved) {
      assertPosesMatch(bridge.bodyPose(occ.id), occ.pose, 1e-3, 2e-3, 'initial MuJoCo ${occ.id}');
    }

    final configs:Array<Map<String, Float>> = [
      ["j_yaw" => 45.0, "j_slide" => 120.0, "j_spin" => 180.0],
      ["j_yaw" => -60.0, "j_slide" => 180.0, "j_spin" => 450.0],
      ["j_yaw" => 0.0, "j_slide" => 0.0, "j_spin" => -90.0]
    ];
    for (cfgIndex in 0...configs.length) {
      final targets = configs[cfgIndex];
      final converged = bridge.driveToTargetsAuthoring(targets, 400, 1e-3);
      Expect.that(converged);
      Expect.that(bridge.isFinite());

      final expectedEval = evaluated.withJointValues(targets, registry).unwrap();
      for (occ in expectedEval.resolved) {
        assertPosesMatch(bridge.bodyPose(occ.id), occ.pose, 2e-3, 1e-2, 'MuJoCo cfg $cfgIndex ${occ.id}');
      }
      // Also confirm authoring unit readout matches commanded targets.
      approx(bridge.jointPositionAuthoring("j_yaw"), targets.get("j_yaw") ?? 0.0, 0.25, 'cfg $cfgIndex j_yaw deg');
      approx(bridge.jointPositionAuthoring("j_slide"), targets.get("j_slide") ?? 0.0, 0.5, 'cfg $cfgIndex j_slide mm');
      approx(bridge.jointPositionAuthoring("j_spin"), targets.get("j_spin") ?? 0.0, 0.5, 'cfg $cfgIndex j_spin deg');
    }

    // 3. Verify physical joint limit enforcement in MuJoCo (prismatic max = 200mm).
    bridge.setJointTargetAuthoring("j_slide", 350.0, 50.0);
    bridge.step(200);
    Expect.that(bridge.isFinite());
    final clampedMm = bridge.jointPositionAuthoring("j_slide");
    if (clampedMm < 195.0 || clampedMm > 210.0) {
      throw 'Expected MuJoCo physical limit to stop j_slide near 200mm, got ${clampedMm}mm';
    }

    // 4. Verify reset() restores initial state cleanly.
    bridge.reset();
    Expect.equal(bridge.stepCount(), 0);
    approx(bridge.jointPositionAuthoring("j_yaw"), 15.0, 0.05, "reset j_yaw");
    approx(bridge.jointPositionAuthoring("j_slide"), 40.0, 0.1, "reset j_slide");

    // 5. Verify SimKit Core backend produces identical kinematics via setJointState + step.
    final coreBridge = AssemblySimBridge.fromEvaluated(evaluated, registry, AssemblyBackend.Core).unwrap();
    defer coreBridge.dispose();
    final coreTargets:Map<String, Float> = ["j_yaw" => 40.0, "j_slide" => 150.0, "j_spin" => 90.0];
    for (k => v in coreTargets) coreBridge.setJointStateAuthoring(k, v);
    coreBridge.setJointTargetsAuthoring(coreTargets);
    coreBridge.step(5);
    Expect.that(coreBridge.isFinite());
    final coreExpected = evaluated.withJointValues(coreTargets, registry).unwrap();
    for (occ in coreExpected.resolved) {
      assertPosesMatch(coreBridge.bodyPose(occ.id), occ.pose, 1e-3, 2e-3, 'Core backend ${occ.id}');
    }
  }

  static function testTypedUnitsBoundaryAndErrors():Void {
    // 1. AssemblyPoseMath typed unit helpers & suffixed literals.
    Expect.that(AssemblyPoseMath.fromMm(125.0).approxEqual(125mm, 1um));
    approx(AssemblyPoseMath.toMm(0.24m), 240.0, 1e-9, "toMm(0.24m)");
    Expect.that(AssemblyPoseMath.fromDeg(45.0).approxEqual(45deg, 1e-6rad));
    approx(AssemblyPoseMath.toDeg(90deg), 90.0, 1e-9, "toDeg(90deg)");

    final p0 = AssemblyPoseMath.blueprintPoseToTransform3(BlueprintPose.identity());
    final p1 = AssemblyPoseMath.blueprintPoseToTransform3(BlueprintPose.translate(1.5, 0.0, 0.0));
    Expect.that(AssemblyPoseMath.positionErrorLength(p0, p1).approxEqual(1.5mm, 1um));
    Expect.that(AssemblyPoseMath.positionErrorLength(p0, p1) < 2mm);
    final rot90 = AssemblyPoseMath.blueprintPoseToTransform3(BlueprintPose(0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, 0.0,
      0.0, 0.0, 0.0, 1.0));
    Expect.that(AssemblyPoseMath.rotationErrorAngle(p0, rot90).approxEqual(90deg, 1e-6rad));

    // 2. Typed AssemblySimOptions & AssemblySimModel physical accessors.
    final registry = buildSyntheticRegistry();
    final evaluated = ComponentAssembly.open(SYNTHETIC_CHAIN_HXON, registry).unwrap();
    final model = AssemblyArticulationCompiler.compile(evaluated, registry, {
      minMass: 500g,
      maxMass: 50kg,
      defaultHalfExtent: 40mm
    }).unwrap();

    final linkSpec = model.body("link1");
    Expect.that(linkSpec != null);
    if (linkSpec != null) {
      Expect.that(linkSpec.massQuantity().approxEqual(2.5kg, 1g));
      Expect.that(linkSpec.proxyBox != null);
      if (linkSpec.proxyBox != null) {
        Expect.that(linkSpec.proxyBox.sizeX().approxEqual(300mm, 1um));
        Expect.that(linkSpec.proxyBox.sizeY().approxEqual(60mm, 1um));
        Expect.that(linkSpec.proxyBox.halfExtentZ().approxEqual(30mm, 1um));
      }
    }

    final jYaw = model.joint("j_yaw");
    Expect.that(jYaw != null);
    if (jYaw != null) {
      Expect.that(jYaw.isAngular());
      Expect.that(!jYaw.isLinear());
      final loYaw = jYaw.lowerLimitAngle();
      final hiYaw = jYaw.upperLimitAngle();
      final initYaw = jYaw.initialAngle();
      final homeYaw = jYaw.homeAngle();
      Expect.that(loYaw != null && loYaw.approxEqual(-90deg, 1e-6rad));
      Expect.that(hiYaw != null && hiYaw.approxEqual(90deg, 1e-6rad));
      Expect.that(initYaw != null && initYaw.approxEqual(15deg, 1e-6rad));
      Expect.that(homeYaw != null && homeYaw.approxEqual(0deg, 1e-6rad));
      Expect.that(jYaw.lowerLimitLength() == null);
      Expect.that(jYaw.upperLimitLength() == null);
      Expect.that(jYaw.initialLength() == null);
      Expect.that(jYaw.homeLength() == null);
    }

    final jSlide = model.joint("j_slide");
    Expect.that(jSlide != null);
    if (jSlide != null) {
      Expect.that(jSlide.isLinear());
      Expect.that(!jSlide.isAngular());
      final loSlide = jSlide.lowerLimitLength();
      final hiSlide = jSlide.upperLimitLength();
      final initSlide = jSlide.initialLength();
      final homeSlide = jSlide.homeLength();
      Expect.that(loSlide != null && loSlide.approxEqual(0mm, 1um));
      Expect.that(hiSlide != null && hiSlide.approxEqual(200mm, 1um));
      Expect.that(initSlide != null && initSlide.approxEqual(40mm, 1um));
      Expect.that(homeSlide != null && homeSlide.approxEqual(10mm, 1um));
      Expect.that(jSlide.lowerLimitAngle() == null);
      Expect.that(jSlide.upperLimitAngle() == null);
      Expect.that(jSlide.initialAngle() == null);
      Expect.that(jSlide.homeAngle() == null);
    }

    // 3. Live MuJoCo typed driving, reading, stepDuration, and kind-mismatch errors.
    final bridge = AssemblySimBridge.fromModel(model, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }).unwrap();
    defer bridge.dispose();

    Expect.that(bridge.timestep().approxEqual(5ms, 1us));
    bridge.stepDuration(20ms);
    Expect.equal(bridge.stepCount(), 4);
    Expect.that(bridge.simulationTimeQuantity().approxEqual(20ms, 1us));

    // Kind-mismatch and invalid-joint rejection checks.
    Expect.that(bridge.setJointTargetAngle("j_slide", 45deg).isErr());
    Expect.that(bridge.setJointTargetLength("j_yaw", 125mm).isErr());
    Expect.that(bridge.setJointStateAngle("j_slide", 30deg).isErr());
    Expect.that(bridge.setJointStateLength("j_yaw", 50mm).isErr());
    Expect.that(bridge.setJointAngularVelocity("j_slide", AngularVelocity.degPerSec(30.0)).isErr());
    Expect.that(bridge.setJointLinearVelocity("j_yaw", Speed.mmps(50.0)).isErr());
    Expect.that(bridge.jointAngle("j_slide").isErr());
    Expect.that(bridge.jointLength("j_yaw").isErr());
    Expect.that(bridge.driveToJointAngle("j_slide", 30deg).isErr());
    Expect.that(bridge.driveToJointLength("j_yaw", 50mm).isErr());
    Expect.that(bridge.setJointTargetAngle("m_tool", 10deg).isErr());
    Expect.that(bridge.setJointTargetLength("nonexistent_joint", 10mm).isErr());

    // Drive revolute (45deg), prismatic (125mm), and continuous (450deg) with typed quantities.
    final yawSettled = bridge.driveToJointAngle("j_yaw", 45deg, 400, 5ms, 0.5deg).unwrap();
    final slideSettled = bridge.driveToJointLength("j_slide", 125mm, 400, 5ms, 1mm).unwrap();
    final spinSettled = bridge.driveToJointAngle("j_spin", 450deg, 600, 5ms, 0.5deg).unwrap();

    Expect.that(yawSettled.approxEqual(45deg, 0.5deg));
    Expect.that(slideSettled.approxEqual(125mm, 1mm));
    Expect.that(spinSettled.approxEqual(450deg, 0.5deg));
    Expect.that(bridge.jointAngle("j_yaw").unwrap().approxEqual(45deg, 0.5deg));
    Expect.that(bridge.jointLength("j_slide").unwrap().approxEqual(125mm, 1mm));
    Expect.that(bridge.jointAngle("j_spin").unwrap().approxEqual(450deg, 0.5deg));

    // Verify full FK pose agreement using typed Length (< 2mm) and Angle (< 0.6deg) errors.
    final expectedEval = evaluated.withJointValues(["j_yaw" => 45.0, "j_slide" => 125.0, "j_spin" => 450.0],
      registry).unwrap();
    for (occ in expectedEval.resolved) {
      final expectedT = AssemblyPoseMath.blueprintPoseToTransform3(occ.pose);
      final actualT = bridge.bodyPose(occ.id);
      Expect.that(AssemblyPoseMath.positionErrorLength(actualT, expectedT) < 2mm);
      Expect.that(AssemblyPoseMath.rotationErrorAngle(actualT, expectedT) < 0.6deg);
    }

    // Exercise setJointTargetAngle / setJointTargetLength + stepDuration on Core backend via setJointState*.
    final coreBridge = AssemblySimBridge.fromModel(model, AssemblyBackend.Core).unwrap();
    defer coreBridge.dispose();
    coreBridge.setJointStateAngle("j_yaw", -30deg).unwrap();
    coreBridge.setJointStateLength("j_slide", 0.16m).unwrap();
    coreBridge.setJointStateAngle("j_spin", 90deg).unwrap();
    coreBridge.setJointTargetAngle("j_yaw", -30deg).unwrap();
    coreBridge.setJointTargetLength("j_slide", 0.16m).unwrap();
    coreBridge.setJointTargetAngle("j_spin", 90deg).unwrap();
    coreBridge.stepDuration(25ms);
    Expect.that(coreBridge.isFinite());
    Expect.that(coreBridge.jointAngle("j_yaw").unwrap().approxEqual(-30deg, 0.5deg));
    Expect.that(coreBridge.jointLength("j_slide").unwrap().approxEqual(160mm, 1mm));
    final coreExpected = evaluated.withJointValues(["j_yaw" => -30.0, "j_slide" => 160.0, "j_spin" => 90.0],
      registry).unwrap();
    for (occ in coreExpected.resolved) {
      final expectedT = AssemblyPoseMath.blueprintPoseToTransform3(occ.pose);
      final actualT = coreBridge.bodyPose(occ.id);
      Expect.that(AssemblyPoseMath.positionErrorLength(actualT, expectedT) < 2mm);
      Expect.that(AssemblyPoseMath.rotationErrorAngle(actualT, expectedT) < 0.6deg);
    }

    // 4. Real picking-station shuttle driven with typed metres (0.24m) and millimetres (125mm).
    final machinesRegistry = buildMachinesRegistry();
    final pickingEval = ComponentAssembly.open(PICKING_ASSEMBLY, machinesRegistry).unwrap();
    final pickingBridge = AssemblySimBridge.fromEvaluated(pickingEval, machinesRegistry, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }).unwrap();
    defer pickingBridge.dispose();

    Expect.that(pickingBridge.setJointTargetAngle("j_tote_shuttle", 30deg).isErr());
    final at240 = pickingBridge.driveToJointLength("j_tote_shuttle", 0.24m, 400, 5ms, 1mm).unwrap();
    Expect.that(at240.approxEqual(240mm, 1mm));
    final expectedPicking = pickingEval.withJointValues(["j_tote_shuttle" => 240.0], machinesRegistry).unwrap();
    final expectedTote = expectedPicking.occurrence("tote_shuttle");
    Expect.that(expectedTote != null);
    if (expectedTote != null) {
      final toteT = AssemblyPoseMath.blueprintPoseToTransform3(expectedTote.pose);
      Expect.that(AssemblyPoseMath.positionErrorLength(pickingBridge.bodyPose("tote_shuttle"), toteT) < 2mm);
      Expect.that(AssemblyPoseMath.rotationErrorAngle(pickingBridge.bodyPose("tote_shuttle"), toteT) < 0.6deg);
    }
  }

  static function testSubAssemblyExpansionAndMotion():Void {
    final registry = buildSyntheticRegistry();
    final subSource =
      '
assembly "Tool Sub-Assembly" #tool_sub {
  length_unit = "mm"
  use "wrist" { component = "test.wrist" version = "1.0.0" }
  use "tool" { component = "test.tool" version = "1.0.0" }
  component "Sub Wrist" #sub_wrist { of = "wrist" x = 0mm y = 0mm z = 0mm }
  component "Sub Tool" #sub_tool { of = "tool" }
  mate "Sub Tool Weld" #m_sub { from = "sub_wrist.tip" to = "sub_tool.mount" kind = "fixed" }
  port "in" { target = "sub_wrist.in" }
  port "tcp" { target = "sub_tool.tcp" }
}
';
    ComponentAssembly.registerSubAssembly(registry, "test.tool_sub", "1.0.0", subSource).unwrap();

    final parentSource =
      '
assembly "Parent With Articulated Sub-Assembly" #parent_sub {
  length_unit = "mm"
  use "base" { component = "test.base" version = "1.0.0" }
  use "tool_sub" { component = "test.tool_sub" version = "1.0.0" }
  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm }
  component "Mounted Sub" #mounted_sub { of = "tool_sub" }
  mate "Sub Revolute" #j_sub {
    from = "base.top"
    to = "mounted_sub.in"
    kind = "revolute"
    axis = "x"
    min = -90deg
    max = 90deg
    value = 0deg
    home = 0deg
  }
}
';
    final evaluated = ComponentAssembly.open(parentSource, registry).unwrap();
    Expect.that(!evaluated.hasErrors());

    final model = AssemblyArticulationCompiler.compile(evaluated, registry).unwrap();
    // Expect: base, mounted_sub (container), mounted_sub/sub_wrist, mounted_sub/sub_tool
    Expect.equal(model.bodies.length, 4);
    Expect.that(model.body("mounted_sub")?.isSubAssemblyContainer == true);
    Expect.that(model.body("mounted_sub/sub_wrist") != null);
    Expect.that(model.body("mounted_sub/sub_tool") != null);

    final bridge = AssemblySimBridge.fromModel(model, AssemblyBackend.Mujoco).unwrap();
    defer bridge.dispose();

    final beforeTip = bridge.bodyPose("mounted_sub/sub_tool");
    approx(beforeTip.x, 0.0, 1e-3, "sub_tool rest x");
    approx(beforeTip.y, 0.0, 1e-3, "sub_tool rest y");
    approx(beforeTip.z, 0.22, 1e-3, "sub_tool rest z (100+120mm)");

    final converged = bridge.driveToTargetsAuthoring(["j_sub" => 90.0], 300, 1e-3);
    Expect.that(converged);
    Expect.that(bridge.isFinite());

    // Rotating +90deg about +X through pivot (0, 0, 0.1) maps (0, 0, 0.22) -> (0, -0.12, 0.1)!
    final afterTip = bridge.bodyPose("mounted_sub/sub_tool");
    approx(afterTip.x, 0.0, 2e-3, "sub_tool rotated x");
    approx(afterTip.y, -0.12, 2e-3, "sub_tool rotated y");
    approx(afterTip.z, 0.1, 2e-3, "sub_tool rotated z");
  }

  static function testMjcfPortSitesAndValidation():Void {
    final registry = buildSyntheticRegistry();
    final evaluated = ComponentAssembly.open(SYNTHETIC_CHAIN_HXON, registry).unwrap();
    final model = AssemblyArticulationCompiler.compile(evaluated, registry).unwrap();

    // Without portsByBodyId, no <site> elements are emitted.
    final plainXml = AssemblyMjcf.emit(model, {modelName: "synth-plain"}).unwrap();
    Expect.that(plainXml.contains('<mujoco model="synth-plain">'));
    Expect.that(!plainXml.contains("<site "));
    AssemblyMjcf.validate(model, plainXml).unwrap();

    // With portsByBodyId, deterministic sorted <site> elements are emitted in SI metres + w x y z quat.
    final rot90Z = BlueprintPose(150.0, -50.0, 25.0, 0.0, 1.0, 0.0, -1.0, 0.0, 0.0, 0.0, 0.0, 1.0);
    final portsByBodyId:Map<String, Map<String, BlueprintPose>> = [
      "base" => ["top" => BlueprintPose.translate(0.0, 0.0, 100.0)],
      "link1" => [
        "out" => BlueprintPose.translate(300.0, 0.0, 0.0),
        "in" => BlueprintPose.identity(),
        "aux port" => rot90Z,
        "aux&port" => BlueprintPose.translate(10.0, 20.0, 30.0)
      ]
    ];
    final siteXml = AssemblyMjcf.emit(model, {
      modelName: "synth-slug",
      portsByBodyId: portsByBodyId
    }).unwrap();
    Expect.that(siteXml.contains('<mujoco model="synth-slug">'));
    Expect.that(siteXml.contains('<site name="base_top" pos="0 0 0.1" quat="1 0 0 0"/>'));
    Expect.that(siteXml.contains('<site name="link1_in" pos="0 0 0" quat="1 0 0 0"/>'));
    Expect.that(siteXml.contains('<site name="link1_out" pos="0.3 0 0" quat="1 0 0 0"/>'));
    // Collision-safe deduplication when two port names sanitize to the same identifier ("link1_aux_port").
    Expect.that(siteXml.contains('<site name="link1_aux_port" pos="0.15 -0.05 0.025" quat="0.707107 0 0 0.707107"/>'));
    Expect.that(siteXml.contains('<site name="link1_aux_port_2" pos="0.01 0.02 0.03" quat="1 0 0 0"/>'));
    // Deterministic alphabetical port ordering inside a body ("aux port" < "aux&port" < "in" < "out").
    final posAux1 = siteXml.find('name="link1_aux_port"');
    final posAux2 = siteXml.find('name="link1_aux_port_2"');
    final posIn = siteXml.find('name="link1_in"');
    final posOut = siteXml.find('name="link1_out"');
    Expect.that(posAux1 != null && posAux2 != null && posIn != null && posOut != null);
    if (posAux1 != null && posAux2 != null && posIn != null && posOut != null) {
      Expect.that(posAux1.isBefore(posAux2) && posAux2.isBefore(posIn) && posIn.isBefore(posOut));
    }

    final stats = AssemblyMjcf.validate(model, siteXml).unwrap();
    Expect.equal(stats.bodyCount, model.bodies.length);
    Expect.equal(stats.actuatorCount, model.actuatedJoints.length);

    // Regression: floats > 2147.483647 (e.g., 3000.125 m site offset) must not overflow 32-bit Math.round in fmt().
    final largeXml = AssemblyMjcf.emit(model, {
      modelName: "synth-large-float",
      portsByBodyId: ["base" => ["far" => BlueprintPose.translate(3000125.0, 0.0, 0.0)]]
    }).unwrap();
    Expect.that(largeXml.contains('<site name="base_far" pos="3000.125 0 0" quat="1 0 0 0"/>'));
  }

  static function testRedundantFixedMateAndCollisionModes():Void {
    final registry = buildSyntheticRegistry();
    final loopSource =
      '
assembly "Redundant Fixed Mate Loop" #loop_asm {
  length_unit = "mm"
  use "base" { component = "test.base" version = "1.0.0" }
  use "link" { component = "test.link" version = "1.0.0" }
  component "Base A" #a { of = "base" x = 0mm y = 0mm z = 0mm }
  component "Link B" #b { of = "link" }
  mate "Primary Fixed" #m1 { from = "a.top" to = "b.in" kind = "fixed" }
  mate "Redundant Fixed" #m2 { from = "b.in" to = "a.top" kind = "fixed" }
}
';
    final evaluated = ComponentAssembly.open(loopSource, registry).unwrap();
    final model = AssemblyArticulationCompiler.compile(evaluated, registry).unwrap();
    Expect.equal(model.bodies.length, 2);
    Expect.equal(model.joints.length, 1);
    Expect.equal(model.warnings.length, 1);

    for (mode in [
      AssemblyCollisionMode.NoSelfCollision,
      AssemblyCollisionMode.RestFiltered,
      AssemblyCollisionMode.Disabled
    ]) {
      final b = AssemblySimBridge.fromModel(model, AssemblyBackend.Mujoco, {collisionMode: mode}).unwrap();
      b.step(10);
      Expect.that(b.isFinite());
      b.dispose();
    }
  }

  static function buildMachinesRegistry():ComponentRegistry {
    final registry = ComponentRegistry(CadPartFormatProvider());
    MachineKitBlueprints.registerAll(registry).unwrap();
    registry.register(PurePartComponent.describe("machines.robot-arm.robot-pedestal", ROBOT_ARM_PEDESTAL,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.picking-station.picking-tote", PICKING_TOTE,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.machine-tending.cnc-column-base", TENDING_CNC_BASE,
      "1.0.0").unwrap()).unwrap();
    registry.register(PurePartComponent.describe("machines.machine-tending.tending-drawer-tray", TENDING_DRAWER,
      "1.0.0").unwrap()).unwrap();
    ComponentAssembly.registerSubAssembly(registry, "machines.robot-arm", "1.0.0", ROBOT_ARM_ASSEMBLY).unwrap();
    return registry;
  }

  static function testRealPickingStationMujoco():Void {
    final registry = buildMachinesRegistry();
    final evaluated = ComponentAssembly.open(PICKING_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.resolved.length, 6);

    final bridge = AssemblySimBridge.fromEvaluated(evaluated, registry, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }).unwrap();
    defer bridge.dispose();

    Expect.equal(bridge.model.bodies.length, 6);
    Expect.equal(bridge.model.actuatedJoints.length, 1);
    final shuttleJoint = bridge.model.joint("j_tote_shuttle");
    Expect.that(shuttleJoint != null);
    if (shuttleJoint != null) {
      Expect.equal(shuttleJoint.kind, AssemblyJointKind.Prismatic);
      Expect.that(shuttleJoint.limited);
      approx(shuttleJoint.lowerLimitSi, 0.0, 1e-9, "picking-station shuttle min m");
      approx(shuttleJoint.upperLimitSi, 0.25, 1e-9, "picking-station shuttle max m");
    }

    final restVacuumPose = bridge.bodyPose("vacuum_head");
    for (qMm in [0.0, 125.0, 240.0, 50.0]) {
      final targets:Map<String, Float> = ["j_tote_shuttle" => qMm];
      final converged = bridge.driveToTargetsAuthoring(targets, 400, 1e-3);
      Expect.that(converged);
      Expect.that(bridge.isFinite());

      final expectedEval = evaluated.withJointValues(targets, registry).unwrap();
      final expectedTote = expectedEval.occurrence("tote_shuttle");
      Expect.that(expectedTote != null);
      if (expectedTote != null) {
        assertPosesMatch(bridge.bodyPose("tote_shuttle"), expectedTote.pose, 2e-3, 1e-2,
          'picking-station tote at ${qMm}mm');
      }
      // Stationary cobot vacuum head must remain fixed while shuttle moves.
      Expect.that(AssemblyPoseMath.positionDistanceM(bridge.bodyPose("vacuum_head"), restVacuumPose) < 1e-3);
    }
  }

  static function testRealMachineTendingMujoco():Void {
    final registry = buildMachinesRegistry();
    final evaluated = ComponentAssembly.open(TENDING_ASSEMBLY, registry).unwrap();
    Expect.that(!evaluated.hasErrors());
    Expect.equal(evaluated.resolved.length, 6);

    final bridge = AssemblySimBridge.fromEvaluated(evaluated, registry, AssemblyBackend.Mujoco, null, {
      timestep: 0.005,
      physicsSubsteps: 2,
      gravity: [0.0, 0.0, -9.81]
    }).unwrap();
    defer bridge.dispose();

    // 6 top-level occurrences + 3 expanded robot-arm sub-assembly children (pedestal, arm, gripper) = 9 bodies!
    Expect.equal(bridge.model.bodies.length, 9);
    Expect.that(bridge.model.body("robot_arm_unit/pedestal") != null);
    Expect.that(bridge.model.body("robot_arm_unit/arm") != null);
    Expect.that(bridge.model.body("robot_arm_unit/gripper") != null);
    Expect.equal(bridge.model.actuatedJoints.length, 1);

    final drawerJoint = bridge.model.joint("j_tending_drawer");
    Expect.that(drawerJoint != null);
    if (drawerJoint != null) {
      Expect.equal(drawerJoint.kind, AssemblyJointKind.Prismatic);
      Expect.that(drawerJoint.limited);
      approx(drawerJoint.lowerLimitSi, 0.0, 1e-9, "machine-tending drawer min m");
      approx(drawerJoint.upperLimitSi, 0.2, 1e-9, "machine-tending drawer max m");
      approx(drawerJoint.homeValueSi, 0.1, 1e-9, "machine-tending drawer home m");
    }

    for (qMm in [0.0, 100.0, 195.0, 40.0]) {
      final targets:Map<String, Float> = ["j_tending_drawer" => qMm];
      final converged = bridge.driveToTargetsAuthoring(targets, 400, 1e-3);
      Expect.that(converged);
      Expect.that(bridge.isFinite());

      final expectedEval = evaluated.withJointValues(targets, registry).unwrap();
      final expectedDrawer = expectedEval.occurrence("tending_drawer");
      Expect.that(expectedDrawer != null);
      if (expectedDrawer != null) {
        assertPosesMatch(bridge.bodyPose("tending_drawer"), expectedDrawer.pose, 2e-3, 1e-2,
          'machine-tending drawer at ${qMm}mm');
      }
    }
  }
}
