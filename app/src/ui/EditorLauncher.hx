package app.ui;

import app.Main;
import app.Main.EditorSession;
import app.Main.ReferenceEditorApp;
import app.editor.chrome.ExampleCatalog;
import app.editor.machine.CharacterPreview;
import app.project.DesignProject;
import app.project.PreviewPerformanceTrace;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.project.ProjectSourceLoader;
import app.project.SceneFileDialogs;
import app.simulation.ApplicationSimulation;
import app.simulation.SimulationSessionController;
import app.simulation.WorkforceSessionProvider;
import haxeon.platform.app.Runtime;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import haxeon.ui.host.UiHostOptions.Capture;
import haxeon.ui.host.UiHostOptions.CaptureTrigger;
import haxeon.ui.theme.Theme;
import materia.project.CanonicalJson;
import materia.project.JsonText;
import projectkit.scene.RepositoryFiles;
import robotkit.remote.RemoteRobot;
import robotkit.world.RobotWorld;
import std.json.Json;
import std.json.JsonField;
import std.json.JsonObject;
import std.json.JsonValue;

/** CLI argument parsing, headless snapshot runner, desktop host setup, live-reload state, and diagnostics for `Main`. */
class EditorLauncher {
  public static function main():Int {
    var args = #if wasm ([]:Array<String>) #else std.process.Environment.arguments() #end;
    for (arg in args) {
      if (!Runtime.ownsArgument(arg) && arg != "--reset-workspace" && arg != "--snapshot"
        && arg != "--simulate"
        && arg != "--orbit-benchmark" && arg != "--lab" && arg != "--sketch-demo" && !arg.startsWith("--sketch-demo=")
        && arg != "--dark" && arg != "--inspection-camera"
        && arg != "--perspective" && arg != "--demo"
        && !arg.startsWith("--story=") && !arg.startsWith("--width=") && !arg.startsWith("--height=")
        && !arg.startsWith("--capture-dir=") && !arg.startsWith("--frames=") && !arg.startsWith("--capture-seconds=")
        && !arg.startsWith("--msaa=") && !arg.startsWith("--robot=") && !arg.startsWith("--setup-script=")
        && !arg.startsWith("--project=") && !arg.startsWith("--project-action=") && !arg.startsWith("--variant=")
        && !arg.startsWith("--example=")
        && !arg.startsWith("--example-settle=") && arg != "--example-play" && !arg.startsWith("--frame=")
        && arg != "--record" && !arg.startsWith("--record=") && !arg.startsWith("--character=")
        && !arg.startsWith("--character-clip=") && !arg.startsWith("--character-hold=")
        && !arg.startsWith("--character-display=") && !arg.startsWith("--character-route=")
        && !arg.startsWith("--character-facility-route=") && !arg.startsWith("--character-reach=")
        && !arg.startsWith("--character-reach-clip=") && arg != "--worker-demo=rack-to-table"
        && arg != "--worker-demo=gallery" && !arg.startsWith("--worker-demo-step=") && arg != "--worker-demo-trace") {
        println("Usage: materia [--reset-workspace] [--snapshot [--simulate]] [--demo] "
          + "[--lab] [--sketch-demo] [--dark] [--perspective] [--story=ID] [--width=PX] [--height=PX] "
          + "[--capture-dir=PATH] [--frames=N|--capture-seconds=N] [--orbit-benchmark] [--msaa=SAMPLES] [--frame=OBJECT-ID] "
          + "[--robot=HOST:PORT] [--setup-script=REFERENCE] [--project=PATH] "
          + "[--project-action=ID] [--record[=PATH]] [--character=GLTF [--character-clip=NAME] "
          + "[--character-hold=GLTF] [--character-display=mesh|capsules|skeleton] "
          + "[--character-route=X,Y;X,Y;... | --character-facility-route=FROM,TO] "
          + "[--character-reach=X,Y,Z [--character-reach-clip=NAME]]] "
          + "[--worker-demo=rack-to-table|gallery [--worker-demo-step=N [--worker-demo-trace]]] "
          + "[--example=ID[,ID...] [--example-settle=SECONDS] [--example-play]]");
        return 2;
      }
    }

    if (args.contains("--snapshot")) {
      var projectPath:String = "", projectVariant:Null<String> = null;
      for (arg in args) {
        if (arg.startsWith("--project=")) {
          projectPath =
            materia.project.LaunchPaths.resolve(arg.removePrefix("--project="));
        }
      }
      for (arg in args) {
        if (arg.startsWith("--variant=")) projectVariant = arg.removePrefix("--variant=");
      }
      var editor = args.contains("--demo") ? new ReferenceEditorApp(null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        true) : new ReferenceEditorApp();
      if (projectPath != "" && !editor.session.tryOpenDesign(projectPath)) {
        var generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
        editor.session.openGeneratedProject(generated, projectPath);
      }
      // Opens bundled examples in order, exactly as the Start page does, for headless checks.
      var settleSeconds = 0.0;
      for (arg in args) {
        if (arg.startsWith("--example-settle=")) {
          settleSeconds =
            Float.parse(arg.removePrefix("--example-settle=").trim()).unwrapOr(Math.NaN);
        }
      }
      for (arg in args) {
        if (arg.startsWith("--example=")) {
          for (id in arg.removePrefix("--example=").split(",")) {
            var entry = ExampleCatalog.find(id);
            if (entry == null) throw 'Unknown example "$id"';
            ExampleCatalog.open(editor, entry);
            println('Opened example ${entry.id}: document "${editor.session.label()}", '
              + '${editor.scene.records().length} scene records');
            if (args.contains("--example-play")) {
              if (!editor.simulation.rebuild(editor.sensors,
                editor.scene, editor.session)) {
                println('Play rejected: ${editor.simulation.error}');
              }
              else {
                editor.simulation.start();
              }
            }
            // Let a running simulation step, as the interactive editor does between frames.
            var until = std.time.Clock.unixTime() + settleSeconds;
            while (std.time.Clock.unixTime() < until) {
              editor.tick();
              std.time.Clock.sleep(0.016);
            }
          }
        }
      }
      if (args.contains("--reset-workspace")) editor.resetWorkspace();
      if (args.contains("--worker-demo=gallery")) {
        // Every worker of the gallery runs its job; the tick each finished at is kept, and the run stops when all have.
        editor.enableWorkerDemo(0, false, ReferenceEditorApp.WORKER_GALLERY);
        var ids = WorkforceSessionProvider.workerIds(editor.simulation);
        var finished:Map<String, Int> = new Map();
        for (tick in 0...workerDemoSteps(args)) {
          editor.simulation.step();
          for (id in ids) {
            var worker = WorkforceSessionProvider.worker(editor.simulation, id);
            if (!finished.exists(id) && worker != null && worker.currentJobDone()) finished.set(id, tick);
          }
          var all = true;
          for (id in ids) {
            if (!finished.exists(id)) all = false;
          }
          if (all) break;
        }
        var workers:Array<{id:String,
          jobDone:Bool, doneAt:Null<Int>, jobFailure:Null<String>, part:Null<Array<Float>>}> = [];
        for (id in ids) {
          var worker = WorkforceSessionProvider.worker(editor.simulation, id);
          var thing = [for (entry in editor.simulation.environmentVisualState()) if (entry.id == id.replace("-worker",
            "-part")) entry];
          workers.push({
            id: id,
            jobDone: worker != null && worker.currentJobDone(),
            doneAt: finished.get(id),
            jobFailure: worker == null ? "missing" : worker.currentJobFailure(),
            part: thing.length == 0 ? null : thing[0].position
          });
        }
        println(Json.print(CanonicalJson.toJsonValue({workerDemo: "gallery", workers: workers})));
        editor.dispose();
        return 0;
      }
      if (args.contains("--worker-demo=rack-to-table")) {
        // With --worker-demo-trace the ticks are stepped one at a time and what the worker was doing is kept, so a
        // tool can pick the moments of a job (arriving, grasping, setting down) without guessing their times.
        var trace = args.contains("--worker-demo-trace");
        var ticks = workerDemoSteps(args);
        editor.enableWorkerDemo(trace ? 0 : ticks, false);
        var worker = WorkforceSessionProvider.worker(editor.simulation, "worker-demo");
        var timeline:Array<{tick:Int, seconds:Float, step:Null<Int>, action:String, crouch:Float, walking:Bool}> = [];
        if (trace && worker != null) {
          var last = "";
          for (tick in 0...ticks) {
            if (worker.currentJobDone()) break;
            editor.simulation.step();
            var label = worker.currentActionLabel() + "/" + worker.currentStep();
            if (label == last) continue;
            last = label;
            timeline.push({
              tick: tick,
              seconds: tick * editor.simulation.timestep,
              step: worker.currentStep(),
              action: worker.currentActionLabel(),
              crouch: worker.body.crouchAmount(),
              walking: worker.body.walker.isWalking()
            });
          }
        }
        var signals = WorkforceSessionProvider.signals(editor.simulation, "worker-demo");
        var environment = editor.simulation.environmentVisualState();
        var part = [for (entry in environment) if (entry.id == "worker-demo-part") entry];
        println(Json.print(CanonicalJson.toJsonValue({
          workerDemo: "rack-to-table",
          timeline: timeline,
          jobDone: worker != null && worker.currentJobDone(),
          jobFailure: worker == null ? "missing worker" : worker.currentJobFailure(),
          part: part.length == 0 ? null : part[0].position,
          zones: signals?.zones ?? [],
          separation: signals?.separation?.get(editor.sensors.robotId)
        })));
        editor.dispose();
        return 0;
      }
      if (args.contains("--simulate")) {
        if (!editor.simulation.rebuild(editor.sensors,
          editor.scene, editor.session)) {
          throw "Snapshot simulation rebuild failed: " + editor.simulation.error;
        }
        editor.simulation.start();
        var frame = editor.simulation.capturePresentationSnapshot();
        println(Json.print(JsonValue.Object(JsonObject.of([
          new JsonField("workspace", JsonText.parse(editor.workspace.snapshotJson(), "the workspace snapshot")),
          new JsonField("simulation", JsonValue.Object(JsonObject.of([
            new JsonField("running", JsonValue.Bool(editor.simulation.isRunning())),
            new JsonField("error",
              editor.simulation.error == null ? JsonValue.Null : JsonValue.Text(editor.simulation.error)),
            new JsonField("generatedParts", JsonValue.Integer(std.Int64.ofInt(frame.environment.length)))
          ])))
        ]))));
      } else {
        println(editor.workspace.snapshotJson());
      }
      editor.dispose();
      return 0;
    }
    var live = open(args);
    while (live.tick()) {}
    return live.close();
  }

  /** Open the same editor as main(), while letting an embedding host pump it. */
  public static function open(args:Array<String>):EditorSession {
    var diagnostics = ReferenceEditorLaunchOptions.fromArgs(args);
    if (diagnostics == null) throw "Invalid editor launch options";
    final launch = diagnostics;
    var host = new UiHostOptions();
    // Captures screenshot their window by title, so give each capture run a title no other window shares.
    host.title = launch.captureDirectory == null
      ? "Materia" : "Materia capture " + (#if wasm 0 #else std.process.Environment.id() #end);
    host.window.icons = MateriaIcon.create();
    host.width = launch.windowWidth;
    host.height = launch.windowHeight;
    var captureDirectory = launch.captureDirectory;
    // Without a delay a capture takes its frames as soon as the content is ready.
    if (captureDirectory != null) {
      host.diagnostics.capture = new Capture(captureDirectory,
        launch.captureSeconds > 0.0 ? CaptureTrigger.After(launch.captureSeconds) : null);
    }
    host.diagnostics.recordPath = launch.recordPath;
    host.diagnostics.recordMetadata = JsonValue.Object(JsonObject.of([
      new JsonField("arguments", JsonValue.List([for (argument in args) JsonValue.Text(argument)])),
      new JsonField("cwd", JsonValue.Text(std.fs.Files.workingDirectory().toString()))
    ]));
    var activeEditor:Null<ReferenceEditorApp> = null;
    var orbitBenchmark = args.contains("--orbit-benchmark");
    // A launch project builds in the background; captures wait for it so they show the project.
    // `--simulate` presses Play once that project is open, so a capture can show a running simulation.
    var playOnOpen = args.contains("--simulate");
    // `--frame=ID` frames the camera on that scene object once the project is open, leaving nothing selected.
    var frameId:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--frame=")) frameId = arg.removePrefix("--frame=");
    }
    final previewTrace:Null<PreviewPerformanceTrace> = launch.captureDirectory == null
      ? null : new PreviewPerformanceTrace();
    host.onFrameRendered = () -> {
      var editor = activeEditor;
      if (editor != null) {
        editor.projectFrameRendered();
        var trace = previewTrace;
        trace?.rendered(editor.simulation);
      }
      var viewport = editor?.perspectiveViewport;
      if (orbitBenchmark && editor != null && !editor.openingProject() && viewport != null)
        viewport.benchmarkOrbitStep(editor.context());
    };
    host.contentReady = () -> {
      var editor = activeEditor;
      var ready = editor == null || !editor.openingProject();
      if (ready && playOnOpen && editor != null) {
        playOnOpen = false;
        editor.commands.execute("sim.play");
        ready = !editor.openingProject();
      }
      var frameEditor = activeEditor;
      var frameViewport = frameEditor?.perspectiveViewport;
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
      var editor = activeEditor;
      if (editor == null) return false;
      var viewport = editor.perspectiveViewport;
      return orbitBenchmark || editor.simulation.isRunning()
        || (viewport != null && viewport.cameraAnimating())
        || launch.robotHost != null || editor.hasCharacterPreview();
    };
    var hosted = UiHost.open(context -> {
      // --dark overrides the saved color scheme for this run only.
      var activeTheme:Null<Theme> = launch.darkTheme ? Theme.dark() : null;
      var world:Null<RobotWorld> = null;
      var robotHost = launch.robotHost;
      if (robotHost != null) {
        world = new RobotWorld();
        var identity = #if wasm (null:Null<String>) #else std.process.Environment.variable("ROBOTKIT_IDENTITY") #end;
        var token = #if wasm (null:Null<String>) #else std.process.Environment.variable("ROBOTKIT_TOKEN") #end;
        var remote = new RemoteRobot("warehouse/forklift-17",
          new robotkit.auth.ClientCredentials(identity ?? "", token ?? ""));
        world.attach(remote);
        remote.connect(robotHost, launch.robotPort, context.events);
      }
      var editor = new ReferenceEditorApp(context.fonts,
        null,
        activeTheme,
        world,
        context,
        launch.setupScript,
        launch.projectPath,
        launch.recordPath,
        launch.demo,
        new SceneFileDialogs(context),
        launch.projectVariant);
      activeEditor = editor;
      Main.setLiveEditor(editor);
      for (arg in args) {
        if (arg.startsWith("--project-action=")) {
          editor.projectInitialAction =
            arg.removePrefix("--project-action=");
        }
      }
      for (arg in args) {
        if (arg.startsWith("--msaa=")) {
          var samples = (switch Int.parse(arg.removePrefix("--msaa=").trim()) {
            case Ok(v): (v:Null<Int>);
            case Err(_): null;
          });
          if (samples == null || samples < 1) throw "--msaa takes a sample count of 1 or more";
          editor.setAntialiasing(samples, false);
        }
      }
      for (arg in args) {
        if (arg == "--sketch-demo" || arg.startsWith("--sketch-demo=")) {
          if (!app.editor.sketch.SketchDemo.start(editor.scene,
            arg.startsWith("--sketch-demo=") ? arg.removePrefix("--sketch-demo=") : "")) {
            throw "--sketch-demo could not start a sketch";
          }
        }
      }
      if (args.contains("--sketch-demo=slice") && editor.perspectiveViewport != null)
        editor.perspectiveViewport.toggleSlice();
      if (launch.componentLab) editor.enableComponentLab(launch.storyId);
      for (arg in args) {
        if (arg.startsWith("--character=")) {
          var clip:Null<String> = null;
          var hold:Null<String> = null;
          var display = humankit.HumanDisplay.Mesh;
          var route:Null<Array<Array<Float>>> = null;
          var facilityRoute = false;
          var reachTarget:Null<Array<Float>> = null;
          var reachClip:Null<String> = null;
          for (option in args) {
            if (option.startsWith("--character-clip=")) clip = option.removePrefix("--character-clip=");
            if (option.startsWith("--character-hold=")) hold = option.removePrefix("--character-hold=");
            if (option.startsWith("--character-display=")) {
              display =
                humankit.HumanDisplays.parse(option.removePrefix("--character-display="));
            }
            if (option.startsWith("--character-route=")) {
              if (facilityRoute) throw "--character-route cannot be combined with --character-facility-route";
              route = [for (point in option.removePrefix("--character-route=").split(";")) {
                var coordinates = point.split(",");
                if (coordinates.length != 2) throw "--character-route takes X,Y points separated by ;";
                [
                  Float.parse(coordinates[0].trim()).unwrapOr(Math.NaN),
                  Float.parse(coordinates[1].trim()).unwrapOr(Math.NaN)
                ];
              }];
            }
            if (option.startsWith("--character-facility-route=")) {
              if (route != null) throw "--character-facility-route cannot be combined with --character-route";
              var stations = option.removePrefix("--character-facility-route=").split(",");
              if (stations.length != 2) throw "--character-facility-route takes FROM,TO station IDs";
              route = app.editor.machine.FacilityRouteDemo.route(stations[0], stations[1]);
              facilityRoute = true;
            }
            if (option.startsWith("--character-reach=")) {
              var coordinates = option.removePrefix("--character-reach=").split(",");
              if (coordinates.length != 3) throw "--character-reach takes an X,Y,Z model-space target";
              reachTarget = [for (value in coordinates) Float.parse(value.trim()).unwrapOr(Math.NaN)];
            }
            if (option.startsWith("--character-reach-clip="))
              reachClip = option.removePrefix("--character-reach-clip=");
          }
          editor.enableCharacterPreview(arg.removePrefix("--character="), clip, hold, display, route, reachTarget,
            reachClip);
        }
      }
      if (args.contains("--reset-workspace")) editor.resetWorkspace();
      if (args.contains("--worker-demo=rack-to-table")) editor.enableWorkerDemo(workerDemoSteps(args), true);
      if (args.contains("--worker-demo=gallery")) {
        editor.enableWorkerDemo(workerDemoSteps(args),
          true,
          ReferenceEditorApp.WORKER_GALLERY);
      }
      if (args.contains("--perspective")) editor.workspace.activate("perspective");
      if (args.contains("--inspection-camera")) editor.requestInspectionCamera();
      // Start shows for a plain launch; explicit documents, demos, and previews go straight to the model.
      var explicitContent = launch.projectPath != null || launch.setupScript != null
        || launch.demo || launch.componentLab || args.contains("--perspective")
        || args.contains("--inspection-camera") || args.contains("--worker-demo=rack-to-table")
        || args.contains("--worker-demo=gallery") || args.any(arg -> arg.startsWith("--character="));
      if (!explicitContent && editor.preferences.showStartPage) editor.showStartPage();
      return editor;
    }, host);
    return new EditorSession(() -> {
      var active = hosted.tick();
      var editor = activeEditor;
      editor?.tick();
      return active;
    }, () -> hosted.dispose());
  }

  static function workerDemoSteps(args:Array<String>):Int {
    for (arg in args) {
      if (arg.startsWith("--worker-demo-step=")) {
        var value = (switch Int.parse(arg.removePrefix("--worker-demo-step=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (value == null || value < 0 || value > 3600) throw "--worker-demo-step needs 0 to 3600 ticks";
        return value;
      }
    }
    return 0;
  }

  public static function liveState(app:ReferenceEditorApp):String return Json.print(JsonValue.Object(JsonObject.of([
    new JsonField("tabs", JsonValue.List([for (tab in app.openTabs) JsonValue.Text(tab.session.liveState())])),
    new JsonField("active", JsonValue.Integer(std.Int64.ofInt(app.activeTabIndex))),
    new JsonField("selected", app.scene.selectedId == null ? JsonValue.Null : JsonValue.Text(app.scene.selectedId)),
    new JsonField("workspace", JsonValue.Text(app.workspace.snapshotJson()))
  ])));

  public static function restoreLiveState(app:ReferenceEditorApp, source:String):Void {
    var state = JsonText.parse(source, "the live editor state").asObject();
    if (state == null) throw "Live editor state must be a JSON object";
    final tabs = state.array("tabs")
      ?? [JsonValue.Text(state.string("document") ?? throw new Exception("Missing live document"))];
    final active = state.int("active") ?? 0;
    if (active < 0 || active >= tabs.length || app.openTabs.length != 1) throw "Invalid live editor tabs";
    var selected = state.string("selected");
    var layout = state.string("workspace");
    // Stage inactive documents before replacing the initial session.
    final others:Array<ProjectDocumentSession> = [];
    final projects = new Map<String, DesignProject>();
    try {
      for (i in 1...tabs.length) {
        final next = app.createSession();
        others.push(next);
        next.beforeReplace = () -> SimulationSessionController.clear(app);
        ProjectPersistence.restoreLiveState(next, tabs[i].asText() ?? throw new Exception("Invalid live tab"),
          projects);
      }
      ProjectPersistence.restoreLiveState(app.session, tabs[0].asText() ?? throw new Exception("Invalid live tab"),
        projects);
    } catch (failure:Exception) {
      for (other in others) other.dispose();
      throw failure;
    }
    for (other in others) app.openTabs.push(app.makeTab(other));
    app.activateTab(active);
    if (selected != null) app.scene.select(selected);
    if (layout != null) app.workspace.restoreJson(layout);
    app.hostContext?.requestFrame();
  }

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public static function enableCharacterPreview(app:ReferenceEditorApp,
      path:String,
      ?clipName:String,
      ?propPath:String,
      display:humankit.HumanDisplay = humankit.HumanDisplay.Mesh,
      ?route:Array<Array<Float>>,
      ?reachTarget:Array<Float>,
      ?reachClip:String):Void {
    releaseCharacterPreview(app);
    var preview = new CharacterPreview(path, clipName, propPath, display, route, reachTarget, reachClip);
    app.characterPreview = preview;
    // A humanoid preview walks through the shared simulation as a person.
    app.simulation.addParticipant(preview);
    app.hostContext?.requestFrame();
  }

  /** Opens a saved worker example (the rack-to-table demo unless told otherwise) and steps or starts its simulation. */
  public static function enableWorkerDemo(app:ReferenceEditorApp,
      advanceTicks:Int = 0,
      realtime:Bool = false, document:String = ReferenceEditorApp.WORKER_RACK_TO_TABLE):Void {
    if (advanceTicks < 0) throw "Worker demo ticks must be non-negative";
    var path = RepositoryFiles.resolve(document);
    app.session.openExample(path);
    app.documentChanged();
    for (record in app.scene.records()) {
      if (record.type == "human-worker") {
        app.scene.select(record.id);
        break;
      }
    }
    app.simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!app.simulation.rebuild(app.sensors, app.scene,
      app.session)) {
      throw 'Worker demo simulation failed: ${app.simulation.error}';
    }
    for (_ in 0...advanceTicks) app.simulation.step();
    if (realtime) app.simulation.start();
  }

  public static function releaseCharacterPreview(app:ReferenceEditorApp):Void {
    var preview = app.characterPreview;
    if (preview == null) return;
    app.simulation.removeParticipant(preview);
    preview.dispose();
    app.characterPreview = null;
  }

  /** Machine-readable application state paired with diagnostic frame captures. */
  public static function diagnosticState(app:ReferenceEditorApp):JsonValue {
    var lab = app.componentLab;
    if (lab != null) {
      return JsonValue.Object(JsonObject.of([
        new JsonField("mode", JsonValue.Text("component-lab")),
        new JsonField("lab", lab.diagnosticState())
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
    paletteVisible: app.paletteVisible,
    settingsVisible: app.settingsPanel != null,
    contextMenuVisible: app.contextMenuVisible,
    perspective: app.perspectiveViewport?.diagnosticState(),
    robot: robotDiagnosticState(app),
    panels: app.workspace.panelIds(),
    workspace: JsonText.parse(app.workspace.snapshotJson(), "the workspace snapshot"),
    recentLog: app.logLines.slice(Math.max(0, app.logLines.length - 8).toInt())
  });

  static function robotDiagnosticState(app:ReferenceEditorApp):JsonValue {
    var currentWorld = app.world;
    if (currentWorld == null) return JsonValue.Null;
    var snapshot = currentWorld.snapshot();
    var robots:Array<JsonValue> = [];
    for (id in snapshot.robotIds()) {
      var instance = currentWorld.robot(id);
      var state = snapshot.robot(id);
      var fault = instance?.fault();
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

private class ReferenceEditorLaunchOptions {
  public final captureDirectory:Null<String>;
  public final recordPath:Null<String>;
  public final frameLimit:Int;
  public final captureSeconds:Float;
  public final componentLab:Bool;
  public final storyId:Null<String>;
  public final darkTheme:Bool;
  public final demo:Bool;
  public final robotHost:Null<String>;
  public final robotPort:Int;
  public final setupScript:Null<String>;
  public final projectPath:Null<String>;
  /** The project variant `--variant=` opens, or null for the project's default. */
  public final projectVariant:Null<String>;
  public final windowWidth:Int;
  public final windowHeight:Int;

  public function new(captureDirectory:Null<String>,
      recordPath:Null<String>,
      frameLimit:Int,
      captureSeconds:Float,
      componentLab:Bool,
      storyId:Null<String>,
      darkTheme:Bool,
      demo:Bool,
      robotHost:Null<String>,
      robotPort:Int,
      setupScript:Null<String>,
      projectPath:Null<String>,
      windowWidth:Int,
      windowHeight:Int,
      ?projectVariant:String) {
    this.captureDirectory = captureDirectory;
    this.recordPath = recordPath;
    this.frameLimit = frameLimit;
    this.captureSeconds = captureSeconds;
    this.componentLab = componentLab;
    this.storyId = storyId;
    this.darkTheme = darkTheme;
    this.demo = demo;
    this.robotHost = robotHost;
    this.robotPort = robotPort;
    this.setupScript = setupScript;
    this.projectPath = projectPath;
    this.projectVariant = projectVariant;
    this.windowWidth = windowWidth;
    this.windowHeight = windowHeight;
  }

  public static function fromArgs(args:Array<String>):Null<ReferenceEditorLaunchOptions> {
    var directory:Null<String> = null;
    var recordPath:Null<String> = null;
    var frames = 0;
    var captureSeconds = 0.0;
    var lab = args.contains("--lab");
    var story:Null<String> = null;
    var robotEndpoint:Null<String> = null;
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
        var parsed = (switch Int.parse(arg.removePrefix("--frames=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed <= 0) {
          println("materia: --frames requires a positive integer");
          return null;
        }
        frames = parsed;
      } else if (arg.startsWith("--capture-seconds=")) {
        var parsed = Float.parse(arg.removePrefix("--capture-seconds=").trim()).unwrapOr(Math.NaN);
        if (!Math.isFinite(parsed) || parsed <= 0.0) {
          println("materia: --capture-seconds requires a positive finite number");
          return null;
        }
        captureSeconds = parsed;
      } else if (arg.startsWith("--story=")) {
        story = arg.removePrefix("--story=");
        lab = true;
      } else if (arg.startsWith("--width=")) {
        var parsed = (switch Int.parse(arg.removePrefix("--width=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 480) {
          println("materia: --width requires at least 480 pixels");
          return null;
        }
        windowWidth = parsed;
      } else if (arg.startsWith("--height=")) {
        var parsed = (switch Int.parse(arg.removePrefix("--height=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 360) {
          println("materia: --height requires at least 360 pixels");
          return null;
        }
        windowHeight = parsed;
      } else if (arg.startsWith("--robot=")) {
        robotEndpoint = arg.removePrefix("--robot=");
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
    var robotHost:Null<String> = null;
    var robotPort = 0;
    if (robotEndpoint != null) {
      var pair = robotEndpoint.splitOnceLast(":");
      if (pair == null || pair.before == "" || pair.after == "") {
        println("materia: --robot requires HOST:PORT");
        return null;
      }
      robotHost = pair.before;
      var parsedPort = (switch Int.parse(pair.after.trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (parsedPort == null || parsedPort <= 0 || parsedPort > 65535) {
        println("materia: --robot port must be an integer from 1 to 65535");
        return null;
      }
      robotPort = parsedPort;
    }
    return new ReferenceEditorLaunchOptions(directory,
      recordPath,
      frames,
      captureSeconds,
      lab,
      story,
      args.contains("--dark"),
      args.contains("--demo"),
      robotHost,
      robotPort,
      setupScript,
      projectPath,
      windowWidth,
      windowHeight,
      projectVariant);
  }
}
