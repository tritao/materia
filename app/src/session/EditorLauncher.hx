package app.session;

import app.EditorApp;
import app.chrome.ExampleCatalog;
import app.core.project.SceneFileDialogs;
import app.core.ui.LaunchContributor.LaunchContributors;
import app.core.ui.LaunchContributor.LaunchEnvironmentPose;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.Workbench.WorkbenchHost;
import app.persistence.DesignProject;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.workbench.BuiltinWorkbenches;
import materia.machine.artifacts.MachineArtifacts;
import materia.sim.ui.ApplicationSimulation;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.EventPump;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import haxeon.ui.host.UiHostOptions.Capture;
import haxeon.ui.host.UiHostOptions.CaptureTrigger;
import haxeon.ui.theme.Theme;
import materia.human.ui.HumanLaunchContributor;
import materia.project.CanonicalJson;
import materia.project.JsonText;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;
import materia.sim.runtime.PreviewPerformanceTrace;
import materia.sim.ui.SensorConfiguration;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;
#if !wasm
import app.extensions.SourceEditorExtension;
import app.extensions.SourceEditorExtensionLoader;
import app.extensions.SourceEditorExtensionManager;
#end

/** Narrow `LaunchHost` adapter exposing `EditorApp` to domain `LaunchContributor`s. */
private class EditorLaunchHost implements LaunchHost {
  public function new(final app:EditorApp) {}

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
    final simulation = ApplicationSimulation.of(app);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!simulation.rebuild(SensorConfiguration.of(app.session), app.scene, app.session.surfaces.simulation)) {
      throw 'Worker demo simulation failed: ${simulation.error}';
    }
    for (_ in 0...advanceTicks) simulation.step();
    if (realtime) simulation.start();
  }

  public function simulationStep():Void ApplicationSimulation.of(app).step();

  public function simulationTimestep():Float return ApplicationSimulation.of(app).timestep;

  public function environmentPoses():Array<LaunchEnvironmentPose>
    return [for (entry in ApplicationSimulation.of(app).environmentVisualState()) {
      id: entry.id,
      position: entry.position
    }];
}

/** CLI argument parsing, headless snapshot runner, desktop host setup, live-reload state, and diagnostics for `Main`. */
class EditorLauncher {
  public static function main(?plugins:EditorPluginBundle):Int {
    final bundle = plugins ?? BuiltinWorkbenches.defaultBundle();
    final contributors = bundle.createLaunchContributors();
    final args = #if wasm ([]:Array<String>) #else std.process.Environment.arguments() #end;
    for (arg in args) {
      if (!ownsCoreArgument(arg) && !contributors.ownsArgument(arg)) {
        println(usageText(contributors));
        return 2;
      }
    }

    if (args.contains("--snapshot")) return runSnapshot(args, contributors, bundle);
    for (arg in args) {
      if (arg.startsWith("--lab-capture=")) return LabCapture.run(arg.removePrefix("--lab-capture="), args);
    }
    final live = open(args, bundle);
    while (live.tick()) {}
    return live.close();
  }

  static function ownsCoreArgument(arg:String):Bool
    return Runtime.ownsArgument(arg) || arg == "--reset-workspace" || arg == "--snapshot"
      || arg == "--simulate" || arg == "--orbit-benchmark" || arg == "--lab"
      || arg.startsWith("--lab-capture=")
      || arg == "--dark" || arg == "--inspection-camera" || arg == "--perspective"
      || arg == "--demo" || arg.startsWith("--story=") || arg.startsWith("--width=")
      || arg.startsWith("--height=") || arg.startsWith("--capture-dir=") || arg.startsWith("--frames=")
      || arg.startsWith("--capture-seconds=") || arg.startsWith("--msaa=") || arg.startsWith("--setup-script=")
      || arg.startsWith("--project=") || arg.startsWith("--project-action=") || arg.startsWith("--variant=")
      || arg.startsWith("--example=") || arg.startsWith("--example-settle=") || arg == "--example-play"
      || arg.startsWith("--frame=") || arg == "--record" || arg.startsWith("--record=")
      || arg.startsWith("--extensions=") || arg == "--no-user-extensions";

  static function usageText(contributors:LaunchContributors):String {
    final extras = contributors.usageSummaries();
    final suffix = extras.length == 0 ? "" : " " + extras.join(" ");
    return "Usage: materia [--reset-workspace] [--snapshot [--simulate]] [--demo] "
      + "[--lab] [--lab-capture=DIR] [--dark] [--perspective] [--story=ID] [--width=PX] [--height=PX] "
      + "[--capture-dir=PATH] [--frames=N|--capture-seconds=N] [--orbit-benchmark] [--msaa=SAMPLES] [--frame=OBJECT-ID] "
      + "[--setup-script=REFERENCE] [--project=PATH] [--project-action=ID] [--record[=PATH]] [--extensions=PATH] [--no-user-extensions]"
      + suffix + " [--example=ID[,ID...] [--example-settle=SECONDS] [--example-play]]";
  }

  static function runSnapshot(args:Array<String>, contributors:LaunchContributors,
      bundle:EditorPluginBundle):Int {
    var activeBundle = bundle;
    #if !wasm
    final explicitPaths = parseExtensionPaths(args);
    final runtimeExtensions = explicitPaths.length == 0
      ? [] : switch SourceEditorExtensionLoader.loadPaths(explicitPaths, null, activeBundle) {
        case Ok(batch): batch;
        case Err(err): throw Exception('Failed to load --extensions: $err');
      };
    defer {
      for (ext in runtimeExtensions) ext.dispose();
    }
    if (runtimeExtensions.length > 0) {
      activeBundle = SourceEditorExtensionLoader.applyTo(activeBundle, runtimeExtensions);
    }
    #end
    var projectPath:String = "";
    var projectVariant:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--project="))
        projectPath = materia.project.LaunchPaths.resolve(arg.removePrefix("--project="));
      if (arg.startsWith("--variant=")) projectVariant = arg.removePrefix("--variant=");
    }
    final editor = args.contains("--demo")
      ? EditorApp(null, null, null, {demo: true, plugins: activeBundle})
      : EditorApp(null, null, null, {plugins: activeBundle});
    if (projectPath != "" && !editor.session.tryOpenDesign(projectPath)) {
      final generated = MachineArtifacts.sourceLoader().load(projectPath,
        editor.session.artifactValidation(), null, null, projectVariant);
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
      final simulation = ApplicationSimulation.of(editor);
      if (!simulation.rebuild(SensorConfiguration.of(editor.session), editor.scene,
        editor.session.surfaces.simulation)) {
        throw "Snapshot simulation rebuild failed: " + simulation.error;
      }
      simulation.start();
      final frame = simulation.capturePresentationSnapshot();
      println(Json.print(JsonValue.Object(JsonObject.of([
        JsonField("workspace", JsonText.parse(editor.workspace.snapshotJson(), "the workspace snapshot")),
        JsonField("simulation", JsonValue.Object(JsonObject.of([
          JsonField("running", JsonValue.Bool(simulation.isRunning())),
          JsonField("error",
            simulation.error == null ? JsonValue.Null : JsonValue.Text(simulation.error)),
          JsonField("generatedParts", JsonValue.Integer(std.Int64.ofInt(frame.environment.length)))
        ])))
      ]))));
    } else {
      println(editor.workspace.snapshotJson());
    }
    editor.dispose();
    return 0;
  }

  static function openSnapshotExamples(args:Array<String>, editor:EditorApp):Void {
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
          final simulation = ApplicationSimulation.of(editor);
          if (!simulation.rebuild(SensorConfiguration.of(editor.session), editor.scene,
            editor.session.surfaces.simulation)) {
            println('Play rejected: ${simulation.error}');
          } else {
            simulation.start();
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
  public static function open(args:Array<String>, ?plugins:EditorPluginBundle,
      ?onEditorCreated:(EditorApp) -> Void):EditorSession {
    var bundle = plugins ?? BuiltinWorkbenches.defaultBundle();
    #if !wasm
    final extensionManager = SourceEditorExtensionManager.open(parseExtensionPaths(args), bundle,
      !args.contains("--no-user-extensions"));
    var ownershipTransferred = false;
    defer {
      if (!ownershipTransferred) extensionManager.dispose();
    }
    bundle = extensionManager.applyTo(bundle);
    #end
    final contributors = bundle.createLaunchContributors();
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
    var activeEditor:Null<EditorApp> = null;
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
        trace?.rendered(ApplicationSimulation.of(editor));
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
      return orbitBenchmark || editor.playback.isRunning()
        || (viewport != null && viewport.cameraAnimating())
        || contributors.wantsContinuousFrames(args, editor);
    };
    final hosted = UiHost.open(context -> {
      // --dark overrides the saved color scheme for this run only.
      final activeTheme:Null<Theme> = launch.darkTheme ? Theme.dark() : null;
      final editor = EditorApp(context.fonts, null, activeTheme, {
        hostContext: context,
        setupScript: launch.setupScript,
        projectPath: launch.projectPath,
        recordPath: launch.recordPath,
        demo: launch.demo,
        files: SceneFileDialogs(context),
        projectVariant: launch.projectVariant,
        plugins: bundle
      });
      activeEditor = editor;
      if (onEditorCreated != null) onEditorCreated(editor);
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
    #if !wasm
    ownershipTransferred = true;
    #end
    return EditorSession(() -> {
      final active = hosted.tick();
      final editor = activeEditor;
      editor?.tick();
      return active;
    }, () -> {
      hosted.dispose();
      #if !wasm
      extensionManager.dispose();
      #end
    });
  }

  #if !wasm
  static function parseExtensionPaths(args:Array<String>):Array<std.fs.Path> {
    final paths:Array<std.fs.Path> = [];
    for (arg in args) {
      if (!arg.startsWith("--extensions=")) continue;
      final rawPaths = arg.removePrefix("--extensions=");
      for (part in rawPaths.split(",")) {
        final trimmed = part.trim();
        if (trimmed.isEmpty()) continue;
        paths.push(materia.project.LaunchPaths.resolve(trimmed));
      }
    }
    return paths;
  }
  #end

  static function applyCoreLaunchArgs(args:Array<String>, launch:ReferenceEditorLaunchOptions,
      editor:EditorApp):Void {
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

  public static function liveState(app:EditorApp):String return Json.print(JsonValue.Object(JsonObject.of([
    JsonField("tabs", JsonValue.List([for (tab in app.tabs.openTabs) JsonValue.Text(tab.session.liveState())])),
    JsonField("active", JsonValue.Integer(std.Int64.ofInt(app.tabs.activeTabIndex))),
    JsonField("selected", app.scene.selectedId == null ? JsonValue.Null : JsonValue.Text(app.scene.selectedId)),
    JsonField("workspace", JsonValue.Text(app.workspace.snapshotJson()))
  ])));

  public static function restoreLiveState(app:EditorApp, source:String):Void {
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
        next.beforeReplace = app.playback.clear;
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
  public static function enableWorkerDemo(app:EditorApp, advanceTicks:Int = 0,
      realtime:Bool = false, document:String = EditorApp.WORKER_RACK_TO_TABLE):Void
    HumanLaunchContributor.enableWorkerDemo(EditorLaunchHost(app), advanceTicks, realtime, document);

  /** Machine-readable application state paired with diagnostic frame captures. */
  public static function diagnosticState(app:EditorApp):JsonValue {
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

  static function editorState(app:EditorApp):JsonValue return CanonicalJson.toJsonValue({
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

  static function robotDiagnosticState(app:EditorApp):JsonValue {
    return CanonicalJson.toJsonValue(ApplicationSimulation.of(app).worldDiagnostics());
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
    var windowWidth = EditorApp.DEFAULT_WINDOW_WIDTH;
    var windowHeight = EditorApp.DEFAULT_WINDOW_HEIGHT;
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
