package tests;

import app.core.ui.PerspectiveCamera;
import app.scene.EditorScene;
import componentkit.Blueprint;
import componentkit.Blueprint.BlueprintFeature;
import componentkit.Blueprint.BlueprintPort;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.PurePartComponent;
import simkit.blueprint.ui.BlueprintAssemblySession;
import simkit.blueprint.ui.BlueprintContextBar;
import simkit.blueprint.ui.BlueprintIntegrityOverlay;
import simkit.blueprint.ui.BlueprintIntegrityOverlay.MateHealthKind;
import simkit.blueprint.ui.BlueprintMateTool;
import simkit.blueprint.ui.BlueprintMateTool.MateKindOption;
import simkit.blueprint.ui.BlueprintMateTool.MatePreviewStatus;
import simkit.blueprint.ui.BlueprintMateTool.MateSurfaceKind;
import simkit.blueprint.ui.BlueprintMateTool.PortSnapAlignMode;
import simkit.blueprint.ui.BlueprintViewportHandles;
import std.expression.Value;

/**
 * Headless verification suite for Track D2:
 * - Geometry-aware 2-click smart defaults (Cylinder->Cylinder=Coaxial, Plane->Plane=Planar, Port->Port=Fixed)
 * - 1-click mate-kind pill switcher (all 9 kinds + Flip + 90deg Roll + Distance/Angle inputs)
 * - Automatic TopologyAnchor port reuse & AST synthesis on raw B-Rep face picks
 * - Live pre-commit solve preview & diagnostics (Valid, Implied/Redundant, Conflicting)
 * - Live 60fps constrained drag wired through BlueprintViewportHandles (begin/move/commit/cancel + couplings)
 * - Inferred joints fed into BlueprintJointGizmo (planar+coaxial->Revolute, 2x planar->Prismatic)
 * - 3D constraint-health, inferred-DOF (teal), coupling arc (purple), implied (amber) & conflicting (red) overlays
 * - Zero OCCT handle leaks across all tests
 */
class BlueprintDirectAssemblyTests {
  static var failures:Array<String> = [];

  static function check(cond:Bool, label:String):Void {
    if (!cond) {
      failures.push(label);
      println('  FAIL: $label');
    }
  }

  static function near(actual:Float, expected:Float, label:String, tol:Float = 1e-3):Void {
    if (!Math.isFinite(actual) || Math.abs(actual - expected) > tol) {
      final msg = '$label (expected $expected, got $actual, tol $tol)';
      failures.push(msg);
      println('  FAIL: $msg');
    }
  }

  static function runIsolated(name:String, body:() -> Void):Void {
    final before = CadKit.resourceCountsGetChecked().get_shapeCount();
    body();
    final after = CadKit.resourceCountsGetChecked().get_shapeCount();
    check(after == before, 'Zero OCCT shape handle leaks in $name (before=$before, after=$after)');
  }

  public static function run():Void {
    failures = [];
    runIsolated("geometryAwareDefaultsAndPillSwitcher", geometryAwareDefaultsAndPillSwitcher);
    runIsolated("topologyAnchorSynthesisAndReuse", topologyAnchorSynthesisAndReuse);
    runIsolated("livePreCommitSolvePreviewAndDiagnostics", livePreCommitSolvePreviewAndDiagnostics);
    runIsolated("liveConstrainedDragInViewportHandles", liveConstrainedDragInViewportHandles);
    runIsolated("inferredJointsInGizmoAndOverlayVisuals", inferredJointsInGizmoAndOverlayVisuals);

    if (failures.length > 0) {
      throw 'BlueprintDirectAssemblyTests failed (${failures.length}): ' + failures.join("; ");
    }
    println("BlueprintDirectAssemblyTests passed");
  }

  static function makeBoxComponent(id:String, label:String, sx:Float, sy:Float, sz:Float):ComponentDescriptor {
    return ComponentDescriptor({
      id: id,
      label: label,
      version: "1.0.0",
      sourceKind: Code
    }, [], [], (_inputs, _host) -> {
      final box = BlueprintFeature("body", "box", [
        "x" => Value.Number(sx, "length"),
        "y" => Value.Number(sy, "length"),
        "z" => Value.Number(sz, "length"),
        "centerX" => Value.Boolean(true),
        "centerY" => Value.Boolean(true),
        "centerZ" => Value.Boolean(false)
      ]);
      final ports = [
        BlueprintPort.datum("bottom", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 180.0, 0.0)),
        BlueprintPort.datum("top", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, 0.0, sz, 0.0, 0.0, 0.0)),
        BlueprintPort.datum("side_x", "cadkit.frame", BlueprintPose.fromEulerDeg(sx * 0.5, 0.0, sz * 0.5, 0.0, 90.0,
          0.0)),
        BlueprintPort.datum("side_y", "cadkit.frame", BlueprintPose.fromEulerDeg(0.0, sy * 0.5, sz * 0.5, 0.0, 90.0,
          90.0))
      ];
      Ok(Blueprint(id, "1.0.0", Blueprint.featuresBody([box]), ports, [], []));
    });
  }

  static function partWithBoreSource(title:String, sizeMm:Float, heightMm:Float, includeTopPort:Bool):String {
    final topPortBlock = includeTopPort
      ? '  port "top_plane" {\n    kind = "cadkit.frame"\n    anchor = "face"\n    selector = "max:+z"\n  }\n'
      : "";
    return 'part "$title" #p0 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Body" #b1 { x = ${sizeMm}mm y = ${sizeMm}mm z = ${heightMm}mm }\n'
      + '  hole "Bore" #h1 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 16mm }\n'
      + '  port "datum_mount" {\n    kind = "cadkit.frame"\n    anchor = "datum"\n    x = 0mm\n    y = 0mm\n    z = ${heightMm}mm\n  }\n'
      + topPortBlock
      + '}\n';
  }

  static function findFaceBySurfaceKind(session:BlueprintAssemblySession, occId:String,
      targetKind:CadKit.SurfaceKind):Int {
    final compiled = session.compiled(occId) ?? throw 'Missing compiled solid for $occId';
    final shape = compiled.part.shape;
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    for (i in 0...count) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() == targetKind) return i;
    }
    throw 'No face of kind $targetKind on $occId';
  }

  static function findTopPlaneFaceIndex(session:BlueprintAssemblySession, occId:String):Int {
    final compiled = session.compiled(occId) ?? throw 'Missing compiled solid for $occId';
    final shape = compiled.part.shape;
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    var bestIdx = -1;
    var bestZ = Math.NEGATIVE_INFINITY;
    for (i in 0...count) {
      final face = shape.subshape(CadKit.ShapeKind.Face, i);
      defer face.close();
      if (face.surfaceKind() != CadKit.SurfaceKind.Plane) continue;
      final n = face.faceNormal();
      if (n.get_z() < 0.99) continue;
      final c = face.center();
      if (c.get_z() > bestZ) {
        bestZ = c.get_z();
        bestIdx = i;
      }
    }
    if (bestIdx < 0) throw 'No +Z planar face on $occId';
    return bestIdx;
  }

  static function geometryAwareDefaultsAndPillSwitcher():Void {
    final reg = ComponentRegistry();
    final plateDesc = PurePartComponent.describe("local.plate_bore",
      partWithBoreSource("Bore Plate", 60.0, 20.0, true)).unwrap();
    final flangeDesc = PurePartComponent.describe("local.flange_bore",
      partWithBoreSource("Bore Flange", 50.0, 15.0, false)).unwrap();
    reg.register(plateDesc).unwrap();
    reg.register(flangeDesc).unwrap();

    final asmSource = 'assembly "Mate Defaults Test" #md0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "plate" { component = "local.plate_bore" version = "1.0.0" }\n'
      + '  use "flange" { component = "local.flange_bore" version = "1.0.0" }\n'
      + '  component "Plate" #p1 { of = "plate" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Flange" #f1 { of = "flange" x = 120mm y = 40mm z = 60mm }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(asmSource, reg).unwrap();
    final tool = session.mateTool;

    // 1. Static geometry-aware default mapping checks.
    check(BlueprintMateTool.defaultMateKindFor(MateSurfaceKind.Cylinder, MateSurfaceKind.Cylinder)
      == MateKindOption.Coaxial, "Cylinder -> Cylinder defaults to Coaxial");
    check(BlueprintMateTool.defaultMateKindFor(MateSurfaceKind.Axis, MateSurfaceKind.Cylinder)
      == MateKindOption.Coaxial, "Axis -> Cylinder defaults to Coaxial");
    check(BlueprintMateTool.defaultMateKindFor(MateSurfaceKind.Plane, MateSurfaceKind.Plane)
      == MateKindOption.Planar, "Plane -> Plane defaults to Planar");
    check(BlueprintMateTool.defaultMateKindFor(MateSurfaceKind.NamedPort, MateSurfaceKind.NamedPort)
      == MateKindOption.Fixed, "NamedPort -> NamedPort defaults to Fixed");

    // 2. Verify all 9 canonical mate kind pills exist with exact labels.
    check(BlueprintMateTool.ALL_MATE_KINDS.length == 9, "9 canonical mate-kind pills exposed");
    final pillLabels = [for (k in BlueprintMateTool.ALL_MATE_KINDS) BlueprintMateTool.kindPillLabel(k)];
    check(pillLabels.join("|") == "Fixed|Coaxial|Planar|Parallel|Perp|Distance|Angle|Revolute|Prismatic",
      'All 9 pill labels match canonical list (got "${pillLabels.join("|")}")');

    final plateCylIdx = findFaceBySurfaceKind(session, "p1", CadKit.SurfaceKind.Cylinder);
    final flangeCylIdx = findFaceBySurfaceKind(session, "f1", CadKit.SurfaceKind.Cylinder);
    final platePlaneIdx = findTopPlaneFaceIndex(session, "p1");
    final flangePlaneIdx = findTopPlaneFaceIndex(session, "f1");

    // 3. Stage Cylinder -> Cylinder -> auto-selects Coaxial!
    tool.activate(true);
    final cyl1 = tool.stageBrepFace("p1", plateCylIdx);
    check(cyl1.accepted && !cyl1.completed, "staged cylinder face 1");
    final cyl2 = tool.stageBrepFace("f1", flangeCylIdx);
    check(cyl2.accepted && !cyl2.completed, "staged cylinder face 2");
    check(tool.activeKind() == MateKindOption.Coaxial, "Cylinder -> Cylinder staged kind is Coaxial");
    final ctxCyl = BlueprintContextBar.describe(session);
    check(ctxCyl != null && ctxCyl.snapActive && ctxCyl.mateKind == "Coaxial" && ctxCyl.canConfirmMate,
      "BlueprintContextBar reports active Coaxial mate ready to confirm");

    // 4. Stage Plane -> Plane -> auto-selects Planar!
    tool.activate(true);
    _ = tool.stageBrepFace("p1", platePlaneIdx);
    _ = tool.stageBrepFace("f1", flangePlaneIdx);
    check(tool.activeKind() == MateKindOption.Planar, "Plane -> Plane staged kind is Planar");

    // 5. Stage NamedPort -> NamedPort -> auto-selects Fixed!
    tool.activate(true);
    _ = tool.stagePort("p1.datum_mount");
    _ = tool.stagePort("f1.datum_mount");
    check(tool.activeKind() == MateKindOption.Fixed, "NamedPort -> NamedPort staged kind is Fixed");

    // 6. Pill switching: Flip, 90deg Roll, Distance, Angle, Revolute, Prismatic!
    final flipped = tool.flipAlignment();
    check(flipped == PortSnapAlignMode.FaceToFace, "Flip switched coincident -> FaceToFace");
    near(tool.stepRoll(), 90.0, "90deg Roll stepped to 90deg", 1e-6);

    tool.setMateKind(MateKindOption.Distance);
    final ctxDist = BlueprintContextBar.describe(session);
    check(ctxDist != null && ctxDist.mateKind == "Distance" && ctxDist.showDistanceInput && !ctxDist.showAngleInput,
      "Distance pill enables numeric distance input in BlueprintContextBar");
    near(tool.setDistanceFromText("25mm").unwrap(), 25.0, "Distance text parsed 25mm", 1e-6);

    tool.setMateKind(MateKindOption.Angle);
    final ctxAng = BlueprintContextBar.describe(session);
    check(ctxAng != null && ctxAng.mateKind == "Angle" && ctxAng.showAngleInput && !ctxAng.showDistanceInput,
      "Angle pill enables numeric angle input in BlueprintContextBar");
    near(tool.setAngleFromText("30deg").unwrap(), 30.0, "Angle text parsed 30deg", 1e-6);

    tool.setMateKind(MateKindOption.Revolute);
    check(BlueprintContextBar.describe(session)?.mateKind == "Revolute", "Revolute pill active");
    tool.setMateKind(MateKindOption.Prismatic);
    check(BlueprintContextBar.describe(session)?.mateKind == "Prismatic", "Prismatic pill active");

    // Commit Distance=25mm mate via pill switcher!
    tool.setMateKind(MateKindOption.Distance);
    final committed = tool.confirm();
    check(committed.accepted && committed.completed && committed.mateKind == "distance",
      "Confirmed Distance mate cleanly");
    check(session.source.contains("distance = 25mm"), "Committed distance = 25mm in assembly AST");
  }

  static function topologyAnchorSynthesisAndReuse():Void {
    final reg = ComponentRegistry();
    final plateDesc = PurePartComponent.describe("local.plate_bore",
      partWithBoreSource("Bore Plate", 60.0, 20.0, true)).unwrap();
    final flangeDesc = PurePartComponent.describe("local.flange_bore",
      partWithBoreSource("Bore Flange", 50.0, 15.0, false)).unwrap();
    reg.register(plateDesc).unwrap();
    reg.register(flangeDesc).unwrap();

    final asmSource = 'assembly "Topology Synthesis Test" #ts0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "plate" { component = "local.plate_bore" version = "1.0.0" }\n'
      + '  use "flange" { component = "local.flange_bore" version = "1.0.0" }\n'
      + '  component "Plate" #p1 { of = "plate" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Flange" #f1 { of = "flange" x = 100mm y = 80mm z = 40mm }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(asmSource, reg).unwrap();
    final tool = session.mateTool;

    final plateCylIdx = findFaceBySurfaceKind(session, "p1", CadKit.SurfaceKind.Cylinder);
    final flangeCylIdx = findFaceBySurfaceKind(session, "f1", CadKit.SurfaceKind.Cylinder);
    final plateTopIdx = findTopPlaneFaceIndex(session, "p1");
    final flangeTopIdx = findTopPlaneFaceIndex(session, "f1");

    // 1. 2-click raw Cylinder -> Cylinder synthesizes TopologyAnchor ports in both .part.hxon ASTs!
    tool.activate(false);
    final c1 = tool.clickBrepFace("p1", plateCylIdx);
    check(c1.accepted && !c1.completed, "click 1 accepted cylinder on p1");
    final c2 = tool.clickBrepFace("f1", flangeCylIdx);
    check(c2.accepted && c2.completed && c2.mateKind == "coaxial",
      '2-click Cylinder->Cylinder committed Coaxial mate (msg="${c2.message}")');
    check(c2.synthesizedPorts.length == 2,
      'Synthesized 2 TopologyAnchor ports for raw cylinders (got ${c2.synthesizedPorts.length})');

    final synthPlateSrc = session.synthesizedPartSource("local.plate_bore") ?? "";
    final synthFlangeSrc = session.synthesizedPartSource("local.flange_bore") ?? "";
    check(synthPlateSrc.contains('anchor = "axis"') && synthPlateSrc.contains('selector = "name:hxon-'),
      "Plate .part.hxon AST selects the synthesized axis port by its persistent name");
    check(synthFlangeSrc.contains('anchor = "axis"') && synthFlangeSrc.contains('selector = "name:hxon-'),
      "Flange .part.hxon AST selects the synthesized axis port by its persistent name");

    // Verify flange bore is now coaxial with plate bore (both centered at X=0mm, Y=0mm in world)!
    final f1After = session.occurrence("f1") ?? throw "Missing f1";
    final flangeBoreWorld = f1After.pose.transformPoint(0.0, 0.0, 0.0);
    near(flangeBoreWorld.x, 0.0, "Coaxial solve aligned flange bore X=0mm", 0.1);
    near(flangeBoreWorld.y, 0.0, "Coaxial solve aligned flange bore Y=0mm", 0.1);

    // 2. Click Plane -> Plane where p1 ALREADY has `top_plane` TopologyAnchor -> REUSES p1.top_plane, synthesizes f1!
    tool.activate(false);
    _ = tool.clickBrepFace("p1", plateTopIdx);
    final pRes = tool.clickBrepFace("f1", flangeTopIdx);
    check(pRes.accepted && pRes.completed && pRes.mateKind == "planar",
      '2-click Plane->Plane committed Planar mate (msg="${pRes.message}")');
    check(pRes.reusedPorts.contains("p1.top_plane"),
      'Reused existing p1.top_plane TopologyAnchor port (reused=${pRes.reusedPorts.join(",")})');
    check(pRes.synthesizedPorts.length == 1,
      'Synthesized only 1 new TopologyAnchor port for f1 (got ${pRes.synthesizedPorts.length})');

    // 3. Undo both mates cleanly restores pre-synthesis state with 0 leaks!
    check(session.undo().unwrap(), "undo planar mate");
    check(session.undo().unwrap(), "undo coaxial mate");
    check(session.evaluated()?.mates?.length == 0, "undo removed all mates");
    check(session.synthesizedPartSource("local.plate_bore") == null,
      "undo restored pre-synthesis plate AST");
    check(session.redo().unwrap(), "redo coaxial mate");
    check(session.evaluated()?.mates?.length == 1, "redo restored coaxial mate");
  }

  static function livePreCommitSolvePreviewAndDiagnostics():Void {
    final reg = ComponentRegistry();
    reg.register(makeBoxComponent("test.base", "Base", 80.0, 80.0, 20.0)).unwrap();
    reg.register(makeBoxComponent("test.slider", "Slider", 40.0, 40.0, 20.0)).unwrap();

    final asmSource = 'assembly "PreCommit Preview Test" #pp0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "base" { component = "test.base" version = "1.0.0" }\n'
      + '  use "slider" { component = "test.slider" version = "1.0.0" }\n'
      + '  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Slider" #slider { of = "slider" x = 150mm y = 50mm z = 80mm }\n'
      + '  component "Anchor" #anchor { of = "slider" x = 0mm y = 0mm z = 120mm grounded = true }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(asmSource, reg).unwrap();
    final tool = session.mateTool;
    final srcBefore = session.source;

    // 1. Valid live pre-commit preview (Planar on base.top -> slider.bottom).
    tool.activate(true);
    tool.setMateKind(MateKindOption.Planar);
    tool.setAlignMode(PortSnapAlignMode.FaceToFace);
    _ = tool.stagePort("base.top");
    final stagedPlanar = tool.stagePort("slider.bottom");
    check(stagedPlanar.accepted && !stagedPlanar.completed, "staged planar mate without mutating file");
    check(session.source == srcBefore, "pre-commit preview did not mutate assembly source");
    final previewValid = tool.currentPreview ?? throw "Missing Valid pre-commit preview";
    check(previewValid.status == MatePreviewStatus.Valid,
      'Planar preview status is Valid (got ${previewValid.statusLabel}: ${previewValid.summary})');
    final predictedSlider = previewValid.previewPoses.get("slider") ?? throw "Missing preview slider pose";
    near(predictedSlider.oz, 20.0, "Pre-commit preview solved slider Z=20mm flush on base.top", 0.5);
    check(session.integrityOverlay.previewMateVisuals.length == 0,
      "Valid preview emits no conflict/implied warning badge");

    // Commit planar, then add coaxial -> yields inferred Revolute DOF!
    check(tool.confirm().completed, "committed planar mate");
    tool.activate(true);
    tool.setMateKind(MateKindOption.Coaxial);
    tool.setAlignMode(PortSnapAlignMode.FaceToFace);
    _ = tool.stagePort("base.top");
    _ = tool.stagePort("slider.bottom");
    check(tool.currentPreview?.status == MatePreviewStatus.Valid, "Coaxial + Planar preview is Valid");
    check(tool.confirm().completed, "committed coaxial mate");

    // 2. Implied / Redundant live pre-commit preview (Parallel on already planar+coaxial Z ports)!
    tool.activate(true);
    tool.setMateKind(MateKindOption.Parallel);
    tool.setAlignMode(PortSnapAlignMode.FaceToFace);
    _ = tool.stagePort("base.top");
    _ = tool.stagePort("slider.bottom");
    final previewImplied = tool.currentPreview ?? throw "Missing Implied pre-commit preview";
    check(previewImplied.status == MatePreviewStatus.Implied,
      'Parallel after Planar+Coaxial detected as Implied (got ${previewImplied.statusLabel}: ${previewImplied.summary})');
    check(BlueprintContextBar.describe(session)?.previewStatus == "Implied / Redundant",
      "BlueprintContextBar displays Implied / Redundant status");
    check(session.integrityOverlay.previewMateVisuals.length == 1
      && session.integrityOverlay.previewMateVisuals[0].health == MateHealthKind.Implied,
      "Overlay emits amber pre-commit Implied visual");
    // Commit implied mate -> active impliedMateVisuals populated in overlay!
    check(tool.confirm().completed, "committed implied mate");
    check(session.integrityOverlay.impliedMateVisuals.length >= 1,
      "Active implied mate emits amber badge in BlueprintIntegrityOverlay");

    // 3. Conflicting live pre-commit preview (Fixed between two grounded occurrences 100mm apart)!
    tool.activate(true);
    tool.setMateKind(MateKindOption.Fixed);
    tool.setAlignMode(PortSnapAlignMode.FaceToFace);
    _ = tool.stagePort("base.top");
    _ = tool.stagePort("anchor.bottom");
    final previewConflict = tool.currentPreview ?? throw "Missing Conflicting pre-commit preview";
    check(previewConflict.status == MatePreviewStatus.Conflicting,
      'Fixed mate between distant grounded bodies detected as Conflicting (got ${previewConflict.statusLabel})');
    check(BlueprintContextBar.describe(session)?.previewStatus == "Conflicting",
      "BlueprintContextBar displays Conflicting status");
    check(session.integrityOverlay.previewMateVisuals.length == 1
      && session.integrityOverlay.previewMateVisuals[0].health == MateHealthKind.Conflicting,
      "Overlay emits red pre-commit Conflicting visual");

    tool.cancel();
    check(session.integrityOverlay.previewMateVisuals.length == 0,
      "Cancelling mate tool clears pre-commit preview overlay");
  }

  static function liveConstrainedDragInViewportHandles():Void {
    final reg = ComponentRegistry();
    reg.register(makeBoxComponent("test.rail", "Rail", 300.0, 60.0, 20.0)).unwrap();
    reg.register(makeBoxComponent("test.car", "Carriage", 50.0, 50.0, 30.0)).unwrap();

    final asmSource = 'assembly "Constrained Drag Test" #cd0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "rail" { component = "test.rail" version = "1.0.0" }\n'
      + '  use "car" { component = "test.car" version = "1.0.0" }\n'
      + '  component "Rail" #rail { of = "rail" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Left Carriage" #car_l { of = "car" }\n'
      + '  component "Right Carriage" #car_r { of = "car" }\n'
      + '  mate "Left Slide" #j_left {\n'
      + '    from = "rail.top"\n'
      + '    to = "car_l.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    min = -100mm\n'
      + '    max = 100mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  mate "Right Slide" #j_right {\n'
      + '    from = "rail.top"\n'
      + '    to = "car_r.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    offset = [0mm, 60mm, 0mm]\n'
      + '    min = -100mm\n'
      + '    max = 100mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  couple "Mirror Sync" #cp_sync {\n'
      + '    driven = "j_right"\n'
      + '    driver = "j_left"\n'
      + '    ratio = -1.0\n'
      + '  }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    final scene = EditorScene();
    var handles:Null<BlueprintViewportHandles> = null;
    defer {
      handles?.dispose();
      session.dispose();
      scene.dispose();
    }
    session.open(asmSource, reg).unwrap();
    handles = BlueprintViewportHandles(session, scene, () -> true);
    final h = handles;

    final camera = PerspectiveCamera();
    camera.setTarget(0.0, 0.0, 0.035, 1.0);
    camera.setAngle(-Math.PI * 0.5, 0.25);
    final vpW = 1000.0;
    final vpH = 800.0;

    // Project center of #car_l (0, 0, 0.035m) and a +0.060m X target on screen.
    final pStart = camera.project(0.0, 0.0, 0.035, vpW, vpH) ?? throw "car_l failed to project";
    final pMoved = camera.project(0.060, 0.0, 0.035, vpW, vpH) ?? throw "target failed to project";
    final dx = pMoved.x - pStart.x;
    final dy = pMoved.y - pStart.y;

    final baselineCompile = session.compileCount;
    final baselineShapes = CadKit.resourceCountsGetChecked().get_shapeCount();
    final initialX = session.occurrence("car_l")?.pose?.ox ?? 0.0;

    // 1. Start constrained drag via BlueprintViewportHandles -> move live -> cancel (Escape)!
    check(h.beginConstrainedDragOn("car_l", camera, vpW, vpH, pStart.x, pStart.y),
      "BlueprintViewportHandles started live constrained drag on #car_l");
    check(h.isDraggingConstrained() && h.activeConstrainedDragOccurrence() == "car_l",
      "isDraggingConstrained() active for #car_l");
    check(session.constrainedDragActive, "session.constrainedDragActive is true");
    check(BlueprintContextBar.describe(session)?.constrainedDragActive == true,
      "BlueprintContextBar reports constrainedDragActive");

    h.move(dx * 0.5, dy * 0.5);
    h.move(dx, dy);

    final draggedX = session.occurrence("car_l")?.pose?.ox ?? 0.0;
    check(draggedX > initialX + 20.0,
      'Constrained drag moved #car_l along +X rail ($initialX -> $draggedX mm)');
    final liveRightX = session.occurrence("car_r")?.pose?.ox ?? 0.0;
    near(liveRightX, -draggedX,
      "Live constrained drag propagated block couple to #car_r in real time", 0.5);
    check(session.compileCount == baselineCompile,
      "Zero OCCT recompilations during 60fps constrained drag");
    check(CadKit.resourceCountsGetChecked().get_shapeCount() == baselineShapes,
      "Zero new OCCT shapes allocated during constrained drag");
    check(!session.isDirty && session.undoCount == 0,
      "Live constrained drag does not dirty file before commit");

    // Cancel via Escape (cancelDraft) -> restores exact pre-drag poses on both driver and coupled body!
    check(h.cancelDraft(), "cancelDraft() cancelled active constrained drag");
    check(!h.isDraggingConstrained() && !session.constrainedDragActive,
      "cancelDraft cleared constrained drag state");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, initialX,
      "Cancel restored exact pre-drag pose on #car_l", 1e-4);
    near(session.occurrence("car_r")?.pose?.ox ?? 0.0, 0.0,
      "Cancel restored exact pre-drag pose on coupled #car_r", 1e-4);

    // 2. Drag again and COMMIT on release -> atomic undoable AST edit + couple propagation!
    check(h.beginConstrainedDragOn("car_l", camera, vpW, vpH, pStart.x, pStart.y),
      "Restarted constrained drag on #car_l");
    h.move(dx, dy);
    h.finish(true);
    check(!h.isDraggingConstrained() && !session.constrainedDragActive, "finish(true) ended constrained drag");
    check(session.isDirty && session.undoCount == 1,
      "Committed constrained drag recorded as ONE undoable AST edit");
    final committedX = session.occurrence("car_l")?.pose?.ox ?? 0.0;
    check(committedX > initialX + 20.0, 'Committed #car_l X persisted ($committedX mm)');
    final committedRightX = session.occurrence("car_r")?.pose?.ox ?? 0.0;
    near(committedRightX, -committedX,
      "Coupled #car_r mirrored #car_l via block couple (ratio = -1.0)", 0.5);

    // Undo restores exact pre-drag state; redo re-applies committed drag!
    check(session.undo().unwrap(), "undo constrained drag");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, initialX, "undo restored #car_l X=0mm", 1e-3);
    near(session.occurrence("car_r")?.pose?.ox ?? 0.0, 0.0, "undo restored coupled #car_r X=0mm", 1e-3);
    check(session.redo().unwrap(), "redo constrained drag");
    near(session.occurrence("car_l")?.pose?.ox ?? 0.0, committedX, "redo restored #car_l X", 1e-3);
  }

  static function inferredJointsInGizmoAndOverlayVisuals():Void {
    final reg = ComponentRegistry();
    reg.register(makeBoxComponent("test.base", "Base", 120.0, 120.0, 20.0)).unwrap();
    reg.register(makeBoxComponent("test.part", "Part", 40.0, 40.0, 20.0)).unwrap();

    final asmSource = 'assembly "Inferred DOF & Overlays Test" #id0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "base" { component = "test.base" version = "1.0.0" }\n'
      + '  use "part" { component = "test.part" version = "1.0.0" }\n'
      + '  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "Rotor" #rotor { of = "part" }\n'
      + '  component "SlideBlock" #slider { of = "part" }\n'
      + '  component "DriveA" #drv_a { of = "part" }\n'
      + '  component "DriveB" #drv_b { of = "part" }\n'
      + '  mate "Rotor Plane" #m_rot_plane {\n'
      + '    from = "base.top"\n'
      + '    to = "rotor.bottom"\n'
      + '    kind = "planar"\n'
      + '    align = "face_to_face"\n'
      + '  }\n'
      + '  mate "Rotor Axis" #m_rot_axis {\n'
      + '    from = "base.top"\n'
      + '    to = "rotor.bottom"\n'
      + '    kind = "coaxial"\n'
      + '    align = "face_to_face"\n'
      + '  }\n'
      + '  mate "Rotor Redundant Parallel" #m_rot_implied {\n'
      + '    from = "base.top"\n'
      + '    to = "rotor.bottom"\n'
      + '    kind = "parallel"\n'
      + '    align = "face_to_face"\n'
      + '  }\n'
      + '  mate "Slide Plane Z" #m_sld_z {\n'
      + '    from = "base.top"\n'
      + '    to = "slider.bottom"\n'
      + '    kind = "planar"\n'
      + '    align = "face_to_face"\n'
      + '  }\n'
      + '  mate "Slide Plane X" #m_sld_x {\n'
      + '    from = "base.side_x"\n'
      + '    to = "slider.side_x"\n'
      + '    kind = "planar"\n'
      + '    align = "coincident"\n'
      + '  }\n'
      + '  mate "Joint A" #j_a {\n'
      + '    from = "base.top"\n'
      + '    to = "drv_a.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    offset = [-40mm, 0mm, 0mm]\n'
      + '    min = -50mm\n'
      + '    max = 50mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  mate "Joint B" #j_b {\n'
      + '    from = "base.top"\n'
      + '    to = "drv_b.bottom"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    align = "face_to_face"\n'
      + '    offset = [40mm, 0mm, 0mm]\n'
      + '    min = -50mm\n'
      + '    max = 50mm\n'
      + '    value = 0mm\n'
      + '  }\n'
      + '  couple "Dual Drive" #cp_ab {\n'
      + '    driven = "j_b"\n'
      + '    driver = "j_a"\n'
      + '    ratio = 1.0\n'
      + '  }\n'
      + '}\n';

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.open(asmSource, reg).unwrap();
    final eval = session.evaluated() ?? throw "Missing evaluated assembly";
    check(eval.inferredJoints.length == 2,
      'Assembly inferred 2 joints (Revolute + Prismatic), got ${eval.inferredJoints.length}');

    // 1. BlueprintJointGizmo receives BOTH explicit kinematic joints AND inferred joints!
    final gizmo = session.jointGizmo;
    final handles = gizmo.gizmoHandles();
    var foundInferredRev = false;
    var foundInferredPris = false;
    var foundExplicitA = false;
    var inferredPrisKey = "";
    for (h in handles) {
      if (h.isInferred && h.toOccurrence == "rotor" && h.kind == "revolute") {
        foundInferredRev = true;
        check(h.inferredMateIds.length >= 2, "inferred revolute lists contributing mates");
      } else if (h.isInferred && h.toOccurrence == "slider" && h.kind == "prismatic") {
        foundInferredPris = true;
        inferredPrisKey = h.jointKey;
      } else if (!h.isInferred && h.jointKey == "j_a") {
        foundExplicitA = true;
      }
    }
    check(foundInferredRev, "BlueprintJointGizmo exposes inferred Revolute handle for #rotor");
    check(foundInferredPris, "BlueprintJointGizmo exposes inferred Prismatic handle for #slider");
    check(foundExplicitA, "BlueprintJointGizmo retains explicit kinematic handle #j_a");

    // Scrub inferred Prismatic joint via BlueprintJointGizmo with ZERO OCCT recompiles!
    final prisHandle = handles.find(h -> h.jointKey == inferredPrisKey)
      ?? throw "Missing inferred prismatic handle";
    final startSliderY = session.occurrence("slider")?.pose?.oy ?? 0.0;
    final startCompiles = session.compileCount;
    final rayOrigin = [prisHandle.pivot[0], prisHandle.pivot[1], prisHandle.pivot[2] + 1.0];
    _ = gizmo.beginDrag(inferredPrisKey, rayOrigin, [0.0, 0.0, -1.0]).unwrap();
    _ = gizmo.updateDrag([
      rayOrigin[0] + prisHandle.axis[0] * 0.04,
      rayOrigin[1] + prisHandle.axis[1] * 0.04,
      rayOrigin[2]
    ], [
      0.0,
      0.0,
      -1.0
    ]).unwrap();
    final movedSliderY = session.occurrence("slider")?.pose?.oy ?? 0.0;
    check(Math.abs(movedSliderY - startSliderY) > 10.0,
      'Inferred prismatic gizmo scrub slid #slider live ($startSliderY -> $movedSliderY mm)');
    check(session.compileCount == startCompiles, "0 OCCT recompiles while scrubbing inferred joint gizmo");
    _ = gizmo.cancelDrag().unwrap();
    near(session.occurrence("slider")?.pose?.oy ?? 0.0, startSliderY,
      "cancelDrag on inferred joint gizmo restored pre-drag pose", 1e-3);

    // 2. Verify BlueprintIntegrityOverlay emits Teal inferred DOFs, Purple coupling arcs, and Amber implied badges!
    final overlay = session.integrityOverlay;
    check(overlay.hasConstraintOverlays(), "overlay.hasConstraintOverlays() is true");
    check(overlay.inferredDofVisuals.length == 2,
      'Overlay emitted 2 teal inferred DOF visuals (got ${overlay.inferredDofVisuals.length})');
    near(overlay.inferredDofVisuals[0].colorRgb[0], BlueprintIntegrityOverlay.TEAL_INFERRED_DOF_RGB[0],
      "Inferred DOF visual uses teal RGB", 1e-6);

    check(overlay.couplingArcs.length == 1,
      'Overlay emitted 1 purple coupling arc for block couple (got ${overlay.couplingArcs.length})');
    final arc = overlay.couplingArcs[0];
    check(arc.driverJointKey == "j_a" && arc.drivenJointKey == "j_b",
      "Coupling arc connects j_a -> j_b");
    near(arc.colorRgb[0], BlueprintIntegrityOverlay.PURPLE_COUPLING_RGB[0],
      "Coupling arc uses purple RGB", 1e-6);
    check(arc.arcApexM[2] > arc.driverPointM[2], "Coupling arc apex lifts above chord");

    check(overlay.impliedMateVisuals.length >= 1,
      'Overlay emitted amber implied mate badge (got ${overlay.impliedMateVisuals.length})');
    check(overlay.impliedMateVisuals[0].health == MateHealthKind.Implied,
      "Implied visual has MateHealthKind.Implied");
    near(overlay.impliedMateVisuals[0].colorRgb[0], BlueprintIntegrityOverlay.AMBER_IMPLIED_RGB[0],
      "Implied visual uses amber RGB", 1e-6);

    // 3. Verify active conflicting assembly diagnostics emit red conflictingMateVisuals!
    final conflictSource = 'assembly "Conflict Overlay Test" #co0 {\n'
      + '  length_unit = "mm"\n'
      + '  use "base" { component = "test.base" version = "1.0.0" }\n'
      + '  use "part" { component = "test.part" version = "1.0.0" }\n'
      + '  component "Base" #base { of = "base" x = 0mm y = 0mm z = 0mm grounded = true }\n'
      + '  component "FixedPart" #fp { of = "part" x = 0mm y = 0mm z = 120mm grounded = true }\n'
      + '  mate "Bad Mate" #m_conflict {\n'
      + '    from = "base.top"\n'
      + '    to = "fp.bottom"\n'
      + '    kind = "fixed"\n'
      + '    align = "face_to_face"\n'
      + '  }\n'
      + '}\n';
    final conflictEval = ComponentAssembly.open(conflictSource, reg).unwrap();
    overlay.updateAssemblyOverlays(session, conflictEval);
    check(overlay.conflictingMateVisuals.length >= 1,
      'Overlay emitted red conflicting mate visual (got ${overlay.conflictingMateVisuals.length})');
    check(overlay.conflictingMateVisuals[0].health == MateHealthKind.Conflicting,
      "Conflicting visual has MateHealthKind.Conflicting");
    near(overlay.conflictingMateVisuals[0].colorRgb[0], BlueprintIntegrityOverlay.RED_CONFLICT_RGB[0],
      "Conflicting visual uses red RGB", 1e-6);
  }
}
