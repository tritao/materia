package app.ui;

import app.Main;
import app.Main.EditorSession;
import app.Main.ReferenceEditorApp;
import app.core.project.SceneFileDialogs;
import app.core.ui.LaunchContributor.LaunchContributors;
import app.core.ui.LaunchContributor.LaunchEnvironmentPose;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.workbench.Workbench.WorkbenchHost;
import app.editor.chrome.ExampleCatalog;
import app.headless.DesignProject;
import app.headless.ProjectSourceLoader;
import app.project.PreviewPerformanceTrace;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.simulation.ApplicationSimulation;
import app.simulation.SimulationSessionController;
import app.workbench.BuiltinWorkbenches;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventPump;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import haxeon.ui.host.UiHostOptions.Capture;
import haxeon.ui.host.UiHostOptions.CaptureTrigger;
import haxeon.ui.theme.Theme;
import humankit.ui.HumanLaunchContributor;
import materia.project.CanonicalJson;
import materia.project.JsonText;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** Narrow `LaunchHost` adapter exposing `ReferenceEditorApp` to domain `LaunchContributor`s. */
private class EditorLaunchHost implements LaunchHost {
  public function new(final app:ReferenceEditorApp) {}

  public function editor():WorkbenchHost return app;

  public function events():Null<EventPump> return app.hostContext?.events;

  public function requestFrame():Void app.hostContext?.requestFrame();

  public function openExampleDocument(path:String):Void {
    app.session.openExample(path);
    app.documentChanged();
  }

  public function selectFirstObjectOfKind(kind:String):Void {
    for (record in app.scene.records()) {
      if (record.type == kind) {
        app.scene.select(record.id);
        break;
      }
    }
  }

  public function rebuildAndRunSimulation(advanceTicks:Int, realtime:Bool):Void {
    app.simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!app.simulation.rebuild(app.sensors, app.scene, app.session)) {
      throw 'Worker demo simulation failed: ${app.simulation.error}';
    }
    for (_ in 0...advanceTicks) app.simulation.step();
    if (realtime) app.simulation.start();
  }

  public function simulationStep():Void app.simulation.step();

  public function simulationTimestep():Float return app.simulation.timestep;

  public function environmentPoses():Array<LaunchEnvironmentPose>
    return [for (entry in app.simulation.environmentVisualState()) {id: entry.id, position: entry.position}];

  public function primaryRobotId():String return app.sensors.robotId;

  public function toggleSketchSlice():Void app.perspectiveViewport?.toggleSlice();
}

/** CLI argument parsing, headless snapshot runner, desktop host setup, live-reload state, and diagnostics for `Main`. */
class EditorLauncher {
  public static function main():Int {
    BuiltinWorkbenches.ensureFactoriesInstalled();
    final contributors = LaunchContributors.createWithDefaults();
    final args = #if wasm ([]:Array<String>) #else std.process.Environment.arguments() #end;
    for (arg in args) {
      if (!ownsCoreArgument(arg) && !contributors.ownsArgument(arg)) {
        println(usageText(contributors));
        return 2;
      }
    }

    if (args.contains("--snapshot")) return runSnapshot(args, contributors);
    final live = open(args);
    while (live.tick()) {}
    return live.close();
  }

  static function ownsCoreArgument(arg:String):Bool
    return Runtime.ownsArgument(arg) || arg == "--reset-workspace" || arg == "--snapshot"
      || arg == "--simulate" || arg == "--orbit-benchmark" || arg == "--lab"
      || arg == "--dark" || arg == "--inspection-camera" || arg == "--perspective"
      || arg == "--demo" || arg.startsWith("--story=") || arg.startsWith("--width=")
      || arg.startsWith("--height=") || arg.startsWith("--capture-dir=") || arg.startsWith("--frames=")
      || arg.startsWith("--capture-seconds=") || arg.startsWith("--msaa=") || arg.startsWith("--setup-script=")
      || arg.startsWith("--project=") || arg.startsWith("--project-action=") || arg.startsWith("--variant=")
      || arg.startsWith("--example=") || arg.startsWith("--example-settle=") || arg == "--example-play"
      || arg.startsWith("--frame=") || arg == "--record" || arg.startsWith("--record=");

  static function usageText(contributors:LaunchContributors):String {
    final extras = contributors.usageSummaries();
    final suffix = extras.length == 0 ? "" : " " + extras.join(" ");
    return "Usage: materia [--reset-workspace] [--snapshot [--simulate]] [--demo] "
      + "[--lab] [--dark] [--perspective] [--story=ID] [--width=PX] [--height=PX] "
      + "[--capture-dir=PATH] [--frames=N|--capture-seconds=N] [--orbit-benchmark] [--msaa=SAMPLES] [--frame=OBJECT-ID] "
      + "[--setup-script=REFERENCE] [--project=PATH] [--project-action=ID] [--record[=PATH]]"
      + suffix + " [--example=ID[,ID...] [--example-settle=SECONDS] [--example-play]]";
  }

  static function runSnapshot(args:Array<String>, contributors:LaunchContributors):Int {
    var projectPath:String = "";
    var projectVariant:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--project="))
        projectPath = materia.project.LaunchPaths.resolve(arg.removePrefix("--project="));
      if (arg.startsWith("--variant=")) projectVariant = arg.removePrefix("--variant=");
    }
    final editor = args.contains("--demo")
      ? ReferenceEditorApp(null, null, null, {demo: true}) : ReferenceEditorApp();
    if (projectPath != "" && !editor.session.tryOpenDesign(projectPath)) {
      final generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
      editor.session.openGeneratedProject(generated, projectPath);
    }
    openSnapshotExamples(args, editor);
    if (args.contains("--reset-workspace")) editor.resetWorkspace();
    final standalone = contributors.tryRunStandalone(args, EditorLaunchHost(editor));
    if (standalone != null) {
      editor.dispose();
      return standalone;
    }
    if (args.contains("--simulate")) {
      if (!editor.simulation.rebuild(editor.sensors, editor.scene, editor.session)) {
        throw "Snapshot simulation rebuild failed: " + editor.simulation.error;
      }
      editor.simulation.start();
      final frame = editor.simulation.capturePresentationSnapshot();
      println(Json.print(JsonValue.Object(JsonObject.of([
        JsonField("workspace", JsonText.parse(editor.workspace.snapshotJson(), "the workspace snapshot")),
        JsonField("simulation", JsonValue.Object(JsonObject.of([
          JsonField("running", JsonValue.Bool(editor.simulation.isRunning())),
          JsonField("error",
            editor.simulation.error == null ? JsonValue.Null : JsonValue.Text(editor.simulation.error)),
          JsonField("generatedParts", JsonValue.Integer(std.Int64.ofInt(frame.environment.length)))
        ])))
      ]))));
    } else {
      println(editor.workspace.snapshotJson());
    }
    editor.dispose();
    return 0;
  }

  static function openSnapshotExamples(args:Array<String>, editor:ReferenceEditorApp):Void {
    // Opens bundled examples in order, exactly as the Start page does, for headless checks.
    var settleSeconds = 0.0;
    for (arg in args) {
      if (arg.startsWith("--example-settle=")) {
        settleSeconds = Float.parse(arg.removePrefix("--example-settle=").trim()).unwrapOr(Math.NaN);
      }
    }
    for (arg in args) {
      if (!arg.startsWith("--example=")) continue;
      for (id in arg.removePrefix("--example=").split(",")) {
        final entry = ExampleCatalog.find(id);
        if (entry == null) throw 'Unknown example "$id"';
        ExampleCatalog.open(editor, entry);
        println('Opened example ${entry.id}: document "${editor.session.label()}", '
          + '${editor.scene.records().length} scene records');
        if (args.contains("--example-play")) {
          if (!editor.simulation.rebuild(editor.sensors, editor.scene, editor.session)) {
            println('Play rejected: ${editor.simulation.error}');
          } else {
            editor.simulation.start();
          }
        }
        // Let a running simulation step, as the interactive editor does between frames.
        final until = std.time.Clock.unixTime() + settleSeconds;
        while (std.time.Clock.unixTime() < until) {
          editor.tick();
          std.time.Clock.sleep(0.016);
        }
      }
    }
  }

  /** Open the same editor as main(), while letting an embedding host pump it. */
  public static function open(args:Array<String>):EditorSession {
    BuiltinWorkbenches.ensureFactoriesInstalled();
    final contributors = LaunchContributors.createWithDefaults();
    final launch = ReferenceEditorLaunchOptions.fromArgs(args);
    if (launch == null || !contributors.validateAll(args)) throw "Invalid editor launch options";
    final host = UiHostOptions();
    // Captures screenshot their window by title, so give each capture run a title no other window shares.
    host.title = launch.captureDirectory == null
      ? "Materia" : "Materia capture " + (#if wasm 0 #else std.process.Environment.id() #end);
    host.window.icons = MateriaIcon.create();
    host.width = launch.windowWidth;
    host.height = launch.windowHeight;
    final captureDirectory = launch.captureDirectory;
    // Without a delay a capture takes its frames as soon as the content is ready.
    if (captureDirectory != null) {
      host.diagnostics.capture = Capture(captureDirectory,
        launch.captureSeconds > 0.0 ? CaptureTrigger.After(launch.captureSeconds) : null);
    }
    host.diagnostics.recordPath = launch.recordPath;
    host.diagnostics.recordMetadata = JsonValue.Object(JsonObject.of([
      JsonField("arguments", JsonValue.List([for (argument in args) JsonValue.Text(argument)])),
      JsonField("cwd", JsonValue.Text(std.fs.Files.workingDirectory().toString()))
    ]));
    var activeEditor:Null<ReferenceEditorApp> = null;
    final orbitBenchmark = args.contains("--orbit-benchmark");
    // A launch project builds in the background; captures wait for it so they show the project.
    // `--simulate` presses Play once that project is open, so a capture can show a running simulation.
    var playOnOpen = args.contains("--simulate");
    // `--frame=ID` frames the camera on that scene object once the project is open, leaving nothing selected.
    var frameId:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--frame=")) frameId = arg.removePrefix("--frame=");
    }
    final previewTrace:Null<PreviewPerformanceTrace> = launch.captureDirectory == null
      ? null : PreviewPerformanceTrace();
    host.onFrameRendered = () -> {
      final editor = activeEditor;
      if (editor != null) {
        editor.projectFrameRendered();
        final trace = previewTrace;
        trace?.rendered(editor.simulation);
      }
      final viewport = editor?.perspectiveViewport;
      if (orbitBenchmark && editor != null && !editor.openingProject() && viewport != null)
        viewport.benchmarkOrbitStep(editor.context());
    };
    host.contentReady = () -> {
      final editor = activeEditor;
      var ready = editor == null || !editor.openingProject();
      if (ready && playOnOpen && editor != null) {
        playOnOpen = false;
        editor.commands.execute("sim.play");
        ready = !editor.openingProject();
      }
      final frameEditor = activeEditor;
      final frameViewport = frameEditor?.perspectiveViewport;
      final id = frameId;
      if (ready && id != null && frameEditor != null && frameViewport != null) {
        frameId = null;
        if (frameEditor.scene.select(id)) {
          frameViewport.frameSelected();
          frameEditor.scene.select("scene");
        }
      }
      return ready;
    };
    host.continuousFrames = () -> {
      final editor = activeEditor;
      if (editor == null) return false;
      final viewport = editor.perspectiveViewport;
      return orbitBenchmark || editor.simulation.isRunning()
        || (viewport != null && viewport.cameraAnimating())
        || contributors.wantsContinuousFrames(args, editor);
    };
    final hosted = UiHost.open(context -> {
      // --dark overrides the saved color scheme for this run only.
      final activeTheme:Null<Theme> = launch.darkTheme ? Theme.dark() : null;
      final editor = ReferenceEditorApp(context.fonts, null, activeTheme, {
        hostContext: context,
        setupScript: launch.setupScript,
        projectPath: launch.projectPath,
        recordPath: launch.recordPath,
        demo: launch.demo,
        files: SceneFileDialogs(context),
        projectVariant: launch.projectVariant
      });
      activeEditor = editor;
      Main.setLiveEditor(editor);
      applyCoreLaunchArgs(args, launch, editor);
      contributors.applyAll(args, EditorLaunchHost(editor));
      if (args.contains("--reset-workspace")) editor.resetWorkspace();
      if (args.contains("--perspective")) editor.workspace.activate("perspective");
      if (args.contains("--inspection-camera")) editor.requestInspectionCamera();
      // Start shows for a plain launch; explicit documents, demos, and previews go straight to the model.
      final explicitContent = launch.projectPath != null || launch.setupScript != null
        || launch.demo || launch.componentLab || args.contains("--perspective")
        || args.contains("--inspection-camera") || contributors.hasExplicitContent(args);
      if (!explicitContent && editor.preferences.showStartPage) editor.showStartPage();
      return editor;
    }, host);
    return EditorSession(() -> {
      final active = hosted.tick();
      final editor = activeEditor;
      editor?.tick();
      return active;
    }, () -> hosted.dispose());
  }

  static function applyCoreLaunchArgs(args:Array<String>, launch:ReferenceEditorLaunchOptions,
      editor:ReferenceEditorApp):Void {
    for (arg in args) {
      if (arg.startsWith("--project-action=")) {
        editor.projectInitialAction = arg.removePrefix("--project-action=");
      }
    }
    for (arg in args) {
      if (arg.startsWith("--msaa=")) {
        final samples = (switch Int.parse(arg.removePrefix("--msaa=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (samples == null || samples < 1) throw "--msaa takes a sample count of 1 or more";
        editor.setAntialiasing(samples, false);
      }
    }
    if (launch.componentLab) editor.enableComponentLab(launch.storyId);
  }

  public static function liveState(app:ReferenceEditorApp):String return Json.print(JsonValue.Object(JsonObject.of([
    JsonField("tabs", JsonValue.List([for (tab in app.tabs.openTabs) JsonValue.Text(tab.session.liveState())])),
    JsonField("active", JsonValue.Integer(std.Int64.ofInt(app.tabs.activeTabIndex))),
    JsonField("selected", app.scene.selectedId == null ? JsonValue.Null : JsonValue.Text(app.scene.selectedId)),
    JsonField("workspace", JsonValue.Text(app.workspace.snapshotJson()))
  ])));

  public static function restoreLiveState(app:ReferenceEditorApp, source:String):Void {
    final state = JsonText.parse(source, "the live editor state").asObject();
    if (state == null) throw "Live editor state must be a JSON object";
    final tabs = state.array("tabs")
      ?? [JsonValue.Text(state.string("document") ?? throw Exception("Missing live document"))];
    final active = state.int("active") ?? 0;
    if (active < 0 || active >= tabs.length || app.tabs.openTabs.length != 1) throw "Invalid live editor tabs";
    final selected = state.string("selected");
    final layout = state.string("workspace");
    // Stage inactive documents before replacing the initial session.
    final others:Array<ProjectDocumentSession> = [];
    final projects = Map<String, DesignProject>();
    try {
      for (i in 1...tabs.length) {
        final next = app.createSession();
        others.push(next);
        next.beforeReplace = () -> SimulationSessionController.clear(app);
        ProjectPersistence.restoreLiveState(next, tabs[i].asText() ?? throw Exception("Invalid live tab"),
          projects);
      }
      ProjectPersistence.restoreLiveState(app.session, tabs[0].asText() ?? throw Exception("Invalid live tab"),
        projects);
    } catch (failure:Exception) {
      for (other in others) other.dispose();
      throw failure;
    }
    for (other in others) app.tabs.openTabs.push(app.makeTab(other));
    app.project.TabSessionController.activateTab(app, active);
    if (selected != null) app.scene.select(selected);
    if (layout != null) app.workspace.restoreJson(layout);
    app.hostContext?.requestFrame();
  }

  /** Opens a saved worker example (the rack-to-table demo unless told otherwise) and steps or starts its simulation. */
  public static function enableWorkerDemo(app:ReferenceEditorApp, advanceTicks:Int = 0,
      realtime:Bool = false, document:String = ReferenceEditorApp.WORKER_RACK_TO_TABLE):Void
    HumanLaunchContributor.enableWorkerDemo(EditorLaunchHost(app), advanceTicks, realtime, document);

  /** Machine-readable application state paired with diagnostic frame captures. */
  public static function diagnosticState(app:ReferenceEditorApp):JsonValue {
    final lab = app.componentLab;
    if (lab != null) {
      return JsonValue.Object(JsonObject.of([
        JsonField("mode", JsonValue.Text("component-lab")),
        JsonField("lab", lab.diagnosticState())
      ]));
    }
    // The editor's state is gathered as plain records from its parts; it becomes one JSON value here.
    return editorState(app);
  }

  static function editorState(app:ReferenceEditorApp):JsonValue return CanonicalJson.toJsonValue({
    lastSemanticAction: app.lastSemanticAction,
    selectedNode: app.scene.selectedId,
    scene: app.scene.diagnosticState(),
    document: {
      path: app.session.path,
      label: app.session.label(),
      dirty: app.session.isDirty(),
      confirmation: app.documents.needsConfirmation(),
      choosing: app.documents.choosing,
      error: app.documents.error
    },
    selection: app.ui.commandContext.selection.copy(),
    gridVisible: app.gridVisible,
    gridSnapEnabled: app.gridSnapEnabled,
    gridSpacing: app.gridSpacing,
    paletteVisible: app.chrome.paletteVisible,
    settingsVisible: app.settingsPanel != null,
    contextMenuVisible: app.chrome.contextMenuVisible,
    perspective: app.perspectiveViewport?.diagnosticState(),
    robot: robotDiagnosticState(app),
    panels: app.workspace.panelIds(),
    workspace: JsonText.parse(app.workspace.snapshotJson(), "the workspace snapshot"),
    recentLog: app.console.logLines.slice(Math.max(0, app.console.logLines.length - 8).toInt())
  });

  static function robotDiagnosticState(app:ReferenceEditorApp):JsonValue {
    final currentWorld = app.world;
    if (currentWorld == null) return JsonValue.Null;
    final snapshot = currentWorld.snapshot();
    final robots:Array<JsonValue> = [];
    for (id in snapshot.robotIds()) {
      final instance = currentWorld.robot(id);
      final state = snapshot.robot(id);
      final fault = instance?.fault();
      robots.push(CanonicalJson.toJsonValue({
        id: id,
        status: instance == null ? "missing" : '${instance.status()}',
        state: state == null ? null : {
          robotId: state.id,
          sequence: '${state.sourceSequence}',
          timestampNs: '${state.sourceTimestampNs}',
          q: state.positions.toArray(),
          dq: state.velocities.toArray(),
          effort: state.efforts.toArray(),
          mode: state.mode,
          fault: state.faultCode
        },
        fault: fault == null ? null : {
          robotId: fault.id,
          code: fault.code,
          message: fault.message,
          fatal: fault.fatal
        }
      }));
    }
    return CanonicalJson.toJsonValue({
      status: '${currentWorld.status()}',
      sequence: snapshot.sequence,
      topologyRevision: snapshot.topologyRevision,
      timestampNs: '${snapshot.sourceTimestampNs}',
      robots: robots
    });
  }
}

private typedef LaunchOptionsSpec = {
  final captureDirectory:Null<String>;
  final recordPath:Null<String>;
  final frameLimit:Int;
  final captureSeconds:Float;
  final componentLab:Bool;
  final storyId:Null<String>;
  final darkTheme:Bool;
  final demo:Bool;
  final setupScript:Null<String>;
  final projectPath:Null<String>;
  final windowWidth:Int;
  final windowHeight:Int;
  ?projectVariant:String
}

private class ReferenceEditorLaunchOptions {
  public final captureDirectory:Null<String>;
  public final recordPath:Null<String>;
  public final frameLimit:Int;
  public final captureSeconds:Float;
  public final componentLab:Bool;
  public final storyId:Null<String>;
  public final darkTheme:Bool;
  public final demo:Bool;
  public final setupScript:Null<String>;
  public final projectPath:Null<String>;
  /** The project variant `--variant=` opens, or null for the project's default. */
  public final projectVariant:Null<String>;
  public final windowWidth:Int;
  public final windowHeight:Int;

  public function new(spec:LaunchOptionsSpec) {
    this.captureDirectory = spec.captureDirectory;
    this.recordPath = spec.recordPath;
    this.frameLimit = spec.frameLimit;
    this.captureSeconds = spec.captureSeconds;
    this.componentLab = spec.componentLab;
    this.storyId = spec.storyId;
    this.darkTheme = spec.darkTheme;
    this.demo = spec.demo;
    this.setupScript = spec.setupScript;
    this.projectPath = spec.projectPath;
    this.projectVariant = spec.projectVariant;
    this.windowWidth = spec.windowWidth;
    this.windowHeight = spec.windowHeight;
  }

  public static function fromArgs(args:Array<String>):Null<ReferenceEditorLaunchOptions> {
    var directory:Null<String> = null;
    var recordPath:Null<String> = null;
    var frames = 0;
    var captureSeconds = 0.0;
    var lab = args.contains("--lab");
    var story:Null<String> = null;
    var setupScript:Null<String> = null;
    var projectPath:Null<String> = null;
    var projectVariant:Null<String> = null;
    var windowWidth = Main.DEFAULT_WINDOW_WIDTH;
    var windowHeight = Main.DEFAULT_WINDOW_HEIGHT;
    for (arg in args) {
      if (arg.startsWith("--capture-dir=")) directory = arg.removePrefix("--capture-dir=");
      else if (arg == "--record") {
        recordPath = "app/build/recordings/materia-"
          + '${std.time.Clock.unixTime()}'.replace(".",
          "-") + "-" + (#if wasm 0 #else std.process.Environment.id() #end) + ".jsonl";
      }
      else if (arg.startsWith("--record=")) recordPath = arg.removePrefix("--record=");
      else if (arg.startsWith("--frames=")) {
        final parsed = (switch Int.parse(arg.removePrefix("--frames=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed <= 0) {
          println("materia: --frames requires a positive integer");
          return null;
        }
        frames = parsed;
      } else if (arg.startsWith("--capture-seconds=")) {
        final parsed = Float.parse(arg.removePrefix("--capture-seconds=").trim()).unwrapOr(Math.NaN);
        if (!Math.isFinite(parsed) || parsed <= 0.0) {
          println("materia: --capture-seconds requires a positive finite number");
          return null;
        }
        captureSeconds = parsed;
      } else if (arg.startsWith("--story=")) {
        story = arg.removePrefix("--story=");
        lab = true;
      } else if (arg.startsWith("--width=")) {
        final parsed = (switch Int.parse(arg.removePrefix("--width=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 480) {
          println("materia: --width requires at least 480 pixels");
          return null;
        }
        windowWidth = parsed;
      } else if (arg.startsWith("--height=")) {
        final parsed = (switch Int.parse(arg.removePrefix("--height=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 360) {
          println("materia: --height requires at least 360 pixels");
          return null;
        }
        windowHeight = parsed;
      } else if (arg.startsWith("--setup-script=")) {
        setupScript = arg.removePrefix("--setup-script=");
      } else if (arg.startsWith("--project=")) {
        projectPath = materia.project.LaunchPaths.resolve(arg.removePrefix("--project="));
      } else if (arg.startsWith("--variant=")) {
        projectVariant = arg.removePrefix("--variant=");
      }
    }
    if (directory != null && directory == "") {
      println("materia: --capture-dir requires a path");
      return null;
    }
    if (recordPath != null && recordPath == "") {
      println("materia: --record requires a non-empty path");
      return null;
    }
    if (setupScript != null && setupScript.trim() == "") {
      println("materia: --setup-script requires a registered reference");
      return null;
    }
    if (projectPath != null && projectPath.trim() == "") {
      println("materia: --project requires a path");
      return null;
    }
    if (projectVariant != null && (projectPath == null || projectVariant.trim() == "")) {
      println("materia: --variant requires --project and a variant ID");
      return null;
    }
    if (setupScript != null && projectPath != null) {
      println("materia: --project cannot be combined with --setup-script");
      return null;
    }
    if (captureSeconds > 0.0 && (directory == null || frames > 0)) {
      println("materia: --capture-seconds requires --capture-dir and excludes --frames");
      return null;
    }
    if (directory != null && frames == 0 && captureSeconds == 0.0) frames = 3;
    if (story != null && story == "") {
      println("materia: --story requires an ID");
      return null;
    }
    return ReferenceEditorLaunchOptions({
      captureDirectory: directory,
      recordPath: recordPath,
      frameLimit: frames,
      captureSeconds: captureSeconds,
      componentLab: lab,
      storyId: story,
      darkTheme: args.contains("--dark"),
      demo: args.contains("--demo"),
      setupScript: setupScript,
      projectPath: projectPath,
      windowWidth: windowWidth,
      windowHeight: windowHeight,
      projectVariant: projectVariant
    });
  }
}
