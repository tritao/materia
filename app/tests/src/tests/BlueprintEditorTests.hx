package tests;

import materia.cad.authoring.CadPartFormatProvider;
import app.Present;
import materia.sim.blueprint.ui.ProjectSessionVariants.SessionContributors;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.cad.ui.CadSessionSlots;
import materia.sim.blueprint.ui.AssemblyWorkbench;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.sim.ui.SensorConfiguration;
import app.core.testing.ContextView;
import app.EditorApp;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.PerspectiveCamera;
import app.project.ProjectDocumentSession;
import app.scene.InspectorPanel;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.arch.WindowBlueprint;
import materia.cad.Shape;
import materia.cad.parametric.BlueprintCompiler;
import materia.cad.parametric.BlueprintIntegrity;
import materia.cad.parametric.CompiledBlueprintCache;
import materia.cad.ui.MechanicalDrawingPanel;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor.ComponentSourceKind;
import materia.component.ComponentRegistry;
import materia.jobs.MachiningJobExtension.MachiningJobAttachment;
import materia.jobs.MissionJobExtension.MissionJobAttachment;
import materia.jobs.PressBrakeJobExtension.PressBrakeJobAttachment;
import materia.jobs.PrintJobExtension.PrintJobAttachment;
import materia.jobs.WireCutJobExtension.WireCutJobAttachment;
import materia.drawing.SheetSvg;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiContext;
import materia.machine.assembly.BlueprintBom;
import materia.machine.blueprints.ExtrusionFrameBlueprint;
import materia.machine.blueprints.ServoBlueprint;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.machine.process.foam.WireCutSessionProvider;
import materia.machine.process.pressbrake.PressBrakeSessionProvider;
import materia.machine.ui.CncJobCapability;
import materia.machine.printing.ui.PrintJobCapability;
import materia.machine.foam.ui.WireCutJobCapability;
import materia.process.session.MissionSessionProvider;
import materia.project.scene.HxonFileWatcher;
import materia.robot.world.RobotWorld;
import materia.sim.assembly.AssemblyMjcf;
import materia.sim.assembly.AssemblySimBridge;
import materia.sim.assembly.AssemblySimModel.AssemblyBackend;
import materia.sim.assembly.AssemblySimModel.AssemblyJointKind;
import materia.sim.blueprint.ui.BlueprintAssemblyController;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter;
import materia.sim.blueprint.ui.BlueprintAssemblyExporter.BlueprintExportKind;
import materia.sim.blueprint.ui.BlueprintAssemblySession;
import materia.sim.blueprint.ui.BlueprintInspectorPanel;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.ClashSeverity;
import materia.sim.blueprint.ui.BlueprintIntegrityOverlay.IntegrityIssueKind;
import materia.sim.blueprint.ui.BlueprintQuantityInput;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import materia.sim.blueprint.ui.BlueprintScene;
import materia.sim.blueprint.ui.BlueprintViewportHandles;
import materia.sim.blueprint.ui.ProjectSessionVariants;
import materia.machine.ui.DeclarativeVariantJobs;
import materia.sim.blueprint.ui.ProjectVariantModel;
import materia.sim.blueprint.ui.ProjectVariantPanel;
import materia.machine.sim.ui.MachineControlModel;
import std.expression.Units;
import std.expression.Value;
import std.fs.Files;
import std.fs.Path;
import std.fs.TempDir;
import std.json.Json;
import materia.toolpath.motion.CncSessionProvider;
import materia.machine.process.printing.PrintSessionProvider;

/**
 * End-to-end headless editor tests for ADR-006 Track M3 (`BlueprintAssemblySession` + `BlueprintInspectorPanel`).
 *
 * Exercises all four real component kinds (`HxonPart` CAD lug, `PinnedAsset` STEP bearing,
 * `Code` `ServoBlueprint` + `WindowBlueprint` at two wall depths, and `Assembly` `XyzStageBlueprint`)
 * through one live editor session: auto-discovery, uniform inspection, OCCT B-rep compilation & 3D
 * `ResolvedPort` frames, input & host edits, rejected candidate preservation, `makeUnique`,
 * undo/redo hash & solid restoration, disk save/reopen, missing-package recovery, and UI rendering.
 */
class BlueprintEditorTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw Exception("BlueprintEditorTests failed: " + message);
  }

  static function near(actual:Float, expected:Float, message:String, tolerance:Float = 0.5):Void {
    if (Math.abs(actual - expected) > tolerance)
      throw Exception('BlueprintEditorTests failed ($message): expected $expected, got $actual');
  }

  static function lugPartSource():String {
    return 'part "Pivot Lug" #aa03 {
  param "reach" #p1 { value = 60mm export = true min = 20 max = 200 description = "Center-to-base reach" }
  param "pin_radius" #p2 { value = 8mm export = true min = 3 max = 16 description = "Pin bore radius" }
  param "thickness" #p3 { value = 12mm export = true min = 4 max = 40 description = "Lug extrusion thickness" }
  param "internal_margin" #p4 { value = 20mm }

  constrained "Outline" #a1 {
    point #10 { x = 0mm y = -20mm }
    point #11 { x = -56mm y = -20mm }
    point #12 { x = -56mm y = 20mm }
    point #13 { x = 0mm y = 20mm }
    point #14 { x = 0mm y = 0mm }
    line #21 { start = "10" end = "11" }
    line #22 { start = "11" end = "12" }
    line #23 { start = "12" end = "13" }
    arc #24 { center = "14" start = "10" end = "13" }
    circle #25 { center = "14" radius = 7mm }
    fixed #31 { point = "10" }
    fixed #32 { point = "13" }
    fixed #33 { point = "14" }
    horizontal #34 { line = "21" }
    horizontal #35 { line = "23" }
    vertical #36 { line = "22" }
    distance "Reach" #41 { start = "10" end = "11" length = param.reach.value }
    radius "Pin" #42 { entity = "25" length = param.pin_radius.value }
  }

  extrude "Body" #b1 { source = "a1" amount = param.thickness.value }

  port "base" #pt1 {
    kind = "cadkit.frame"
    anchor = "datum"
    x = -param.reach.value
    y = 0mm
    z = 0mm
    axis = [-1, 0, 0]
  }

  port "top_face" #pt2 {
    kind = "cadkit.frame"
    anchor = "face"
    feature = #b1
    selector = "max:+z"
  }

  port "pin_axis" #pt3 {
    kind = "cadkit.axis"
    anchor = "axis"
    feature = #b1
    selector = "cylinder:min_radius"
  }

  facet "materialkit.material" #f1 { value = "steel-304" }
}
';
  }

  static function exportTestBearingStep(stepPath:String):String {
    final outer = Shape.cylinder(11.0, 7.0);
    final bore = Shape.cylinder(4.0, 7.0);
    final ring = outer.cut(bore);
    ring.exportStep(stepPath);
    outer.close();
    bore.close();
    ring.close();
    return std.crypto.Sha256.digest(Files.read(stepPath).unwrap()).toHex().toLowerCase();
  }

  static function renderPanelLabels(session:BlueprintAssemblySession, targetId:String,
      ?onRetry:() -> Void):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(420, 1600);
    final root = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.build(session, targetId, ctx, true,
      onRetry)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function hasText(labels:Array<String>, needle:String):Bool {
    for (entry in labels) {
      if (entry.contains(needle)) return true;
    }
    return false;
  }

  static function renderInspectorLabels(editor:EditorApp):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(420, 1600);
    final root = ui.submit(ContextView(ctx -> InspectorPanel.build(editor, ctx)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function liveProjectDocumentSessionAndInspector():Void {
    // 1. Verify fixed-grammar ADR-006 detection vs legacy recipe / structural / empty assemblies.
    final liveAssemblySource =
      '// Live ADR-006 assembly
assembly "Live Workcell" {
  length_unit = "mm"
  use "lug" { component = "parts/pivot-lug" }
  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }
  use "window" { component = "${WindowBlueprint.ID}" version = "${WindowBlueprint.VERSION}" }
  use "stage" { component = "${XyzStageBlueprint.ID}" version = "${XyzStageBlueprint.DEFAULT_VERSION}" }

  variant "StandardDrive" #v1 {
    of = "servo"
    set "sealing" { value = "IP65" }
  }

  component "Pivot Lug" #lug {
    of = "lug"
    x = 120mm
    y = 0mm
    z = 0mm
  }

  component "Main Servo" #srv {
    of = "servo"
    variant = "v1"
    x = 0mm
    y = 0mm
    z = 0mm
    set "power" { value = 400W }
  }

  component "Cell Window" #win {
    of = "window"
    x = 0mm
    y = 600mm
    z = 0mm
    set "width" { value = 1200mm }
    set "height" { value = 1200mm }
    host "wallDepth" { value = 200mm }
  }

  component "XYZ Stage" #stage {
    of = "stage"
    x = -500mm
    y = 0mm
    z = 0mm
  }
}
';
    check(BlueprintAssemblySession.isBlueprintAssembly(liveAssemblySource),
      "ADR-006 assembly detected as blueprint assembly");
    check(!BlueprintAssemblySession.isBlueprintAssembly('assembly "Empty" {}'),
      "empty assembly not classified as blueprint assembly");
    check(!BlueprintAssemblySession.isBlueprintAssembly('assembly "Legacy" { version = 1\n  linkedPart "Lug" #c1 { document = "b1" }\n}'),
      "legacy linkedPart assembly not classified as blueprint assembly");
    check(!BlueprintAssemblySession.isBlueprintAssembly('assembly "LegacyRecipe" { version = 1\n  recipe "m" "machinekit.motion.servo" #b1 { version = 1 }\n}'),
      "legacy recipe assembly not classified as blueprint assembly");
    check(!BlueprintAssemblySession.isBlueprintAssembly('assembly "Structural" { version = 13\n  component "Base" #c1 { id = "base" }\n  occurrence "B" #o1 { id = "b" component = "base" }\n}'),
      "legacy structural assembly not classified as blueprint assembly");

    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();
    final assemblyPath = Path.of(dir).join("live-workcell.assembly.hxon").toString();
    Files.writeText(assemblyPath, liveAssemblySource).unwrap();

    // 2. Open directly through ProjectDocumentSession -> routes to blueprintAssembly & populates live 3D scene!
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(assemblyPath);

    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("ProjectDocumentSession did not open blueprintAssembly");
    check(!session.isDirty() && !session.canUndo() && !session.canRedo(), "fresh live session starts clean");

    // Verify all 4 occurrences are populated in the live 3D EditorScene with meshes and transformed poses.
    for (id in ["lug", "srv", "win", "stage"]) {
      final sceneId = BlueprintScene.objectId(id);
      final obj = session.scene.object(sceneId) ?? throw Exception('Missing live 3D scene object $sceneId');
      check(obj.kind == "cad-preview" && obj.meshSnapshot != null && obj.meshSnapshot != "",
        'Scene object $sceneId has generated CAD mesh');
      check(obj.width > 0.0 && obj.height > 0.0 && obj.depth > 0.0,
        'Scene object $sceneId has positive 3D bounds');
    }

    final lugObjBefore = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug scene object");
    final lugDepthBefore = lugObjBefore.depth;
    final lugSnapshotBefore = lugObjBefore.meshSnapshot;
    // Lug is placed at x = +120mm (0.12m), so its bounding center X must reflect the translated BlueprintPose!
    near(lugObjBefore.depth, 0.012, "lug initial scene depth is 12mm in metres", 0.0005);
    check(lugObjBefore.x > 0.08 && lugObjBefore.x < 0.14,
      'lug scene X (${lugObjBefore.x}m) reflects x=120mm BlueprintPose');

    final winObjBefore = session.scene.object(BlueprintScene.objectId("win"))
      ?? throw Exception("Missing win scene object");
    final winHeightBefore = winObjBefore.height;
    check(winObjBefore.y > 0.5, 'window scene Y (${winObjBefore.y}m) reflects y=600mm BlueprintPose');

    // Verify selectedId inspection routing through ProjectDocumentSession!
    session.scene.select(BlueprintScene.objectId("lug"));
    check(BlueprintAssemblyController.selectedBlueprintTarget(session) == "lug",
      "selectedBlueprintTarget mapped blueprint:lug -> lug");
    final inspectedLug = (BlueprintAssemblyController.inspectSelected(session)
      ?? throw Exception("Missing inspectSelected()")).unwrap();
    check(inspectedLug.length == 3, "inspectSelected() returned 3 exported Lug params");

    // 3. Edit via blueprintAssembly -> live 3D scene updates immediately!
    check(bp.setInput("lug", "thickness", Units.lengthMm(24.0)).unwrap(), "edit lug thickness to 24mm");
    check(session.isDirty() && session.canUndo() && !session.canRedo(), "session tracks dirty/undo after edit");
    final lugObjAfter = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after edit");
    near(lugObjAfter.depth, 0.024, "live 3D scene lug depth updated to 24mm", 0.0005);
    check(lugObjAfter.meshSnapshot != lugSnapshotBefore, "live 3D scene mesh snapshot refreshed on edit");

    check(bp.setHostInput("win", "wallDepth", Units.lengthMm(300.0)).unwrap(), "edit window host wallDepth to 300mm");
    final winObjAfter = session.scene.object(BlueprintScene.objectId("win"))
      ?? throw Exception("Missing win after host edit");
    check(winObjAfter.height > winHeightBefore + 0.05,
      'live 3D scene window depth grew with wallDepth (${winHeightBefore}m -> ${winObjAfter.height}m)');

    // 4. Undo & redo through ProjectDocumentSession update BOTH blueprintAssembly AND live 3D scene!
    check(session.undo(), "session.undo() undone wallDepth edit");
    check(session.canRedo() && session.canUndo(), "session has 1 undo + 1 redo");
    final winObjUndone = session.scene.object(BlueprintScene.objectId("win"))
      ?? throw Exception("Missing win after undo");
    near(winObjUndone.height, winHeightBefore, "session.undo() restored window 3D scene bounds", 0.0005);

    check(session.undo(), "session.undo() undone lug thickness edit");
    check(!session.canUndo() && !session.isDirty(), "undoing all edits restores clean session state");
    final lugObjUndone = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after undo");
    near(lugObjUndone.depth, lugDepthBefore, "session.undo() restored lug 3D scene depth", 0.0005);

    check(session.redo(), "session.redo() re-applied lug thickness edit");
    check(session.redo(), "session.redo() re-applied window wallDepth edit");
    check(session.isDirty() && !session.canRedo(), "session.redo() restored edited state");
    near((session.scene.object(BlueprintScene.objectId("lug")) ?? throw Exception("Missing lug")).depth, 0.024,
      "session.redo() restored 24mm lug in live 3D scene", 0.0005);

    // 5. Save through ProjectDocumentSession -> clears dirty & persists cleanly to disk!
    session.save();
    check(!session.isDirty() && !bp.isDirty, "session.save() cleared dirty flag");
    final onDisk = Files.readText(assemblyPath).unwrap();
    check(onDisk.contains("24mm") && onDisk.contains("300mm") && onDisk.startsWith("// Live ADR-006 assembly"),
      "saved file persisted edits and preserved comments");

    // 6. Reopen through a linked .project.hxon manifest via EditorApp & verify InspectorPanel!
    final manifestPath = Path.of(dir).join("workcell.project.hxon").toString();
    final manifestSource = 'project "Workcell" {\n  version = 1\n  root = #a1\n'
      + '  document "Live Workcell" #a1 { kind = "assembly" source = "live-workcell.assembly.hxon" }\n'
      + '  document "Pivot Lug" #b1 { kind = "part" source = "parts/pivot-lug.part.hxon" }\n'
      + '}\n';
    Files.writeText(manifestPath, manifestSource).unwrap();

    final editor = EditorApp(TestPaths.hostFonts(), Path.of(dir).join("workspace.json").toString(),
      null, {projectPath: manifestPath});
    defer editor.dispose();

    final editorBp = editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("EditorApp did not open linked ADR-006 assembly via blueprintAssembly");
    check(!editor.session.isDirty() && editor.session.designProject != null,
      "linked ADR-006 project opened cleanly in EditorApp");
    near((editor.scene.object(BlueprintScene.objectId("lug")) ?? throw Exception("Missing reopened lug")).depth,
      0.024, "reopened live 3D scene preserved saved 24mm lug", 0.0005);

    // Select Servo occurrence and verify InspectorPanel renders BlueprintInspectorPanel!
    editor.scene.select(BlueprintScene.objectId("srv"));
    final srvInspectorLabels = renderInspectorLabels(editor);
    check(hasText(srvInspectorLabels, "Main Servo"), "InspectorPanel rendered Servo title");
    check(hasText(srvInspectorLabels, "Authored") && hasText(srvInspectorLabels, "Inherited"),
      "InspectorPanel rendered Authored & Inherited badges");
    check(hasText(srvInspectorLabels, "Reset"), "InspectorPanel rendered Reset button");
    check(hasText(srvInspectorLabels, "200..750 W"), "InspectorPanel rendered dynamic FieldControl bounds");
    check(hasText(srvInspectorLabels, "machinekit.purchasing"), "InspectorPanel rendered facets summary");

    // Select Pivot Lug occurrence and verify InspectorPanel renders HXON Part parameters!
    editor.scene.select(BlueprintScene.objectId("lug"));
    final lugInspectorLabels = renderInspectorLabels(editor);
    check(hasText(lugInspectorLabels, "Pivot Lug") && hasText(lugInspectorLabels, "HXON Part"),
      "InspectorPanel rendered Pivot Lug HXON Part header");
    check(hasText(lugInspectorLabels, "thickness") && hasText(lugInspectorLabels, "reach"),
      "InspectorPanel rendered Pivot Lug exported parameters");

    // Select shared variant #v1 via treeModel and verify InspectorPanel renders the Variant!
    editor.treeModel.selectKey(BlueprintScene.variantKey("v1"));
    final variantInspectorLabels = renderInspectorLabels(editor);
    check(hasText(variantInspectorLabels, "StandardDrive") && hasText(variantInspectorLabels, "Variant"),
      "InspectorPanel rendered shared Variant #v1");

    // Verify desktop Undo/Redo commands route through ProjectDocumentSession -> BlueprintAssemblySession!
    check(editorBp.setInput("lug", "thickness", Units.lengthMm(30.0)).unwrap(), "edit lug in editor app");
    check(editor.commands.execute("editor.undo"), "editor.undo command executed for blueprint assembly");
    near((editor.scene.object(BlueprintScene.objectId("lug")) ?? throw Exception("Missing lug")).depth, 0.024,
      "editor.undo restored 24mm lug in editor 3D scene", 0.0005);
    check(editor.commands.execute("editor.redo"), "editor.redo command executed for blueprint assembly");
    near((editor.scene.object(BlueprintScene.objectId("lug")) ?? throw Exception("Missing lug")).depth, 0.030,
      "editor.redo restored 30mm lug in editor 3D scene", 0.0005);
  }

  static function renderOverviewLabels(session:BlueprintAssemblySession, ?onRetry:() -> Void):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(420, 2200);
    final root = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(session, ctx, true,
      onRetry)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function structuralEditsLiveSceneAndUndoRedo():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();

    final initialSource =
      '// Structural undo/redo live scene test
assembly "Structural Live Cell" {
  length_unit = "mm"
  use "lug" { component = "parts/pivot-lug" }
  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }
  use "stage" { component = "${XyzStageBlueprint.ID}" version = "${XyzStageBlueprint.DEFAULT_VERSION}" }

  variant "DrivePreset" #v1 {
    of = "servo"
    set "power" { value = 400W }
  }

  component "Base Lug" #lug1 {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 0mm
  }

  component "Stage A" #stage1 {
    of = "stage"
    x = -600mm
    y = 0mm
    z = 0mm
  }

  component "Stage B" #stage2 {
    of = "stage"
    x = 600mm
    y = 0mm
    z = 0mm
  }
}
';
    final assemblyPath = Path.of(dir).join("structural-live.assembly.hxon").toString();
    Files.writeText(assemblyPath, initialSource).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(assemblyPath);

    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Expected blueprintAssembly on ProjectDocumentSession");
    check(session.scene.object(BlueprintScene.objectId("lug2")) == null, "lug2 absent before addComponent");
    check(!session.isDirty(), "starts clean");

    // 1. addComponent -> live 3D scene object added immediately; undo removes it; redo restores it!
    check(bp.addComponent("lug2", "lug", {
      inputs: ["thickness" => Units.lengthMm(16.0)],
      label: "Upper Lug",
      z: 12.0
    }).unwrap(), "addComponent lug2 succeeded");
    check(session.isDirty() && session.canUndo(), "session dirty and undoable after addComponent");
    final lug2Obj = session.scene.object(BlueprintScene.objectId("lug2"))
      ?? throw Exception("addComponent did not add live 3D scene object blueprint:lug2");
    near(lug2Obj.depth, 0.016, "added lug2 live scene depth is 16mm", 0.0005);

    check(session.undo(), "undo addComponent");
    check(session.scene.object(BlueprintScene.objectId("lug2")) == null,
      "undo removed blueprint:lug2 from live 3D scene");
    check(!session.isDirty(), "undo restored clean state");

    check(session.redo(), "redo addComponent");
    check(session.scene.object(BlueprintScene.objectId("lug2")) != null,
      "redo restored blueprint:lug2 in live 3D scene");
    check(session.isDirty(), "redo restored dirty state");

    // Also add a variant-linked component
    check(bp.addComponent("srv1", "servo", {variantName: "v1", label: "Axis Servo", x: 300.0}).unwrap(),
      "addComponent srv1 with variant #v1");
    check(session.scene.object(BlueprintScene.objectId("srv1")) != null, "srv1 added to live 3D scene");
    check(bp.occurrence("srv1")?.variantId == "v1", "srv1 linked to variant #v1");

    function evalNow():materia.project.authoring.ComponentAssembly.EvaluatedAssembly
      return bp.evaluated() ?? throw Exception("Expected evaluated assembly");

    // 2. addMate + undo/redo
    final mateId = bp.addMate("lug1", "top_face", "lug2", "base", "fixed", "Stack Mate", "m_stack").unwrap();
    check(mateId == "m_stack", "addMate returned #m_stack");
    check(evalNow().mates.length == 1, "evaluated assembly has 1 mate");
    check(session.undo(), "undo addMate");
    check(evalNow().mates.length == 0, "undo removed mate");
    check(session.redo(), "redo addMate");
    check(evalNow().mates.length == 1, "redo restored mate");

    // 3. addConnection + undo/redo
    final connId = bp.addConnection("pwr1", "stage1", "power_in", "stage2", "power_in", "electrical.power", {
      length: "2.5m",
      spec: "4x2.5mm2 shielded",
      label: "Stage Power Bus"
    }).unwrap();
    check(connId == "pwr1", "addConnection returned #pwr1");
    check(evalNow().connections.length == 1, "evaluated assembly has 1 connection");
    near(evalNow().connections[0].length ?? 0.0, 2500.0, "connection length parsed 2.5m -> 2500mm", 0.01);
    check(session.undo(), "undo addConnection");
    check(evalNow().connections.length == 0, "undo removed connection");
    check(session.redo(), "redo addConnection");
    check(evalNow().connections.length == 1, "redo restored connection");

    // 4. addBomItem + undo/redo
    final bomId = bp.addBomItem("lube1", "GREASE-EP2-400G", 2.0, {
      unit: "tube",
      description: "EP2 Bearing Grease",
      category: "consumable",
      manufacturer: "SKF",
      forOccurrence: "lug2"
    }).unwrap();
    check(bomId == "lube1", "addBomItem returned #lube1");
    check(evalNow().bomItems.length == 1, "evaluated assembly has 1 bomItem");
    check(session.undo(), "undo addBomItem");
    check(evalNow().bomItems.length == 0, "undo removed bomItem");
    check(session.redo(), "redo addBomItem");
    check(evalNow().bomItems.length == 1, "redo restored bomItem");

    // 5. removeComponent prunes dangling mate & bomItem AND removes live 3D object; undo restores all!
    check(bp.removeComponent("lug2").unwrap(), "removeComponent lug2 succeeded");
    check(session.scene.object(BlueprintScene.objectId("lug2")) == null, "removeComponent removed lug2 from 3D scene");
    check(evalNow().mates.length == 0 && evalNow().bomItems.length == 0,
      "removeComponent pruned dangling mate and occurrence-scoped bomItem");
    check(session.undo(), "undo removeComponent");
    check(session.scene.object(BlueprintScene.objectId("lug2")) != null, "undo restored lug2 in 3D scene");
    check(evalNow().mates.length == 1 && evalNow().bomItems.length == 1,
      "undo restored pruned mate and bomItem");

    // 6. Explicit removeMate / removeConnection / removeBomItem + save preserves header comment
    check(bp.removeMate(0).unwrap(), "removeMate(0) succeeded");
    check(bp.removeConnection("pwr1").unwrap(), "removeConnection succeeded");
    check(bp.removeBomItem("lube1").unwrap(), "removeBomItem succeeded");
    check(evalNow().mates.length == 0 && evalNow().connections.length == 0
      && evalNow().bomItems.length == 0, "all structural blocks removed cleanly");

    session.save();
    final savedText = Files.readText(assemblyPath).unwrap();
    check(savedText.startsWith("// Structural undo/redo live scene test"), "comments preserved on save");
  }

  static function lockfileCaptureDriftUpgradeRollbackAndBomPanel():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final assemblyPath = Path.of(dir).join("locked-cell.assembly.hxon").toString();
    final lockPath = Path.of(dir).join("materia.lock.hxon").toString();

    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(ServoBlueprint.descriptor("1.0.0", 0.0)).unwrap();
    reg.register(ServoBlueprint.descriptor("2.0.0", 12.0)).unwrap();
    reg.register(XyzStageBlueprint.descriptor()).unwrap();

    final source =
      '// Lockfile UX test assembly
assembly "Locked Drive Cell" {
  length_unit = "mm"
  use "servo" { component = "${ServoBlueprint.ID}" version = "1.0.0" }
  use "stage" { component = "${XyzStageBlueprint.ID}" version = "${XyzStageBlueprint.DEFAULT_VERSION}" }

  component "Drive A" #srv1 {
    of = "servo"
    set "power" { value = 400W }
  }

  component "Stage A" #stage1 {
    of = "stage"
    x = 400mm
  }

  component "Stage B" #stage2 {
    of = "stage"
    x = 1200mm
  }

  connection "Power Bus" #pwr1 {
    kind = "electrical.power"
    from = "stage1.power_in"
    to = "stage2.power_in"
    spec = "4x2.5mm2"
    length = 2500mm
  }

  bomItem "Contact Grease" #bom1 {
    partNumber = "CONS-GREASE-01"
    quantity = 3
    unit = "tube"
    category = "consumable"
    manufacturer = "SKF"
  }
}
';
    Files.writeText(assemblyPath, source).unwrap();

    final session = BlueprintAssemblySession();
    defer session.dispose();
    session.openFile(assemblyPath, reg).unwrap();

    // 1. No sibling materia.lock.hxon initially -> Missing badge + Capture Lockfile button + BOM rows in panel!
    check(session.lockfileStatus() == null && session.lockfileSource == null, "starts without lockfile");
    final missingLabels = renderPanelLabels(session, "srv1");
    check(hasText(missingLabels, "Lockfile") && hasText(missingLabels, "Missing"),
      "panel renders Missing lockfile badge");
    check(hasText(missingLabels, "Capture Lockfile"), "panel renders Capture Lockfile button");
    check(hasText(missingLabels, "Bill of Materials"), "panel renders BOM heading");
    check(hasText(missingLabels, "MK-SRV-60-400W-IP65-NB"), "panel renders resolved component purchasing BOM row");
    check(hasText(missingLabels, "CONS-GREASE-01") && hasText(missingLabels, "3 tube"),
      "panel renders consumable bomItem row");
    check(hasText(missingLabels, "Power Bus") && hasText(missingLabels, "2500 mm"),
      "panel renders connection row in BOM section");

    // 2. Capture lockfile -> Pinned status, dirty until saved -> save writes sibling materia.lock.hxon!
    final capturedV1 = session.captureLockfile().unwrap();
    check(session.isDirty && session.isLockfileDirty, "captureLockfile marks session dirty");
    final pinnedStatus = session.lockfileStatus() ?? throw Exception("Expected LockVerification after capture");
    check(pinnedStatus.clean, "captured lockfile verifies clean");
    final pinnedLabels = renderPanelLabels(session, "srv1");
    check(hasText(pinnedLabels, "Pinned"), "panel renders Pinned lockfile badge");

    session.save().unwrap();
    check(!session.isDirty && !session.isLockfileDirty, "save cleared lockfile dirty flag");
    check(Files.metadata(lockPath).isOk(), "save persisted sibling materia.lock.hxon");
    final srv1V1Hash = session.compiled("srv1")?.blueprintHash ?? "";

    // 3. Reopen in a fresh session -> auto-detects sibling materia.lock.hxon cleanly!
    final reopened = BlueprintAssemblySession();
    defer reopened.dispose();
    reopened.openFile(assemblyPath, reg).unwrap();
    check(reopened.lockfilePath == lockPath && reopened.lockfileSource != null && !reopened.isDirty,
      "openFile auto-detected sibling materia.lock.hxon");
    check(reopened.lockfileStatus()?.clean == true, "auto-detected lockfile verified clean");

    // Also verify ProjectDocumentSession auto-detects sibling materia.lock.hxon when opening `.assembly.hxon`!
    final docSession = ProjectDocumentSession(false);
    defer docSession.dispose();
    docSession.open(assemblyPath);
    final docBp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Expected docSession.blueprintAssembly");
    check(docBp.lockfilePath == lockPath && docBp.lockfileStatus()?.clean == true,
      "ProjectDocumentSession auto-detected and verified sibling materia.lock.hxon");

    // 4. Drift detection: edit srv1 power -> BlueprintDrift detected -> Drifted badge + Upgrade button in panel!
    check(reopened.setInput("srv1", "power", Number(600.0, "power")).unwrap(), "edit srv1 power to induce drift");
    final driftedStatus = reopened.lockfileStatus() ?? throw Exception("Expected drifted LockVerification");
    check(!driftedStatus.clean && driftedStatus.findings.length >= 1, "power edit produced lockfile drift");
    final driftedLabels = renderPanelLabels(reopened, "srv1");
    check(hasText(driftedLabels, "Drifted") && hasText(driftedLabels, "Upgrade"),
      "panel renders Drifted badge and Upgrade button");

    // Undo power edit restores clean Pinned status!
    check(reopened.undo().unwrap(), "undo power edit");
    check(reopened.lockfileStatus()?.clean == true, "undo restored Pinned lockfile status");

    // 5. Explicit version upgrade (1.0.0 -> 2.0.0) + rollback (2.0.0 -> 1.0.0) + undo/redo!
    final upgradeTr = reopened.upgradeLockfile(ServoBlueprint.ID, "2.0.0").unwrap();
    check(upgradeTr.previousVersion == "1.0.0" && upgradeTr.targetVersion == "2.0.0", "upgraded servo 1.0.0 -> 2.0.0");
    check(reopened.occurrence("srv1")?.version == "2.0.0", "occurrence srv1 now at 2.0.0");
    check(reopened.lockfileStatus()?.clean == true && reopened.canRollbackLockfile(),
      "post-upgrade lockfile is clean and rollback-capable");
    final upgradedHash = reopened.compiled("srv1")?.blueprintHash ?? "";
    check(upgradedHash != srv1V1Hash, "2.0.0 servo changed blueprint hash");

    final postUpgradeLabels = renderOverviewLabels(reopened);
    check(hasText(postUpgradeLabels, "Pinned") && hasText(postUpgradeLabels, "Rollback"),
      "overview panel shows Pinned badge and Rollback button after upgrade");

    // Rollback reproduces exact v1.0.0 digests and restores lockfile!
    final rollbackTr = reopened.rollbackLockfile(ServoBlueprint.ID).unwrap();
    check(rollbackTr.targetVersion == "1.0.0", "rolled back servo to 1.0.0");
    check(reopened.occurrence("srv1")?.version == "1.0.0", "occurrence srv1 restored to 1.0.0");
    check((reopened.compiled("srv1")?.blueprintHash ?? "") == srv1V1Hash,
      "rollback reproduced exact v1.0.0 blueprint hash");
    check(reopened.lockfileStatus()?.clean == true && reopened.lockfileSource == capturedV1,
      "rollback restored clean v1 lockfile");

    // Undo rollback returns to 2.0.0; undo upgrade returns to 1.0.0 cleanly!
    check(reopened.undo().unwrap(), "undo rollback");
    check(reopened.occurrence("srv1")?.version == "2.0.0" && reopened.lockfileStatus()?.clean == true,
      "undo rollback restored 2.0.0");
    check(reopened.undo().unwrap(), "undo upgrade");
    check(reopened.occurrence("srv1")?.version == "1.0.0" && reopened.lockfileStatus()?.clean == true,
      "undo upgrade restored 1.0.0");
  }

  static final ALL_TWENTY_MACHINES:Array<String> = [
    "xyz-stage",
    "gantry-picker",
    "gantry-welder",
    "corexy",
    "cnc-router",
    "foam-cutter",
    "printer",
    "mobile-base",
    "sheet-router",
    "bench-mill",
    "press-brake",
    "cabinet-assembly",
    "robot-arm",
    "cobot-arm",
    "overhead-arm",
    "track-arm",
    "robot-welder",
    "robot-screwdriver",
    "picking-station",
    "machine-tending"
  ];

  static function verifyAdr006MachineProject(name:String):Void {
    final manifestPath = TestPaths.of('machines/$name/materia.project.hxon');
    check(Files.metadata(manifestPath).isOk(), 'missing manifest for $name: $manifestPath');

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    check(session.openProject(manifestPath), 'ProjectDocumentSession.openProject returned false for $name');

    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception('machines/$name did not open as live blueprintAssembly');
    check(session.designProject != null, 'machines/$name must attach designProject');
    check(!session.isDirty(), 'machines/$name should open clean');

    final eval = bp.evaluated() ?? throw Exception('machines/$name missing evaluated assembly');
    check(!eval.hasErrors(), 'machines/$name has evaluation errors: '
      + [for (d in eval.diagnostics) d.describe()].join("; "));
    check(eval.unresolved.length == 0, 'machines/$name has unresolved occurrences: '
      + [for (u in eval.unresolved) '${u.id}(${u.componentId ?? u.alias})'].join(", "));
    check(eval.resolved.length > 0, 'machines/$name has zero resolved occurrences');

    if (name == "robot-welder") {
      final unit = bp.occurrence("robot_unit")
        ?? throw Exception("robot-welder missing local sub-assembly #robot_unit");
      check(unit.sourceKind == ComponentSourceKind.Assembly,
        "robot-welder #robot_unit must resolve as Assembly sub-assembly");
    } else if (name == "machine-tending") {
      final armUnit = bp.occurrence("robot_arm_unit")
        ?? throw Exception("machine-tending missing cross-machine sub-assembly #robot_arm_unit");
      check(armUnit.sourceKind == ComponentSourceKind.Assembly,
        "machine-tending #robot_arm_unit must resolve as cross-machine Assembly sub-assembly");
    }

    final lockStatus = bp.lockfileStatus()
      ?? throw Exception('machines/$name missing auto-detected sibling materia.lock.hxon');
    check(lockStatus.clean && lockStatus.findings.length == 0,
      'machines/$name lockfile not clean: '
      + [for (f in lockStatus.findings) '${f.kind}:${f.message}'].join("; "));

    var meshCount = 0;
    for (occ in eval.resolved) {
      final sceneId = BlueprintScene.objectId(occ.id);
      final obj = session.scene.object(sceneId)
        ?? throw Exception('machines/$name missing 3D scene object $sceneId');
      check(obj.kind == "cad-preview" && obj.meshSnapshot != null && obj.meshSnapshot != "",
        'machines/$name scene object $sceneId missing CAD mesh');
      check(obj.width > 0.0 && obj.height > 0.0 && obj.depth > 0.0,
        'machines/$name scene object $sceneId has non-positive bounds');
      meshCount++;
    }
    check(meshCount > 0 && meshCount == eval.resolved.length,
      'machines/$name expected ${eval.resolved.length} 3D meshes, got $meshCount');

    final overviewLabels = renderOverviewLabels(bp);
    check(hasText(overviewLabels, "Pinned"), 'machines/$name overview panel missing Pinned lockfile badge');
    check(hasText(overviewLabels, eval.name), 'machines/$name overview panel missing assembly title "${eval.name}"');
  }

  static function openAllTwentyAdr006Machines():Void {
    check(ALL_TWENTY_MACHINES.length == 20, "expected 20 ADR-006 machines");
    final failures:Array<String> = [];
    for (name in ALL_TWENTY_MACHINES) {
      try {
        verifyAdr006MachineProject(name);
      } catch (e:Exception) {
        failures.push('$name: ${e.message}');
      }
    }
    if (failures.length > 0) {
      throw Exception("ADR-006 machine failures:\n  " + failures.join("\n  "));
    }

    // Verify Start Page catalog opening through EditorApp for both sub-assembly workcells.
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    for (id in ["machine-robot-welder", "machine-machine-tending"]) {
      final entry = app.chrome.ExampleCatalog.find(id)
        ?? throw Exception('Start Page catalog missing "$id"');
      final editor = EditorApp(TestPaths.hostFonts(), Path.of(dir).join('$id.json').toString());
      defer editor.dispose();
      app.chrome.ExampleCatalog.open(editor, entry);
      final bp = editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception('ExampleCatalog.open("$id") did not open live blueprintAssembly');
      final eval = bp.evaluated() ?? throw Exception('ExampleCatalog.open("$id") missing evaluated assembly');
      check(eval.unresolved.length == 0 && !eval.hasErrors(),
        'ExampleCatalog.open("$id") had unresolved or error occurrences');
      check(bp.lockfileStatus()?.clean == true, 'ExampleCatalog.open("$id") lockfile not Pinned');
      check(editor.scene.records().length >= eval.resolved.length,
        'ExampleCatalog.open("$id") did not populate 3D scene objects');
      check(editor.canSimulate(), 'ExampleCatalog.open("$id") must enable Play simulation');
    }
  }

  static function adr006MachineControlAndPlaySimulation():Void {
    // 1. picking-station: kinematic prismatic X-axis #j_tote_shuttle (0..250mm) -> Machine Control + Undo/Redo + MuJoCo Play.
    final pickingPath = TestPaths.of("machines/picking-station/materia.project.hxon");
    final session = ProjectDocumentSession(false);
    defer session.dispose();
    check(session.openProject(pickingPath), "open machines/picking-station");
    check(session.projectAssemblyDefinition != null && session.projectAssemblyState != null
      && session.projectPhysical != null,
      "ADR-006 picking-station projects assembly definition, state, and physical data");

    final axes = MachineControlModel.axes(EditorMachineDocument.of(session));
    check(axes.length == 1 && axes[0].id == "j_tote_shuttle",
      'picking-station exposes j_tote_shuttle axis (got ${[for (a in axes) a.id].join(", ")})');
    near(axes[0].minimum ?? -1.0, 0.0, "j_tote_shuttle min is 0mm", 1e-6);
    near(axes[0].maximum ?? -1.0, 250.0, "j_tote_shuttle max is 250mm", 1e-6);

    final toteBefore = session.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing blueprint:tote_shuttle");
    final x0 = toteBefore.x;
    final y0 = toteBefore.y;
    final z0 = toteBefore.z;

    check(MachineControlModel.set(EditorMachineDocument.of(session), "j_tote_shuttle", 125.0, true),
      "drive j_tote_shuttle to 125mm");
    final toteMoved = session.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing blueprint:tote_shuttle after drive");
    near(toteMoved.x, x0 + 0.125, "tote_shuttle moved +0.125m along X", 1e-4);
    near(toteMoved.y, y0, "tote_shuttle Y unchanged", 1e-4);
    near(toteMoved.z, z0, "tote_shuttle Z unchanged", 1e-4);

    check(session.canUndo() && session.undo(), "undo restores j_tote_shuttle pose");
    final toteUndone = session.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing blueprint:tote_shuttle after undo");
    near(toteUndone.x, x0, "undo restored tote_shuttle X", 1e-4);

    check(session.canRedo() && session.redo(), "redo re-applies j_tote_shuttle pose");
    final toteRedone = session.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing blueprint:tote_shuttle after redo");
    near(toteRedone.x, x0 + 0.125, "redo restored tote_shuttle +0.125m X", 1e-4);

    final world = RobotWorld();
    defer world.close();
    final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer sim.dispose();
    check(sim.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      'picking-station MuJoCo rebuild failed: ${sim.error}');
    check(sim.error == null, 'picking-station MuJoCo error: ${sim.error}');
    for (_ in 0...10) sim.step();
    final snap = sim.capturePresentationSnapshot();
    final toteVisual = snap.environment.find(p -> p.id == BlueprintScene.objectId("tote_shuttle"));
    final benchVisual = snap.environment.find(p -> p.id == BlueprintScene.objectId("bench"));
    check(toteVisual != null && benchVisual != null,
      "MuJoCo snapshot publishes live poses for blueprint:tote_shuttle and blueprint:bench");
    if (toteVisual != null) {
      check(Math.isFinite(toteVisual.position[0]) && Math.isFinite(toteVisual.position[1])
        && Math.isFinite(toteVisual.position[2]), "tote_shuttle live physics pose is finite");
      near(toteVisual.position[0], x0 + 0.125, "tote_shuttle holds 125mm pose in MuJoCo", 0.01);
    }
    sim.start();
    check(sim.isActive(), "picking-station enters realtime Play cleanly");
    sim.stop();
    sim.clear();

    // 2. machine-tending: cross-machine sub-assembly + prismatic Y-axis #j_tending_drawer (0..200mm) + MuJoCo Play.
    final tendingSession = ProjectDocumentSession(false);
    defer tendingSession.dispose();
    check(tendingSession.openProject(TestPaths.of("machines/machine-tending/materia.project.hxon")),
      "open machines/machine-tending");
    final tendingAxes = MachineControlModel.axes(EditorMachineDocument.of(tendingSession));
    check(tendingAxes.length == 1 && tendingAxes[0].id == "j_tending_drawer",
      'machine-tending exposes j_tending_drawer axis (got ${[for (a in tendingAxes) a.id].join(", ")})');
    final drawerBefore = tendingSession.scene.object(BlueprintScene.objectId("tending_drawer"))
      ?? throw Exception("Missing blueprint:tending_drawer");
    final dy0 = drawerBefore.y;
    check(MachineControlModel.set(EditorMachineDocument.of(tendingSession), "j_tending_drawer", 100.0, true),
      "drive j_tending_drawer to 100mm");
    final drawerMoved = tendingSession.scene.object(BlueprintScene.objectId("tending_drawer"))
      ?? throw Exception("Missing blueprint:tending_drawer after drive");
    near(drawerMoved.y, dy0 + 0.100, "tending_drawer moved +0.100m along Y", 1e-4);

    final tendingWorld = RobotWorld();
    defer tendingWorld.close();
    final tendingSim = ApplicationSimulation(tendingWorld, ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer tendingSim.dispose();
    check(tendingSim.rebuild(SensorConfiguration.of(tendingSession), tendingSession.scene,
      Present.of(tendingSession.extensions.get(SimulationHostServices.PROJECT))),
      'machine-tending MuJoCo rebuild failed: ${tendingSim.error}');
    for (_ in 0...5) tendingSim.step();
    tendingSim.clear();

    // 3. xyz-stage: 0-DOF fixed-mate ADR-006 assembly enters & steps MuJoCo Play cleanly.
    final xyzSession = ProjectDocumentSession(false);
    defer xyzSession.dispose();
    check(xyzSession.openProject(TestPaths.of("machines/xyz-stage/materia.project.hxon")),
      "open machines/xyz-stage");
    final xyzWorld = RobotWorld();
    defer xyzWorld.close();
    final xyzSim = ApplicationSimulation(xyzWorld, ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer xyzSim.dispose();
    check(xyzSim.rebuild(SensorConfiguration.of(xyzSession), xyzSession.scene,
      Present.of(xyzSession.extensions.get(SimulationHostServices.PROJECT))),
      'xyz-stage MuJoCo rebuild failed: ${xyzSim.error}');
    for (_ in 0...5) xyzSim.step();
    xyzSim.clear();
  }

  static function adr006RevoluteAndCompiledBoundsPlaySimulation():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    Files.writeText(Path.of(partsDir).join("pivot-lug.part.hxon").toString(), lugPartSource()).unwrap();

    final source =
      'assembly "Revolute & Continuous Lug Cell" #rev_cell {
  length_unit = "mm"
  use "lug" { component = "parts/pivot-lug" version = "1.0.0" }

  component "Base Lug" #lug_base {
    of = "lug"
    x = 0mm
    y = 0mm
    z = 0mm
    set "thickness" { value = 12mm }
    set "reach" { value = 60mm }
  }

  component "Rotating Arm Lug" #lug_arm {
    of = "lug"
    set "thickness" { value = 16mm }
    set "reach" { value = 80mm }
  }

  component "Spinner Lug" #lug_spinner {
    of = "lug"
    set "thickness" { value = 10mm }
    set "reach" { value = 40mm }
  }

  mate "Pivot Revolute" #j_pivot {
    from = "lug_base.top_face"
    to = "lug_arm.base"
    kind = "revolute"
    align = "face_to_face"
    axis = "z"
    min = -90deg
    max = 90deg
    value = 30deg
    home = 0deg
  }

  mate "Tip Continuous Spin" #j_spin {
    from = "lug_arm.top_face"
    to = "lug_spinner.base"
    kind = "continuous"
    align = "face_to_face"
    axis = "z"
    value = 15deg
    home = 0deg
  }
}
';
    final assemblyPath = Path.of(dir).join("revolute-cell.assembly.hxon").toString();
    Files.writeText(assemblyPath, source).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(assemblyPath);

    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Expected blueprintAssembly for revolute ADR-006 assembly");
    final simModel = BlueprintAssemblyController.simModelOf(session)
      ?? throw Exception("Expected blueprintSimModel compiled via AssemblyArticulationCompiler");

    // 1. Verify OCCT-measured CAD bounding boxes flowed into AssemblyArticulationCompiler proxy boxes!
    for (occId in ["lug_base", "lug_arm", "lug_spinner"]) {
      final compiled = bp.compiled(occId) ?? throw Exception('Missing OCCT compiled blueprint for $occId');
      final occtBounds = compiled.part.shape.bounds();
      final lo = occtBounds.get_min();
      final hi = occtBounds.get_max();
      final bodySpec = simModel.body(occId) ?? throw Exception('Missing simModel body for $occId');
      final proxy = bodySpec.proxyBox ?? throw Exception('Missing proxyBox for $occId');
      near(proxy.halfX, (hi.get_x() - lo.get_x()) * 0.5 * 0.001, '$occId proxy halfX matches OCCT', 1e-5);
      near(proxy.halfY, (hi.get_y() - lo.get_y()) * 0.5 * 0.001, '$occId proxy halfY matches OCCT', 1e-5);
      near(proxy.halfZ, (hi.get_z() - lo.get_z()) * 0.5 * 0.001, '$occId proxy halfZ matches OCCT', 1e-5);
      near(proxy.centerX, (lo.get_x() + hi.get_x()) * 0.5 * 0.001, '$occId proxy centerX matches OCCT', 1e-5);
      near(proxy.centerY, (lo.get_y() + hi.get_y()) * 0.5 * 0.001, '$occId proxy centerY matches OCCT', 1e-5);
      near(proxy.centerZ, (lo.get_z() + hi.get_z()) * 0.5 * 0.001, '$occId proxy centerZ matches OCCT', 1e-5);
    }

    // 2. Verify revolute & continuous joint specs in AssemblySimModel and MachineControlModel.
    final jPivot = simModel.joint("j_pivot") ?? throw Exception("Missing j_pivot in blueprintSimModel");
    check(jPivot.kind == AssemblyJointKind.Revolute && jPivot.limited, "j_pivot is limited Revolute");
    near(jPivot.lowerLimitAngle()?.toDeg() ?? 0.0, -90.0, "j_pivot min -90deg", 1e-6);
    near(jPivot.upperLimitAngle()?.toDeg() ?? 0.0, 90.0, "j_pivot max 90deg", 1e-6);
    near(jPivot.initialAngle()?.toDeg() ?? 0.0, 30.0, "j_pivot initial 30deg", 1e-6);

    final jSpin = simModel.joint("j_spin") ?? throw Exception("Missing j_spin in blueprintSimModel");
    check(jSpin.kind == AssemblyJointKind.Continuous && !jSpin.limited, "j_spin is unlimited Continuous");
    near(jSpin.initialAngle()?.toDeg() ?? 0.0, 15.0, "j_spin initial 15deg", 1e-6);

    final axes = MachineControlModel.axes(EditorMachineDocument.of(session));
    check(axes.length == 2, 'expected 2 rotary axes, got ${axes.length}');
    final pivotAxis = axes.find(a -> a.id == "j_pivot") ?? throw Exception("Missing j_pivot axis");
    final spinAxis = axes.find(a -> a.id == "j_spin") ?? throw Exception("Missing j_spin axis");
    check(pivotAxis.unit == "deg" && spinAxis.unit == "deg", "rotary axes expose degrees");
    near(pivotAxis.value, 30.0, "j_pivot starts at 30deg", 1e-4);
    near(pivotAxis.minimum ?? 0.0, -90.0, "j_pivot axis min -90deg", 1e-4);
    near(pivotAxis.maximum ?? 0.0, 90.0, "j_pivot axis max 90deg", 1e-4);
    near(spinAxis.value, 15.0, "j_spin starts at 15deg", 1e-4);
    check(spinAxis.minimum == null && spinAxis.maximum == null, "j_spin continuous axis is unbounded");

    // 3. Drive revolute joint to 60deg -> live 3D scene rotates +30deg around Z, undo/redo restores!
    final armBefore = session.scene.object(BlueprintScene.objectId("lug_arm"))
      ?? throw Exception("Missing blueprint:lug_arm");
    final ax0 = armBefore.x;
    final ay0 = armBefore.y;
    final rot0 = armBefore.rotation ?? [0.0, 0.0, 0.0, 1.0];

    check(MachineControlModel.set(EditorMachineDocument.of(session), "j_pivot", 60.0, true), "drive j_pivot to 60deg");
    final armAfter = session.scene.object(BlueprintScene.objectId("lug_arm"))
      ?? throw Exception("Missing blueprint:lug_arm after drive");
    final rot1 = armAfter.rotation ?? [0.0, 0.0, 0.0, 1.0];
    final qDot = Math.min(1.0,
      Math.abs(rot0[0] * rot1[0] + rot0[1] * rot1[1] + rot0[2] * rot1[2] + rot0[3] * rot1[3]));
    final rotDeltaDeg = 2.0 * Math.acos(qDot) * 180.0 / Math.PI;
    near(rotDeltaDeg, 30.0, "j_pivot rotated lug_arm by +30deg (30deg->60deg)", 0.05);
    final movedDist = Math.sqrt((armAfter.x - ax0) * (armAfter.x - ax0) + (armAfter.y - ay0) * (armAfter.y - ay0));
    check(movedDist > 0.002, 'rotating j_pivot 30deg->60deg displaced lug_arm (dist=${movedDist}m)');
    final ax60 = armAfter.x;
    final ay60 = armAfter.y;
    final az60 = armAfter.z;

    check(session.canUndo() && session.undo(), "undo j_pivot drive");
    final armUndone = session.scene.object(BlueprintScene.objectId("lug_arm"))
      ?? throw Exception("Missing blueprint:lug_arm after undo");
    near(armUndone.x, ax0, "undo restored lug_arm X", 1e-4);
    near(armUndone.y, ay0, "undo restored lug_arm Y", 1e-4);

    check(session.canRedo() && session.redo(), "redo j_pivot drive");
    final armRedone = session.scene.object(BlueprintScene.objectId("lug_arm"))
      ?? throw Exception("Missing blueprint:lug_arm after redo");
    near(armRedone.x, ax60, "redo restored lug_arm 60deg X", 1e-4);
    near(armRedone.y, ay60, "redo restored lug_arm 60deg Y", 1e-4);

    // 4. Enter MuJoCo Play via ApplicationSimulation and verify live poses hold cleanly!
    final world = RobotWorld();
    defer world.close();
    final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    defer sim.dispose();
    check(sim.rebuild(SensorConfiguration.of(session), session.scene,
      Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
      'revolute ADR-006 MuJoCo rebuild failed: ${sim.error}');
    check(sim.error == null, 'revolute ADR-006 MuJoCo error: ${sim.error}');
    for (_ in 0...10) sim.step();
    final snap = sim.capturePresentationSnapshot();
    final baseVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("lug_base"));
    final armVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("lug_arm"));
    final spinVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("lug_spinner"));
    check(baseVis != null && armVis != null && spinVis != null,
      "MuJoCo snapshot publishes live poses for lug_base, lug_arm, and lug_spinner");
    if (armVis != null) {
      check(Math.isFinite(armVis.position[0]) && Math.isFinite(armVis.position[1])
        && Math.isFinite(armVis.position[2]), "lug_arm MuJoCo pose is finite");
      near(armVis.position[0], ax60, "lug_arm holds 60deg X in MuJoCo", 0.01);
      near(armVis.position[1], ay60, "lug_arm holds 60deg Y in MuJoCo", 0.01);
      near(armVis.position[2], az60, "lug_arm holds 60deg Z in MuJoCo", 0.01);
    }
    sim.start();
    check(sim.isActive(), "revolute ADR-006 assembly enters realtime Play cleanly");
    sim.stop();
    sim.clear();
  }

  static function waitForWatcherEvent(watcher:HxonFileWatcher, wakeSignal:std.thread.Semaphore,
      timeoutSeconds:Float = 2.0):materia.project.scene.HxonFileWatcher.PendingHxonChanges {
    final deadline = std.time.Clock.unixTime() + timeoutSeconds;
    while (true) {
      final pending = watcher.takePending();
      if (pending.paths.length > 0 || pending.rescan) return pending;
      final remaining = deadline - std.time.Clock.unixTime();
      if (remaining <= 0.0) return pending;
      _ = wakeSignal.tryAcquire(remaining);
    }
  }

  static function externalHxonFileWatcherHotReload():Void {
    scoped var temp = TempDir.create().unwrap();
    final dir = Files.canonical(temp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();
    final partPath = Path.of(partsDir).join("pivot-lug.part.hxon").toString();
    Files.writeText(partPath, lugPartSource()).unwrap();

    final assemblyPath = Path.of(dir).join("hot-reload.assembly.hxon").toString();
    final initialAssembly = 'assembly "Hot Reload Cell" #hr_cell {\n'
      + '  length_unit = "mm"\n'
      + '  use "lug" { component = "parts/pivot-lug" version = "1.0.0" }\n'
      + '  component "Pivot Lug" #lug {\n'
      + '    of = "lug"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '  }\n'
      + '}\n';
    Files.writeText(assemblyPath, initialAssembly).unwrap();

    final session = ProjectDocumentSession(false);
    defer session.dispose();
    session.open(assemblyPath);
    final bp = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Expected blueprintAssembly");
    final lugInitial = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing initial lug");
    near(lugInitial.depth, 0.012, "initial lug depth is 12mm", 0.0005);

    var wakeCount = 0;
    final wakeSignal = std.thread.Semaphore(0);
    final watcher = HxonFileWatcher(() -> {
      wakeCount++;
      wakeSignal.release();
    });
    defer watcher.dispose();
    final dirs = session.watchedHxonDirectories();
    check(dirs.length == 1, "watchedHxonDirectories returns assembly directory");
    check(watcher.watch(dirs), "HxonFileWatcher started native OS watch");

    // 1. External edit to sibling `.part.hxon` hot-reloads live 3D scene while preserving undo history!
    check(bp.setPose("lug", 40.0, 0.0, 0.0).unwrap(), "local pose edit before external part change");
    check(bp.canUndo, "session has local undo entry");
    final updatedPart = lugPartSource().replace("value = 12mm", "value = 26mm");
    Files.writeText(partPath, updatedPart).unwrap();
    final partEvent = waitForWatcherEvent(watcher, wakeSignal);
    check(partEvent.paths.length > 0 || partEvent.rescan, "OS watcher observed external .part.hxon edit");
    check(wakeCount > 0, "OS watcher fired wake callback");
    check(session.applyExternalHxonChanges(partEvent.paths, partEvent.rescan),
      "applyExternalHxonChanges hot-reloaded updated .part.hxon");
    final lugAfterPart = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after external part reload");
    near(lugAfterPart.depth, 0.026, "live 3D scene updated to 26mm from external .part.hxon edit", 0.0005);
    check(bp.canUndo, "undo history preserved across sibling .part.hxon hot-reload");

    // 2. Self-triggered save is suppressed cleanly (no spurious reload or external notice).
    session.save();
    check(!session.isDirty(), "session clean after save");
    final selfEvent = waitForWatcherEvent(watcher, wakeSignal, 0.25);
    if (selfEvent.paths.length > 0 || selfEvent.rescan) {
      check(!session.applyExternalHxonChanges(selfEvent.paths, selfEvent.rescan),
        "self-triggered save suppressed by content comparison");
    }
    check(session.externalChangeNotice == null, "no externalChangeNotice after own save");

    // 3. External edit to root `.assembly.hxon` while clean auto-reloads in-place!
    final externalClean = initialAssembly.replace("x = 0mm", "x = 180mm");
    Files.writeText(assemblyPath, externalClean).unwrap();
    final rootCleanEvent = waitForWatcherEvent(watcher, wakeSignal);
    check(rootCleanEvent.paths.length > 0 || rootCleanEvent.rescan,
      "OS watcher observed external root .assembly.hxon edit");
    check(session.applyExternalHxonChanges(rootCleanEvent.paths, rootCleanEvent.rescan),
      "clean buffer auto-reloaded external root .assembly.hxon edit");
    final lugAfterRoot = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after root auto-reload");
    check(lugAfterRoot.x > 0.14 && lugAfterRoot.x < 0.22,
      'clean auto-reload shifted lug X (${lugAfterRoot.x}m) to reflect x=180mm');
    check(!session.isDirty() && session.externalChangeNotice == null,
      "clean auto-reload keeps session clean with no warning banner");

    // 4. External edit to root `.assembly.hxon` while dirty preserves local edits and raises notice!
    check(bp.setInput("lug", "thickness", Units.lengthMm(34.0)).unwrap(), "make unsaved local edit");
    check(session.isDirty(), "session dirty before external conflict");
    final externalConflict = initialAssembly.replace("x = 0mm", "x = 240mm");
    Files.writeText(assemblyPath, externalConflict).unwrap();
    final rootDirtyEvent = waitForWatcherEvent(watcher, wakeSignal);
    check(rootDirtyEvent.paths.length > 0 || rootDirtyEvent.rescan,
      "OS watcher observed external edit during dirty state");
    check(session.applyExternalHxonChanges(rootDirtyEvent.paths, rootDirtyEvent.rescan),
      "dirty conflict published externalChangeNotice");
    check(session.externalChangeNotice != null, "externalChangeNotice set when dirty buffer conflicts");
    final lugPreserved = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after dirty conflict");
    near(lugPreserved.depth, 0.034, "unsaved 34mm local edit preserved without clobbering", 0.0005);

    // 5. Explicit reloadFromDisk() loads the external version and clears the notice.
    check(session.reloadFromDisk(), "explicit reloadFromDisk() succeeded");
    check(session.externalChangeNotice == null && !session.isDirty(),
      "reloadFromDisk() cleared notice and dirty state");
    final lugReloaded = session.scene.object(BlueprintScene.objectId("lug"))
      ?? throw Exception("Missing lug after reloadFromDisk");
    near(lugReloaded.depth, 0.026, "reloadFromDisk() restored disk lug geometry (26mm)", 0.0005);
    check(lugReloaded.x > 0.20, 'reloadFromDisk() applied external x=240mm (${lugReloaded.x}m)');

    watcher.dispose();
    check(!watcher.isWatching(), "watcher stopped cleanly on dispose");
  }

  static function liveKinematicJointSlidersAndCommitOnRealMachines():Void {
    // 1. Real machines/picking-station: prismatic tote shuttle #j_tote_shuttle (0..250mm, home=0mm).
    final pickSession = ProjectDocumentSession(false);
    defer pickSession.dispose();
    check(pickSession.openProject(TestPaths.of("machines/picking-station/materia.project.hxon")),
      "open machines/picking-station");
    final pickBp = pickSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Missing picking-station blueprintAssembly");

    final joints = pickBp.kinematicJoints();
    check(joints.length == 1 && joints[0].key == "j_tote_shuttle", "picking-station exposes j_tote_shuttle");
    check(joints[0].kind == "prismatic" && joints[0].unit == "mm" && joints[0].min == 0.0 && joints[0].max == 250.0
      && joints[0].home == 0.0 && joints[0].value == 0.0 && joints[0].previewValue == 0.0
      && !joints[0].isPreviewDirty, "initial j_tote_shuttle state matches authored file");

    final toteRestPose = pickBp.occurrence("tote_shuttle")?.pose ?? throw Exception("Missing tote_shuttle pose");
    final toteRestScene = pickSession.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing tote_shuttle scene object");
    final restPoseX = toteRestPose.ox;
    final restSceneX = toteRestScene.x;

    // Live preview scrub -> updates pose + 3D viewport scene WITHOUT dirtying .assembly.hxon!
    final pickCache = BlueprintAssemblyController.geometryCacheOf(pickSession)
      ?? throw Exception("Missing blueprintGeometryCache on picking-station");
    final pickOcctBeforeDrag = pickCache.occtTessellations;
    final pickArticBeforeDrag = pickCache.articulationCompiles;
    near(pickBp.setJointPreview("j_tote_shuttle", 150.0).unwrap(), 150.0, "scrubbed j_tote_shuttle to 150mm", 1e-6);
    check(pickCache.occtTessellations == pickOcctBeforeDrag
      && pickCache.articulationCompiles == pickArticBeforeDrag
      && pickCache.poseOnlySyncs == 1,
      'setJointPreview used pose-only transform sync with 0 OCCT tessellations and 0 articulation compiles '
      + '(occt ${pickOcctBeforeDrag}->${pickCache.occtTessellations}, '
      + 'artic ${pickArticBeforeDrag}->${pickCache.articulationCompiles}, '
      + 'poseSyncs=${pickCache.poseOnlySyncs})');
    check(!pickBp.isDirty && !pickSession.isDirty(), "live joint preview does NOT dirty .assembly.hxon");
    check(pickBp.undoCount == 0 && pickBp.hasDirtyJointPreview(), "preview is dirty without adding undo step");
    near((pickBp.occurrence("tote_shuttle")?.pose?.ox ?? 0.0) - restPoseX, 150.0,
      "evaluated tote_shuttle shifted +150mm", 1e-4);
    final toteScrubbed = pickSession.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing scrubbed tote_shuttle");
    near(toteScrubbed.x - restSceneX, 0.150, "live 3D scene tote_shuttle shifted +0.150m", 1e-4);

    // Clamping to [min, max] = [0, 250].
    near(pickBp.setJointPreview("j_tote_shuttle", 999.0).unwrap(), 250.0, "clamped above max to 250mm", 1e-6);
    near(pickBp.setJointPreview("j_tote_shuttle", -40.0).unwrap(), 0.0, "clamped below min to 0mm", 1e-6);

    // Panel renders Joints section automatically with formatted value, Home, Home All, Apply to File.
    _ = pickBp.setJointPreview("j_tote_shuttle", 180.0).unwrap();
    final overviewLabels = renderOverviewLabels(pickBp);
    check(hasText(overviewLabels, "Joints") && hasText(overviewLabels, "1 DOF"), "panel renders Joints section");
    check(hasText(overviewLabels, "180 mm"), "panel renders live 180 mm preview value");
    check(hasText(overviewLabels, "Home All") && hasText(overviewLabels, "Apply to File"),
      "panel renders Home All and Apply to File buttons");

    // Reset to home returns to 0mm without dirtying file.
    check(pickBp.resetJointsToHome().unwrap(), "resetJointsToHome succeeded");
    check(!pickBp.hasDirtyJointPreview() && !pickBp.isDirty, "home reset cleared preview dirty state");
    near((pickBp.occurrence("tote_shuttle")?.pose?.ox ?? 0.0), restPoseX, "home restored rest pose X", 1e-4);

    // Commit ("Apply to File") persists value = 125mm as ONE undoable edit!
    _ = pickBp.setJointPreview("j_tote_shuttle", 125.0).unwrap();
    check(pickBp.commitJointValues().unwrap(), "commitJointValues persisted 125mm");
    check(pickBp.isDirty && pickBp.undoCount == 1 && !pickBp.hasDirtyJointPreview(),
      "commitJointValues dirtied buffer with 1 undo step and cleared preview delta");
    check(pickBp.source.contains("value = 125mm"), "committed source contains value = 125mm");
    near((pickBp.occurrence("tote_shuttle")?.pose?.ox ?? 0.0) - restPoseX, 125.0,
      "committed pose stays at +125mm", 1e-4);

    // Undo / redo cleanly reverts and re-applies committed joint coordinate!
    check(pickBp.undo().unwrap(), "undo commitJointValues");
    near((pickBp.occurrence("tote_shuttle")?.pose?.ox ?? 0.0), restPoseX, "undo restored 0mm rest pose", 1e-4);
    check(pickBp.redo().unwrap(), "redo commitJointValues");
    near((pickBp.occurrence("tote_shuttle")?.pose?.ox ?? 0.0) - restPoseX, 125.0, "redo restored 125mm pose", 1e-4);

    // 2. Real machines/machine-tending: prismatic #j_tending_drawer with non-zero authored home = 100mm!
    final tendSession = ProjectDocumentSession(false);
    defer tendSession.dispose();
    check(tendSession.openProject(TestPaths.of("machines/machine-tending/materia.project.hxon")),
      "open machines/machine-tending");
    final tendBp = tendSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Missing machine-tending blueprintAssembly");
    final tendJoints = tendBp.kinematicJoints();
    check(tendJoints.length == 1 && tendJoints[0].key == "j_tending_drawer" && tendJoints[0].home == 100.0,
      "machine-tending exposes j_tending_drawer with home=100mm");

    final drawerRestY = (tendSession.scene.object(BlueprintScene.objectId("tending_drawer"))
      ?? throw Exception("Missing tending_drawer")).y;
    check(tendBp.resetJointsToHome().unwrap(), "resetJointsToHome drove drawer to home=100mm");
    check(!tendBp.isDirty && tendBp.hasDirtyJointPreview(),
      "driving to non-zero home=100mm keeps file clean while marking preview delta");
    final drawerHomeY = (tendSession.scene.object(BlueprintScene.objectId("tending_drawer"))
      ?? throw Exception("Missing tending_drawer after home")).y;
    near(drawerHomeY - drawerRestY, 0.100, "live 3D scene tending_drawer moved +0.100m to home=100mm", 1e-4);
  }

  static function makeBoxComponent(id:String, label:String, w:Float, d:Float, h:Float,
      bottomOutwardMinusZ:Bool = false):materia.component.ComponentDescriptor {
    final topPose = BlueprintPose.translate(0.0, 0.0, h);
    final bottomPose = bottomOutwardMinusZ
      ? BlueprintPose.fromEulerDeg(0.0, 0.0, 0.0, 0.0, 180.0, 0.0)
      : BlueprintPose.identity();
    return materia.component.ComponentDescriptor({id: id, label: label, version: "1.0.0", sourceKind: Code}, [], [],
      (inputs, host) -> {
        _ = inputs;
        _ = host;
        final fields = Map<String, Value>();
        fields.set("width", Number(w, "length"));
        fields.set("depth", Number(d, "length"));
        fields.set("height", Number(h, "length"));
        Ok(Blueprint(id, "1.0.0",
          Blueprint.featuresBody([materia.component.Blueprint.BlueprintFeature("b", "block", fields)]), [
            BlueprintPort.datum("bottom", "machinekit.mount", bottomPose),
            BlueprintPort.datum("top", "machinekit.mount", topPose),
            BlueprintPort.datum("power_in", "electrical.power", BlueprintPose.translate(w * 0.5, 0.0, h * 0.5))
          ], [], []));
      });
  }

  static function jointGizmo3dPrismaticAndRevoluteDrag():Void {
    // Part A: Prismatic joint on real machines/picking-station (#j_tote_shuttle, X axis, 0..250mm).
    final pickSession = ProjectDocumentSession(false);
    defer pickSession.dispose();
    check(pickSession.openProject(TestPaths.of("machines/picking-station/materia.project.hxon")),
      "open machines/picking-station for 3D gizmo test");
    final pickBp = pickSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Missing picking-station blueprintAssembly");
    final pickGizmo = pickBp.jointGizmo;

    final handles = pickGizmo.gizmoHandles();
    check(handles.length == 1 && handles[0].jointKey == "j_tote_shuttle",
      "picking-station exposes 1 prismatic gizmo handle");
    final shuttleHandle = handles[0];
    check(shuttleHandle.kind == "prismatic" && shuttleHandle.min == 0.0 && shuttleHandle.max == 250.0,
      "prismatic handle metadata matches j_tote_shuttle");
    near(shuttleHandle.axis[0], 1.0, "j_tote_shuttle axis is +X", 1e-4);

    final pivot = shuttleHandle.pivot;
    final toteRestSceneX = (pickSession.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing tote_shuttle scene object")).x;

    // Ray-pick the handle from Y = pivot.y - 1.0m looking along +Y directly through pivot!
    final startOrigin = [pivot[0], pivot[1] - 1.0, pivot[2]];
    final lookDir = [0.0, 1.0, 0.0];
    final picked = pickGizmo.pickJointHandle(startOrigin, lookDir, 0.05);
    check(picked != null && picked.jointKey == "j_tote_shuttle", "ray-picked prismatic handle j_tote_shuttle");

    // Drag along +X by +0.120m (120mm) using an angled pointer ray aimed at (pivot.x + 0.120, pivot.y, pivot.z)!
    _ = pickGizmo.beginDrag("j_tote_shuttle", startOrigin, lookDir).unwrap();
    check(pickGizmo.isDragging() && pickGizmo.activeJointKey() == "j_tote_shuttle", "prismatic drag active");
    final dragged120 = pickGizmo.updateDrag(startOrigin, [0.120, 1.0, 0.0]).unwrap();
    near(dragged120, 120.0, "angled ray drag projects to exact +120.0mm along axis", 1e-3);
    check(!pickBp.isDirty && !pickSession.isDirty(),
      "3D prismatic gizmo drag keeps .assembly.hxon clean");
    final toteDraggedX = (pickSession.scene.object(BlueprintScene.objectId("tote_shuttle"))
      ?? throw Exception("Missing dragged tote_shuttle")).x;
    near(toteDraggedX - toteRestSceneX, 0.120, "3D scene tote_shuttle moved +0.120m live", 1e-4);

    // Drag past max limit (+0.400m) -> clamped to 250mm; drag below min (-0.100m) -> clamped to 0mm!
    near(pickGizmo.updateDrag(startOrigin, [0.400, 1.0, 0.0]).unwrap(), 250.0, "prismatic drag clamped to max 250mm",
      1e-3);
    near(pickGizmo.updateDrag(startOrigin, [-0.100, 1.0, 0.0]).unwrap(), 0.0, "prismatic drag clamped to min 0mm",
      1e-3);

    // Drag to +180mm and endDrag() -> preview stays at 180mm and file stays clean until commitJointValues()!
    near(pickGizmo.updateDrag(startOrigin, [0.180, 1.0, 0.0]).unwrap(), 180.0, "prismatic drag set to 180mm", 1e-3);
    pickGizmo.endDrag();
    check(!pickGizmo.isDragging() && !pickBp.isDirty && pickBp.hasDirtyJointPreview(),
      "endDrag preserves live preview without dirtying file");
    check(pickBp.commitJointValues().unwrap(), "commitJointValues writes 180mm");
    check(pickBp.isDirty && pickBp.source.contains("value = 180mm"), "committed 180mm persisted to HXON");

    // Part B: Revolute joint 3D gizmo drag around +Z axis (min = -90deg, max = 90deg).
    final revRegistry = ComponentRegistry(CadPartFormatProvider());
    revRegistry.register(makeBoxComponent("test.rev_base", "Rev Base", 100.0, 100.0, 50.0, false)).unwrap();
    revRegistry.register(makeBoxComponent("test.rev_arm", "Rev Arm", 160.0, 40.0, 20.0, false)).unwrap();
    final revSource = 'assembly "Revolute Gizmo Test" #rev_test {\n'
      + '  length_unit = "mm"\n'
      + '  use "base" { component = "test.rev_base" version = "1.0.0" }\n'
      + '  use "arm" { component = "test.rev_arm" version = "1.0.0" }\n'
      + '  component "Base" #r_base { of = "base" x = 0mm y = 0mm z = 0mm }\n'
      + '  component "Arm" #r_arm { of = "arm" }\n'
      + '  mate "Turret Yaw" #j_yaw {\n'
      + '    from = "r_base.top"\n'
      + '    to = "r_arm.bottom"\n'
      + '    kind = "revolute"\n'
      + '    axis = "z"\n'
      + '    min = -90deg\n'
      + '    max = 90deg\n'
      + '    value = 0deg\n'
      + '    home = 0deg\n'
      + '  }\n'
      + '}\n';

    final revBp = BlueprintAssemblySession();
    defer revBp.dispose();
    revBp.open(revSource, revRegistry).unwrap();
    final revGizmo = revBp.jointGizmo;

    final revHandles = revGizmo.gizmoHandles();
    check(revHandles.length == 1 && revHandles[0].jointKey == "j_yaw" && revHandles[0].kind == "revolute",
      "revolute gizmo exposes j_yaw handle");
    final yawHandle = revHandles[0];
    near(yawHandle.pivot[2], 0.050, "j_yaw pivot at Z=0.050m", 1e-5);
    near(yawHandle.axis[2], 1.0, "j_yaw axis is +Z", 1e-5);

    // Ray-pick on the revolute ring (radius 0.06m) from above looking down -Z!
    final r = yawHandle.ringRadiusM;
    final p0 = [
      yawHandle.pivot[0] + yawHandle.tangentU[0] * r,
      yawHandle.pivot[1] + yawHandle.tangentU[1] * r,
      yawHandle.pivot[2] + 0.50
    ];
    final downDir = [0.0, 0.0, -1.0];
    final pickedYaw = revGizmo.pickJointHandle(p0, downDir, 0.03);
    check(pickedYaw != null && pickedYaw.jointKey == "j_yaw", "ray-picked revolute handle ring");

    // Begin drag at 0deg along tangentU, then sweep ray +45deg around +Z (cos45*U + sin45*V)!
    _ = revGizmo.beginDrag("j_yaw", p0, downDir).unwrap();
    final c45 = Math.cos(Math.PI / 4.0) * r;
    final s45 = Math.sin(Math.PI / 4.0) * r;
    final p45 = [
      yawHandle.pivot[0] + yawHandle.tangentU[0] * c45 + yawHandle.tangentV[0] * s45,
      yawHandle.pivot[1] + yawHandle.tangentU[1] * c45 + yawHandle.tangentV[1] * s45,
      yawHandle.pivot[2] + 0.50
    ];
    final angle45 = revGizmo.updateDrag(p45, downDir).unwrap();
    near(angle45, 45.0, "revolute 3D drag rotated exact +45.0deg", 1e-3);
    check(!revBp.isDirty, "revolute drag keeps .assembly.hxon clean");
    final armPose45 = revBp.occurrence("r_arm")?.pose ?? throw Exception("Missing r_arm pose");
    near(armPose45.xx, Math.cos(Math.PI / 4.0), "r_arm rotated by 45deg (cos)", 1e-4);
    near(armPose45.xy, Math.sin(Math.PI / 4.0), "r_arm rotated by 45deg (sin)", 1e-4);

    // Sweep further to +120deg -> clamped to max +90deg!
    final c120 = Math.cos(2.0 * Math.PI / 3.0) * r;
    final s120 = Math.sin(2.0 * Math.PI / 3.0) * r;
    final p120 = [
      yawHandle.pivot[0] + yawHandle.tangentU[0] * c120 + yawHandle.tangentV[0] * s120,
      yawHandle.pivot[1] + yawHandle.tangentU[1] * c120 + yawHandle.tangentV[1] * s120,
      yawHandle.pivot[2] + 0.50
    ];
    near(revGizmo.updateDrag(p120, downDir).unwrap(), 90.0, "revolute drag clamped to max +90deg", 1e-3);

    // Cancel drag restores 0deg cleanly!
    near(revGizmo.cancelDrag().unwrap(), 0.0, "cancelDrag restored pre-drag 0deg", 1e-3);
    check(!revGizmo.isDragging() && !revBp.hasDirtyJointPreview(), "cancelDrag cleared preview delta");
  }

  static function liveIntegrityClashAndFloatingMateHighlights():Void {
    scoped var tmp = TempDir.create("materia-g3-integrity-overlay-").unwrap();
    final asmPath = Path.of(tmp.path).join("clash_gap.assembly.hxon").toString();

    // Assembly with:
    // - #a and #b intentionally overlapping by 50x100x80 = 400,000 mm3 (Severe clash -> RED)
    // - #c fixed-mated to a.top (Z=80mm) but manually posed floating at Z=130mm (50mm gap -> AMBER)
    final brokenSource = 'assembly "Clash & Gap Highlight Test" #cg_test {\n'
      + '  length_unit = "mm"\n'
      + '  use "worktable" { component = "machinekit:worktable" version = "1" }\n'
      + '  use "linear_stage" { component = "machinekit:linear-stage" version = "1" }\n'
      + '  component "Bench A" #bench_a {\n'
      + '    of = "worktable"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "kind" { value = "slotted" }\n'
      + '    set "widthMm" { value = 800mm }\n'
      + '    set "depthMm" { value = 600mm }\n'
      + '    set "heightMm" { value = 800mm }\n'
      + '  }\n'
      + '  component "Bench B Overlap" #bench_b {\n'
      + '    of = "worktable"\n'
      + '    x = 200mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "kind" { value = "slotted" }\n'
      + '    set "widthMm" { value = 800mm }\n'
      + '    set "depthMm" { value = 600mm }\n'
      + '    set "heightMm" { value = 800mm }\n'
      + '  }\n'
      + '  component "Floating Stage" #stage_c {\n'
      + '    of = "linear_stage"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 900mm\n'
      + '    set "travel" { value = 200mm }\n'
      + '  }\n'
      + '  mate "Stage on Bench A" #m_float {\n'
      + '    from = "bench_a.top_surface"\n'
      + '    to = "stage_c.base_mount"\n'
      + '    kind = "fixed"\n'
      + '  }\n'
      + '}\n';
    Files.writeText(asmPath, brokenSource).unwrap();

    final docSession = ProjectDocumentSession(false);
    defer docSession.dispose();
    docSession.open(asmPath);
    final bp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
      ?? throw Exception("Missing blueprintAssembly");
    final overlay = bp.integrityOverlay;
    final scene = docSession.scene;

    // 1. Run integrity check -> populates red clash highlights + amber floating-mate highlights on BlueprintScene!
    final failReport = bp.runIntegrityCheck().unwrap();
    check(!failReport.isOk(), "integrity check detects clash + floating mate");
    check(overlay.active && overlay.enabled, "integrityOverlay activated automatically");
    check(overlay.clashingOccurrenceIds.contains("bench_a") && overlay.clashingOccurrenceIds.contains("bench_b"),
      "overlay marked exact clashing occurrence IDs bench_a and bench_b");
    check(overlay.clashSeverity == ClashSeverity.Severe, "large overlap classified as Severe");
    check(overlay.floatingMateLinks.length == 1, "overlay captured 1 floating mate link");
    final link = overlay.floatingMateLinks[0];
    check(link.mateId == "m_float" && link.fromOccurrence == "bench_a" && link.toOccurrence == "stage_c",
      "floating mate link identifies m_float (bench_a -> stage_c)");
    near(link.fromPoint[2], 0.800, "floating mate fromPoint Z=0.800m", 1e-3);
    near(link.toPoint[2], 0.900, "floating mate toPoint Z=0.900m", 1e-3);
    near(link.gapMm, 100.0, "floating mate gap is ~100mm", 2.0);

    // Live EditorScene / BlueprintScene tint & outline state!
    check(scene.diagnosticHighlightOf(BlueprintScene.objectId("bench_a")) == "clash",
      "bench_a tinted red (clash) in BlueprintScene");
    check(scene.diagnosticHighlightOf(BlueprintScene.objectId("bench_b")) == "clash",
      "bench_b tinted red (clash) in BlueprintScene");
    check(scene.diagnosticHighlightOf(BlueprintScene.objectId("stage_c")) == "floating",
      "stage_c tinted amber (floating) in BlueprintScene");
    final outlined = scene.highlightedObjects ?? [];
    check(outlined.contains(BlueprintScene.objectId("bench_a"))
      && outlined.contains(BlueprintScene.objectId("bench_b"))
      && outlined.contains(BlueprintScene.objectId("stage_c")),
      "all 3 affected occurrences outlined in EditorScene");

    final pairs = overlay.toCollisionPairs();
    check(pairs.length >= 2, "toCollisionPairs emits clash + floating-mate pairs");
    var hasRedPair = false;
    var hasAmberPair = false;
    for (p in pairs) {
      if (p.colliding()) hasRedPair = true;
      else hasAmberPair = true;
    }
    check(hasRedPair && hasAmberPair, "toCollisionPairs includes both red colliding and amber floating pairs");

    // Inspector renders Clear Highlights toggle, Overlap row, and Floating mate row!
    final failLabels = renderOverviewLabels(bp);
    check(hasText(failLabels, "Clear Highlights"), "inspector shows Clear Highlights button when active");
    check(hasText(failLabels, "Overlap: bench_a / bench_b"), "inspector lists overlap pair");
    check(hasText(failLabels, "Floating mate: m_float"), "inspector lists floating mate gap");

    // 2. User clears highlights -> clears BlueprintScene tints & outlines cleanly!
    bp.clearIntegrityHighlights();
    check(!overlay.active && scene.diagnosticHighlights == null && scene.highlightedObjects == null,
      "clearIntegrityHighlights cleared all BlueprintScene tints and outlines");
    final clearedLabels = renderOverviewLabels(bp);
    check(hasText(clearedLabels, "Highlight Issues in 3D"), "inspector shows Highlight Issues in 3D after clear");

    // 3. Re-enabling highlights restores them from the cached report!
    bp.setIntegrityHighlightsEnabled(true);
    check(overlay.active && scene.diagnosticHighlightOf(BlueprintScene.objectId("bench_a")) == "clash",
      "re-enabling integrity highlights restored clash tint");

    // 4. Fix both issues: move bench_b clear of bench_a (X=1200mm) and clear stage_c pose so it snaps flush!
    check(bp.setPose("bench_b", 1200.0, 0.0, 0.0).unwrap(), "move bench_b clear of bench_a");
    check(bp.clearPose("stage_c").unwrap(), "clear stage_c manual pose to snap flush onto bench_a.top_surface");
    near(bp.occurrence("stage_c")?.pose?.oz ?? 0.0, 800.0, "stage_c snapped flush at Z=800mm", 1e-3);

    // Re-run integrity check -> passes with 0 overlaps, 0 floating mates, and 0 highlights!
    final passReport = bp.runIntegrityCheck().unwrap();
    check(passReport.isOk(), "fixed assembly passes integrity check");
    check(!overlay.active && overlay.clashingOccurrenceIds.length == 0 && overlay.floatingMateLinks.length == 0
      && overlay.clashSeverity == ClashSeverity.None,
      "passing integrity check cleared all overlay descriptors to 0");
    check(scene.diagnosticHighlights == null && scene.highlightedObjects == null,
      "passing integrity check cleared all BlueprintScene highlights");
  }

  static function manifoldLiveDragFastPreviewAndOcctPromotion():Void {
    final preOpenCounts = CadKit.resourceCountsGetChecked();
    scoped var tmp = TempDir.create("materia-i1-manifold-preview-").unwrap();
    final dir = Files.canonical(tmp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();

    final drilledPlateSource = 'part "Drilled Mount Plate" #dmp1 {\n'
      + '  length_unit = "mm"\n'
      + '  param "plate_w" #p1 { value = 120mm export = true min = 80 max = 240 description = "Plate width" }\n'
      + '  param "plate_d" #p2 { value = 80mm export = true min = 60 max = 180 description = "Plate depth" }\n'
      + '  block "Plate" #b1 { x = param.plate_w.value y = param.plate_d.value z = 10mm }\n'
      + '  hole "Center" #h0 { target = #b1 style = "plain" mode = "through-all" x = 0mm y = 0mm diameter = 16mm }\n'
      + '  hole "M1" #h1 { target = #h0 style = "plain" mode = "through-all" x = -30mm y = -20mm diameter = 6mm }\n'
      + '  hole "M2" #h2 { target = #h1 style = "plain" mode = "through-all" x = 30mm y = -20mm diameter = 6mm }\n'
      + '  hole "M3" #h3 { target = #h2 style = "plain" mode = "through-all" x = -30mm y = 20mm diameter = 6mm }\n'
      + '  hole "M4" #h4 { target = #h3 style = "plain" mode = "through-all" x = 30mm y = 20mm diameter = 6mm }\n'
      + '  port "bottom" #pt1 {\n'
      + '    kind = "cadkit.frame"\n'
      + '    anchor = "datum"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    axis = [0, 0, 1]\n'
      + '  }\n'
      + '}\n';
    Files.writeText(Path.of(partsDir).join("drilled-plate.part.hxon").toString(), drilledPlateSource).unwrap();

    final asmSource = 'assembly "Manifold Live Drag Cell" #i1_cell {\n'
      + '  length_unit = "mm"\n'
      + '  use "frame" { component = "${ExtrusionFrameBlueprint.ID}" version = "${ExtrusionFrameBlueprint.DEFAULT_VERSION}" }\n'
      + '  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }\n'
      + '  use "plate" { component = "parts/drilled-plate" version = "1.0.0" }\n'
      + '  component "Main Frame" #frm1 {\n'
      + '    of = "frame"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "width" { value = 800mm }\n'
      + '    set "depth" { value = 1000mm }\n'
      + '    set "height" { value = 750mm }\n'
      + '  }\n'
      + '  component "Drive Servo" #srv1 {\n'
      + '    of = "servo"\n'
      + '    x = 900mm\n'
      + '    y = 0mm\n'
      + '    z = 120mm\n'
      + '    set "power" { value = 400W }\n'
      + '  }\n'
      + '  component "Mount Plate" #plt1 {\n'
      + '    of = "plate"\n'
      + '    x = -900mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "plate_w" { value = 120mm }\n'
      + '    set "plate_d" { value = 80mm }\n'
      + '  }\n'
      + '}\n';
    final asmPath = Path.of(dir).join("manifold_drag.assembly.hxon").toString();
    Files.writeText(asmPath, asmSource).unwrap();

    {
      final docSession = ProjectDocumentSession(false);
      defer docSession.dispose();
      docSession.open(asmPath);
      final bp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Missing blueprintAssembly");
      final scene = docSession.scene;

      // Baseline after initial OCCT compile of all 3 occurrences (ExtrusionFrame + Servo + .part.hxon drilled plate).
      check(!bp.fastPreviewActive && bp.fastPreviewCompileCount == 0, "starts with exact OCCT (no fast preview)");
      check(bp.compileCount == 3, 'initial open compiled 3 distinct parts (got ${bp.compileCount})');
      final geomCache = BlueprintAssemblyController.geometryCacheOf(docSession)
        ?? throw Exception("Missing blueprintGeometryCache on ProjectDocumentSession");
      check(geomCache.occtTessellations == 3 && geomCache.previewBuilds == 0 && geomCache.articulationCompiles == 1,
        'initial open tessellated 3 OCCT parts with 1 articulation compile '
        + '(occt=${geomCache.occtTessellations}, preview=${geomCache.previewBuilds}, '
        + 'artic=${geomCache.articulationCompiles})');
      final baselineCounts = CadKit.resourceCountsGetChecked();
      final baselineCompileCount = bp.compileCount;
      final frameSceneId = BlueprintScene.objectId("frm1");
      final plateSceneId = BlueprintScene.objectId("plt1");
      final frameObj0 = scene.object(frameSceneId) ?? throw Exception("Missing frm1 in EditorScene");
      final plateObj0 = scene.object(plateSceneId) ?? throw Exception("Missing plt1 in EditorScene");
      // 4040 leveling feet have 44mm diameter (+2mm overhang per side => outer width = width + 4mm).
      near(frameObj0.width, 0.804, "initial frm1 outer width 0.804m", 1e-3);
      near(plateObj0.width, 0.120, "initial plt1 width 0.120m", 1e-3);

      // 1. Scrub ExtrusionFrameBlueprint.width through 4 intermediate values via Manifold fast preview.
      final dragWidths = [900.0, 1000.0, 1100.0, 1200.0];
      for (i in 0...dragWidths.length) {
        final w = dragWidths[i];
        check(bp.previewParameter("frm1", "width", Value.Number(w, "length")).unwrap(),
          'previewParameter frm1.width=$w succeeded');
        check(bp.fastPreviewActive, "fastPreviewActive is true during drag");
        check(bp.fastPreviewCompileCount == i + 1,
          'fastPreviewCompileCount incremented to ${i + 1} (got ${bp.fastPreviewCompileCount})');
        check(bp.compileCount == baselineCompileCount,
          'OCCT compileCount stayed unchanged at $baselineCompileCount during Manifold drag (got ${bp.compileCount})');
        final duringCounts = CadKit.resourceCountsGetChecked();
        check(duringCounts.get_shapeCount() == baselineCounts.get_shapeCount(),
          'ZERO new OCCT shapes allocated during Manifold drag step $i '
          + '(${baselineCounts.get_shapeCount()} -> ${duringCounts.get_shapeCount()})');
        check(duringCounts.get_meshCount() == baselineCounts.get_meshCount(),
          'ZERO leaked native mesh handles during Manifold drag step $i '
          + '(${baselineCounts.get_meshCount()} -> ${duringCounts.get_meshCount()})');
        final pm = bp.previewMesh("frm1") ?? throw Exception('Missing FastPreviewMesh for frm1 at step $i');
        check(pm.watertight && pm.triangleCount > 0, "Manifold FastPreviewMesh is watertight with triangles");
        check(bp.previewMesh("srv1") == null && bp.previewMesh("plt1") == null,
          "unchanged occurrences reused committed OCCT handles without Manifold re-preview");
        check(!bp.isDirty && bp.undoCount == 0, "live drag does NOT dirty .assembly.hxon or push undo steps");
        final frameObj = scene.object(frameSceneId) ?? throw Exception("Missing frm1 record after drag");
        near(frameObj.width, (w + 4.0) * 0.001, 'EditorScene frm1 outer width updated live to ${w + 4.0}mm', 2e-3);
        check(frameObj.meshSnapshot != null && (frameObj.meshSnapshot ?? "").contains(":preview:"),
          "EditorScene uses direct Manifold fast-preview mesh key during drag");
      }

      // Also scrub the lowerable .part.hxon drilled plate parameter -> still ZERO OCCT shapes or re-tessellations!
      check(geomCache.occtTessellations == 3 && geomCache.hits >= 8 && geomCache.articulationCompiles == 1,
        '4 drag ticks triggered 0 OCCT re-tessellations and 0 articulation compiles '
        + '(occt=${geomCache.occtTessellations}, hits=${geomCache.hits}, artic=${geomCache.articulationCompiles})');
      check(bp.previewParameter("plt1", "plate_w", Value.Number(180.0, "length")).unwrap(),
        "previewParameter plt1.plate_w=180mm succeeded");
      check(bp.fastPreviewCompileCount == 5,
        'drilled plate used Manifold fast preview (got ${bp.fastPreviewCompileCount})');
      check(bp.compileCount == baselineCompileCount, "drilled plate drag triggered 0 OCCT compiles");
      final duringPlateCounts = CadKit.resourceCountsGetChecked();
      check(duringPlateCounts.get_shapeCount() == baselineCounts.get_shapeCount(),
        "drilled plate Manifold drag allocated 0 OCCT shapes");
      final plateObjPreview = scene.object(plateSceneId) ?? throw Exception("Missing plt1 record");
      near(plateObjPreview.width, 0.180, "EditorScene plt1 width updated live to 180mm", 2e-3);

      // Inspector renders the "Fast Preview (Manifold)" badge while active.
      final previewLabels = renderPanelLabels(bp, "frm1");
      check(hasText(previewLabels, "Fast Preview (Manifold)"),
        "inspector shows Fast Preview (Manifold) badge while dragging");

      // 2. Cancel parameter preview -> reverts scene cleanly and frees all temporary preview state!
      bp.cancelParameterPreview();
      check(!bp.fastPreviewActive, "cancelParameterPreview cleared fastPreviewActive");
      check(bp.previewMesh("frm1") == null && bp.previewMesh("plt1") == null,
        "cancelParameterPreview cleared all previewMesh entries");
      check(!bp.isDirty && bp.undoCount == 0, "cancelParameterPreview left file clean with 0 undo steps");
      final revertedFrame = scene.object(frameSceneId) ?? throw Exception("Missing frm1 after cancel");
      final revertedPlate = scene.object(plateSceneId) ?? throw Exception("Missing plt1 after cancel");
      near(revertedFrame.width, 0.804, "cancelParameterPreview restored frm1 outer width to 804mm", 1e-3);
      near(revertedPlate.width, 0.120, "cancelParameterPreview restored plt1 width to 120mm", 1e-3);
      check(!(revertedFrame.meshSnapshot ?? "").contains(":preview:"),
        "cancelParameterPreview restored exact OCCT mesh snapshot");
      check(geomCache.occtTessellations == 3,
        'cancelParameterPreview restored original OCCT meshes from cache with 0 re-tessellations '
        + '(got ${geomCache.occtTessellations})');
      final afterCancelCounts = CadKit.resourceCountsGetChecked();
      check(afterCancelCounts.get_shapeCount() == baselineCounts.get_shapeCount()
        && afterCancelCounts.get_meshCount() == baselineCounts.get_meshCount()
        && afterCancelCounts.get_operationCount() == baselineCounts.get_operationCount(),
        "cancelParameterPreview leaked 0 native handles");

      // 3. Scrub again and call commitParameterPreview() -> promotes cleanly to exact OCCT B-Rep!
      check(bp.previewParameter("frm1", "width", Value.Number(1050.0, "length")).unwrap(),
        "second drag frm1.width=1050mm");
      check(bp.previewParameter("plt1", "plate_w", Value.Number(160.0, "length")).unwrap(),
        "second drag plt1.plate_w=160mm");
      check(bp.fastPreviewActive && !bp.isDirty && bp.undoCount == 0, "active before commit");
      check(bp.commitParameterPreview("Resize frame and plate").unwrap(),
        "commitParameterPreview promoted to OCCT");
      check(!bp.fastPreviewActive, "commitParameterPreview cleared fastPreviewActive");
      check(bp.previewMesh("frm1") == null && bp.previewMesh("plt1") == null,
        "commitParameterPreview disposed temporary preview meshes");
      check(bp.isDirty && bp.undoCount == 1, "commitParameterPreview marked dirty with 1 undo step");
      check(bp.compileCount == baselineCompileCount + 2,
        'commit compiled only the 2 modified parts in OCCT (got ${bp.compileCount})');
      check(geomCache.occtTessellations == 5 && geomCache.articulationCompiles == 3,
        'commit tessellated only the 2 modified OCCT parts and compiled articulation once on cancel + once on commit '
        + '(occt=${geomCache.occtTessellations}, artic=${geomCache.articulationCompiles})');
      final committedFrame = scene.object(frameSceneId) ?? throw Exception("Missing committed frm1");
      final committedPlate = scene.object(plateSceneId) ?? throw Exception("Missing committed plt1");
      near(committedFrame.width, 1.054, "committed frm1 outer width is 1054mm in EditorScene", 2e-3);
      near(committedPlate.width, 0.160, "committed plt1 width is 160mm in EditorScene", 2e-3);
      check(!(committedFrame.meshSnapshot ?? "").contains(":preview:"),
        "committed frm1 uses exact OCCT mesh snapshot");
      final committedLabels = renderPanelLabels(bp, "frm1");
      check(!hasText(committedLabels, "Fast Preview (Manifold)"),
        "inspector cleared Fast Preview (Manifold) badge after OCCT promotion");

      // Integrity check passes on promoted exact OCCT solids!
      final report = bp.runIntegrityCheck().unwrap();
      check(report.isOk(), "runIntegrityCheck passed after OCCT promotion");

      // Starting another preview and calling runIntegrityCheck() or undo() cleanly clears preview!
      check(bp.previewParameter("frm1", "width", Value.Number(1150.0, "length")).unwrap(),
        "preview before integrity check");
      check(bp.fastPreviewActive, "fast preview active before integrity check");
      check(bp.runIntegrityCheck().unwrap().isOk(), "runIntegrityCheck cleans active preview and passes");
      check(!bp.fastPreviewActive && bp.previewMesh("frm1") == null,
        "runIntegrityCheck cleared active preview cleanly");

      check(bp.previewParameter("frm1", "width", Value.Number(950.0, "length")).unwrap(),
        "preview before undo");
      check(bp.undo().unwrap(), "undo clears active preview and reverts committed edit");
      check(!bp.fastPreviewActive && bp.previewMesh("frm1") == null, "undo cleared active preview");
      near((scene.object(frameSceneId) ?? throw Exception("Missing frm1 after undo")).width, 0.804,
        "undo restored original 804mm frame outer width", 1e-3);
    }

    // 4. Close session and assert ZERO OCCT shape leaks, ZERO mesh handle leaks, ZERO operation leaks!
    final finalCounts = CadKit.resourceCountsGetChecked();
    check(finalCounts.get_shapeCount() == preOpenCounts.get_shapeCount()
      && finalCounts.get_meshCount() == preOpenCounts.get_meshCount()
      && finalCounts.get_operationCount() == preOpenCounts.get_operationCount(),
      'Native handle leak after close: shapes ${preOpenCounts.get_shapeCount()}->${finalCounts.get_shapeCount()}, '
      + 'meshes ${preOpenCounts.get_meshCount()}->${finalCounts.get_meshCount()}, '
      + 'ops ${preOpenCounts.get_operationCount()}->${finalCounts.get_operationCount()}');
  }

  static function viewportDimensionHandleDragManifoldPreviewAndCommit():Void {
    final preCounts = CadKit.resourceCountsGetChecked();
    scoped var tmp = TempDir.create("materia-j2-viewport-dim-drag-").unwrap();
    final asmPath = Path.of(tmp.path).join("viewport_dim_drag.assembly.hxon").toString();

    final asmSource = 'assembly "Viewport Dimension Drag Cell" #j2_cell {\n'
      + '  length_unit = "mm"\n'
      + '  use "frame" { component = "${ExtrusionFrameBlueprint.ID}" version = "${ExtrusionFrameBlueprint.DEFAULT_VERSION}" }\n'
      + '  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }\n'
      + '  component "Main Frame" #frm1 {\n'
      + '    of = "frame"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "width" { value = 800mm }\n'
      + '    set "depth" { value = 1000mm }\n'
      + '    set "height" { value = 750mm }\n'
      + '  }\n'
      + '  component "Side Servo" #srv1 {\n'
      + '    of = "servo"\n'
      + '    x = -1200mm\n'
      + '    y = 0mm\n'
      + '    z = 120mm\n'
      + '    set "power" { value = 400W }\n'
      + '  }\n'
      + '}\n';
    Files.writeText(asmPath, asmSource).unwrap();

    final docSession = ProjectDocumentSession(false);
    var handles:Null<BlueprintViewportHandles> = null;
    try {
      docSession.open(asmPath);
      final bp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Missing blueprintAssembly");
      final scene = docSession.scene;
      final frameSceneId = BlueprintScene.objectId("frm1");
      handles = BlueprintViewportHandles(bp, docSession.scene,
        () -> docSession.extensions.get(BlueprintAssemblySession.DOC_KEY) == bp);

      final camera = PerspectiveCamera();
      camera.setTarget(0.0, 0.0, 0.375, 2.4);
      camera.setAngle(0.75, 0.45);
      final vpW = 1280.0;
      final vpH = 720.0;

      // 0. When nothing (scene root) is selected, no dimension handles are shown.
      _ = scene.select("scene");
      check(handles.dimensionHandles(camera, vpW, vpH).length == 0,
        "no dimension handles when scene root is selected");

      // 1. Select #frm1 -> extracts 3 orthogonal handles (width/X, depth/Y, height/Z) on outer faces!
      _ = scene.select(frameSceneId);
      final dimHandles = handles.dimensionHandles(camera, vpW, vpH);
      check(dimHandles.length == 3, 'ExtrusionFrame exposes 3 orthogonal dimension handles (got ${dimHandles.length})');

      var widthHandle:Null<materia.sim.blueprint.ui.BlueprintViewportHandles.DimensionHandle3D> = null;
      var depthHandle:Null<materia.sim.blueprint.ui.BlueprintViewportHandles.DimensionHandle3D> = null;
      var heightHandle:Null<materia.sim.blueprint.ui.BlueprintViewportHandles.DimensionHandle3D> = null;
      for (h in dimHandles) {
        if (h.paramName == "width" && h.axisIndex == 0) widthHandle = h;
        else if (h.paramName == "depth" && h.axisIndex == 1) depthHandle = h;
        else if (h.paramName == "height" && h.axisIndex == 2) heightHandle = h;
      }
      final wh = widthHandle ?? throw Exception("Missing X width dimension handle");
      check(depthHandle != null && heightHandle != null, "depth (Y) and height (Z) handles extracted");
      // 4040 frame has 44mm foot diameter => outer half-width is 402mm = 0.402m on +X face.
      near(wh.anchorWorldM[0], 0.402, "width handle sits at +X outer face (0.402m)", 5e-3);
      near(wh.axisWorld[0], 1.0, "width handle points along +X", 1e-5);
      near(wh.value, 800.0, "initial width handle value 800mm", 1e-3);
      check(wh.formattedValue == "800 mm", 'width formattedValue is "800 mm" (got "${wh.formattedValue}")');

      final tipPt = camera.project(wh.tipWorldM[0], wh.tipWorldM[1], wh.tipWorldM[2], vpW, vpH)
        ?? throw Exception("width handle tip failed to project");
      final dragTarget160 = camera.project(wh.tipWorldM[0] + 0.160, wh.tipWorldM[1], wh.tipWorldM[2], vpW, vpH)
        ?? throw Exception("drag target +160mm failed to project");
      final dx160 = dragTarget160.x - tipPt.x;
      final dy160 = dragTarget160.y - tipPt.y;

      // Hover hit-test highlights the width handle and updates overlay key().
      final keyBeforeHover = handles.key();
      final hovered = handles.hoverAt(camera, vpW, vpH, tipPt.x, tipPt.y);
      check(hovered != null && hovered.paramName == "width", "hoverAt detects width arrow head");
      check(handles.key() != keyBeforeHover, "hovering dimension handle invalidates overlay key()");

      final baselineCounts = CadKit.resourceCountsGetChecked();
      final baselineCompileCount = bp.compileCount;

      // 2. Pointer down + drag ticks -> Manifold fast preview (0 OCCT shapes!) + HUD badge + live delta readout.
      final keyBeforeDrag = handles.key();
      check(handles.begin(camera, vpW, vpH, tipPt.x, tipPt.y), "begin() captured width dimension handle");
      check(handles.isDraggingDimension(), "isDraggingDimension() is true during drag");

      handles.move(dx160 * 0.5, dy160 * 0.5);
      check(bp.fastPreviewActive, "fastPreviewActive is true after first drag tick");
      check(bp.compileCount == baselineCompileCount, "0 OCCT compiles on first drag tick");
      check(CadKit.resourceCountsGetChecked().get_shapeCount() == baselineCounts.get_shapeCount(),
        "0 new OCCT shapes allocated on first drag tick");

      handles.move(dx160, dy160);
      check(bp.fastPreviewActive, "fastPreviewActive stays true on second drag tick");
      check(bp.compileCount == baselineCompileCount, "0 OCCT compiles on second drag tick");
      final midCounts = CadKit.resourceCountsGetChecked();
      check(midCounts.get_shapeCount() == baselineCounts.get_shapeCount(),
        '0 new OCCT shapes during viewport drag (${baselineCounts.get_shapeCount()} -> ${midCounts.get_shapeCount()})');
      check(bp.previewMesh("frm1") != null && (bp.previewMesh("frm1")?.watertight ?? false),
        "frm1 backed by watertight Manifold FastPreviewMesh during drag");
      check(bp.previewMesh("srv1") == null, "unchanged srv1 stayed on committed OCCT handle");
      check(handles.key() != keyBeforeDrag, "overlay key() includes parameterPreviewRevision and fastPreviewActive");
      check(handles.fastPreviewBadgeText() == BlueprintViewportHandles.FAST_PREVIEW_BADGE,
        "HUD badge displays Fast Preview (Manifold)");
      final readout = handles.activeDragReadout() ?? "";
      check(readout.startsWith("width:") && readout.contains("+") && readout.contains("mm"),
        'live delta readout formatted cleanly (got "$readout")');
      final previewFrameObj = scene.object(frameSceneId) ?? throw Exception("Missing frm1 in EditorScene");
      near(previewFrameObj.width, 0.964, "EditorScene frm1 outer width updated live to ~964mm", 5e-3);
      check(!bp.isDirty && bp.undoCount == 0, "viewport drag does not dirty file or push undo before release");

      // 3. Cancel via Escape (cancelDraft) -> reverts cleanly with 0 leaks!
      check(handles.cancelDraft(), "cancelDraft() cancelled active dimension drag");
      check(!handles.isDraggingDimension() && !bp.fastPreviewActive, "cancelDraft cleared drag and fast preview");
      check(handles.fastPreviewBadgeText() == null && handles.activeDragReadout() == null,
        "HUD badge and readout cleared after cancel");
      check(!bp.isDirty && bp.undoCount == 0, "cancel left assembly clean with 0 undo steps");
      near((scene.object(frameSceneId) ?? throw Exception("Missing frm1 after cancel")).width, 0.804,
        "cancel restored frm1 outer width to 804mm", 2e-3);
      final afterCancelCounts = CadKit.resourceCountsGetChecked();
      check(afterCancelCounts.get_shapeCount() == baselineCounts.get_shapeCount()
        && afterCancelCounts.get_meshCount() == baselineCounts.get_meshCount(),
        "cancel leaked 0 native handles");

      // 4. Zero-delta drag (click & release without moving) -> cancels cleanly without committing!
      check(handles.begin(camera, vpW, vpH, tipPt.x, tipPt.y), "begin() for zero-delta click");
      handles.finish(true);
      check(!handles.isDraggingDimension() && !bp.fastPreviewActive && !bp.isDirty && bp.undoCount == 0,
        "zero-delta drag did not commit or dirty assembly");

      // 5. Drag + pointer up commit -> promotes cleanly to exact OCCT B-Rep with 1 undo entry!
      final dragTarget200 = camera.project(wh.tipWorldM[0] + 0.200, wh.tipWorldM[1], wh.tipWorldM[2], vpW, vpH)
        ?? throw Exception("drag target +200mm failed to project");
      check(handles.begin(camera, vpW, vpH, tipPt.x, tipPt.y), "begin() for commit drag");
      handles.move(dragTarget200.x - tipPt.x, dragTarget200.y - tipPt.y);
      check(bp.fastPreviewActive && bp.compileCount == baselineCompileCount,
        "Manifold fast preview active before pointer up (0 OCCT compiles)");
      check(CadKit.resourceCountsGetChecked().get_shapeCount() == baselineCounts.get_shapeCount(),
        "0 new OCCT shapes before pointer up");

      handles.finish(true);
      check(!handles.isDraggingDimension() && !bp.fastPreviewActive,
        "finish(true) promoted preview and cleared fastPreviewActive");
      check(bp.isDirty && bp.undoCount == 1, "finish(true) marked dirty with exactly 1 undo entry");
      check(bp.compileCount == baselineCompileCount + 1,
        'commit compiled exactly 1 modified solid in OCCT (got ${bp.compileCount})');
      final committedWidthVal = switch bp.inspectParam("frm1", "width").unwrap().value {
        case Number(n, _): n;
        default: 0.0;
      };
      near(committedWidthVal, 1000.0, "committed frm1.width snapped cleanly to 1000mm", 2.0);
      final committedFrameObj = scene.object(frameSceneId) ?? throw Exception("Missing committed frm1");
      near(committedFrameObj.width, (committedWidthVal + 4.0) * 0.001,
        "EditorScene frm1 outer width matches exact OCCT B-Rep", 3e-3);
      check(!(committedFrameObj.meshSnapshot ?? "").contains(":preview:"),
        "committed frm1 uses exact OCCT mesh snapshot");

      // Integrity check passes on promoted OCCT B-Rep!
      final report = bp.runIntegrityCheck().unwrap();
      check(report.isOk(), "integrity check passes after 3D dimension handle commit");

      // Imperial unit system formatting updates dimension handle labels and overlay key().
      final keyBeforeUnit = handles.key();
      bp.setDisplayUnitSystem(DisplayUnitSystem.Imperial);
      check(handles.key() != keyBeforeUnit, "display unit change invalidates overlay key()");
      final impHandles = handles.dimensionHandles(camera, vpW, vpH);
      var impWidthLabel = "";
      for (h in impHandles) {
        if (h.paramName == "width") impWidthLabel = h.formattedValue;
      }
      check(impWidthLabel.endsWith(" in"), 'Imperial dimension handle formats in inches (got "$impWidthLabel")');

      handles.dispose();
      handles = null;
      docSession.dispose();
    } catch (e:Exception) {
      handles?.dispose();
      docSession.dispose();
      throw e;
    }

    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == preCounts.get_shapeCount()
      && postCounts.get_meshCount() == preCounts.get_meshCount()
      && postCounts.get_operationCount() == preCounts.get_operationCount(),
      'Viewport drag native leak after close: shapes ${preCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${preCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${preCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function productionExportsStepStlBomAndMjcfRoundTrip():Void {
    final preCounts = CadKit.resourceCountsGetChecked();
    scoped var temp = TempDir.create().unwrap();
    final outDir = Files.canonical(temp.path).unwrap().toString();

    {
      final docSession = ProjectDocumentSession(false);
      defer docSession.dispose();
      check(docSession.openProject(TestPaths.of("machines/picking-station/materia.project.hxon")),
        "open machines/picking-station for production exports");
      final bp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Expected blueprintAssembly for picking-station");
      final evaluated = bp.evaluated() ?? throw Exception("Expected evaluated picking-station assembly");
      check(evaluated.resolved.length == 6, 'expected 6 resolved occurrences (got ${evaluated.resolved.length})');

      // Compute expected world-space assembly bounds & total solid volume from exact OCCT occurrences.
      var expMinX = Math.POSITIVE_INFINITY;
      var expMinY = Math.POSITIVE_INFINITY;
      var expMinZ = Math.POSITIVE_INFINITY;
      var expMaxX = Math.NEGATIVE_INFINITY;
      var expMaxY = Math.NEGATIVE_INFINITY;
      var expMaxZ = Math.NEGATIVE_INFINITY;
      var expectedTotalVolume = 0.0;
      for (occ in evaluated.resolved) {
        final compiled = bp.compiled(occ.id) ?? throw Exception('Missing compiled OCCT solid for #${occ.id}');
        expectedTotalVolume += compiled.part.shape.volume();
        final b = compiled.part.shape.bounds();
        final lo = b.get_min();
        final hi = b.get_max();
        final xs = [lo.get_x(), hi.get_x()];
        final ys = [lo.get_y(), hi.get_y()];
        final zs = [lo.get_z(), hi.get_z()];
        final p = occ.pose;
        for (lx in xs) {
          for (ly in ys) {
            for (lz in zs) {
              final wx = p.ox + p.xx * lx + p.yx * ly + p.zx * lz;
              final wy = p.oy + p.xy * lx + p.yy * ly + p.zy * lz;
              final wz = p.oz + p.xz * lx + p.yz * ly + p.zz * lz;
              if (wx < expMinX) expMinX = wx;
              if (wx > expMaxX) expMaxX = wx;
              if (wy < expMinY) expMinY = wy;
              if (wy > expMaxY) expMaxY = wy;
              if (wz < expMinZ) expMinZ = wz;
              if (wz > expMaxZ) expMaxZ = wz;
            }
          }
        }
      }
      check(expectedTotalVolume > 1000.0, 'expected positive total volume (got $expectedTotalVolume)');

      // Activate a transient Manifold fast preview and verify STEP export clears it and exports exact OCCT B-Rep!
      check(bp.previewParameter("bench", "widthMm", Units.lengthMm(1550.0)).unwrap(),
        "activate Manifold fast preview before export");
      check(bp.fastPreviewActive, "fastPreviewActive true before STEP export");

      // 1. STEP Export + OCCT Re-Import Round-Trip
      final stepPath = Path.of(outDir).join("picking-station.step").toString();
      final stepSummary = bp.exportStep(stepPath).unwrap();
      check(!bp.fastPreviewActive, "STEP export cleared transient Manifold fast preview");
      check(stepSummary.format == "step" && stepSummary.occurrenceCount == 6 && stepSummary.byteSize > 0,
        'STEP summary valid (occ=${stepSummary.occurrenceCount}, bytes=${stepSummary.byteSize})');
      final stepText = Files.readText(stepPath).unwrap();
      check(stepText.contains("ISO-10303-21;"), "STEP file contains ISO-10303-21 header");

      {
        final reimported = Shape.importStep(stepPath);
        defer reimported.close();
        final reVol = reimported.volume();
        check(reVol > 0.0, 'reimported STEP has positive volume (got $reVol)');
        near(reVol, expectedTotalVolume, "reimported STEP volume matches sum of OCCT occurrences",
          expectedTotalVolume * 0.01 + 10.0);
        final reBounds = reimported.bounds();
        final rLo = reBounds.get_min();
        final rHi = reBounds.get_max();
        near(rLo.get_x(), expMinX, "reimported STEP minX", 2.0);
        near(rLo.get_y(), expMinY, "reimported STEP minY", 2.0);
        near(rLo.get_z(), expMinZ, "reimported STEP minZ", 2.0);
        near(rHi.get_x(), expMaxX, "reimported STEP maxX", 2.0);
        near(rHi.get_y(), expMaxY, "reimported STEP maxY", 2.0);
        near(rHi.get_z(), expMaxZ, "reimported STEP maxZ", 2.0);
      }

      // 2. Binary STL Export + Header / Triangle / Bounds Validation
      final stlPath = Path.of(outDir).join("picking-station.stl").toString();
      final stlSummary = bp.exportStl(stlPath, 0.25).unwrap();
      check(stlSummary.format == "stl" && stlSummary.occurrenceCount == 6 && stlSummary.triangleCount > 0,
        'STL summary valid (tris=${stlSummary.triangleCount})');
      check(stlSummary.byteSize == 84 + 50 * stlSummary.triangleCount,
        'STL byte size matches 84 + 50*N (${stlSummary.byteSize} vs ${84 + 50 * stlSummary.triangleCount})');
      final stlBytes = Files.read(stlPath).unwrap();
      check(stlBytes.length == stlSummary.byteSize, "STL bytes length matches metadata");
      final stlHeaderPrefix = stlBytes.sub(0, 5).toString().toLowerCase();
      check(stlHeaderPrefix != "solid", 'binary STL header must not begin with "solid" (got "$stlHeaderPrefix")');
      check(stlBytes.getInt32(80) == stlSummary.triangleCount, "binary STL uint32 triangle count matches");

      var stlMinX = Math.POSITIVE_INFINITY;
      var stlMinY = Math.POSITIVE_INFINITY;
      var stlMinZ = Math.POSITIVE_INFINITY;
      var stlMaxX = Math.NEGATIVE_INFINITY;
      var stlMaxY = Math.NEGATIVE_INFINITY;
      var stlMaxZ = Math.NEGATIVE_INFINITY;
      for (t in 0...stlSummary.triangleCount) {
        final base = 84 + t * 50;
        for (v in 0...3) {
          final off = base + 12 + v * 12;
          final vx = stlBytes.getFloat(off);
          final vy = stlBytes.getFloat(off + 4);
          final vz = stlBytes.getFloat(off + 8);
          check(Math.isFinite(vx) && Math.isFinite(vy) && Math.isFinite(vz), "STL vertex is finite");
          if (vx < stlMinX) stlMinX = vx;
          if (vx > stlMaxX) stlMaxX = vx;
          if (vy < stlMinY) stlMinY = vy;
          if (vy > stlMaxY) stlMaxY = vy;
          if (vz < stlMinZ) stlMinZ = vz;
          if (vz > stlMaxZ) stlMaxZ = vz;
        }
      }
      near(stlMinX, expMinX, "STL minX matches assembly bounds", 3.0);
      near(stlMinY, expMinY, "STL minY matches assembly bounds", 3.0);
      near(stlMinZ, expMinZ, "STL minZ matches assembly bounds", 3.0);
      near(stlMaxX, expMaxX, "STL maxX matches assembly bounds", 3.0);
      near(stlMaxY, expMaxY, "STL maxY matches assembly bounds", 3.0);
      near(stlMaxZ, expMaxZ, "STL maxZ matches assembly bounds", 3.0);

      // 3. Schema-v1 BOM JSON & RFC-4180 BOM CSV Round-Trip
      final expectedBomLines = evaluated.billOfMaterials();
      check(expectedBomLines.length >= 4,
        'expected >= 4 BOM lines in picking-station (got ${expectedBomLines.length})');

      final bomJsonPath = Path.of(outDir).join("picking-station.bom.json").toString();
      final bomJsonSummary = bp.exportBomJson(bomJsonPath).unwrap();
      check(bomJsonSummary.format == "bom-json" && bomJsonSummary.bomLineCount == expectedBomLines.length
        && bomJsonSummary.byteSize > 0, "BOM JSON summary valid");
      final bomJsonText = Files.readText(bomJsonPath).unwrap();
      final bomRoot = Json.parse(bomJsonText).unwrap().asObject() ?? throw Exception("BOM JSON root not an object");
      check(bomRoot.string("schema") == "machinekit.bom", "BOM JSON schema is machinekit.bom");
      check(bomRoot.int("version") == 1, "BOM JSON schema version is 1");
      check(bomRoot.string("machineId") == "robotic-bin-picking-station", "BOM JSON machineId slug matches");
      final procurement = bomRoot.array("procurement") ?? throw Exception("BOM JSON missing procurement array");
      check(procurement.length == expectedBomLines.length,
        'BOM JSON procurement line count matches (${procurement.length} vs ${expectedBomLines.length})');
      var foundToteSku = false;
      for (entry in procurement) {
        final item = entry.asObject()?.object("item");
        if (item != null && item.string("partNumber") == "MK-TOTE-ESD-400X300") {
          foundToteSku = true;
          final qty = item.object("quantity")?.number("value") ?? 0.0;
          near(qty, 6.0, "MK-TOTE-ESD-400X300 qty is 6", 1e-6);
        }
      }
      check(foundToteSku, "BOM JSON contains MK-TOTE-ESD-400X300 line item");

      final bomCsvPath = Path.of(outDir).join("picking-station.bom.csv").toString();
      final bomCsvSummary = bp.exportBomCsv(bomCsvPath).unwrap();
      check(bomCsvSummary.format == "bom-csv" && bomCsvSummary.bomLineCount == expectedBomLines.length
        && bomCsvSummary.byteSize > 0, "BOM CSV summary valid");
      final bomCsvText = Files.readText(bomCsvPath).unwrap();
      final csvRows = [for (r in bomCsvText.trim().split("\n")) if (r.trim() != "") r];
      check(csvRows[0] == "sku,description,quantity,unit,component,version,occurrences,category,manufacturer",
        'BOM CSV header matches (got "${csvRows[0]}")');
      check(csvRows.length == expectedBomLines.length + 1,
        'BOM CSV row count matches (${csvRows.length} vs ${expectedBomLines.length + 1})');
      check(bomCsvText.contains("MK-TOTE-ESD-400X300") && bomCsvText.contains("SSI Schaefer"),
        "BOM CSV contains expected SKU and manufacturer");

      // 4. MuJoCo MJCF XML Export + Live simkit-mujoco Load & Step Verification
      final mjcfPath = Path.of(outDir).join("picking-station.mjcf.xml").toString();
      final mjcfSummary = bp.exportMjcf(mjcfPath).unwrap();
      check(mjcfSummary.format == "mjcf" && mjcfSummary.bodyCount == 6 && mjcfSummary.jointCount == 4
        && mjcfSummary.byteSize > 0,
        'MJCF summary valid (bodies=${mjcfSummary.bodyCount}, joints=${mjcfSummary.jointCount})');
      final mjcfXml = Files.readText(mjcfPath).unwrap();
      check(mjcfXml.contains('<?xml version="1.0" encoding="utf-8"?>'), "MJCF has XML declaration");
      check(mjcfXml.contains('<mujoco model="robotic-bin-picking-station">'), "MJCF root model tag");
      check(mjcfXml.contains("<worldbody>") && mjcfXml.contains("</worldbody>"), "MJCF worldbody tags");
      check(mjcfXml.contains('<body name="bench"') && mjcfXml.contains('<body name="rack"')
        && mjcfXml.contains('<body name="tote_shuttle"'), "MJCF contains assembly bodies");
      check(mjcfXml.contains('<joint name="j_tote_shuttle" type="slide"')
        && mjcfXml.contains('limited="true" range="0 0.25"'),
        "MJCF contains prismatic j_tote_shuttle slide joint with SI range [0, 0.25]");
      check(mjcfXml.contains("<actuator>") && mjcfXml.contains('<position name="act_j_tote_shuttle"'),
        "MJCF contains position actuator for j_tote_shuttle");
      check(mjcfXml.contains("<site "), "MJCF contains resolved port <site> markers from AssemblyMjcf");
      check(mjcfXml.contains("<contact>") && mjcfXml.contains("<exclude "),
        "MJCF contains adjacent contact exclusions from AssemblyMjcf");

      // Verify the exact compiled AssemblySimModel passes AssemblyMjcf.validate and loads/steps cleanly in simkit-mujoco!
      final simModel = BlueprintAssemblyExporter.compileSimModel(bp).unwrap();
      final mjcfReusedPath = Path.of(outDir).join("picking-station-reused.mjcf.xml").toString();
      final mjcfReusedSummary = bp.exportMjcf(mjcfReusedPath,
        BlueprintAssemblyController.simModelOf(docSession) ?? simModel).unwrap();
      check(mjcfReusedSummary.byteSize == mjcfXml.byteLength() && Files.readText(mjcfReusedPath).unwrap() == mjcfXml,
        "exportMjcf with precompiled blueprintSimModel matches freshly compiled MJCF byte-for-byte");
      final mjcfStats = AssemblyMjcf.validate(simModel, mjcfXml).unwrap();
      check(mjcfStats.bodyCount == 6 && mjcfStats.actuatorCount == 1,
        "AssemblyMjcf.validate confirms body & actuator counts on exported MJCF");
      check(simModel.bodies.length == 6 && simModel.actuatedJoints.length == 1,
        "compileSimModel matches MJCF body & actuated joint counts");
      {
        final simBridge = AssemblySimBridge.fromModel(simModel, AssemblyBackend.Mujoco).unwrap();
        defer simBridge.dispose();
        check(simBridge.bodyIds().length == 6, "MuJoCo bridge loaded all 6 bodies");
        final settled = simBridge.driveToJointLength("j_tote_shuttle", 125mm, 400).unwrap();
        check(simBridge.isFinite(), "MuJoCo simulation state remains finite after stepping");
        near(settled.toMm(), 125.0, "MuJoCo prismatic j_tote_shuttle converged to 125mm", 2.0);
      }

      // Verify zero-recompile kinematic sweep (`runIntegritySweep` -> `BlueprintIntegrity.checkSweepCompiled`)
      // and unified port-frame resolution (`resolvePortLocalPose` / `resolvePortWorldPose`).
      final sweepMissesBefore = CadSessionSlots.blueprintCache(docSession).misses;
      final sweepReport = bp.runIntegritySweep(3).unwrap();
      final directSweep = BlueprintIntegrity.checkSweep(bp.assembly ?? throw Exception("Missing assembly"),
        bp.registry, 3, {cache: CadSessionSlots.blueprintCache(docSession)}).unwrap();
      check(sweepReport.jointsSwept == 1 && sweepReport.samplesChecked == 3
        && sweepReport.collisionSamples.length == directSweep.collisionSamples.length,
        'runIntegritySweep matches BlueprintIntegrity.checkSweep (joints=${sweepReport.jointsSwept}, '
        + 'samples=${sweepReport.samplesChecked}, collisions=${sweepReport.collisionSamples.length})');
      check(CadSessionSlots.blueprintCache(docSession).misses == sweepMissesBefore,
        'runIntegritySweep reused session solids with 0 extra OCCT cache misses');
      final shuttleOcc = bp.assembly?.occurrence("tote_shuttle") ?? throw Exception("Missing tote_shuttle");
      final shuttlePorts = bp.resolvePortPosesForOccurrence(shuttleOcc);
      check(shuttlePorts.keys().hasNext(), "resolvePortPosesForOccurrence returned resolved ports for tote_shuttle");
      for (portName => localPose in shuttlePorts) {
        final directLocal = bp.resolvePortLocalPose(shuttleOcc, portName);
        final directWorld = bp.resolvePortWorldPose(shuttleOcc, portName);
        check(directLocal != null && directWorld != null && directLocal.positionError(localPose) < 1e-6,
          'resolvePortLocalPose/WorldPose match resolvePortPosesForOccurrence for tote_shuttle.$portName');
      }

      // 5. 2D Engineering Drawing Sheets (SVG, PDF/A-2b, AutoCAD R12 DXF) with Multi-View HLR & BOM Table
      // Activate transient Manifold fast preview before drawing export to verify exact OCCT HLR is used!
      check(bp.previewParameter("bench", "widthMm", Units.lengthMm(1550.0)).unwrap(),
        "activate Manifold fast preview before 2D drawing export");
      check(bp.fastPreviewActive, "fastPreviewActive true before Drawing SVG export");

      final preDrawingCounts = CadKit.resourceCountsGetChecked();
      final drawingSvgPath = Path.of(outDir).join("picking-station.drawing.svg").toString();
      final drawingSvgSummary = bp.exportDrawingSvg(drawingSvgPath).unwrap();
      check(!bp.fastPreviewActive, "Drawing SVG export cleared transient Manifold fast preview");
      check(drawingSvgSummary.format == "drawing-svg" && drawingSvgSummary.occurrenceCount == 6
        && drawingSvgSummary.bomLineCount == expectedBomLines.length && drawingSvgSummary.byteSize > 0,
        'Drawing SVG summary valid (bom=${drawingSvgSummary.bomLineCount}, bytes=${drawingSvgSummary.byteSize})');
      final svgText = Files.readText(drawingSvgPath).unwrap();
      final svgTrimmed = svgText.trim();
      check(svgTrimmed.startsWith("<svg") && svgTrimmed.endsWith("</svg>"),
        "Drawing SVG has valid <svg>...</svg> root");
      final svgLineCount = svgText.split("<line ").length - 1;
      final svgCircleCount = svgText.split("<circle ").length - 1;
      final svgArcPathCount = svgText.split('<path d="M ').length - 1;
      check(svgLineCount > 100 && svgText.contains('id="view-Front"') && svgText.contains('id="view-Top"')
        && svgText.contains('id="view-Right"') && svgText.contains('id="view-Isometric"'),
        'Drawing SVG contains projected Front/Top/Right/Isometric HLR view linework ($svgLineCount lines)');
      check(svgCircleCount > 0 || svgArcPathCount > 0,
        'Drawing SVG contains native analytical B-Rep circles/arcs (circles=$svgCircleCount, arcs=$svgArcPathCount)');
      check(svgText.contains('id="view-bom"') && svgText.contains("PARTS LIST")
        && svgText.contains("MK-TOTE-ESD-400X300") && svgText.contains(evaluated.name),
        "Drawing SVG contains BOM parts list table, SKU MK-TOTE-ESD-400X300, and assembly title");

      final drawingPdfPath = Path.of(outDir).join("picking-station.drawing.pdf").toString();
      final drawingPdfSummary = bp.exportDrawingPdf(drawingPdfPath).unwrap();
      check(drawingPdfSummary.format == "drawing-pdf" && drawingPdfSummary.occurrenceCount == 6
        && drawingPdfSummary.bomLineCount == expectedBomLines.length && drawingPdfSummary.byteSize > 0,
        'Drawing PDF summary valid (bom=${drawingPdfSummary.bomLineCount}, bytes=${drawingPdfSummary.byteSize})');
      final pdfBytes = Files.read(drawingPdfPath).unwrap();
      check(pdfBytes.length == drawingPdfSummary.byteSize && pdfBytes.length > 256,
        'Drawing PDF byte length matches metadata (${pdfBytes.length} B)');
      final pdfHeader = pdfBytes.sub(0, 5).toString();
      final pdfTailLen = pdfBytes.length < 32 ? pdfBytes.length : 32;
      final pdfTail = pdfBytes.sub(pdfBytes.length - pdfTailLen, pdfTailLen).toString().trim();
      check(pdfHeader == "%PDF-", 'Drawing PDF starts with "%PDF-" (got "$pdfHeader")');
      check(pdfTail.endsWith("%%EOF"), 'Drawing PDF ends with "%%EOF" (got "$pdfTail")');

      final drawingDxfPath = Path.of(outDir).join("picking-station.drawing.dxf").toString();
      final drawingDxfSummary = bp.exportDrawingDxf(drawingDxfPath).unwrap();
      check(drawingDxfSummary.format == "drawing-dxf" && drawingDxfSummary.occurrenceCount == 6
        && drawingDxfSummary.bomLineCount == expectedBomLines.length && drawingDxfSummary.byteSize > 0,
        'Drawing DXF summary valid (bom=${drawingDxfSummary.bomLineCount}, bytes=${drawingDxfSummary.byteSize})');
      final dxfText = Files.readText(drawingDxfPath).unwrap();
      final dxfLineCount = dxfText.split("\nLINE\n").length - 1;
      final dxfCircleCount = dxfText.split("\nCIRCLE\n").length - 1;
      final dxfArcCount = dxfText.split("\nARC\n").length - 1;
      final dxfTextCount = dxfText.split("\nTEXT\n").length - 1;
      check(dxfText.contains("SECTION") && dxfText.contains("AC1009") && dxfText.contains("ENTITIES")
        && dxfLineCount > 100 && dxfTextCount > 10 && dxfText.trim().endsWith("EOF"),
        'Drawing DXF is valid AutoCAD R12 (AC1009) with $dxfLineCount LINE and $dxfTextCount TEXT entities');
      check(dxfCircleCount > 0 || dxfArcCount > 0,
        'Drawing DXF contains native analytical CIRCLE/ARC entities (CIRCLE=$dxfCircleCount, ARC=$dxfArcCount)');
      check(dxfText.contains("MK-TOTE-ESD-400X300") && dxfText.contains(evaluated.name),
        "Drawing DXF contains BOM SKU and assembly title");
      println('picking-station 2D drawings: SVG=${drawingSvgSummary.byteSize} B ($svgLineCount lines, '
        + '$svgCircleCount circles, $svgArcPathCount arcs), PDF=${drawingPdfSummary.byteSize} B, '
        + 'DXF=${drawingDxfSummary.byteSize} B ($dxfLineCount LINE, $dxfCircleCount CIRCLE, '
        + '$dxfArcCount ARC, $dxfTextCount TEXT)');

      final postDrawingCounts = CadKit.resourceCountsGetChecked();
      check(postDrawingCounts.get_shapeCount() == preDrawingCounts.get_shapeCount()
        && postDrawingCounts.get_meshCount() == preDrawingCounts.get_meshCount()
        && postDrawingCounts.get_operationCount() == preDrawingCounts.get_operationCount(),
        'Drawing exports leaked native handles: shapes ${preDrawingCounts.get_shapeCount()}->'
        + '${postDrawingCounts.get_shapeCount()}, meshes ${preDrawingCounts.get_meshCount()}->'
        + '${postDrawingCounts.get_meshCount()}, ops ${preDrawingCounts.get_operationCount()}->'
        + '${postDrawingCounts.get_operationCount()}');

      // 6. Production Bundle Export (all 8 artifacts in one call)
      final bundleDir = Path.of(outDir).join("bundle").toString();
      final bundle = bp.exportProductionBundle(bundleDir, 0.25).unwrap();
      check(bundle.slug == "robotic-bin-picking-station", 'bundle slug matches (got "${bundle.slug}")');
      for (artifactPath in [
        bundle.step.outputPath,
        bundle.stl.outputPath,
        bundle.bomJson.outputPath,
        bundle.bomCsv.outputPath,
        bundle.mjcf.outputPath,
        bundle.drawingPdf.outputPath,
        bundle.drawingSvg.outputPath,
        bundle.drawingDxf.outputPath
      ]) {
        final meta = Files.metadata(artifactPath).unwrap();
        check(meta.size > 0, 'bundle artifact "$artifactPath" exists and is non-empty (${meta.size} B)');
      }
      check(bundle.drawingPdf.outputPath.endsWith(".drawing.pdf")
        && bundle.drawingSvg.outputPath.endsWith(".drawing.svg")
        && bundle.drawingDxf.outputPath.endsWith(".drawing.dxf"),
        "bundle drawing artifacts use canonical .drawing.{pdf,svg,dxf} suffixes");
      check((bp.lastExportStatus ?? "").contains("Exported 8 production files"),
        'lastExportStatus updated cleanly (got "${bp.lastExportStatus}")');

      // 7. Inspector Panel renders Production Export section (including PDF/SVG/DXF) + status without error
      final targetLabels = renderPanelLabels(bp, "tote_shuttle");
      check(hasText(targetLabels, "Production Export") && hasText(targetLabels, "STEP")
        && hasText(targetLabels, "STL") && hasText(targetLabels, "MJCF") && hasText(targetLabels, "PDF")
        && hasText(targetLabels, "SVG") && hasText(targetLabels, "DXF") && hasText(targetLabels, "BOM JSON")
        && hasText(targetLabels, "BOM CSV") && hasText(targetLabels, "Export All"),
        "BlueprintInspectorPanel renders all Production Export buttons including PDF/SVG/DXF");
      check(hasText(targetLabels, "Exported 8 production files"),
        "BlueprintInspectorPanel renders lastExportStatus feedback");

      // 8. Shared exportSessionToDir dispatch updates lastExportStatus and writes expected files
      final dirDispatchDir = Path.of(outDir).join("dispatch").toString();
      final dispatchMsg = BlueprintAssemblyExporter.exportSessionToDir(bp, BomCsv, dirDispatchDir).unwrap();
      check(dispatchMsg.contains("Exported BOM-CSV:")
        && Files.metadata(Path.of(dirDispatchDir).join(BlueprintAssemblyExporter.suggestedFileName(bp,
        BlueprintAssemblyExporter.defaultSuffix(BomCsv))).toString()).isOk(),
        'exportSessionToDir wrote expected BOM CSV via defaultSuffix (msg="$dispatchMsg")');
      final dxfDispatchMsg = BlueprintAssemblyExporter.exportSessionToDir(bp, DrawingDxf, dirDispatchDir).unwrap();
      check(dxfDispatchMsg.contains("Exported DRAWING-DXF:")
        && Files.metadata(Path.of(dirDispatchDir).join(BlueprintAssemblyExporter.suggestedFileName(bp,
        BlueprintAssemblyExporter.defaultSuffix(DrawingDxf))).toString()).isOk(),
        'exportSessionToDir wrote expected Drawing DXF via defaultSuffix (msg="$dxfDispatchMsg")');
      final ui = UiContext(null, TestPaths.hostFonts());
      final overviewRoot = ui.submit(ContextView(ctx -> BlueprintInspectorPanel.buildAssemblyOverview(bp, ctx)),
        LayoutFrame(420, 1600));
      check(overviewRoot != null, "BlueprintInspectorPanel overview renders cleanly with Production Export section");
    }

    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == preCounts.get_shapeCount()
      && postCounts.get_meshCount() == preCounts.get_meshCount()
      && postCounts.get_operationCount() == preCounts.get_operationCount(),
      'Production exports native leak after close: shapes ${preCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${preCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${preCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function subAssemblyOcctChildDedupAndDocumentSwitchCache():Void {
    final preCounts = CadKit.resourceCountsGetChecked();
    final reg = ComponentRegistry(CadPartFormatProvider());
    reg.register(ExtrusionFrameBlueprint.descriptor()).unwrap();
    reg.register(ServoBlueprint.descriptor()).unwrap();
    reg.register(XyzStageBlueprint.descriptor()).unwrap();

    // 1. SubAssembly OCCT child dedup + external CompiledBlueprintCache reuse on XyzStageBlueprint (3 identical servos):
    {
      final cache = CompiledBlueprintCache(8);
      defer cache.close();
      final servoBp = ServoBlueprint.descriptor().build(["power" => Value.Number(400.0, "power")]).unwrap();
      final cachedServo = cache.getOrCompile(servoBp).unwrap();
      check(cache.misses == 1 && cache.hits == 0, "seeded servo in cache");

      final stageBp = XyzStageBlueprint.descriptor().build(["travelX" => Units.lengthMm(300.0)]).unwrap();
      final stageCompiled = BlueprintCompiler.compileWithRegistry(stageBp, reg, null, 16, cache).unwrap();
      defer stageCompiled.close();
      check(cache.hits >= 1 && cache.misses == 1,
        'SubAssembly compileWithRegistry reused cached servo child with 0 new misses '
        + '(hits=${cache.hits}, misses=${cache.misses})');
      near(stageCompiled.part.volume(), cachedServo.volume() * 3.0,
        "SubAssembly OCCT volume equals 3 cloned servos", 5.0);
    }

    // 2. Switching between two blueprint assemblies in one ProjectDocumentSession reuses sharedBlueprintCache!
    scoped var tmp = TempDir.create("materia-doc-switch-cache-").unwrap();
    final dir = Files.canonical(tmp.path).unwrap().toString();
    final asm1 = 'assembly "Cell One" #cell1 {\n'
      + '  length_unit = "mm"\n'
      + '  use "frame" { component = "${ExtrusionFrameBlueprint.ID}" version = "${ExtrusionFrameBlueprint.DEFAULT_VERSION}" }\n'
      + '  use "servo" { component = "${ServoBlueprint.ID}" version = "${ServoBlueprint.DEFAULT_VERSION}" }\n'
      + '  component "Frame" #f1 {\n'
      + '    of = "frame"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    set "width" { value = 700mm }\n'
      + '    set "depth" { value = 500mm }\n'
      + '    set "height" { value = 600mm }\n'
      + '  }\n'
      + '  component "Servo" #s1 {\n'
      + '    of = "servo"\n'
      + '    x = 700mm\n'
      + '    y = 0mm\n'
      + '    z = 120mm\n'
      + '    set "power" { value = 400W }\n'
      + '  }\n'
      + '}\n';
    final asm2 = asm1.replace("Cell One", "Cell Two").replace("#cell1", "#cell2").replace("x = 700mm", "x = -700mm");
    final path1 = Path.of(dir).join("cell1.assembly.hxon").toString();
    final path2 = Path.of(dir).join("cell2.assembly.hxon").toString();
    Files.writeText(path1, asm1).unwrap();
    Files.writeText(path2, asm2).unwrap();

    {
      final docSession = ProjectDocumentSession(false);
      defer docSession.dispose();
      docSession.open(path1);
      final bp1 = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY) ?? throw Exception("Missing bp1");
      check(bp1.compileCount == 2 && CadSessionSlots.blueprintCache(docSession).size() == 2,
        'cell1 compiled 2 unique solids into sharedBlueprintCache '
        + '(compiles=${bp1.compileCount}, cache=${CadSessionSlots.blueprintCache(docSession).size()})');

      // Switch to cell2 with identical part blueprints at different pose -> 0 OCCT compiles!
      docSession.open(path2);
      final bp2 = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY) ?? throw Exception("Missing bp2");
      check(bp1.closed && !CadSessionSlots.blueprintCache(docSession).closed,
        "switching documents closed bp1 while keeping sharedBlueprintCache warm");
      check(bp2.compileCount == 0 && CadSessionSlots.blueprintCache(docSession).hits >= 2,
        'cell2 hit sharedBlueprintCache with 0 OCCT compiles '
        + '(compiles=${bp2.compileCount}, hits=${CadSessionSlots.blueprintCache(docSession).hits})');
    }

    final finalCounts = CadKit.resourceCountsGetChecked();
    check(finalCounts.get_shapeCount() == preCounts.get_shapeCount()
      && finalCounts.get_meshCount() == preCounts.get_meshCount()
      && finalCounts.get_operationCount() == preCounts.get_operationCount(),
      'Document switch shared cache native leak: shapes ${preCounts.get_shapeCount()}->${finalCounts.get_shapeCount()}, '
      + 'meshes ${preCounts.get_meshCount()}->${finalCounts.get_meshCount()}, '
      + 'ops ${preCounts.get_operationCount()}->${finalCounts.get_operationCount()}');
  }

  static function liveJointDragClashDetectionAndClearanceFeedback():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    scoped var tmp = TempDir.create("materia-p2-live-joint-clash-").unwrap();
    final dir = Files.canonical(tmp.path).unwrap().toString();
    final partsDir = Path.of(dir).join("parts").toString();
    Files.createDirectory(partsDir).unwrap();

    // 3-part ADR-006 assembly:
    // - #base: 300x60x20mm rail base at Z=[0, 20] with rail datum port at (0, 0, 20)
    // - #carriage: 40x40x40mm slider on prismatic X joint (0..200mm, home=0mm)
    // - #obstacle: 40x40x40mm fixed stop block at x=140mm, z=20mm -> X=[120, 160]
    //   Clear at home=0mm (X=[-20,20]) and 20mm (X=[0,40]); colliding at 150mm (X=[130,170], overlap=30x40x40=48,000 mm³)!
    final basePart = 'part "Rail Base" #rb1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Base" #b1 { x = 300mm y = 60mm z = 20mm }\n'
      + '  port "rail" #pt1 {\n'
      + '    kind = "cadkit.frame"\n'
      + '    anchor = "datum"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 20mm\n'
      + '    axis = [0, 0, 1]\n'
      + '  }\n'
      + '}\n';
    final carriagePart = 'part "Slider Carriage" #sc1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Body" #b1 { x = 40mm y = 40mm z = 40mm }\n'
      + '  port "mount" #pt1 {\n'
      + '    kind = "cadkit.frame"\n'
      + '    anchor = "datum"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '    axis = [0, 0, 1]\n'
      + '  }\n'
      + '}\n';
    final obstaclePart = 'part "Fixed Stop" #fs1 {\n'
      + '  length_unit = "mm"\n'
      + '  block "Stop" #b1 { x = 40mm y = 40mm z = 40mm }\n'
      + '}\n';
    Files.writeText(Path.of(partsDir).join("rail-base.part.hxon").toString(), basePart).unwrap();
    Files.writeText(Path.of(partsDir).join("carriage.part.hxon").toString(), carriagePart).unwrap();
    Files.writeText(Path.of(partsDir).join("stop-block.part.hxon").toString(), obstaclePart).unwrap();

    final asmPath = Path.of(dir).join("live_joint_clash.assembly.hxon").toString();
    final asmSource = 'assembly "Live Joint Clash Test" #ljc_test {\n'
      + '  length_unit = "mm"\n'
      + '  use "rail_base" { component = "parts/rail-base" version = "1.0.0" }\n'
      + '  use "carriage" { component = "parts/carriage" version = "1.0.0" }\n'
      + '  use "stop_block" { component = "parts/stop-block" version = "1.0.0" }\n'
      + '  component "Rail Base" #base {\n'
      + '    of = "rail_base"\n'
      + '    x = 0mm\n'
      + '    y = 0mm\n'
      + '    z = 0mm\n'
      + '  }\n'
      + '  component "Carriage" #carriage {\n'
      + '    of = "carriage"\n'
      + '  }\n'
      + '  component "Obstacle" #obstacle {\n'
      + '    of = "stop_block"\n'
      + '    x = 140mm\n'
      + '    y = 0mm\n'
      + '    z = 20mm\n'
      + '  }\n'
      + '  mate "Linear Slide" #j_slide {\n'
      + '    from = "base.rail"\n'
      + '    to = "carriage.mount"\n'
      + '    kind = "prismatic"\n'
      + '    axis = "x"\n'
      + '    min = 0mm\n'
      + '    max = 200mm\n'
      + '    value = 0mm\n'
      + '    home = 0mm\n'
      + '  }\n'
      + '}\n';
    Files.writeText(asmPath, asmSource).unwrap();

    {
      final docSession = ProjectDocumentSession(false);
      defer docSession.dispose();
      docSession.open(asmPath);
      final bp = docSession.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Missing blueprintAssembly");
      final scene = docSession.scene;
      final handles = BlueprintViewportHandles(bp, docSession.scene,
        () -> docSession.extensions.get(BlueprintAssemblySession.DOC_KEY) == bp);
      defer handles.dispose();

      final carriageSceneId = BlueprintScene.objectId("carriage");
      final obstacleSceneId = BlueprintScene.objectId("obstacle");

      // 1. At home = 0mm: clear, default-on liveJointClashCheck, record baseline compileCount and handles.
      check(bp.liveJointClashCheck, "liveJointClashCheck defaults to enabled");
      check(!bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 0
        && bp.integrityOverlay.clashSeverity == ClashSeverity.None,
        "assembly starts clear at home = 0mm");
      check(handles.jointClashHudStatus() == null, "HUD pill hidden when idle and clear");
      final preCompileCount = bp.compileCount;
      final preHandles = CadKit.resourceCountsGetChecked();

      // 2. Scrub joint to 150mm via setJointPreview -> live clash detected with 0 OCCT recompiles!
      near(bp.setJointPreview("j_slide", 150.0).unwrap(), 150.0, "scrubbed j_slide to 150mm", 1e-6);
      check(bp.compileCount == preCompileCount,
        'setJointPreview clash check must trigger 0 OCCT compiles (${preCompileCount} -> ${bp.compileCount})');
      check(bp.integrityOverlay.hasIssues() && bp.integrityOverlay.active,
        "live clash check activated integrityOverlay at 150mm");
      check(bp.integrityOverlay.clashPairs.length == 1,
        'expected 1 clash pair at 150mm (got ${bp.integrityOverlay.clashPairs.length})');
      check(bp.integrityOverlay.clashSeverity == ClashSeverity.Severe,
        "48,000 mm³ overlap classified as Severe clash");
      check(bp.integrityOverlay.stateForOccurrence("carriage")?.kind == IntegrityIssueKind.Clash
        && bp.integrityOverlay.stateForOccurrence("obstacle")?.kind == IntegrityIssueKind.Clash,
        "both carriage and obstacle marked as IntegrityIssueKind.Clash");
      check(bp.liveJointClashCount == 1, "liveJointClashCount tracks 1 clashing pair");
      near(bp.liveJointMaxOverlapMm3, 48000.0, "overlap volume is ~48,000 mm³", 50.0);

      final tints = bp.integrityOverlay.diagnosticHighlightMap()
        ?? throw Exception("Expected diagnosticHighlightMap during live clash");
      check(tints.get(carriageSceneId) == "clash" && tints.get(obstacleSceneId) == "clash",
        "diagnosticHighlightMap tints both clashing occurrences as clash");
      check(scene.diagnosticHighlightOf(carriageSceneId) == "clash"
        && scene.diagnosticHighlightOf(obstacleSceneId) == "clash",
        "EditorScene synced red clash highlight onto carriage and obstacle");

      final clashHud = handles.jointClashHudStatus() ?? throw Exception("Expected clash HUD pill at 150mm");
      check(clashHud.clashing && clashHud.text.contains("Clash detected (1 pair") && clashHud.text.contains("mm³)"),
        'HUD pill displays clash readout (got "${clashHud.text}")');

      final clashLabels = renderOverviewLabels(bp);
      check(hasText(clashLabels, "Live Clash Check") && hasText(clashLabels, "Clash detected (1 pair"),
        "Inspector Joints section renders Live Clash Check toggle and live clash badge/summary");
      check(CadKit.resourceCountsGetChecked().get_shapeCount() == preHandles.get_shapeCount(),
        "live clash check leaked 0 temporary OCCT shapes");

      // 3. Scrub back to 20mm (clear pose) -> clears red highlights automatically with 0 OCCT recompiles!
      near(bp.setJointPreview("j_slide", 20.0).unwrap(), 20.0, "scrubbed j_slide back to 20mm", 1e-6);
      check(!bp.integrityOverlay.hasIssues() && !bp.integrityOverlay.active,
        "scrubbing to clear 20mm pose cleared integrityOverlay");
      check(bp.integrityOverlay.clashPairs.length == 0 && bp.integrityOverlay.clashSeverity == ClashSeverity.None,
        "clear pose has 0 clash pairs and None severity");
      check(bp.liveJointClashCount == 0 && bp.liveJointMaxOverlapMm3 == 0.0,
        "live joint clash counters cleared to 0");
      check(bp.integrityOverlay.diagnosticHighlightMap() == null && scene.diagnosticHighlights == null,
        "clear pose removed all red scene highlights");
      check(handles.jointClashHudStatus() == null, "HUD pill hidden when idle at clear 20mm");
      check(bp.compileCount == preCompileCount, "scrubbing back to 20mm triggered 0 OCCT compiles");

      // 4. Test live clash + clearance feedback via 3D BlueprintJointGizmo drag!
      final gizmo = bp.jointGizmo;
      final gizmoHandles = gizmo.gizmoHandles();
      check(gizmoHandles.length == 1 && gizmoHandles[0].jointKey == "j_slide", "gizmo exposes j_slide");
      final pivot = gizmoHandles[0].pivot;
      final dragOrigin = [pivot[0], pivot[1] - 1.0, pivot[2]];
      _ = gizmo.beginDrag("j_slide", dragOrigin, [0.020, 1.0, 0.0]).unwrap();
      final clearDragHud = handles.jointClashHudStatus()
        ?? throw Exception("Expected Clear HUD pill while dragging");
      check(!clearDragHud.clashing && clearDragHud.text == "Clear",
        'dragging in clear pose shows green "Clear" pill (got "${clearDragHud.text}")');

      // Drag from 20mm -> 150mm (+0.130m delta along +X) -> live clash detected during drag!
      near(gizmo.updateDrag(dragOrigin, [0.150, 1.0, 0.0]).unwrap(), 150.0, "gizmo dragged j_slide to 150mm", 1e-3);
      check(bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 1,
        "gizmo drag detected live clash at 150mm");
      check(scene.diagnosticHighlightOf(carriageSceneId) == "clash"
        && scene.diagnosticHighlightOf(obstacleSceneId) == "clash",
        "gizmo drag applied red clash tint to both occurrences");
      final dragClashHud = handles.jointClashHudStatus() ?? throw Exception("Expected clash HUD pill during drag");
      check(dragClashHud.clashing && dragClashHud.text.contains("Clash detected (1 pair"),
        'gizmo drag HUD switched to red clash pill (got "${dragClashHud.text}")');
      check(bp.compileCount == preCompileCount, "gizmo drag triggered 0 OCCT compiles");

      // Cancel drag restores 20mm and clears clash automatically!
      near(gizmo.cancelDrag().unwrap(), 20.0, "cancelDrag restored 20mm", 1e-3);
      check(!bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 0,
        "cancelDrag cleared clash highlights");

      // Reset to home from clashing pose also clears clash!
      _ = bp.setJointPreview("j_slide", 150.0).unwrap();
      check(bp.integrityOverlay.hasIssues(), "clash active before resetJointToHome");
      near(bp.resetJointToHome("j_slide").unwrap(), 0.0, "resetJointToHome returned to 0mm", 1e-6);
      check(!bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 0,
        "resetJointToHome cleared clash highlights");

      // 5. Toggling setLiveJointClashCheck(false) skips live check when scrubbing to 150mm!
      final keyBeforeToggle = handles.key();
      bp.setLiveJointClashCheck(false);
      check(!bp.liveJointClashCheck && handles.key() != keyBeforeToggle,
        "setLiveJointClashCheck(false) updated state and invalidated viewport key");
      near(bp.setJointPreview("j_slide", 150.0).unwrap(), 150.0, "scrubbed to 150mm with live check disabled", 1e-6);
      check(!bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 0
        && bp.liveJointClashCount == 0 && handles.jointClashHudStatus() == null,
        "live clash check skipped when disabled");
      check(bp.compileCount == preCompileCount, "disabled scrub triggered 0 OCCT compiles");

      // Re-enabling setLiveJointClashCheck(true) at 150mm immediately evaluates the active joint preview!
      bp.setLiveJointClashCheck(true);
      check(bp.integrityOverlay.hasIssues() && bp.integrityOverlay.clashPairs.length == 1
        && bp.compileCount == preCompileCount,
        "re-enabling liveJointClashCheck immediately detected clash at 150mm with 0 OCCT compiles");
      // Disabling again clears the live clash highlights cleanly!
      bp.setLiveJointClashCheck(false);
      check(!bp.integrityOverlay.hasIssues() && scene.diagnosticHighlights == null,
        "disabling liveJointClashCheck cleared active live clash highlights");
    }

    // 6. Zero OCCT shape, mesh, and operation handle leaks after close!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Live joint clash native leak after close: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function renderDrawingDockLabels(editor:EditorApp):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestPaths.hostFonts());
    final frame = LayoutFrame(1100, 800);
    final root = ui.submit(ContextView(ctx -> MechanicalDrawingPanel.build(editor,
      materia.cad.ui.MechanicalDrawingSession.of(editor), SceneCadAdapter.of(editor.scene),
      editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY), ctx)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function liveDesktop2dMechanicalDrawingsDock():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    final xyzStagePath = TestPaths.of("machines/xyz-stage/xyz-stage.assembly.hxon");

    {
      scoped var temp = TempDir.create().unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final editor = EditorApp(TestPaths.hostFonts(), Path.of(dir).join("workspace.json").toString(),
        null, {projectPath: xyzStagePath});
      defer editor.dispose();

      final bp = editor.session.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("EditorApp did not open xyz-stage as blueprintAssembly");
      final drawing = materia.cad.ui.MechanicalDrawingSession.of(editor);

      // 1. Lazy skip when the 2D Drawing dock is closed (zero HLR work during hidden frames or live drags!)
      check(!editor.workspace.isOpen("drawing") && !EditorWorkspaceLayout.panelVisible(editor.workspace.root,
        "drawing"),
        "2D Drawing dock starts closed by default");
      editor.updatePresentation(0.016);
      check(bp.previewParameter("frame", "width", Units.lengthMm(720.0)).unwrap(),
        "live parameter preview succeeds while drawing dock is closed");
      _ = bp.setJointPreview("j_x_axis", 40.0).unwrap();
      editor.updatePresentation(0.016);
      check(drawing.sourceExtractCount == 0 && drawing.projectionRunCount == 0 && drawing.lastDrawingRevision == -1,
        'Hidden drawing dock performed 0 HLR work (extracts=${drawing.sourceExtractCount}, '
        + 'projections=${drawing.projectionRunCount}, rev=${drawing.lastDrawingRevision})');
      bp.cancelParameterPreview();
      _ = bp.resetJointsToHome().unwrap();

      // 2. Opening the 2D Drawings dock immediately composes & renders current revision's orthographic sheet + BOM!
      check(editor.commands.execute("workspace.show.drawing"), "workspace.show.drawing command opens 2D Drawing dock");
      check(editor.workspace.isOpen("drawing") && EditorWorkspaceLayout.panelVisible(editor.workspace.root, "drawing"),
        "2D Drawing dock is open and visible");
      editor.updatePresentation(0.016);
      final revInitial = bp.drawingRevision;
      check(drawing.sourceExtractCount == 1 && drawing.projectionRunCount == 4
        && drawing.lastDrawingRevision == revInitial && drawing.isBlueprintUpToDate(bp),
        'Opening drawing dock composed 4 views for rev $revInitial (extracts=${drawing.sourceExtractCount}, '
        + 'projections=${drawing.projectionRunCount}, lastRev=${drawing.lastDrawingRevision})');

      // Render MechanicalDrawingPanel UI headlessly -> reuses cached sheet with 0 extra HLR runs!
      final dockLabels = renderDrawingDockLabels(editor);
      check(hasText(dockLabels, "Front") && hasText(dockLabels, "Top") && hasText(dockLabels, "Right")
        && hasText(dockLabels, "Iso") && hasText(dockLabels, "BOM") && hasText(dockLabels, "Refresh")
        && hasText(dockLabels, "Export PDF") && hasText(dockLabels, "Export SVG")
        && hasText(dockLabels, "Export DXF") && hasText(dockLabels, "Explode Iso")
        && hasText(dockLabels, "Mechanical 2D engineering drawing sheet"),
        "MechanicalDrawingPanel renders toolbar, Refresh, PDF/SVG/DXF export buttons, Explode Iso, and canvas");
      check(drawing.sourceExtractCount == 1 && drawing.projectionRunCount == 4,
        "Rendering dock panel reused cached source and projected views");

      // Inspect live composed sheet: 4 views + BOM table, non-empty projected linework, title block, and BlueprintBom match!
      final sheet1 = drawing.compose(SceneCadAdapter.of(editor.scene), bp).unwrap();
      final hasTitleLabel = sheet1.marks.exists(m -> if (m is Label(_, _, text, _, _)) text.contains("XYZ Stage")
        else false);
      check(hasTitleLabel, "Sheet title block marks include assembly title XYZ Stage");
      var liveCircleMarks = 0;
      var liveArcMarks = 0;
      for (viewId in ["Front", "Top", "Right", "Isometric"]) {
        final vp = sheet1.viewportById(viewId) ?? throw Exception('Missing orthographic view "$viewId"');
        check(vp.marks.length > 10, 'View "$viewId" has non-empty projected HLR linework (${vp.marks.length} marks)');
        for (m in vp.marks) {
          switch m {
            case Circle(_, _, _, _, _): liveCircleMarks++;
            case Arc(_, _, _, _, _, _, _): liveArcMarks++;
            default:
          }
        }
      }
      check(liveCircleMarks > 0 || liveArcMarks > 0,
        'Live 2D Drawings dock sheet contains native analytical B-Rep Circle/Arc marks '
        + '(Circle=$liveCircleMarks, Arc=$liveArcMarks)');
      println('xyz-stage live 2D dock analytical B-Rep marks: Circle=$liveCircleMarks, Arc=$liveArcMarks');
      final bomVp = sheet1.viewportById("bom") ?? throw Exception("Missing PARTS LIST BOM viewport");
      check(bomVp.marks.length > 5, 'BOM viewport populated (${bomVp.marks.length} marks)');

      final eval1 = bp.committedAssembly() ?? throw Exception("Missing committed assembly");
      final expectedBom = BlueprintAssemblyExporter.buildDrawingBomRows(eval1);
      final bomDoc = BlueprintBom.fromEvaluated(BlueprintAssemblyExporter.slugFor(bp), eval1, "workspace",
        "1970-01-01T00:00:00Z");
      final liveBom = drawing.currentBomRows();
      check(liveBom.length == expectedBom.length && liveBom.length == bomDoc.procurement.length && liveBom.length >= 3,
        'Live dock BOM rows (${liveBom.length}) match BlueprintBom procurement (${bomDoc.procurement.length})');
      for (i in 0...expectedBom.length) {
        check(liveBom[i].partId == expectedBom[i].partId && liveBom[i].quantity == expectedBom[i].quantity,
          'BOM row $i matches single-source BlueprintAssemblyExporter (${liveBom[i].partId} vs ${expectedBom[i].partId})');
      }

      function frontWidthMm(sheet:materia.drawing.Sheet):{value:Float, label:String} {
        final front = sheet.viewportById("Front") ?? throw Exception("Missing Front viewport");
        for (idx in 0...front.marks.length) {
          if (front.markStyles.get(idx)?.styleName != "dimension") continue;
          if (front.marks[idx] is Label(_, _, text, _, _)) {
            final numStr = text.split(" ")[0];
            if (Float.parse(numStr) is Ok(parsed)) {
              if (Math.isFinite(parsed) && parsed > 0.0) return {value: parsed, label: text};
            }
          }
        }
        throw Exception("Missing horizontal overall dimension label on Front view");
      }

      final frontDim1 = frontWidthMm(sheet1);
      final svg1 = SheetSvg.render(sheet1).unwrap();
      check(svg1.contains('id="view-Front"') && svg1.contains('id="view-Top"') && svg1.contains('id="view-Right"')
        && svg1.contains('id="view-Isometric"') && svg1.contains('id="view-bom"')
        && svg1.contains("PARTS LIST") && svg1.contains("MK-LIM-IND-NPN") && svg1.contains("MK-CC-10X20")
        && svg1.contains("MK-DRV-24V-3AX") && svg1.contains(frontDim1.label),
        'Live dock sheet SVG contains all 4 views, PARTS LIST, BlueprintBom SKUs, and Front overall dim (${frontDim1.label})');

      // 3. While dock is OPEN, 60fps Manifold slider preview & kinematic joint scrub perform ZERO HLR work!
      check(bp.previewParameter("frame", "width", Units.lengthMm(850.0)).unwrap(),
        "start Manifold fast preview while drawing dock is open");
      check(bp.fastPreviewActive && bp.drawingRevision == revInitial,
        "previewParameter does not advance committed drawingRevision");
      _ = bp.setJointPreview("j_x_axis", 50.0).unwrap();
      for (_ in 0...5) {
        editor.updatePresentation(0.016);
        _ = drawing.syncForDock(true, SceneCadAdapter.of(editor.scene), bp);
      }
      _ = renderDrawingDockLabels(editor);
      check(drawing.sourceExtractCount == 1 && drawing.projectionRunCount == 4
        && drawing.lastDrawingRevision == revInitial,
        '60fps parameter preview & joint scrub triggered 0 HLR runs while dock was open '
        + '(extracts=${drawing.sourceExtractCount}, projections=${drawing.projectionRunCount})');
      _ = bp.resetJointsToHome().unwrap();

      // 4. Committing the parameter preview automatically updates the live 2D sheet, dimensions, and revision!
      check(bp.commitParameterPreview().unwrap(), "commitParameterPreview promotes 850mm frame width");
      final revAfterCommit = bp.drawingRevision;
      check(revAfterCommit > revInitial && !drawing.isBlueprintUpToDate(bp),
        "committed parameter edit invalidated live drawing revision");
      editor.updatePresentation(0.016);
      check(drawing.lastDrawingRevision == revAfterCommit && drawing.isBlueprintUpToDate(bp)
        && drawing.sourceExtractCount == 2 && drawing.projectionRunCount == 8,
        'Committed parameter edit refreshed live drawing (rev=$revAfterCommit, extracts=${drawing.sourceExtractCount}, '
        + 'projections=${drawing.projectionRunCount})');
      final sheet2 = drawing.compose(SceneCadAdapter.of(editor.scene), bp).unwrap();
      final frontDim2 = frontWidthMm(sheet2);
      near(frontDim2.value - frontDim1.value, 250.0,
        'Front overall width grew by +250mm (${frontDim1.label} -> ${frontDim2.label})', 2.0);
      final svg2 = SheetSvg.render(sheet2).unwrap();
      check(svg2.contains(frontDim2.label) && svg2.contains("MK-LIM-IND-NPN"),
        'Live drawing sheet SVG reflects updated overall dim ${frontDim2.label} with BOM intact');

      // 5. Direct setInput edit also refreshes live sheet cleanly, and dock export writes valid PDF/SVG/DXF!
      check(bp.setInput("frame", "width", Units.lengthMm(920.0)).unwrap(), "direct setInput frame width -> 920mm");
      editor.updatePresentation(0.016);
      check(drawing.lastDrawingRevision == bp.drawingRevision && drawing.sourceExtractCount == 3
        && drawing.projectionRunCount == 12,
        "Direct setInput refreshed live drawing automatically");
      final sheet3 = drawing.compose(SceneCadAdapter.of(editor.scene), bp).unwrap();
      final frontDim3 = frontWidthMm(sheet3);
      near(frontDim3.value - frontDim2.value, 70.0,
        'Direct setInput grew Front overall width by +70mm (${frontDim2.label} -> ${frontDim3.label})', 2.0);
      final svg3 = SheetSvg.render(sheet3).unwrap();
      check(svg3.contains(frontDim3.label), 'Direct setInput SVG contains updated dim ${frontDim3.label}');

      final exportDir = Path.of(dir).join("dock-exports").toString();
      final committed = bp.committedAssembly() ?? throw Exception("Missing committed assembly for export");
      final pdfPath = Path.of(exportDir).join("xyz-stage.drawing.pdf").toString();
      final svgPath = Path.of(exportDir).join("xyz-stage.drawing.svg").toString();
      final dxfPath = Path.of(exportDir).join("xyz-stage.drawing.dxf").toString();
      final pdfSummary = BlueprintAssemblyExporter.writeComposedDrawing(sheet3, pdfPath, BlueprintExportKind.DrawingPdf,
        committed.name, committed.resolved.length, drawing.currentBomRows().length).unwrap();
      bp.recordExportOutcome(Ok(pdfSummary));
      final svgSummary = BlueprintAssemblyExporter.writeComposedDrawing(sheet3, svgPath, BlueprintExportKind.DrawingSvg,
        committed.name, committed.resolved.length, drawing.currentBomRows().length).unwrap();
      final dxfSummary = BlueprintAssemblyExporter.writeComposedDrawing(sheet3, dxfPath, BlueprintExportKind.DrawingDxf,
        committed.name, committed.resolved.length, drawing.currentBomRows().length).unwrap();
      check(pdfSummary.byteSize > 256 && svgSummary.byteSize > 256 && dxfSummary.byteSize > 256,
        'Dock export wrote PDF (${pdfSummary.byteSize} B), SVG (${svgSummary.byteSize} B), DXF (${dxfSummary.byteSize} B)');
      check((bp.lastExportStatus ?? "").contains("DRAWING-PDF"),
        'recordExportOutcome updated session.lastExportStatus (got "${bp.lastExportStatus}")');
      check(Files.read(pdfPath).unwrap().sub(0, 5).toString() == "%PDF-", "Dock exported valid PDF header");
      final dockSvgText = Files.readText(svgPath).unwrap();
      final dockDxfText = Files.readText(dxfPath).unwrap();
      check(dockSvgText.contains(frontDim3.label) && (dockSvgText.contains("<circle ")
        || dockSvgText.contains('<path d="M ')),
        'Dock exported SVG reflects live updated dim ${frontDim3.label} and analytical B-Rep curves');
      check(dockDxfText.contains("AC1009") && (dockDxfText.contains("\nCIRCLE\n") || dockDxfText.contains("\nARC\n")),
        "Dock exported valid R12 DXF with native analytical CIRCLE/ARC entities");

      // 6. Closing the dock skips HLR on subsequent edits, and switching away clears stale blueprint drawing state!
      editor.workspace.close("drawing");
      check(!EditorWorkspaceLayout.panelVisible(editor.workspace.root, "drawing"), "2D Drawing dock closed");
      check(bp.setInput("frame", "width", Units.lengthMm(650.0)).unwrap(), "edit frame width while dock closed");
      editor.updatePresentation(0.016);
      check(drawing.sourceExtractCount == 3 && drawing.projectionRunCount == 12,
        "Closed dock skipped HLR work on subsequent parameter edit");

      editor.session.newDocument();
      editor.updatePresentation(0.016);
      check(drawing.lastDrawingRevision == -1 && drawing.currentBomRows().length == 0,
        "Switching away from ADR-006 assembly cleared live drawing revision and BOM state");
    }

    // 7. Confirm 0 OCCT shape, mesh, and operation handle leaks across open -> dock -> drag -> edit -> export -> close!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Live 2D drawings dock native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function projectDesignVariantAndAttachedContributorsLifecycle():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    final projectPath = TestPaths.of("machines/cnc-router/materia.project.hxon");
    final jobPath = TestPaths.of("machines/cnc-router/jobs/mount-plate.job.hxon");

    // 1. Default plugin bundle exposes ExtensionCatalog DocumentKindContributions ahead of built-in openers.
    final openerIds = [for (opener in app.desktop.BuiltinWorkbenches.defaultBundle().hxonOpeners()) opener.id()];
    final jobOpenerIdx = openerIds.indexOf("document-kind:machining-job");
    final bldgOpenerIdx = openerIds.indexOf("building");
    check(jobOpenerIdx >= 0 && bldgOpenerIdx > jobOpenerIdx,
      'Default EditorPluginBundle unifies DocumentKindContribution ahead of built-in openers: $openerIds');

    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();

      // 2. Open declarative variant -> populates blueprintAssembly, attachedDocuments, attachedContributors,
      //    and typed MachiningJobAttachment validated against the Desktop CNC Router assembly!
      check(session.openDesignVariant(projectPath, "mount-plate"),
        "openDesignVariant opened cnc-router mount-plate variant");
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY) != null,
        "openDesignVariant loaded blueprintAssembly");
      check(session.projectVariant == "mount-plate", 'projectVariant set (got "${session.projectVariant}")');
      check(ProjectSessionVariants.attachedDocumentPaths(session).length == 1
        && ProjectSessionVariants.attachedDocumentPaths(session)[0].endsWith("mount-plate.job.hxon"),
        'attachedDocuments contains mount-plate.job.hxon (got ${ProjectSessionVariants.attachedDocumentPaths(session)})');
      check(SessionContributors(session).attachedContributorRecords().length == 1
        && SessionContributors(session).attachedContributorRecords()[0].kind == "machining-job",
        "attachedContributors contains machining-job record");
      check(SessionContributors(session).attachedDocumentsOfKind("machining-job").length == 1
        && SessionContributors(session).attachedDocumentsOfKind("unknown").length == 0,
        "attachedDocumentsOfKind filters cleanly");
      check(SessionContributors(session).attachedPayloads().length == 1, "attachedPayloads contains 1 capability");

      final job = ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment)
        ?? throw Exception("Missing typed MachiningJobAttachment payload on ProjectDocumentSession");
      final jobs = ProjectSessionVariants.attachedPayloadsOf(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment);
      check(jobs.length == 1 && jobs[0] == job, "attachedPayloadsOf returned matching MachiningJobAttachment");
      check(job.label == "NEMA 23 Mount Plate Machining", 'job label matches (got "${job.label}")');
      check(job.assemblyName == "Desktop CNC Router",
        'job validated against Desktop CNC Router assembly (got "${job.assemblyName}")');
      check(job.machine != null && job.machine.toolPort == "tool_tip"
        && job.machine.workOriginPort == "base" && job.machine.spindleOccurrence == "spindle",
        "job machine bindings populated");
      check(job.stock.material == "aluminum-6061-t6", 'job stock material matches (got "${job.stock.material}")');
      near(job.stock.x, 120.0, "job stock x", 0.01);
      near(job.stock.y, 100.0, "job stock y", 0.01);
      near(job.stock.z, 22.0, "job stock z", 0.01);
      check(job.axes.length == 3 && job.axis("x")?.joint == "j_x_axis" && job.axis("z")?.stage == "z_axis",
        "job axes populated");
      check(job.tools.length == 2 && job.toolById("t1")?.flutes == 3 && job.toolById("t2")?.rpm == 10000.0,
        "job tools populated");
      check(job.operations.length == 4 && job.operations[0].kind == "facing",
        "job operations populated");

      // 3. Opening a standalone .job.hxon routes through the same unified DocumentKindOpenerAdapter path!
      session.open(jobPath);
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY) == null && session.projectVariant == null,
        "standalone .job.hxon replaced previous blueprint assembly and variant");
      check(SessionContributors(session).attachedContributorRecords().length == 1
        && ProjectSessionVariants.attachedDocumentPaths(session).length == 1,
        "standalone .job.hxon attached 1 contributor");
      final standaloneJob =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment)
        ?? throw Exception("Missing MachiningJobAttachment on standalone .job.hxon open");
      check(standaloneJob.assemblyName == null && standaloneJob.operations.length == 4,
        "standalone .job.hxon built unbound MachiningJobAttachment");

      // 4. Switching to a new blank document clears all attached contributors & payloads with zero stale state!
      session.newDocument();
      check(SessionContributors(session).attachedContributorRecords().length == 0
        && ProjectSessionVariants.attachedDocumentPaths(session).length == 0
        && SessionContributors(session).attachedPayloads().length == 0 && session.projectVariant == null
        && session.extensions.get(BlueprintAssemblySession.DOC_KEY) == null,
        "newDocument cleared attachedContributors, attachedDocuments, payloads, variant, and blueprintAssembly");
    }

    // 5. Confirm 0 OCCT handle leaks across variant open -> standalone overlay -> switch -> dispose!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Project variant attachment lifecycle native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function declarativeJobsPlayModeAndMujocoExecution():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();

    // 1. Desktop CNC Router: mount-plate.job.hxon -> MachiningJobAttachment -> MuJoCo Play + Stock removal!
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/cnc-router/materia.project.hxon")),
        "open cnc-router default variant");
      check(session.projectVariant == "mount-plate",
        'cnc-router default variant is mount-plate (got "${session.projectVariant}")');
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.lockfileStatus()?.clean == true,
        "cnc-router lockfile remains Pinned");
      final machining =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment)
        ?? throw Exception("Missing MachiningJobAttachment on cnc-router session");
      check(machining.assemblyName == "Desktop CNC Router" && machining.operations.length == 4,
        "MachiningJobAttachment validated against Desktop CNC Router");

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'cnc-router MuJoCo rebuild failed: ${sim.error}');
      check(sim.error == null, 'cnc-router MuJoCo error: ${sim.error}');
      final player = CncSessionProvider.declarativePlayer(sim)
        ?? throw Exception("CncSessionProvider did not install DeclarativeCncPlayer for cnc-router");
      check(player.initialVolume > 0.0 && player.totalSegments > 0,
        'DeclarativeCncPlayer initialized stock (${player.initialVolume}m3) & segments (${player.totalSegments})');

      for (_ in 0...30) sim.step();
      check(player.failure == null && CncSessionProvider.failure(sim) == null,
        'CNC execution failed: ${player.failure}');
      check(player.removedVolume > 0.0 && player.remainingVolume < player.initialVolume,
        'CNC live Stock removal advanced (removed=${player.removedVolume}, rem=${player.remainingVolume}, '
        + 'init=${player.initialVolume})');
      check(player.activeOperationId == "op_face" && player.activeToolId == "t1",
        'CNC active operation & tool tracked (op=${player.activeOperationId}, tool=${player.activeToolId})');
      check(player.jointCommandsSent >= 30,
        'CNC drove ADR-006 kinematic joints in MuJoCo (commands=${player.jointCommandsSent})');

      final snap = sim.capturePresentationSnapshot();
      final spindleVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("spindle"));
      check(spindleVis != null && Math.isFinite(spindleVis.position[0]) && Math.isFinite(spindleVis.position[2]),
        "cnc-router MuJoCo snapshot publishes finite live pose for blueprint:spindle");

      sim.start();
      check(sim.isActive(), "cnc-router enters realtime Play cleanly");
      sim.stop();
      check(sim.reset(), "cnc-router resets cleanly");
      near(player.removedVolume, 0.0, "reset cleared CNC removedVolume", 1e-12);
      near(player.remainingVolume, player.initialVolume, "reset restored CNC stock volume", 1e-9);
      sim.clear();
    }

    // 2. Enclosed CoreXY 3D Printer: calibration-cube.job.hxon -> PrintJobAttachment -> MuJoCo Play + filament deposition!
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/printer/materia.project.hxon")),
        "open printer default variant");
      check(session.projectVariant == "calibration-cube",
        'printer default variant is calibration-cube (got "${session.projectVariant}")');
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.lockfileStatus()?.clean == true,
        "printer lockfile remains Pinned");
      final printAtt =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? PrintJobAttachment)
        ?? throw Exception("Missing PrintJobAttachment on printer session");
      check(printAtt.assemblyName == "Enclosed CoreXY 3D Printer" && printAtt.regions.length == 1,
        "PrintJobAttachment validated against Enclosed CoreXY 3D Printer");

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'printer MuJoCo rebuild failed: ${sim.error}');
      check(sim.error == null, 'printer MuJoCo error: ${sim.error}');
      check(!sim.collisionWarnings.contains(PrintSessionProvider.SKIPPED),
        "printer declarative job did not emit PrintSessionProvider.SKIPPED warning");
      final player = PrintSessionProvider.declarativePlayer(sim)
        ?? throw Exception("PrintSessionProvider did not install DeclarativePrintPlayer for printer");
      check(player.totalLayers >= 50 && player.totalSegments > 0,
        'DeclarativePrintPlayer sliced calibration cube (layers=${player.totalLayers}, segs=${player.totalSegments})');

      for (_ in 0...30) sim.step();
      check(player.failure == null && PrintSessionProvider.failure(sim) == null,
        'Print execution failed: ${player.failure}');
      check(player.depositedVolume > 0.0 && player.beadCount > 0 && player.filamentFedM > 0.0,
        'Print live filament deposition advanced (deposited=${player.depositedVolume}, beads=${player.beadCount}, '
        + 'fed=${player.filamentFedM})');
      check(player.currentLayer >= 1, 'Print active layer >= 1 (got ${player.currentLayer})');
      check(player.jointCommandsSent >= 30,
        'Printer drove j_z_bed kinematic joint in MuJoCo (commands=${player.jointCommandsSent})');

      sim.start();
      check(sim.isActive(), "printer enters realtime Play cleanly");
      sim.stop();
      check(sim.reset(), "printer resets cleanly");
      near(player.depositedVolume, 0.0, "reset cleared depositedVolume", 1e-12);
      check(player.beadCount == 0, "reset cleared beadCount");
      sim.clear();
    }

    // 3. 4-Axis Hot-Wire Foam Cutter: airfoil-cut.job.hxon -> WireCutJobAttachment -> MuJoCo Play + WireSweep cutting!
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/foam-cutter/materia.project.hxon")),
        "open foam-cutter default variant");
      check(session.projectVariant == "airfoil-cut",
        'foam-cutter default variant is airfoil-cut (got "${session.projectVariant}")');
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.lockfileStatus()?.clean == true,
        "foam-cutter lockfile remains Pinned");
      final wireAtt =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? WireCutJobAttachment)
        ?? throw Exception("Missing WireCutJobAttachment on foam-cutter session");
      check(wireAtt.assemblyName == "4-Axis Hot-Wire Foam Cutter" && wireAtt.cuts.length == 1,
        "WireCutJobAttachment validated against 4-Axis Hot-Wire Foam Cutter");

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'foam-cutter MuJoCo rebuild failed: ${sim.error}');
      check(sim.error == null, 'foam-cutter MuJoCo error: ${sim.error}');
      final player = WireCutSessionProvider.declarativePlayer(sim)
        ?? throw Exception("WireCutSessionProvider did not install DeclarativeWireCutPlayer for foam-cutter");
      check(player.initialVolume > 0.0 && player.totalSegments == 8,
        'DeclarativeWireCutPlayer initialized foam stock (${player.initialVolume}m3) & 8 airfoil segments '
        + '(got ${player.totalSegments})');

      for (_ in 0...30) sim.step();
      check(player.failure == null && WireCutSessionProvider.failure(sim) == null,
        'Wire-cut execution failed: ${player.failure}');
      check(player.removedVolume > 0.0 && player.remainingVolume < player.initialVolume && player.slabCount > 0,
        'Wire-cut live ruled-surface foam cutting advanced (removed=${player.removedVolume}, '
        + 'slabs=${player.slabCount}, rem=${player.remainingVolume}, init=${player.initialVolume})');
      check(player.activeCutId == "cut_airfoil" && player.wireTemperatureC == 280.0,
        'Wire-cut active cut & temperature tracked (cut=${player.activeCutId}, temp=${player.wireTemperatureC})');

      sim.start();
      check(sim.isActive(), "foam-cutter enters realtime Play cleanly");
      sim.stop();
      check(sim.reset(), "foam-cutter resets cleanly");
      near(player.removedVolume, 0.0, "reset cleared wire-cut removedVolume", 1e-12);
      check(player.slabCount == 0, "reset cleared wire-cut slabCount");
      sim.clear();
    }

    // 4. Confirm 0 OCCT shape, mesh, and operation handle leaks across all 3 projects + MuJoCo Play!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Declarative jobs Play Mode native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function roboticMissionsAndPressBrakePlayModeAndMujocoExecution():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();

    // 1. Robotic workcells: robot-welder, gantry-picker, mobile-base, machine-tending -> MuJoCo Play Mode!
    final missionCases:Array<{
      dir:String,
      variantId:String,
      asmName:String,
      expectedState:String,
      minBoundJoints:Int
    }> = [
      {
        dir: "robot-welder",
        variantId: "seam-weld",
        asmName: "6-Axis MIG Robot Welding Cell",
        expectedState: "welding",
        minBoundJoints: 0
      },
      {
        dir: "gantry-picker",
        variantId: "bin-pick",
        asmName: "Gantry Picker",
        expectedState: "gripping",
        minBoundJoints: 3
      },
      {
        dir: "mobile-base",
        variantId: "aisle-patrol",
        asmName: "Differential-Drive Mobile Robot",
        expectedState: "navigating",
        minBoundJoints: 1
      },
      {
        dir: "machine-tending",
        variantId: "cnc-tend",
        asmName: "Multi-Machine CNC Tending Cell",
        expectedState: "tending",
        minBoundJoints: 1
      }
    ];

    for (mc in missionCases) {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of('machines/${mc.dir}/materia.project.hxon')),
        'open ${mc.dir} default variant');
      check(session.projectVariant == mc.variantId,
        '${mc.dir} default variant is ${mc.variantId} (got "${session.projectVariant}")');
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.lockfileStatus()?.clean == true,
        '${mc.dir} lockfile remains Pinned');
      final missionAtt =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MissionJobAttachment)
        ?? throw Exception('Missing MissionJobAttachment on ${mc.dir} session');
      check(missionAtt.assemblyName == mc.asmName && missionAtt.steps.length >= 6,
        'MissionJobAttachment validated against ${mc.asmName}');

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        '${mc.dir} MuJoCo rebuild failed: ${sim.error}');
      check(sim.error == null, '${mc.dir} MuJoCo error: ${sim.error}');
      final player = MissionSessionProvider.declarativePlayer(sim)
        ?? throw Exception('MissionSessionProvider did not install DeclarativeMissionPlayer for ${mc.dir}');
      check(player.totalSteps == missionAtt.steps.length,
        '${mc.dir} DeclarativeMissionPlayer initialized ${player.totalSteps} steps');
      check(player.boundJointCount >= mc.minBoundJoints,
        '${mc.dir} bound ${player.boundJointCount} kinematic joints (expected >= ${mc.minBoundJoints})');

      var sawExpectedState = false;
      for (_ in 0...300) {
        sim.step();
        if (player.processState == mc.expectedState) sawExpectedState = true;
        if (player.finished) break;
      }
      check(player.failure == null && MissionSessionProvider.declarativeFailure(sim) == null,
        '${mc.dir} mission execution failed: ${player.failure}');
      check(player.completedSteps >= 2,
        '${mc.dir} mission progressed across steps (completed=${player.completedSteps}/${player.totalSteps})');
      check(sawExpectedState,
        '${mc.dir} mission entered expected process state "${mc.expectedState}"');
      if (mc.minBoundJoints > 0) {
        check(player.jointCommandsSent >= 30,
          '${mc.dir} drove bound ADR-006 joints in MuJoCo (commands=${player.jointCommandsSent})');
      }

      sim.start();
      check(sim.isActive(), '${mc.dir} enters realtime Play cleanly');
      sim.stop();
      check(sim.reset(), '${mc.dir} resets cleanly');
      check(player.completedSteps == 0 && player.processState == "idle" && !player.finished,
        '${mc.dir} reset restored initial mission player state');
      sim.clear();
    }

    // 2. Hydraulic Servo Press Brake: u-channel.job.hxon -> PressBrakeJobAttachment -> MuJoCo Play!
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/press-brake/materia.project.hxon")),
        "open press-brake default variant");
      check(session.projectVariant == "u-channel",
        'press-brake default variant is u-channel (got "${session.projectVariant}")');
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.lockfileStatus()?.clean == true,
        "press-brake lockfile remains Pinned");
      final pressAtt =
        ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? PressBrakeJobAttachment)
        ?? throw Exception("Missing PressBrakeJobAttachment on press-brake session");
      check(pressAtt.assemblyName == "Hydraulic Servo Press Brake" && pressAtt.bends.length == 2,
        "PressBrakeJobAttachment validated against Hydraulic Servo Press Brake");

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'press-brake MuJoCo rebuild failed: ${sim.error}');
      check(sim.error == null, 'press-brake MuJoCo error: ${sim.error}');
      final player = PressBrakeSessionProvider.declarativePlayer(sim)
        ?? throw Exception("PressBrakeSessionProvider did not install DeclarativePressBrakePlayer for press-brake");
      check(player.totalBends == 2 && player.boundJointCount == 2,
        'DeclarativePressBrakePlayer initialized 2 bends & 2 backgauge joints (bends=${player.totalBends}, '
        + 'joints=${player.boundJointCount})');

      for (_ in 0...360) {
        sim.step();
        if (player.completedBends >= 1 && player.activeBendId == "bend_2") break;
      }
      check(player.failure == null && PressBrakeSessionProvider.failure(sim) == null,
        'press-brake execution failed: ${player.failure}');
      check(player.completedBends >= 1,
        'press-brake completed at least 1 bend station (completed=${player.completedBends}/${player.totalBends})');
      check(player.peakTonnageT > 10.0 && player.peakTonnageT < 15.0,
        'press-brake tracked air-bending tonnage (${player.peakTonnageT}t)');
      check(player.jointCommandsSent >= 100,
        'press-brake drove j_bg_x & j_bg_r backgauge joints in MuJoCo (commands=${player.jointCommandsSent})');

      sim.start();
      check(sim.isActive(), "press-brake enters realtime Play cleanly");
      sim.stop();
      check(sim.reset(), "press-brake resets cleanly");
      check(player.completedBends == 0 && player.phase == "idle" && !player.finished,
        "press-brake reset restored initial bend state");
      near(player.peakTonnageT, 0.0, "press-brake reset cleared peakTonnageT", 1e-12);
      sim.clear();
    }

    // 3. Confirm 0 OCCT shape, mesh, and operation handle leaks across all 5 projects + MuJoCo Play!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Robotic/press-brake Play Mode native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function projectVariantSwitchingAndUnifiedCapabilities():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();

    // 1. Inspect availableVariants, activeVariantId, and projectFilePath across real ADR-006 projects.
    final inspectedProjects:Array<{
      relPath:String,
      variantId:String,
      rootId:String,
      attKind:String
    }> = [
      {
        relPath: "machines/cnc-router/materia.project.hxon",
        variantId: "mount-plate",
        rootId: "a1",
        attKind: "machining-job"
      },
      {
        relPath: "machines/printer/materia.project.hxon",
        variantId: "calibration-cube",
        rootId: "asm",
        attKind: "print-job"
      },
      {
        relPath: "machines/press-brake/materia.project.hxon",
        variantId: "u-channel",
        rootId: "a1",
        attKind: "press-brake-job"
      }
    ];
    for (entry in inspectedProjects) {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of(entry.relPath)), 'open ${entry.relPath}');
      final projectPath = session.projectFilePath;
      check(projectPath != null && projectPath.endsWith(entry.relPath),
        'projectFilePath exposes ${entry.relPath} (got $projectPath)');
      check(session.activeVariantId == entry.variantId,
        'activeVariantId == ${entry.variantId} (got ${session.activeVariantId})');
      final variants = (materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface")).availableVariants;
      check(variants.length == 1 && variants[0].id == entry.variantId && variants[0].rootId == entry.rootId
        && variants[0].attachedDocumentKinds.length == 1 && variants[0].attachedDocumentKinds[0] == entry.attKind
        && variants[0].attachedDocumentIds.length == 1 && variants[0].label != "" && variants[0].summary != "",
        'availableVariants metadata matches for ${entry.relPath}: $variants');
    }

    // 2. Runtime switchDesignVariant: mount-plate -> bare root (null) -> mount-plate -> "default" -> invalid,
    //    stepping MuJoCo Play Mode in both bare-root and attached-job states!
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/cnc-router/materia.project.hxon")),
        "open cnc-router for variant switching");
      final originalBlueprint = session.extensions.get(BlueprintAssemblySession.DOC_KEY);
      var beforeReplaceCalls = 0;
      final notified:Array<Null<String>> = [];
      session.beforeReplace = () -> beforeReplaceCalls++;
      session.onVariantChanged = next -> notified.push(next);

      final genBeforeBare = session.generation;
      check(session.switchDesignVariant(null).isOk(), "switchDesignVariant(null) succeeds");
      check(session.activeVariantId == null && session.projectVariant == null,
        "bare root sets activeVariantId to null");
      check(SessionContributors(session).attachedContributorRecords().length == 0
        && ProjectSessionVariants.attachedDocumentPaths(session).length == 0
        && ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment) == null,
        "bare root clears attachedContributors and machining payload");
      check(session.extensions.get(BlueprintAssemblySession.DOC_KEY) == originalBlueprint,
        "same-root variant switch reuses open blueprintAssembly without unnecessary OCCT recompile");
      check(session.generation > genBeforeBare && beforeReplaceCalls == 1
        && notified.length == 1 && notified[0] == null,
        'bare root switch bumped generation, called beforeReplace, and notified listener');

      // Step MuJoCo Play Mode on the bare root assembly (no CNC job attached).
      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'bare root MuJoCo rebuild failed: ${sim.error}');
      check(CncSessionProvider.declarativePlayer(sim) == null,
        "bare root installs no DeclarativeCncPlayer");
      for (_ in 0...10) sim.step();
      sim.clear();

      // Switch back to "mount-plate" -> restores MachiningJobAttachment & runs live MuJoCo stock removal!
      check(session.switchDesignVariant("mount-plate").isOk(), "switchDesignVariant(\"mount-plate\") succeeds");
      check(session.activeVariantId == "mount-plate"
        && SessionContributors(session).attachedContributorRecords().length == 1
        && ProjectSessionVariants.findAttachedPayload(SessionContributors(session).attachedContributorRecords(),
        cap -> cap as? MachiningJobAttachment)?.assemblyName == "Desktop CNC Router",
        "switching back to mount-plate restored validated MachiningJobAttachment");
      check(beforeReplaceCalls == 2 && notified.length == 2 && notified[1] == "mount-plate",
        "switching back invoked beforeReplace and onVariantChanged");

      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'restored mount-plate MuJoCo rebuild failed: ${sim.error}');
      final player = CncSessionProvider.declarativePlayer(sim)
        ?? throw Exception("restored mount-plate did not install DeclarativeCncPlayer");
      for (_ in 0...25) sim.step();
      check(player.failure == null && player.removedVolume > 0.0,
        'restored mount-plate cut stock in MuJoCo (removed=${player.removedVolume}, failure=${player.failure})');
      sim.clear();

      // "default" resolves to bare root when no literal "default" variant is declared.
      check(session.switchDesignVariant("default").isOk(), "switchDesignVariant(\"default\") falls back to bare root");
      check(session.activeVariantId == null && SessionContributors(session).attachedContributorRecords().length == 0,
        "\"default\" cleared attachments to bare root");

      // Unknown variant returns Err without mutating active state.
      final bad = session.switchDesignVariant("unknown-variant");
      check(bad.isErr() && session.activeVariantId == null
        && SessionContributors(session).attachedContributorRecords().length == 0,
        "unknown variant returns Err and preserves session state");

      // Blank document clears project metadata and refuses switchDesignVariant.
      session.newDocument();
      check(session.projectFilePath == null
        && (materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface")).availableVariants.length == 0
        && session.activeVariantId == null && session.switchDesignVariant("mount-plate").isErr(),
        "newDocument clears projectFilePath/availableVariants and switchDesignVariant returns Err");
    }

    // 3. Multi-root variant switch (different root assemblies) leaves zero OCCT leaks.
    {
      scoped var temp = TempDir.create("materia-q1-variants").unwrap();
      final asmA = 'assembly "Alpha Frame" {\n'
        + '  length_unit = "mm"\n'
        + '  use "motor" { component = "machinekit:servo" version = "1" }\n'
        + '  component "Alpha Motor" #m1 { of = "motor" x = 0mm y = 0mm z = 0mm }\n'
        + '}\n';
      final asmB = 'assembly "Beta Frame" {\n'
        + '  length_unit = "mm"\n'
        + '  use "motor" { component = "machinekit:servo" version = "1" }\n'
        + '  component "Beta Motor" #m2 { of = "motor" x = 50mm y = 0mm z = 0mm }\n'
        + '}\n';
      final proj = 'project "Multi-Root Demo" {\n'
        + '  version = 1\n'
        + '  root = #a1\n'
        + '  defaultVariant = "alpha"\n'
        + '  document "Alpha" #a1 { kind = "assembly" source = "alpha.assembly.hxon" }\n'
        + '  document "Beta" #b1 { kind = "assembly" source = "beta.assembly.hxon" }\n'
        + '  variant "alpha" { label = "Alpha" root = #a1 summary = "Alpha assembly" }\n'
        + '  variant "beta" { label = "Beta" root = #b1 summary = "Beta assembly" }\n'
        + '}\n';
      Files.writeText(temp.path.join("alpha.assembly.hxon").toString(), asmA).unwrap();
      Files.writeText(temp.path.join("beta.assembly.hxon").toString(), asmB).unwrap();
      final projPath = temp.path.join("materia.project.hxon").toString();
      Files.writeText(projPath, proj).unwrap();

      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(projPath), "open multi-root project");
      check(session.activeVariantId == "alpha"
        && (materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface")).availableVariants.length == 2
        && session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly?.name == "Alpha Frame",
        "multi-root opened alpha variant");
      check(session.switchDesignVariant("beta").isOk(), "switch multi-root to beta");
      check(session.activeVariantId == "beta"
        && session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly?.name == "Beta Frame",
        "multi-root switched root assembly to Beta Frame");
      check(session.switchDesignVariant(null).isOk(), "switch multi-root to bare root");
      check(session.activeVariantId == null
        && session.extensions.get(BlueprintAssemblySession.DOC_KEY)?.assembly?.name == "Alpha Frame",
        "bare root restored project default root Alpha Frame");
    }

    // 4. Unified programmatic capability path (CncJobCapability, PrintJobCapability, WireCutJobCapability).
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      final cncJob:materia.toolpath.motion.CncJob = {
        source: "G21 G90\nM2",
        axes: ["x", "y", "z"],
        spindle: "z",
        channelScope: "test",
        workOffset: [0, 0, 0],
        tools: [],
        loop: false,
        stocks: [],
        stockSources: []
      };
      _ = SessionContributors(session).attachCapability(CncJobCapability.KIND, CncJobCapability(cncJob));
      check(CncJobCapability.of(EditorMachineDocument.of(session)) == cncJob
        && SessionContributors(session).attachedDocumentsOfKind(CncJobCapability.KIND).length == 1
        && ProjectSessionVariants.attachedDocumentPaths(session).length == 0,
        "programmatic CncJobCapability attaches cleanly without polluting attachedDocuments paths");
      check(SessionContributors(session).detachCapabilitiesOfKind(CncJobCapability.KIND) == 1
        && CncJobCapability.of(EditorMachineDocument.of(session)) == null,
        "detachCapabilitiesOfKind removes programmatic CncJobCapability");
      check(PrintJobCapability.of(EditorMachineDocument.of(session)) == null
        && WireCutJobCapability.of(EditorMachineDocument.of(session)) == null,
        "absent print and wire capabilities resolve to null");
    }

    // 5. Confirm 0 OCCT shape, mesh, and operation handle leaks across all variant switches!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Variant switching native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function renderProjectVariantPanelLabels(model:ProjectVariantModel):Array<String> {
    final collected:Array<String> = [];
    final ui = UiContext(null, TestPaths.hostFonts());
    defer ui.dispose();
    final frame = LayoutFrame(420, 1600);
    final root = ui.submit(ContextView(ctx -> ProjectVariantPanel.build(model, ctx.theme.tokens)), frame);
    root.walk(node -> {
      final txt = node.text;
      if (txt != null && txt != "") collected.push(txt);
      final label = node.semantics?.label;
      if (label != null && label != "" && !collected.contains(label)) collected.push(label);
    });
    return collected;
  }

  static function desktopVariantSwitcherAndJobInspectorPanel():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();

    // 1. Inspect all 5 declarative job attachment types via ProjectVariantModel + headless ProjectVariantPanel render.
    final cases:Array<{
      relPath:String,
      projectName:String,
      variantId:String,
      variantLabel:String,
      expectedKind:String,
      expectedTitle:String,
      expectedNeedles:Array<String>
    }> = [
      {
        relPath: "machines/cnc-router/materia.project.hxon",
        projectName: "Desktop CNC Router",
        variantId: "mount-plate",
        variantLabel: "NEMA 23 Mount Plate",
        expectedKind: "machining-job",
        expectedTitle: "NEMA 23 Mount Plate Machining",
        expectedNeedles: ["120 × 100 × 22 mm", "aluminum-6061-t6", "facing", "pocket", "drill", "profile"]
      },
      {
        relPath: "machines/printer/materia.project.hxon",
        projectName: "Enclosed CoreXY 3D Printer",
        variantId: "calibration-cube",
        variantLabel: "20mm Calibration Cube",
        expectedKind: "print-job",
        expectedTitle: "20mm Calibration Cube",
        expectedNeedles: ["pla", "0.4 mm", "0.2 mm", "350 × 350 × 300 mm", "100 layers", "1 region"]
      },
      {
        relPath: "machines/foam-cutter/materia.project.hxon",
        projectName: "4-Axis Hot-Wire Foam Cutter",
        variantId: "airfoil-cut",
        variantLabel: "Tapered Airfoil Wing Core",
        expectedKind: "wirecut-job",
        expectedTitle: "Tapered Airfoil Wing Core",
        expectedNeedles: ["300 × 120 × 600 mm", "kerf 1.2 mm", "280 °C", "240 mm/min", "9 synced XY/UV waypoints"]
      },
      {
        relPath: "machines/robot-welder/materia.project.hxon",
        projectName: "6-Axis MIG Robot Welding Cell",
        variantId: "seam-weld",
        variantLabel: "Dual-Pass Fixture Seam Weld",
        expectedKind: "robot-mission",
        expectedTitle: "Dual-Pass Fixture Seam Weld",
        expectedNeedles: ["welder", "350A MIG Torch", "home", "move", "weld"]
      },
      {
        relPath: "machines/press-brake/materia.project.hxon",
        projectName: "Hydraulic Servo Press Brake",
        variantId: "u-channel",
        variantLabel: "90-Deg Mild Steel U-Channel",
        expectedKind: "press-brake-job",
        expectedTitle: "90-Deg Mild Steel U-Channel",
        expectedNeedles: ["steel.mild", "2 mm × 800 mm", "90°", "air bending", "70 mm"]
      }
    ];

    for (entry in cases) {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of(entry.relPath)), 'open ${entry.relPath}');
      final model =
        ProjectVariantModel.forSession(materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface"), [DeclarativeVariantJobs()]);
      final snap = model.snapshot();
      check(snap.hasProject && snap.projectName == entry.projectName,
        'project metadata mismatch for ${entry.relPath}: ${snap.projectName}');
      check(snap.activeVariantId == entry.variantId && snap.activeVariantLabel == entry.variantLabel,
        'active variant mismatch for ${entry.relPath}: ${snap.activeVariantId} / ${snap.activeVariantLabel}');
      check(snap.variants.length == 2
        && snap.variants[0].id == null && snap.variants[0].label == ProjectVariantModel.BARE_VARIANT_LABEL
        && snap.variants[1].id == entry.variantId && snap.variants[1].active,
        'variants list for ${entry.relPath} should contain Bare Assembly + ${entry.variantId}');
      check(snap.hasRunnableJob && snap.jobCards.length == 1
        && snap.jobCards[0].kind == entry.expectedKind && snap.jobCards[0].title == entry.expectedTitle,
        'job card summary mismatch for ${entry.relPath}');
      final labels = renderProjectVariantPanelLabels(model);
      check(hasText(labels, entry.projectName) && hasText(labels, ProjectVariantModel.BARE_VARIANT_LABEL)
        && hasText(labels, entry.variantLabel) && hasText(labels, entry.expectedTitle)
        && hasText(labels, "Run Job (Play Mode)"),
        'rendered panel labels missing core entries for ${entry.relPath}');
      for (needle in entry.expectedNeedles) {
        check(hasText(labels, needle),
          'rendered panel for ${entry.relPath} missing expected job detail "$needle"');
      }
    }

    // 2. Full EditorApp round-trip: panel mount, switching mount-plate -> Bare Assembly -> mount-plate,
    //    live MuJoCo Play Mode rebuild/step, CommandRegistry commands, error banner, and standalone empty state.
    {
      scoped var temp = TempDir.create("materia-q3-variant-ui").unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final cncProjectPath = TestPaths.of("machines/cnc-router/materia.project.hxon");
      final editor = EditorApp(TestPaths.hostFonts(), Path.of(dir).join("workspace.json").toString(),
        null, {projectPath: cncProjectPath});
      defer editor.dispose();

      final model = AssemblyWorkbench.designVariantModel(editor);
      check(editor.workspace.isOpen("project-variants"),
        "project-variants dock opens automatically for a project with declared variants");
      check(model.snapshot().activeVariantId == "mount-plate" && model.snapshot().jobCards.length == 1,
        "editor initialized designVariantModel on mount-plate with 1 machining job card");

      // Render panel inside full EditorApp layout pass.
      final initialLabels = renderProjectVariantPanelLabels(model);
      check(hasText(initialLabels, "Desktop CNC Router") && hasText(initialLabels, "Top Face Mill [facing]"),
        "initial desktop panel renders project name and operation list");

      // Switch to Bare Assembly via UI model -> clears job cards & builds bare MuJoCo simulation.
      check(model.selectVariant(null, true).isOk(), "switch mount-plate -> Bare Assembly with rebuild");
      final bareSnap = model.snapshot();
      check(bareSnap.activeVariantId == null && bareSnap.activeVariantLabel == ProjectVariantModel.BARE_VARIANT_LABEL
        && bareSnap.jobCards.length == 0 && !bareSnap.hasRunnableJob && bareSnap.statusError == null,
        "Bare Assembly snapshot cleared job cards cleanly");
      check(ApplicationSimulation.of(editor).isActive()
        && CncSessionProvider.declarativePlayer(ApplicationSimulation.of(editor)) == null,
        "Bare Assembly rebuild installed no DeclarativeCncPlayer");
      for (_ in 0...5) ApplicationSimulation.of(editor).step();

      final bareLabels = renderProjectVariantPanelLabels(model);
      check(hasText(bareLabels, "Bare assembly active") && hasText(bareLabels, "Run Bare Assembly (Play Mode)"),
        "Bare Assembly panel renders bare-root empty-job note");

      // Switch back to mount-plate while simulation is active -> cleanly stops bare sim, restores job & rebuilds!
      check(model.selectVariant("mount-plate").isOk(), "switch Bare Assembly -> mount-plate while simulating");
      final restoredSnap = model.snapshot();
      check(restoredSnap.activeVariantId == "mount-plate" && restoredSnap.jobCards.length == 1
        && restoredSnap.statusError == null,
        "switching back to mount-plate restored machining job card");
      final player = CncSessionProvider.declarativePlayer(ApplicationSimulation.of(editor))
        ?? throw Exception("Switching back to mount-plate while simulating did not rebuild DeclarativeCncPlayer");
      for (_ in 0...25) ApplicationSimulation.of(editor).step();
      check(player.failure == null && player.removedVolume > 0.0,
        'Restored mount-plate cut stock in MuJoCo (removed=${player.removedVolume}, failure=${player.failure})');
      ApplicationSimulation.of(editor).clear();

      // CommandRegistry commands: view.toggleProjectVariants & project.switchVariant.
      check(editor.commands.execute("view.toggleProjectVariants") && !editor.workspace.isOpen("project-variants"),
        "view.toggleProjectVariants closes open panel");
      check(editor.commands.execute("view.toggleProjectVariants") && editor.workspace.isOpen("project-variants"),
        "view.toggleProjectVariants reopens closed panel");
      check(editor.commands.execute("project.switchVariant") && model.snapshot().activeVariantId == null,
        "project.switchVariant cycles mount-plate -> Bare Assembly");
      check(editor.commands.execute("project.switchVariant") && model.snapshot().activeVariantId == "mount-plate",
        "project.switchVariant cycles Bare Assembly -> mount-plate");

      // Run Job (Play Mode) action button triggers simulation start/stop cleanly.
      check(model.runJob(), "runJob() executes sim.play command");
      var deadline = std.time.Clock.unixTime() + 15.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationBuild != null
        && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.01);
      }
      check(ApplicationSimulation.of(editor).isActive()
        && ApplicationSimulation.of(editor).isRunning(),
        "runJob() launched live Play Mode simulation");
      check(model.runJob(), "runJob() stops running Play Mode simulation");
      deadline = std.time.Clock.unixTime() + 15.0;
      while (materia.sim.ui.SimulationHostState.of(editor).simulationStop != null
        && std.time.Clock.unixTime() < deadline) {
        editor.tick();
        std.time.Clock.sleep(0.01);
      }
      check(!ApplicationSimulation.of(editor).isActive(), "second runJob() stopped simulation cleanly");

      // Invalid variant error surfaces cleanly in status banner without mutating active variant.
      final invalidRes = model.selectVariant("unknown-variant-xyz");
      check(invalidRes.isErr() && model.snapshot().statusError != null
        && model.snapshot().activeVariantId == "mount-plate",
        "invalid variant returned Err, published statusError, and preserved mount-plate");
      final errLabels = renderProjectVariantPanelLabels(model);
      check(hasText(errLabels, "Variant switch error") && hasText(errLabels, "Dismiss"),
        "error banner renders error heading and Dismiss action");
      model.clearError();
      check(model.snapshot().statusError == null, "clearError() dismisses error banner");

      // Standalone document with no project variants renders clean empty state & closes panel.
      editor.session.newDocument();
      editor.documentChanged();
      check(!editor.workspace.isOpen("project-variants"),
        "project-variants panel closes on standalone document without variants");
      final emptySnap = model.snapshot();
      check(!emptySnap.hasProject && emptySnap.variants.length == 0 && emptySnap.jobCards.length == 0,
        "standalone document snapshot has empty variants and jobCards");
      final emptyLabels = renderProjectVariantPanelLabels(model);
      check(hasText(emptyLabels, "No project variants available"),
        "standalone document panel renders clean empty state");
    }

    // 3. Confirm 0 OCCT shape, mesh, and operation handle leaks!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Desktop variant UI native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function desktopExportActiveJobCamAndPanelStatus():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    scoped var temp = TempDir.create("materia-c1-desktop-cam").unwrap();
    final outDir = Files.canonical(temp.path).unwrap().toString();

    final cases:Array<{
      relPath:String,
      expectedKind:String,
      expectedFormat:String,
      expectedExt:String,
      outName:String,
      expectedNeedles:Array<String>
    }> = [
      {
        relPath: "machines/cnc-router/materia.project.hxon",
        expectedKind: "machining-job",
        expectedFormat: "grbl",
        expectedExt: "nc",
        outName: "mount-plate.nc",
        expectedNeedles: ["G21 G90 G17 G94", "T1 M6", "M3 S16000", "G83", "M30"]
      },
      {
        relPath: "machines/robot-welder/materia.project.hxon",
        expectedKind: "robot-mission",
        expectedFormat: "urscript",
        expectedExt: "script",
        outName: "seam-weld.script",
        expectedNeedles: ["def dual_pass_fixture_seam_weld():", "movej(", "movel(", "set_digital_out(0, True)", "end"]
      },
      {
        relPath: "machines/press-brake/materia.project.hxon",
        expectedKind: "press-brake-job",
        expectedFormat: "bend-csv",
        expectedExt: "csv",
        outName: "u-channel.csv",
        expectedNeedles: [
          "station,label,angle_deg,bend_length_mm,v_die_mm,backgauge_x_mm,backgauge_r_mm,ram_stroke_mm,tonnage_t,material,thickness_mm",
          "1,Flange Bend 1 (90 deg),90.00,",
          "2,Flange Bend 2 (90 deg),90.00,"
        ]
      }
    ];

    for (entry in cases) {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of(entry.relPath)), 'open ${entry.relPath}');
      final model =
        ProjectVariantModel.forSession(materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface"), [DeclarativeVariantJobs()]);
      final beforeSnap = model.snapshot();
      check(beforeSnap.canExportCam && beforeSnap.lastCamExport == null,
        'model ready to export CAM for ${entry.relPath}');
      final initialLabels = renderProjectVariantPanelLabels(model);
      check(hasText(initialLabels, "Export CAM"), 'panel renders Export CAM button for ${entry.relPath}');

      final outPath = Path.of(outDir).join(entry.outName).toString();
      final summary = model.exportActiveJobCam(outPath).unwrap();
      check(summary.kind == entry.expectedKind && summary.format == entry.expectedFormat
        && summary.extension == entry.expectedExt && summary.outputPath == outPath
        && summary.lineCount > 4 && summary.estimatedCycleTimeSec > 0.0,
        'exportActiveJobCam summary mismatch for ${entry.relPath}');

      final text = Files.readText(outPath).unwrap();
      for (needle in entry.expectedNeedles) {
        check(text.contains(needle), 'exported ${entry.outName} missing "$needle"');
      }

      final afterSnap = model.snapshot();
      check(afterSnap.lastCamExport != null && afterSnap.lastCamExport.outputPath == outPath
        && afterSnap.statusError == null,
        'snapshot updated lastCamExport for ${entry.relPath}');
      final updatedLabels = renderProjectVariantPanelLabels(model);
      check(hasText(updatedLabels, 'Exported ${entry.expectedFormat.toUpperCase()}')
        && hasText(updatedLabels, entry.outName),
        'panel status displays exported CAM format and filename for ${entry.relPath}');
    }

    // Bare Assembly has no attached job: canExportCam=false and exportActiveJobCam returns Err cleanly.
    {
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      check(session.openDesignVariant(TestPaths.of("machines/cnc-router/materia.project.hxon")), "open cnc-router");
      final model =
        ProjectVariantModel.forSession(materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessions.of(session)
        ?? throw Exception("Missing ProjectVariantSessionSurface"), [DeclarativeVariantJobs()]);
      check(model.selectVariant(null).isOk(), "switch to Bare Assembly");
      check(!model.snapshot().canExportCam, "Bare Assembly disables Export CAM");
      check(model.exportActiveJobCam(Path.of(outDir).join("bare.nc").toString()).isErr(),
        "Bare Assembly refuses exportActiveJobCam");
    }

    // Confirm 0 OCCT shape, mesh, and operation handle leaks!
    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Desktop CAM export native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function coupledJointsMujocoPlayModeAndStage2TopologyMates():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    {
      scoped var temp = TempDir.create().unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final partsDir = Path.of(dir).join("parts").toString();
      Files.createDirectory(partsDir).unwrap();

      final blockPart =
        'part "Axis Block" #axis_blk {
  block "Body" #b1 { x = 30mm y = 30mm z = 20mm }
  port "base" #p_base { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  port "left_z" #p_zl { kind = "cadkit.frame" anchor = "datum" x = -80mm y = 0mm z = 20mm }
  port "right_z" #p_zr { kind = "cadkit.frame" anchor = "datum" x = 80mm y = 0mm z = 20mm }
  port "gear_a" #p_ga { kind = "cadkit.frame" anchor = "datum" x = -80mm y = 80mm z = 20mm }
  port "gear_b" #p_gb { kind = "cadkit.frame" anchor = "datum" x = 80mm y = 80mm z = 20mm }
}';
      Files.writeText(Path.of(partsDir).join("axis-block.part.hxon").toString(), blockPart).unwrap();

      final coupledAsm =
        'assembly "Coupled Dual-Z & Gear Cell" #coupled_cell {
  length_unit = "mm"
  use "blk" { component = "parts/axis-block" version = "1.0.0" }

  component "Base" #base { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "Z Left" #z_left { of = "blk" }
  component "Z Right" #z_right { of = "blk" }
  component "Gear A" #gear_a { of = "blk" }
  component "Gear B" #gear_b { of = "blk" }

  mate "Z Left" #j_z_left {
    from = "base.left_z"
    to = "z_left.base"
    kind = "prismatic"
    axis = "z"
    min = 0mm
    max = 100mm
    value = 0mm
  }
  mate "Z Right" #j_z_right {
    from = "base.right_z"
    to = "z_right.base"
    kind = "prismatic"
    axis = "z"
    min = 0mm
    max = 100mm
    value = 0mm
  }
  mate "Gear A" #j_gear_a {
    from = "base.gear_a"
    to = "gear_a.base"
    kind = "revolute"
    axis = "z"
    min = -180deg
    max = 180deg
    value = 0deg
  }
  mate "Gear B" #j_gear_b {
    from = "base.gear_b"
    to = "gear_b.base"
    kind = "revolute"
    axis = "z"
    min = -360deg
    max = 360deg
    value = 0deg
  }

  couple "Dual Z Sync" #c_z {
    driven = #j_z_right
    driver = #j_z_left
    ratio = 1.0
  }
  couple "2:1 Inverted Gear" #c_gear {
    driven = #j_gear_b
    driver = #j_gear_a
    ratio = -2.0
  }
}';
      final asmPath = Path.of(dir).join("coupled-cell.assembly.hxon").toString();
      Files.writeText(asmPath, coupledAsm).unwrap();

      // 1. Open in ProjectDocumentSession -> verify BlueprintSimulationBridge & MachineControlModel + MuJoCo Play!
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      session.open(asmPath);

      final simModel = BlueprintAssemblyController.simModelOf(session)
        ?? throw Exception("Missing blueprintSimModel");
      check(simModel.couplings.length == 2, 'expected 2 compiled SI couplings, got ${simModel.couplings.length}');

      final mjcfXml = AssemblyMjcf.emit(simModel).unwrap();
      _ = AssemblyMjcf.validate(simModel, mjcfXml).unwrap();
      check(mjcfXml.contains("<equality>") && mjcfXml.contains('joint1="j_z_right"')
        && mjcfXml.contains('joint2="j_z_left"') && mjcfXml.contains('polycoef="0 1 0 0 0"'),
        "MJCF emits 1-to-1 dual-Z equality constraint");
      check(mjcfXml.contains('joint1="j_gear_b"') && mjcfXml.contains('joint2="j_gear_a"')
        && mjcfXml.contains('polycoef="0 -2 0 0 0"'),
        "MJCF emits 2:1 inverted gear equality constraint");

      final def = session.projectAssemblyDefinition ?? throw Exception("Missing projected AssemblyDefinition");
      check(def.couplings != null && def.couplings.length == 2,
        'AssemblyDefinition projected 2 couplings (got ${def.couplings?.length ?? 0})');

      final zRightBefore = session.scene.object(BlueprintScene.objectId("z_right"))
        ?? throw Exception("Missing blueprint:z_right");
      final zrZ0 = zRightBefore.z;
      check(MachineControlModel.set(EditorMachineDocument.of(session), "j_z_left", 40.0, true),
        "drive j_z_left to 40mm");
      final zRightAfter = session.scene.object(BlueprintScene.objectId("z_right"))
        ?? throw Exception("Missing blueprint:z_right after drive");
      near(zRightAfter.z, zrZ0 + 0.040, "coupled z_right moved +0.040m in lockstep with j_z_left", 1e-4);

      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'coupled MuJoCo Play rebuild failed: ${sim.error}');
      for (_ in 0...10) sim.step();
      final snap = sim.capturePresentationSnapshot();
      final zLeftVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("z_left"));
      final zRightVis = snap.environment.find(p -> p.id == BlueprintScene.objectId("z_right"));
      check(zLeftVis != null && zRightVis != null, "MuJoCo snapshot publishes z_left and z_right");
      if (zRightVis != null) {
        near(zRightVis.position[2], zrZ0 + 0.040, "MuJoCo Play holds coupled z_right at +40mm", 0.005);
      }
      sim.clear();

      // 2. Step AssemblySimBridge directly on MuJoCo backend: driving j_z_left & j_gear_a moves coupled followers!
      final bpSession = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Missing blueprintAssembly");
      final bridge = AssemblySimBridge.fromModel(simModel, AssemblyBackend.Mujoco).unwrap();
      defer bridge.dispose();
      final converged = bridge.driveToTargetsAuthoring(["j_z_left" => 50.0, "j_gear_a" => 30.0], 400, 1e-3);
      check(converged, "MuJoCo coupled drivers converged");
      near(bridge.jointPositionAuthoring("j_z_left"), 50.0, "MuJoCo j_z_left settled at 50mm", 0.5);
      near(bridge.jointPositionAuthoring("j_z_right"), 50.0, "MuJoCo coupled j_z_right followed to 50mm", 0.5);
      near(bridge.jointPositionAuthoring("j_gear_a"), 30.0, "MuJoCo j_gear_a settled at 30deg", 0.5);
      near(bridge.jointPositionAuthoring("j_gear_b"), -60.0, "MuJoCo coupled j_gear_b followed at -2:1 to -60deg", 1.0);

      // 3. Multi-term CoreXY coupling in MuJoCo (AssemblySimBridge + MJCF tendon equality)!
      final coreXyAsm =
        'assembly "CoreXY MuJoCo" #corexy_mj {
  length_unit = "mm"
  use "blk" { component = "parts/axis-block" version = "1.0.0" }
  component "Base" #base { of = "blk" x = 0mm y = 0mm z = 0mm }
  component "X" #x_car { of = "blk" }
  component "Y" #y_car { of = "blk" }
  component "Belt A" #belt_a { of = "blk" }
  component "Belt B" #belt_b { of = "blk" }
  mate "X" #j_x { from = "base.left_z" to = "x_car.base" kind = "prismatic" axis = "x" min = 0mm max = 200mm value = 0mm }
  mate "Y" #j_y { from = "base.right_z" to = "y_car.base" kind = "prismatic" axis = "y" min = 0mm max = 200mm value = 0mm }
  mate "A" #j_a { from = "base.gear_a" to = "belt_a.base" kind = "prismatic" axis = "x" min = -400mm max = 400mm value = 0mm }
  mate "B" #j_b { from = "base.gear_b" to = "belt_b.base" kind = "prismatic" axis = "x" min = -400mm max = 400mm value = 0mm }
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
}';
      final xyEval = materia.project.authoring.ComponentAssembly.open(coreXyAsm, bpSession.registry).unwrap();
      final xyBridge = AssemblySimBridge.fromEvaluated(xyEval, bpSession.registry, AssemblyBackend.Mujoco).unwrap();
      defer xyBridge.dispose();
      final xyMjcf = AssemblyMjcf.emit(xyBridge.model).unwrap();
      _ = AssemblyMjcf.validate(xyBridge.model, xyMjcf).unwrap();
      check(xyMjcf.contains("<tendon>") && xyMjcf.contains("<equality>"), "CoreXY MJCF emits fixed tendon + equality");
      check(xyBridge.driveToTargetsAuthoring(["j_x" => 30.0, "j_y" => 10.0], 400, 1e-3),
        "CoreXY MuJoCo drivers converged");
      near(xyBridge.jointPositionAuthoring("j_a"), 40.0, "CoreXY MuJoCo j_a = 30 + 10 = 40mm", 0.5);
      near(xyBridge.jointPositionAuthoring("j_b"), 20.0, "CoreXY MuJoCo j_b = 30 - 10 = 20mm", 0.5);

      // 4. Stage-2 TopologyAnchor mate solving inside BlueprintAssemblySession (housing + bearing)!
      final housingSource =
        'part "Counterbored Housing" #cb_housing {
  param "height" #p_h { value = 30mm export = true min = 15 max = 60 }
  param "bore_x" #p_bx { value = 0mm export = true min = -25 max = 25 }
  param "cbore_depth" #p_cd { value = 7mm export = true min = 3 max = 18 }
  block "Stock" #b1 { x = 80mm y = 60mm z = param.height.value }
  hole "Bearing Pocket" #h_bore {
    target = #b1
    style = "counterbore"
    mode = "through-all"
    x = param.bore_x.value
    y = 0mm
    diameter = 14mm
    recess_diameter = 22.02mm
    recess_depth = param.cbore_depth.value
    face_axis = [0, 0, 1]
    face_position = "max"
  }
  port "bore_axis" #p_axis { kind = "cadkit.axis" anchor = "axis" feature = #h_bore selector = "cylinder:max_radius" }
  port "seat_face" #p_seat { kind = "cadkit.frame" anchor = "face" feature = #h_bore selector = "aligned:min:+z" }
}';
      final stepFile = Path.of(dir).join("608-topo.step").toString();
      final stepSha = exportTestBearingStep(stepFile);
      final topoBearingSource =
        'part "608 Bearing Topo" #brg_topo {
  import "Bearing Body" #imp {
    asset = "supplier/bearings/608-topo.step"
    sha256 = "$stepSha"
    format = "step"
  }
  port "outer_axis" #p_outer { kind = "cadkit.axis" anchor = "axis" selector = "cylinder:max_radius" }
  port "bottom_face" #p_bot { kind = "cadkit.frame" anchor = "face" selector = "max:-z" }
}';
      Files.writeText(Path.of(partsDir).join("cb-housing.part.hxon").toString(), housingSource).unwrap();
      Files.writeText(Path.of(partsDir).join("bearing-topo.part.hxon").toString(), topoBearingSource).unwrap();

      final topoReg = BlueprintAssemblySession.discoverRegistry([], partsDir, null, "parts").unwrap();
      final topoStore = materia.cad.parametric.AssetStore.fromMap(["supplier/bearings/608-topo.step" => stepFile]);
      defer topoStore.close();

      final topoAsm =
        'assembly "Stage-2 Topology Session" #topo_sess {
  length_unit = "mm"
  use "housing" { component = "parts/cb-housing" version = "1.0.0" }
  use "bearing" { component = "parts/bearing-topo" version = "1.0.0" }
  component "Housing" #housing { of = "housing" grounded = true x = 10mm y = 0mm z = 0mm }
  component "Bearing" #bearing { of = "bearing" grounded = false x = 100mm y = 50mm z = 50mm }
  mate "Coax" #m_coax { from = "housing.bore_axis" to = "bearing.outer_axis" kind = "coaxial" }
  mate "Seat" #m_seat { from = "housing.seat_face" to = "bearing.bottom_face" kind = "planar" align = "face_to_face" }
}';
      final topoSession = BlueprintAssemblySession();
      defer topoSession.dispose();
      final openedTopo = topoSession.open(topoAsm, topoReg, topoStore).unwrap();
      check(openedTopo.pendingTopologyMates.length == 0,
        "BlueprintAssemblySession auto-resolves Stage-2 topology mates");
      final p0 = openedTopo.occurrence("bearing")?.pose ?? throw Exception("Missing bearing pose");
      near(p0.ox, 10.0, "Stage-2 session bearing X=10", 1e-3);
      near(p0.oz, 23.0, "Stage-2 session bearing Z=23", 1e-3);

      // Edit cbore_depth and bore_x -> bearing follows automatically and undo restores cleanly!
      check(topoSession.setInput("housing", "cbore_depth", Units.lengthMm(12.0)).unwrap(), "edit cbore_depth");
      check(topoSession.setInput("housing", "bore_x", Units.lengthMm(15.0)).unwrap(), "edit bore_x");
      final p1 = topoSession.occurrence("bearing")?.pose ?? throw Exception("Missing moved bearing pose");
      near(p1.ox, 25.0, "Stage-2 edited bearing X=25", 1e-3);
      near(p1.oz, 18.0, "Stage-2 edited bearing Z=18", 1e-3);

      check(topoSession.undo().unwrap(), "undo bore_x edit");
      final pUndo = topoSession.occurrence("bearing")?.pose ?? throw Exception("Missing undone bearing pose");
      near(pUndo.ox, 10.0, "Stage-2 undone bearing X=10", 1e-3);
      near(pUndo.oz, 18.0, "Stage-2 undone bearing Z=18", 1e-3);
    }

    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Coupled MuJoCo + Stage-2 topology native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  static function inferredJointsMujocoPlayModeAndLiveConstrainedDrag():Void {
    final baselineCounts = CadKit.resourceCountsGetChecked();
    {
      scoped var temp = TempDir.create("materia-m3-drag-infer").unwrap();
      final dir = Files.canonical(temp.path).unwrap().toString();
      final partsDir = Path.of(dir).join("parts").toString();
      Files.createDirectory(partsDir).unwrap();

      final housingPart =
        'part "Bearing And Rail Housing" #m3_housing {
  block "Base" #b1 { x = 160mm y = 120mm z = 20mm }
  port "bore" #p_bore { kind = "cadkit.axis" anchor = "datum" x = 25mm y = -15mm z = 20mm }
  port "seat" #p_seat { kind = "cadkit.frame" anchor = "datum" x = 25mm y = -15mm z = 20mm }
  port "rail_top" #p_rtop { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 20mm }
  port "rail_side" #p_rside { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 35mm z = 20mm axis = [0, 1, 0] }
}';
      final bearingPart =
        'part "Seated Rotor" #m3_bearing {
  cylinder "Hub" #c1 { radius = 16mm from = 0mm to = 10mm }
  port "shaft" #p_shaft { kind = "cadkit.axis" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  port "flange" #p_flange { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
}';
      final carriagePart =
        'part "Rail Carriage" #m3_carriage {
  block "Block" #b1 { x = 30mm y = 24mm z = 14mm }
  port "bottom" #p_bot { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm }
  port "side" #p_side { kind = "cadkit.frame" anchor = "datum" x = 0mm y = 0mm z = 0mm axis = [0, 1, 0] }
}';
      Files.writeText(Path.of(partsDir).join("housing.part.hxon").toString(), housingPart).unwrap();
      Files.writeText(Path.of(partsDir).join("bearing.part.hxon").toString(), bearingPart).unwrap();
      Files.writeText(Path.of(partsDir).join("carriage.part.hxon").toString(), carriagePart).unwrap();

      final asmSource =
        'assembly "Inferred Bearing And Carriage" #m3_cell {
  length_unit = "mm"
  use "housing" { component = "parts/housing" version = "1.0.0" }
  use "bearing" { component = "parts/bearing" version = "1.0.0" }
  use "carriage" { component = "parts/carriage" version = "1.0.0" }

  component "Housing" #housing { of = "housing" grounded = true x = 0mm y = 0mm z = 0mm }
  component "Bearing" #bearing { of = "bearing" }
  component "Carriage" #carriage { of = "carriage" }

  mate "Bore Coaxial" #m_bore { from = "housing.bore" to = "bearing.shaft" kind = "coaxial" }
  mate "Seat Planar" #m_seat { from = "housing.seat" to = "bearing.flange" kind = "planar" align = "face_to_face" }
  mate "Rail Top" #m_rtop { from = "housing.rail_top" to = "carriage.bottom" kind = "planar" align = "coincident" }
  mate "Rail Side" #m_rside { from = "housing.rail_side" to = "carriage.side" kind = "planar" align = "coincident" }
}';
      final asmPath = Path.of(dir).join("m3-cell.assembly.hxon").toString();
      Files.writeText(asmPath, asmSource).unwrap();

      // 1. Open in ProjectDocumentSession -> verify BlueprintSimulationBridge + MuJoCo Play Mode!
      final session = ProjectDocumentSession(false);
      defer session.dispose();
      session.open(asmPath);

      final bpSession = session.extensions.get(BlueprintAssemblySession.DOC_KEY)
        ?? throw Exception("Missing blueprintAssembly");
      final opened = bpSession.evaluated() ?? throw Exception("Missing evaluated assembly");
      check(opened.inferredJoints.length == 2,
        'expected 2 inferred joints, got ${opened.inferredJoints.length}');

      final simModel = BlueprintAssemblyController.simModelOf(session)
        ?? throw Exception("Missing blueprintSimModel");
      check(simModel.actuatedJoints.length == 2,
        'expected 2 actuated joints projected from geometric mates, got ${simModel.actuatedJoints.length}');
      final revSpec = simModel.joint("bearing") ?? throw Exception("Missing inferred revolute joint for bearing");
      final prisSpec = simModel.joint("carriage") ?? throw Exception("Missing inferred prismatic joint for carriage");
      check(revSpec.kind == materia.sim.assembly.AssemblySimModel.AssemblyJointKind.Revolute,
        "bearing inferred as Revolute in AssemblySimModel");
      check(prisSpec.kind == materia.sim.assembly.AssemblySimModel.AssemblyJointKind.Prismatic,
        "carriage inferred as Prismatic in AssemblySimModel");

      final mjcfXml = AssemblyMjcf.emit(simModel).unwrap();
      _ = AssemblyMjcf.validate(simModel, mjcfXml).unwrap();
      check(mjcfXml.contains('type="hinge"') && mjcfXml.contains('type="slide"'),
        "MJCF emits both inferred hinge and slide joints");

      // Step inferred joints live in MuJoCo via AssemblySimBridge!
      final bridge = AssemblySimBridge.fromModel(simModel, AssemblyBackend.Mujoco).unwrap();
      defer bridge.dispose();
      final movedInSim = bridge.driveToTargetsAuthoring([revSpec.id => 90.0, prisSpec.id => 45.0], 400, 1e-3);
      check(movedInSim, "MuJoCo stepped inferred revolute & prismatic joints cleanly");
      near(bridge.jointPositionAuthoring(revSpec.id), 90.0, "MuJoCo inferred bearing spun to 90deg", 1.5);
      near(bridge.jointPositionAuthoring(prisSpec.id), 45.0, "MuJoCo inferred carriage slid to 45mm", 1.0);

      // Verify ApplicationSimulation (MuJoCo Play Mode) builds and steps cleanly!
      final world = RobotWorld();
      defer world.close();
      final sim = ApplicationSimulation(world, ApplicationSimulation.MUJOCO,
        plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
      defer sim.dispose();
      check(sim.rebuild(SensorConfiguration.of(session), session.scene,
        Present.of(session.extensions.get(SimulationHostServices.PROJECT))),
        'Inferred-joint MuJoCo Play rebuild failed: ${sim.error}');
      for (_ in 0...10) sim.step();
      final snap = sim.capturePresentationSnapshot();
      check(snap.environment.exists(p -> p.id == BlueprintScene.objectId("bearing"))
        && snap.environment.exists(p -> p.id == BlueprintScene.objectId("carriage")),
        "MuJoCo Play Mode snapshot publishes inferred bearing and carriage");
      sim.clear();

      // 2. Live constrained viewport drag in BlueprintAssemblySession: preview -> cancel -> drag -> commit -> undo!
      final compileCountBefore = bpSession.compileCount;
      final bearingPose0 = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing bearing rest pose");
      final rim0 = bearingPose0.transformPoint(30.0, 0.0, 0.0);

      // Drag + cancel restores exact pre-drag pose with 0 OCCT recompiles
      check(bpSession.beginConstrainedDrag("bearing", rim0.x, rim0.y, rim0.z).unwrap(), "begin bearing drag");
      check(bpSession.constrainedDragActive, "constrainedDragActive true");
      final cancelStep = bpSession.updateConstrainedDrag(25.0, -15.0 + 30.0, 20.0 + 18.0).unwrap();
      check(cancelStep.converged && cancelStep.maxPositionError < 1e-3,
        'bearing drag converged with < 1e-3mm drift (err=${cancelStep.maxPositionError})');
      check(bpSession.compileCount == compileCountBefore, "live drag performs 0 OCCT recompilations");
      bpSession.cancelConstrainedDrag();
      check(!bpSession.constrainedDragActive, "cancelConstrainedDrag clears active flag");
      final bearingCanceled = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing canceled bearing pose");
      check(bearingCanceled.positionError(bearingPose0) < 1e-6
        && bearingCanceled.rotationErrorRad(bearingPose0) < 1e-6,
        "cancelConstrainedDrag restored exact pre-drag bearing pose");

      // Drag + commit + undo + redo on bearing!
      check(bpSession.beginConstrainedDrag("bearing", rim0.x, rim0.y, rim0.z).unwrap(), "begin committed bearing drag");
      _ = bpSession.updateConstrainedDrag(25.0 + 15.0, -15.0 + 25.0, 20.0 + 10.0).unwrap();
      final dragFinal = bpSession.updateConstrainedDrag(25.0, -15.0 + 30.0, 20.0 + 10.0).unwrap();
      check(dragFinal.converged && dragFinal.maxPositionError < 1e-3,
        "bearing committed drag converged with < 1e-3mm drift");
      final bearingDragged = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing dragged bearing pose");
      near(bearingDragged.ox, 25.0, "dragged bearing stayed on bore X=25", 1e-3);
      near(bearingDragged.oy, -15.0, "dragged bearing stayed on bore Y=-15", 1e-3);
      near(bearingDragged.oz, 20.0, "dragged bearing stayed on seat Z=20", 1e-3);
      check(bearingDragged.rotationErrorRad(bearingPose0) > 0.5, "dragged bearing rotated significantly");

      check(bpSession.commitConstrainedDrag().unwrap(), "commitConstrainedDrag returned changed=true");
      check(!bpSession.constrainedDragActive, "commitConstrainedDrag clears active flag");
      check(bpSession.compileCount == compileCountBefore,
        "commitConstrainedDrag reused cached OCCT solids (0 recompilations)");
      final bearingCommitted = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing committed bearing pose");
      check(bearingCommitted.positionError(bearingDragged) < 1e-3
        && bearingCommitted.rotationErrorRad(bearingDragged) < 1e-3,
        "committed bearing preserved exact dragged orientation and bore position");
      check((bpSession.evaluated()?.inferredJoints?.length ?? 0) == 2,
        "inferred joints preserved after constrained drag commit");

      check(bpSession.undo().unwrap(), "undo constrained drag");
      final bearingUndone = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing undone bearing pose");
      check(bearingUndone.positionError(bearingPose0) < 1e-3
        && bearingUndone.rotationErrorRad(bearingPose0) < 1e-3,
        "undo restored pre-drag bearing pose");

      check(bpSession.redo().unwrap(), "redo constrained drag");
      final bearingRedone = (bpSession.evaluated()?.occurrence("bearing")?.pose)
        ?? throw Exception("Missing redone bearing pose");
      check(bearingRedone.positionError(bearingDragged) < 1e-3
        && bearingRedone.rotationErrorRad(bearingDragged) < 1e-3,
        "redo restored committed dragged bearing pose");

      // Drag + commit + undo on carriage (2x planar -> pure X slide)!
      final carPose0 = (bpSession.evaluated()?.occurrence("carriage")?.pose)
        ?? throw Exception("Missing carriage rest pose");
      check(bpSession.beginConstrainedDrag("carriage", carPose0.ox, carPose0.oy, carPose0.oz).unwrap(),
        "begin carriage drag");
      final carStep = bpSession.updateConstrainedDrag(carPose0.ox + 50.0, carPose0.oy + 20.0, carPose0.oz + 15.0)
        .unwrap();
      check(carStep.converged && carStep.maxPositionError < 1e-3, "carriage drag converged with < 1e-3mm drift");
      check(bpSession.commitConstrainedDrag().unwrap(), "commit carriage drag");
      final carCommitted = (bpSession.evaluated()?.occurrence("carriage")?.pose)
        ?? throw Exception("Missing committed carriage pose");
      near(carCommitted.ox, carPose0.ox + 50.0, "carriage slid +50mm along X", 1e-2);
      near(carCommitted.oy, 35.0, "carriage stayed on Y=35 side plane", 1e-3);
      near(carCommitted.oz, 20.0, "carriage stayed on Z=20 top plane", 1e-3);
      check(bpSession.undo().unwrap(), "undo carriage drag");
      final carUndone = (bpSession.evaluated()?.occurrence("carriage")?.pose)
        ?? throw Exception("Missing undone carriage pose");
      check(carUndone.positionError(carPose0) < 1e-3, "undo restored carriage pose");
      check(bpSession.compileCount == compileCountBefore, "total OCCT recompiles during drag/commit/undo == 0");
    }

    final postCounts = CadKit.resourceCountsGetChecked();
    check(postCounts.get_shapeCount() == baselineCounts.get_shapeCount()
      && postCounts.get_meshCount() == baselineCounts.get_meshCount()
      && postCounts.get_operationCount() == baselineCounts.get_operationCount(),
      'Inferred joints + live constrained drag native leak: shapes ${baselineCounts.get_shapeCount()}->${postCounts.get_shapeCount()}, '
      + 'meshes ${baselineCounts.get_meshCount()}->${postCounts.get_meshCount()}, '
      + 'ops ${baselineCounts.get_operationCount()}->${postCounts.get_operationCount()}');
  }

  public static function run():Void {
    liveProjectDocumentSessionAndInspector();
    structuralEditsLiveSceneAndUndoRedo();
    lockfileCaptureDriftUpgradeRollbackAndBomPanel();
    openAllTwentyAdr006Machines();
    adr006MachineControlAndPlaySimulation();
    adr006RevoluteAndCompiledBoundsPlaySimulation();
    externalHxonFileWatcherHotReload();
    liveKinematicJointSlidersAndCommitOnRealMachines();
    jointGizmo3dPrismaticAndRevoluteDrag();
    liveIntegrityClashAndFloatingMateHighlights();
    manifoldLiveDragFastPreviewAndOcctPromotion();
    viewportDimensionHandleDragManifoldPreviewAndCommit();
    productionExportsStepStlBomAndMjcfRoundTrip();
    subAssemblyOcctChildDedupAndDocumentSwitchCache();
    liveJointDragClashDetectionAndClearanceFeedback();
    liveDesktop2dMechanicalDrawingsDock();
    projectDesignVariantAndAttachedContributorsLifecycle();
    declarativeJobsPlayModeAndMujocoExecution();
    roboticMissionsAndPressBrakePlayModeAndMujocoExecution();
    projectVariantSwitchingAndUnifiedCapabilities();
    desktopVariantSwitcherAndJobInspectorPanel();
    desktopExportActiveJobCamAndPanelStatus();
    coupledJointsMujocoPlayModeAndStage2TopologyMates();
    inferredJointsMujocoPlayModeAndLiveConstrainedDrag();
  }
}
