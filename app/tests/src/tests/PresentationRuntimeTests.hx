package tests;

import app.Present;
import app.project.ProjectArtifactLoader;
import app.project.ProjectDocumentSession;
import app.ui.EditorPerspectiveViewport;
import haxeon.ui.core.Dependencies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.presentation.AssemblyPresentation;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import projectkit.presentation.PresentationEdits;
import std.json.Json;
import std.reactive.ReactiveRuntime;
import std.wire.JsonWire;

@:access(app.ui.EditorPerspectiveViewport) class PresentationRuntimeTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function signature(frame:projectkit.presentation.PresentationEvaluator.PresentationFrame):String {
    var ids = [for (id in frame.poses.keys()) id];
    std.Comparison.sort(ids);
    return [for (id in ids) {
      var pose = frame.poses.get(id);
      if (pose == null) throw "Missing display pose";
      id + ":" + JsonWire.encode(pose) + ":" + '${frame.visibility.get(id)}';
    }].join("|") + ":" + JsonWire.encode(frame.sections) + ":" + frame.highlight.join(",") + ":" + frame.evidence + ":"
      + (frame.activeStep?.id ?? "") + ":" + JsonWire.encode(frame.camera) + ":" + frame.view;
  }
  static function rejected(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }
  public static function runSuite():Void {
    checks = 0;
    TestEventRuntime.withEvents(events -> {
      run(events);
    });
    println('Presentation runtime: $checks checks passed');
  }
  public static function main():Int {
    try {
      TestEventRuntime.withEvents(events -> {
        run(events);
        for (path in std.process.Environment.arguments()) PresentationArtifactInvariantTests.run(path, events);
      });
      println('Presentation runtime: $checks checks passed');
      return 0;
    } catch (error:Exception) {
      println('Presentation runtime failed: $error');
      println(std.StackTrace.toString(std.StackTrace.exceptionStack()));
      return 1;
    }
  }
  /** The presentation checks on the entry's event runtime, which `main` starts once for every check it runs. */
  static function run(events:haxeon.platform.event.EventPump):Void {
    var rawCap = new NativeKitSceneRender.nkscene_render_pick_result();
    rawCap.set_subelement(0x80000003);
    var capHit = @:privateAccess new nativekit.scene.PickResult(rawCap);
    check(capHit.capPlane() == 3 && capHit.subelement() < 0 && (capHit.subelement() & 0x40000000) == 0,
      "A cap pick carries its plane and cannot be mistaken for a face or CAD edge");
    var assembly = new machinekit.assembly.MachineAssembly();
    var block = machinekit.tooling.ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: 10, depth: 10, height: 10}, "steel");
    assembly.addComponent("base", block, AssemblyFrames.identity());
    assembly.addComponent("cover", block, AssemblyFrames.translation(30, 0, 0));
    assembly.addMemberConnector("base", "guide", AssemblyFrames.translation(30, 0, 0));
    assembly.addMate("open", "prismatic", "base", "guide", "cover", "mount");
    var artifact = machinekit.assembly.AssemblyPreview.scene(assembly, "presentation-test");
    var definition = artifact.assemblyDefinition;
    if (definition == null) throw "Missing assembly definition";
    var record = projectkit.presentation.Presentations.assembled(definition);
    record.views.push(new materia.presentation.AssemblyPresentation.PresentationView("inside", "See inside",
      record.views[0].camera,
      [{select: {occurrence: "cover", subtree: false}, mode: Transparent}],
      [{occurrence: null, point: new AssemblyVector(5, 5, 5), normal: new AssemblyVector(1, 1, 1)}],
      0, Generated("test")));
    record.explode = [{
      select: {occurrence: "cover", subtree: false},
      direction: new AssemblyVector(0, 0, 1),
      distance: 50,
      stage: 1
    }];
    var select:PartSelector = {occurrence: "cover", subtree: false};
    var motion:PresentationMotion = {
      path: [new AssemblyVector(0, 0, 0), new AssemblyVector(0, 0, 50)],
      evidence: Illustrative
    };
    record.procedures = [{
      id: "service",
      label: "Cover service",
      kind: Service,
      start: Assembled,
      source: Generated("test"),
      steps: [
        {
          id: "open",
          title: "Open guide",
          instruction: "Open the guide.",
          highlight: [select],
          action: SetJoints([{joint: "open", value: 5}])
        },
        {
          id: "remove",
          title: "Remove cover",
          instruction: "Withdraw the cover.",
          view: "inside",
          highlight: [select],
          action: Remove(select, motion)
        },
        {
          id: "install",
          title: "Install cover",
          instruction: "Install the cover.",
          highlight: [select],
          action: Install(select, motion)
        }
      ]
    }];
    artifact.presentation = record;
    var dir =
      projectkit.scene.RepositoryFiles.resolve("build/presentation-" + std.random.Random.fromEntropy().int(100000000));
    std.fs.Files.createDirectory(dir).unwrap();
    var source = std.fs.Files.canonical(dir).unwrap().toString() + "/assembly.mtrg";
    std.fs.Files.write(source, SceneArtifact.encode(artifact)).unwrap();
    var session = new ProjectDocumentSession(false);
    session.openGeneratedProject(new ProjectArtifactLoader().load(std.fs.Files.read(source).unwrap()), source);
    var host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    var viewport = new EditorPerspectiveViewport("presentation-test", session.scene, host);
    var dock = new EditorPerspectiveViewport("presentation-dock-test", session.scene, host);
    // Builds a viewport's body as a frame would, each in a context of its own: one build places a viewport once.
    function build(view:EditorPerspectiveViewport):Void {
      var ui = new haxeon.ui.core.UiContext(null, TestPaths.hostFonts());
      ui.buildContext.build(view.view());
      ui.dispose();
    }
    function bind(view:EditorPerspectiveViewport, readOnly:Bool = false):Void {
      view.setPresentation(session.presentation,
        session.projectAssemblyDefinition,
        session.presentationCenters(),
        session.assemblyUnitMetres(),
        readOnly);
      view.solvePresentationJoints = session.presentationJointPoses;
      view.preparePresentationFrame();
    }
    bind(viewport);
    bind(dock, true);
    var trackedReads = new Dependencies();
    var firstPrepared = viewport.presentationFrame();
    var firstSerial = viewport.presentationFrameSerial;
    viewport.selectPresentationView("inside");
    ReactiveRuntime.withTracking(trackedReads, () -> {
      check(viewport.presentationFrame() == firstPrepared,
        "Tracked readers retain the prepared snapshot until the update phase");
      viewport.presentationKey();
      viewport.sectionActive();
      build(viewport);
    });
    check(viewport.presentationFrameSerial == firstSerial,
      "Tracked builds and getters never evaluate or publish presentation state");
    trackedReads.markClean();
    viewport.preparePresentationFrame();
    var publishedFrame = viewport.presentationFrame();
    check(trackedReads.dirty && publishedFrame != null && publishedFrame.view == "inside",
      "Owner preparation publishes a new snapshot and invalidates tracked consumers");
    var changedSerial = viewport.presentationFrameSerial;
    viewport.preparePresentationFrame();
    check(viewport.presentationFrameSerial == changedSerial,
      "Unchanged preparation reuses the published presentation frame");
    viewport.resetPresentation();
    viewport.preparePresentationFrame();
    var originalDefinition = AssemblyDefinitionCodec.encode(definition);
    var state = session.projectAssemblyState;
    if (state == null) throw "Missing engineering state";
    var originalState = AssemblyDefinitionCodec.encodeState(definition, state);
    var originalMates = CanonicalJson.write(session.assemblyMates.solve(definition, state).result);
    var originalScene = CanonicalJson.write(session.scene.records());
    var collision = new app.project.SceneCollision(() -> new collisionkit.native.NativeCollisionWorld());
    var originalPairs = collision.query(session.scene, session, 0.01);
    var originalCollisionKey = @:privateAccess app.project.SceneCollision.keyOf(session.scene, session);
    var originalArtifact = SceneArtifact.encode(artifact);
    var originalBom = CanonicalJson.write(assembly.billOfMaterials().lines());
    var controller = viewport.presentation;
    if (controller == null) throw "Missing controller";
    viewport.preparePresentationFrame();
    var fresh = viewport.presentationFrame();
    if (fresh == null) throw "Missing frame";
    var expected = signature(fresh);
    var initialPaintKey = viewport.presentationKey();
    viewport.selectPresentationView("inside");
    viewport.preparePresentationFrame();
    var selectedPaintKey = viewport.presentationKey();
    check(selectedPaintKey != initialPaintKey && viewport.presentationKey() == selectedPaintKey,
      "Replacing the presentation cursor invalidates the render once");
    var view = new nativekit.scene.SceneView();
    viewport.sectionView(view);
    check(view.materialOverrideCount() == 1 && view.clipPlaneCount() == 1,
      "Typed visibility and general section planes reach the view");
    var independent = dock.presentation;
    if (independent == null) throw "Missing dock controller";
    check(independent.cursor.view == "assembled", "Dock cursor is independent from main viewport");
    controller.setExplode(1);
    viewport.preparePresentationFrame();
    var moved = viewport.presentationFrame();
    if (moved == null) throw "Missing exploded frame";
    var cover = moved.poses.get("cover");
    if (cover == null) throw "Missing cover";
    check(cover.z == 50, "Display transforms derive from the cursor");
    viewport.selectPresentationView("assembled");
    viewport.setPresentationExplode(1);
    viewport.preparePresentationFrame();
    viewport.updateViewportSize(800, 600);
    viewport.camera.frame(0.03, 0, 0.05, 0.03, 0.02, 0.02, 800 / 600);
    var target = viewport.camera.project(0.032, 0.002, 0.052, 800, 600);
    if (target == null) throw "Exploded pick target is behind the camera";
    check(viewport.pick(target.x, target.y) == "project:cover", "Picking uses the exploded display transform");
    viewport.setSimulationState(true, [], 1);
    viewport.preparePresentationFrame();
    dock.setSimulationState(true, [], 1);
    dock.preparePresentationFrame();
    var simulationSerial = viewport.presentationFrameSerial, inspectionSerial = dock.presentationFrameSerial;
    ReactiveRuntime.withTracking(new Dependencies(), () -> {
      viewport.presentationFrame();
      viewport.presentationKey();
      build(viewport);
      dock.presentationFrame();
      dock.presentationKey();
      build(dock);
    });
    check(viewport.presentationFrameSerial == simulationSerial && dock.presentationFrameSerial == inspectionSerial,
      "Simulation and inspection retained builds only consume their prepared snapshots");
    dock.setSimulationState(false, [], 2);
    dock.preparePresentationFrame();
    check(!viewport.presentationControlsEnabled(), "Simulation disables presentation controls");
    viewport.setPresentationExplode(0.25);
    check(controller.cursor.explode == 1, "Disabled explode edits cannot change the cursor");
    viewport.setSimulationState(false, [], 2);
    viewport.selectPresentationProcedure("service");
    controller.next(false);
    viewport.preparePresentationFrame();
    var opened = viewport.presentationFrame();
    if (opened == null) throw "Missing procedure frame";
    var jaw = opened.poses.get("cover");
    if (jaw == null) throw "Missing procedure cover pose";
    check(jaw.y == 5, "SetJoints evaluates an independent display kinematic state");
    var stepOne = signature(opened), highlightView = new nativekit.scene.SceneView();
    viewport.sectionView(highlightView);
    check(highlightView.diagnosticTintValues().length > 0 && opened.evidence == "Illustrative"
      && opened.view == "inside",
      "Active movement uses its referenced view, highlights its part and reports its evidence");
    controller.next(false);
    controller.next(false);
    controller.previous();
    controller.previous();
    viewport.preparePresentationFrame();
    var previous = viewport.presentationFrame();
    if (previous == null) throw "Missing Previous frame";
    check(signature(previous) == stepOne, "Next twice then Previous twice reproduces the same procedure frame");
    controller.restart();
    controller.next(false);
    viewport.preparePresentationFrame();
    var restarted = viewport.presentationFrame();
    if (restarted == null) throw "Missing Restart frame";
    check(signature(restarted) == stepOne, "Restart and Next reproduce the same step");
    viewport.preparePresentationFrame();
    check(viewport.presentationCameraView == "inside", "An explicit step view applies its camera");
    viewport.camera.setAngle(0.7, 0.4);
    viewport.camera.setTarget(0.12, 0.23, 0.34, 0.56);
    function cameraPose():String return [
      viewport.camera.targetX,
      viewport.camera.targetY,
      viewport.camera.targetZ,
      viewport.camera.distance,
      viewport.camera.yaw,
      viewport.camera.pitch
    ].join(":");
    var inspectionCamera = cameraPose();
    viewport.nextPresentationStep();
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Next preserves the user's camera when the view is unchanged");
    viewport.advancePresentation(0.3);
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Moving geometry does not drag a framed camera");
    viewport.preparePresentationFrame();
    var halfway = viewport.presentationFrame();
    if (halfway == null) throw "Missing animated frame";
    var traveling = halfway.poses.get("cover");
    if (traveling == null) throw "Missing traveling cover";
    check(controller.animating && Math.abs(traveling.z - 25) < 1e-8, "Next animates along the stored movement path");
    viewport.advancePresentation(0.3);
    check(!controller.animating && controller.cursor.step == 2, "Animation completes into the folded next step");
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Animation completion preserves the camera as parts disappear");
    viewport.previousPresentationStep();
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Previous preserves the camera within the same view");
    viewport.restartPresentationProcedure();
    viewport.preparePresentationFrame();
    check(viewport.presentationCameraView == "assembled", "Restart applies a different referenced view");

    viewport.resetPresentation();
    viewport.preparePresentationFrame();
    var reset = viewport.presentationFrame();
    if (reset == null) throw "Missing reset frame";
    check(signature(reset) == expected, "Reset yields the fresh-open frame after view and explode changes");
    check(AssemblyDefinitionCodec.encode(definition) == originalDefinition
      && AssemblyDefinitionCodec.encodeState(definition,
      state) == originalState,
      "View changes leave assembly definition and state byte-identical");
    check(CanonicalJson.write(session.assemblyMates.solve(definition, state).result) == originalMates,
      "Presentation preserves the mate solve result");
    check(CanonicalJson.write(session.scene.records()) == originalScene
      && SceneArtifact.encode(artifact).compare(originalArtifact) == 0,
      "View changes preserve engineering scene records, collision inputs and source artifact");
    check((@:privateAccess app.project.SceneCollision.keyOf(session.scene, session)) == originalCollisionKey
      && collision.query(session.scene,
      session,
      0.01) == originalPairs,
      "Presentation preserves collision broadphase input and cached engineering query");
    check(CanonicalJson.write(assembly.billOfMaterials().lines()) == originalBom,
      "Presentation preserves the exported engineering BOM");
    check(session.document.history.undoCount == 0, "Cursor changes create no document edits");
    PresentationExportInvariantTests.run(session, assembly, viewport, dir);
    viewport.selectPresentationView("inside");
    var authored = viewport.capturePresentationView("authored-section", "Saved section");
    session.savePresentationView(authored);
    bind(viewport);
    viewport.selectPresentationView(authored.id);
    check(session.document.history.undoCount == 1, "Saving a view creates one undoable document edit");
    session.document.undo();
    var undone = session.presentation;
    check(undone != null && undone.views.length == 2, "Undo removes the authored view");
    session.document.redo();
    var authoredProcedure:Procedure = JsonWire.decode<Procedure>(JsonWire.encode(record.procedures[0])).unwrap();
    authoredProcedure.id = "authored-service";
    authoredProcedure.source = Authored;
    session.savePresentationProcedure(authoredProcedure);
    check(session.document.history.undoCount == 2, "Saving a procedure creates one undoable document edit");
    var bad:Procedure = JsonWire.decode<Procedure>(JsonWire.encode(authoredProcedure)).unwrap();
    bad.steps[1].action = Remove(select,
      {path: motion.path, evidence: Checked("invented", Passed, "geometry", "claim")});
    check(rejected(() -> session.savePresentationProcedure(bad)), "Authored procedures cannot claim checked evidence");
    var saved = dir + "/saved.materia";
    session.save(saved);
    var savedProject = app.project.SceneCodec.decodeProject(std.fs.Files.readText(saved).unwrap());
    if (savedProject == null || savedProject.presentation == null) throw "Missing saved authored entries";
    var edits = PresentationEdits.decode(savedProject.presentation);
    check(edits.views.length == 1 && (switch (edits.views[0].source) {
      case Authored: true;
      default: false;
    }), "Only authored entries are saved");
    check(edits.procedures.length == 1 && (switch (edits.procedures[0].source) {
      case Authored: true;
      default: false;
    }),
      "Authored procedure survives document encoding");
    var first = PresentationEdits.encode(edits), firstDocument = std.fs.Files.readText(saved).unwrap();
    session.open(saved);
    bind(viewport);
    var reopened = session.presentation;
    if (reopened == null) throw "Missing reopened presentation";
    check(reopened.procedures.length == 2, "Generated and authored procedures survive save and reopen");
    check(reopened.views.length == 3 && reopened.views[2].sections.length == 1,
      "Authored section survives save and reopen");
    var reopenedController = viewport.presentation;
    if (reopenedController == null) throw "Missing reopened controller";
    check(reopenedController.cursor.view == "assembled" && reopenedController.cursor.procedure == null,
      "Reopen resets the session cursor");
    session.save(saved);
    var second = app.project.SceneCodec.decodeProject(std.fs.Files.readText(saved).unwrap());
    if (second == null || second.presentation == null) throw "Missing resaved entries";
    check(second.presentation == first, "Authored entries re-encode byte-identically");
    check(std.fs.Files.readText(saved).unwrap() == firstDocument,
      "The complete saved document re-encodes byte-identically");
    edits.views[0].visibility = [{select: {occurrence: "renamed", subtree: false}, mode: Hidden}];
    check(rejected(() -> PresentationEdits.merge(Present.of(definition), record, edits)),
      "Renamed occurrence fails authored validation");
    check(rejected(() -> SceneArtifact.decodeProject(Json.parse('{"dynamicParts":[],"motions":[],"initialView":{"yaw":0,"pitch":0}}')
      .unwrap())),
      "Old project camera fields are rejected");
    check(rejected(() -> SceneArtifact.decodeProject(Json.parse('{"dynamicParts":[],"motions":[],"inspectionCameras":[]}')
      .unwrap())),
      "Old camera arrays are rejected");
    offsetSelectionDismissal(session, host);
    bind(viewport);
    var offsetHistory = session.document.history.undoCount,
      offsetState = AssemblyDefinitionCodec.encodeState(definition,
        Present.of(session.projectAssemblyState));
    check(viewport.beginPresentationOffsetEdit("project:cover", offset -> session.savePresentationOffset(offset)),
      "Offset gizmo starts on an assembly occurrence");
    @:privateAccess viewport.previewPresentationOffset(75);
    check(session.document.history.undoCount == offsetHistory && AssemblyDefinitionCodec.encodeState(definition,
      Present.of(session.projectAssemblyState)) == offsetState,
      "Offset preview preserves engineering state and history");
    bind(viewport);
    check(viewport.presentationOffsetEditing(), "An ordinary editor rebind preserves the active offset preview");
    viewport.cancelPresentationOffsetEdit();
    check(session.document.history.undoCount == offsetHistory, "Cancelling the gizmo records no edit");
    viewport.beginPresentationOffsetEdit("project:cover", offset -> session.savePresentationOffset(offset));
    viewport.setSimulationState(true, [], 1);
    check(!viewport.presentationOffsetEditing() && session.document.history.undoCount == offsetHistory,
      "Simulation cancels an offset preview without recording it");
    check(!viewport.beginPresentationOffsetEdit("project:cover", offset -> session.savePresentationOffset(offset)),
      "Simulation disables offset authoring");
    viewport.setSimulationState(false, [], 2);
    viewport.beginPresentationOffsetEdit("project:cover", offset -> session.savePresentationOffset(offset));
    @:privateAccess viewport.previewPresentationOffset(75);
    @:privateAccess viewport.finishPresentationOffsetEdit(true);
    var edited = session.presentation;
    if (edited == null) throw "Missing authored offset";
    check(session.document.history.undoCount == offsetHistory + 1
      && edited.explode.count(offset -> offset.select.occurrence == "cover") == 1,
      "Offset commit replaces the generated offset as one undoable edit");
    check(edited.explode.filter(offset -> offset.select.occurrence == "cover")[0].distance == 75
      && record.explode[0].distance != 75,
      "Authored offset leaves generated data unchanged");
    session.document.undo();
    check(session.presentation == reopened, "Undo restores the original presentation");
    session.document.redo();
    session.save(saved);
    session.open(saved);
    var restored = session.presentation;
    if (restored == null) throw "Missing reopened offset";
    check(restored.explode.filter(offset -> offset.select.occurrence == "cover")[0].distance == 75,
      "Authored offset survives save and reopen");
    collision.dispose();
    dock.dispose();
    viewport.dispose();
    session.dispose();
    tests.ViewportCoordinatesTests.run(events);
    noPresentationPicking(host);
  }
  static function offsetSelectionDismissal(session:ProjectDocumentSession,
      host:haxeon.ui.host.UiHostContext):Void {
    var definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Missing offset selection fixture";
    var oldSelection = session.scene.selectedId, oldListener = session.scene.onSelectionChanged;
    var fonts = haxeon.ui.FontCollection.create();
    fonts.addDefaultFonts();
    var ui = new haxeon.ui.core.UiContext(null, fonts);
    var viewport = new EditorPerspectiveViewport("offset-selection", session.scene, host);
    var tree = new app.ui.EditorSceneTree(session.scene, definition);
    viewport.selectionTree = tree;
    viewport.setPresentation(session.presentation, definition, session.presentationCenters(),
      session.assemblyUnitMetres());
    viewport.solvePresentationJoints = session.presentationJointPoses;
    viewport.preparePresentationFrame();
    viewport.camera.frame(0.02, 0, 0, 0.2, 0.2, 0.2, 800 / 600);
    var frame = new haxeon.ui.LayoutFrame(800, 600), saves = 0;
    var history = session.document.history.undoCount;
    var engineering = AssemblyDefinitionCodec.encodeState(definition, Present.of(session.projectAssemblyState));
    session.scene.onSelectionChanged = () -> {
      var pointer = viewport.cancelOffsetOnSelectionChange();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    };
    function begin():Void {
      tree.selectKey("project:cover");
      check(viewport.beginPresentationOffsetEdit("project:cover", _ -> saves++),
        "offset dismissal fixture starts editing");
      viewport.preparePresentationFrame();
      ui.submit(viewport.view(), frame);
    }
    begin();
    tree.selectKey("project:base");
    check(!viewport.presentationOffsetEditing() && tree.selectionKey() == "project:base",
      "selecting another tree object cancels the offset preview and preserves the new selection");
    begin();
    var handle = viewport.offsetHandle(800, 600);
    if (handle == null) throw "Missing offset handle";
    ui.pointerDown(handle[2], handle[3], 0);
    check(viewport.navigationMode == 9 && ui.events.hasCapturedPointer(), "the offset handle captures its drag");
    tree.selectKey("project:base");
    check(!viewport.presentationOffsetEditing() && viewport.navigationPointer == null
      && !ui.events.hasCapturedPointer(),
      "changing selection during a handle drag cancels it and releases pointer capture");
    begin();
    check(viewport.pick(2, 2) == "scene", "offset dismissal click lands on blank canvas");
    ui.pointerDown(2, 2, 0);
    ui.pointerUp(2, 2, 0);
    viewport.preparePresentationFrame();
    check(!viewport.presentationOffsetEditing() && session.scene.selectedId == "scene"
      && tree.selectionKey() == "scene" && tree.selectedObjects().length == 0,
      "blank canvas dismisses offset editing and clears both object and tree selection");
    check(viewport.prepareRenderView(viewport.camera.viewProjection(800 / 600)).selectionOverrideCount() == 0,
      "blank-canvas dismissal removes the object's render highlight");
    begin();
    ui.key(haxeon.ui.core.UiEvent.UiEventKind.KeyDown, haxeon.ui.core.UiKey.Escape);
    check(!viewport.presentationOffsetEditing() && tree.selectionKey() == "project:cover",
      "Escape still cancels the preview while keeping selection");
    check(saves == 0 && session.document.history.undoCount == history
      && AssemblyDefinitionCodec.encodeState(definition, Present.of(session.projectAssemblyState)) == engineering,
      "dismissing previews never saves offsets or changes engineering state or undo history");
    session.scene.onSelectionChanged = oldListener;
    session.scene.select(oldSelection);
    ui.dispose();
    viewport.dispose();
    fonts.dispose();
  }

  static function noPresentationPicking(host:haxeon.ui.host.UiHostContext):Void {
    var scene = new app.ui.EditorScene([new projectkit.scene.SceneObjectData {
      id = "plain",
      label = "Plain",
      type = "rectangle",
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = 0.2,
      height = 0.2,
      depth = 0.2,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.5,
      green = 0.5,
      blue = 0.5,
      visible = true
    }]);
    var viewport = new EditorPerspectiveViewport("plain-test", scene, host);
    viewport.preparePresentationFrame();
    viewport.updateViewportSize(800, 600);
    viewport.camera.frame(0, 0, 0, 0.2, 0.2, 0.2, 800 / 600);
    check(viewport.pick(400, 300) == "plain",
      "A scene without presentation still picks through its ordinary render view");
    viewport.dispose();
    scene.dispose();
  }

}
