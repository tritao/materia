package tests;

import app.Present;
import haxeon.ui.core.UiEvent.UiEventPhase;
import materia.machine.artifacts.MachineArtifacts;
import materia.machine.sim.ui.EditorMachineDocument;
import materia.machine.sim.ui.MachineControlPanel.MachineControlHosts;
import materia.machine.sim.ui.SensorConfiguration;
import materia.sim.ui.SimulationHostService.SimulationHostServices;

import app.project.ProjectDocumentSession;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.machine.sim.ui.EnclosureGuardPanel.EnclosureGuardSection;
import materia.machine.sim.ui.MachineControlPanel;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.robot.world.RobotWorld;

/** Real assembly, native runtime switches and velocity snapshots; no substituted guard feedback. */
class EnclosureRuntimeTests {
  static function panelView(panel:MachineControlPanel,
      editor:app.EditorApp):haxeon.ui.core.View {
    panel.update((MachineControlHosts.of(editor) ?? throw "No machine host"));
    return panel.build((MachineControlHosts.of(editor) ?? throw "No machine host"), editor.ui.buildContext);
  }
  static var checks = 0;
  static function check(ok:Bool, why:String):Void {
    checks++;
    if (!ok) throw why;
  }
  public static function main():Int {
    try {
      final runtime = haxeon.platform.app.Runtime.start();
      defer runtime.dispose();
      run(runtime.events);
      println('Live enclosure runtime: $checks checks passed');
      return 0;
    } catch (e:Exception) {
      println('Live enclosure runtime failed: $e');
      return 1;
    }
  }
  static function run(events:haxeon.platform.event.EventPump):Void {
    println("Building fitted guarded hobber");
    _ = std.io.Stdio.stdout().flush();
    final machine = FlexsplineHobber(materia.gear.GearSpec(1, 40, 4, materia.gear.Involute(20 * Math.PI / 180)), 4);
    final fitted = HobberCell.build(machine);
    final data = HobberScenePresentation.build(fitted.assembly, machine, fitted.shell.layout.stroke);
    final artifact = SceneArtifact.decode(SceneArtifact.encode(data));
    final loaded = MachineArtifacts.artifactLoader(SkipExtensions).load(SceneArtifact.encode(artifact));
    final physical = loaded.physical;
    if (physical == null) throw "Missing fitted physical data";
    final assemblyDefinition = artifact.assemblyDefinition;
    if (assemblyDefinition == null) throw "Missing fitted assembly";
    check(assemblyDefinition.joints.any(j -> j.role
      == materia.assembly.AssemblyDefinition.AssemblyJointRole.Closure),
      "Enclosure mounting constraints remain authored");
    final bridge = materia.cadbridge.AssemblySimulationBridge.toRobotModel(assemblyDefinition, physical);
    check(!bridge.closures.any(c -> c.parent == c.child),
      "Rigid mounting closures do not create physics constraints from a body to itself");
    final badMountArtifact = SceneArtifact.decode(SceneArtifact.encode(data));
    final badMountDefinition = badMountArtifact.assemblyDefinition;
    if (badMountDefinition == null) throw "Missing mounting test assembly";
    // An enclosure post mounted at a second base connector of the same post: the closure disagrees with the rigid body.
    final badMount = badMountDefinition.joints.filter(j -> j.role
      == materia.assembly.AssemblyDefinition.AssemblyJointRole.Closure
      && j.child.startsWith("enclosure/") && j.childConnector != "baseMount0"
      && j.childConnector.startsWith("baseMount"))[0];
    badMount.childConnector = "baseMount0";
    var badMountRejected = false;
    try {
      materia.cadbridge.AssemblySimulationBridge.toRobotModel(badMountDefinition, physical);
    } catch (e:Exception) {
      badMountRejected = '$e'.contains("Inconsistent rigid assembly closure");
    }
    check(badMountRejected, "Inconsistent mounts inside one rigid body are rejected before physics");
    final cameraProject = artifact.presentation;
    check(cameraProject != null && cameraProject.views.length == 6, "Presentation views survive artifact roundtrip");
    final badCamera = SceneArtifact.decode(SceneArtifact.encode(data));
    final badProject = badCamera.presentation;
    if (badProject == null) throw "Missing presentation";
    badProject.views[1].camera = Anchored({occurrence: "missing-camera-target", subtree: false},
      AssemblyVector(0, 0, 0),
      40,
      0,
      0);
    var cameraRejected = false;
    try {
      SceneArtifact.encode(badCamera);
    } catch (_:Exception) {
      cameraRejected = true;
    }
    check(cameraRejected, "Artifact rejects missing camera anchors");
    badProject.views[1].camera = Anchored({occurrence: "machine/blank", subtree: false}, AssemblyVector(0, 0, 0),
      -1, 0, 0);
    cameraRejected = false;
    try {
      SceneArtifact.encode(badCamera);
    } catch (_:Exception) {
      cameraRejected = true;
    }
    check(cameraRejected, "Artifact rejects invalid camera scale");
    check(artifact.machineMotion != null && artifact.machineMotion.enclosureGuard != null,
      "Guard policy survives artifact roundtrip");
    final invalid = SceneArtifact.decode(SceneArtifact.encode(data));
    final invalidMotion = invalid.machineMotion;
    if (invalidMotion == null) throw "Missing test motion";
    final invalidGuard = invalidMotion.enclosureGuard;
    if (invalidGuard == null) throw "Missing test guard";
    invalidGuard.spindleJoints.push(invalidGuard.doorJoint);
    var rejected = false;
    try {
      SceneArtifact.encode(invalid);
    } catch (_:Exception) {
      rejected = true;
    }
    check(rejected, "Artifact rejects hazardous-motion feedback bound to the door itself");
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld(),
      ApplicationSimulation.MUJOCO, plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    project.openGeneratedProject(loaded, "guard-runtime-test");
    defer {
      simulation.dispose();
      project.dispose();
    }
    final fullScene = ApplicationSimulation(RobotWorld(), ApplicationSimulation.MUJOCO,
      plugins: app.desktop.BuiltinWorkbenches.defaultBundle());
    {
      defer fullScene.dispose();
      check(fullScene.rebuild(SensorConfiguration.of(project), project.scene,
        Present.of(project.extensions.get(SimulationHostServices.PROJECT))),
        "Full collision scene builds: " + fullScene.error);
    }
    for (object in loaded.objects) {
      object.collisionEnabled =
        false;
    } // Isolate controller motion from contact qualification.
    project.openGeneratedProject(loaded, "guard-runtime-test");
    checkPacking();
    check(simulation.rebuild(SensorConfiguration.of(project), project.scene,
      Present.of(project.extensions.get(SimulationHostServices.PROJECT))),
      "Runtime builds: " + simulation.error);
    println("Guarded native runtime built");
    _ = std.io.Stdio.stdout().flush();
    final guard = materia.machine.process.guard.EnclosureGuardSessionProvider.player(simulation);
    final cut = hobber.session.HobbingSessionProvider.player(simulation);
    if (guard == null || cut == null) throw "Guarded cutting player missing";
    check(guard.status().state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Paused
      && !guard.status().feedbackSampled && !guard.status().initialized,
      "Prepared controller publishes paused, unsampled status");
    final observedRobot = @:privateAccess guard.robot;
    final hobIndex = @:privateAccess guard.spindleIndices[0];
    function hobTurning():Bool return Math.abs(observedRobot.robot.snapshot().velocities.get(hobIndex)) > 1;
    function tick():Void {
      simulation.step();
      Present.of(guard).present();
    }
    function until(test:() -> Bool, limit:Int, why:String):Void {
      var n = 0;
      while (!test() && n < limit && !Present.of(guard).status().fault && Present.of(cut).failure == null) {
        tick();
        n++;
      }
      println(why + " after " + n + " ticks");
      _ = std.io.Stdio.stdout().flush();
      check(test(), why + ": " + Present.of(guard).status().message
        + (Present.of(cut).failure == null ? "" : " / " + Present.of(cut).failure));
    }
    until(() -> Present.of(guard).status().canStart, 2000, "Measured closed and lock feedback make runtime ready");
    check(!cut.cutStarted && !guard.status().allowCut, "Play/stepping alone cannot start cutting");
    until(() -> Present.of(guard).status().initialized, 3000, "Controller confirms startup feedback and standstill");
    check(guard.status().state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Paused
      && !guard.status().canStartCut,
      "Stepping while paused does not enable playback actions");
    simulation.start();
    final runningStatus = guard.status();
    check(runningStatus.state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Ready
      && runningStatus.canOpen,
      "Transport start publishes ready actions immediately");
    simulation.stop();
    check(guard.status().state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Paused
      && guard.status().canResume && !guard.status().canOpen,
      "Transport pause publishes disabled actions immediately");
    check(runningStatus.state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Ready,
      "Previously published status remains immutable after pausing");
    guard.requestOpen();
    until(() -> Present.of(guard).status().open, 50000, "Actual native door joint reaches open feedback");
    guard.requestCut();
    for (_ in 0...100) tick();
    check(!cut.cutStarted && !guard.status().allowCut, "Door-open cut request cannot start the program");
    guard.requestClose();
    until(() -> Present.of(guard).status().closed && Present.of(guard).status().locked,
      50000,
      "Closure waits for measured switch and independent lock actuator");
    check(!cut.cutStarted, "Closure does not reuse the rejected cut request");
    guard.requestCut();
    until(() -> Present.of(cut).cutStarted && hobTurning(), 50000, "Fresh Start cut runs the actual hob spindle");
    guard.requestOpen();
    tick();
    check(!guard.status().allowCut && guard.status().locked,
      "Open request removes cut permission but retains the lock");
    var sawStopping = false;
    var n = 0;
    while (!guard.status().open && n < 50000 && !guard.status().fault && cut.failure == null) {
      tick();
      final s = guard.status();
      if (!s.spindleStandstill || !s.axesStandstill) {
        check(s.locked, "Door stays locked until measured hazardous motion stops");
        sawStopping = true;
      }
      check(!s.allowCut, "Cut permission stays off throughout stopping and opening");
      n++;
    }
    check(guard.status().open && sawStopping && cut.guardInterrupted,
      "Controlled stop completes before actual door opens");
    check(cut.failure == null, "Controlled access stop does not fault the motion runtime");
    guard.requestClose();
    until(() -> Present.of(guard).status().closed && Present.of(guard).status().locked, 50000,
      "Door can reclose after controlled stop");
    guard.requestCut();
    for (_ in 0...100) tick();
    check(!guard.status().allowCut, "Interrupted stock requires explicit simulation reset before another cut");
    check(simulation.reset(), "Explicit reset restores the guarded runtime");
    check(!guard.status().initialized && !guard.status().feedbackSampled
      && guard.status().state == materia.machine.process.guard.EnclosureGuardStatus.EnclosureRuntimeState.Paused,
      "Reset clears initialization and stale feedback");
    until(() -> Present.of(guard).status().canStart, 2000, "Reset waits for fresh lock feedback");
    check(!cut.cutStarted && !guard.status().allowCut, "Reset cannot automatically restart cutting");
    guard.requestCut();
    until(() -> Present.of(cut).cutStarted, 1000, "Fresh start after reset is accepted");
    guard.setBoundaryClear(false);
    tick();
    check(guard.status().fault && !guard.status().allowCut, "Access-boundary interruption trips the live cut gate");
    check(simulation.reset(), "Boundary fault requires explicit reset");
    until(() -> Present.of(guard).status().canStart, 2000, "Guard ready for native E-stop check");
    check(simulation.emergencyStop(), "Native emergency stop delivered");
    until(() -> Present.of(guard).status().fault, 100, "Native E-stop feedback reaches the guard");
    check(!guard.status().allowCut && guard.status().locked,
      "Native E-stop removes cutting permission and keeps the door locked");
    final fonts = haxeon.ui.FontCollection.create();
    fonts.add(materia.project.scene.RepositoryFiles.resolve("haxeon/packages/ui/assets/fonts/IBMPlexSans-Regular.ttf"));
    final editor = app.EditorApp(fonts,
      materia.project.scene.RepositoryFiles.resolve("build/enclosure-ui.json"), null, {demo: true});
    final panel = materia.machine.sim.ui.EnclosureGuardPanel.build(simulation, editor.ui.buildContext);
    check(panel != null, "Runtime exposes operator guard controls");
    var tree = editor.ui.submit(Present.of(panel), haxeon.ui.LayoutFrame(900, 600));
    check(has(tree, "Open door") && has(tree, "Close door") && has(tree, "Start cut") && has(tree, "Reset guard"),
      "Operator panel contains door and cutting actions");
    editor.session.openGeneratedProject(loaded, "door-design-preview");
    final installedPresentation = editor.session.presentation;
    check(installedPresentation != null && installedPresentation.views.length == 6,
      "Project installation retains presentation views");
    editor.switchMode(app.core.ui.EditorMode.Design);
    editor.resetWorkspace();
    editor.openInspectionCamera();
    check(!editor.workspace.isOpen("inspection-camera"), "Inspection camera cannot open in Design mode");
    editor.requestInspectionCamera();
    check(!editor.workspace.isOpen("inspection-camera"), "Launch camera request waits for Simulate mode");
    @:privateAccess editor.modeSnapshots.remove(app.core.ui.EditorMode.Simulate.id);
    editor.switchMode(app.core.ui.EditorMode.Simulate);
    check(editor.workspace.isOpen("inspection-camera") && editor.workspace.isOpen("perspective"),
      "Entering Simulate honours a deferred inspection request");
    check(belowPanel(editor.workspace.root, "sensors", "inspection-camera") && belowPanel(editor.workspace.root,
      "cnc",
      "inspection-camera"),
      "Inspection defaults below the Sensors/CNC tab group in Simulate");
    final layout = editor.workspace.snapshotJson();
    editor.workspace.close("inspection-camera");
    check(editor.workspace.restoreJson(layout) && editor.workspace.isOpen("inspection-camera"),
      "Inspection pane placement survives workspace roundtrip");
    editor.switchMode(app.core.ui.EditorMode.Design);
    check(!editor.workspace.isOpen("inspection-camera"), "Returning to Design hides the inspection pane");
    editor.switchMode(app.core.ui.EditorMode.Simulate);
    check(editor.workspace.isOpen("inspection-camera") && belowPanel(editor.workspace.root,
      "sensors",
      "inspection-camera"),
      "Returning to Simulate restores the inspection dock");
    editor.switchMode(app.core.ui.EditorMode.Design);
    final cameraHost = haxeon.ui.host.UiHostContext.detached(fonts, events);
    final closeup = app.viewport.EditorPerspectiveViewport("inspection-test", editor.session.scene, cameraHost);
    final editorPresentation = editor.session.presentation;
    if (editorPresentation == null) throw "Missing editor presentation";
    final preset = editorPresentation.views[1];
    final closeupHost = materia.sim.blueprint.presentation.ui.AssemblyPresentationHost.of(closeup.presentationHost);
    if (closeupHost == null) throw "Missing AssemblyPresentationHost";
    closeupHost.setPresentation(closeup, {
      record: editor.session.presentation,
      definition: editor.session.projectAssemblyDefinition,
      centers: editor.session.presentationCenters(),
      scale: editor.session.assemblyUnitMetres(),
      readOnly: true
    });
    closeupHost.selectView("cutting", closeup);
    closeup.preparePresentationFrame();
    final beforeVisibility = editor.session.scene.records().map(r -> r.visible).join(",");
    final beforeHistory = editor.session.document.history.undoCount;
    final filtered = materia.scene.SceneView();
    @:privateAccess closeup.applyPresentation(filtered);

    check(filtered.visibilityOverrideCount() > 0, "Inspection camera applies its own enclosure visibility overrides");
    check(materia.scene.SceneView().visibilityOverrideCount() == 0,
      "Another camera inherits no inspection visibility overrides");
    check(beforeVisibility == editor.session.scene.records().map(r -> r.visible).join(",")
      && editor.session.document.history.undoCount == beforeHistory,
      "Inspection visibility does not edit the scene or history");
    var anchor = "";
    var offset:Array<Float> = [];
    var yaw = 0.0;
    var pitch = 0.0;
    switch preset.camera {
      case Anchored(select, delta, _, y, p):
        anchor = select.occurrence;
        offset = [delta.x * data.metresPerUnit, delta.y * data.metresPerUnit, delta.z * data.metresPerUnit];
        yaw = y;
        pitch = p;
      case _:
        throw "Expected anchored cutting view";
    }
    final sceneId = "project:" + anchor;
    closeup.setSimulationState(true, [{id: sceneId, position: [0.1, 0.2, 1.0], rotation: [0, 0, 0, 1]}], 1);
    closeup.preparePresentationFrame();
    final camera = @:privateAccess closeup.camera;
    final target = [camera.targetX, camera.targetY, camera.targetZ];
    final angle = [camera.yaw, camera.pitch];
    closeup.setSimulationState(true, [{id: sceneId, position: [0.1, 0.2, 1.0], rotation: [0, 0, 1, 0]}], 2);
    closeup.preparePresentationFrame();
    check(camera.targetX == target[0] && camera.targetY == target[1]
      && camera.targetZ == target[2] && camera.yaw == angle[0] && camera.pitch == angle[1],
      "Rotating the workpiece never spins or moves the inspection camera");
    closeup.setSimulationState(true, [{id: sceneId, position: [0.15, 0.2, 1.02], rotation: [0, 0, 1, 0]}], 3);
    closeup.preparePresentationFrame();
    check(Math.abs(camera.targetX - target[0] - 0.05) < 1e-9 && Math.abs(camera.targetZ - target[2] - 0.02) < 1e-9,
      "Inspection target follows live translation");
    final distance = camera.distance;
    closeup.setPresentationZoom(0.5);
    closeup.preparePresentationFrame();
    check(camera.distance == distance,
      "Optical zoom keeps the camera outside the cutter instead of moving it into the geometry");
    final wheelRoot = editor.ui.submit(closeup.view(), haxeon.ui.LayoutFrame(400, 300));
    final imageNode = find(wheelRoot, "Scene perspective GPU view");
    if (imageNode == null) throw "Missing inspection image";
    var lens = 0.5;
    closeup.onInspectionZoom = value -> {
      lens = value;
    };
    function wheel(delta:Float):haxeon.ui.core.UiEvent {
      final event = haxeon.ui.core.UiEvent(haxeon.ui.core.UiEvent.UiEventKind.Scroll, Present.of(imageNode).id, 200,
        150, 0,
        delta);
      @:privateAccess Present.of(imageNode).invokePhase(event, UiEventPhase.Bubble);
      return event;
    }
    var scroll = wheel(-120);
    check(lens < 0.5 && scroll.defaultPrevented && scroll.propagationStopped,
      "Inspection wheel zooms in and consumes the routed event");
    wheel(120);
    check(Math.abs(lens - 0.5) < 1e-9, "Opposite wheel movement restores optical zoom");
    wheel(1000000);
    check(lens == 8, "Wheel zoom out respects the button limit");
    scroll = wheel(1000000);
    check(scroll.defaultPrevented && scroll.propagationStopped, "Wheel is consumed even at the zoom limit");
    wheel(-1000000);
    check(lens == 0.2, "Wheel zoom in respects the button limit");
    closeup.preparePresentationFrame();
    check(camera.distance == distance && camera.yaw == angle[0] && camera.pitch == angle[1],
      "Wheel zoom preserves camera position and orientation");
    function pointer(kind:haxeon.ui.core.UiEvent.UiEventKind, x:Float, y:Float,
        ?modifiers:haxeon.ui.core.UiEvent.UiModifier, button:Int = 2):haxeon.ui.core.UiEvent {
      final event = haxeon.ui.core.UiEvent(kind, Present.of(imageNode).id, x, y, 0, 0, button,
        modifiers: modifiers ?? haxeon.ui.core.UiEvent.UiModifier.empty());
      @:privateAccess Present.of(imageNode).invokePhase(event, UiEventPhase.Bubble);
      return event;
    }
    final oldYaw = camera.yaw;
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerDown, 200, 150);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerMove, 240, 170);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerUp, 240, 170);
    check(camera.yaw != oldYaw, "Inspection uses regular viewport orbit navigation");
    final orbited = camera.yaw;
    closeup.setPresentationZoom(0.2);
    closeup.preparePresentationFrame();
    check(camera.yaw == orbited, "Rebuilding the inspection pane preserves a user orbit");
    final beforePan = [camera.targetX, camera.targetY, camera.targetZ];
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerDown, 200, 150, haxeon.ui.core.UiEvent.UiModifier.Shift);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerMove, 240, 170, haxeon.ui.core.UiEvent.UiModifier.Shift);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerUp, 240, 170, haxeon.ui.core.UiEvent.UiModifier.Shift);
    check(camera.targetX != beforePan[0] || camera.targetY != beforePan[1] || camera.targetZ != beforePan[2],
      "Inspection uses regular viewport pan navigation");
    final panned = [camera.targetX, camera.targetY, camera.targetZ];
    closeup.setSimulationState(true, [{id: sceneId, position: [0.25, 0.2, 1.02], rotation: [0, 0, 0, 1]}], 4);
    closeup.preparePresentationFrame();
    check(Math.abs(camera.targetX - panned[0] - 0.1) < 1e-9 && camera.yaw == orbited,
      "Live target motion preserves the user's pan and orbit");
    final selection = editor.session.scene.selectedId;
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerDown, 200, 150, haxeon.ui.core.UiEvent.UiModifier.empty(), 0);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerMove, 240, 170, haxeon.ui.core.UiEvent.UiModifier.empty(), 0);
    pointer(haxeon.ui.core.UiEvent.UiEventKind.PointerUp, 240, 170, haxeon.ui.core.UiEvent.UiModifier.empty(), 0);
    check(selection == editor.session.scene.selectedId && beforeHistory == editor.session.document.history.undoCount,
      "Inspection navigation cannot select or edit the scene");
    closeup.resetPresentation();
    closeup.preparePresentationFrame();
    final closeupController = closeupHost.controller;
    if (closeupController == null) throw "Missing controller";
    check(closeupController.cursor.view == "assembled" && closeupController.cursor.procedure == null,
      "Reset restores the default view and cursor");
    closeupHost.selectView("cutting", closeup);
    closeup.preparePresentationFrame();
    check(camera.yaw == yaw && camera.pitch == pitch && Math.abs(camera.targetX - 0.25 - offset[0]) < 1e-9,
      "Selecting a view restores framing at the current target position");
    closeup.dispose();
    final enclosureParts = [for (rule in editorPresentation.views.filter(v -> v.id
      == "enclosure-hidden")[0].visibility) if (rule.select.occurrence.startsWith("enclosure/"))
      rule.select.occurrence];
    final externalIds = [for (rule in editorPresentation.views[0].visibility) rule.select.occurrence];
    function nodeCount(ids:Array<String>):Int {
      final nodes = Map<String, Bool>();
      for (id in ids) {
        final root = editor.session.scene.info("project:" + id).node();
        nodes.set('${root.stableValue()}', true);
        for (node in editor.session.scene.runtimePartNodes("project:" + id)) {
          nodes.set('${node.stableValue()}',
            true);
        }
      }
      return [for (id in nodes.keys()) id].length;
    }
    final externalCount = nodeCount(externalIds);
    final enclosureCount = nodeCount(enclosureParts);
    final mainCamera = app.viewport.EditorPerspectiveViewport("main-presentation-test", editor.session.scene,
      cameraHost);
    final mainHost = materia.sim.blueprint.presentation.ui.AssemblyPresentationHost.of(mainCamera.presentationHost);
    if (mainHost == null) throw "Missing AssemblyPresentationHost";
    mainHost.setPresentation(mainCamera, {
      record: editor.session.presentation,
      definition: editor.session.projectAssemblyDefinition,
      centers: editor.session.presentationCenters(),
      scale: editor.session.assemblyUnitMetres()
    });
    mainHost.selectView("enclosure-hidden", mainCamera);
    mainCamera.preparePresentationFrame();
    final hiddenView = materia.scene.SceneView();
    @:privateAccess mainCamera.applyPresentation(hiddenView);
    check(hiddenView.visibilityOverrideCount() == enclosureCount + externalCount,
      "Enclosure hiding applies only view overrides for authored enclosure parts");
    mainHost.selectView("enclosure-transparent", mainCamera);
    mainCamera.preparePresentationFrame();
    final ghostView = materia.scene.SceneView();
    @:privateAccess mainCamera.applyPresentation(ghostView);
    check(ghostView.materialOverrideCount() == enclosureCount && ghostView.visibilityOverrideCount() == externalCount,
      "Transparent enclosure keeps every part in the view with translucent material overrides");
    mainHost.selectView("assembled", mainCamera);
    mainCamera.preparePresentationFrame();
    final restoredView = materia.scene.SceneView();
    @:privateAccess mainCamera.applyPresentation(restoredView);
    check(restoredView.materialOverrideCount() == 0 && restoredView.visibilityOverrideCount() == externalCount,
      "Visible restores authored presentation without document edits");
    check(beforeVisibility == editor.session.scene.records().map(r -> r.visible).join(",")
      && beforeHistory == editor.session.document.history.undoCount,
      "Enclosure presentation never changes document visibility or history");
    mainCamera.dispose();
    final machinePanel = MachineControlPanel();
    machinePanel.attachGuard(EnclosureGuardSection());
    final frame = haxeon.ui.LayoutFrame(900, 1600);
    tree = editor.ui.submit(panelView(machinePanel, editor), frame);
    check(has(tree, "ENCLOSURE · DESIGN PREVIEW") && has(tree, "Open door") && has(tree, "Close door"),
      "Door controls exist before Play");
    check(!has(tree, "Start cut") && !ApplicationSimulation.of(editor).isActive(),
      "Design preview does not expose cutting or initialize simulation");
    final history = editor.session.document.history.undoCount;
    function click(label:String):Void {
      final root = editor.ui.submit(panelView(machinePanel, editor), frame);
      final node = find(root, label);
      if (node == null) throw 'Missing preview action $label';
      final b = node.globalBounds();
      editor.ui.pointerDown(b.x + b.width / 2, b.y + b.height / 2, 0);
      editor.ui.pointerUp(b.x + b.width / 2, b.y + b.height / 2, 0);
    }
    function position(id:String):Float return materia.machine.sim.ui.MachineControlModel
      .axes(EditorMachineDocument.of(editor.session))
      .filter(a -> a.id
      == id)[0].value;
    click("Open door");
    check(Math.abs(position("enclosure/door/slide") - fitted.shell.layout.stroke) < 1e-6,
      "Preview opens master leaf without Play");
    check(Math.abs(position("enclosure/door/leftSlide") + fitted.shell.layout.stroke) < 1e-6,
      "Preview moves the coupled opposite leaf");
    check(editor.session.document.history.undoCount == history + 1, "Preview is one undoable pose edit");
    editor.session.document.undo();
    check(Math.abs(position("enclosure/door/slide")) < 1e-6, "Undo restores closed doors");
    editor.session.document.redo();
    final previewSimulation = ApplicationSimulation.of(editor);
    check(previewSimulation.rebuild(SensorConfiguration.of(editor.session), editor.session.scene,
      Present.of(editor.session.extensions.get(SimulationHostServices.PROJECT))),
      "Simulation builds from open design preview");
    final previewGuard = materia.machine.process.guard.EnclosureGuardSessionProvider.player(previewSimulation);
    if (previewGuard == null) throw "Missing preview-transition guard";
    final paused = materia.machine.sim.ui.EnclosureGuardPanel.build(previewSimulation, editor.ui.buildContext);
    if (paused == null) throw "Missing paused controls";
    check(has(editor.ui.submit(paused, frame), "Resume simulation"),
      "Prepared paused simulation offers Resume beside the doors");
    var initializing = 0;
    while (previewGuard.status().phase != "Open" && initializing < 10000 && !previewGuard.status().fault) {
      previewSimulation.step();
      previewGuard.present();
      initializing++;
    }
    check(previewGuard.status().phase == "Open"
      && previewGuard.status().open && !previewGuard.status().closed && !previewGuard.status().fault,
      "Open design pose reaches confirmed access after measured standstill");
    check(!previewGuard.status().allowCut, "Starting with the door open never grants cut permission");
    previewGuard.requestClose();
    var closing = 0;
    while ((!previewGuard.status().closed
      || !previewGuard.status().locked) && closing < 15000 && !previewGuard.status().fault) {
      previewSimulation.step();
      previewGuard.present();
      closing++;
    }
    check(previewGuard.status().closed && previewGuard.status().locked && !previewGuard.status().fault,
      "Guard can close and lock from open design preview");
    previewSimulation.dispose();
    click("Close door");
    check(Math.abs(position("enclosure/door/slide")) < 1e-6 && Math.abs(position("enclosure/door/leftSlide")) < 1e-6,
      "Preview close restores both leaves");
    check(!ApplicationSimulation.of(editor).isActive(), "Preview never starts simulation");
    check(has(editor.ui.submit(panelView(machinePanel, editor), frame), "ENCLOSURE · DESIGN PREVIEW"),
      "Preview remains available after repeated actions");
    editor.dispose();
    fonts.dispose();
  }
  static function checkPacking():Void {
    final shapes:Array<materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape> = [];
    final points = [for (x in [-1.0, 1.0]) for (y in [-1.0, 1.0]) for (z in [-1.0, 1.0]) for (v in [x, y, z]) v];
    for (i in 0...4) {
      shapes.push(materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeLinkShape(i,
        materia.robot.model.CollisionShape(materia.collision.CollisionGeometry.Convex(points))));
    }
    final surface = materia.machine.process.SimulationContactSurfaces.robotPart();
    final pairs = [materia.robot.runtime.RobotRuntimeBlueprint.RobotRuntimeContactPair(0, 2, surface)];
    final packed = materia.robot.simulation.SimulationCollisionPacking.pack(shapes, pairs, 3, 1);
    check(packed.hulls.length == 1 && packed.hulls[0] == 1 && packed.shapes.length == 3,
      "Overflow uses an unpaired convex hull slot");
    check(packed.shapeMap[0] == 0 && packed.shapeMap[2] == 1 && packed.shapeMap[3] == 2,
      "Explicit contact pair indices survive packing");
    var rejected = false;
    try {
      materia.robot.simulation.SimulationCollisionPacking.pack(shapes, pairs, 2, 1);
    } catch (_:Exception) {
      rejected = true;
    }
    check(rejected, "Combined collision capacity remains bounded");
    shapes[1].shape.geometry = materia.collision.CollisionGeometry.Sphere(1);
    shapes[3].shape.geometry = materia.collision.CollisionGeometry.Sphere(1);
    rejected = false;
    try {
      materia.robot.simulation.SimulationCollisionPacking.pack(shapes, pairs, 3, 1);
    } catch (_:Exception) {
      rejected = true;
    }
    check(rejected, "Paired or primitive shapes cannot spill into hull storage");
  }
  static function belowPanel(node:haxeon.ui.docking.DockNode, upper:String, lower:String):Bool {
    return switch (node) {
      case Split(axis, _, first, second):
        (axis == haxeon.ui.docking.DockNode.DockSplitAxis.Vertical && first.contains(upper) && second.contains(lower))
          || belowPanel(first,
          upper,
          lower) || belowPanel(second,
          upper,
          lower);
      default:
        false;
    };
  }
  static function find(n:haxeon.ui.core.RenderNode, label:String):Null<haxeon.ui.core.RenderNode> {
    if (n.semantics != null && n.semantics.label == label) return n;
    for (child in n.children) {
      final result = find(child, label);
      if (result != null) return result;
    }
    return null;
  }
  static function has(n:haxeon.ui.core.RenderNode, label:String):Bool {
    if (n.semantics != null && n.semantics.label == label) return true;
    for (child in n.children) {
      if (has(child, label)) return true;
    }
    return false;
  }
}
