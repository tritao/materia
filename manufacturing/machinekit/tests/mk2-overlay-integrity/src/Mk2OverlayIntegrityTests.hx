import CadKit;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.Feature;
import cadkit.parametric.PartComponent;
import cadkit.parametric.recording.DocumentBuilder;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintBody;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDescriptor.InputSpec;
import componentkit.ComponentRegistry;
import machinekit.assembly.AxisBuilder;
import machinekit.assembly.BlueprintIntegrityBridge;
import machinekit.assembly.JointFasteners;
import machinekit.assembly.MachiningOverlay;
import machinekit.component.BoltedFace;
import machinekit.component.BoltedFace.BoltHole;
import machinekit.component.BoltedFace.ThreadMaterial;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.blueprints.ServoBlueprint;
import machinekit.blueprints.XyzStageBlueprint;
import materia.assembly.AssemblyFrames;
import projectkit.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;

/** Recorded plate fixture with declared bolted faces for verifying pure `MachiningOverlay`. */
class OverlayPlate extends MachineComponent {
  final width:Float;
  final depth:Float;
  final thickness:Float;
  final low:Float;
  final faces:Array<BoltedFace>;

  public function new(name:String, width:Float, depth:Float, thickness:Float, low:Float, faces:Array<BoltedFace>) {
    super("TEST-MK2-PLATE-" + name, "MK2 overlay plate " + name, "steel", true);
    this.width = width;
    this.depth = depth;
    this.thickness = thickness;
    this.low = low;
    this.faces = faces;
  }

  override public function fasteningFaces():Array<BoltedFace> return faces;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.translate(b.block(width, depth, thickness), 0, 0, low), "body");
}

/**
 * Track MK2 verification suite:
 *   1. Pure `MachiningOverlay` + `MachineComponent.geometryWithOverlay` + `JointFasteners.deriveOverlay`
 *   2. `BlueprintIntegrityBridge` on real multi-component ADR-006 `.assembly.hxon`
 *      (`ServoBlueprint` + `XyzStageBlueprint` + `PartComponent` mount lug) with zero OCCT handle leaks.
 */
class Mk2OverlayIntegrityTests {
  static function main():Void {
    testPureMachiningOverlay();
    testBlueprintIntegrityBridge();
    testSubAssemblyCompileAndIntegrity();
    testKinematicSweepClearance();
    testRigidMateParametricIntegrity();
    println("MK2 Pure MachiningOverlay + BlueprintIntegrityBridge + SubAssembly + Kinematic Sweep + Rigid Mate tests PASSED");
  }

  static function holeSquare(pitch:Float):Array<BoltHole> return [
    for (sx in [-1, 1]) for (sy in [-1, 1]) {x: sx * pitch / 2.0, y: sy * pitch / 2.0}
  ];

  static function holePair(pitch:Float):Array<BoltHole> return [
    {x: -pitch / 2.0, y: 0.0},
    {x: pitch / 2.0, y: 0.0}
  ];

  static function buildBoltedPair(holes:Array<BoltHole>, size:String):{
    assembly:AxisBuilder,
    host:OverlayPlate,
    cover:OverlayPlate
  } {
    final down = {x: 0.0, y: 0.0, z: -1.0};
    final up = {x: 0.0, y: 0.0, z: 1.0};
    final across = {x: 1.0, y: 0.0, z: 0.0};
    final hostFace = BoltedFace.drilledToSuit("top", BoltedFace.frameOf({x: 0.0, y: 0.0, z: 20.0}, down, across),
      100.0, 100.0, 18.0, 20.0, ThreadMaterial.Steel);
    final clearance = size == "M6" ? 6.6 : 5.5;
    final coverFace = BoltedFace.clamped("bottom", BoltedFace.frameOf({x: 0.0, y: 0.0, z: 0.0}, up, across), holes,
      clearance, 8.0, size, null, false, false);

    final host = new OverlayPlate("HOST", 100.0, 100.0, 20.0, 0.0, [hostFace]);
    final cover = new OverlayPlate("COVER", 80.0, 80.0, 8.0, 0.0, [coverFace]);
    final assembly = new AxisBuilder();
    assembly.place("host", host, AssemblyFrames.identity());
    assembly.attach("cover", cover, AssemblyFrames.translation(0.0, 0.0, 20.0), "host");
    return {assembly: assembly, host: host, cover: cover};
  }

  static function testPureMachiningOverlay():Void {
    // 1. Derive pure overlay on a bolted 4-hole M5 plate assembly without mutating components.
    final pairA = buildBoltedPair(holeSquare(40.0), "M5");
    final derivedA = JointFasteners.deriveOverlay(pairA.assembly);
    Expect.that(!derivedA.diagnostics.hasErrors());
    Expect.equal(derivedA.fasteners.joints.length, 1);
    Expect.equal(derivedA.fasteners.count(), 4);
    Expect.that(!derivedA.overlay.isEmpty());
    Expect.that(derivedA.overlay.hasCuts("host"));
    Expect.that(derivedA.overlay.hasCuts("cover"));
    Expect.equal(derivedA.overlay.cutsFor("host").length, 4);
    Expect.equal(derivedA.overlay.cutsFor("cover").length, 4);
    Expect.equal(derivedA.overlay.totalCutCount(), 8);

    // Original components must remain completely unmutated.
    Expect.equal(pairA.host.machinedCuts().length, 0);
    Expect.equal(pairA.cover.machinedCuts().length, 0);

    // Stock geometry must still have full un-drilled volume (100 * 100 * 20 = 200,000 mm³).
    final stockPart = pairA.host.geometry();
    defer stockPart.close();
    final stockVolume = stockPart.volume();
    Expect.that(Math.abs(stockVolume - 200000.0) < 1e-3);

    // Realize machined solid purely via geometryWithOverlay and verify zero mutation.
    final overlayPartA = pairA.host.geometryWithOverlay(derivedA.overlay.cutsFor("host"));
    defer overlayPartA.close();
    final overlayVolA = overlayPartA.volume();
    Expect.equal(pairA.host.machinedCuts().length, 0);
    Expect.that(overlayVolA < stockVolume - 100.0);

    // Compare against the legacy mutating machine() / deriveFasteners() path: volume must match identically.
    final legacyPair = buildBoltedPair(holeSquare(40.0), "M5");
    _ = legacyPair.assembly.deriveFasteners();
    Expect.equal(legacyPair.host.machinedCuts().length, 4);
    final mutatedPart = legacyPair.host.geometry();
    defer mutatedPart.close();
    Expect.that(Math.abs(overlayVolA - mutatedPart.volume()) < 1e-6);

    // Derive a second, different overlay (2-hole M6) and apply BOTH overlays repeatedly to the SAME unmutated host.
    final pairB = buildBoltedPair(holePair(50.0), "M6");
    final derivedB = JointFasteners.deriveOverlay(pairB.assembly);
    Expect.that(!derivedB.diagnostics.hasErrors());
    Expect.equal(derivedB.overlay.cutsFor("host").length, 2);

    final overlayPartB = derivedB.overlay.realize("host", pairA.host);
    defer overlayPartB.close();
    final overlayVolB = overlayPartB.volume();
    Expect.that(overlayVolB < stockVolume - 50.0);
    Expect.that(Math.abs(overlayVolA - overlayVolB) > 10.0);

    // Repeat first overlay on the same host -> exact same volume, and stock geometry is still untouched!
    final overlayPartARepeat = pairA.host.geometryWithOverlay(derivedA.overlay.cutsFor("host"));
    defer overlayPartARepeat.close();
    Expect.that(Math.abs(overlayPartARepeat.volume() - overlayVolA) < 1e-6);

    final stockAfter = pairA.host.geometry();
    defer stockAfter.close();
    Expect.that(Math.abs(stockAfter.volume() - stockVolume) < 1e-6);
    Expect.equal(pairA.host.machinedCuts().length, 0);
    Expect.equal(pairA.cover.machinedCuts().length, 0);

    // Verify MachiningOverlay functional immutability (withCuts / mergedWith).
    final emptyOverlay = MachiningOverlay.empty();
    Expect.that(emptyOverlay.isEmpty());
    final merged = derivedA.overlay.mergedWith(derivedB.overlay);
    Expect.equal(merged.cutsFor("host").length, 6);
    Expect.equal(derivedA.overlay.cutsFor("host").length, 4);
    Expect.equal(derivedB.overlay.cutsFor("host").length, 2);
    final cleared = derivedA.overlay.withCuts("host", []);
    Expect.that(!cleared.hasCuts("host"));
    Expect.that(derivedA.overlay.hasCuts("host"));
  }

  static function buildBridgeRegistry():ComponentRegistry {
    // Real PartComponent (.part.hxon) mounting lug: 80x80x12 mm plate (z = 0..12) with a 20 mm center bore
    // so a 60mm ServoBlueprint's 14 mm shaft clears the bore while its flange sits flush on top_face (z = 12).
    final lugSource =
      'part "Servo Mount Lug" #mk2lug {
  param "bore_radius" #p1 { export = true value = 10mm min = 8 max = 25 }
  param "thickness" #p2 { export = true value = 12mm min = 6 max = 30 }
  constrained "Outline" #a1 {
    point #10 { x = -40mm y = -40mm }
    point #11 { x = 40mm y = -40mm }
    point #12 { x = 40mm y = 40mm }
    point #13 { x = -40mm y = 40mm }
    point #14 { x = 0mm y = 0mm }
    line #21 { start = "10" end = "11" }
    line #22 { start = "11" end = "12" }
    line #23 { start = "12" end = "13" }
    line #24 { start = "13" end = "10" }
    circle #25 { center = "14" radius = 10mm }
    fixed #31 { point = "10" }
    fixed #32 { point = "11" }
    fixed #33 { point = "12" }
    fixed #34 { point = "13" }
    fixed #35 { point = "14" }
    radius "Bore" #42 { entity = "25" length = param.bore_radius.value }
  }
  extrude "Plate" #b1 { source = "a1" amount = param.thickness.value }
  port "base" #pt1 { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  port "top_face" #pt2 { kind = "cadkit.mount" anchor = "face" feature = "b1" selector = "top" }
}';

    final registry = new ComponentRegistry();
    registry.register(PartComponent.describe("project.mount-lug", lugSource, "1.0.0").unwrap()).unwrap();
    registry.register(ServoBlueprint.descriptor("1.0.0")).unwrap();
    registry.register(XyzStageBlueprint.descriptor("1.0.0")).unwrap();
    return registry;
  }

  static function assemblySource(servoZ:Float, stageX:Float):String {
    return 'assembly "MK2 Multi-Component Integrity" #a0 {
  use "lug" {
    component = "project.mount-lug"
    version = "1.0.0"
  }
  use "servo" {
    component = "${ServoBlueprint.ID}"
    version = "1.0.0"
  }
  use "stage" {
    component = "${XyzStageBlueprint.ID}"
    version = "1.0.0"
  }
  component "Mount Lug" #lug {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 0mm
  }
  component "Drive Servo" #servo {
    of = "servo"
    x = 0mm
    y = 0mm
    z = ${servoZ}mm
    pitch = 180deg
    set "series" { value = "60mm" }
    set "power" { value = 400W }
    set "shaft" { value = 14mm }
  }
  component "XYZ Stage" #stage {
    of = "stage"
    x = ${stageX}mm
    y = 0mm
    z = 0mm
    set "travelX" { value = 200mm }
    set "travelY" { value = 150mm }
    set "travelZ" { value = 100mm }
    set "servoSeries" { value = "60mm" }
  }
  mate "Servo Flange Mount" #m1 {
    from = "lug.top_face"
    to = "servo.flange"
    kind = "fixed"
  }
}';
  }

  static function testBlueprintIntegrityBridge():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final registry = buildBridgeRegistry();

    // 1. Sound multi-component ADR-006 assembly: servo flange sits flush on lug top_face (z = 12), stage clear at x = 400.
    final soundEval = ComponentAssembly.open(assemblySource(12.0, 400.0), registry).unwrap();
    Expect.equal(soundEval.resolved.length, 3);
    Expect.equal(soundEval.unresolved.length, 0);

    final soundReport = BlueprintIntegrityBridge.check(soundEval, registry);
    Expect.that(soundReport.isOk());
    Expect.equal(soundReport.occurrencesChecked, 3);
    Expect.equal(soundReport.overlaps.length, 0);
    Expect.equal(soundReport.mateContacts.length, 1);
    Expect.that(soundReport.mateContacts[0].touching);
    Expect.that(soundReport.mateContacts[0].distance <= 0.05);

    // 1b. Pre-compiled checkCompiled path yields the exact same clean result and leaves caller handles valid.
    {
      final precompiled = new Map<String, CompiledBlueprint>();
      defer {
        for (c in precompiled) c.close();
      }
      for (occ in soundEval.resolved) {
        final bp = occ.blueprint;
        Expect.that(bp != null);
        if (bp != null) {
          precompiled.set(occ.id, BlueprintCompiler.compileWithRegistry(bp, registry).unwrap());
        }
      }
      final preReport = BlueprintIntegrityBridge.checkCompiled(soundEval, precompiled);
      Expect.that(preReport.isOk());
      Expect.equal(preReport.occurrencesChecked, 3);
      Expect.equal(preReport.mateContacts.length, 1);
    }

    // 2. Overlapping / interpenetrating occurrences: sink servo 5 mm into the lug (z = 7 instead of 12).
    final overlapEval = ComponentAssembly.open(assemblySource(7.0, 400.0), registry).unwrap();
    final overlapReport = BlueprintIntegrityBridge.check(overlapEval, registry);
    Expect.that(!overlapReport.isOk());
    Expect.that(overlapReport.overlaps.length >= 1);
    final overlapCodes = [for (e in overlapReport.errors()) e.code];
    Expect.that(overlapCodes.indexOf("integrity.overlap") >= 0);
    var foundLugServo = false;
    for (ov in overlapReport.overlaps) {
      if ((ov.a == "lug" && ov.b == "servo") || (ov.a == "servo" && ov.b == "lug")) {
        foundLugServo = true;
        Expect.that(ov.volume > 10000.0);
      }
    }
    Expect.that(foundLugServo);

    // 2b. Explicit allowedInterfaces option permits declared overlap cleanly.
    final allowedReport = BlueprintIntegrityBridge.check(overlapEval, registry, {
      allowedInterfaces: [{a: "lug", b: "servo"}]
    });
    Expect.that(allowedReport.isOk());
    Expect.equal(allowedReport.overlaps.length, 0);

    // 3. Floating mated occurrence: lift servo so its 30 mm shaft (r = 7) clears lug top_face (bore r = 10, z = 12)
    //    by dz = 10 mm and dr = 3 mm -> Euclidean distance sqrt(10^2 + 3^2) = sqrt(109) ≈ 10.440 mm.
    final floatingEval = ComponentAssembly.open(assemblySource(52.0, 400.0), registry).unwrap();
    final floatingReport = BlueprintIntegrityBridge.check(floatingEval, registry);
    Expect.that(!floatingReport.isOk());
    final floatCodes = [for (e in floatingReport.errors()) e.code];
    Expect.that(floatCodes.indexOf("integrity.support.gap") >= 0);
    Expect.that(floatCodes.indexOf("integrity.support.ground") >= 0);
    Expect.equal(floatingReport.mateContacts.length, 1);
    Expect.that(!floatingReport.mateContacts[0].touching);
    Expect.that(Math.abs(floatingReport.mateContacts[0].distance - Math.sqrt(109.0)) < 0.05);

    // 4. Deterministic OCCT cleanup: zero handle leaks across all passing and failing checks.
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }

  static function testSubAssemblyCompileAndIntegrity():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final registry = buildBridgeRegistry();

    final driveSubSource =
      'assembly "Drive Sub-Assembly" {
  length_unit = "mm"
  use "lug" { component = "project.mount-lug" version = "1.0.0" }
  use "servo" { component = "${ServoBlueprint.ID}" version = "1.0.0" }

  param "servoPower" { value = 400W export = true }

  component "Mount Lug" #lug {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 0mm
  }

  component "Drive Servo" #servo {
    of = "servo"
    x = 0mm
    y = 0mm
    z = 12mm
    pitch = 180deg
    set "series" { value = "60mm" }
    set "power" { value = param.servoPower.value }
    set "shaft" { value = 14mm }
  }

  mate "Servo Flange Mount" #m1 {
    from = "lug.top_face"
    to = "servo.flange"
    kind = "fixed"
  }

  bomItem "M5 Flange Bolt Kit" #bolts {
    partNumber = "MK-BOLT-M5-KIT"
    quantity = 4
    unit = "ea"
    category = "fastener"
  }

  port "base" { target = "lug.base" }
  port "lug_top" { target = "lug.top_face" }
}';

    ComponentAssembly.registerSubAssembly(registry, "project.drive-unit", "1.0.0", driveSubSource).unwrap();

    function parentSource(secondX:Float):String {
      return 'assembly "Dual Drive Station" {
  length_unit = "mm"
  use "drive" { component = "project.drive-unit" version = "1.0.0" }

  component "Unit A" #unit_a {
    of = "drive"
    x = 0mm
    y = 0mm
    z = 0mm
    set "servoPower" { value = 750W }
  }

  component "Unit B" #unit_b {
    of = "drive"
    x = ${secondX}mm
    y = 0mm
    z = 0mm
  }
}';
    }

    // 1. Sound parent assembly with two clear sub-assembly instances.
    final clearEval = ComponentAssembly.open(parentSource(200.0), registry).unwrap();
    Expect.that(!clearEval.hasErrors());
    Expect.equal(clearEval.resolved.length, 2);

    // Verify recursive BlueprintCompiler.compileWithRegistry on the .assembly.hxon sub-assembly blueprint.
    final unitABp = clearEval.blueprint("unit_a");
    Expect.that(unitABp != null);
    if (unitABp != null) {
      final compiled = BlueprintCompiler.compileWithRegistry(unitABp, registry).unwrap();
      defer compiled.close();
      Expect.that(compiled.part.volume() > 100000.0);
      Expect.that(compiled.children.exists("lug") && compiled.children.exists("servo"));
      final basePort = compiled.port("base");
      final topPort = compiled.port("lug_top");
      Expect.that(basePort != null && Math.abs(basePort.frame.z) < 0.05);
      Expect.that(topPort != null && Math.abs(topPort.frame.z - 12.0) < 0.05);
    }

    // Verify BOM rollup across both sub-assembly instances (4 bolts * 2 = 8).
    final bom = clearEval.billOfMaterials();
    var boltQty = 0.0;
    for (line in bom) if (line.partNumber == "MK-BOLT-M5-KIT") boltQty = line.quantity;
    Expect.equal(boltQty, 8.0);

    // Physical integrity check passes with zero overlaps.
    final clearReport = BlueprintIntegrityBridge.check(clearEval, registry);
    Expect.that(clearReport.isOk());
    Expect.equal(clearReport.occurrencesChecked, 2);
    Expect.equal(clearReport.overlaps.length, 0);

    // 2. Overlapping sub-assembly instances (unit_b shifted to x = 20mm) fail with integrity.overlap.
    final overlapEval = ComponentAssembly.open(parentSource(20.0), registry).unwrap();
    final overlapReport = BlueprintIntegrityBridge.check(overlapEval, registry);
    Expect.that(!overlapReport.isOk());
    Expect.that(overlapReport.overlaps.length >= 1);
    final codes = [for (e in overlapReport.errors()) e.code];
    Expect.that(codes.indexOf("integrity.overlap") >= 0);

    // Zero OCCT handle leaks!
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }

  static function boxDescriptor(id:String, sx:Float, sy:Float, sz:Float, ox:Float = 0.0):ComponentDescriptor {
    return new ComponentDescriptor(id, id, "1.0.0", Code, [], [], (_, _) -> {
      Ok(new Blueprint(id, "1.0.0", FeatureGraph([
        new BlueprintFeature("body", "box", [
          "x" => Number(sx, "length"),
          "y" => Number(sy, "length"),
          "z" => Number(sz, "length"),
          "ox" => Number(ox, "length")
        ])
      ]), [
        BlueprintPort.datum("base", "cadkit.mount", BlueprintPose.identity()),
        BlueprintPort.datum("top", "cadkit.mount", BlueprintPose.translate(0.0, 0.0, sz))
      ], [], []));
    });
  }

  static function testKinematicSweepClearance():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final reg = new ComponentRegistry();
    // Rail spans x=[-20, 220], y=[-20, 20], z=[0, 20] (centered at ox=100, width=240).
    reg.register(boxDescriptor("sweep.rail", 240.0, 40.0, 20.0, 100.0)).unwrap();
    // Carriage spans x=[-20, 20], y=[-20, 20], z=[0, 20] (placed at z=20 so bottom touches rail top).
    reg.register(boxDescriptor("sweep.carriage", 40.0, 40.0, 20.0, 0.0)).unwrap();
    // Bracket carried on top of carriage via fixed mate (spans x=[-10, 10], y=[-10, 10], z=[0, 30]).
    reg.register(boxDescriptor("sweep.bracket", 20.0, 20.0, 30.0, 0.0)).unwrap();
    // Obstacle block (30 x 60 x 40).
    reg.register(boxDescriptor("sweep.obstacle", 30.0, 60.0, 40.0, 0.0)).unwrap();
    // Revolute arm extending +X from pivot: x=[0, 100], y=[-10, 10], z=[0, 20] (ox=50, width=100).
    reg.register(boxDescriptor("sweep.arm", 100.0, 20.0, 20.0, 50.0)).unwrap();

    function prismaticSource(obstacleX:Float, obstacleY:Float):String {
      return 'assembly "Prismatic Sweep Rig" {
  length_unit = "mm"
  use "rail" { component = "sweep.rail" version = "1.0.0" }
  use "carriage" { component = "sweep.carriage" version = "1.0.0" }
  use "bracket" { component = "sweep.bracket" version = "1.0.0" }
  use "obstacle" { component = "sweep.obstacle" version = "1.0.0" }

  component "Linear Rail" #rail { of = "rail" x = 0mm y = 0mm z = 0mm }
  component "Carriage" #carriage { of = "carriage" x = 0mm y = 0mm z = 20mm }
  component "Tool Bracket" #bracket { of = "bracket" x = 0mm y = 0mm z = 40mm }
  component "Fixture Post" #obstacle { of = "obstacle" x = ${obstacleX}mm y = ${obstacleY}mm z = 20mm }

  mate "X Travel" #j_slide {
    from = "rail.top"
    to = "carriage.base"
    kind = "prismatic"
    axis = "x"
    min = 0mm
    max = 160mm
    value = 0mm
    home = 80mm
  }

  mate "Bracket On Carriage" #m_bracket {
    from = "carriage.top"
    to = "bracket.base"
    kind = "fixed"
  }
}';
    }

    // 1. Clear travel path: obstacle offset to y = 100mm -> checkSweep PASSES across all 5 samples!
    final clearEval = ComponentAssembly.open(prismaticSource(80.0, 100.0), reg).unwrap();
    Expect.that(!clearEval.hasErrors());
    final clearSweep = BlueprintIntegrityBridge.checkSweep(clearEval, reg, 5).unwrap();
    Expect.that(clearSweep.isOk());
    Expect.equal(clearSweep.jointsSwept, 1);
    Expect.equal(clearSweep.samplesChecked, 5);
    Expect.equal(clearSweep.collisionSamples.length, 0);

    // 2. Obstacle directly inside swept travel path at (80, 0, 20):
    //    Rest pose (value = 0mm) is CLEAR, but swept travel collides at midpoint (value = 80mm)!
    final blockedEval = ComponentAssembly.open(prismaticSource(80.0, 0.0), reg).unwrap();
    Expect.that(!blockedEval.hasErrors());
    final restCheck = BlueprintIntegrityBridge.check(blockedEval, reg);
    Expect.that(restCheck.isOk()); // Clear at rest!

    final blockedSweep = BlueprintIntegrityBridge.checkSweep(blockedEval, reg, 3).unwrap();
    Expect.that(!blockedSweep.isOk());
    Expect.equal(blockedSweep.jointsSwept, 1);
    Expect.equal(blockedSweep.samplesChecked, 3);
    Expect.equal(blockedSweep.collisionSamples.length, 1);
    Expect.that(Math.abs(blockedSweep.collisionSamples[0].value - 80.0) < 1e-6);
    final sweepCodes = [for (e in blockedSweep.errors()) e.code];
    Expect.that(sweepCodes.indexOf("integrity.sweep.overlap") >= 0);

    // 3. Revolute sweep: arm clear at 0deg, collides with obstacle at (0, 60, 20) when swung to 90deg!
    final revSource =
      'assembly "Revolute Sweep Rig" {
  length_unit = "mm"
  use "post" { component = "sweep.carriage" version = "1.0.0" }
  use "arm" { component = "sweep.arm" version = "1.0.0" }
  use "obstacle" { component = "sweep.obstacle" version = "1.0.0" }

  component "Base Post" #post { of = "post" x = 0mm y = 0mm z = 0mm }
  component "Swing Arm" #arm { of = "arm" x = 0mm y = 0mm z = 20mm }
  component "Obstacle" #obstacle { of = "obstacle" x = 0mm y = 60mm z = 20mm }

  mate "Pivot" #j_rev {
    from = "post.top"
    to = "arm.base"
    kind = "revolute"
    axis = "z"
    min = 0deg
    max = 90deg
    value = 0deg
    home = 45deg
  }
}';
    final revEval = ComponentAssembly.open(revSource, reg).unwrap();
    Expect.that(!revEval.hasErrors());
    Expect.that(BlueprintIntegrityBridge.check(revEval, reg).isOk()); // Clear at 0deg rest pose!
    final revSweep = BlueprintIntegrityBridge.checkSweep(revEval, reg, 3).unwrap();
    Expect.that(!revSweep.isOk());
    Expect.equal(revSweep.jointsSwept, 1);
    Expect.that(revSweep.collisionSamples.length >= 1);
    final revCodes = [for (e in revSweep.errors()) e.code];
    Expect.that(revCodes.indexOf("integrity.sweep.overlap") >= 0);

    // 4. Deterministic OCCT cleanup: ZERO handle leaks across all passing and failing sweep checks!
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }

  /**
   * Parametric OCCT rigid-mate integrity test:
   * Child (`riser`) and grandchild (`cap`) omit explicit poses and rely purely on `fixed` mates
   * to a parametric parent column (`pedestal`). Verify at two different parent heights that
   * `BlueprintIntegrityBridge` reports 0.000 mm contact gap, 0 overlaps, and 0 OCCT handle leaks.
   */
  static function testRigidMateParametricIntegrity():Void {
    final beforeCounts = CadKit.resourceCountsGetChecked();
    final reg = new ComponentRegistry();

    final pedestalDesc = new ComponentDescriptor("rigid.occt.pedestal", "Parametric Pedestal", "1.0.0", Code, [
      new InputSpec("height", "quantity:length", Number(120.0, "length"), "mm")
    ], [], (inputs, _) -> {
      final h = switch inputs.get("height") {
        case Number(n, _): n;
        default: 120.0;
      };
      Ok(new Blueprint("rigid.occt.pedestal", "1.0.0", FeatureGraph([
        new BlueprintFeature("body", "box", [
          "x" => Number(100.0, "length"),
          "y" => Number(100.0, "length"),
          "z" => Number(h, "length")
        ])
      ]), [
        BlueprintPort.datum("base", "cadkit.mount", BlueprintPose.identity()),
        BlueprintPort.datum("top", "cadkit.mount", BlueprintPose.translate(0.0, 0.0, h))
      ], [], []));
    });

    reg.register(pedestalDesc).unwrap();
    reg.register(boxDescriptor("rigid.occt.riser", 60.0, 60.0, 30.0)).unwrap();
    reg.register(boxDescriptor("rigid.occt.cap", 40.0, 40.0, 20.0)).unwrap();

    final asmSource =
      'assembly "Parametric Auto-Mated Stack" {
  length_unit = "mm"
  use "pedestal" { component = "rigid.occt.pedestal" version = "1.0.0" }
  use "riser" { component = "rigid.occt.riser" version = "1.0.0" }
  use "cap" { component = "rigid.occt.cap" version = "1.0.0" }

  component "Pedestal" #pedestal {
    of = "pedestal"
    x = 0mm
    y = 0mm
    z = 0mm
    set "height" { value = 120mm }
  }

  component "Riser Block" #riser {
    of = "riser"
  }

  component "Top Cap" #cap {
    of = "cap"
  }

  mate "RiserOnPedestal" #m1 {
    from = "pedestal.top"
    to = "riser.base"
    kind = "fixed"
  }

  mate "CapOnRiser" #m2 {
    from = "riser.top"
    to = "cap.base"
    kind = "fixed"
  }
}';

    // Configuration 1: pedestal height = 120 mm -> riser at z = 120 mm, cap at z = 150 mm.
    final eval120 = ComponentAssembly.open(asmSource, reg).unwrap();
    Expect.that(!eval120.hasErrors());
    Expect.that(Math.abs((eval120.occurrence("riser")?.pose?.oz ?? -1.0) - 120.0) < 1e-6);
    Expect.that(Math.abs((eval120.occurrence("cap")?.pose?.oz ?? -1.0) - 150.0) < 1e-6);

    final report120 = BlueprintIntegrityBridge.check(eval120, reg);
    Expect.that(report120.isOk());
    Expect.equal(report120.occurrencesChecked, 3);
    Expect.equal(report120.overlaps.length, 0);
    Expect.equal(report120.mateContacts.length, 2);
    for (mc in report120.mateContacts) {
      Expect.that(mc.touching);
      Expect.that(mc.distance < 1e-3);
    }

    // Configuration 2: resize pedestal height to 250 mm -> riser & cap auto-shift +130 mm with zero pose edits!
    final tallerSource = ComponentAssembly.setInput(asmSource, "pedestal", "height", Number(250.0, "length")).unwrap();
    final eval250 = ComponentAssembly.open(tallerSource, reg).unwrap();
    Expect.that(!eval250.hasErrors());
    Expect.that(Math.abs((eval250.occurrence("riser")?.pose?.oz ?? -1.0) - 250.0) < 1e-6);
    Expect.that(Math.abs((eval250.occurrence("cap")?.pose?.oz ?? -1.0) - 280.0) < 1e-6);

    final report250 = BlueprintIntegrityBridge.check(eval250, reg);
    Expect.that(report250.isOk());
    Expect.equal(report250.occurrencesChecked, 3);
    Expect.equal(report250.overlaps.length, 0);
    Expect.equal(report250.mateContacts.length, 2);
    for (mc in report250.mateContacts) {
      Expect.that(mc.touching);
      Expect.that(mc.distance < 1e-3);
    }

    // Deterministic OCCT cleanup: ZERO handle leaks!
    final afterCounts = CadKit.resourceCountsGetChecked();
    Expect.equal(afterCounts.get_shapeCount(), beforeCounts.get_shapeCount());
    Expect.equal(afterCounts.get_meshCount(), beforeCounts.get_meshCount());
    Expect.equal(afterCounts.get_operationCount(), beforeCounts.get_operationCount());
  }
}
