package tests;

import app.Present;
import app.project.ProjectDocumentSession;
import app.viewport.EditorPerspectiveViewport;
import haxeon.ui.core.Dependencies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.machine.artifacts.MachineArtifacts;
import materia.presentation.AssemblyPresentation;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.project.presentation.PresentationEdits;
import materia.sim.blueprint.presentation.ui.AssemblyPresentationHost;
import materia.sim.blueprint.presentation.ui.AssemblyPresentationStore;
import materia.sim.ui.EditorSceneSimulationHost;
import materia.sim.ui.SimulationHostService.SimulationHostServices;
import std.json.Json;
import std.reactive.ReactiveRuntime;
import std.wire.JsonWire;

@:access(app.viewport.EditorPerspectiveViewport) class PresentationRuntimeTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function signature(frame:materia.project.presentation.PresentationEvaluator.PresentationFrame):String {
    final ids = [for (id in frame.poses.keys()) id];
    std.Comparison.sort(ids);
    return [for (id in ids) {
      final pose = frame.poses.get(id);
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
    final rawCap = new NativeKitSceneRender.nkscene_render_pick_result();
    rawCap.set_subelement(0x80000003);
    final capHit = @:privateAccess materia.scene.PickResult(rawCap);
    check(capHit.capPlane() == 3 && capHit.subelement() < 0 && (capHit.subelement() & 0x40000000) == 0,
      "A cap pick carries its plane and cannot be mistaken for a face or CAD edge");
    final assembly = materia.machine.assembly.MachineAssembly();
    final block = materia.machine.tooling.ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: 10, depth: 10, height: 10},
      "steel");
    assembly.addComponent("base", block, AssemblyFrames.identity());
    assembly.addComponent("cover", block, AssemblyFrames.translation(30, 0, 0));
    assembly.addMemberConnector("base", "guide", AssemblyFrames.translation(30, 0, 0));
    assembly.addMate("open", "prismatic", "base", "guide", "cover", "mount");
    final artifact = materia.machine.assembly.AssemblyPreview.scene(assembly, "presentation-test");
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Missing assembly definition";
    final record = materia.project.presentation.Presentations.assembled(definition);
    record.views.push(materia.presentation.AssemblyPresentation.PresentationView("inside", "See inside",
      record.views[0].camera,
      [{select: {occurrence: "cover", subtree: false}, mode: Transparent}],
      [{occurrence: null, point: AssemblyVector(5, 5, 5), normal: AssemblyVector(1, 1, 1)}],
      0, Generated("test")));
    record.explode = [{
      select: {occurrence: "cover", subtree: false},
      direction: AssemblyVector(0, 0, 1),
      distance: 50,
      stage: 1
    }];
    final select:PartSelector = {occurrence: "cover", subtree: false};
    final motion:PresentationMotion = {
      path: [AssemblyVector(0, 0, 0), AssemblyVector(0, 0, 50)],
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
    final dir =
      materia.project.scene.RepositoryFiles.resolve("build/presentation-"
      + std.random.Random.fromEntropy().int(100000000));
    std.fs.Files.createDirectory(dir).unwrap();
    final source = std.fs.Files.canonical(dir).unwrap().toString() + "/assembly.mtrg";
    std.fs.Files.write(source, SceneArtifact.encode(artifact)).unwrap();
    final session = ProjectDocumentSession(false);
    session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions)
      .load(std.fs.Files.read(source).unwrap()),
      source);
    final host = haxeon.ui.host.UiHostContext.detached(TestPaths.hostFonts(), events);
    final viewport = EditorPerspectiveViewport("presentation-test", session.scene, host);
    final dock = EditorPerspectiveViewport("presentation-dock-test", session.scene, host);
    // Builds a viewport's body as a frame would, each in a context of its own: one build places a viewport once.
    function build(view:EditorPerspectiveViewport):Void {
      final ui = haxeon.ui.core.UiContext(null, TestPaths.hostFonts());
      ui.buildContext.build(view.view());
      ui.dispose();
    }
    function bind(view:EditorPerspectiveViewport, readOnly:Bool = false):Void {
      final presHost = AssemblyPresentationHost.of(view.presentationHost);
      if (presHost == null) throw "Missing AssemblyPresentationHost";
      presHost.setPresentation(view, {
        record: session.presentation,
        definition: session.projectAssemblyDefinition,
        centers: session.presentationCenters(),
        scale: session.assemblyUnitMetres(),
        readOnly: readOnly
      });
      presHost.solveJoints = AssemblyPresentationStore.of(session).jointPoses;
      view.preparePresentationFrame();
    }
    final vpHost = AssemblyPresentationHost.of(viewport.presentationHost);
    final dockHost = AssemblyPresentationHost.of(dock.presentationHost);
    if (vpHost == null || dockHost == null) throw "Missing AssemblyPresentationHost";
    final store = AssemblyPresentationStore.of(session);
    bind(viewport);
    bind(dock, true);
    final trackedReads = Dependencies();
    final firstPrepared = vpHost.frame();
    final firstSerial = vpHost.frameSerial;
    vpHost.selectView("inside", viewport);
    ReactiveRuntime.withTracking(trackedReads, () -> {
      check(vpHost.frame() == firstPrepared,
        "Tracked readers retain the prepared snapshot until the update phase");
      viewport.presentationKey();
      viewport.sectionActive();
      build(viewport);
    });
    check(vpHost.frameSerial == firstSerial,
      "Tracked builds and getters never evaluate or publish presentation state");
    trackedReads.markClean();
    viewport.preparePresentationFrame();
    final publishedFrame = vpHost.frame();
    check(trackedReads.dirty && publishedFrame != null && publishedFrame.view == "inside",
      "Owner preparation publishes a new snapshot and invalidates tracked consumers");
    final changedSerial = vpHost.frameSerial;
    viewport.preparePresentationFrame();
    check(vpHost.frameSerial == changedSerial,
      "Unchanged preparation reuses the published presentation frame");
    viewport.resetPresentation();
    viewport.preparePresentationFrame();
    final originalDefinition = AssemblyDefinitionCodec.encode(definition);
    final state = session.projectAssemblyState;
    if (state == null) throw "Missing engineering state";
    final originalState = AssemblyDefinitionCodec.encodeState(definition, state);
    final originalScene = CanonicalJson.write(session.scene.records());
    final collision = materia.sim.runtime.SceneCollision.native();
    final originalPairs = collision.query(EditorSceneSimulationHost.of(session.scene),
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)), 0.01,
      materia.sim.runtime.SceneCollision.EDITING_CONTACT, {projectGeneration: session.generation});
    final originalCollisionKey = materia.sim.runtime.SceneCollision.keyOf(EditorSceneSimulationHost.of(session.scene),
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)), session.generation);
    final originalArtifact = SceneArtifact.encode(artifact);
    final originalBom = CanonicalJson.write(assembly.billOfMaterials().lines());
    final controller = vpHost.controller;
    if (controller == null) throw "Missing controller";
    viewport.preparePresentationFrame();
    final fresh = vpHost.frame();
    if (fresh == null) throw "Missing frame";
    final expected = signature(fresh);
    final initialPaintKey = viewport.presentationKey();
    vpHost.selectView("inside", viewport);
    viewport.preparePresentationFrame();
    final selectedPaintKey = viewport.presentationKey();
    check(selectedPaintKey != initialPaintKey && viewport.presentationKey() == selectedPaintKey,
      "Replacing the presentation cursor invalidates the render once");
    final view = materia.scene.SceneView();
    viewport.sectionView(view);
    check(view.materialOverrideCount() == 1 && view.clipPlaneCount() == 1,
      "Typed visibility and general section planes reach the view");
    final independent = dockHost.controller;
    if (independent == null) throw "Missing dock controller";
    check(independent.cursor.view == "assembled", "Dock cursor is independent from main viewport");
    controller.setExplode(1);
    viewport.preparePresentationFrame();
    final moved = vpHost.frame();
    if (moved == null) throw "Missing exploded frame";
    final cover = moved.poses.get("cover");
    if (cover == null) throw "Missing cover";
    check(cover.z == 50, "Display transforms derive from the cursor");
    vpHost.selectView("assembled", viewport);
    vpHost.setExplode(1, viewport);
    viewport.preparePresentationFrame();
    viewport.updateViewportSize(800, 600);
    viewport.camera.frame(0.03, 0, 0.05, 0.03, 0.02, 0.02, 800 / 600);
    final target = viewport.camera.project(0.032, 0.002, 0.052, 800, 600);
    if (target == null) throw "Exploded pick target is behind the camera";
    check(viewport.pick(target.x, target.y) == "project:cover", "Picking uses the exploded display transform");
    viewport.setSimulationState(true, [], 1);
    viewport.preparePresentationFrame();
    dock.setSimulationState(true, [], 1);
    dock.preparePresentationFrame();
    final simulationSerial = vpHost.frameSerial;
    final inspectionSerial = dockHost.frameSerial;
    ReactiveRuntime.withTracking(Dependencies(), () -> {
      vpHost.frame();
      viewport.presentationKey();
      build(viewport);
      dockHost.frame();
      dock.presentationKey();
      build(dock);
    });
    check(vpHost.frameSerial == simulationSerial && dockHost.frameSerial == inspectionSerial,
      "Simulation and inspection retained builds only consume their prepared snapshots");
    dock.setSimulationState(false, [], 2);
    dock.preparePresentationFrame();
    check(!viewport.presentationControlsEnabled(), "Simulation disables presentation controls");
    vpHost.setExplode(0.25, viewport);
    check(controller.cursor.explode == 1, "Disabled explode edits cannot change the cursor");
    viewport.setSimulationState(false, [], 2);
    vpHost.selectProcedure("service", viewport);
    controller.next(false);
    viewport.preparePresentationFrame();
    final opened = vpHost.frame();
    if (opened == null) throw "Missing procedure frame";
    final jaw = opened.poses.get("cover");
    if (jaw == null) throw "Missing procedure cover pose";
    check(jaw.y == 5, "SetJoints evaluates an independent display kinematic state");
    final stepOne = signature(opened);
    final highlightView = materia.scene.SceneView();
    viewport.sectionView(highlightView);
    check(highlightView.diagnosticTintValues().length > 0 && opened.evidence == "Illustrative"
      && opened.view == "inside",
      "Active movement uses its referenced view, highlights its part and reports its evidence");
    controller.next(false);
    controller.next(false);
    controller.previous();
    controller.previous();
    viewport.preparePresentationFrame();
    final previous = vpHost.frame();
    if (previous == null) throw "Missing Previous frame";
    check(signature(previous) == stepOne, "Next twice then Previous twice reproduces the same procedure frame");
    controller.restart();
    controller.next(false);
    viewport.preparePresentationFrame();
    final restarted = vpHost.frame();
    if (restarted == null) throw "Missing Restart frame";
    check(signature(restarted) == stepOne, "Restart and Next reproduce the same step");
    viewport.preparePresentationFrame();
    check(vpHost.cameraView == "inside", "An explicit step view applies its camera");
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
    final inspectionCamera = cameraPose();
    vpHost.nextStep(viewport);
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Next preserves the user's camera when the view is unchanged");
    viewport.advancePresentation(0.3);
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Moving geometry does not drag a framed camera");
    viewport.preparePresentationFrame();
    final halfway = vpHost.frame();
    if (halfway == null) throw "Missing animated frame";
    final traveling = halfway.poses.get("cover");
    if (traveling == null) throw "Missing traveling cover";
    check(controller.animating && Math.abs(traveling.z - 25) < 1e-8, "Next animates along the stored movement path");
    viewport.advancePresentation(0.3);
    check(!controller.animating && controller.cursor.step == 2, "Animation completes into the folded next step");
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Animation completion preserves the camera as parts disappear");
    vpHost.previousStep(viewport);
    viewport.preparePresentationFrame();
    check(cameraPose() == inspectionCamera, "Previous preserves the camera within the same view");
    vpHost.restartProcedure(viewport);
    viewport.preparePresentationFrame();
    check(vpHost.cameraView == "assembled", "Restart applies a different referenced view");

    viewport.resetPresentation();
    viewport.preparePresentationFrame();
    final reset = vpHost.frame();
    if (reset == null) throw "Missing reset frame";
    check(signature(reset) == expected, "Reset yields the fresh-open frame after view and explode changes");
    check(AssemblyDefinitionCodec.encode(definition) == originalDefinition
      && AssemblyDefinitionCodec.encodeState(definition,
      state) == originalState,
      "View changes leave assembly definition and state byte-identical");
    check(CanonicalJson.write(session.scene.records()) == originalScene
      && SceneArtifact.encode(artifact).compare(originalArtifact) == 0,
      "View changes preserve engineering scene records, collision inputs and source artifact");
    check(materia.sim.runtime.SceneCollision.keyOf(EditorSceneSimulationHost.of(session.scene),
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)),
      session.generation) == originalCollisionKey
      && collision.query(EditorSceneSimulationHost.of(session.scene),
      Present.of(session.extensions.get(SimulationHostServices.PROJECT)),
      0.01,
      materia.sim.runtime.SceneCollision.EDITING_CONTACT,
      {projectGeneration: session.generation}) == originalPairs,
      "Presentation preserves collision broadphase input and cached engineering query");
    check(CanonicalJson.write(assembly.billOfMaterials().lines()) == originalBom,
      "Presentation preserves the exported engineering BOM");
    check(session.document.history.undoCount == 0, "Cursor changes create no document edits");
    PresentationExportInvariantTests.run(session, assembly, viewport, dir);
    vpHost.selectView("inside", viewport);
    final authored = vpHost.captureView(viewport, "authored-section", "Saved section");
    store.saveView(authored);
    bind(viewport);
    vpHost.selectView(authored.id, viewport);
    check(session.document.history.undoCount == 1, "Saving a view creates one undoable document edit");
    session.document.undo();
    final undone = session.presentation;
    check(undone != null && undone.views.length == 2, "Undo removes the authored view");
    session.document.redo();
    final authoredProcedure:Procedure = JsonWire.decode<Procedure>(JsonWire.encode(record.procedures[0])).unwrap();
    authoredProcedure.id = "authored-service";
    authoredProcedure.source = Authored;
    store.saveProcedure(authoredProcedure);
    check(session.document.history.undoCount == 2, "Saving a procedure creates one undoable document edit");
    final bad:Procedure = JsonWire.decode<Procedure>(JsonWire.encode(authoredProcedure)).unwrap();
    bad.steps[1].action = Remove(select,
      {path: motion.path, evidence: Checked("invented", Passed, "geometry", "claim")});
    check(rejected(() -> store.saveProcedure(bad)), "Authored procedures cannot claim checked evidence");
    final saved = dir + "/saved.materia";
    session.save(saved);
    final savedProject = app.persistence.SceneCodec.decodeProject(std.fs.Files.readText(saved).unwrap());
    if (savedProject == null || savedProject.presentation == null) throw "Missing saved authored entries";
    final edits = PresentationEdits.decode(savedProject.presentation);
    check(edits.views.length == 1 && (switch (edits.views[0].source) {
      case Authored: true;
      default: false;
    }), "Only authored entries are saved");
    check(edits.procedures.length == 1 && (switch (edits.procedures[0].source) {
      case Authored: true;
      default: false;
    }),
      "Authored procedure survives document encoding");
    final first = PresentationEdits.encode(edits);
    final firstDocument = std.fs.Files.readText(saved).unwrap();
    session.open(saved);
    bind(viewport);
    final reopened = session.presentation;
    if (reopened == null) throw "Missing reopened presentation";
    check(reopened.procedures.length == 2, "Generated and authored procedures survive save and reopen");
    check(reopened.views.length == 3 && reopened.views[2].sections.length == 1,
      "Authored section survives save and reopen");
    final reopenedController = vpHost.controller;
    if (reopenedController == null) throw "Missing reopened controller";
    check(reopenedController.cursor.view == "assembled" && reopenedController.cursor.procedure == null,
      "Reopen resets the session cursor");
    session.save(saved);
    final second = app.persistence.SceneCodec.decodeProject(std.fs.Files.readText(saved).unwrap());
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
    final offsetHistory = session.document.history.undoCount;
    final offsetState = AssemblyDefinitionCodec.encodeState(definition,
      Present.of(session.projectAssemblyState));
    final offsetStore = AssemblyPresentationStore.of(session);
    check(vpHost.beginOffsetEdit(viewport, "project:cover", offset -> offsetStore.saveOffset(offset)),
      "Offset gizmo starts on an assembly occurrence");
    vpHost.previewOffset(viewport, 75);
    check(session.document.history.undoCount == offsetHistory && AssemblyDefinitionCodec.encodeState(definition,
      Present.of(session.projectAssemblyState)) == offsetState,
      "Offset preview preserves engineering state and history");
    bind(viewport);
    check(viewport.presentationOffsetEditing(), "An ordinary editor rebind preserves the active offset preview");
    viewport.cancelPresentationOffsetEdit();
    check(session.document.history.undoCount == offsetHistory, "Cancelling the gizmo records no edit");
    vpHost.beginOffsetEdit(viewport, "project:cover", offset -> offsetStore.saveOffset(offset));
    viewport.setSimulationState(true, [], 1);
    check(!viewport.presentationOffsetEditing() && session.document.history.undoCount == offsetHistory,
      "Simulation cancels an offset preview without recording it");
    check(!vpHost.beginOffsetEdit(viewport, "project:cover", offset -> offsetStore.saveOffset(offset)),
      "Simulation disables offset authoring");
    viewport.setSimulationState(false, [], 2);
    vpHost.beginOffsetEdit(viewport, "project:cover", offset -> offsetStore.saveOffset(offset));
    vpHost.previewOffset(viewport, 75);
    vpHost.finishOffsetEdit(true, viewport);
    final edited = session.presentation;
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
    final restored = session.presentation;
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
    final definition = session.projectAssemblyDefinition;
    if (definition == null) throw "Missing offset selection fixture";
    final oldSelection = session.scene.selectedId;
    final oldListener = session.scene.onSelectionChanged;
    final fonts = haxeon.ui.FontCollection.create();
    fonts.addDefaultFonts();
    final ui = haxeon.ui.core.UiContext(null, fonts);
    final viewport = EditorPerspectiveViewport("offset-selection", session.scene, host);
    final tree = app.scene.EditorSceneTree(session.scene, definition);
    viewport.selectionTree = tree;
    final vpHost = AssemblyPresentationHost.of(viewport.presentationHost);
    if (vpHost == null) throw "Missing AssemblyPresentationHost";
    vpHost.setPresentation(viewport, {
      record: session.presentation,
      definition: definition,
      centers: session.presentationCenters(),
      scale: session.assemblyUnitMetres()
    });
    vpHost.solveJoints = AssemblyPresentationStore.of(session).jointPoses;
    viewport.preparePresentationFrame();
    viewport.camera.frame(0.02, 0, 0, 0.2, 0.2, 0.2, 800 / 600);
    final frame = haxeon.ui.LayoutFrame(800, 600);
    var saves = 0;
    final history = session.document.history.undoCount;
    final engineering = AssemblyDefinitionCodec.encodeState(definition, Present.of(session.projectAssemblyState));
    session.scene.onSelectionChanged = () -> {
      final pointer = viewport.cancelOffsetOnSelectionChange();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    };
    function begin():Void {
      tree.selectKey("project:cover");
      check(vpHost.beginOffsetEdit(viewport, "project:cover", _ -> saves++),
        "offset dismissal fixture starts editing");
      viewport.preparePresentationFrame();
      ui.submit(viewport.view(), frame);
    }
    begin();
    tree.selectKey("project:base");
    check(!viewport.presentationOffsetEditing() && tree.selectionKey() == "project:base",
      "selecting another tree object cancels the offset preview and preserves the new selection");
    begin();
    final handle = vpHost.offsetHandle(viewport, 800, 600);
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
    final scene = app.scene.EditorScene([materia.project.scene.SceneObjectData {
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
    final viewport = EditorPerspectiveViewport("plain-test", scene, host);
    viewport.preparePresentationFrame();
    viewport.updateViewportSize(800, 600);
    viewport.camera.frame(0, 0, 0, 0.2, 0.2, 0.2, 800 / 600);
    check(viewport.pick(400, 300) == "plain",
      "A scene without presentation still picks through its ordinary render view");
    viewport.dispose();
    scene.dispose();
  }

}
