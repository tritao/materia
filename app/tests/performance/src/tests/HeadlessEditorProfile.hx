package tests;

import app.EditorApp;
import app.Present;
import app.core.project.PresentationSessionHost.PresentationSessionHosts;
import app.core.testing.UiQuery;
import app.core.ui.EditorWorkspaceLayout;
import app.project.ProjectDocumentSession;
import app.scene.EditorScene;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiFrameMetrics;
import haxeon.ui.core.UiKey;
import haxeon.ui.docking.DockNode;
import haxeon.ui.editing.EditHistory.EditOperation;
import haxeon.ui.host.FrameGcScheduler;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.cad.ui.SceneCadAdapter;
import materia.machine.sim.ui.SensorConfiguration;
import materia.project.CanonicalJson;
import materia.project.scene.SceneObjectData;
import materia.robot.model.CollisionApproximation;
import materia.scene.PerspectiveCamera.PerspectiveRay;
import materia.scene.SceneView;
import materia.scene.SpatialIndex;
import materia.scene.Transform;
import materia.sim.blueprint.ui.AssemblySessionRuntime;
import std.json.Json;
import std.memory.Collector;

private class ActionCensusCalibrationMarker {
  public var stamp:Int;
  public function new() {
    stamp = 314159;
  }
}

private typedef ClickPhases = {
  final lookupSeconds:Float;
  final boundsSeconds:Float;
  final pointerDownSeconds:Float;
  final pointerUpSeconds:Float;
  final eventPhases:PointerUpPhases;
}

private typedef PointerUpPhases = {
  var hitTestSeconds:Float;
  var pointerDispatchSeconds:Float;
  var clickDispatchSeconds:Float;
  var clickCaptureSeconds:Float;
  var clickTargetSeconds:Float;
  var clickBubbleSeconds:Float;
  var hoverSeconds:Float;
}

private typedef InputProbe = {
  final seconds:Float;
  final phases:ClickPhases;
  final allocatedBefore:Float;
  final allocatedAfter:Float;
  final collectionsBefore:Float;
  final collectionsAfter:Float;
  final markBefore:Float;
  final markAfter:Float;
}

/** Replays real editor input through UiContext without a window or X server. */
@:access(app.scene.EditorScene)
@:access(app.project.ProjectDocumentSession)
@:access(app.EditorApp)
@:access(app.viewport.InspectionCameraPanel)
@:access(app.viewport.EditorPerspectiveViewport) class HeadlessEditorProfile {

  // Measurement-only: exact second occurrence, stopped before timeline serialization.
  static var actionCensusFilter = std.process.Environment.variable("MATERIA_ACTION_CENSUS");
  static var actionCensusOutput = std.process.Environment.variable("MATERIA_ACTION_CENSUS_OUT");
  static var actionCensusMarker:Null<ActionCensusCalibrationMarker> = null;
  static var actionCensusSeen:Int = 0;
  static var actionCensusRecording:Bool = false;
  static var actionCensusCaptured:Bool = false;
  static final censusEditors:Array<EditorApp> = [];

  static function registerCensusEditor(editor:EditorApp):Void {
    if (actionCensusFilter != null) censusEditors.push(editor);
  }

  static function unregisterCensusEditor(editor:EditorApp):Void {
    if (actionCensusFilter != null) censusEditors.remove(editor);
  }

  /** Exclude earlier setup work; at window end include saves scheduled by the measured action. */
  static function drainCensusWorkspaces():Void {
    for (editor in censusEditors) {
      editor.workspaceSaves.awaitIdle();
      if (!editor.workspaceSaves.isIdle()) throw "Workspace save worker is not idle at the census boundary";
    }
  }

  static function beginActionCensus(name:String):Void {
    if (name != actionCensusFilter) return;
    if (actionCensusOutput == null
      || actionCensusOutput.isEmpty()) {
      throw "MATERIA_ACTION_CENSUS_OUT is required for an action census";
    }
    drainCensusWorkspaces();
    actionCensusSeen++;
    if (actionCensusSeen == 1) actionCensusMarker = ActionCensusCalibrationMarker();
    if (actionCensusSeen == 2) {
      Collector.resetCensus();
      Collector.startCensus(1);
      actionCensusMarker = ActionCensusCalibrationMarker();
      actionCensusRecording = true;
    }
  }
  static function endActionCensus(name:String):Void {
    if (name == actionCensusFilter && actionCensusRecording) {
      drainCensusWorkspaces();
      Collector.stopCensus();
      actionCensusRecording = false;
      final outputPath = actionCensusOutput;
      if (outputPath != null) Collector.writeCensus(outputPath);
      actionCensusCaptured = true;
    }
  }

  // CNC can take several simulation ticks before the executing line changes.
  // Start a tentative window after one changed line warmed the path, then
  // discard it immediately if this tick did not change the line.
  static function beginCncProgressCensus():Void {
    if (actionCensusFilter != "cnc-progress" || actionCensusCaptured || actionCensusSeen == 0) return;
    if (actionCensusOutput == null
      || actionCensusOutput.isEmpty()) {
      throw "MATERIA_ACTION_CENSUS_OUT is required for an action census";
    }
    drainCensusWorkspaces();
    Collector.resetCensus();
    Collector.startCensus(1);
    actionCensusMarker = ActionCensusCalibrationMarker();
    actionCensusRecording = true;
  }
  static function qualifyCncProgressCensus(changed:Bool):Void {
    if (actionCensusFilter != "cnc-progress" || actionCensusCaptured) return;
    if (changed) {
      actionCensusSeen++;
      if (actionCensusSeen == 1) actionCensusMarker = ActionCensusCalibrationMarker();
    } else if (actionCensusRecording) {
      Collector.stopCensus();
      actionCensusRecording = false;
    }
  }

  static var profileSpans = false;
  static var frameGc = FrameGcScheduler.fromSettings(std.process.Environment.variable("MATERIA_FRAME_GC") != "0",
    std.process.Environment.variable);
  static var idleSeconds = 0.0;
  static var idleMarkMicros = 0.0;
  static var renderHost:Null<UiRenderProfileHost> = null;
  static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    final args = std.process.Environment.arguments();
    if (args.length > 0) {
      final mode = args[0];
      final rest = args.slice(1);
      if (mode == "--depth-capture") return DepthCapture.run(rest);
      if (mode == "--presentation-capture") return PresentationCapture.run(rest);
      if (mode == "--inspector-resize") return InspectorResizeTests.run(rest);
      if (mode == "--reference-arms") {
        ReferenceArmsApplicationTests.main();
        return 0;
      }
    }
    try {
      if (std.process.Environment.arguments().length < 2 || std.process.Environment.arguments().length
        > 4) {
        throw "Usage: headless-profile OUTPUT_DIR CYCLES [tab-inspector|inspector-edits|selection-stress|tab-matrix] [HEAP_DUMP_PATH]";
      }
      final output = std.process.Environment.arguments()[0];
      final cycles = (switch Int.parse(std.process.Environment.arguments()[1].trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (cycles == null || cycles < 1) throw "CYCLES must be positive";
      final scenario = (std.process.Environment.arguments().length >= 3
        && (std.process.Environment.arguments()[2] == "tab-inspector"
        || std.process.Environment.arguments()[2] == "inspector-edits"
        || std.process.Environment.arguments()[2] == "selection-stress"
        || std.process.Environment.arguments()[2] == "tab-matrix"
        || std.process.Environment.arguments()[2] == "architecture"
        || std.process.Environment.arguments()[2] == "noop" || std.process.Environment.arguments()[2] == "interaction"
        || std.process.Environment.arguments()[2]
        == "dock-drag" || std.process.Environment.arguments()[2] == "inspector-flows"
        || std.process.Environment.arguments()[2] == "panel-flows" || std.process.Environment.arguments()[2]
        == "component-panels" || std.process.Environment.arguments()[2] == "undo-patch-order"))
        ? std.process.Environment.arguments()[2] : "tab-inspector";
      if (std.process.Environment.arguments().length == 4 && scenario == "tab-inspector"
        && std.process.Environment.arguments()[2] != "tab-inspector") {
        throw "Unknown headless scenario: "
          + std.process.Environment.arguments()[2];
      }
      final heapDumpPath = if (std.process.Environment.arguments().length == 4) std.process.Environment.arguments()[3]
        else if (std.process.Environment.arguments().length == 3
        && std.process.Environment.arguments()[2] != scenario) std.process.Environment.arguments()[2] else null;
      if (!std.fs.Files.metadata(output).isOk()) materia.project.FileAccess.createDirectory(output);
      run(output, cycles, scenario, heapDumpPath);
      return 0;
    } catch (error:Exception) {
      println("Headless editor profile failed: " + '$error');
      return 1;
    }
  }

  static function run(output:String, cycles:Int, scenario:String, heapDumpPath:Null<String>):Void {
    profileSpans = std.process.Environment.variable("HAXEON_PROFILE_SPANS") == "1";
    final fontPath = TestPaths.font();
    if (!std.fs.Files.metadata(fontPath).isOk()) throw "Benchmark font is unavailable: " + fontPath;
    final fonts = FontCollection.create();
    fonts.add(fontPath);
    // The scenarios drive the starter objects ("box", "tower"); a plain editor starts with an empty scene.
    final editor = EditorApp(fonts, output + "/workspace.json", null, {demo: true});
    registerCensusEditor(editor);
    final frame = LayoutFrame(1320.0, 900.0);
    final frames:Array<String> = [];
    final actions:Array<String> = [];
    final retained:Array<String> = [];
    try {
      if (std.process.Environment.variable("MATERIA_UI_RENDER") == "1") {
        if (scenario != "interaction" && scenario != "tab-matrix" && scenario != "selection-stress")
          throw "GPU UI profiling supports interaction, tab-matrix and selection-stress";
        renderHost = UiRenderProfileHost.create(1320, 900);
      }
      submit(editor, frame, frames, "initial");
      drainCensusWorkspaces();
      // MATERIA_ALLOC_CENSUS=<bytes> counts every allocation by type and samples stacks once per that many bytes.
      final censusText = std.process.Environment.variable("MATERIA_ALLOC_CENSUS");
      final censusInterval = censusText == null ? 0 : Int.parse(censusText.trim()).unwrapOr(0);
      if (censusInterval > 0) Collector.startCensus(censusInterval);
      if (scenario == "dock-drag") {
        runDockDragScenario(editor, frame, frames, actions);
      } else if (scenario == "inspector-flows") {
        runInspectorFlowsScenario(editor, frame, cycles, frames, actions);
      } else if (scenario == "panel-flows") {
        runPanelFlowsScenario(editor, frame, output, cycles, frames, actions);
      } else if (scenario == "component-panels") {
        CncRetention.run(fonts, output, cycles, frames);
        runTelemetryFlow(editor, frame, cycles, frames);
      } else if (scenario == "undo-patch-order") {
        runUndoPatchOrder(editor, frame, cycles, frames, actions);
      } else if (scenario == "interaction") {
        runInteractionScenario(editor, frame, output, cycles, frames, actions);
      } else if (scenario == "noop") {
        // Frames where nothing changed: the floor cost of the pipeline for this tree.
        for (cycle in 0...cycles) {
          submit(editor, frame, frames, "noop", cycle);
          action(actions, "noop", cycle);
        }
      } else if (scenario == "tab-matrix") {
        final groups = [["hierarchy", "sensors"], ["console", "telemetry"]];
        for (cycle in 0...cycles) {
          for (group in groups) {
            for (from in group) {
              for (to in group) {
                if (from == to) continue;
                if (editor.workspace.activePanelId != from) {
                  click(editor, Target.tab(editor, from));
                  submit(editor, frame, frames, "setup:" + from, cycle);
                }
                final input = measuredClick(editor, Target.tab(editor, to), from + "->" + to);
                if (editor.workspace.activePanelId != to) throw "Tab did not activate: " + to;
                final name = from + "->" + to;
                submit(editor, frame, frames, name, cycle, input);
                action(actions, name, cycle);
              }
            }
          }
          if ((cycle + 1) % 20 == 0) retained.push(retainedCounts(editor, cycle + 1));
          // The first cycle builds cold caches; the census reports the steady state that follows.
          if (cycle == 0 && censusInterval > 0) Collector.resetCensus();
        }
      } else if (scenario == "architecture") {
        runArchitectureScenario(editor, frame, output, cycles, frames, actions);
      } else if (scenario == "inspector-edits") {
        runInspectorEditScenario(editor, frame, cycles, frames, actions);
      } else if (scenario == "selection-stress") {
        runSelectionStressScenario(editor, frame, cycles, frames, actions);
      } else {
        for (cycle in 0...cycles) {
          click(editor, Target.tab(editor, "sensors"));
          if (editor.workspace.activePanelId != "sensors") throw "Sensors tab did not activate";
          submit(editor, frame, frames, "sensors");
          action(actions, "sensors", cycle);
          click(editor, Target.tab(editor, "hierarchy"));
          if (editor.workspace.activePanelId != "hierarchy") throw "Hierarchy tab did not activate";
          submit(editor, frame, frames, "hierarchy");
          action(actions, "hierarchy", cycle);
          if ((cycle + 1) % 20 == 0) retained.push(retainedCounts(editor, cycle + 1));
        }
        final nameKey = Target.labelled("Name", AccessibilityRole.TextField);
        click(editor, nameKey);
        submit(editor, frame, frames, "inspector-focus");
        action(actions, "inspector-focus", 0);
        editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
        editor.ui.text(UiEventKind.TextInput, "Profile box");
        editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
        submit(editor, frame, frames, "rename");
        action(actions, "rename", 0);
        final box = editor.scene.object("box");
        if (box == null || box.label != "Profile box") throw "Inspector rename did not commit";
      }
      if (actionCensusFilter != null && !actionCensusCaptured)
        throw "Requested action census did not capture its second occurrence: " + actionCensusFilter;
      std.fs.Files.writeText(output + "/frame-timeline.jsonl", frames.join("\n") + "\n").unwrap();
      std.fs.Files.writeText(output + "/actions.jsonl", actions.join("\n") + "\n").unwrap();
      std.fs.Files.writeText(output + "/retained.jsonl", retained.join("\n") + "\n").unwrap();
      renderHost?.save(output + "/render-timeline.jsonl");
      std.fs.Files.writeText(output + "/app-state.json", editor.diagnosticState().toString()).unwrap();
      std.fs.Files.writeText(output + "/frame-gc.json",
        Json.print(CanonicalJson.toJsonValue({
          enabled: frameGc.enabled,
          idleCollections: frameGc.idleCollections,
          forcedCollections: frameGc.forcedCollections,
          idleSeconds: idleSeconds,
          idleMarkMicros: idleMarkMicros,
          totalCollections: Collector.collections().toFloat(),
          totalMarkMicros: Collector.markingSeconds() * 1e6,
          maxPauseMicros: Collector.longestPauseSeconds() * 1e6
        }))).unwrap();
      if (censusInterval > 0) {
        Collector.stopCensus();
        Collector.writeCensus(output + "/census.json");
      }
      if (heapDumpPath != null) {
        frames.truncate(0);
        actions.truncate(0);
        retained.truncate(0);
        Collector.collectFully();
        Collector.writeHeapDump(heapDumpPath);
      }
    } catch (error:Exception) {
      unregisterCensusEditor(editor);
      editor.dispose();
      fonts.dispose();
      renderHost?.dispose();
      throw error;
    }
    unregisterCensusEditor(editor);
    editor.dispose();
    fonts.dispose();
    renderHost?.dispose();
  }

  /**
   * Inspector states that change without a scene revision: a sketch edit starting and ending, a part being created. The
   * inspector must show them on the next frame; with HAXEON_UI_VERIFY_RETENTION=1 every frame is also compared with a fresh build.
   */
  static function runInspectorFlowsScenario(editor:EditorApp,
      frame:LayoutFrame,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    click(editor, Target.tab(editor, "inspector"));
    submit(editor, frame, frames, "setup:inspector");
    final shows = function(label:String):Bool {
      final root = editor.ui.root;
      return root != null && UiQuery.find(root, label, AccessibilityRole.Button) != null;
    };
    for (cycle in 0...cycles) {
      editor.commands.execute("scene.create-part");
      submit(editor, frame, frames, "create-part", cycle);
      if (!shows("Create sketch")) throw "The inspector does not offer a sketch for the new part";
      editor.commands.execute("scene.create-sketch");
      submit(editor, frame, frames, "create-sketch", cycle);
      if (!SceneCadAdapter.of(editor.scene).hasActiveSketchEdit()) throw "The sketch edit did not start";
      if (!shows("Add rectangle"))
        throw "The inspector does not show the sketch tools of the edit that started";
      editor.commands.execute("scene.cancel-sketch");
      submit(editor, frame, frames, "cancel-sketch", cycle);
      if (shows("Add rectangle"))
        throw "The inspector still shows the sketch tools after the edit was cancelled";
      editor.scene.select("box");

      submit(editor, frame, frames, "select-box", cycle);
      action(actions, "inspector-flows", cycle);
    }
  }

  /** Whether any text in the submitted UI contains `text`. */
  static function showsText(editor:EditorApp, text:String):Bool {
    final root = editor.ui.root;
    var found = false;
    if (root != null) {
      root.walk(node -> {
        if (node.text != "" && node.text.contains(text)) found = true;
      });
    }
    return found;
  }

  /** The first text in the submitted UI that starts with `prefix`, or null. */
  static function textStarting(editor:EditorApp, prefix:String):Null<String> {
    final root = editor.ui.root;
    var found:Null<String> = null;
    if (root != null) {
      root.walk(node -> {
        if (found == null && node.text != ""
          && node.text.startsWith(prefix)) {
          found = node.text;
        }
      });
    }
    return found;
  }

  /** Shows the dock panel in the tab group of the inspector, as the editor does when a command opens it. */
  static function showPanel(editor:EditorApp, frame:LayoutFrame, frames:Array<String>, panel:String):Void {
    if (!editor.workspace.isOpen(panel)) editor.workspace.open(panel, "inspector");
    editor.workspace.activate(panel);
    editor.invalidateView();
    submit(editor, frame, frames, "show:" + panel);
    if (editor.workspace.activePanelId != panel) throw "Panel did not activate: " + panel;
  }

  static function runBimFlowsScenario(editor:EditorApp, frame:LayoutFrame, cycles:Int,
      frames:Array<String>):Void {
    final previousLayout = editor.workspace.root;
    editor.workspace.setRoot(DockNode.Panel("bim"));
    showPanel(editor, frame, frames, "bim");
    for (cycle in 0...cycles) {
      frame.width = cycle % 2 == 0 ? 500 : 1320;
      editor.invalidateView();
      submit(editor, frame, frames, "bim-resize", cycle);
    }
    frame.width = 1320;
    editor.workspace.setRoot(previousLayout);
    editor.invalidateView();
    submit(editor, frame, frames, "bim-layout-restored", cycles);
  }

  /**
   * Dock panels that are retained by what they observe, with the inputs each shows changing between frames that do not touch the
   * scene: the Start page's loading, failure, search, category and recent files. With HAXEON_UI_VERIFY_RETENTION=1 every frame is
   * also compared with a fresh build, and the checks here require the change to be on screen.
   */
  static function runPanelFlowsScenario(editor:EditorApp,
      frame:LayoutFrame,
      output:String,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    final host = renderHost;
    if (host != null)
      runPanelFlowsScenarioWithEvents(editor, frame, output, cycles, frames, actions, host.eventPump());
    else
      TestEventRuntime.withEvents(events -> runPanelFlowsScenarioWithEvents(editor, frame, output, cycles, frames,
        actions, events));
  }

  static function runPanelFlowsScenarioWithEvents(editor:EditorApp,
      frame:LayoutFrame,
      output:String,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>,
      events:haxeon.platform.event.EventPump):Void {
    final fonts = editor.ui.buildContext.fonts;
    if (fonts == null) throw "Panel flows scenario requires loaded fonts";
    CncRetention.run(fonts, output, cycles, frames);
    MissionRetention.run(fonts, output, cycles, frames);
    MachineControlRetention.run(fonts, output, cycles, frames);
    runBimFlowsScenario(editor, frame, cycles, frames);
    // A camera panel needs no generated machine to exercise its headless presentation transitions.
    showPanel(editor, frame, frames, "inspection-camera");
    final noAssembly = "Open an assembly to inspect its views.";
    final noHost = "Inspection rendering requires the desktop GPU host.";
    function cameraText(value:String):Null<RenderNode> {
      var found:Null<RenderNode> = null;
      final root = editor.ui.root;
      if (root != null) {
        root.walk(node -> {
          if (node.text == value) found = node;
        });
      }
      return found;
    }
    final originalPresentation = editor.session.presentation;
    for (cycle in 0...cycles) {
      PresentationSessionHosts.of(editor.session).setCurrent(null);
      editor.invalidateView();
      submit(editor, frame, frames, "camera-no-assembly", cycle);
      final before = cameraText(noAssembly);
      if (before == null) throw "Inspection camera does not show the empty assembly state";
      editor.invalidateView();
      submit(editor, frame, frames, "camera-unchanged", cycle);
      // Verification deliberately leaves its fresh reference tree mounted. Identity is checked by the normal replay.
      if (editor.ui.verifyRetentionEvery == 0 && cameraText(noAssembly) != before)
        throw "Unchanged inspection camera was rebuilt";
      PresentationSessionHosts.of(editor.session).setCurrent({
        schemaVersion: 1, definition: "camera-fixture", defaultView: "", views: [], explode: [], procedures: []
      });
      editor.invalidateView();
      submit(editor, frame, frames, "camera-no-host", cycle);
      if (cameraText(noHost) == null || cameraText(noAssembly) != null)
        throw "Inspection camera did not observe the assembly presentation";
    }
    PresentationSessionHosts.of(editor.session).setCurrent(originalPresentation);
    // The host services can be exercised without creating a window or submitting GPU work.
    final host = haxeon.ui.host.UiHostContext.detached(fonts, events);
    final cameraEditor = EditorApp(fonts, output + "/camera-workspace.json", null,
      {hostContext: host, demo: true});
    registerCensusEditor(cameraEditor);
    try {
      final definition:materia.assembly.AssemblyDefinition = {
        schemaVersion: materia.assembly.AssemblyDefinitionCodec.VERSION, id: "camera-fixture", lengthUnit: "m",
        definitions: [{id: "block", connectors: []}],
        occurrences: [{id: "box", definition: "block",
          initialPose: materia.assembly.AssemblyFrames.identity()}], joints: []
      };
      AssemblySessionRuntime.of(cameraEditor.session).installState(definition, null, null, 1.0);
      PresentationSessionHosts.of(cameraEditor.session)
        .setCurrent(materia.project.presentation.Presentations.assembled(definition));
      cameraEditor.switchMode(app.core.ui.EditorMode.Simulate);
      cameraEditor.openInspectionCamera();
      cameraEditor.updatePresentation(0.0);
      cameraEditor.ui.submit(cameraEditor.view(), frame);
      if (!showsText(cameraEditor, "independent view"))
        throw "Standalone view did not initialize the inspection camera";
      showPanel(cameraEditor, frame, frames, "inspection-camera");
      if (!showsText(cameraEditor, "independent view")) throw "Inspection camera controls were not built";
      // The disclosure is named by what it does: open the explode controls, or hide them.
      // The main viewport shows the same controls for its own view, so take the ones in the camera's panel.
      final presentationDisclosure = Target.button(["Explode & procedures",
        "Hide controls"]).beside("independent view");
      for (cycle in 0...cycles) {
        final viewport = cameraEditor.inspectionCamera.viewport;
        if (viewport == null) throw "Inspection camera did not create its viewport";
        click(cameraEditor, presentationDisclosure);
        submit(cameraEditor, frame, frames, "camera-disclosure", cycle);
        if (viewport.presentationControlsExpanded != (cycle % 2 == 0))
          throw "Inspection camera disclosure did not toggle";
        click(cameraEditor, Target.button(["Zoom +"]));
        submit(cameraEditor, frame, frames, "camera-zoom", cycle);
        final current = cameraEditor.session.presentation;
        if (current == null) throw "Inspection camera fixture lost its presentation";
        // The session publishes an edited presentation as a new record, as saving a view does; the viewport compiles
        // its own copy of each record it is given.
        final record = std.wire.JsonWire
          .decode<materia.presentation.AssemblyPresentation>(std.wire.JsonWire.encode(current)).unwrap();
        record.views[0].label = "Camera view " + cycle;
        PresentationSessionHosts.of(cameraEditor.session).setCurrent(record);
        submit(cameraEditor, frame, frames, "camera-view-label", cycle);
        if (!showsText(cameraEditor, "Camera view " + cycle)) throw "Inspection camera ignored its view label";
        // The fitted Select label records its displayed text after layout; consume that feedback before isolating paint.
        submit(cameraEditor, frame, frames, "camera-geometry-settled", cycle);
        // A paint-only input must reconcile the image while preserving the surrounding controls.
        var root = cameraEditor.ui.root;
        final before = root == null ? null : presentationDisclosure.find(root);
        final imageId = viewport.paintNodeId;
        if (root == null || before == null
          || imageId == null) {
          throw "Inspection camera test targets are missing";
        }
        final imageBefore = root.find(imageId);
        if (imageBefore == null) throw "Inspection camera image is missing";
        viewport.setCollisions([app.core.ui.SceneCollisionPair("box", "tower", -0.01 - cycle * 0.001,
          [0, 0, 0], [0, 0, 0], true)]);
        submit(cameraEditor, frame, frames, "camera-live-paint", cycle);
        root = cameraEditor.ui.root;
        if (cameraEditor.ui.verifyRetentionEvery == 0 && (root == null || root.find(imageId) != imageBefore
          || presentationDisclosure.find(root) != before)) {
          throw "Live camera paint replaced its image or rebuilt its controls: cycle=" + cycle
            + " image=" + (root != null && root.find(imageId) == imageBefore)
            + " controls="
            + (root != null && presentationDisclosure.find(root) == before);
        }
        click(cameraEditor, Target.button(["Picture in picture", "Dock"]));
        submit(cameraEditor, frame, frames, "camera-overlay", cycle);
        if (!cameraEditor.inspectionCamera.overlay || cameraEditor.workspace.isOpen("inspection-camera"))
          throw "Inspection camera did not move into its overlay";
        click(cameraEditor, Target.button(["Picture in picture", "Dock"]));
        submit(cameraEditor, frame, frames, "camera-redocked", cycle);
        if (cameraEditor.inspectionCamera.overlay
          || cameraEditor.workspace.activePanelId != "inspection-camera") {
          throw "Inspection camera did not return to its dock";
        }
        submit(cameraEditor, frame, frames, "camera-redock-settled", cycle);
        final beforeHidden = cameraEditor.ui.root;
        final beforeHiddenId = viewport.paintNodeId;
        final beforeHiddenImage = (beforeHidden == null
          || beforeHiddenId == null) ? null : beforeHidden.find(beforeHiddenId);
        showPanel(cameraEditor, frame, frames, "sensors");
        showPanel(cameraEditor, frame, frames, "inspection-camera");
        var paintRoot = cameraEditor.ui.root;
        final paintId = viewport.paintNodeId;
        if (paintRoot == null || paintId == null) throw "Remounted inspection image is missing";
        final mounted = paintRoot.find(paintId);
        if (mounted == null) throw "Remounted inspection image is missing";
        if (cameraEditor.ui.verifyRetentionEvery == 0 && mounted != beforeHiddenImage)
          throw "Unchanged inspection image was rebuilt instead of remounted";
        viewport.setCollisions([app.core.ui.SceneCollisionPair("box", "tower", -0.03 - cycle * 0.001,
          [0, 0, 0], [0, 0, 0], true)]);
        submit(cameraEditor, frame, frames, "camera-remounted-paint", cycle);
        paintRoot = cameraEditor.ui.root;
        if (cameraEditor.ui.verifyRetentionEvery == 0
          && (paintRoot == null || paintRoot.find(paintId) != mounted)) {
          throw "Remounted inspection image was replaced on live paint";
        }
        showPanel(cameraEditor, frame, frames, "sensors");
        viewport.setCollisions([app.core.ui.SceneCollisionPair("box", "tower", -0.02 - cycle * 0.001,
          [0, 0, 0], [0, 0, 0], true)]);
        cameraEditor.workspace.activate("inspection-camera");
        cameraEditor.invalidateView();
        cameraEditor.updatePresentation(0.0);
        cameraEditor.ui.submit(cameraEditor.view(), frame);
        if (!showsText(cameraEditor, "independent view"))
          throw "Standalone view did not remount the inspection camera";
        submit(cameraEditor, frame, frames, "camera-public-remount", cycle);
      }
    } catch (error:Exception) {
      unregisterCensusEditor(cameraEditor);
      cameraEditor.dispose();
      throw error;
    }
    unregisterCensusEditor(cameraEditor);
    cameraEditor.dispose();
    final recent = std.fs.Files.canonical(output).unwrap().toString() + "/recent-file.materia";
    // The bundled examples are found from the repository root, where the editor is launched.
    final started = std.fs.Files.workingDirectory().toString();
    std.fs.Files.setWorkingDirectory(std.fs.Files.canonical("..").unwrap().toString()).unwrap();
    for (cycle in 0...cycles) {
      showPanel(editor, frame, frames, "start");
      final browser = editor.startExamples;
      if (!showsText(editor, "EXAMPLES")
        || !showsText(editor, "UR and FAIRINO reference arms")) {
        throw "The Start page does not list the examples";
      }
      // One input changes per frame, so a missing observation shows as a stale page.
      browser.search("zzz no such example");
      editor.invalidateView();
      submit(editor, frame, frames, "start-search", cycle);
      if (!showsText(editor, "No examples match")) throw "The Start page ignores the search text";
      browser.search("");
      editor.invalidateView();
      submit(editor, frame, frames, "start-search-cleared", cycle);
      browser.selectCategory("CAD & design");
      editor.invalidateView();
      submit(editor, frame, frames, "start-category", cycle);
      if (showsText(editor, "UR and FAIRINO reference arms")) throw "The Start page ignores the category";
      browser.selectCategory("All");
      editor.invalidateView();
      submit(editor, frame, frames, "start-category-all", cycle);
      editor.startFailure = "Could not open the demonstration";
      editor.invalidateView();
      submit(editor, frame, frames, "start-failure", cycle);
      if (!showsText(editor, "Could not open the demonstration")) throw "The Start page does not show a failure";
      editor.startFailure = null;
      editor.invalidateView();
      submit(editor, frame, frames, "start-no-failure", cycle);
      if (showsText(editor, "Could not open the demonstration"))
        throw "The Start page still shows a failure that was cleared";
      editor.preferences.setShowStartPage(false);
      editor.invalidateView();
      submit(editor, frame, frames, "start-startup-off", cycle);
      editor.preferences.setShowStartPage(true);
      editor.invalidateView();
      submit(editor, frame, frames, "start-startup-on", cycle);
      std.fs.Files.writeText(recent, "recent").unwrap();
      editor.preferences.addRecent(recent);
      editor.invalidateView();
      submit(editor, frame, frames, "start-recent", cycle);
      if (!showsText(editor, "recent-file.materia")) throw "The Start page does not list a recent file";
      std.fs.Files.delete(recent).unwrap();
      editor.invalidateView();
      submit(editor, frame, frames, "start-recent-gone", cycle);
      if (showsText(editor, "recent-file.materia"))
        throw "The Start page lists a recent file that no longer exists";
      editor.preferences.forgetRecent(recent);
      // Nothing it observes changed: the page is reused.
      editor.invalidateView();
      submit(editor, frame, frames, "start-unchanged", cycle);
      action(actions, "panel-flows", cycle);
    }
    runTelemetryFlow(editor, frame, cycles, frames);
    // The Project panel follows the variant controller: here a failure it reports, which only the panel shows.
    showPanel(editor, frame, frames, "project");
    if (!showsText(editor, "no source project variants"))
      throw "The Project panel does not say the scene has no variants";
    editor.projectVariants.failure = "Could not load project variant: demonstration";
    editor.invalidateView();
    submit(editor, frame, frames, "project-failure");
    if (!showsText(editor, "demonstration")) throw "The Project panel does not show the failure";
    editor.projectVariants.dismissFailure();
    editor.invalidateView();
    submit(editor, frame, frames, "project-no-failure");
    if (showsText(editor, "demonstration")) throw "The Project panel still shows a dismissed failure";
    std.fs.Files.setWorkingDirectory(started).unwrap();
  }

  /** A removed object's inspector must not patch before the root replaces that selection. */
  static function runUndoPatchOrder(editor:EditorApp,
      frame:LayoutFrame,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    click(editor, Target.tab(editor, "inspector"));
    submit(editor, frame, frames, "undo-setup:inspector");
    for (cycle in 0...cycles) {
      if (!editor.commands.execute("scene.create"))
        throw "Undo ordering fixture could not create its first rectangle";
      final first = editor.scene.selectedId;
      submit(editor, frame, frames, "undo-first-mounted", cycle);
      if (!editor.commands.execute("scene.create"))
        throw "Undo ordering fixture could not create its second rectangle";
      final second = editor.scene.selectedId;
      submit(editor, frame, frames, "undo-second-mounted", cycle);
      if (first == second
        || editor.scene.object(second) == null) {
        throw "Undo ordering fixture did not mount a new object";
      }
      println("UNDO_PATCH_ORDER mounted=" + second);
      if (!editor.commands.execute("editor.undo")) throw "Undo ordering fixture could not undo creation";
      if (editor.scene.object(second) != null
        || editor.scene.selectedId == second) {
        throw "Undo ordering fixture kept the removed object selected";
      }
      submit(editor, frame, frames, "undo-patch-order", cycle);
      action(actions, "undo-patch-order", cycle);
      println("PASS: undo-patch-order removed=" + second);
    }
  }

  /** Telemetry follows the physics and the human workers of a running cell. */
  static function runTelemetryFlow(editor:EditorApp, frame:LayoutFrame, cycles:Int,
      frames:Array<String>):Void {
    final gallery = app.chrome.ExampleCatalog.find("worker-gallery");
    if (gallery == null) throw "The worker gallery example is missing";
    app.chrome.ExampleCatalog.open(editor, gallery);
    // The example plays in real time; the scenario steps it by hand.
    materia.machine.sim.ui.ApplicationSimulation.of(editor).stop();
    showPanel(editor, frame, frames, "bim");
    if (!showsText(editor, "Open or create an .hxon building on the Start page to inspect its BIM hierarchy."))
      throw "BIM dock retained a replaced document";
    showPanel(editor, frame, frames, "telemetry");
    // The line is named by how the run is simulated, which the example decides.
    final frameShown =
      materia.sim.ui.SimulationHostState.of(editor).currentFramePresentation(editor.playback.isActive());
    if (frameShown == null) throw "The worker gallery has no simulation frame";
    if (frameShown.fidelity == materia.sim.SimulationFidelity.Kinematic)
      throw "The worker gallery no longer runs its physics";
    final stepLabel = materia.sim.SimulationCheck.label(frameShown.fidelity) + " step ";
    if (textStarting(editor, stepLabel) == null) throw "Telemetry does not show the physics step";
    final seen:Map<String, Bool> = Map();
    for (cycle in 0...cycles * 3) {
      beginActionCensus("telemetry-step");
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      editor.invalidateView();
      submit(editor, frame, frames, "telemetry-step", cycle);
      final stepText = textStarting(editor, stepLabel);
      if (stepText == null) throw "Telemetry does not show the physics step";
      seen.set(stepText, true);
      if (textStarting(editor, "Zones:") == null) throw "Telemetry does not show the human workers";
    }
    final distinct = [for (key in seen.keys()) key].length;
    if (distinct < cycles) throw "Telemetry did not follow the physics step: " + distinct + " distinct values";
  }

  static function runInspectorEditScenario(editor:EditorApp,
      frame:LayoutFrame,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    click(editor, Target.tab(editor, "inspector"));
    submit(editor, frame, frames, "setup:inspector");
    final initialBox = editor.scene.object("box");
    if (initialBox == null) throw "Inspector property edit scenario has no box object";
    final initialVisible = initialBox.visible;
    final initialX = initialBox.x;
    for (cycle in 0...cycles) {
      if (cycle > 0) {
        final nextSelection = cycle % 2 == 0 ? "box" : "tower";
        editor.scene.select(nextSelection);

        submit(editor, frame, frames, "selection", cycle);
        action(actions, "selection", cycle);
      }
      final visibleKey = Target.labelled("Visible", AccessibilityRole.Checkbox);
      final visibleInput = measuredClick(editor, visibleKey, "property-visible");
      submit(editor, frame, frames, "property-visible", cycle, visibleInput);
      action(actions, "property-visible", cycle);

      final positionKey = Target.labelled("Position X (m)", AccessibilityRole.TextField);
      final positionInput = measuredClick(editor, positionKey, "property-position");
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, '${0.1 + cycle * 0.01}');
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      submit(editor, frame, frames, "property-position", cycle, positionInput);
      action(actions, "property-position", cycle);
      final validMetrics = editor.ui.frameMetrics;
      if (validMetrics == null) throw "Inspector property edit scenario has no valid frame metrics";
      final validPositionNodes = validMetrics.nodeCount;

      final invalidInput = measuredClick(editor, positionKey, "property-invalid");
      editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
      editor.ui.text(UiEventKind.TextInput, "not-a-number");
      editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
      submit(editor, frame, frames, "property-invalid", cycle, invalidInput);
      action(actions, "property-invalid", cycle);
      final invalidMetrics = editor.ui.frameMetrics;
      if (invalidMetrics == null || invalidMetrics.nodeCount
        <= validPositionNodes) {
        throw "Inspector validation error did not reach the submitted tree";
      }
    }
    final box = editor.scene.object("box");
    final boxVisibleToggles = ((cycles + 1) / 2).toInt();
    final expectedVisible = boxVisibleToggles % 2 == 0 ? initialVisible : !initialVisible;
    if (box == null || box.x == initialX
      || box.visible != expectedVisible) {
      throw "Inspector property edit scenario did not apply the expected values";
    }
  }

  /**
   * Frames driven by pointer and keyboard input that leave the tree structure alone: what a user does most of the time.
   * Each action reports the bytes allocated across the input events and the frame, and whether a frame was needed.
   */
  static function runInteractionScenario(editor:EditorApp,
      frame:LayoutFrame,
      output:String,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    click(editor, Target.tab(editor, "inspector"));
    submit(editor, frame, frames, "setup:inspector");
    final nameKey = Target.labelled("Name", AccessibilityRole.TextField);
    final tabA = targetCenter(editor, Target.tab(editor, "hierarchy"));
    final tabB = targetCenter(editor, Target.tab(editor, "sensors"));
    final field = targetCenter(editor, nameKey);
    final results:Map<String, Array<Float>> = Map();
    final dirtyCounts:Map<String, Int> = Map();
    final order:Array<String> = [];
    // MATERIA_INTERACTION_ONLY=hover-enter,hover-other limits the run to those actions (for the allocation census); the other actions are skipped entirely.
    final only = std.process.Environment.variable("MATERIA_INTERACTION_ONLY");
    final measure = (name:String, input:() -> Void) -> {
      final filter = only;
      if (filter != null && !filter.isEmpty() && !filter.split(",").contains(name)) return;
      beginActionCensus(name);
      final before = Collector.allocatedBytes().toFloat();
      input();
      final dirty = editor.ui.isDirty();
      submit(editor, frame, frames, name);
      // Up to the end of the frame: the harness's own timeline record is not the UI's allocation.
      final bytes = lastFrameAllocatedAt - before;
      var series = results.get(name);
      if (series == null) {
        series = [];
        results.set(name, series);
        dirtyCounts.set(name, 0);
        order.push(name);
      }
      series.push(bytes);
      if (dirty) {
        final count:Int = Present.of(dirtyCounts.get(name));
        dirtyCounts.set(name, count + 1);
      }
    };
    // Unfocused: hovering and scrolling the way a user moves around the editor.
    for (cycle in 0...cycles) {
      final wobble = cycle % 2 == 0 ? 1.0 : -1.0;
      measure("hover-enter", () -> editor.ui.pointerMove(tabA.x, tabA.y));
      measure("hover-inside", () -> editor.ui.pointerMove(tabA.x + wobble, tabA.y));
      measure("hover-other", () -> editor.ui.pointerMove(tabB.x, tabB.y));
      measure("hover-field", () -> editor.ui.pointerMove(field.x, field.y));
      measure("hover-away", () -> editor.ui.pointerMove(tabA.x, tabA.y));
      final beforeY = targetCenter(editor, nameKey).y;
      measure("scroll-inspector", () -> editor.ui.scroll(field.x, field.y, 0.0, 30.0 * wobble));
      // A scroll must still move the content: it is applied by layout feedback, not by rebuilding.
      if (cycle == 0 && (only == null || only.isEmpty()) && targetCenter(editor,
        nameKey).y == beforeY) {
        throw "Scrolling the inspector did not move its content";
      }
      measure("idle", () -> {});
      action(actions, "interaction", cycle);
    }
    // Focused: typing into the inspector's name field.
    click(editor, nameKey);
    submit(editor, frame, frames, "setup:focus");
    for (cycle in 0...cycles) {
      measure("type-char", () -> editor.ui.text(UiEventKind.TextInput, "a"));
      // The typed frame patched the field in place. Rebuilding everything from scratch must give the same tree.
      if ((cycle == 1 || cycle == 7) && (only == null || only.isEmpty())) {
        // The event dispatcher writes hover and press flags onto live nodes, and a fresh build only sets them on widgets that read
        // them, so those two annotations are not compared; everything else (structure, text, geometry, focus) is.
        final pointerFlags = std.regex.Regex.compile(" ?(states=)?(hovered|pressed)").unwrap();
        final patched = pointerFlags.replace(editor.ui.dumpTree(), "");
        editor.ui.setTheme(editor.ui.buildContext.theme);
        submit(editor, frame, frames, "verify:rebuild");
        final rebuilt = pointerFlags.replace(editor.ui.dumpTree(), "");
        if (patched != rebuilt) {
          std.fs.Files.writeText(output + "/patched.tree", patched).unwrap();
          std.fs.Files.writeText(output + "/rebuilt.tree", rebuilt).unwrap();
          throw "An in-place patch and a full rebuild produced different trees (see patched.tree and rebuilt.tree)";
        }
      }
      measure("type-backspace", () -> editor.ui.key(UiEventKind.KeyDown, UiKey.Backspace));
      measure("idle-focused", () -> {});
      action(actions, "typing", cycle);
    }
    final lines:Array<{action:String, medianBytes:Float, maxBytes:Float, dirtyFrames:Null<Int>, cycles:Int}> = [];
    for (name in order) {
      final series = results.get(name);
      if (series == null) continue;
      final values = series.slice((cycles / 4).toInt());
      values.sort((a, b) -> std.Comparison.compare(a, b));
      lines.push({
        action: name,
        medianBytes: values[(values.length / 2).toInt()],
        maxBytes: values[values.length - 1],
        dirtyFrames: dirtyCounts.get(name),
        cycles: cycles
      });
    }
    std.fs.Files.writeText(output + "/interaction.json", Json.print(CanonicalJson.toJsonValue(lines))).unwrap();
  }

  /** The tab group holding `panelId`, or null when it is not docked. */
  static function tabGroupOf(node:DockNode, panelId:String):Null<Array<String>> {
    switch (node) {
      case DockNode.Panel(id):
        return id == panelId ? [id] : null;
      case DockNode.Tabs(ids, _):
        return ids.contains(panelId) ? ids : null;
      case DockNode.Split(_, _, first, second):
        final found = tabGroupOf(first, panelId);
        return found ?? tabGroupOf(second, panelId);
      case DockNode.Empty:
        return null;
    }
  }

  /** Drags a tab onto another pane's tab strip and checks the dock model moved it: the drop targets must survive retained panes. */
  static function runDockDragScenario(editor:EditorApp,
      frame:LayoutFrame,
      frames:Array<String>,
      actions:Array<String>):Void {
    // Open the bottom dock explicitly since Console/Telemetry start closed by default.
    EditorWorkspaceLayout.showPanel(editor.workspace, "console");
    EditorWorkspaceLayout.showPanel(editor.workspace, "telemetry");
    // Warm every pane's cache first: hover each tab so a stale retained pane would show up during the drag.
    for (name in ["hierarchy", "sensors", "console", "telemetry"]) {
      final at = targetCenter(editor, Target.tab(editor, name));
      editor.ui.pointerMove(at.x, at.y);
      submit(editor, frame, frames, "warm:" + name);
    }
    submit(editor, frame, frames, "warm:settle");
    final before = tabGroupOf(editor.workspace.root, "console");
    if (before == null
      || before.contains("hierarchy")) {
      throw "Drag scenario expects console and hierarchy in different panes";
    }
    final source = targetCenter(editor, Target.tab(editor, "console"));
    final target = targetCenter(editor, Target.tab(editor, "hierarchy"));
    editor.ui.pointerDown(source.x, source.y, 0);
    submit(editor, frame, frames, "drag:down");
    for (step in 1...9) {
      final t = step / 8.0;
      editor.ui.pointerMove(source.x + (target.x - source.x) * t, source.y + (target.y - source.y) * t + 2.0);
      submit(editor, frame, frames, "drag:move");
    }
    editor.ui.pointerUp(target.x, target.y, 0);
    submit(editor, frame, frames, "drag:up");
    submit(editor, frame, frames, "drag:settle");
    final after = tabGroupOf(editor.workspace.root, "console");
    if (after == null || !after.contains("hierarchy"))
      throw "Dragging a tab onto another pane's strip did not dock it there: " + '$after';
    action(actions, "dock-drag", 0);
    println("dock-drag: console docked with " + after.join(","));
  }

  static function targetCenter(editor:EditorApp, target:Target):{x:Float, y:Float} {
    final root = editor.ui.root;
    if (root == null) throw "UI tree is not ready";
    final node = target.find(root);
    final resolved = node?.resolved;
    if (node == null || resolved == null) throw "Benchmark target is unavailable: " + target.name;
    final bounds = resolved.clippedViewportBounds();
    return {x: bounds.x + bounds.width / 2, y: bounds.y + bounds.height / 2};
  }

  static function runSelectionStressScenario(editor:EditorApp,
      frame:LayoutFrame,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    click(editor, Target.tab(editor, "inspector"));
    submit(editor, frame, frames, "setup:inspector");
    for (cycle in 0...cycles) {
      beginActionCensus("selection");
      editor.scene.select(cycle % 2 == 0 ? "tower" : "box");

      submit(editor, frame, frames, "selection", cycle);
      action(actions, "selection", cycle);
    }
  }

  /** Exercises the expensive editor boundaries called out in the architecture plan. */
  static function runArchitectureScenario(editor:EditorApp,
      frame:LayoutFrame,
      output:String,
      cycles:Int,
      frames:Array<String>,
      actions:Array<String>):Void {
    var started = std.time.Clock.unixTime();
    SceneCadAdapter.of(editor.scene).createBracket();
    final bracketId = editor.scene.selectedId;
    for (cycle in 0...cycles)
      SceneCadAdapter.of(editor.scene).setBracketWallThickness(bracketId, 0.003 + (cycle % 7) * 0.0001);
    action(actions, "cad-parameter-edits", 0);
    submit(editor, frame, frames, "architecture:cad-parameter-edits", 0);
    final cadSeconds = std.time.Clock.unixTime() - started;

    started = std.time.Clock.unixTime();
    final bimSeconds = std.time.Clock.unixTime() - started;
    final records:Array<SceneObjectData> = [];
    for (index in 0...10000) {
      final moving = index < 500;
      records.push(SceneObjectData {
        id = "stress-" + index,
        label = "Stress object " + index,
        type = "rectangle",
        x = (index % 100) * 0.15,
        y = (index / 100).toInt() * 0.15,
        z = 0.0,
        width = 0.1,
        height = 0.1,
        depth = 0.1,
        collisionEnabled = true,
        dynamicBody = moving,
        mass = 1.0,
        red = 0.3,
        green = 0.5,
        blue = 0.7,
        visible = true
      });
    }
    started = std.time.Clock.unixTime();
    final sceneLoadPhases = Map<String, Float>();
    final candidate = EditorScene(records, null, sceneLoadPhases);
    final sceneLoadSeconds = std.time.Clock.unixTime() - started;
    final sceneLoadPhaseSummary = candidate.loadProfileSummary();
    if (candidate.objects.length
      != records.length) {
      throw 'Loaded ${candidate.objects.length} scene objects from ${records.length} records';
    }
    action(actions, "load-10k-scene", 0);

    started = std.time.Clock.unixTime();
    candidate.setPosition("stress-9999", 0, 0.25);
    final nudgeSeconds = std.time.Clock.unixTime() - started;
    action(actions, "single-object-nudge", 0);

    started = std.time.Clock.unixTime();
    for (cycle in 0...cycles) {
      for (index in 0...500) {
        candidate.setPositionXY("stress-" + index,
          (index % 100) * 0.15 + cycle * 0.001,
          (index / 100).toInt() * 0.15);
      }
    }
    final movingSeconds = std.time.Clock.unixTime() - started;
    action(actions, "move-500-objects", 0);

    final position = candidate.object("stress-9999");
    if (position == null) throw "Architecture scenario lost its selected stress object";
    final stressY = position.y;
    var previousX = position.x;
    for (cycle in 0...1000) {
      final fromX = previousX;
      final nextX = 0.25 + (cycle % 2) * 0.01;
      candidate.document.apply(EditOperation("Stress move " + cycle,
        () -> candidate.setPositionXY("stress-9999", nextX, stressY),
        () -> candidate.setPositionXY("stress-9999", fromX, stressY)));
      previousX = nextX;
    }
    if (candidate.document.history.undoCount
      < 1000) {
      throw 'Expected 1,000 distinct moves, found ${candidate.document.history.undoCount}';
    }
    started = std.time.Clock.unixTime();
    for (_ in 0...1000) {
      if (!candidate.document.undo()) throw "Undo history ended during stress scenario";
    }
    final undo1000Seconds = std.time.Clock.unixTime() - started;

    // Repeated add/remove edits expose the retained payload cost of structural history.
    final structuralAllocatedBefore = Collector.allocatedBytes().toFloat();
    started = std.time.Clock.unixTime();
    for (_ in 0...20) {
      if (!candidate.deleteSelected()) throw "Structural history could not delete an object";
      if (!candidate.createRectangle()) throw "Structural history could not recreate an object";
    }
    final structuralHistorySeconds = std.time.Clock.unixTime() - started;
    final structuralAllocatedBytes = Collector.allocatedBytes().toFloat() - structuralAllocatedBefore;
    final structuralHistoryOperations = candidate.document.history.undoCount;
    if (structuralHistoryOperations
      != 40) {
      throw 'Expected 40 structural history entries, found $structuralHistoryOperations';
    }
    for (_ in 0...40) {
      if (!candidate.document.undo()) throw "Structural history ended before undo";
    }
    if (candidate.objects.length != 10000) throw "Structural history undo did not restore the 10,000-object scene";
    for (_ in 0...40) {
      if (!candidate.document.redo()) throw "Structural history ended before redo";
    }
    if (candidate.objects.length != 10000) throw "Structural history redo did not restore the 10,000-object scene";
    final structuralHistoryEstimatedBytes = candidate.document.history.estimatedRetainedBytes;
    action(actions, "structural-history-40-edits", 0);

    final staticPickSamples:Array<Float> = [];
    final emptyViewSamples:Array<Float> = [];
    final viewBuildSamples:Array<Float> = [];
    final viewPickSamples:Array<Float> = [];
    final movingPoses:Array<materia.sim.runtime.SimulationPoseVisual> = [];
    for (index in 1...501) {
      final id = "stress-" + index;
      final item = candidate.object(id);
      if (item == null) throw "Moving profile object is missing: " + id;
      movingPoses.push({id: id, position: [item.x, item.y, item.z], rotation: [0.0, 0.0, 0.0, 1.0]});
    }
    candidate.prepareFrame();
    for (sample in 0...6) {
      started = std.time.Clock.unixTime();
      final staticHit = candidate.pickRay(0.15, 0.0, 10.0, 0.0, 0.0, -1.0);
      final staticPickSeconds = std.time.Clock.unixTime() - started;
      started = std.time.Clock.unixTime();
      candidate.configureRenderView(SceneView(), Transform.identity());
      final emptyViewSeconds = std.time.Clock.unixTime() - started;
      started = std.time.Clock.unixTime();
      final view = SceneView();
      candidate.configureRenderView(view, Transform.identity(), movingPoses);
      final viewBuildSeconds = std.time.Clock.unixTime() - started;
      started = std.time.Clock.unixTime();
      final viewHit = candidate.pickRayWithView(view, PerspectiveRay(0.15, 0.0, 10.0, 0.0, 0.0, -1.0));
      final viewPickSeconds = std.time.Clock.unixTime() - started;
      if (staticHit != viewHit) throw "View picking disagrees with the authored scene";
      if (sample > 0) {
        staticPickSamples.push(staticPickSeconds);
        emptyViewSamples.push(emptyViewSeconds);
        viewBuildSamples.push(viewBuildSeconds);
        viewPickSamples.push(viewPickSeconds);
      }
    }
    final staticPickMedianSeconds = medianDuration(staticPickSamples);
    final emptyViewMedianSeconds = medianDuration(emptyViewSamples);
    final viewBuildMedianSeconds = medianDuration(viewBuildSamples);
    final viewPickMedianSeconds = medianDuration(viewPickSamples);
    action(actions, "perspective-picking-500-moving", 0);

    // Separate snapshot capture from BVH construction after the end-to-end timings.
    // Ignore the first sample to exclude one-time allocator and code-path warmup.
    final snapshotSamples:Array<Float> = [];
    final spatialSamples:Array<Float> = [];
    for (sample in 0...6) {
      started = std.time.Clock.unixTime();
      final measuredSnapshot = candidate.scene.snapshot();
      final snapshotSeconds = std.time.Clock.unixTime() - started;
      measuredSnapshot.dispose();

      started = std.time.Clock.unixTime();
      final measuredSpatial = SpatialIndex.create(candidate.snapshot);
      final spatialSeconds = std.time.Clock.unixTime() - started;
      measuredSpatial.dispose();

      if (sample > 0) {
        snapshotSamples.push(snapshotSeconds);
        spatialSamples.push(spatialSeconds);
      }
    }
    final spatialSnapshotMedianSeconds = medianDuration(snapshotSamples);
    final spatialIndexMedianSeconds = medianDuration(spatialSamples);
    candidate.dispose();
    action(actions, "undo-1000-edits", 0);

    SensorConfiguration.of(editor.session).model.collisionApproximation = CollisionApproximation.None;
    for (index in 1...500) {
      final link =
        SensorConfiguration.of(editor.session).model.addLink(materia.robot.model.Link("Profile link " + index,
        "profile/link-" + index));
      final joint = materia.robot.model.Joint("Profile joint " + index,
        materia.robot.model.JointType.Fixed,
        SensorConfiguration.of(editor.session).model.links[index - 1],
        link,
        "profile/joint-" + index);
      joint.childFramePosition = [0.1, 0.0, 0.0];
      SensorConfiguration.of(editor.session).model.addJoint(joint);
    }
    if (!materia.machine.sim.ui.ApplicationSimulation.of(editor).rebuild(SensorConfiguration.of(editor.session),
      editor.scene)) {
      throw "500-link simulation profile could not build: "
        + materia.machine.sim.ui.ApplicationSimulation.of(editor).error;
    }
    for (cycle in 0...cycles) {
      materia.machine.sim.ui.ApplicationSimulation.of(editor).step();
      materia.machine.sim.ui.ApplicationSimulation.of(editor).capturePresentationSnapshot();
      submit(editor, frame, frames, "architecture:simulation-presentation", cycle);
    }
    action(actions, "simulation-presentation-500-links", 0);
    materia.machine.sim.ui.ApplicationSimulation.of(editor).stop();

    final projectHistory = editor.session.document.history;
    for (_ in 0...1100) {
      editor.session.document.apply(EditOperation("History operation limit", () -> {},
        () -> {}));
    }
    final budgetedOperationCount = projectHistory.undoCount;
    for (_ in 0...3) {
      editor.session.document.apply(EditOperation("History byte limit", () -> {},
        () -> {}, null, null, null, (ProjectDocumentSession.MAX_HISTORY_ESTIMATED_BYTES * 3 / 4).toInt()));
    }
    final budgetedEstimatedBytes = projectHistory.estimatedRetainedBytes;
    if (budgetedOperationCount != ProjectDocumentSession.MAX_HISTORY_OPERATIONS || projectHistory.undoCount
      > ProjectDocumentSession.MAX_HISTORY_OPERATIONS || projectHistory.undoCount != 1 || budgetedEstimatedBytes
      > ProjectDocumentSession.MAX_HISTORY_ESTIMATED_BYTES) {
      throw "Project edit history exceeded its configured budget";
    }
    if (!projectHistory.undo() || !projectHistory.redo() || projectHistory.estimatedRetainedBytes
      != budgetedEstimatedBytes) {
      throw "Project history budget accounting changed across undo/redo";
    }
    action(actions, "project-history-budget", 0);
    std.fs.Files.writeText(output + "/architecture-summary.json",
      Json.print(CanonicalJson.toJsonValue({
        sceneObjects: records.length,
        movingObjects: 500,
        articulatedLinks: 500,
        cycles: cycles,
        cadParameterSeconds: cadSeconds,
        bimOpeningSeconds: bimSeconds,
        sceneLoadSeconds: sceneLoadSeconds,
        sceneLoadPhases: sceneLoadPhaseSummary,
        singleObjectNudgeSeconds: nudgeSeconds,
        movingObjectEditsSeconds: movingSeconds,
        undo1000Seconds: undo1000Seconds,
        structuralHistoryOperations: structuralHistoryOperations,
        structuralHistorySeconds: structuralHistorySeconds,
        structuralAllocatedBytes: structuralAllocatedBytes,
        structuralHistoryEstimatedBytes: structuralHistoryEstimatedBytes,
        staticPickMedianSeconds: staticPickMedianSeconds,
        emptyViewMedianSeconds: emptyViewMedianSeconds,
        viewBuildMedianSeconds: viewBuildMedianSeconds,
        viewPickMedianSeconds: viewPickMedianSeconds,
        budgetedOperationCount: budgetedOperationCount,
        budgetedFinalOperationCount: projectHistory.undoCount,
        budgetedEstimatedBytes: budgetedEstimatedBytes,
        spatialSnapshotMedianSeconds: spatialSnapshotMedianSeconds,
        spatialIndexMedianSeconds: spatialIndexMedianSeconds,
        spatialCacheSamples: snapshotSamples.length
      }))).unwrap();
  }

  static function medianDuration(samples:Array<Float>):Float {
    samples.sort((lhs, rhs) -> std.Comparison.compare(lhs, rhs));
    return samples[(samples.length / 2).toInt()];
  }

  static function retainedCounts(editor:EditorApp, cycle:Int):String {
    return Json.print(CanonicalJson.toJsonValue({
      cycle: cycle,
      workspaceListeners: editor.workspace.listenerCount,
      state: editor.ui.stateStore.diagnosticCounts(),
      styles: editor.ui.buildContext.diagnosticStyleCounts()
    }));
  }

  /** The allocation counter as the last frame ended, before the timeline record for it was serialized. */
  static var lastFrameAllocatedAt = 0.0;

  static function submit(editor:EditorApp,
      frame:LayoutFrame,
      output:Array<String>,
      actionName:String,
      ?cycle:Int,
      ?input:InputProbe):Void {
    final subtrees:Array<{name:String, preparationSeconds:Float, buildSeconds:Float, nodeCount:Int}> = [];
    editor.ui.buildContext.buildProbe = (name, preparationSeconds, buildSeconds, nodes) -> {
      subtrees.push({
        name: name,
        preparationSeconds: preparationSeconds,
        buildSeconds: buildSeconds,
        nodeCount: nodes
      });
    };
    if (profileSpans && input != null) std.profile.ProfileSpan.begin("tab/" + actionName + "/frame");
    // Scalar counters bracket every frame, including pilot frames without an input probe.
    final frameCollectionsBefore = Collector.collections().toFloat();
    final framePauseBefore = Collector.markingSeconds() * 1e6;
    final started = std.time.Clock.unixTime();
    frameGc.beginFrame();
    editor.submit(frame);
    renderHost?.render(editor.ui, frame);
    frameGc.endFrame();
    lastFrameAllocatedAt = Collector.allocatedBytes().toFloat();
    endActionCensus(actionName);
    final frameCollectionsAfter = Collector.collections().toFloat();
    final framePauseAfter = Collector.markingSeconds() * 1e6;
    editor.ui.buildContext.buildProbe = null;
    final elapsed = std.time.Clock.unixTime() - started;
    if (profileSpans && input != null) std.profile.ProfileSpan.end("tab/" + actionName + "/frame");
    final metrics = editor.ui.frameMetrics;
    if (metrics == null) throw "UI frame metrics are unavailable";
    var allocatedBytes:Null<Float> = null;
    var gcCollections:Null<Float> = null;
    var gcMarkMicros:Null<Float> = null;
    var inputAllocatedBytes:Null<Float> = null;
    var inputGcCollections:Null<Float> = null;
    var inputGcMarkMicros:Null<Float> = null;
    var submitAllocatedBytes:Null<Float> = null;
    var submitGcCollections:Null<Float> = null;
    var submitGcMarkMicros:Null<Float> = null;
    if (input != null) {
      final allocatedAfter = Collector.allocatedBytes().toFloat();
      final collectionsAfter = Collector.collections().toFloat();
      final markAfter = Collector.markingSeconds() * 1e6;
      allocatedBytes = allocatedAfter - input.allocatedBefore;
      gcCollections = collectionsAfter - input.collectionsBefore;
      gcMarkMicros = markAfter - input.markBefore;
      inputAllocatedBytes = input.allocatedAfter - input.allocatedBefore;
      inputGcCollections = input.collectionsAfter - input.collectionsBefore;
      inputGcMarkMicros = input.markAfter - input.markBefore;
      submitAllocatedBytes = allocatedAfter - input.allocatedAfter;
      submitGcCollections = collectionsAfter - input.collectionsAfter;
      submitGcMarkMicros = markAfter - input.markAfter;
    }
    output.push(Json.print(CanonicalJson.toJsonValue({
      frame: metrics.frameNumber,
      action: actionName,
      cycle: cycle,
      inputSeconds: input?.seconds,
      inputPhases: input?.phases,
      allocatedBytes: allocatedBytes,
      gcCollections: gcCollections,
      gcMarkMicros: gcMarkMicros,
      inputAllocatedBytes: inputAllocatedBytes,
      inputGcCollections: inputGcCollections,
      inputGcMarkMicros: inputGcMarkMicros,
      submitAllocatedBytes: submitAllocatedBytes,
      submitGcCollections: submitGcCollections,
      submitGcMarkMicros: submitGcMarkMicros,
      startedAtSeconds: started,
      frameGcEnabled: frameGc.enabled,
      frameSeconds: elapsed,
      frameGcCollections: frameCollectionsAfter - frameCollectionsBefore,
      frameGcPauseMicros: framePauseAfter - framePauseBefore,
      submitSeconds: metrics.submitSeconds,
      viewSeconds: metrics.viewSeconds,
      treeAndStyleSeconds: metrics.treeAndStyleSeconds,
      nativeLayoutSeconds: metrics.nativeLayoutSeconds,
      reconcileSeconds: metrics.reconcileSeconds,
      nodeCount: metrics.nodeCount,
      styleResolutions: metrics.styleResolutions,
      styleCacheHits: metrics.styleCacheHits,
      styleCacheMisses: metrics.styleCacheMisses,
      styleChangedNodes: metrics.styleChangedNodes,
      subtrees: subtrees
    })));
    renderHost?.record(actionName, cycle, started, elapsed, metrics);
    // The interaction is over; a real host would now be idle.
    if (input != null) {
      final idleStarted = std.time.Clock.unixTime();
      final idleMarkBefore = Collector.markingSeconds() * 1e6;
      frameGc.idle();
      idleSeconds += std.time.Clock.unixTime() - idleStarted;
      idleMarkMicros += Collector.markingSeconds() * 1e6 - idleMarkBefore;
    }
  }

  static function measuredClick(editor:EditorApp, target:Target, actionName:String):InputProbe {
    beginActionCensus(actionName);
    final allocatedBefore = Collector.allocatedBytes().toFloat();
    final collectionsBefore = Collector.collections().toFloat();
    final markBefore = Collector.markingSeconds() * 1e6;
    if (profileSpans) std.profile.ProfileSpan.begin("tab/" + actionName + "/input");
    final started = std.time.Clock.unixTime();
    final phases = click(editor, target);
    final seconds = std.time.Clock.unixTime() - started;
    if (profileSpans) std.profile.ProfileSpan.end("tab/" + actionName + "/input");
    return {
      seconds: seconds,
      phases: phases,
      allocatedBefore: allocatedBefore,
      allocatedAfter: Collector.allocatedBytes().toFloat(),
      collectionsBefore: collectionsBefore,
      collectionsAfter: Collector.collections().toFloat(),
      markBefore: markBefore,
      markAfter: Collector.markingSeconds() * 1e6
    };
  }

  static function click(editor:EditorApp, target:Target):ClickPhases {
    final lookupStarted = std.time.Clock.unixTime();
    final root = editor.ui.root;
    if (root == null) throw "UI tree is not ready";
    final node = target.find(root);
    final resolved = node?.resolved;
    if (node == null || resolved == null) throw "Benchmark target is unavailable: " + target.name;
    final lookupDone = std.time.Clock.unixTime();
    final bounds = resolved.clippedViewportBounds();
    if (bounds.width <= 0 || bounds.height <= 0) throw "Benchmark target is outside the viewport: " + target.name;
    final x = bounds.x + bounds.width / 2;
    final y = bounds.y + bounds.height / 2;
    final boundsDone = std.time.Clock.unixTime();
    editor.ui.pointerDown(x, y, 0);
    final downDone = std.time.Clock.unixTime();
    final eventPhases:PointerUpPhases = {
      hitTestSeconds: 0.0,
      pointerDispatchSeconds: 0.0,
      clickDispatchSeconds: 0.0,
      clickCaptureSeconds: 0.0,
      clickTargetSeconds: 0.0,
      clickBubbleSeconds: 0.0,
      hoverSeconds: 0.0
    };
    editor.ui.events.pointerUpProbe = (stage, seconds) -> {
      switch (stage) {
        case "hitTestSeconds":
          eventPhases.hitTestSeconds = seconds;
        case "pointerDispatchSeconds":
          eventPhases.pointerDispatchSeconds = seconds;
        case "clickDispatchSeconds":
          eventPhases.clickDispatchSeconds = seconds;
        case "clickCaptureSeconds":
          eventPhases.clickCaptureSeconds = seconds;
        case "clickTargetSeconds":
          eventPhases.clickTargetSeconds = seconds;
        case "clickBubbleSeconds":
          eventPhases.clickBubbleSeconds = seconds;
        case "hoverSeconds":
          eventPhases.hoverSeconds = seconds;
      }
    };
    editor.ui.pointerUp(x, y, 0);
    editor.ui.events.pointerUpProbe = null;
    final upDone = std.time.Clock.unixTime();
    return {
      lookupSeconds: lookupDone - lookupStarted,
      boundsSeconds: boundsDone - lookupDone,
      pointerDownSeconds: downDone - boundsDone,
      pointerUpSeconds: upDone - downDone,
      eventPhases: eventPhases
    };
  }

  static function action(output:Array<String>, name:String, cycle:Int):Void {
    output.push(Json.print(CanonicalJson.toJsonValue({
      action: name,
      cycle: cycle,
      timeSeconds: std.time.Clock.unixTime()
    })));
  }
}

/** A control the profile clicks, found as a user finds it: by its accessible role and label. */
class Target {
  /** What failure messages call it. */
  public final name:String;

  /** Text in the panel the control belongs to, where several panels show the same control. */
  final landmark:Null<String>;

  function new(name:String, final match:(RenderNode) -> Bool, ?landmark:String) {
    this.name = name;
    this.landmark = landmark;
  }

  public function find(root:RenderNode):Null<RenderNode> {
    final text = landmark;
    return text == null ? UiQuery.first(root, match) : findBeside(root, text);
  }

  function findBeside(root:RenderNode, text:String):Null<RenderNode> {
    final anchor = UiQuery.first(root, node -> node.text.contains(text));
    return anchor == null ? null : UiQuery.nearest(anchor, match);
  }

  /** This control in the panel that shows `text`. */
  public function beside(text:String):Target return Target(name + " beside \"" + text + "\"", match, text);

  /** The tab of dock panel `panelId`, named by its title (and its badge count, when it shows one). */
  public static function tab(editor:EditorApp, panelId:String):Target {
    final descriptor = editor.workspace.get(panelId);
    if (descriptor == null) throw "Unknown dock panel: " + panelId;
    final title = descriptor.title;
    return Target(title + " tab", node -> {
      final semantics = node.semantics;
      final label = semantics?.label;
      return semantics != null && semantics.role == AccessibilityRole.Tab && label != null
        && (label == title || label.startsWith(title + ", "));
    });
  }

  /** The control labelled `label` of `role`. */
  public static function labelled(label:String, role:AccessibilityRole):Target
    return Target(label, node -> UiQuery.labelled(node, label, role));

  /** The button labelled any of `labels`: one whose label names the state it toggles. */
  public static function button(labels:Array<String>):Target
    return Target(labels.join(" / "), node -> {
      final semantics = node.semantics;
      final label = semantics?.label;
      return semantics != null && semantics.role == AccessibilityRole.Button && label != null
        && labels.contains(label);
    });
}
