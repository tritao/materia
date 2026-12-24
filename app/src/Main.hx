package app;

import app.editor.StyledBox;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.project.FileAccess;
import materia.project.JsonText;
import std.Observable;

import haxeon.ui.CornerRadii;
import haxeon.ui.Length;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Toggle;


import app.EditorToolbarLayout.EditorToolbarDensity;
import app.editor.CharacterPreview;
import app.editor.ObjectKindRegistry;
import app.editor.TelemetryPanel;
import app.editor.SensorPanel;
import app.editor.FidelityPanel;
import app.editor.FidelityPanel.GeometryPreviewTransport;
import app.editor.HierarchyPanel;
import app.editor.InspectorPanel;
import app.editor.ProjectUiExtension;
import app.editor.EditorDocumentCommands;
import app.editor.SceneObjectCommands;
import app.editor.SceneViewCommands;
import app.editor.ExampleCatalog;
import app.editor.ExampleCatalog.ExampleEntry;
import app.ProjectLoadJob;
import app.editor.StartPanel;
import app.editor.EditorGrid;
import haxeon.ui.Color;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle.LayoutDistribution;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.LayoutStyle.LayoutDirection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Insets;
import haxeon.ui.style.StyleClass;
import cadkit.parametric.DocumentCodec;
import haxeon.ui.Rect;
import std.json.Json;
import std.json.JsonValue;
import std.json.JsonObject;
import std.json.JsonField;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.Command;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.core.CommandRegistry;
import haxeon.ui.core.Command.CommandResult;
import haxeon.ui.docking.DockNode.DockPanelDescriptor;
import haxeon.ui.docking.DockWorkspaceModel.DockWorkspaceCommands;
import haxeon.ui.docking.DockWorkspaceModel;
import haxeon.ui.docking.DockWorkspaceSnapshot;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspacePersistence;
import haxeon.ui.docking.DockWorkspaceSnapshot.DockWorkspaceStorage;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyDescriptor.PropertyInspectorSection;
import haxeon.ui.properties.PropertyValue.PropertyType;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.core.RenderNode;
import app.editor.ReadScope;
import haxeon.ui.TextStyle.TextWrap;
import app.workbench.Workbench.WorkbenchHost;
import app.workbench.WorkbenchRegistry;
import haxeon.ui.core.Shortcut;
import haxeon.ui.core.UiContext;
import haxeon.ui.core.RootModifier;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.UiKey;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import haxeon.ui.widgets.layout.Align;
import haxeon.ui.widgets.layout.AppShell;
import robotkit.core.RobotStatus;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Button.ButtonVariant;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.commands.CommandButton;
import haxeon.ui.widgets.commands.CommandPalette;
import haxeon.ui.docking.DockWorkspace;
import haxeon.ui.docking.DockWorkspace.DockPanelContent;
import haxeon.ui.widgets.Icon;
import haxeon.ui.widgets.controls.IconButton;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.collections.ListView;
import haxeon.ui.widgets.collections.ListView.ListViewModel;
import haxeon.ui.widgets.overlays.Menu;
import haxeon.ui.widgets.overlays.Menu.MenuItem;
import haxeon.ui.widgets.overlays.Popup;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyInspector.PropertyInspectorController;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.controls.SearchField;
import haxeon.ui.widgets.layout.SizedBox;
import haxeon.ui.widgets.layout.Stack;
import haxeon.ui.widgets.layout.Stack.StackChild;
import haxeon.ui.widgets.layout.Spacer;
import haxeon.ui.widgets.layout.SplitView.SplitOrientation;
import haxeon.ui.widgets.layout.SplitView.SplitSide;
import haxeon.ui.widgets.layout.SplitView;
import haxeon.ui.widgets.controls.Tabs.TabItem;
import haxeon.ui.widgets.controls.Tabs;
import haxeon.ui.widgets.text.MiddleEllipsisText;
import haxeon.ui.widgets.text.Text;
import haxeon.editor.TextDocument;
import haxeon.ui.widgets.text.TextField;
import haxeon.ui.widgets.collections.TreeView.TreeRootMetadata;
import haxeon.ui.widgets.collections.TreeView;
import haxeon.ui.widgets.collections.TreeView.TreeViewModel;
import haxeon.ui.FontCollection;
import cadkit.CadKitError;
import cadkit.parametric.ParametricError;
import cadkit.parametric.RecomputeError;
import bimkit.BimDocument;
import robotkit.remote.RemoteRobot;
import robotkit.world.RobotWorld;
import haxeon.ui.lab.ComponentLab;
import haxeon.ui.theme.Theme;
import haxeon.ui.icons.IconName;
import haxeon.ui.host.UiApplication;
import haxeon.ui.host.UiApplication.UiDiagnosticsProvider;
import haxeon.ui.host.UiHost;
import haxeon.ui.host.UiHostOptions;
import haxeon.ui.host.UiHostOptions.Capture;
import haxeon.ui.host.UiHostOptions.CaptureTrigger;
import haxeon.ui.host.UiHostContext;
import haxeon.platform.app.Runtime;
import haxeon.ui.component.TrackedScope;
import haxeon.ui.widgets.overlays.Dialog;
import haxeon.ui.settings.ShortcutBindings;
import haxeon.ui.widgets.controls.Tabs.TabsSelectionMode;
import haxeon.ui.settings.SettingsPanel;
import haxeon.ui.settings.SettingsPanel.SettingsPanelController;
import haxeon.ui.settings.ShortcutsPanel;
import haxeon.ui.settings.ShortcutsPanel.ShortcutsPanelController;

/**
	Small executable driver for the shared reference-editor shell.

	The reusable UIKit desktop host owns the window, rendering, input, and
	diagnostics lifecycle; this executable only configures the editor.
*/
class Main {
  public static inline var DEFAULT_WINDOW_WIDTH:Int = 1600;
  public static inline var DEFAULT_WINDOW_HEIGHT:Int = 1000;
  @:processWide("the one editor a development host keeps across reloads, on the editor's thread")
  static var liveEditor:Null<ReferenceEditorApp>;

  public static function liveState():String {
    var editor = liveEditor;
    return editor == null ? "" : editor.liveState();
  }

  public static function restoreLiveState(state:String):Void {
    var editor = liveEditor;
    if (editor != null && state.length > 0) editor.restoreLiveState(state);
  }

  public static function clearLiveEditor():Void liveEditor = null;

  public static function main():Int {
    var args = #if wasm ([]:Array<String>) #else std.process.Environment.arguments() #end;
    for (arg in args) if (!Runtime.ownsArgument(arg) && arg != "--reset-workspace" && arg != "--snapshot"
      && arg != "--simulate"
      && arg != "--orbit-benchmark" && arg != "--lab" && arg != "--sketch-demo" && arg.indexOf("--sketch-demo=") != 0
      && arg != "--dark" && arg != "--inspection-camera"
      && arg != "--perspective" && arg != "--demo"
      && arg.indexOf("--story=") != 0 && arg.indexOf("--width=") != 0 && arg.indexOf("--height=") != 0
      && arg.indexOf("--capture-dir=") != 0 && arg.indexOf("--frames=") != 0 && arg.indexOf("--capture-seconds=") != 0
      && arg.indexOf("--msaa=") != 0 && arg.indexOf("--robot=") != 0 && arg.indexOf("--setup-script=") != 0
      && arg.indexOf("--project=") != 0 && arg.indexOf("--project-action=") != 0 && arg.indexOf("--variant=") != 0
      && arg.indexOf("--example=") != 0
      && arg.indexOf("--example-settle=") != 0 && arg != "--example-play" && arg.indexOf("--frame=") != 0
      && arg != "--record" && arg.indexOf("--record=") != 0 && arg.indexOf("--character=") != 0
      && arg.indexOf("--character-clip=") != 0 && arg.indexOf("--character-hold=") != 0
      && arg.indexOf("--character-display=") != 0 && arg.indexOf("--character-route=") != 0
      && arg.indexOf("--character-facility-route=") != 0 && arg.indexOf("--character-reach=") != 0
      && arg.indexOf("--character-reach-clip=") != 0 && arg != "--worker-demo=rack-to-table"
      && arg != "--worker-demo=gallery" && arg.indexOf("--worker-demo-step=") != 0 && arg != "--worker-demo-trace") {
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

    if (args.indexOf("--snapshot") >= 0) {
      var projectPath:String = "", projectVariant:Null<String> = null;
      for (arg in args) if (arg.indexOf("--project=") == 0) projectPath =
        materia.project.LaunchPaths.resolve(arg.substr(10));
      for (arg in args) if (arg.indexOf("--variant=") == 0) projectVariant = arg.substr(10);
      var editor = args.indexOf("--demo") >= 0 ? new ReferenceEditorApp(null,
        null,
        null,
        null,
        null,
        null,
        null,
        null,
        true) : new ReferenceEditorApp();
      if (projectPath.length > 0 && !editor.session.tryOpenDesign(projectPath)) {
        var generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
        editor.session.openGeneratedProject(generated, projectPath);
      }
      // Opens bundled examples in order, exactly as the Start page does, for headless checks.
      var settleSeconds = 0.0;
      for (arg in args) if (arg.indexOf("--example-settle=") == 0) settleSeconds =
        Float.parse(arg.substr(17).trim()).unwrapOr(Math.NaN);
      for (arg in args) if (arg.indexOf("--example=") == 0) for (id in arg.substr(10).split(",")) {
        var entry = ExampleCatalog.find(id);
        if (entry == null) throw 'Unknown example "$id"';
        ExampleCatalog.open(editor, entry);
        println('Opened example ${entry.id}: document "${editor.session.label()}", '
          + '${editor.scene.records().length} scene records');
        if (args.indexOf("--example-play") >= 0) {
          if (!editor.simulation.rebuild(editor.sensors,
            editor.scene, editor.session)) println('Play rejected: ${editor.simulation.error}');
          else editor.simulation.start();
        }
        // Let a running simulation step, as the interactive editor does between frames.
        var until = std.time.Clock.unixTime() + settleSeconds;
        while (std.time.Clock.unixTime() < until) {
          editor.tick();
          std.time.Clock.sleep(0.016);
        }
      }
      if (args.indexOf("--reset-workspace") >= 0) editor.resetWorkspace();
      if (args.indexOf("--worker-demo=gallery") >= 0) {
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
          for (id in ids) if (!finished.exists(id)) all = false;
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
        println(Json.print(DocumentCodec.toJsonValue({workerDemo: "gallery", workers: workers})));
        editor.dispose();
        return 0;
      }
      if (args.indexOf("--worker-demo=rack-to-table") >= 0) {
        // With --worker-demo-trace the ticks are stepped one at a time and what the worker was doing is kept, so a
        // tool can pick the moments of a job (arriving, grasping, setting down) without guessing their times.
        var trace = args.indexOf("--worker-demo-trace") >= 0;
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
        println(Json.print(DocumentCodec.toJsonValue({
          workerDemo: "rack-to-table",
          timeline: timeline,
          jobDone: worker != null && worker.currentJobDone(),
          jobFailure: worker == null ? "missing worker" : worker.currentJobFailure(),
          part: part.length == 0 ? null : part[0].position,
          zones: signals == null ? [] : signals.zones,
          separation: signals == null ? null : signals.separation.get(editor.sensors.robotId)
        })));
        editor.dispose();
        return 0;
      }
      if (args.indexOf("--simulate") >= 0) {
        if (!editor.simulation.rebuild(editor.sensors,
          editor.scene, editor.session)) throw "Snapshot simulation rebuild failed: " + editor.simulation.error;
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
      } else println(editor.workspace.snapshotJson());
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
    if (captureDirectory != null) host.diagnostics.capture = new Capture(captureDirectory,
      launch.captureSeconds > 0.0 ? CaptureTrigger.After(launch.captureSeconds) : null);
    host.diagnostics.recordPath = launch.recordPath;
    host.diagnostics.recordMetadata = JsonValue.Object(JsonObject.of([
      new JsonField("arguments", JsonValue.List([for (argument in args) JsonValue.Text(argument)])),
      new JsonField("cwd", JsonValue.Text(std.fs.Files.workingDirectory().toString()))
    ]));
    var activeEditor:Null<ReferenceEditorApp> = null;
    var orbitBenchmark = args.indexOf("--orbit-benchmark") >= 0;
    // A launch project builds in the background; captures wait for it so they show the project.
    // `--simulate` presses Play once that project is open, so a capture can show a running simulation.
    var playOnOpen = args.indexOf("--simulate") >= 0;
    // `--frame=ID` frames the camera on that scene object once the project is open, leaving nothing selected.
    var frameId:Null<String> = null;
    for (arg in args) if (arg.indexOf("--frame=") == 0) frameId = arg.substr(8);
    final previewTrace:Null<PreviewPerformanceTrace> = launch.captureDirectory == null
      ? null : new PreviewPerformanceTrace();
    host.onFrameRendered = () -> {
      var editor = activeEditor;
      if (editor != null) {
        editor.projectFrameRendered();
        var trace = previewTrace;
        if (trace != null) trace.rendered(editor.simulation);
      }
      var viewport = editor == null ? null : editor.perspectiveViewport;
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
      var frameViewport = frameEditor == null ? null : frameEditor.perspectiveViewport;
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
          new robotkit.auth.ClientCredentials(identity == null ? "" : identity, token == null ? "" : token));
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
      liveEditor = editor;
      for (arg in args) if (arg.indexOf("--project-action=") == 0) editor.projectInitialAction = arg.substr(17);
      for (arg in args) if (arg.indexOf("--msaa=") == 0) {
        var samples = (switch Int.parse(arg.substr(7).trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (samples == null || samples < 1) throw "--msaa takes a sample count of 1 or more";
        editor.setAntialiasing(samples, false);
      }
      for (arg in args) if (arg == "--sketch-demo" || arg.indexOf("--sketch-demo=") == 0)
        if (!app.editor.SketchDemo.start(editor.scene, arg.length > 14 ? arg.substr(14) : ""))
        throw "--sketch-demo could not start a sketch";
      if (args.indexOf("--sketch-demo=slice") >= 0 && editor.perspectiveViewport != null)
        editor.perspectiveViewport.toggleSlice();
      if (launch.componentLab) editor.enableComponentLab(launch.storyId);
      for (arg in args) if (arg.indexOf("--character=") == 0) {
        var clip:Null<String> = null;
        var hold:Null<String> = null;
        var display = humankit.HumanDisplay.Mesh;
        var route:Null<Array<Array<Float>>> = null;
        var facilityRoute = false;
        var reachTarget:Null<Array<Float>> = null;
        var reachClip:Null<String> = null;
        for (option in args) {
          if (option.indexOf("--character-clip=") == 0) clip = option.substr(17);
          if (option.indexOf("--character-hold=") == 0) hold = option.substr(17);
          if (option.indexOf("--character-display=") == 0) display = humankit.HumanDisplays.parse(option.substr(20));
          if (option.indexOf("--character-route=") == 0) {
            if (facilityRoute) throw "--character-route cannot be combined with --character-facility-route";
            route = [for (point in option.substr(18).split(";")) {
              var coordinates = point.split(",");
              if (coordinates.length != 2) throw "--character-route takes X,Y points separated by ;";
              [
                Float.parse(coordinates[0].trim()).unwrapOr(Math.NaN),
                Float.parse(coordinates[1].trim()).unwrapOr(Math.NaN)
              ];
            }];
          }
          if (option.indexOf("--character-facility-route=") == 0) {
            if (route != null) throw "--character-facility-route cannot be combined with --character-route";
            var stations = option.substr(option.indexOf("=") + 1).split(",");
            if (stations.length != 2) throw "--character-facility-route takes FROM,TO station IDs";
            route = app.editor.FacilityRouteDemo.route(stations[0], stations[1]);
            facilityRoute = true;
          }
          if (option.indexOf("--character-reach=") == 0) {
            var coordinates = option.substr(option.indexOf("=") + 1).split(",");
            if (coordinates.length != 3) throw "--character-reach takes an X,Y,Z model-space target";
            reachTarget = [for (value in coordinates) Float.parse(value.trim()).unwrapOr(Math.NaN)];
          }
          if (option.indexOf("--character-reach-clip=") == 0) reachClip = option.substr(option.indexOf("=") + 1);
        }
        editor.enableCharacterPreview(arg.substr(12), clip, hold, display, route, reachTarget, reachClip);
      }
      if (args.indexOf("--reset-workspace") >= 0) editor.resetWorkspace();
      if (args.indexOf("--worker-demo=rack-to-table") >= 0) editor.enableWorkerDemo(workerDemoSteps(args), true);
      if (args.indexOf("--worker-demo=gallery") >= 0) editor.enableWorkerDemo(workerDemoSteps(args),
        true,
        ReferenceEditorApp.WORKER_GALLERY);
      if (args.indexOf("--perspective") >= 0) editor.workspace.activate("perspective");
      if (args.indexOf("--inspection-camera") >= 0) editor.requestInspectionCamera();
      // Start shows for a plain launch; explicit documents, demos, and previews go straight to the model.
      var explicitContent = launch.projectPath != null || launch.setupScript != null
        || launch.demo || launch.componentLab || args.indexOf("--perspective") >= 0
        || args.indexOf("--inspection-camera") >= 0 || args.indexOf("--worker-demo=rack-to-table") >= 0
        || args.indexOf("--worker-demo=gallery") >= 0 || args.any(arg -> arg.indexOf("--character=") == 0);
      if (!explicitContent && editor.preferences.showStartPage) editor.showStartPage();
      return editor;
    }, host);
    return new EditorSession(() -> {
      var active = hosted.tick();
      var editor = activeEditor;
      if (editor != null) editor.tick();
      return active;
    }, () -> hosted.dispose());
  }

  static function workerDemoSteps(args:Array<String>):Int {
    for (arg in args) if (arg.indexOf("--worker-demo-step=") == 0) {
      var value = (switch Int.parse(arg.substr(19).trim()) {
        case Ok(v): (v:Null<Int>);
        case Err(_): null;
      });
      if (value == null || value < 0 || value > 3600) throw "--worker-demo-step needs 0 to 3600 ticks";
      return value;
    }
    return 0;
  }
}

/** A running editor that its embedder pumps: `tick` until it returns false, then `close`. */
class EditorSession {
  final step:Void->Bool;
  final stop:Void->Void;
  var closed = false;

  public function new(step:Void->Bool, stop:Void->Void) {
    this.step = step;
    this.stop = stop;
  }

  public function tick():Bool return !closed && step();

  public function close():Int {
    if (!closed) {
      closed = true;
      stop();
    }
    return 0;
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
    var lab = args.indexOf("--lab") >= 0;
    var story:Null<String> = null;
    var robotEndpoint:Null<String> = null;
    var setupScript:Null<String> = null;
    var projectPath:Null<String> = null;
    var projectVariant:Null<String> = null;
    var windowWidth = Main.DEFAULT_WINDOW_WIDTH;
    var windowHeight = Main.DEFAULT_WINDOW_HEIGHT;
    for (arg in args) {
      if (arg.indexOf("--capture-dir=") == 0) directory = arg.substr(14);
      else if (arg == "--record") recordPath = "app/build/recordings/materia-"
        + '${std.time.Clock.unixTime()}'.replace(".",
        "-") + "-" + (#if wasm 0 #else std.process.Environment.id() #end) + ".jsonl";
      else if (arg.indexOf("--record=") == 0) recordPath = arg.substr(9);
      else if (arg.indexOf("--frames=") == 0) {
        var parsed = (switch Int.parse(arg.substr(9).trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed <= 0) {
          println("materia: --frames requires a positive integer");
          return null;
        }
        frames = parsed;
      } else if (arg.indexOf("--capture-seconds=") == 0) {
        var parsed = Float.parse(arg.substr(18).trim()).unwrapOr(Math.NaN);
        if (!Math.isFinite(parsed) || parsed <= 0.0) {
          println("materia: --capture-seconds requires a positive finite number");
          return null;
        }
        captureSeconds = parsed;
      } else if (arg.indexOf("--story=") == 0) {
        story = arg.substr(8);
        lab = true;
      } else if (arg.indexOf("--width=") == 0) {
        var parsed = (switch Int.parse(arg.substr(8).trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 480) {
          println("materia: --width requires at least 480 pixels");
          return null;
        }
        windowWidth = parsed;
      } else if (arg.indexOf("--height=") == 0) {
        var parsed = (switch Int.parse(arg.substr(9).trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (parsed == null || parsed < 360) {
          println("materia: --height requires at least 360 pixels");
          return null;
        }
        windowHeight = parsed;
      } else if (arg.indexOf("--robot=") == 0) {
        robotEndpoint = arg.substr(8);
      } else if (arg.indexOf("--setup-script=") == 0) {
        setupScript = arg.substr(15);
      } else if (arg.indexOf("--project=") == 0) {
        projectPath = materia.project.LaunchPaths.resolve(arg.substr(10));
      } else if (arg.indexOf("--variant=") == 0) {
        projectVariant = arg.substr(10);
      }
    }
    if (directory != null && directory.length == 0) {
      println("materia: --capture-dir requires a path");
      return null;
    }
    if (recordPath != null && recordPath.length == 0) {
      println("materia: --record requires a non-empty path");
      return null;
    }
    if (setupScript != null && setupScript.trim().length == 0) {
      println("materia: --setup-script requires a registered reference");
      return null;
    }
    if (projectPath != null && projectPath.trim().length == 0) {
      println("materia: --project requires a path");
      return null;
    }
    if (projectVariant != null && (projectPath == null || projectVariant.trim().length == 0)) {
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
    if (story != null && story.length == 0) {
      println("materia: --story requires an ID");
      return null;
    }
    var robotHost:Null<String> = null;
    var robotPort = 0;
    if (robotEndpoint != null) {
      var separator = robotEndpoint.lastIndexOf(":");
      if (separator <= 0 || separator == robotEndpoint.length - 1) {
        println("materia: --robot requires HOST:PORT");
        return null;
      }
      robotHost = robotEndpoint.substr(0, separator);
      var parsedPort = (switch Int.parse(robotEndpoint.substr(separator + 1).trim()) {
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
      args.indexOf("--dark") >= 0,
      args.indexOf("--demo") >= 0,
      robotHost,
      robotPort,
      setupScript,
      projectPath,
      windowWidth,
      windowHeight);
  }
}

/** Shared/app integration object passed to a platform frame loop. */
@:allow(app.CoreProjectSourceTests)
@:allow(app.MachineTendingProjectTests)
@:allow(app.MachiningProjectTests)
@:allow(app.editor.EditorDocumentCommands)
@:allow(app.editor.ExampleCatalog)
@:allow(app.editor.ExtrusionLibraryPanel)
@:allow(app.editor.HierarchyPanel)
@:allow(app.editor.MotedisCatalogPanel)
@:allow(app.editor.HobberScenePanel)
@:allow(app.editor.InspectionCameraPanel)
@:allow(app.editor.InspectorPanel)
@:allow(app.editor.MachineControlPanel)
@:allow(app.editor.ObservableInspectorHeading)
@:allow(app.editor.SceneObjectCommands)
@:allow(app.editor.SceneViewCommands)
@:allow(app.editor.SensorPanel)
@:allow(app.editor.SheetWorkflowPanel)
@:allow(app.editor.SketchPanel)
@:allow(app.editor.StartPanel)
@:allow(tests.DepthCapture)
@:allow(tests.DesignHostTests)
@:allow(tests.DesignProjectTests)
@:allow(tests.NestedAssemblyTests)
@:allow(tests.SubassemblyEditorTests)
@:allow(tests.DocumentPathTests)
@:allow(tests.EditorSettingsDialogTests)
@:allow(tests.ExtrusionLibraryTests)
@:allow(tests.SupplierHardwareEditorTests)
@:allow(tests.MachineControlTests)
@:allow(tests.MissionJobsTests)
@:allow(tests.ObjectNameTests)
@:allow(tests.PresentationCapture)
@:allow(tests.ProjectUiFrameTests)
@:allow(tests.ProjectVariantsTests)
@:allow(tests.SceneCollisionTests)
@:allow(tests.SceneEditingTests)
@:allow(tests.SketchPanelTests)
@:allow(tests.StartPageTests)
@:allow(SceneAddMenuDiagnostics)
@:allow(InspectorResizeTests)
@:allow(SceneTreeHoverTests)
@:allow(tests.HeadlessEditorProfile)
@:allow(tests.MissionRetention)
@:allow(tests.MachineControlRetention)
@:allow(tests.CncRetention)
@:allow(app.PrinterPreviewAcceptanceTests)
class ReferenceEditorApp implements UiApplication implements UiDiagnosticsProvider implements WorkbenchHost implements Observable implements std.Disposable {
  @:processWide("always empty: the answer without collisions, which its readers only list")
  static final NoCollisionPairs:Array<SceneCollision.SceneCollisionPair> = [];
  public static inline var WORKSPACE_KEY:String = "reference-editor";
  static inline var FILE_BAR_HEIGHT:Float = 38.0;
  static inline var CONTEXT_BAR_HEIGHT:Float = 40.0;
  // File tier, one-pixel divider, and mode/transport tier.
  static inline var TOOLBAR_HEIGHT:Float = 75.0;
  static inline var STATUS_HEIGHT:Float = 28.0;
  static inline var STATUS_COPIED_SECONDS:Float = 1.5;
  /** When the status selection text was last clicked to copy it, `std.time.Clock.unixTime()`. */
  var statusCopiedAt:Float = -100.0;

  public final ui:UiContext;
  @:allow(tests.MillMissionTests) @:allow(tests.MissionRetention) @:allow(app.editor
    .HobberScenePanel) @:allow(app.editor.InspectorPanel) @:allow(app.editor.SensorPanel) @:allow(app.editor
    .StartPanel) var appearance:EditorAppearance;
  public final commands:CommandRegistry;
  public final workspace:DockWorkspaceModel;
  var workspacePanelContents:Array<DockPanelContent> = [];
  public final workspacePath:String;
  @:allow(app.editor.StartPanel) final thumbnails:app.editor.DocumentThumbnails;
  public final world:RobotWorld;
  public final simulation:ApplicationSimulation;
  public private(set) var simulationBuild:Null<SimulationBuildJob>;
  public private(set) var simulationStop:Null<SimulationStopJob>;
  var closeAfterSimulationStop:Null<Void->Void>;
  var afterSimulationBuild:Null<Void->Void>;
  var resumeAfterSimulationBuild = false;
  public var bimModel:BimDocument {
    get return session.bim;
  }
  var bimEditor:BimModelEditor;

  final storage:FileDockWorkspacePersistence;
  @:allow(tests.HeadlessEditorProfile) final workspaceSaves:WorkspaceSaveWorker;
  var chosenPreviewFidelity:Null<nativekit.sim.SimulationFidelity> = null;
  /** The level Preview runs: the user's choice while the open project supports it, else the first level it supports. */
  public var previewFidelity:nativekit.sim.SimulationFidelity {
    get {
      var chosen = chosenPreviewFidelity;
      if (chosen != null && simulation.previewBlock(chosen, session) == null) return chosen;
      for (level in FidelityPanel.LEVELS) if (simulation.previewBlock(level, session) == null) return level;
      return chosen ?? nativekit.sim.SimulationFidelity.Kinematic;
    }
    set(level) {
      chosenPreviewFidelity = level;
      return level;
    }
  }
  public private(set) var kinematicPreview:Null<ProjectKinematicPreview> = null;
  /** Play, pause and scrubbing of the open geometry preview; null exactly when `kinematicPreview` is. */
  public private(set) var previewTransport:Null<GeometryPreviewTransport> = null;

  function geometryPlaying():Bool {
    var preview = kinematicPreview;
    return preview != null && preview.cursor.playing;
  }

  /** Whether the transport may act: nothing is being built or stopped, and the open document can be simulated. */
  public function canSimulate():Bool return activeDomain()?.supportsSimulation() != false && !documents.blocked()
    && simulationBuild == null && simulationStop == null;

  /** Closes the geometry preview. `reason` tells the user why, when they did not ask for it themselves. */
  public function closeGeometryPreview(?reason:String):Void {
    var old = kinematicPreview;
    kinematicPreview = null;
    previewTransport = null;
    if (old != null) {
      old.dispose();
      if (reason != null) log("Geometry preview closed: " + reason);
      if (sceneCollision != null) {
        sceneCollision.dispose();
        sceneCollision = null;
      }
    }
  }

  public function openGeometryPreview():Void {
    if (simulation.isActive()) throw "Stop the current simulation before opening geometry preview";
    machineControlPanel.commitGesture();
    var candidate = new ProjectKinematicPreview(session, scene, simulation.timestep);
    closeGeometryPreview();
    kinematicPreview = candidate;
    previewTransport = new GeometryPreviewTransport(candidate.cursor, log);
    enterSimulationMode();
  }

  final domains = app.editor.EditorDomainRegistry.create();
  public private(set) var session:ProjectDocumentSession;
  final openTabs:Array<app.editor.DocumentTabBar.DocumentTab> = [];
  var activeTabIndex:Int = 0;
  var tabRevision:Int = 0;
  @:unobservable var nextTabId:Int = 2;


  function makeTab(tabSession:ProjectDocumentSession):app.editor.DocumentTabBar.DocumentTab {
    final number = nextTabId++;
    final tabId = "tab-" + number;
    final untitledLabel = "Untitled " + number;
    var tabDocuments = new SceneDocumentController(tabSession, (save, path, complete) -> {
      var chooser = files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, documentChanged, commitActiveDrag, cancelActiveDrag);
    #if !wasm
    if (files != null) tabDocuments.confirmUnsaved = files.confirmUnsaved;
    #end
    var tabVariants = new ProjectVariantController(tabSession,
      simulation, tabDocuments.requestRun, invalidateView, () -> {
        documentChanged();
        commands.execute("scene.fit-all");
      }, () -> tabDocuments.blocked() || kinematicPreview != null);
    var tabMission = new MissionController(tabSession, simulation, invalidateView, id -> {
      scene.selectTreeKey("project:" + id);
      invalidateView();
    });
    tabDocuments.busy = () -> startLoading != null
      || tabVariants.isLoading() || simulationBuild != null || simulationStop != null;
    tabSession.onPartSaved = refreshDependentAssemblies;
    tabDocuments.openDesignProject = openProjectRoot;
    tabDocuments.openInBackground = openAcceptedInBackground;
    tabDocuments.opened = showDocument;
    tabDocuments.saved = captureThumbnail;
    return {
      id: tabId,
      untitledLabel: untitledLabel,
      session: tabSession,
      documents: tabDocuments,
      projectVariants: tabVariants,
      missionController: tabMission
    };
  }

  function isEmptyUntitledTab():Bool
    return session.path == null && session.projectReference == null && !session.isDirty()
      && session.architecture == null && scene.records().length == 0;

  /** New: reuses an empty untitled tab, and otherwise opens another one, so no document is replaced. */
  @:allow(app.editor.EditorDocumentCommands) function requestNewInTab():Void {
    if (isEmptyUntitledTab()) documents.requestNew();
    else openNewTab();
  }

  /** New part: like New, it never replaces a document. */
  @:allow(app.editor.EditorDocumentCommands) function requestNewPartInTab():Void {
    if (documents.blocked()) return;
    if (!isEmptyUntitledTab()) addTab();
    documents.requestNewPart();
  }

  /** Runs an action that installs a document, in the tab New would use. */
  @:allow(app.editor.StartPanel) function requestRunInTab(action:Void->Void):Void {
    if (documents.blocked()) return;
    if (!isEmptyUntitledTab()) addTab();
    documents.requestRun(action);
  }

  /** Brings the document that was just opened in front of the Start page, keeping the panel its domain chose. */
  function showDocument():Void {
    final chosen = activeDomain() == null ? null : workspace.activePanelId;
    workspace.activate("perspective");
    if (chosen != null && TRANSIENT_PANELS.indexOf(chosen) < 0) workspace.activate(chosen);
    invalidateView();
  }

  /** The path the active document has in the recent files: its design project's when it is part of one. */
  function recentPath():Null<String> return session.designProject?.path ?? session.path;

  /** Pictures the active document for its recent-files card. The document is already saved, so a failure is only logged. */
  function captureThumbnail():Void {
    final path = recentPath();
    if (path == null) return;
    // Saving can refresh the assembly, which disposes the scene that the viewport shows.
    if (sceneGeneration != session.generation) documentChanged();
    try thumbnails.captureAndSave(path, perspectiveViewport) catch (failure:Exception)
      log('No thumbnail for this save: $failure');
  }

  @:allow(app.editor.EditorDocumentCommands) function requestOpenInTab():Void {
    var chooser = files;
    if (isEmptyUntitledTab() || chooser == null) {
      documents.requestOpen();
      return;
    }
    chooser.choose(false, session.path, (chosen, err) -> {
      if (err != null) {
        reportFailure("Open failed: " + err);
        return;
      }
      if (chosen == null || chosen.length == 0) return;
      openPathInNewTab(chosen);
    });
  }

  function openPathInNewTab(path:String):Void {
    if (documents.blocked()) return;
    for (i in 0...openTabs.length) if (openTabs[i].session.path == path) {
      switchTab(i);
      showDocument();
      return;
    }
    if (isEmptyUntitledTab()) documents.requestOpenPath(path);
    else documents.requestOpenBeside(path, installInNewTab);
  }

  /** Adds a tab for a document only once it has loaded, so a declined or failed Open leaves the tabs as they were. */
  function installInNewTab(load:ProjectDocumentSession->Void):Void {
    final target = new ProjectDocumentSession(null, false);
    try load(target) catch (failure:Exception) {
      target.dispose();
      throw failure;
    }
    target.beforeReplace = simulation.clear;
    openTabs.push(makeTab(target));
    activateTab(openTabs.length - 1);
  }

  function requestNewProject():Void {
    final chooser = files;
    if (chooser == null || documents.blocked() || simulation.isActive()) return;
    final current = session;
    final dialogs:SceneFileDialogs = chooser;
    dialogs.chooseImport("Choose the startup HXON building, assembly or part", (design, error) -> {
      if (current != session || documents.blocked() || simulation.isActive()) return;
      if (error != null) {
        documents.fail(error);
        return;
      }
      if (design == null) return;
      final file = std.fs.Path.of(design);
      dialogs.chooseProjectDestination(file, (destination, failure) -> {
        if (current != session || documents.blocked() || simulation.isActive()) return;
        if (failure != null) {
          documents.fail(failure);
          return;
        }
        if (destination != null) createProject(destination, Existing(file));
      });
    });
  }

  function requestProjectTemplate(kind:projectkit.authoring.ProjectModel.DocumentKind, name:String):Void {
    final chooser = files;
    if (chooser == null || documents.blocked() || simulation.isActive()) return;
    final current = session;
    chooser.chooseExport("Create project and startup design", name + ".project.hxon", (destination, failure) -> {
      if (current != session || documents.blocked() || simulation.isActive()) return;
      if (failure != null) documents.fail(failure);
      else if (destination != null) createProject(destination, Template(kind));
    });
  }

  function createProject(destination:std.fs.Path, start:DesignProject.ProjectStart):Void {
    try {
      final selection = DesignProject.create(destination, start);
      openProjectRoot(selection);
      if (session.designProject == selection.project) workspace.close("start");
    } catch (failure:Exception) {
      documents.fail(failure);
    }
    invalidateView();
  }

  function refreshDependentAssemblies(saved:String):Void {
    for (tab in openTabs) {
      final warning = tab.session.refreshSavedPart(saved);
      if (warning != null) log(warning);
    }
    invalidateView();
  }

  /** Undo and redo can return an assembly to its saved state, where a postponed refresh can go ahead. */
  function retryPendingRefresh():Void {
    _ = session.retryRefresh();
    if (sceneGeneration != session.generation) documentChanged();
  }

  function openProjectRoot(selection:DesignProject.DesignSelection):Void {
    final project = selection.project;
    openProjectLink(project, selection.item.link, selection);
    if (session.designProject != project) return;
    // Keep other tabs on the same manifest revision, even if a link was removed.
    for (tab in openTabs) if (tab.session.designProject?.path == project.path && tab.session != session)
      tab.session.attachProject(project);
  }

  final projectLinkEditor = new app.editor.ProjectLinkEditor();

  function editProject(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      change:projectkit.authoring.ProjectEdit):Void {
    if (documents.blocked() || simulation.isActive() || session.designProject != project
      || session.path != project.location(link)) return;
    try {
      final created = project.edit(change);
      projectLinkEditor.reset();
      for (tab in openTabs) if (tab.session.designProject == project) tab.session.attachProject(project);
      if (created != null) openProjectLink(project, created.item.link, created);
      else if (session.designProject == null) syncDomainLayout();
    } catch (failure:Exception) {
      documents.fail(failure);
    }
    invalidateView();
  }

  function openProjectLink(project:DesignProject, link:projectkit.authoring.ProjectModel.ProjectLink,
      ?root:DesignProject.DesignSelection):Void {
    if (documents.blocked() || simulation.isActive()) return;
    final path = project.location(link);
    for (i in 0...openTabs.length) {
      final existing = openTabs[i].session;
      if (existing.path != path) continue;
      // The same assembly file can resolve its part IDs differently in another manifest.
      final mechanical = existing.mechanical;
      if (mechanical != null && existing.designProject?.path != project.path
        && mechanical.current.source.hasLinkedParts()) continue;
      existing.attachProject(project);
      if (i != activeTabIndex) activateTab(i);
      else {
        syncDomainLayout();
        invalidateView();
      }
      return;
    }
    final reuse = isEmptyUntitledTab();
    final target = reuse ? session : new ProjectDocumentSession(null, false);
    try {
      target.openLinked(root ?? project.read(link.id));
    } catch (failure:Exception) {
      if (!reuse) target.dispose();
      documents.fail(failure);
      return;
    }
    if (reuse) {
      documentChanged();
      invalidateView();
    } else {
      target.beforeReplace = simulation.clear;
      openTabs.push(makeTab(target));
      activateTab(openTabs.length - 1);
    }
  }

  function cycleTab(delta:Int):Void {
    if (openTabs.length <= 1 || documents.blocked()) return;
    var next = (activeTabIndex + delta) % openTabs.length;
    if (next < 0) next += openTabs.length;
    requestTab(next);
  }

  /** The tab, by ID, that waits for the user to give up the simulation of the active one. */
  var pendingTab:Null<String> = null;

  /** Switches tabs for the user, who is asked first when that would discard a simulation. */
  function requestTab(index:Int):Void {
    if (index == activeTabIndex || index < 0 || index >= openTabs.length || documents.blocked()) return;
    if (!simulation.isActive()) {
      switchTab(index);
      return;
    }
    pendingTab = openTabs[index].id;
    invalidateView();
  }

  /** Answers the question `requestTab` asked. */
  function resolvePendingTab(switching:Bool):Void {
    var id = pendingTab;
    pendingTab = null;
    if (switching) for (i in 0...openTabs.length) if (openTabs[i].id == id) {
      switchTab(i);
      break;
    }
    invalidateView();
  }

  function activateTab(index:Int):Void {
    if (index < 0 || index >= openTabs.length) return;
    pendingTab = null;
    if (simulation.isActive() || kinematicPreview != null) {
      closeGeometryPreview();
      simulation.clear();
      log("Simulation stopped");
      modeBeforePlay = null;
      switchMode(EditorMode.Design);
    }
    cancelActiveDrag();
    projectLinkEditor.reset();
    activeTabIndex = index;
    var tab = openTabs[index];
    session = tab.session;
    documents = tab.documents;
    projectVariants = tab.projectVariants;
    missionController = tab.missionController;
    sceneGeneration = -1;
    tabRevision++;
    documentChanged();
    invalidateView();
  }

  function switchTab(index:Int):Void {
    if (index == activeTabIndex || index < 0 || index >= openTabs.length) return;
    if (documents.blocked()) return;
    activateTab(index);
  }

  function openNewTab():Void {
    if (documents.blocked()) return;
    addTab();
    showDocument();
  }

  /** Adds an empty tab and switches to it, leaving the panels as they are until it has its document. */
  function addTab():Void {
    var nextSession = new ProjectDocumentSession(null, false);
    nextSession.beforeReplace = simulation.clear;
    var tab = makeTab(nextSession);
    openTabs.push(tab);
    activateTab(openTabs.length - 1);
  }

  function closeTab(index:Int):Void {
    if (index < 0 || index >= openTabs.length || documents.blocked()) return;
    if (openTabs.length == 1 && isEmptyUntitledTab()) {
      showStartPage();
      return;
    }
    var tab = openTabs[index];
    if (tab.session.isDirty()) {
      if (index != activeTabIndex) activateTab(index);
      documents.requestRun(() -> removeTab(tab.id));
    } else {
      removeTab(tab.id);
    }
  }

  function removeTab(tabId:String):Void {
    var idx = -1;
    for (i in 0...openTabs.length) if (openTabs[i].id == tabId) {
      idx = i;
      break;
    }
    if (idx < 0) return;
    // The editor always has a document: an empty one takes the place of the last, behind the Start page.
    final last = openTabs.length == 1;
    if (last) addTab();
    var removed = openTabs.splice(idx, 1)[0];
    removed.projectVariants.cancel();

    if (idx == activeTabIndex) {
      var nextIdx = idx >= openTabs.length ? openTabs.length - 1 : idx;
      activateTab(nextIdx);
    } else {
      if (idx < activeTabIndex) activeTabIndex--;
      tabRevision++;
      invalidateView();
    }
    removed.session.dispose();
    if (last) showStartPage();
  }

  // Check all dirty documents before closing the window. A cancelled prompt
  // leaves every tab open and keeps the document under review active.
  function confirmCloseTabs(start:Int, close:Void->Void):Void {
    for (index in start...openTabs.length) if (openTabs[index].session.isDirty()) {
      if (activeTabIndex != index) activateTab(index);
      documents.requestClose(() -> confirmCloseTabs(index + 1, close));
      return;
    }
    close();
  }

  function activeDomain():Null<app.editor.EditorDomain>
    return domains.find(domain -> domain.isActive(session));

  function syncDomainLayout():Void {
    for (domain in domains) domain.syncLayout(workspace, session, mode == EditorMode.Design, false,
      perspectiveViewport != null);
    if (session.designProject == null) workspace.close("design-documents");
    else workspace.open("design-documents", "hierarchy");
  }

  public function showDrawingPanel(id:String):Void {
    final domain = activeDomain();
    if (domain == null) return;
    if (mode != EditorMode.Design) switchMode(EditorMode.Design);
    if (domain.showPanel(workspace, session, id)) invalidateView();
  }
  public final printerLink:PrinterLink;
  /** The document whose printer model follows the machine `printerLink` is connected to, and its design pose. */
  var mirrored:Null<PrinterMirror> = null;
  public var mirrorPrinter:Bool {
    get return mirrored != null;
  }
  var reportedPrinterSummary:String = "";

  public private(set) var documents:SceneDocumentController;
  @:borrowed public var scene:EditorScene {
    get return session.scene;
  }
  public final files:Null<SceneFileDialogs>;
  var sceneGeneration:Int = 0;
  @:allow(tests.PatternEditorTests) @:allow(InspectorResizeTests) @:allow(SceneTreeHoverTests) @:allow(app.editor
    .HierarchyPanel) @:allow(app.editor
    .SceneObjectCommands) var treeModel:EditorSceneTree;
  final telemetry:TelemetryPanel;
  final missionPanel = new app.editor.MissionPanel();
  public private(set) var missionController:MissionController;
  public private(set) var projectVariants:ProjectVariantController;
  @:allow(tests.CncRetention) final cncPanel = new app.editor.CncPanel();
  @:allow(tests.MachineControlRetention) @:allow(app.editor.EditorDocumentCommands) final machineControlPanel =
    new app.editor.MachineControlPanel();
  @:allow(tests.HeadlessEditorProfile) final inspectionCamera = new app.editor.InspectionCameraPanel();
  final sceneCard = new app.editor.SceneControlsCard();
  var inspectionCameraRequested = false;
  static inline var MAX_LOG_LINES:Int = 1000;
  static inline final PRINTER_MIRRORING = "Mirror is on: the model follows the real printer.";
  /** A new object that would look smaller than this is framed. */
  static inline var MIN_CREATED_PIXELS:Float = 48.0;
  final logLines:Array<String> = [];
  // The console view edits nothing: it is a read-only text area over this document, so its text is
  // selectable and copyable. logLengths holds each entry's code-point length for trimming old lines.
  final consoleDocument:TextDocument = new TextDocument("");
  final logLengths:Array<Int> = [];
  /** The last edit or command that failed, shown in the status bar until one succeeds or the selection moves on. */
  var lastFailure:Null<String> = null;
  var lastFailureSelection:String = "";
  @:allow(app.editor.SceneViewCommands) var gridVisible:Bool = true;
  @:allow(app.editor.SceneViewCommands) var cosmeticThreadsVisible:Bool = true;
  var simulationOverlaysVisible:Bool = true;
  /** COLLISION.md CL8b: the scene's collision world, its settings, and the toolbar's summary of what it found. */
  var collisionsVisible:Bool = true;
  var collisionNearMillimetres:Float = 10.0;
  var sceneCollision:Null<SceneCollision> = null;
  public private(set) var collisionSummary:Null<String> = null;
  var gridSnapEnabled:Bool = false;
  @:allow(app.editor.SceneViewCommands) var gridSpacing:Float = 0.25;
  /** The viewport's lighting preset number, from the saved setting. */
  @:allow(app.editor.InspectionCameraPanel) @:allow(app.editor.SceneViewCommands) var lightingPreset:Int = 0;
  var paletteVisible:Bool = false;
  var toolbarMenuVisible:Bool = false;
  @:allow(app.editor.HobberScenePanel) @:allow(app.editor.SensorPanel) var viewportWidth:Float =
    Main.DEFAULT_WINDOW_WIDTH;
  var viewportHeight:Float = Main.DEFAULT_WINDOW_HEIGHT;
  var toolbarDensity:EditorToolbarDensity = Full;
  public private(set) var mode:EditorMode = EditorMode.Design;
  public private(set) var preferences:AppPreferences;
  /** The open Editor Settings dialog's state, or null while it is closed. */
  public private(set) var settingsPanel:Null<SettingsPanelController> = null;
  public private(set) var shortcutsPanel:Null<ShortcutsPanelController> = null;
  /** "general" or "shortcuts": the Editor Settings tab shown. */
  public private(set) var settingsTab:String = "general";
  /** The user's shortcut choices, applied to `commands` and saved with the settings. */
  public private(set) var shortcutBindings:ShortcutBindings;
  /** Samples per pixel the 3D viewport asks for; one is off. Kept when the viewport is replaced. */
  public private(set) var antialiasing:Int = AppPreferences.DEFAULT_ANTIALIASING;
  // Start page example that is queued to open; it runs a few frames later so "Opening..." is visible first.
  @:allow(app.editor.StartPanel) var startLoading:Null<ExampleEntry> = null;
  var projectOpenStartedAt:Float = 0.0;
  var projectFrameControl:Null<ProjectLoadControl> = null;
  var startLoadDelay:Int = 0;
  // Whether the queued document gets a tab of its own; the project the editor is launched with uses the first one.
  var startInOwnTab:Bool = false;
  // The manifest the user reviewed for the queued project, checked again just before its code runs.
  var startManifest:Null<ProjectManifestSnapshot> = null;
  // The worker-thread build behind startLoading, when the example is a project.
  var startJob:Null<ExampleLoadJob> = null;
  @:allow(app.editor.StartPanel) var startFailure:Null<String> = null;
  var startLoadingPhase:String = "Starting";
  var startLoadingElapsedSeconds:Int = 0;
  var startLoadingCancelling:Bool = false;
  var reportedMissionFailure:Null<String> = null;
  final startExamples = new app.editor.ExampleBrowser();
  var lastRecordedPath:Null<String> = null;
  // Each mode keeps the layout it was left in; the mode set itself is never persisted.
  final modeSnapshots:Map<String, DockWorkspaceSnapshot> = new Map();
  // Mode to return to when the simulation stops after Play switched into Simulate.
  var modeBeforePlay:Null<EditorMode> = null;
  var contextMenuVisible:Bool = false;
  @:allow(SceneAddMenuDiagnostics) @:allow(app.editor.HierarchyPanel) var hierarchyAddVisible:Bool = false;
  @:allow(app.editor.HierarchyPanel) var hierarchySearch:String = "";
  public final extrusionBrowser = new app.editor.ExtrusionBrowser();
  var hierarchyMenuVisible:Bool = false;
  var hierarchyMenuX:Float = 0.0;
  var hierarchyMenuY:Float = 0.0;
  var hierarchyAddX:Float = 12.0;
  var hierarchyAddY:Float = 120.0;
  var renameId:Null<String> = null;
  var renameValue:String = "";
  var visibilityPopupVisible:Bool = false;
  var visibilityPopupX:Float = 0;
  var visibilityPopupY:Float = 0;
  var viewportOptionsVisible:Bool = false;
  var viewportOptionsX:Float = 0.0;
  var viewportOptionsY:Float = 0.0;
  var viewAngleMenuVisible:Bool = false;
  var viewAngleMenuX:Float = 0.0;
  var viewAngleMenuY:Float = 0.0;
  var contextMenuX:Float = 0.0;
  var contextMenuY:Float = 0.0;
  var componentLab:Null<ComponentLab> = null;
  var characterPreview:Null<CharacterPreview> = null;
  public private(set) var perspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:allow(app.editor.InspectionCameraPanel) final hostContext:Null<UiHostContext>;
  /**
   * The editor's root, one description submitted every frame: a component over the editor's observed state, so a frame in
   * which nothing it read changed reuses the submitted tree, and otherwise only what read a change runs again.
   */
  @:unobservable final root:TrackedScope;
  @:unobservable var sceneInspector:Null<PropertyInspector> = null;
  @:unobservable var inspectorSelectionRevision:Int = -1;
  /** The selected object's rows, made again when the selection changes (`scenePropertiesKey`). */
  @:unobservable var sceneProperties:Null<Array<haxeon.ui.properties.PropertyDescriptor>> = null;
  @:unobservable var scenePropertiesKey:String = "";
  /**
   * The inspector state of the most recently selected objects, newest first, by `scenePropertiesKey`: an object selected
   * again shows its drafts, errors, open sections and scroll position as they were left.
   */
  @:unobservable var recentInspectors:Array<RecentInspector> = [];

  /** The inspector state of the object `key`, kept for the four most recently selected objects. */
  function inspectorState(key:String):PropertyInspectorController {
    var recent = recentInspectors;
    for (index in 0...recent.length) if (recent[index].key == key) {
      var found = recent[index];
      if (index > 0) {
        recent.splice(index, 1);
        recent.unshift(found);
      }
      return found.state;
    }
    var made = new RecentInspector(key, new PropertyInspectorController());
    recent.unshift(made);
    if (recent.length > 4) recent.pop();
    return made.state;
  }
  /** The selected sensor's rows, made again when it or the sensor model changes. */
  @:unobservable var sensorProperties:Null<Array<haxeon.ui.properties.PropertyDescriptor>> = null;
  @:unobservable var sensorInspectorSensor:Null<robotkit.model.Sensor> = null;
  @:unobservable var sensorInspectorModel:Null<robotkit.model.RobotModel> = null;
  var printerRevision:Int = 0;
  @:unobservable var reportedPrinterConfirmation:Null<app.PrinterLink.PrinterConfirmation> = null;
  @:unobservable var reportedPrinterPhase:app.PrinterLink.PrinterPhase = app.PrinterLink.PrinterPhase.Disconnected;
  @:unobservable var reportedLaserFailure:Null<String> = null;
  var projectUiExtension:Null<ProjectUiExtension> = null;
  var projectUiReference:Null<String> = null;
  var projectUiError:Null<String> = null;
  public var projectInitialAction:Null<String> = null;
  var activeFramePresentation:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable var idleFramePresentation:Null<ApplicationPresentationSnapshot> = null;

  @:allow(app.editor.InspectionCameraPanel) function currentFramePresentation():Null<ApplicationPresentationSnapshot>
    return simulation.isActive() || kinematicPreview != null ? activeFramePresentation : idleFramePresentation;
  @:unobservable var syncedPerspectiveViewport:Null<EditorPerspectiveViewport> = null;
  @:unobservable var syncedPerspectiveFrame:Null<ApplicationPresentationSnapshot> = null;
  @:unobservable var syncedPerspectiveActive:Bool = false;
  @:unobservable var annotationPreviewKey:String = "";
  @:unobservable var annotationPreview:Array<app.ViewportRobotAnnotations.ViewportRobotAnnotation> = [];
  var refinementFrameSubmitted:Bool = false;
  final semanticRecordPath:Null<String>;
  var lastRecordedSelection:String = "";
  var lastSemanticAction:Null<{action:String, data:Any}> = null;
  public var sensors:SensorConfiguration {
    get return session.sensors;
  }

  public function new(?fonts:FontCollection,
      ?workspaceFile:String,
      ?theme:Theme,
      ?world:RobotWorld,
      ?hostContext:UiHostContext,
      ?setupScript:String,
      ?projectPath:String,
      ?recordPath:String,
      demo:Bool = false,
      ?files:SceneFileDialogs,
      ?projectVariant:String) {
    this.hostContext = hostContext;
    var renderRoot:Void->View = () -> new Text("");
    root = new TrackedScope("editor", () -> renderRoot());
    #if !wasm
    // The drivers for the live displays the editor knows how to fill (the web build has no native pendant core yet).
    machinekit.pendant.device.PendantDisplayDriver.register();
    machinekit.pendant.device.PendantLedDriver.register();
    #end
    printerLink = new PrinterLink(hostContext == null ? null : hostContext.events);
    semanticRecordPath = recordPath;
    workspacePath = workspaceFile == null || workspaceFile.length == 0 ? defaultWorkspacePath() : workspaceFile;
    preferences = AppPreferences.besideWorkspace(workspacePath);
    thumbnails = new app.editor.DocumentThumbnails(workspacePath);
    sceneCard.attach(preferences.store);
    appearance = new EditorAppearance(theme != null ? theme : savedThemeFor(preferences));
    if (fonts != null) HxonCodePanel.loadFont(fonts);
    ui = new UiContext(null, fonts, appearance.theme);
    ui.setStyleSheet(EditorStyles.styles());
    commands = ui.commands;
    this.world = world == null ? new RobotWorld() : world;
    simulation = new ApplicationSimulation(this.world, ApplicationSimulation.MUJOCO);
    simulation.backgroundPacing = hostContext != null;
    session = new ProjectDocumentSession(demo ? BimEditorDemo.create() : null, demo);
    storage = new FileDockWorkspacePersistence(workspacePath);
    workspaceSaves = new WorkspaceSaveWorker(storage, WORKSPACE_KEY);
    antialiasing = preferences.antialiasing;
    session.beforeReplace = simulation.clear;
    if (setupScript != null) {
      var scripted = session.openScript(setupScript);
      simulation.setBackend(scripted.backend);
      simulation.setTimestep(scripted.timestep);
    }
    // A window must paint its first frame before a project builds, so a hosted editor opens the launch
    // project on a worker thread once it is up. Without a window there is nothing to keep responsive.
    var deferredProject:Null<String> = null;
    if (projectPath != null && !session.tryOpenDesign(projectPath)) {
      if (hostContext != null) deferredProject = projectPath;
      else {
        var generated = ProjectSourceLoader.load(projectPath, null, null, projectVariant);
        session.openGeneratedProject(generated, projectPath);
      }
    }
    // The initial viewport below already belongs to this generation. Saving must
    // not replace it or discard the user's framing.
    sceneGeneration = session.generation;
    bimEditor = createBimEditor(session);
    // The launcher gives native file dialogs when its host has a window for them; a headless run opens none.
    this.files = files;
    var onDocumentChanged:Void->Void = () -> {};
    var onCommitDrag:Void->Void = () -> {};
    var onCancelDrag:Void->Void = () -> {};
    var onInvalidateView:Void->Void = () -> {};
    var onVariantApplied:Void->Void = () -> {};
    var onVariantBlocked:Void->Bool = () -> false;
    var onMissionSelect:String->Void = _ -> {};
    documents = new SceneDocumentController(session, (save, path, complete) -> {
      var chooser = files;
      if (chooser == null) complete(null, "File dialogs require the desktop host");
      else chooser.choose(save, path, complete);
    }, () -> onDocumentChanged(), () -> onCommitDrag(), () -> onCancelDrag());
    #if !wasm
    if (files != null) documents.confirmUnsaved = files.confirmUnsaved;
    #end
    projectVariants = new ProjectVariantController(session,
      simulation, documents.requestRun, () -> onInvalidateView(), () -> onVariantApplied(), () -> onVariantBlocked());
    missionController = new MissionController(session, simulation, () -> onInvalidateView(),
      id -> onMissionSelect(id));
    treeModel = new EditorSceneTree(session.scene, session.projectAssemblyDefinition,
      domains.find(d -> d.isActive(session))?.hierarchyProvider(session));
    telemetry = new TelemetryPanel(demo);
    workspace = createWorkspaceModel();
    shortcutBindings = new ShortcutBindings(commands, preferences.store);

    // Every non-nullable field is now initialized; bind live callbacks and finish setup.
    renderRoot = view;
    onDocumentChanged = documentChanged;
    onCommitDrag = commitActiveDrag;
    onCancelDrag = cancelActiveDrag;
    onInvalidateView = invalidateView;
    onVariantApplied = () -> {
      documentChanged();
      commands.execute("scene.fit-all");
    };
    onVariantBlocked = () -> documents.blocked() || kinematicPreview != null;
    onMissionSelect = id -> {
      scene.selectTreeKey("project:" + id);
      invalidateView();
    };
    commands.onInvoked = (id, result) -> {
      switch (result.status) {
        case Rejected(message) | Failed(message):
          reportFailure((commands.get(id)?.label ?? id) + ": " + message);
        default:
      }
      if (semanticRecordPath != null) recordSemantic("command",
        {
          id: id,
          status: '${result.status}',
          changed: result.changed,
          selected: scene.selectedId,
          documentPath: session.path,
          documentDirty: session.isDirty()
        });
    };
    attachSceneRecorder();
    // The settings dialog edits the store directly; apply what it changes.
    preferences.store.onChanged(AppSettings.ANTIALIASING, _ -> {
      if (preferences.antialiasing != antialiasing) setAntialiasing(preferences.antialiasing, false);
    });
    preferences.store.onChanged(AppSettings.COLOR_SCHEME, _ -> {
      var dark = preferences.store.getString(AppSettings.COLOR_SCHEME) == "dark";
      if (dark != appearance.dark) applyTheme(dark ? Theme.dark() : Theme.light());
    });
    preferences.store.onChanged("editors/3d", _ -> readViewSettings());
    preferences.store.onChanged("", _ -> {
      if (settingsPanel != null) invalidateView();
    });
    documents.busy = () -> startLoading != null
      || projectVariants.isLoading() || simulationBuild != null || simulationStop != null;
    session.onPartSaved = refreshDependentAssemblies;
    documents.openDesignProject = openProjectRoot;
    documents.openInBackground = openAcceptedInBackground;
    documents.opened = showDocument;
    documents.saved = captureThumbnail;
    openTabs.push({
      id: "tab-1",
      untitledLabel: "Untitled",
      session: session,
      documents: documents,
      projectVariants: projectVariants,
      missionController: missionController
    });
    final activeHost = hostContext;
    if (activeHost != null) activeHost.onCloseRequested = close -> {
      for (tab in openTabs) tab.projectVariants.cancel();
      // A running build must not keep the window from closing: cancel it and let the normal prompt run.
      if (startJob != null) {
        startJob.control.cancel();
        startJob = null;
        startLoading = null;
      }
      // The process may not exit while a program is still being planned on a worker thread (see ProgramPlanner).
      function finishClose():Void confirmCloseTabs(0, () -> {
        motionkit.robot.ProgramPlanner.shutdown();
        close();
      });
      if (simulationStop != null) closeAfterSimulationStop = finishClose;
      else finishClose();
    };
    treeModel.canChangeVisibility = () -> !documents.blocked();
    treeModel.onVisibilityChanged = () -> {

      invalidateView();
    };
    if (activeHost != null) {
      final gpuHost = activeHost;
      simulation.laserRendererFactory = () -> nativekit.scene.SceneRenderer.createBorrowedId(gpuHost.gpuRendererId);
      var viewport = new EditorPerspectiveViewport("scene-perspective", scene, gpuHost);
      perspectiveViewport = viewport;
      viewport.selectionTree = treeModel;
      viewport.setSampleCount(antialiasing);
      viewport.setLightingPreset(lightingPreset);
      configurePresentationViewport();
    }
    for (line in scene.part != null ? [
      "Part ready",
      "Double-click a dimension, type a value and press Enter to apply it. Escape cancels."
    ] : demo ? [
      "Demo scene ready",
      "Select a box; edit position or visibility",
      "Middle-drag to orbit; Shift+middle to pan; right-drag + WASD to fly; scroll to zoom"
    ] : [
      "Scene ready",
      "Use Add to create an object"
    ]) log(line);
    readViewSettings();
    observeScene();
    updateCommandContext();

    workspacePanelContents = buildWorkspacePanelContents();
    for (domain in domains) domain.registerPanels(workspace, workspacePanelContents, () -> session, files);
    workspace.listen(() -> {
      var viewport = perspectiveViewport;
      if (!workspace.isOpen("extrusions") && viewport != null) viewport.cancelExtrusionPick();
    });
    DockWorkspaceStorage.restoreOrDefault(workspace, storage, WORKSPACE_KEY);
    if (mode != EditorMode.Simulate) workspace.close("inspection-camera");
    // Layouts saved before transient panels existed can still contain them; they open only on request.
    for (id in TRANSIENT_PANELS) if (workspace.isOpen(id)) workspace.close(id);
    syncDomainLayout();
    var initialViewport = perspectiveViewport;
    if (deferredProject != null) openProjectInBackground(deferredProject, projectVariant);
    else if (projectPath != null && initialViewport != null) {
      workspace.activate("perspective");
      scene.select("scene");
      initialViewport.frameSelected();
      activeDomain()?.onDocumentLoaded(session, workspace, initialViewport);
    }
    workspace.listen(queueWorkspaceSave);
    printerLink.onStatus = followPrinter;
    printerLink.onEvent = printerReported;
    cncPanel.printerControls = new app.editor.CncPanel.PrinterControls(printerLink, commands);
    installCommands();
    shortcutBindings = new ShortcutBindings(commands, preferences.store);
  }

  /**
   * The per-frame update step, run before a build: samples live simulation state into the panels and the inspection
   * camera and advances viewport animation. Builds only read what it leaves.
   */
  public function updatePresentation(deltaSeconds:Float):Void {
    var viewport = perspectiveViewport;
    if (viewport != null) viewport.flushAssemblyDrag();
    if (workspace.isOpen("start")) preferences.refreshRecentAvailability();
    projectVariants.update();
    updateProjectUiExtension();
    if (workspace.isOpen("machine-control")) machineControlPanel.update(this);
    else machineControlPanel.cancelGesture();
    machineControlPanel.updateLive(this, workspace.isOpen("machine-control"));
    if (workspace.isOpen("mission")) missionPanel.update(missionController);
    if (workspace.isOpen("cnc")) cncPanel.update(simulation, session);
    var preview = kinematicPreview;
    if (preview != null) activeFramePresentation = new ApplicationPresentationSnapshot(null,
      [],
      preview.poses(),
      nativekit.sim.SimulationFidelity.Kinematic,
      0,
      null,
      preview.cursor.time,
      preview.cursor.revision);
    else if (simulation.isActive()) activeFramePresentation = simulation.capturePresentationSnapshot();
    else idleFramePresentation = simulation.capturePresentationSnapshot();
    var cameraVisible = workspace.isOpen("inspection-camera") || inspectionCamera.overlay;
    if (cameraVisible) inspectionCamera.update(this);
    viewport = perspectiveViewport;
    if (viewport != null) {
      configurePresentationViewport();
      viewport.setPlacementOptions(gridSnapEnabled, gridSpacing, gridVisible);
      var frame = currentFramePresentation(), active = simulation.isActive() || kinematicPreview != null;
      if (syncedPerspectiveViewport != viewport || syncedPerspectiveFrame != frame
        || syncedPerspectiveActive != active) {
        viewport.setSimulationState(active,
          frame == null ? [] : frame.environment,
          frame == null ? 0 : frame.revision,
          frame == null ? null : frame.robots);
        syncedPerspectiveViewport = viewport;
        syncedPerspectiveFrame = frame;
        syncedPerspectiveActive = active;
      }
      var mission = processkit.session.MissionSessionProvider.player(simulation);
      viewport.setSimulationOverlays(simulationOverlaysVisible);
      var inspectedSensor = ViewportAnnotations.panelVisible(workspace.root, "sensors") ? sensors.selected() : null;
      var annotationSettings = preferences.store;
      viewport.setAnnotations(new ViewportAnnotations(simulationOverlaysVisible,
        annotationSettings.getBool(AppSettings.SENSOR_MOUNTS),
        annotationSettings.getBool(AppSettings.SENSOR_READINGS),
        annotationSettings.getBool(AppSettings.LINK_FRAMES),
        annotationSettings.getBool(AppSettings.ANNOTATIONS_THROUGH_GEOMETRY),
        inspectedSensor == null ? null : sensors.robotId,
        inspectedSensor == null ? null : inspectedSensor.id,
        annotationSettings.getBool(AppSettings.COLLISION_DETAILS)));
      if (viewport.annotationsRequested()) {
        var previewKey = session.generation + ":" + sensors.document.revision + ":" + scene.visualRevision;
        if (annotationPreviewKey != previewKey) {
          annotationPreview = ViewportRobotAnnotations.authored(sensors, session.liveAssemblyState,
            session.assemblyUnitMetres());
          annotationPreviewKey = previewKey;
        }
        var annotationRevision = previewKey;
        if (active && frame != null) {
          annotationRevision += ":" + frame.revision;
          for (robot in frame.robots) for (sensor in robot.sensors)
            annotationRevision += ":" + robot.id + ":" + sensor.sensorId + ":" + sensor.sequence;
        }
        viewport.setAnnotationRobots(active && frame != null
          ? ViewportRobotAnnotations.measured(frame.robots, annotationPreview) : annotationPreview, annotationRevision);
      }
      viewport.setCosmeticThreads(cosmeticThreadsVisible);
      viewport.setCollisions(editingCollisions());
      viewport.setMissionOverlay(mission == null
        || !simulation.isActive() || !simulationOverlaysVisible ? null : mission.overlay());
      viewport.advanceNavigation(deltaSeconds);
      if (viewport.advancePresentation(deltaSeconds)) invalidateView();
      viewport.preparePresentationFrame();
      if (!viewport.updateRetainedPaint()) invalidateView();
    }
    if (cameraVisible) {
      if (inspectionCamera.advancePresentation(deltaSeconds)) invalidateView();
      inspectionCamera.preparePresentationFrame();
      if (!inspectionCamera.requestPaintPatch()) invalidateView();
    }
  }

  /** Build the shared view tree for one host frame, after `updatePresentation`. */
  public function view():View {
    if (componentLab != null) return componentLab.view(ui);
    var workspaceView = new DockWorkspace(workspace, workspacePanelContents,
      availableHeight: Math.max(0.0, viewportHeight - TOOLBAR_HEIGHT - STATUS_HEIGHT));
    var layers:Array<StackChild> = [new StackChild("workspace",
      workspaceView,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    var documentDialog = makeDocumentDialog();
    if (documentDialog != null) layers.push(new StackChild("document-dialog",
      documentDialog,
      0.0,
      0.0,
      100,
      LayoutAxis.grow(),
      LayoutAxis.grow()));
    var shellStyle = fillStyle();
    shellStyle.background = appearance.canvas;
    var shell = new AppShell(
      new Stack(layers),
      // No hand-written key: the toolbar and its command buttons track the fields they read.
      new ReadScope("editor-top-bar", context -> topBar(context)),
      null,
      null,
      shellStyle,
      null,
      new ReadScope("editor-status-bar", context -> statusBar(context))
    );
    var windowLayers:Array<StackChild> = [new StackChild("shell",
      shell,
      0.0,
      0.0,
      0,
      LayoutAxis.grow(),
      LayoutAxis.grow())];
    if (toolbarMenuVisible && documentDialog == null) {
      var items = [for (id in [
        "editor.new-part",
        "editor.save-as",
        "scene.export-step",
        "editor.undo",
        "editor.redo",
        "scene.frame-selected",
        "scene.fit-all",
        "scene.reset-perspective",
        "scene.lighting-studio",
        "scene.lighting-soft",
        "scene.lighting-contrast",
        "scene.toggle-grid",
        "scene.toggle-simulation-overlays",
        "editor.toggle-dark-theme",
        "start.show",
        "editor.command-palette",
        "editor.settings"
      ]) commandItem(id)];
      items.push(MenuItem.section("panels-heading", "Panels", true));
      for (entry in EditorWorkspaceLayout.GENERAL_PANELS)
        items.push(commandItem("workspace.show." + entry.name, workspace.get(entry.panel)?.title));
      items.push(commandItem("workspace.reset", null, true));
      var toolbarMenu = new Menu(items, Math.max(8.0, viewportWidth - 228.0), FILE_BAR_HEIGHT, () -> {
        toolbarMenuVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("editor-more-menu", toolbarMenu, 0.0, 0.0, 25));
    }
    if (contextMenuVisible && documentDialog == null) {
      var items = [
        commandItem("scene.frame-selected"),
        commandItem("scene.fit-all"),
        new MenuItem("visibility",
          "Show / hide",
          () -> treeModel.toggleVisibility(treeModel.selectionKey()),
          !documents.blocked(), null, true),
        new MenuItem("isolate", "Isolate selected", () -> treeModel.isolateSelected(), !documents.blocked()),
        new MenuItem("show-all", "Show all", () -> treeModel.showAll(), !documents.blocked()),
        commandItem("scene.duplicate", null, true),
        commandItem("scene.delete"),
        commandItem("scene.add-face-hole"),
        commandItem("assembly.mate-planar", null, true),
        commandItem("assembly.mate-coaxial"),
        commandItem("assembly.mate-parallel"),
        commandItem("assembly.mate-perpendicular"),
        commandItem("assembly.convert-to-joint")
      ];
      var menu = new Menu(items, contextMenuX, contextMenuY, () -> {
        contextMenuVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("scene-context-menu", menu, 0.0, 0.0, 25));
    }
    if (hierarchyAddVisible && documentDialog == null) {
      var items = app.editor.SceneAddMenu.items(commands, ui.commandContext, invalidateView);
      var addMenu = new Menu(items, hierarchyAddX, hierarchyAddY, () -> {
        hierarchyAddVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("hierarchy-add-menu", addMenu, 0.0, 0.0, 25));
    }
    if (hierarchyMenuVisible && documentDialog == null) {
      var sceneLink = projectVariants.navigation(treeModel.selectionKey());
      var copiedItem = app.editor.SceneTreeReference.capture(treeModel, treeModel.selectionKey(),
        session.projectReference ?? session.path, session.projectVariant);
      var objectItems = app.editor.SceneTreeReference.copyItems(copiedItem, text -> {
        ui.clipboard.writeText(text);
        hierarchyMenuVisible = false;
        invalidateView();
      }).concat([new MenuItem("visibility",
        "Show / hide (Space)",
        () -> treeModel.toggleVisibility(treeModel.selectionKey()),
        !documents.blocked(), null, true), new MenuItem("isolate",
        "Isolate selected",
        () -> treeModel.isolateSelected(),
        !documents.blocked()), new MenuItem("show-all",
        "Show all",
        () -> treeModel.showAll(),
        !documents.blocked()), new MenuItem("rename",
        "Rename (F2)",
        () -> startRename(treeModel.selectionKey()),
        canEditObjects() && scene.object(treeModel.selectionKey()) != null),
        new MenuItem("reset-name", "Reset name", () -> {
          session.resetName(treeModel.selectionKey());
          hierarchyMenuVisible = false;
          invalidateView();
        }, canEditObjects() && scene.object(treeModel.selectionKey()) != null
          && session.generatedName(treeModel.selectionKey()) != null), new MenuItem("duplicate",
          "Duplicate",
          () -> commands.execute("scene.duplicate"),
          {var command = commands.get("scene.duplicate");
      command != null && command.isEnabled(ui.commandContext);
      }), new MenuItem("delete",
        "Delete",
        () -> commands.execute("scene.delete"),
        {var command = commands.get("scene.delete");
      command != null && command.isEnabled(ui.commandContext);
      }), new MenuItem("frame",
        "Frame selected",
        () -> commands.execute("scene.frame-selected"),
        scene.object(scene.selectedId) != null)]);
      if (sceneLink != null) objectItems.unshift(new MenuItem("open-linked-scene", sceneLink.label, () -> {
        projectVariants.navigate(sceneLink);
        hierarchyMenuVisible = false;
        invalidateView();
      }, projectVariants.snapshot().switchAllowed));
      var objectMenu = new Menu(objectItems, hierarchyMenuX, hierarchyMenuY, () -> {
        hierarchyMenuVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("hierarchy-object-menu", objectMenu, 0.0, 0.0, 26));
    }
    if (renameId != null && documentDialog == null) {
      windowLayers.push(new StackChild("hierarchy-rename-dialog",
        renameDialog(),
        0.0,
        0.0,
        40,
        LayoutAxis.grow(),
        LayoutAxis.grow()));
    }
    if (visibilityPopupVisible && documentDialog == null) {
      treeModel.canChangeVisibility = () -> !documents.blocked();
      treeModel.onVisibilityChanged = () -> {
        invalidateView();
      };
      windowLayers.push(new StackChild("component-visibility",
        app.editor.VisibilityPanel.popup(treeModel, visibilityPopupX,
        visibilityPopupY, viewportWidth, viewportHeight, !documents.blocked(), () -> {
          visibilityPopupVisible = false;
          invalidateView();
        }), 0, 0, 25, LayoutAxis.grow(), LayoutAxis.grow()));
    }
    if (viewportOptionsVisible && documentDialog == null) {
      var items:Array<MenuItem> = [];
      function section(key:String, label:String, ids:Array<String>):Void {
        items.push(MenuItem.section(key, label, items.length > 0));
        for (id in ids) items.push(commandItem(id));
      }
      section("grid-heading", "Grid",
        ["scene.grid-spacing-0.1", "scene.grid-spacing-0.2", "scene.grid-spacing-0.5"]);
      section("lighting-heading", "Lighting",
        ["scene.lighting-studio", "scene.lighting-soft", "scene.lighting-contrast"]);
      section("display-heading", "Display", [
        "scene.antialiasing-off",
        "scene.antialiasing-2x",
        "scene.antialiasing-4x",
        "scene.toggle-collisions",
        "scene.toggle-cosmetic-threads",
        "scene.toggle-services",
        "scene.toggle-simulation-overlays",
        "scene.toggle-sensors",
        "scene.toggle-sensor-readings",
        "scene.toggle-link-frames",
        "scene.toggle-collision-details",
        "scene.toggle-annotations-through-geometry"
      ]);
      var options = new Menu(items, viewportOptionsX, viewportOptionsY, () -> {
        viewportOptionsVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("viewport-options-menu", options, 0.0, 0.0, 25));
    }
    if (viewAngleMenuVisible && documentDialog == null) {
      var angleMenu = new Menu([new MenuItem("default", "Default perspective", () -> {
        if (perspectiveViewport != null) perspectiveViewport.resetView();
      }), new MenuItem("top", "Top view", () -> {
        if (perspectiveViewport != null) perspectiveViewport.setViewAngle(-Math.PI / 2, 1.48);
      }), new MenuItem("front", "Front view", () -> {
        if (perspectiveViewport != null) perspectiveViewport.setViewAngle(-Math.PI / 2, 0.0);
      }), new MenuItem("right", "Right view", () -> {
        if (perspectiveViewport != null) perspectiveViewport.setViewAngle(0.0, 0.0);
      })], viewAngleMenuX, viewAngleMenuY, () -> {
        viewAngleMenuVisible = false;
        invalidateView();
      });
      windowLayers.push(new StackChild("view-angle-menu", angleMenu, 0.0, 0.0, 25));
    }
    if (settingsPanel != null && documentDialog == null) {
      windowLayers.push(new StackChild("editor-settings-dialog",
        settingsDialog(settingsPanel),
        0.0,
        0.0,
        45,
        LayoutAxis.grow(),
        LayoutAxis.grow()));
    }
    if (paletteVisible && documentDialog == null) {
      var palette = new CommandPalette(commands, ui.commandContext, 0.0, 0.0, "", () -> {
        paletteVisible = false;
        invalidateView();
      }, _ -> {
        log("Command executed from palette");
        invalidateView();
      }, centered: true);
      windowLayers.push(new StackChild("command-palette",
        palette, 0.0, 0.0, 1000, LayoutAxis.grow(), LayoutAxis.grow()));
    }
    return new Stack(windowLayers);
  }

  /** A menu item that runs a registered command, with its enablement, check mark and current shortcut. */
  function commandItem(id:String, ?label:String, separatorBefore:Bool = false):MenuItem {
    var command = commands.get(id);
    if (command == null) throw 'Unknown menu command "$id"';
    var shortcuts = commands.shortcutsFor(id);
    return new MenuItem(id, label ?? command.label, () -> commands.executeContext(id, ui.commandContext),
      command.isEnabled(ui.commandContext), shortcuts.length == 0 ? null : shortcuts[0].label(), separatorBefore,
      false, command.isChecked(ui.commandContext));
  }

  /** The sketch command scope (its tool letters, Escape, undo) is active exactly while a sketch is being edited. */
  var sketchScopeActive:Bool = false;
  /** Which sections of the sketch panel are folded away (by name), and a revision for reactive rebuilds. */
  var sketchFolded:Map<String, Bool> = new Map();
  var sketchPanelRevision:Int = 0;

  function syncSketchScope():Void {
    var sketching = scene.hasActiveSketchEdit();
    if (sketching == sketchScopeActive) return;
    sketchScopeActive = sketching;
    if (sketching) {
      commands.pushScope(app.editor.SketchCommands.SCOPE);
      // The sketch panel opens beside the inspector while sketching and goes away with it.
      workspace.open("sketch", "inspector");
      // The sketch is drawn in the 3D view, so bring it forward if another tab (the Start page) is showing.
      if (workspace.isOpen("perspective")) workspace.activate("perspective");
      workspace.activate("sketch");
      // Starting a sketch turns the view to face its plane; the Look at button does it again after orbiting.
      // In a part only a face sketch turns the view, and it keeps the zoom so the face stays in sight.
      final part = scene.part;
      if (part == null) perspectiveViewport?.lookAtSketch(true);
      else if (part.activeSketch?.onOutput == true && !part.editingOnlyDimension) perspectiveViewport?.lookAtSketch();
    } else {
      commands.popScope(app.editor.SketchCommands.SCOPE);
      if (workspace.isOpen("sketch")) workspace.close("sketch");
    }
  }

  /** The scope of the Escape that leaves a plan tool, apart from the global one so that both can have the key. */
  static inline var PLAN_SCOPE = "plan";
  var planScopeActive:Bool = false;

  /** The plan's command scope is active exactly while a building is open. */
  function syncPlanScope():Void {
    final open = session.architecture != null;
    if (open == planScopeActive) return;
    planScopeActive = open;
    if (open) commands.pushScope(PLAN_SCOPE);
    else _ = commands.popScope(PLAN_SCOPE);
  }

  /** Whether a menu, dialog or the palette is open over the workspace. Escape is theirs then. */
  function overlayOpen():Bool return documents.blocked() || paletteVisible || settingsPanel != null || renameId != null
    || toolbarMenuVisible || contextMenuVisible || hierarchyAddVisible || hierarchyMenuVisible
    || visibilityPopupVisible || viewportOptionsVisible || viewAngleMenuVisible;

  /**
   * Whether Escape has a plan popover to close or a drawing tool to leave when the plan does not have the focus, as after
   * a click on a button that then disappears. A focused text field keeps the key, and so does a drag in the 3D view.
   */
  @:access(app.ArchKitPanel) function canLeavePlanTool():Bool {
    final building = session.architecture;
    if (building == null || overlayOpen() || perspectiveViewport?.dragging() == true) return false;
    if (ui.focus.focusedNode()?.semantics?.role == AccessibilityRole.TextField) return false;
    return building.displayMenuOpen || building.checksOpen
      || building.tool != "Select" && !ArchKitPanel.isDocumentView(building.tool);
  }

  /** What Escape does in the plan: closes its open popover, or else leaves the tool. */
  @:access(app.ArchKitPanel) function leavePlanTool():Void {
    final building = session.architecture;
    if (building == null) return;
    if (building.displayMenuOpen || building.checksOpen) building.closePopovers();
    else ArchKitPanel.leaveTool(building);
    invalidateView();
  }

  /** Convenience entry point for a NativeKit host's layout phase. */
  public function submit(frame:LayoutFrame):RenderNode {
    syncSketchScope();
    syncPlanScope();
    if (perspectiveViewport != null) perspectiveViewport.advanceCamera();
    updatePresentation(frame.deltaSeconds);
    var selectionKey = scene.treeSelectionKey();
    activeDomain()?.onSelectionChanged(session, selectionKey);
    if (selectionKey != lastRecordedSelection) {
      lastRecordedSelection = selectionKey;
      recordSemantic("selection", {id: selectionKey});
    }
    if (lastFailure != null && selectionKey != lastFailureSelection) lastFailure = null;
    var saveError = workspaceSaves.takeError();
    if (saveError != null) log("Workspace save failed: " + saveError);
    viewportWidth = frame.width;
    viewportHeight = frame.height;
    toolbarDensity = EditorToolbarLayout.forWidth(toolbarDensity, frame.width);
    updateReadOnlyRobots();
    refinementFrameSubmitted = true;
    return ui.submit(root, frame);
  }

  /** Advance the character preview, then CAD preview refinement after a rendered frame. */
  public function tick():Void {
    activeDomain()?.tick(session, perspectiveViewport, invalidateView);
    pollSimulationStop();
    pollSimulationBuild();
    projectVariants.tick();
    final part = scene.part;
    final draft = part?.featureDraft;
    if (part != null && draft != null && draft.pending) {
      if (draft.ready(haxeon.platform.app.PlatformClock.now())) {
        part.previewFeature();
        invalidateView();
      } else if (hostContext != null) hostContext.requestFrame();
    }
    var queued = startLoading;
    if (queued != null) {
      final entry = queued;
      var job = startJob;
      var progressChanged = updateProjectLoadingProgress(job);
      if (job != null) {
        // A project is building on its worker thread. Tick polls it every host iteration; draw only when the shown phase
        // or elapsed second changes (the spinner wakes the host for its own steps).
        if (!job.isFinished()) {
          if (progressChanged && hostContext != null) hostContext.requestFrame();
        } else {
          startJob = null;
          startLoading = null;
          clearProjectLoadingProgress();
          if (job.wasCancelled()) log("Cancelled opening " + queued.title);
          else try {
            job.control.phase("Installing the scene");
            final generated = job.take();
            installQueued(() -> ExampleCatalog.finish(this, entry, generated));
            job.control.phase("Rendering the first project frame");
            projectFrameControl = job.control;
          } catch (failure:Exception) {
            startFailure = "Could not open " + queued.title + ": " + '$failure';
            log(startFailure);
          }
          invalidateView();
        }
      } else if (startLoadDelay > 0) {
        startLoadDelay--;
        if (hostContext != null) hostContext.requestFrame();
      } else {
        try {
          final reviewed = startManifest;
          if (reviewed != null) reviewed.verify(reviewed.path);
          if (opensAtOnce(entry)) installQueued(() -> {
            startJob = ExampleCatalog.begin(this, entry);
          });
          else startJob = ExampleCatalog.begin(this, entry);
        } catch (failure:Exception) {
          startFailure = "Could not open " + queued.title + ": " + '$failure';
          log(startFailure);
        }
        // Quick examples opened inside begin(); only a project leaves a job to wait for.
        if (startJob == null) startLoading = null;
        invalidateView();
      }
    }
    var preview = kinematicPreview;
    if (preview != null) {
      var transport = previewTransport;
      if (transport != null) transport.advance();
      preview.present();
      invalidateView();
      if (preview.needsFrame() && hostContext != null) hostContext.requestFrame();
    }
    if (simulationStop == null && simulation.isActive() && simulation.isRunning()) {
      simulation.pump();
      if (hostContext != null) hostContext.requestFrame();
    }
    printerLink.poll(std.time.Clock.unixTime());
    var printerSummary = printerLink.summary();
    var printerConfirm = printerLink.confirmation;
    var printerPhase = printerLink.phase();
    var printerChanged = printerSummary != reportedPrinterSummary || printerConfirm != reportedPrinterConfirmation
      || printerPhase != reportedPrinterPhase;
    if (printerSummary != reportedPrinterSummary) reportedPrinterSummary = printerSummary;
    if (printerPhase != reportedPrinterPhase) {
      reportedPrinterPhase = printerPhase;
      if (printerLink.active() || printerLink.error != null) log(printerSummary);
    }
    if (printerConfirm != reportedPrinterConfirmation) reportedPrinterConfirmation = printerConfirm;
    if (printerChanged) {
      printerRevision++;
      invalidateView();
    }
    var activeMission = processkit.session.MissionSessionProvider.player(simulation);
    var missionFailure = activeMission == null ? null : activeMission.failure;
    if (missionFailure != reportedMissionFailure) {
      reportedMissionFailure = missionFailure;
      if (missionFailure != null) log("Mission failed: " + missionFailure);
    }
    var laserHost = LaserProfileSessionProvider.host(simulation);
    var laserFailure = laserHost == null ? null : laserHost.failure;
    if (laserFailure != reportedLaserFailure) {
      reportedLaserFailure = laserFailure;
      if (laserFailure != null) reportFailure("Laser profiler: " + laserFailure);
    }
    if (characterPreview != null) {
      characterPreview.advance(scene);
      if (hostContext != null) hostContext.requestFrame();
    }
    for (text in scene.takeLiveDisplayNotices()) log(text);
    if (scene.hasLiveDisplays()
      && scene.advanceLiveDisplays(new app.editor.LiveControls(MachineControlModel.axes(session),
      simulationStop == null ? app.editor.LiveControls.simulated(simulation) : null))
      && hostContext != null) hostContext.requestFrame();
    var jogs = scene.takeLiveJogs();
    if (jogs.length > 0) session.applyLiveJogs(jogs);
    if (!refinementFrameSubmitted) return;
    refinementFrameSubmitted = false;
    var before = scene.visualRevision;
    var needsFrame = scene.advanceCadMeshRefinement();
    if ((needsFrame || scene.visualRevision != before) && hostContext != null) hostContext.requestFrame();
  }

  /** Whether `ExampleCatalog.begin` installs the example itself, instead of returning a job that prepares it. */
  static function opensAtOnce(entry:ExampleEntry):Bool {
    #if wasm
    return false;
    #else
    return switch (entry.kind) {
      case Project(_): false;
      default: true;
    };
    #end
  }

  /**
   * Installs the queued document once it is ready. One that wants a tab of its own reuses an empty untitled tab, or
   * adds one that goes away again when installing fails.
   */
  function installQueued(install:Void->Void):Void {
    if (!startInOwnTab || isEmptyUntitledTab()) {
      install();
      return;
    }
    final previous = activeTabIndex;
    addTab();
    final added = openTabs[activeTabIndex].id;
    try install() catch (failure:Exception) {
      removeTab(added);
      if (activeTabIndex != previous) activateTab(previous);
      throw failure;
    }
  }

  /** True from launch until the project named on the command line has opened, failed, or been cancelled. */
  public function openingProject():Bool return startLoading != null || simulationBuild != null;

  /** Prepare without blocking transport input; install only a complete candidate on this thread. */
  public function prepareSimulation(?after:Void->Void):Void {
    machineControlPanel.commitGesture();
    closeGeometryPreview("the simulation is being built");
    if (simulationBuild != null || simulationStop != null) return;
    #if !wasm
    if (simulation.supportsBackgroundBuild(scene, session)) {
      resumeAfterSimulationBuild = simulation.isRunning();
      afterSimulationBuild = after;
      simulationBuild = new SimulationBuildJob(simulation, sensors, scene, session);
      invalidateView();
      return;
    }
    #end
    if (simulation.rebuild(sensors, scene, session)) {
      log("Shared simulation configuration applied");
      if (after != null) after();
    } else log("Simulation rebuild rejected: " + simulation.error);
  }

  public function cancelSimulationBuild():Void {
    if (simulationBuild != null) simulationBuild.control.cancel();
    invalidateView();
  }

  public function stopSimulation():Void {
    if (kinematicPreview != null) {
      closeGeometryPreview();
      leaveSimulationMode();
      invalidateView();
      return;
    }
    if (simulationStop != null || simulationBuild != null || !simulation.isActive()) return;
    simulationStop = new SimulationStopJob(simulation);

    invalidateView();
  }

  function pollSimulationStop():Void {
    var job = simulationStop;
    if (job == null) return;
    try {
      if (!job.poll()) {
        if (hostContext != null) hostContext.requestFrame();
        return;
      }
      simulationStop = null;
      log("Returned to design mode");
      leaveSimulationMode();
    } catch (error:Exception) {
      simulationStop = null;
      try simulation.recoverFailedStop() catch (recovery:Exception) log("Simulation stop recovery failed: "
        + '$recovery');
      reportFailure("Simulation stop failed: " + '$error');
    }

    invalidateView();
    var close = closeAfterSimulationStop;
    closeAfterSimulationStop = null;
    if (close != null) close();
  }

  function pollSimulationBuild():Void {
    var job = simulationBuild;
    if (job == null) return;
    if (!job.isFinished()) {
      if (hostContext != null) hostContext.requestFrame();
      return;
    }
    var after = afterSimulationBuild, resume = resumeAfterSimulationBuild;
    simulationBuild = null;
    afterSimulationBuild = null;
    var prepared:Null<ApplicationSimulation> = null;
    try {
      prepared = job.take();
      simulation.installPrepared(prepared, scene);
      prepared = null;
      lastFailure = null;
      log("Shared simulation configuration applied");
      if (after != null) after();
      else if (resume) simulation.start();
    } catch (error:Exception) {
      if (prepared != null) prepared.dispose();
      if (job.control.isCancelled()) log("Cancelled simulation preparation");
      else reportFailure("Simulation rebuild rejected: " + '$error');
    }

    invalidateView();
  }

  /**
   * Queues a project without changing workspace tabs. Shared editor chrome owns loading feedback;
   * the worker keeps the window responsive and tick() installs the result.
   */
  public function openProjectInBackground(path:String, ?variantId:String):Void
    queueDocument(ExampleCatalog.launchEntry(path, variantId), false);

  /** Queues a file the user opened. Its tab comes with the finished project, so Cancel leaves the tabs as they are. */
  function openAcceptedInBackground(path:String, manifest:Null<ProjectManifestSnapshot>):Void
    queueDocument(ExampleCatalog.launchEntry(path), true, manifest);

  function queueDocument(entry:ExampleEntry, inOwnTab:Bool, ?manifest:ProjectManifestSnapshot):Void {
    startFailure = null;
    projectOpenStartedAt = std.time.Clock.unixTime();
    projectFrameControl = null;
    clearProjectLoadingProgress();
    startLoading = entry;
    startInOwnTab = inOwnTab;
    startManifest = manifest;
    startLoadDelay = 3;
    invalidateView();
  }

  /** CPU render completion; this measures frame submission, not monitor scan-out. */
  public function projectFrameRendered():Void {
    var control = projectFrameControl;
    if (control == null) return;
    projectFrameControl = null;
    println("project-open-profile " + Json.print(DocumentCodec.toJsonValue({
      openToFirstFrameMilliseconds: (std.time.Clock.unixTime() - projectOpenStartedAt) * 1000.0,
      loading: control.profile()
    })));
  }

  /** Opens the Start page beside the 3D view. */
  public function showStartPage():Void {
    if (workspace.get("start") == null) return;
    workspace.open("start", "perspective");
    invalidateView();
  }

  /** Queues the bundled example `id`, as its Start page card does; false when there is no such example. */
  public function openExampleById(id:String):Bool {
    var entry = ExampleCatalog.find(id);
    if (entry == null) {
      log('Unknown example "$id"');
      return false;
    }
    requestExample(entry);
    return true;
  }

  /** Queues a bundled example. It gets its tab once it is ready, so cancelling or failing leaves the tabs as they are. */
  @:allow(app.editor.StartPanel) function requestExample(entry:ExampleEntry):Void {
    if (documents.blocked()) return;
    cancelActiveDrag();
    queueDocument(entry, true);
  }

  /** Stops a project build that is running for the Start page. */
  @:allow(app.editor.StartPanel) function cancelExampleLoad():Void {
    var job = startJob;
    if (job == null) {
      startLoading = null;
      clearProjectLoadingProgress();
      invalidateView();
      return;
    }
    job.control.phase("Cancelling");
    job.control.cancel();
    updateProjectLoadingProgress(job);
    invalidateView();
  }

  @:allow(app.editor.StartPanel) function projectLoadingStatus():Null<app.ProjectLoadingStatus> {
    var entry = startLoading;
    if (entry == null) return projectVariants.loadingStatus();
    return {
      title: "Opening " + entry.title,
      phase: startLoadingPhase,
      elapsedSeconds: startLoadingElapsedSeconds,
      cancelling: startLoadingCancelling
    };
  }

  function projectLoadingFailure():Null<String> return startFailure ?? projectVariants.snapshot().error;

  function updateProjectLoadingProgress(job:Null<ExampleLoadJob>):Bool {
    var phase = job == null ? "Starting" : job.control.currentPhase();
    var elapsed = (std.time.Clock.unixTime() - projectOpenStartedAt).toInt();
    var cancelling = job != null && job.control.isCancelled();
    if (startLoadingPhase == phase && startLoadingElapsedSeconds == elapsed
      && startLoadingCancelling == cancelling) return false;
    startLoadingPhase = phase;
    startLoadingElapsedSeconds = elapsed;
    startLoadingCancelling = cancelling;
    return true;
  }

  function clearProjectLoadingProgress():Void {
    startLoadingPhase = "Starting";
    startLoadingElapsedSeconds = 0;
    startLoadingCancelling = false;
  }

  function cancelProjectLoading():Void {
    if (startLoading != null) cancelExampleLoad();
    else projectVariants.requestCancel();
  }

  function dismissProjectLoadingFailure():Void {
    startFailure = null;
    projectVariants.dismissFailure();
    invalidateView();
  }

  /** Lists files that came with the one being opened, so that each is one click away on the Start page. */
  @:allow(app.MainWeb) function rememberAlso(paths:Array<String>):Void {
    if (paths.length == 0) return;
    for (i in 0...paths.length) preferences.addRecent(paths[paths.length - 1 - i]);
    log("Also loaded, see Recent files on the Start page: " + paths.join(", "));
  }

  function requestOpenPath(path:String):Void {
    startFailure = null;
    openPathInNewTab(path);
  }

  public function invalidateView():Void {
    if (hostContext != null) hostContext.requestFrame();
  }

  public function context():UiContext return ui;

  public function dispose():Void {
    closeGeometryPreview();
    if (settingsPanel != null) settingsPanel.dispose();
    if (simulationStop != null) {
      try simulationStop.close() catch (error:Exception) log("Simulation stop failed while closing: "
        + '$error');
      simulationStop = null;
    }
    if (simulationBuild != null) {
      simulationBuild.close();
      simulationBuild = null;
    }
    for (tab in openTabs) tab.projectVariants.cancel();
    if (projectUiExtension != null) projectUiExtension.dispose();
    if (sceneCollision != null) sceneCollision.dispose();
    sceneCollision = null;
    var saveError = workspaceSaves.close();
    if (saveError != null) log("Workspace save failed: " + saveError);
    simulation.dispose();
    world.close();
    if (files != null) files.dispose();
    if (perspectiveViewport != null) perspectiveViewport.dispose();
    inspectionCamera.dispose();
    if (characterPreview != null) characterPreview.dispose();
    for (tab in openTabs) tab.session.dispose();
    ui.dispose();
  }

  public function liveState():String return Json.print(JsonValue.Object(JsonObject.of([
    new JsonField("tabs", JsonValue.List([for (tab in openTabs) JsonValue.Text(tab.session.liveState())])),
    new JsonField("active", JsonValue.Integer(std.Int64.ofInt(activeTabIndex))),
    new JsonField("selected", scene.selectedId == null ? JsonValue.Null : JsonValue.Text(scene.selectedId)),
    new JsonField("workspace", JsonValue.Text(workspace.snapshotJson()))
  ])));

  public function restoreLiveState(source:String):Void {
    var state = JsonText.parse(source, "the live editor state").asObject();
    if (state == null) throw "Live editor state must be a JSON object";
    final tabs = state.array("tabs")
      ?? [JsonValue.Text(state.string("document") ?? throw new Exception("Missing live document"))];
    final active = state.int("active") ?? 0;
    if (active < 0 || active >= tabs.length || openTabs.length != 1) throw "Invalid live editor tabs";
    var selected = state.string("selected");
    var layout = state.string("workspace");
    // Stage inactive documents before replacing the initial session.
    final others:Array<ProjectDocumentSession> = [];
    try {
      for (i in 1...tabs.length) {
        final next = new ProjectDocumentSession(null, false);
        others.push(next);
        next.beforeReplace = simulation.clear;
        next.restoreLiveState(tabs[i].asText() ?? throw new Exception("Invalid live tab"));
      }
      session.restoreLiveState(tabs[0].asText() ?? throw new Exception("Invalid live tab"));
    } catch (failure:Exception) {
      for (other in others) other.dispose();
      throw failure;
    }
    for (other in others) openTabs.push(makeTab(other));
    activateTab(active);
    if (selected != null) scene.select(selected);
    if (layout != null) workspace.restoreJson(layout);
    if (hostContext != null) hostContext.requestFrame();
  }

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public function enableCharacterPreview(path:String,
      ?clipName:String,
      ?propPath:String,
      display:humankit.HumanDisplay = humankit.HumanDisplay.Mesh,
      ?route:Array<Array<Float>>,
      ?reachTarget:Array<Float>,
      ?reachClip:String):Void {
    releaseCharacterPreview();
    var preview = new CharacterPreview(path, clipName, propPath, display, route, reachTarget, reachClip);
    characterPreview = preview;
    // A humanoid preview walks through the shared simulation as a person.
    simulation.addParticipant(preview);
    if (hostContext != null) hostContext.requestFrame();
  }

  /** The saved worker documents: the rack-to-table demo, and the gallery of every case the worker is built for. */
  public static inline var WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  public static inline var WORKER_GALLERY = "app/examples/worker-gallery.materia";

  /** Opens a saved worker example (the rack-to-table demo unless told otherwise) and steps or starts its simulation. */
  public function enableWorkerDemo(advanceTicks:Int = 0,
      realtime:Bool = false, document:String = WORKER_RACK_TO_TABLE):Void {
    if (advanceTicks < 0) throw "Worker demo ticks must be non-negative";
    var path = app.RepositoryFiles.resolve(document);
    session.openExample(path);
    documentChanged();
    for (record in scene.records()) if (record.type == "human-worker") {
      scene.select(record.id);
      break;
    }
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    if (!simulation.rebuild(sensors, scene, session)) throw 'Worker demo simulation failed: ${simulation.error}';
    for (_ in 0...advanceTicks) simulation.step();
    if (realtime) simulation.start();
  }

  public function hasCharacterPreview():Bool return characterPreview != null;

  function releaseCharacterPreview():Void {
    var preview = characterPreview;
    if (preview == null) return;
    simulation.removeParticipant(preview);
    preview.dispose();
    characterPreview = null;
  }

  public function enableComponentLab(?storyId:String):Void {
    componentLab = new ComponentLab(storyId);
    invalidateView();
  }

  /** Machine-readable application state paired with diagnostic frame captures. */
  public function diagnosticState():JsonValue {
    var lab = componentLab;
    if (lab != null)
      return JsonValue.Object(JsonObject.of([
        new JsonField("mode", JsonValue.Text("component-lab")),
        new JsonField("lab", lab.diagnosticState())
      ]));
    // The editor's state is gathered as plain records from its parts; it becomes one JSON value here.
    return editorState();
  }

  function editorState():JsonValue return DocumentCodec.toJsonValue({
    lastSemanticAction: lastSemanticAction, selectedNode: scene.selectedId, scene: scene.diagnosticState(), document: {
      path: session.path,
      label: session.label(),
      dirty: session.isDirty(),
      confirmation: documents.needsConfirmation(),
      choosing: documents.choosing,
      error: documents.error
    }, selection: ui.commandContext.selection.copy(),
    gridVisible: gridVisible, gridSnapEnabled: gridSnapEnabled, gridSpacing: gridSpacing,
    paletteVisible: paletteVisible, settingsVisible: settingsPanel != null, contextMenuVisible: contextMenuVisible,
    perspective: perspectiveViewport == null ? null : perspectiveViewport.diagnosticState(),
    robot: robotDiagnosticState(), panels: workspace.panelIds(),
    workspace: JsonText.parse(workspace.snapshotJson(), "the workspace snapshot"), recentLog: logLines.slice(Math.max(0,
      logLines.length - 8).toInt())
  });

  public function resetWorkspace():Void {
    modeSnapshots.remove(mode.id);
    workspace.reset();
    log("Workspace reset");
    invalidateView();
  }

  function robotDiagnosticState():JsonValue {
    var currentWorld = world;
    if (currentWorld == null) return JsonValue.Null;
    var snapshot = currentWorld.snapshot();
    var robots:Array<JsonValue> = [];
    for (id in snapshot.robotIds()) {
      var instance = currentWorld.robot(id);
      var state = snapshot.robot(id);
      var fault = instance == null ? null : instance.fault();
      robots.push(DocumentCodec.toJsonValue({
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
    return DocumentCodec.toJsonValue({
      status: '${currentWorld.status()}',
      sequence: snapshot.sequence,
      topologyRevision: snapshot.topologyRevision,
      timestampNs: '${snapshot.sourceTimestampNs}',
      robots: robots
    });
  }

  /** Two tiers: file and document actions above, mode and simulation controls below. */
  function topBar(context:haxeon.ui.core.BuildContext):View {
    var compact = toolbarDensity != Full;
    var stack = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(TOOLBAR_HEIGHT),
      direction = LayoutDirection.TopToBottom
    };
    // The dock workspace is painted after the toolbar; without this its panels would cover the tooltips
    // that hang below the transport buttons.
    stack.zIndex = 20;
    var divider = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0),
      appearance.theme.tokens.border);
    return new Column([
      new Keyed("file", fileBar(context, compact)),
      new Keyed("divider", divider),
      new Keyed("context", contextBar(context, compact))
    ],
      stack);
  }

  function toolbarRowStyle(height:Float, background:Color):LayoutStyle {
    var style = fillStyle();
    style.height = LayoutAxis.fixed(height);
    style.direction = LayoutDirection.LeftToRight;
    style.childAlignY = LayoutAlignmentY.Center;
    style.childGap = 6.0;
    style.padding = new Insets(10.0, 3.0, 10.0, 3.0);
    style.background = background;
    return style;
  }

  function fileBar(context:haxeon.ui.core.BuildContext, compact:Bool):View {
    var minimal = toolbarDensity == Minimal;
    var titleStyle = new LayoutStyle();
    titleStyle.width = LayoutAxis.fixed(compact ? 72.0 : 84.0);
    var items:Array<Keyed> = [
      new Keyed("brand",
        new Text("MATERIA", titleStyle, appearance.theme.tokens.textPrimary,
        TextStyleOverride.text(Length.px(13.0), Length.px(0.5)))),
      new Keyed("new", toolbarTool("editor.new", "New", IconName.NewFile, compact)),
      new Keyed("open", toolbarTool("editor.open", "Open", IconName.FolderOpen, compact)),
      new Keyed("save", toolbarTool("editor.save", "Save", IconName.Save, compact, session.isDirty()))
    ];
    if (!minimal) {
      items.push(new Keyed("undo", historyTool("editor.undo", "Undo", IconName.Undo, compact)));
      items.push(new Keyed("redo", historyTool("editor.redo", "Redo", IconName.Redo, compact)));
    }
    var _ = tabRevision;
    items.push(new Keyed("doc-tabs", app.editor.DocumentTabBar.build(openTabs, activeTabIndex,
      appearance.theme.tokens, requestTab, closeTab, openNewTab, "New tab" + shortcutHint("editor.new-tab"))));
    var more = new Button(compact ? "" : "More", null, () -> {
      toolbarMenuVisible = !toolbarMenuVisible;
      invalidateView();
    }, null, ButtonVariant.Secondary, toolbarMenuVisible, [EditorStyles.ToolbarButton], IconName.ChevronDown, null,
      null, null, null, null, null, "More editor actions");
    items.push(new Keyed("more", compact
      ? new Tooltip(more, new Text("More editor actions"), 0.0, 36.0) : more));
    return new Row(items, toolbarRowStyle(FILE_BAR_HEIGHT, appearance.toolbar));
  }

  // The mode strip is tinted while a simulation is active, so the non-editing state is obvious.
  function contextBar(context:haxeon.ui.core.BuildContext, compact:Bool):View {
    var loading = projectLoadingStatus(), failure = projectLoadingFailure();
    if (loading != null || failure != null) {
      var items:Array<Keyed> = [];
      var text:String;
      if (loading != null) {
        items.push(new Keyed("spinner",
          new haxeon.ui.widgets.controls.Spinner(loading.title)));
        text = (viewportWidth >= 700 ? shortenLabel(loading.title,
          viewportWidth >= 1000 ? 30 : 20) + " · " : "") + shortenLabel(loading.phase,
          viewportWidth >= 1000 ? 40 : viewportWidth >= 700 ? 24 : 20) + " · " + loading.elapsedSeconds + " s";
      } else if (failure != null) text = shortenLabel(failure,
        Math.max(16, Math.min(100, (viewportWidth - 250) / 7)).toInt());
      else text = "";
      items.push(new Keyed("status",
        new Text(text,
        null,
        loading == null ? appearance.theme.tokens.danger : appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
      items.push(new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1))));
      if (loading == null && failure != null) {
        // The row has room for only the start of a long failure.
        final full = failure;
        items.push(new Keyed("details", new Button("Details", null, () -> showLoadFailureInConsole(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Show failure details")));
        items.push(new Keyed("copy", new Button("Copy", null, () -> ui.clipboard.writeText(full), null,
          ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton], accessibilityLabel: "Copy failure message")));
      }
      // A failure dismisses with a close icon; a load in progress keeps its Cancel label. Both are flat, like the bar's.
      var action = loading == null ? new Button("", null, dismissProjectLoadingFailure, true, ButtonVariant.Secondary,
        null, [EditorStyles.ToolbarButton], IconName.Close, null, null, null, null, null, null, "Dismiss")
        : new Button(loading.cancelling ? "Cancelling…" : "Cancel", null, cancelProjectLoading, !loading.cancelling,
        ButtonVariant.Secondary, null, [EditorStyles.ToolbarButton]);
      items.push(new Keyed("action", action));
      if (loading != null) return new Row(items, toolbarRowStyle(CONTEXT_BAR_HEIGHT, appearance.toolbar));
      // A failure is an alert, not a toolbar: tinted with the danger colour, with a bar of it along its leading edge.
      var danger = appearance.theme.tokens.danger;
      var accentStyle = new LayoutStyle {width = LayoutAxis.fixed(3.0), height = LayoutAxis.grow(),
        background = danger};
      items.unshift(new Keyed("accent", new Row([], accentStyle)));
      var alertStyle = toolbarRowStyle(CONTEXT_BAR_HEIGHT, Color.rgba(danger.red, danger.green, danger.blue, 0.10));
      alertStyle.padding = new Insets(0.0, 0.0, 10.0, 0.0);
      return new Row(items, alertStyle);
    }
    var items:Array<Keyed> = [
      new Keyed("modes", modeSwitcher(compact)),
      new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
      new Keyed("transport", transportGroup(context, compact)),
      new Keyed("space-end", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0)))
    ];
    return new Row(items,
      toolbarRowStyle(CONTEXT_BAR_HEIGHT, simulation.isActive() ? appearance.toolbarSimulating : appearance.toolbar));
  }

  /**
   * Segmented mode buttons; the active mode reads as selected through its command's checked state. A building cannot be
   * simulated, so it has only Design, which also leads back from Simulate.
   */
  function modeSwitcher(compact:Bool):View {
    var style = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 2.0
    };
    var buttons:Array<Keyed> = [];
    final building = session.architecture != null;
    for (candidate in EditorMode.all()) if (!building || candidate == EditorMode.Design)
      buttons.push(new Keyed(candidate.id,
      toolbarTool("editor.mode." + candidate.id,
      candidate.label,
      candidate.icon,
      compact)));
    return new Row(buttons, style);
  }

  /**
   * Play/Pause, Step, Reset, and return-to-design controls for the shared simulation. A building has none, but still
   * shows a simulation that is being built or stopped.
   */
  function transportGroup(context:haxeon.ui.core.BuildContext, compact:Bool):View {
    var style = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 4.0
    };
    if (simulationStop != null) return new Row([
      new Keyed("spinner",
        new haxeon.ui.widgets.controls.Spinner("Stopping simulation")),
      new Keyed("status",
        new Text("Stopping simulation…", null, appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0))))
    ],
      style);
    var pending = simulationBuild;
    if (pending != null) {
      var cancel = new Button("Cancel", null, cancelSimulationBuild, null, ButtonVariant.Secondary);
      return new Row([
        new Keyed("spinner",
          new haxeon.ui.widgets.controls.Spinner("Preparing simulation")),
        new Keyed("status",
          new Text(pending.control.currentPhase(),
          null,
          appearance.theme.tokens.textSecondary,
          TextStyleOverride.text(Length.px(12.0)))),
        new Keyed("cancel", cancel)
      ],
        style);
    }
    if (session.architecture != null) return new Row([], style);
    var running = simulation.isRunning() || geometryPlaying();
    // Labels appear when the bar has room; every button always explains itself on hover.
    var items:Array<Keyed> = [new Keyed("play-pause",
      playPauseButton(context, running, compact))];
    items.push(new Keyed("preview",
      transportButton("sim.preview",
      "Preview",
      IconName.Play,
      previewExplanation(),
      false,
      compact)));
    items.push(new Keyed("step",
      transportButton("sim.step",
      "Step",
      IconName.StepForward,
      "Step" + shortcutHint("sim.step") + ": advance the simulation by one step",
      false,
      compact)));
    items.push(new Keyed("reset",
      transportButton("sim.reset",
      "Reset",
      IconName.Reset,
      "Reset" + shortcutHint("sim.reset") + ": return to the starting state and stay in Simulate",
      false,
      compact)));
    items.push(new Keyed("stop",
      transportButton("sim.stop",
      "Stop",
      IconName.Stop,
      "Stop" + shortcutHint("sim.stop") + ": discard the simulation and return to editing",
      false,
      compact)));
    if (!compact) items.push(new Keyed("state", simulationStateChip(context)));
    return new Row(items, style);
  }

  /** Runs `sim.toggle`, the command its shortcut runs, but is named and filled for what pressing it does now. */
  function playPauseButton(context:haxeon.ui.core.BuildContext, running:Bool, compact:Bool):View {
    var label = running ? "Pause" : "Play";
    var action = new Button(compact ? "" : label, null, () -> _ = commands.execute("sim.toggle"),
      (context.commandFlags(commands, "sim.toggle") & 1) != 0,
      running ? ButtonVariant.Secondary : ButtonVariant.Primary, null,
      [running ? EditorStyles.ToolbarButton : EditorStyles.ToolbarPrimary], running ? IconName.Pause : IconName.Play,
      accessibilityLabel: compact ? "Simulation: " + label : null);
    var effect = kinematicPreview != null
      ? (running ? ": freeze the geometry preview" : ": resume the geometry preview")
      : running ? ": freeze time, keeping the simulation" : ": run the simulation";
    return new Tooltip(action, new Text(label + shortcutHint("sim.toggle") + effect), 0.0, 36.0);
  }

  /** What Preview does at the current level, or why the open project cannot use it. */
  function previewExplanation():String {
    var level = previewFidelity, label = nativekit.sim.SimulationCheck.label(level);
    var blocked = simulation.previewBlock(level, session);
    if (blocked != null) return label + " preview is unavailable: " + blocked;
    return "Preview at " + label + " fidelity" + (level == nativekit.sim.SimulationFidelity.Kinematic
      ? ", geometry only" : "") + "; the level is chosen in Sensors";
  }

  /** Stands in for the machine controls during a geometry preview: they edit the design, not the pose on show. */
  function machinePreviewLock(context:haxeon.ui.core.BuildContext):View {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8.0,
      padding = new Insets(12.0, 12.0, 12.0, 12.0)
    };
    return new Column([
      new Keyed("heading", sectionHeading("MACHINE CONTROL")),
      new Keyed("reason", new Text("Axis controls are locked during a geometry preview.")),
      new Keyed("lock", HierarchyPanel.simulationLockHint(this, context))
    ], style);
  }

  /** " (F5)" for the first key that runs a command now, following the user's bindings; empty when it has none. */
  function shortcutHint(commandId:String):String {
    var shortcuts = commands.shortcutsFor(commandId);
    return shortcuts.length == 0 ? "" : " (" + shortcuts[0].label() + ")";
  }

  /** A toolbar button that names itself and its shortcut on hover while it has no room for its label. */
  function toolbarTool(commandId:String, label:String, icon:IconName, compact:Bool, primary:Bool = false):View {
    var action = toolbarAction(commandId, label, icon, compact, primary);
    return compact ? new Tooltip(action, new Text(label + shortcutHint(commandId)), 0.0, 36.0) : action;
  }

  /** Undo or Redo, which explains itself while an open feature draft turns it off. */
  function historyTool(commandId:String, label:String, icon:IconName, compact:Bool):View {
    final blocked = app.editor.EditorDocumentCommands.historyBlock(this);
    if (blocked == null) return toolbarTool(commandId, label, icon, compact);
    return new Tooltip(toolbarAction(commandId, label, icon, compact), new Text(label + ": " + blocked), 0.0, 36.0);
  }

  /** A transport button that shows its label when there is room and always has a hover explanation. */
  function transportButton(commandId:String,
      label:String,
      icon:IconName,
      explanation:String,
      primary:Bool,
      compact:Bool):View {
    var action = toolbarAction(commandId, label, icon, compact, primary);
    return new Tooltip(action, new Text(explanation), 0.0, 36.0);
  }

  /** Current simulation state as a chip that cannot be mistaken for a button label. */
  function simulationStateChip(context:haxeon.ui.core.BuildContext):View {
    var tokens = appearance.theme.tokens;
    var active = simulation.isActive();
    var mission = processkit.session.MissionSessionProvider.player(simulation);
    var missionFailed = mission != null && mission.failure != null;
    var text = simulationStateLabel();
    var dotColor = missionFailed
      ? tokens.danger : simulation.isRunning() ? tokens.success : active ? tokens.warning : tokens.textSecondary;
    var chip = new LayoutStyle {
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 6.0,
      padding = new Insets(10.0, 4.0, 10.0, 4.0),
      background = tokens.surface,
      radius = CornerRadii.all(11.0)
    };
    // Drawn rather than typed: the bullet glyph is not in the UI font and shows as a missing-glyph box.
    var dot = new StyledBox(LayoutAxis.fixed(8.0), LayoutAxis.fixed(8.0), dotColor, 4.0);
    return new Row([
      new Keyed("dot", dot),
      new Keyed("text", new Text(text, null, tokens.textPrimary, TextStyleOverride.text(Length.px(12.0))))
    ],
      chip);
  }

  function simulationStateLabel():String {
    if (kinematicPreview != null) return "Kinematic · geometry only";
    var mission = processkit.session.MissionSessionProvider.player(simulation);
    var text = mission != null && (mission.failure != null || simulation.isRunning())
      ? mission.statusLabel() : simulation.isRunning() ? "Running" : simulation.isActive() ? "Paused" : "Design";
    if (simulation.isActive()) text += " · " + simulation.fidelityLabel();
    return simulation.isActive() && simulation.pending(sensors, scene) ? text + " · rebuild pending" : text;
  }

  function statusBar(context:haxeon.ui.core.BuildContext):View {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(STATUS_HEIGHT),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 12.0,
      padding = new Insets(10.0, 3.0, 10.0, 3.0),
      background = appearance.toolbar
    };

    var left = statusSelectionLabel();
    var right = statusRuntimeLabel();
    var wide = viewportWidth >= 900.0;
    var failed = lastFailure != null && left == lastFailure;
    var copying = !failed && std.time.Clock.unixTime() - statusCopiedAt < STATUS_COPIED_SECONDS;
    if (copying) invalidateView();
    var message = copying ? "Copied to clipboard" : left;
    var selectionText = new haxeon.ui.widgets.text.MiddleEllipsisText(message, false,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
      TextStyleOverride.foreground(simulation.error == null && !failed
      ? appearance.theme.tokens.textSecondary : appearance.theme.tokens.danger)));
    var copyable = statusSelectionCopyText() != null;
    var selectionView:View = selectionText;
    if (copyable || failed) {
      // Clicking the selection text copies what it names: the object's reference, and the picked face when there is one.
      // Clicking a failure opens the Console at it.
      var buttonStyle = new LayoutStyle {
        width = LayoutAxis.grow(),
        height = LayoutAxis.fixed(STATUS_HEIGHT - 6.0),
        padding = new Insets(6.0, 0.0, 6.0, 0.0)
      };
      var copy = new Button("", buttonStyle, () -> {
        if (failed) {
          showFailureInConsole();
          return;
        }
        var text = statusSelectionCopyText();
        if (text == null) return;
        ui.clipboard.writeText(text);
        statusCopiedAt = std.time.Clock.unixTime();
        invalidateView();
      }, null, ButtonVariant.Navigation, null, null, null, null, null, null, selectionText, null, null,
        (failed ? "Show in Console: " : "Copy reference to the selection: ") + left);
      selectionView = copy;
    }
    var selectionTip = new Tooltip(selectionView, new Text(message),
      placement: haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement.Above, fillAnchor: true,
      onlyWhenTruncated: true);
    var items:Array<Keyed> = [new Keyed("selection", selectionTip)];
    var mates = session.assemblyMateStatus();
    if (mates != null) {
      var trouble = mates.startsWith("Mates conflict") || session.assemblyMateProblem != null;
      items.push(new Keyed("mates",
        new Text(shortenLabel(mates, wide ? 72 : 32),
        null,
        trouble ? appearance.theme.tokens.danger : appearance.theme.tokens.textSecondary,
        TextStyleOverride.text(Length.px(12.0)))));
    }
    if (wide) items.push(new Keyed("grid",
      new Text(statusGridLabel(),
      null,
      appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(12.0)))));
    items.push(new Keyed("runtime",
      new Text(right, null, appearance.theme.tokens.textSecondary, TextStyleOverride.text(Length.px(12.0)))));
    return new Row(items, style);
  }

  /** What clicking the status selection text copies, or null when it names no object (nothing selected, loading, an error). */
  function statusSelectionCopyText():Null<String> {
    if (projectLoadingStatus() != null || projectLoadingFailure() != null || lastFailure != null
      || simulation.error != null) return null;
    if (scene.object(scene.selectedId) == null) return null;
    var key = treeModel.selectionKey();
    if (key == null) return null;
    var reference = app.editor.SceneTreeReference.capture(treeModel, key, session.projectReference ?? session.path,
      session.projectVariant);
    return app.editor.SelectionReference.copyText(reference.text(), scene.pickedFace);
  }

  function statusSelectionLabel():String {
    var loading = projectLoadingStatus();
    if (loading != null) return loading.title + " · " + loading.phase;
    if (projectLoadingFailure() != null) return "Project could not be opened";
    if (lastFailure != null) return lastFailure;
    var selected = scene.object(scene.selectedId);
    var left = simulation.error
      != null ? "Simulation error: " + simulation.error : selected == null
      ? (activeDomain()?.statusSummary(session) ?? "Ready")
      : app.editor.SelectionReference.statusText(selected.label + " selected", scene.pickedFace);
    var mission = processkit.session.MissionSessionProvider.player(simulation);
    if (mission != null
      && simulation.isActive() && (simulation.isRunning() || mission.failure != null)) left = mission.statusLabel(true);
    var staleCount = session.staleEdits().length;
    if (staleCount > 0) left = staleCount + " stale project edit" + (staleCount == 1 ? "" : "s");
    return left;
  }

  /** The grid and snapping that drawing uses: the 2D plan's for a building, otherwise the 3D view's. */
  function statusGridLabel():String {
    final building = session.architecture;
    if (building != null) return "Plan grid " + (building.camera.grid ? "On" : "Off") + " · Snap "
      + (building.camera.snap ? "On" : "Off");
    return "Grid " + gridSpacingLabel() + " m · Snap " + (gridSnapEnabled ? "On" : "Off");
  }

  /** The simulation and robot state, or only the document's kind for a building, which has neither. */
  function statusRuntimeLabel():String {
    var preview = kinematicPreview;
    if (preview != null) return "Kinematic · " + preview.cursor.status();
    final layers = session.variant;
    // The status bar has one line, so a long stack is shortened there. The project browser and the tab's tooltip list it whole.
    final stack = layers == null ? "" : shortenLabel(layers.summary(), viewportWidth >= 900.0 ? 72 : 28);
    if (session.architecture != null) return stack == "" ? "Building" : "Building · " + stack;
    if (stack != "") return "Variant · " + stack;
    var mode = simulation.isRunning() ? "Running" : simulation.isActive() ? "Paused" : "Design";
    if (simulation.isActive() && simulation.pending(sensors, scene)) mode += " · Rebuild pending";
    var worldLabel = switch (world.status()) {
      case RobotStatus.Disconnected:
        "World Offline";
      case RobotStatus.Connecting:
        "World Connecting";
      case RobotStatus.Ready:
        "World Ready";
      case RobotStatus.Fault:
        "World Fault";
    };
    return mode + " · " + simulation.fidelityLabel()
      + (viewportWidth >= 700.0 ? " · " + simulation.userBackendName() : "") + " · " + worldLabel;
  }

  function toolbarAction(commandId:String, label:String, icon:IconName, compact:Bool,
      primary:Bool = false):CommandButton {
    // The toolbars' actions are flat, so a primary action (Play, or Save with unsaved changes) is filled among them.
    var action = new CommandButton(commandId, commands, variant: primary
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: compact ? "" : label, leadingIcon: icon,
      classes: [primary ? EditorStyles.ToolbarPrimary : EditorStyles.ToolbarButton]);
    return action;
  }

  static function shortenLabel(value:String, maximum:Int):String return value.length <= maximum
    ? value : value.substr(0,
    maximum - 3) + "...";

  static function createWorkspaceModel():DockWorkspaceModel {
    var result = new DockWorkspaceModel();
    result.register(new DockPanelDescriptor("start", "Start", true, true, IconName.Grid));
    result.register(new DockPanelDescriptor("design-documents", "Documents", true, true, IconName.Hierarchy));
    result.register(new DockPanelDescriptor("hierarchy", "Hierarchy", false, true, IconName.Hierarchy));
    result.register(new DockPanelDescriptor("extrusions", "Extrusions", true, true, IconName.Cube));
    result.register(new DockPanelDescriptor("bim", "BIM", false, true, IconName.Building));
    result.register(new DockPanelDescriptor("perspective", "3D", false, true, IconName.Cube));
    result.register(new DockPanelDescriptor("inspection-camera", "Inspection camera", true, true, IconName.Inspect));
    result.register(new DockPanelDescriptor("machine-control", "Machine", true, true, IconName.Settings));
    result.register(new DockPanelDescriptor("inspector", "Inspector", false, true, IconName.Sliders));
    result.register(new DockPanelDescriptor("cutting-plan", "Cutting Plan", true, true, IconName.Grid));
    result.register(new DockPanelDescriptor("sketch", "Sketch", true, true, IconName.Grid));
    result.register(new DockPanelDescriptor("sensors", "Sensors", false, true, IconName.Radar));
    result.register(new DockPanelDescriptor("console", "Console", true, true, IconName.Terminal));
    result.register(new DockPanelDescriptor("telemetry", "Telemetry", true, true, IconName.Activity));
    result.register(new DockPanelDescriptor("project", "Project", true, true, IconName.Activity));
    result.register(new DockPanelDescriptor("mission", "Mission", true, true, IconName.Activity));
    result.register(new DockPanelDescriptor("cnc", "CNC", true, true, IconName.Terminal));
    result.setDefaultLayout(EditorWorkspaceLayout.defaultLayout());
    return result;
  }

  function buildWorkspacePanelContents():Array<DockPanelContent> {
    return [DockPanelContent.observing("design-documents", context -> {
      final project = session.designProject;
      if (project == null) return new Text("No document project open");
      final current:DesignProject = project;
      return app.editor.ProjectBrowserPanel.documents(current, session.path,
        link -> openProjectLink(current, link),
        link -> projectLinkEditor.build(current, link, files, change -> editProject(current, link, change)),
        context.theme.tokens, openTabs, simulation.isActive());
    }), DockPanelContent.observing("start",
      context -> StartPanel.build(this, context),
      (context, width) -> StartPanel.build(this, context, width)), DockPanelContent.observing("hierarchy",
      context -> HierarchyPanel.build(this, context)), DockPanelContent.observing("extrusions",
      context -> app.editor.ExtrusionLibraryPanel.build(this, context)), DockPanelContent.observingWithWidth("bim",
      (context, width) -> {
      final sections = activeDomain()?.projectSections(session, showDrawingPanel);
      if (sections != null) return app.editor.ProjectBrowserPanel.build(session.label(), sections,
        context.theme.tokens);
      if (activeDomain() != null
        || scene.part != null) return new Text("BIM editing is available in scene documents.");
      var editor = bimEditor;
      return editor.atWidth(width);
    }), DockPanelContent.observingWithWidth("perspective", perspectivePanel),
      DockPanelContent.observing("inspection-camera",
      context -> {
      return inspectionCamera.build(this);
    }), DockPanelContent.observing("machine-control",
      context -> kinematicPreview != null ? machinePreviewLock(context) : machineControlPanel.build(this, context)),
      DockPanelContent.observing("inspector", context -> InspectorPanel.build(this, context)),
      DockPanelContent.observing("cutting-plan", _ -> app.editor.SheetWorkflowPanel.panel(this)),
      DockPanelContent.observing("sketch", context -> app.editor.SketchPanel.build(this, context)),
      DockPanelContent.observing("sensors", context -> scene.part == null ? SensorPanel.build(this, context)
      : new Text("Sensor editing is available in scene documents.")),
      DockPanelContent.observing("console", context -> consolePanel(context)),
      DockPanelContent.observing("telemetry",
      _ -> telemetry.build(currentFramePresentation,
      appearance.theme.tokens.surface,
      appearance.theme.tokens.textSecondary,
      simulation)), DockPanelContent.observing("project",
      context -> app.editor.ProjectVariantView.build(projectVariants, appearance.theme.tokens,
      kinematicPreview != null, stopForVariants)),
      DockPanelContent.observing("mission",
      _ -> missionPanel.build(missionController, appearance.theme.tokens, () -> {
        workspace.open("cnc", "inspector");
        workspace.activate("cnc");
        invalidateView();
      })), DockPanelContent.observing("cnc", context -> {
      var _ = printerRevision;
      var hasPrinter = printerLink.active() || printerLink.error != null || printerLink.errorMessage() != null;
      return cncPanel.build(simulation,
        appearance.theme.tokens,
        hasPrinter ? printerLink.summary() : null,
        hasPrinter ? printerLink : null,
        () -> {
          printerRevision++;
          invalidateView();
        });
    })];
  }


  function stopForVariants():Void _ = commands.execute("sim.stop");

  function updateReadOnlyRobots():Void {
    var simulatedIds = simulation.simulatedRobotIds();
    sensors.setReadOnlyRobots([for (id in world.robotIds()) if (simulatedIds.indexOf(id) < 0) id]);
  }


  function sceneAction(commandId:String, label:String, icon:Null<IconName>, ?classes:Array<StyleClass>):CommandButton {
    var action = new CommandButton(commandId, commands, variant: commandId == "scene.apply-sketch"
      ? ButtonVariant.Primary : ButtonVariant.Secondary, displayLabel: label, leadingIcon: icon, classes:);
    return action;
  }

  function startRename(id:String):Void {
    var item = scene.object(id);
    if (item == null || !canEditObjects()) return;
    renameId = id;
    renameValue = item.label;
    hierarchyMenuVisible = false;
    invalidateView();
  }

  function finishRename():Void {
    var id = renameId;
    if (id == null) return;
    try {
      scene.setName(id, renameValue);
      renameId = null;
      lastFailure = null;
      invalidateView();
    } catch (error:Exception) reportFailure("Rename failed: " + '$error');
  }

  static function savedThemeFor(preferences:AppPreferences):Theme return preferences.store
    .getString(AppSettings.COLOR_SCHEME)
    == "dark" ? Theme.dark() : Theme.light();

  function savedTheme():Theme return savedThemeFor(preferences);

  function applyTheme(theme:Theme):Void {
    appearance = new EditorAppearance(theme);
    ui.setTheme(appearance.theme);

    invalidateView();
    if (hostContext != null) hostContext.requestFrame();
  }

  /** Copies the saved grid and lighting settings into the fields the viewport and toolbar read. */
  function readViewSettings():Void {
    var store = preferences.store;
    gridVisible = store.getBool(AppSettings.GRID_VISIBLE);
    cosmeticThreadsVisible = store.getBool(AppSettings.COSMETIC_THREADS);
    simulationOverlaysVisible = store.getBool(AppSettings.SIMULATION_OVERLAYS);
    collisionsVisible = store.getBool(AppSettings.COLLISIONS_VISIBLE);
    collisionNearMillimetres = store.getFloat(AppSettings.COLLISION_NEAR);
    gridSnapEnabled = store.getBool(AppSettings.GRID_SNAP);
    gridSpacing = store.getFloat(AppSettings.GRID_SPACING);
    lightingPreset = Math.max(0, AppSettings.LIGHTING_PRESETS.indexOf(store.getString(AppSettings.LIGHTING))).toInt();
    var viewport = perspectiveViewport;
    if (viewport != null) {
      viewport.setLightingPreset(lightingPreset);
      viewport.setCosmeticThreads(cosmeticThreadsVisible);
    }
    invalidateView();
  }

  /** Opens the Editor Settings dialog on its first category. */
  public function openSettings():Void {
    if (settingsPanel == null) settingsPanel = new SettingsPanelController(preferences.store, invalidateView);
    if (shortcutsPanel == null) shortcutsPanel = new ShortcutsPanelController(shortcutBindings,
      invalidateView);
    paletteVisible = false;
    contextMenuVisible = false;
    toolbarMenuVisible = false;
    invalidateView();
  }

  public function showSettingsTab(tab:String):Void {
    if (tab != "general" && tab != "shortcuts") throw 'Unknown settings tab: $tab';
    settingsTab = tab;
    invalidateView();
  }

  public function closeSettings():Void {
    if (settingsPanel == null) return;
    settingsPanel.dispose();
    settingsPanel = null;
    shortcutsPanel = null;
    invalidateView();
  }

  function settingsDialog(panel:SettingsPanelController):View {
    var body = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(Math.max(240.0, Math.min(640.0, viewportHeight - 200.0))),
      direction = LayoutDirection.TopToBottom
    };
    var close = new Button("Close", null, closeSettings);
    var closeRow = new LayoutStyle {width = LayoutAxis.grow(), childDistribution = LayoutDistribution.Center};
    var content = new Column([
      new Keyed("panel",
        new Column([new Keyed("tabs",
        new Tabs([
          new TabItem("general", "General", new SettingsPanel(panel)),
          new TabItem("shortcuts", "Shortcuts",
            shortcutsPanel == null ? new Text("") : new ShortcutsPanel(shortcutsPanel))
        ],
        settingsTab,
        showSettingsTab,
        fillStyle(),
        null,
        null,
        null,
        null,
        TabsSelectionMode.Controlled))],
        body)),
      new Keyed("actions", new Row([new Keyed("close", close)], closeRow))
    ],
      actionColumnStyle());
    return new Dialog("Editor Settings",
      content,
      closeSettings,
      Math.max(360.0, Math.min(960.0, viewportWidth - 80.0)));
  }

  function renameDialog():View {
    var fieldStyle = new LayoutStyle();
    fieldStyle.width = LayoutAxis.stretch();
    var field = new TextField(renameValue, value -> renameValue = value, style: fieldStyle,
      label: "Object name", onSubmit: _ -> finishRename());
    var confirm = new Button("Rename", null, finishRename, null, ButtonVariant.Primary);
    var content = new Column([
      new Keyed("name", field),
      new Keyed("actions",
        new Row([
          new Keyed("save", confirm),
          new Keyed("cancel", new Button("Cancel", null, () -> renameId = null))
        ],
        actionRowStyle()))
    ],
      actionColumnStyle());
    return new Dialog("Rename object", content, () -> renameId = null, 360.0);
  }

  static function textLines(lines:Array<String>):View return new Column([for (index in 0...lines.length)
    new Keyed("line:" + index, new Text(lines[index]))]);

  @:allow(app.editor.ProjectUiExtension) static function actionRowStyle():LayoutStyle {
    var style = new LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 4.0,
      wrapMode = LayoutWrapMode.Wrap,
      rowGap = 4.0
    };
    return style;
  }

  static function actionColumnStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4.0};
    return style;
  }

  function viewportWithControls(context:BuildContext, content:View, availableWidth:Float):View {
    var simulate = mode == EditorMode.Simulate;
    var edgeLabel = app.CadEdgeModes.label(scene.cadEdgeMode);
    var spacing = gridSpacingLabel();
    var navigation = [
      {key: "frame", command: "scene.frame-selected", label: "Frame", icon: IconName.Inspect},
      {key: "fit-all", command: "scene.fit-all", label: "Fit", icon: IconName.WindowMaximize},
      {key: "reset", command: "scene.reset-perspective", label: "Reset", icon: IconName.Reset}
    ];
    var gridActions = [
      {key: "ortho", command: "scene.toggle-orthographic", label: "Ortho", icon: IconName.WindowRestore},
      {key: "grid", command: "scene.toggle-grid", label: "Grid", icon: IconName.Grid},
      {key: "snap", command: "scene.toggle-grid-snap", label: "Snap", icon: IconName.Magnet}
    ];

    var padding = 7.0, buttonGap = 4.0, controlGap = 4.0, barInset = 8.0;
    // A tool's label is styled under its button, as Button styles it.
    var toolButtonStyle = context.resolveStyle(new haxeon.ui.style.StyleTarget(Button.Kind, null,
      [EditorStyles.ToolbarButton]), null);
    var labelStyle = context.resolveStyle(haxeon.ui.widgets.text.Text.roleTarget(haxeon.ui.theme.TextRole.Button), null,
      null, toolButtonStyle);
    var labelTextStyle = labelStyle.textStyle(), labelParagraphStyle = labelStyle.paragraphStyle();
    var labelLayout:Null<haxeon.ui.TextLayout> = null;
    function toolWidth(label:String, iconSize:Float, iconCount:Int = 1):Float {
      var labelWidth = 0.0;
      if (label.length > 0) {
        if (context.fonts == null) labelWidth = label.length * labelTextStyle.fontSize;
        else {
          var layout = labelLayout;
          if (layout == null) {
            layout = haxeon.ui.TextLayout.create(context.fonts, label, 100000.0,
              labelTextStyle, labelParagraphStyle);
            labelLayout = layout;
          } else layout.setText(label);
          labelWidth = layout.measure().width;
        }
      }
      var children = iconCount + (label.length == 0 ? 0 : 1);
      return Math.ceil(labelWidth) + iconSize * iconCount + 2.0 * padding + (children - 1) * buttonGap;
    }
    // The menu behind it holds lighting, anti-aliasing and overlays as well as the spacing it shows.
    function optionsLabel(compact:Bool):String return compact ? "View" : "View · " + spacing + " m";
    var visibilityWidth = toolWidth("Visibility", 12.0, 2);
    function toolbarWidth(compact:Bool):Float {
      // Count the divider and three display controls, with room for the gap before the status.
      var controlCount = navigation.length + gridActions.length + 4 + (simulate ? 1 : 0);
      var width = 2.0 * barInset + 1.0 + controlCount * controlGap;
      for (tool in navigation.concat(gridActions)) width += toolWidth(compact ? "" : tool.label, 16.0);
      if (simulate) width += toolWidth(compact ? "" : "Camera", 16.0);
      width += toolWidth(optionsLabel(compact), 12.0);
      width += compact ? toolWidth("", 12.0, 2) : visibilityWidth;
      return width + toolWidth(compact ? "" : edgeLabel, 12.0);
    }
    var compact = availableWidth > 0.0 && availableWidth < toolbarWidth(false);
    var tiny = compact && availableWidth < toolbarWidth(true);
    // The tiny bar with "View" and both menu arrows needs 303 px; under that they go, so nothing is cut off.
    var cramped = tiny && availableWidth < 310.0;
    var triggerWidth = compact ? toolWidth("", 12.0, cramped ? 1 : 2) : visibilityWidth;
    if (labelLayout != null) labelLayout.dispose();
    var toolStyle = new LayoutStyle {padding = new Insets(padding, 5.0, padding, 5.0), childGap = buttonGap};

    var options = new Button(cramped ? "" : optionsLabel(compact), toolStyle, null, null, ButtonVariant.Navigation,
      viewportOptionsVisible, [EditorStyles.ToolbarButton], cramped ? IconName.Sliders : null,
      cramped ? null : IconName.ChevronDown, null, null, null, null,
      Length.px(12.0),
      "View options, grid spacing " + spacing + " m", event -> {
        if (viewportOptionsVisible) {
          viewportOptionsVisible = false;
          invalidateView();
          return;
        }
        var bounds = menuTriggerBounds(event);
        viewportOptionsX = Math.max(8.0, Math.min(viewportWidth - 228.0, bounds.x));
        viewportOptionsY = Math.max(8.0, Math.min(viewportHeight - 245.0, bounds.y + bounds.height));
        viewportOptionsVisible = true;
        invalidateView();
      });
    var controls:Array<Keyed> = [];
    for (tool in navigation) {
      if (tiny && tool.key == "reset") continue;
      if (tool.key == "reset" && !compact) {
        // Its accessible name tells it from the simulation's Reset, which is on screen at the same time.
        controls.push(new Keyed(tool.key, new Button(tool.label, toolStyle, () -> _ = commands.execute(tool.command),
          (context.commandFlags(commands, tool.command) & 1) != 0, ButtonVariant.Navigation, null,
          [EditorStyles.ToolbarButton], tool.icon, accessibilityLabel: "Reset perspective view")));
        continue;
      }
      controls.push(new Keyed(tool.key,
        viewportToolbarAction(tool.command, tool.label, tool.icon, compact, toolStyle)));
    }
    if (simulate) {
      var cameraButton = new Button(compact ? "" : "Camera", toolStyle, openInspectionCamera, null,
        ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Radar, null, null, null, null, null,
        null, "Open inspection camera");
      controls.push(new Keyed("inspection-camera", compact
        ? new Tooltip(cameraButton, new Text("Inspection camera"), 0.0, 34.0)
        : cameraButton));
    }
    var groupDivider = new StyledBox(LayoutAxis.fixed(1.0), LayoutAxis.fixed(20.0),
      appearance.theme.tokens.border);
    controls.push(new Keyed("group-divider", groupDivider));
    for (tool in gridActions) controls.push(new Keyed(tool.key,
      viewportToolbarAction(tool.command, tool.label, tool.icon, compact, toolStyle)));
    controls.push(new Keyed("options", compact
      ? new Tooltip(options, new Text("View options · grid " + spacing + " m"), 0.0, 34.0) : options));
    var visibilityLabel = compact ? "" : "Visibility";
    var visibilityStyle = toolStyle;
    visibilityStyle.width = LayoutAxis.fixed(triggerWidth);
    var visibility = new Button(visibilityLabel, visibilityStyle, null, null, ButtonVariant.Navigation,
      visibilityPopupVisible, [EditorStyles.ToolbarButton], IconName.Hierarchy,
      cramped ? null : IconName.ChevronDown, null, null, null, null, Length.px(12.0), "Component visibility", event -> {
        var bounds = menuTriggerBounds(event);
        visibilityPopupX = bounds.x;
        visibilityPopupY = bounds.y + bounds.height;
        viewportOptionsVisible = false;
        viewAngleMenuVisible = false;
        visibilityPopupVisible = !visibilityPopupVisible;
        invalidateView();
      });
    var visibilityTip:View = compact
      ? new Tooltip(visibility, new Text("Component visibility"),
      placement: haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement.Below)
      : visibility;
    controls.push(new Keyed("visibility", visibilityTip));
    var edgeMode = new Button(compact ? "" : edgeLabel, toolStyle, () -> {
      scene.setCadEdgeMode(app.CadEdgeModes.next(scene.cadEdgeMode));
      invalidateView();
    }, null, ButtonVariant.Navigation, null, [EditorStyles.ToolbarButton], IconName.Cube, null, null, null, null, null,
      Length.px(12.0), "CAD display: "
      + edgeLabel + ". Cycle Feature edges, All edges, Shaded.");
    controls.push(new Keyed("cad-edge-mode", compact
      ? new Tooltip(edgeMode, new Text("CAD display: " + edgeLabel), 0.0, 34.0) : edgeMode));

    // While a jointed part is dragged, say whether it follows the cursor and why.
    var dragMessage = perspectiveViewport == null ? null : perspectiveViewport.assemblyDragMessage();
    var mateMessage = perspectiveViewport == null ? null : perspectiveViewport.matePickMessage();
    var message:Null<String> = mateMessage != null ? mateMessage : dragMessage != null ? dragMessage
      : collisionSummary;
    if (message != null) {
      var status = new MiddleEllipsisText(message, false,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(12.0)),
        TextStyleOverride.foreground(appearance.theme.tokens.textSecondary)));
      var tip = new Tooltip(status, new Text(message),
        placement: haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement.Below, fillAnchor: true,
        onlyWhenTruncated: true);
      controls.push(new Keyed("viewport-status", tip));
    }
    var barStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      height = LayoutAxis.fixed(38.0),
      childAlignY = LayoutAlignmentY.Center,
      childGap = tiny ? 2.0 : controlGap
    };
    var inset = tiny ? 4.0 : barInset;
    barStyle.padding = new Insets(inset, 4.0, inset, 4.0);
    barStyle.background = appearance.theme.tokens.surfaceRaised;
    var toolbar = new Row(controls, barStyle);
    var divider = new StyledBox(LayoutAxis.grow(), LayoutAxis.fixed(1.0),
      appearance.theme.tokens.border);
    var panelStyle = fillStyle();
    var viewAngle = new Button(perspectiveViewport == null ? "Perspective" : perspectiveViewport.viewAngleLabel(), null,
      null, null, ButtonVariant.Navigation, viewAngleMenuVisible, null, null, IconName.ChevronDown, null, null, null,
      null, null, "Choose perspective view angle", event -> {
        if (viewAngleMenuVisible) {
          viewAngleMenuVisible = false;
        } else {
          var bounds = menuTriggerBounds(event);
          viewAngleMenuX = Math.max(8.0, Math.min(viewportWidth - 190.0, bounds.x));
          viewAngleMenuY = Math.max(8.0, Math.min(viewportHeight - 155.0, bounds.y + bounds.height));
          viewAngleMenuVisible = true;
        }
        invalidateView();
      });
    var layers = [
      new StackChild("scene", content, 0.0, 0.0, 0, LayoutAxis.grow(), LayoutAxis.grow()),
      new StackChild("view-angle", viewAngle, 10.0, 10.0, 1)
    ];
    var sketchCorner = app.editor.SketchPanel.corner(this);
    var sketchStrip = app.editor.SketchPanel.strip(this);
    if (sketchCorner != null || sketchStrip != null) {
      var hudItems:Array<Keyed> = [];
      if (sketchCorner != null) hudItems.push(new Keyed("sketch-corner", sketchCorner));
      if (sketchStrip != null) hudItems.push(new Keyed("sketch-strip", sketchStrip));
      var hudStyle = new LayoutStyle {width = LayoutAxis.stretch(), childGap = 6.0};
      layers.push(new StackChild("sketch-hud", new Column(hudItems, hudStyle), 10.0, 52.0, 2,
        LayoutAxis.fixed(Math.max(200.0, viewportWidth * 0.5))));
    }
    var variantState = projectVariants.snapshot();
    var sceneControls:Array<Keyed> = [];
    var activeViewport = perspectiveViewport;
    if (activeViewport != null && activeViewport.presentation != null) {
      final controlsViewport = activeViewport;
      sceneControls.push(new Keyed("presentation",
        app.editor.PresentationControls.build(controlsViewport,
        () -> invalidateView(),
        () -> saveViewportView(controlsViewport),
        () -> addPresentationStep(controlsViewport),
        () -> editPresentationOffset(controlsViewport))));
    }
    if (variantState.variants.length > 0 || variantState.error != null) sceneControls.push(new Keyed("project",
      app.editor.ProjectVariantView.build(projectVariants, appearance.theme.tokens, kinematicPreview != null,
      stopForVariants)));
    if (missionController.hasWork()) sceneControls.push(new Keyed("mission",
      app.editor.MissionStatusView.build(missionController, appearance.theme.tokens, () -> {
        workspace.open("mission", workspace.isOpen("sensors") ? "sensors" : "inspector");
        workspace.activate("mission");
        invalidateView();
      })));
    if (sceneControls.length > 0) layers.push(new StackChild("project-controls",
      sceneCard.layer(sceneControls,
      app.editor.SceneControlsCard.summary(perspectiveViewport != null && perspectiveViewport.presentation != null
      ? app.editor.PresentationControls.lastViewLabel : null,
      app.editor.SceneControlsCard.variantLabel(variantState.variants, variantState.selected)),
      simulation.isRunning(),
      availableWidth,
      () -> invalidateView(),
      appearance.theme.tokens),
      0,
      0,
      2,
      LayoutAxis.grow(),
      LayoutAxis.grow(),
      false));
    if (mode == EditorMode.Simulate && inspectionCamera.overlay) {
      var cameraWidth = Math.min(480.0, Math.max(260.0, availableWidth > 0 ? availableWidth * 0.4 : 360));
      // The layer is as high as the 3D view, so the picture shrinks to end inside it. Around the picture the pointer
      // reaches the view.
      var cameraLayer = fillStyle();
      cameraLayer.padding = new Insets(0, 54, 0, 10);
      var passThrough = new RootModifier();
      passThrough.hitTestSelf = false;
      layers.push(new StackChild("inspection-camera-overlay",
        passThrough.modify(new Column([new Keyed("camera", new SizedBox(inspectionCamera.build(this, true),
        LayoutAxis.grow(), LayoutAxis.grow(0, 320)))], cameraLayer)),
        Math.max(10, (availableWidth > 0 ? availableWidth : 400) - cameraWidth - 10),
        0,
        3,
        LayoutAxis.fixed(cameraWidth),
        LayoutAxis.grow()));
    }
    var canvas:View = new Stack(layers);
    var hobberControls = app.editor.HobberScenePanel.build(this, availableWidth);
    var viewportRows:Array<Keyed> = [
      new Keyed("toolbar", toolbar),
      new Keyed("divider", divider),
      new Keyed("canvas", new SizedBox(canvas, LayoutAxis.grow(), LayoutAxis.grow()))
    ];
    final part = scene.part;
    if (part != null && (!part.editingSketch || part.historyStep != null) && part.timeline.length > 0)
      viewportRows.push(new Keyed("part-timeline", app.editor.PartTimeline.build(part,
        !part.editingFeature && !documents.blocked() && !simulation.isActive(), invalidateView)));
    if (hobberControls != null) viewportRows.insert(1, new Keyed("machine-scenario", hobberControls));
    return new Column(viewportRows, panelStyle);
  }

  function viewportToolbarAction(commandId:String, label:String, icon:IconName, compact:Bool, style:LayoutStyle):View {
    var action = new CommandButton(commandId, commands, null, style, variant: ButtonVariant.Navigation,
      displayLabel: compact ? "" : label, leadingIcon: icon, classes: [EditorStyles.ToolbarButton]);
    return compact ? new Tooltip(action, new Text(label + shortcutHint(commandId)), 0.0, 34.0) : action;
  }

  function gridSpacingLabel():String {
    var tenths = Math.round(gridSpacing * 10.0);
    return '${(tenths / 10).toInt()}' + "." + '${tenths % 10}';
  }

  function menuTriggerBounds(event:UiEvent):Rect {
    var root = ui.root;
    var node = root == null || event.currentTarget == null ? null : root.find(event.currentTarget);
    var resolved = node == null ? null : node.resolved;
    return resolved == null ? new Rect(event.x, event.y, 0.0, 0.0) : resolved.clippedViewportBounds();
  }

  /**
   * The scene's colliding and near pairs (COLLISION.md CL8b), and the toolbar's summary; none when
   * the setting is off. While a simulation runs, bodies follow its presentation (CL8c) and resting
   * contact is tolerated. The world answers once per scene revision or presented frame.
   */
  function editingCollisions():Array<SceneCollision.SceneCollisionPair> {
    if (!collisionsVisible) {
      collisionSummary = null;
      return NoCollisionPairs;
    }
    var collision = sceneCollision;
    if (collision
      == null) sceneCollision = collision = new SceneCollision(() -> new collisionkit.native.NativeCollisionWorld());
    var pairs:Array<SceneCollision.SceneCollisionPair>;
    var frame = simulation.isActive() || kinematicPreview != null ? activeFramePresentation : null;
    try pairs = frame == null ? collision.query(scene, session,
      collisionNearMillimetres / 1000.0) : collision.query(scene,
      session,
      collisionNearMillimetres / 1000.0,
      SceneCollision.SIMULATION_CONTACT,
      frame.environment,
      frame.revision) catch (error:Exception) {
        collisionSummary = "Collisions unavailable: " + '$error';
        return NoCollisionPairs;
      }
    collisionSummary = SceneCollision.summary(pairs, id -> {
      var item = scene.object(id);
      return item == null ? id : item.label;
    });
    return pairs;
  }

  /** Defer launch requests until Simulate; opening a scene never adds a Design camera. */
  public function requestInspectionCamera():Void {
    inspectionCameraRequested = true;
    if (mode == EditorMode.Simulate) openInspectionCamera();
  }
  public function openInspectionCamera():Void {
    if (mode != EditorMode.Simulate) return;
    inspectionCameraRequested = false;
    inspectionCamera.showDocked();
    if (!workspace.isOpen("inspection-camera")) {
      var target = workspace.isOpen("inspector")
        ? "inspector" : workspace.isOpen("sensors") ? "sensors" : "perspective";
      workspace.dock("inspection-camera",
        target,
        target == "perspective"
        ? haxeon.ui.docking.DockNode.DockDropZone.Right : haxeon.ui.docking.DockNode.DockDropZone.Bottom);
    }
    workspace.activate("inspection-camera");
    invalidateView();
  }

  function configurePresentationViewport():Void {
    var viewport = perspectiveViewport;
    if (viewport == null) return;
    final activeViewport = viewport;
    activeDomain()?.attachViewportHandles(session, activeViewport, scene);
    var controller = activeViewport.presentation;
    if (controller == null || controller.record != session.presentation
      || controller.definition != session.projectAssemblyDefinition)
      activeViewport.setPresentation(session.presentation,
        session.projectAssemblyDefinition,
        session.presentationCenters(),
        session.assemblyUnitMetres());
    if (activeViewport.solvePresentationJoints == null) activeViewport.solvePresentationJoints =
      session.presentationJointPoses;
    activeViewport.presentationGeometryFingerprint = session.presentationGeometryFingerprint;
    if (activeViewport.onContextMenu == null) activeViewport.onContextMenu = (x, y) -> {
      if (documents.blocked()) return;
      contextMenuX = x;
      contextMenuY = y;
      contextMenuVisible = true;
      invalidateView();
    };
    if (activeViewport.onSectionEdit == null) activeViewport.onSectionEdit = planes -> saveViewportView(activeViewport,
      planes);
  }
  function editPresentationOffset(viewport:EditorPerspectiveViewport):Void {
    if (viewport.presentationOffsetEditing()) {
      viewport.cancelPresentationOffsetEdit();
      invalidateView();
      return;
    }
    var selected = scene.selectedId;
    if (!viewport.beginPresentationOffsetEdit(selected, offset -> {
      session.savePresentationOffset(offset);
      configurePresentationViewport();
      invalidateView();
    }))
      log("Select an assembly part, then drag its orange offset handle. Orbit if the direction points into the camera.");
    invalidateView();
  }
  function saveViewportView(viewport:EditorPerspectiveViewport,
      ?sections:Array<materia.presentation.AssemblyPresentation.SectionPlane>):Void {
    var controller = viewport.presentation;
    if (controller == null) return;
    var id = controller.cursor.view, existing = controller.record.views.filter(v -> v.id == id)[0];
    if (sections == null || !(switch (existing.source) {
      case materia.presentation.AssemblyPresentation.PresentationSource.Authored: true;
      default: false;
    })) {
      var index = 1;
      while (controller.record.views.filter(v -> v.id == "view-" + index).length > 0) index++;
      id = "view-" + index;
    }
    var view = viewport.capturePresentationView(id, sections == null ? "Saved view " + id : "Section view");
    if (sections != null) view.sections = sections;
    session.savePresentationView(view);
    configurePresentationViewport();
    viewport.selectPresentationView(id);

    invalidateView();
  }

  function addPresentationStep(viewport:EditorPerspectiveViewport):Void {
    var controller = viewport.presentation, item = scene.object(scene.selectedId);
    if (controller == null || item == null || !item.id.startsWith("project:")) {
      log("Select an assembly part before adding a procedure step.");
      return;
    }
    var select:materia.presentation.AssemblyPresentation.PartSelector = {occurrence: item.id.substr(8), subtree: false};
    var selected = controller.selectedProcedure();
    var procedure:materia.presentation.AssemblyPresentation.Procedure = selected == null ? {
      id: "", label: "Service procedure", kind: Service, start: Assembled, steps: [], source: Authored
    }
      : PresentationCopies.procedure(selected);
    if (!(switch (procedure.source) {
      case Authored: true;
      default: false;
    }) || procedure.id == "") {
      var index = 1;
      while (controller.record.procedures.filter(p -> p.id == "procedure-" + index).length > 0) index++;
      procedure.id = "procedure-" + index;
      procedure.source = Authored;
      for (step in procedure.steps) for (member in materia.presentation.StepMotions.members(step.action))
        member.motion.evidence = Illustrative;
    }
    var direction = new AssemblyVector(0, 0, 1),
      distance = Math.max(item.width, Math.max(item.height, item.depth)) * 2 / session.assemblyUnitMetres();
    for (offset in controller.record.explode) if (offset.select.occurrence == select.occurrence) {
      direction = offset.direction;
      distance = offset.distance;
      break;
    }
    var index = 1;
    while (procedure.steps.filter(s -> s.id == "step-" + index).length > 0) index++;
    procedure.steps.push({
      id: "step-" + index,
      title: "Remove " + item.label,
      instruction: "Withdraw " + item.label + " along the illustrated path.",
      view: controller.cursor.view,
      highlight: [select],
      action: Remove(select,
        {
          path: [
            new AssemblyVector(0, 0, 0),
            new AssemblyVector(direction.x * distance, direction.y * distance, direction.z * distance)
          ],
          evidence: Illustrative
        })
    });
    session.savePresentationProcedure(procedure);
    configurePresentationViewport();
    viewport.selectPresentationProcedure(procedure.id);
    var current = viewport.presentation;
    if (current != null) for (_ in 0...procedure.steps.length - 1) current.next(false);

    invalidateView();
  }

  function perspectivePanel(context:BuildContext, availableWidth:Float):View {
    return perspectiveViewport
      == null ? new Text("Perspective rendering requires the desktop GPU host.") : viewportWithControls(context,
      perspectiveViewport,
      availableWidth);
  }


  /** Retained by what it observes; the log's text area observes its document. */
  function consolePanel(context:haxeon.ui.core.BuildContext):View {
    var style = fillStyle();
    style.padding = new Insets(12.0, 12.0, 12.0, 12.0);
    style.background = appearance.theme.tokens.surface;
    var rows:Array<Keyed> = [];
    var stale = session.staleEdits();
    if (stale.length > 0) {
      rows.push(new Keyed("stale-heading", new Text("Stale project edits: " + stale.length)));
      for (index in 0...stale.length) rows.push(new Keyed("stale:" + index, new Text(stale[index])));
      rows.push(new Keyed("stale-discard",
        sceneAction("editor.discard-stale-edits", "Discard stale edits", IconName.Trash)));
    }
    var logStyle = fillStyle();
    logStyle.padding = new Insets(4.0, 2.0, 4.0, 2.0);
    logStyle.background = appearance.theme.tokens.surface;
    var logView = new TextField(style: logStyle, label: "Console output",
      textColor: appearance.theme.tokens.textPrimary, multiline: true, document: consoleDocument, readOnly: true,
      followTail: true, classes: [EditorStyles.ConsoleLog]);
    var copyAll = new CommandButton("console.copy-all", commands, displayLabel: "Copy all", leadingIcon: IconName.Copy,
      classes: [EditorStyles.ToolbarButton]);
    var headerStyle = new LayoutStyle {
      width = LayoutAxis.grow(),
      direction = LayoutDirection.LeftToRight,
      childAlignY = LayoutAlignmentY.Center,
      childGap = 8.0
    };
    rows.unshift(new Keyed("header",
      new Row([
        new Keyed("heading", sectionHeading("CONSOLE")),
        new Keyed("space", new Spacer(LayoutAxis.grow(), LayoutAxis.fixed(1.0))),
        new Keyed("copy-all", copyAll)
      ],
      headerStyle)));
    rows.push(new Keyed("log", logView));
    return new Column(rows, style);
  }

  @:allow(app.editor.ObservableInspectorHeading) @:allow(app.editor.InspectorPanel) @:allow(app.editor
    .MachineControlPanel) function sectionHeading(label:String, ?style:LayoutStyle):Text {
    return new Text(label, style, appearance.theme.tokens.textSecondary,
      TextStyleOverride.text(Length.px(11.0), Length.px(0.8)));
  }

  /**
   * Runs an edit that may fail on its CAD document: a rejected parameter, a feature that does not recompute, or
   * a kernel error (in the browser, also a kit with no web build), or one the scene refuses. The failure is reported
   * and the edit dropped.
   */
  public function runSceneEdit(label:String,
      action:Void->Bool):Void {
    // Cleared first, so that a refusal reported during the action stays in the status bar.
    lastFailure = null;
    try {
      action();
    } catch (error:ParametricError) {
      reportFailure(label + ": " + error.message);
    } catch (error:RecomputeError) {
      reportFailure(label + ": " + error.toString());
    } catch (error:CadKitError) {
      reportFailure(label + ": " + error.toString());
    } catch (error:Exception) {
      reportFailure(label + ": " + '$error');
    }

  }

  public function selectedTreeKey():Null<String> return treeModel == null ? null : treeModel.selectionKey();

  public function printerMirrorBlocked():Null<String>
    return PrinterMirror.blocked(session, simulation.isActive(), kinematicPreview != null);

  public function startPrinterMirror():Void {
    var why = printerMirrorBlocked();
    if (why != null) throw 'Cannot mirror the machine: $why';
    mirrored = new PrinterMirror(session);
    cncPanel.mirrorNote = PRINTER_MIRRORING;
  }

  public function stopPrinterMirror(?why:String):String {
    var mirror = mirrored;
    mirrored = null;
    var note = why == null ? "Mirror is off." : 'Mirror stopped: $why.';
    // A closed tab has no model left to put back.
    if (mirror != null) for (tab in openTabs) if (tab.session == mirror.project) {
      try {
        mirror.restore();
        note += " The model is back in its design pose.";
      } catch (error:Exception) note += ' The design pose could not be restored: ${error.message}';
    }
    cncPanel.mirrorNote = why == null ? null : note;
    return note;
  }

  /** The twin follows the machine: each state the machine reports moves the printer in the model there. */
  function followPrinter(status:processkit.moonraker.MoonrakerStatus):Void {
    var mirror = mirrored;
    if (mirror == null) return;
    var why = session != mirror.project ? "another document is in front" : printerMirrorBlocked();
    if (why == null) try {
      var limit = mirror.follow(status);
      if (limit != null) {
        cncPanel.mirrorNote = '$PRINTER_MIRRORING $limit';
        log(limit);
      }
    } catch (error:Exception) why = error.message;
    if (why != null) reportFailure(stopPrinterMirror(why));
    invalidateView();
  }

  function printerReported(text:String, failed:Bool):Void {
    if (failed) reportFailure("Printer: " + text);
    else log("Printer: " + text);
    invalidateView();
  }

  /** Registers the commands of the editor itself, then those of the open document's workbenches. */
  function installCommands():Void {
    DockWorkspaceCommands.install(workspace, commands, "workspace");
    for (entry in EditorWorkspaceLayout.GENERAL_PANELS) {
      var panel = entry.panel;
      commands.register(new Command("workspace.show." + entry.name, "Show " + (workspace.get(panel)?.title ?? panel),
        () -> {
          EditorWorkspaceLayout.showPanel(workspace, panel);
          invalidateView();
        }, null, null, () -> workspace.isOpen(panel)));
    }
    commands.register(new Command("sheet.create-plan", "Create cutting plan",
      () -> app.editor.SheetWorkflowPanel.createPlan(this), null, () -> !documents.blocked()));
    SceneObjectCommands.install(this);
    EditorDocumentCommands.install(this);
    commands.register(new Command("workspace.save", "Save workspace", () -> {
      saveWorkspace();
      log("Workspace saved");
    }));
    commands.register(new Command("editor.toggle-dark-theme", "Toggle dark theme", () -> {
      var dark = !appearance.dark;
      preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(dark ? "dark" : "light"));
      // Also apply directly: a --dark launch can differ from the saved scheme, so the set may not change it.
      applyTheme(dark ? Theme.dark() : Theme.light());
    }, null, null, () -> appearance.dark));
    var openPalette = new Command("editor.command-palette", "Open command palette", () -> {
      paletteVisible = true;
      contextMenuVisible = false;
      invalidateView();
    }, new Shortcut(UiKey.K, UiModifier.Control), () -> !documents.blocked());
    openPalette.addShortcut(new Shortcut(UiKey.P, UiModifier.Control));
    commands.register(openPalette);
    commands.register(new Command("editor.settings",
      "Editor Settings...",
      openSettings,
      new Shortcut(UiKey.Comma, UiModifier.Control),
      () -> !documents.blocked()));
    SceneViewCommands.install(this);
    commands.register(new Command("plan.leave-tool", "Leave the plan tool", leavePlanTool,
      new Shortcut(UiKey.Escape), canLeavePlanTool), PLAN_SCOPE);
    commands.register(new Command("editor.new-tab", "New document tab", openNewTab,
      new Shortcut(UiKey.T, UiModifier.Control), () -> !documents.blocked()));
    commands.register(new Command("editor.close-tab", "Close document tab", () -> closeTab(activeTabIndex),
      new Shortcut(UiKey.W, UiModifier.Control), () -> !documents.blocked()));
    commands.register(new Command("editor.next-tab", "Next document tab", () -> cycleTab(1),
      new Shortcut(UiKey.Tab, UiModifier.Control), () -> openTabs.length > 1 && !documents.blocked()));
    commands.register(new Command("editor.prev-tab", "Previous document tab", () -> cycleTab(-1),
      new Shortcut(UiKey.Tab, UiModifier.Control | UiModifier.Shift),
      () -> openTabs.length > 1 && !documents.blocked()));
    commands.register(new Command("start.show", "Show Start page", showStartPage));
    commands.register(new Command("console.copy-all", "Copy console output", () -> {
      ui.clipboard.writeText(consoleDocument.text);
      log("Console output copied");
    }));
    for (candidate in EditorMode.all()) {
      var target = candidate;
      commands.register(new Command("editor.mode." + target.id,
        target.label + " mode",
        () -> switchMode(target),
        new Shortcut(target == EditorMode.Design ? UiKey.Value1 : UiKey.Value2, UiModifier.Control),
        () -> !documents.blocked(),
        () -> mode == target));
    }
    syncWorkbenchCommands();
  }

  /** The workbenches whose commands are in `commands`, and the ids of those. */
  var commandWorkbenches:Null<WorkbenchRegistry>;
  var workbenchCommandIds:Array<String> = [];

  /** Offers the commands of the open document's workbenches in place of those of the one before. */
  function syncWorkbenchCommands():Void {
    final current = session.workbenches();
    if (current == commandWorkbenches) return;
    for (id in workbenchCommandIds) _ = commands.unregister(id);
    workbenchCommandIds = [];
    commandWorkbenches = current;
    workbenchCommandIds = current.registerCommands(commands, this);
  }

  public function documentChanged():Void {
    startFailure = null;
    closeGeometryPreview("the document changed");
    syncWorkbenchCommands();
    final recent = recentPath();
    if (preferences != null && recent != null && recent != lastRecordedPath) {
      lastRecordedPath = recent;
      preferences.addRecent(recent);
    }
    attachSceneRecorder();
    if (bimEditor.model != session.bim) bimEditor = makeBimEditor();
    cancelActiveDrag();
    if (sceneGeneration != session.generation) {
      extrusionBrowser.clearDocumentContext();
      syncDomainLayout();
      if (projectUiExtension != null) projectUiExtension.dispose();
      projectUiExtension = null;
      projectUiReference = null;
      projectUiError = null;
      var ownership = session.scriptOwnership;
      if (ownership != null) {
        simulation.setBackend(ownership.backend());
        simulation.setTimestep(ownership.timestep());
      }
      log("Document configuration replaced");
      lastFailure = null;
      sceneGeneration = session.generation;
      visibilityPopupVisible = false;
      if (MachineControlModel.axes(session).length > 0) {
        if (!workspace.isOpen("machine-control")) workspace.open("machine-control", "inspector");
        workspace.activate("machine-control");
      }
      treeModel = new EditorSceneTree(scene, session.projectAssemblyDefinition,
        domains.find(d -> d.isActive(session))?.hierarchyProvider(session));
      treeModel.canChangeVisibility = () -> !documents.blocked();
      treeModel.onVisibilityChanged = () -> {

        invalidateView();
      };
      treeModel.setFilter(hierarchySearch);
      inspectionCamera.dispose();
      if (perspectiveViewport != null) perspectiveViewport.dispose();
      var nextViewport = hostContext == null ? null : new EditorPerspectiveViewport("scene-perspective",
        scene,
        hostContext);
      perspectiveViewport = nextViewport;
      if (nextViewport != null) {
        nextViewport.selectionTree = treeModel;
        nextViewport.setSampleCount(antialiasing);
        nextViewport.setLightingPreset(lightingPreset);
        configurePresentationViewport();
        activeDomain()?.onDocumentLoaded(session, workspace, nextViewport);
        if (scene.part != null) {
          workspace.activate("perspective");
          scene.select("scene");
          nextViewport.frameSelected();
        }
      }
      sceneInspector = null;
      sceneProperties = null;
      recentInspectors = [];
    }
    if (projectVariants != null) projectVariants.update();
    observeScene();
    updateCommandContext();
    paletteVisible = false;
    contextMenuVisible = false;

  }

  static function createBimEditor(session:ProjectDocumentSession):BimModelEditor return new BimModelEditor("bim-model-editor",
    session.bim,
    session.document,
    (label, change, undo) -> session.applyBimEdit(label, change, undo));

  function makeBimEditor():BimModelEditor return createBimEditor(session);

  function refreshScriptMaterialization(message:String):Void {
    try {
      var result = session.refreshScriptOverrides();
      simulation.setBackend(result.backend);
      simulation.setTimestep(result.timestep);
      documentChanged();
      log(message + "; Apply/Rebuild restarts simulation");
    } catch (error:Exception) reportFailure("Script override rejected: " + '$error');

  }

  public function canEditObjects():Bool return activeDomain()?.allowsGenericObjectEdits(session) != false
    && scene.part == null && session.scriptOwnership
    == null && !documents.blocked()
    && !simulation.isActive() && kinematicPreview == null
    && (perspectiveViewport == null || !perspectiveViewport.dragging());

  function commitActiveDrag():Void {
    var changed = machineControlPanel.dragging();
    machineControlPanel.commitGesture();
    var viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      var pointer = viewport.commitDrag();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
      changed = true;
    }
    if (!changed) return;

  }

  /** Follows the current document's scene: its selection, and the objects created in it. */
  @:access(app.EditorScene) function observeScene():Void {
    scene.onSelectionChanged = updateCommandContext;
    scene.onSketchRefused = reason -> reportFailure("Could not apply sketch: " + reason);
    scene.model.onCreated = revealCreated;
  }

  /** Frames a new object that is partly outside the 3D view or too small in it to notice; otherwise the view stays. */
  @:access(app.EditorPerspectiveViewport) function revealCreated(id:String):Void {
    var viewport = perspectiveViewport, item = scene.object(id);
    if (viewport == null || item == null) return;
    var size = Math.max(item.width, Math.max(item.height, item.depth));
    var width = viewport.viewportWidth, height = viewport.viewportHeight, camera = viewport.camera;
    var centre = camera.project(item.x, item.y, item.z, width, height);
    if (centre != null) {
      // The view direction points back at the eye, so depth is measured against it.
      var eye = camera.eyePosition(), back = camera.viewDirection();
      var depth = camera.orthographic ? camera.distance
        : (eye[0] - item.x) * back[0] + (eye[1] - item.y) * back[1] + (eye[2] - item.z) * back[2];
      var pixels = size / camera.pixelSizeAt(depth, height), half = pixels / 2;
      if (pixels >= MIN_CREATED_PIXELS && centre.x >= half && centre.x <= width - half && centre.y >= half
        && centre.y <= height - half) return;
    }
    viewport.frameRegion(item.x, item.y, item.z, size);
  }

  /** Abandons the pointer gesture in progress. An open sketch stays open: only Cancel sketch or Discard drops it. */
  function cancelActiveDrag():Void {
    var viewport = perspectiveViewport;
    if (viewport != null && extrusionBrowser.picking) viewport.cancelExtrusionPick();
    machineControlPanel.cancelGesture();
    viewport = perspectiveViewport;
    if (viewport != null && viewport.dragging()) {
      var pointer = viewport.cancelDrag();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }

  }

  /** Asks before another tab takes over: the simulation belongs to the active document and does not outlive the switch. */
  function makeTabSwitchDialog():View {
    var keep = () -> resolvePendingTab(false);
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
    return new Dialog("Stop simulation and switch?", new Column([
      new Keyed("message", new Text("Switching tabs stops the simulation of " + session.label()
        + " and discards its progress. The document itself does not change.", null, null,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))),
      new Keyed("buttons", new Row([
        new Keyed("switch", new Button("Stop and switch", null, () -> resolvePendingTab(true), null,
          ButtonVariant.Primary)),
        new Keyed("keep", new Button("Keep running", null, keep))
      ]))
    ], style), keep, 520.0, dismissOnOutside: false);
  }

  function makeDocumentDialog():Null<View> {
    var _ = printerRevision;
    var asked = printerLink.confirmation;
    if (asked != null && !documents.needsConfirmation() && !documents.needsTrustConfirmation()
      && documents.error == null) {
      var close = () -> {
        printerLink.dismissConfirmation();
        reportedPrinterConfirmation = null;
        printerRevision++;
        invalidateView();
      };
      var body = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
      return new Dialog(asked.title, new Column([new Keyed("message", new Text(asked.detail)),
        new Keyed("buttons", new Row([new Keyed("dismiss", new Button("Go back", null, close)),
        new Keyed("confirm", new Button(asked.confirmLabel, null, () -> {
          printerLink.confirm();
          reportedPrinterConfirmation = printerLink.confirmation;
          printerRevision++;
          invalidateView();
        }, null, ButtonVariant.Primary))]))], body), close, 520.0, dismissOnOutside: false);
    }
    if (!documents.needsConfirmation() && !documents.needsTrustConfirmation() && documents.error == null)
      return pendingTab == null ? null : makeTabSwitchDialog();
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 12.0, padding = new Insets(16, 16, 16, 16)};
    var buttons:Array<Keyed> = [];
    var title = "Unsaved changes";
    var message = "Save changes to " + session.label() + " before continuing?";
    var dismiss = () -> documents.resolve("cancel");
    if (documents.needsTrustConfirmation()) {
      title = "Run project code?";
      message = "Opening this file runs registered code: " + documents.trustReference;
      dismiss = () -> documents.resolveTrust(false);
      var run = new Button("Run code and open", null, () -> documents.resolveTrust(true), null,
        ButtonVariant.Primary);
      buttons.push(new Keyed("run", run));
      buttons.push(new Keyed("cancel", new Button("Cancel", null, dismiss)));
    } else if (documents.error != null) {
      title = "Scene document error";
      message = documents.error;
      dismiss = documents.dismissError;
      buttons.push(new Keyed("close", new Button("Close", null, documents.dismissError)));
    } else {
      final unfinished = documents.unfinishedEdit(), codeProblem = documents.codeProblem;
      if (unfinished != null) {
        title = "Unfinished edit";
        message = 'The edit to "$unfinished" is not applied. Apply it before saving ' + session.label() + "?";
      } else if (codeProblem != null) {
        title = "Code has an error";
        message = 'The text in Code cannot be saved: $codeProblem\n\nThe last valid version of ' + session.label()
          + " can be saved without that text.";
      }
      var save = codeProblem != null
        ? new Button("Save last valid version", null, () -> documents.resolve("save-valid"), null,
        ButtonVariant.Primary)
        : new Button(unfinished == null ? "Save" : "Apply and save", null, () -> documents.resolve("save"), null,
        ButtonVariant.Primary);
      buttons.push(new Keyed("save", save));
      if (unfinished != null) buttons.push(new Keyed("discard-edit",
        new Button("Discard edit and save", null, () -> documents.resolve("discard-edit"))));
      if (!documents.confirmingSave()) buttons.push(new Keyed("discard",
        new Button(unfinished == null && codeProblem == null ? "Discard" : "Don't save", null,
        () -> documents.resolve("discard"))));
      buttons.push(new Keyed("cancel", new Button("Cancel", null, dismiss)));
    }
    var content = new Column([new Keyed("message", new Text(message)), new Keyed("buttons", new Row(buttons))],
      style);
    var dialog = new Dialog(title, content, dismiss, 520.0, dismissOnOutside: false);
    return dialog;
  }

  function updateCommandContext():Void {
    if (perspectiveViewport != null) {
      var pointer = perspectiveViewport.cancelOffsetOnSelectionChange();
      if (pointer != null) ui.pointerCancel(pointer.id, pointer.x, pointer.y);
    }
    var extension = projectUiExtension;
    if (extension != null) try {
      extension.select(scene.selectedId);
      var requested = extension.requestedSelection();
      if (requested != null && scene.selectedId != requested) {
        scene.select(requested);
        return;
      }

    } catch (error:Exception) log("Project UI extension: " + '$error');
    var context = scene.context();
    if (semanticRecordPath != null) context.onPropertyEdit = edit -> {
      recordSemantic("property.edit", edit);
    };
    ui.setCommandContext(context);
  }

  /** Prepare project-owned UI before tracked panel builds; opening it can publish scene colours. */
  function updateProjectUiExtension():Void {
    var reference = session.projectReference;
    if (projectUiReference == reference) return;
    if (projectUiExtension != null) projectUiExtension.dispose();
    projectUiExtension = null;
    projectUiError = null;
    projectUiReference = reference;
    if (reference == null) return;
    try {
      projectUiExtension = ProjectUiExtension.open(reference, projectInitialAction);
      projectInitialAction = null;
      syncProjectUi();
    } catch (error:Exception) {
      projectUiError = '$error';
      log("Project UI extension: " + projectUiError);
    }
  }

  function projectUiPanel():Null<View> {
    if (session.projectReference == null) return null;
    if (projectUiError != null) return new Text("Project UI extension: " + projectUiError);
    return projectUiExtension == null ? null : projectUiExtension.panel(projectUiAction,
      label -> sectionHeading(label));
  }

  function projectUiAction(id:String):Void {
    var extension = projectUiExtension;
    if (extension == null) return;
    try {
      extension.action(id);
      var selected = extension.requestedSelection();
      if (selected != null && scene.selectedId != selected) scene.select(selected);
      syncProjectUi();

    } catch (error:Exception) {
      log("Project UI extension: " + '$error');

    }
  }

  function syncProjectUi():Void {
    if (projectUiExtension == null) return;
    for (colour in projectUiExtension.colours()) {
      if (scene.object(colour.id) != null) scene.setColour(colour.id, colour.r, colour.g, colour.b);
    }
  }

  function attachSceneRecorder():Void {
    if (semanticRecordPath != null) scene.onSemanticAction = (action, data) -> recordSemantic(action, data);
  }

  function recordSemantic(action:String, data:Any):Void {
    if (semanticRecordPath == null) return;
    lastSemanticAction = {action: action, data: data};
    try {
      var line = Json.print(DocumentCodec.toJsonValue({
        kind: "action",
        at: std.time.Clock.unixTime(),
        action: action,
        data: data
      }));
      if (std.fs.Files.appendText(semanticRecordPath, line + "\n") is Err(error)) {
        println('Materia recording failed: ${error.describe()}');
      }
    } catch (error:Exception) println('Materia recording failed: $error');
  }

  /**
   * Chooses the viewport's samples per pixel. `remember` keeps the choice for the next launch;
   * a launch option passes false so it does not overwrite the saved preference.
   */
  public function setAntialiasing(samples:Int, remember:Bool = true):Void {
    if (samples < 1) throw "Anti-aliasing needs at least one sample per pixel";
    antialiasing = samples;
    if (remember) preferences.setAntialiasing(samples);
    if (perspectiveViewport != null) perspectiveViewport.setSampleCount(samples);
    invalidateView();
  }

  /** Switches dock layout and toolbar emphasis; the document, selection, and history are untouched. */
  public function switchMode(next:EditorMode):Void {
    if (next == mode) return;
    machineControlPanel.cancelGesture();
    if (next != EditorMode.Simulate) closeGeometryPreview("Simulate mode was left");
    modeSnapshots.set(mode.id, layoutSnapshot());
    mode = next;
    // The mode's default layout backs "Reset workspace" while it is active.
    workspace.setDefaultLayout(next == EditorMode.Simulate
      ? EditorWorkspaceLayout.simulateLayout(session.missions != null,
      MachineControlModel.axes(session).length > 0) : next.layout());
    var saved = modeSnapshots.get(next.id);
    if (saved != null) workspace.restorePersisted(saved);
    if (next != EditorMode.Simulate) workspace.close("inspection-camera");
    else if (inspectionCameraRequested || saved == null && session.hobbingScenario != null) openInspectionCamera();
    if (next == EditorMode.Simulate && saved == null && MachineControlModel.axes(session).length > 0) {
      workspace.activate("machine-control");
    } else if (next == EditorMode.Simulate && session.missions != null) {
      if (!workspace.isOpen("mission")) workspace.open("mission", "sensors");
      workspace.activate("mission");
    }
    log(next.label + " mode");

    invalidateView();
    queueWorkspaceSave();
  }

  /** Play enters Simulate and remembers where to return; Stop and Design restore it. */
  public function enterSimulationMode():Void {
    if (mode == EditorMode.Simulate) return;
    modeBeforePlay = mode;
    switchMode(EditorMode.Simulate);
  }

  public function leaveSimulationMode():Void {
    var previous = modeBeforePlay;
    modeBeforePlay = null;
    if (previous == null || mode != EditorMode.Simulate) return;
    switchMode(previous);
    // The restored layout keeps whichever tab was in front when the mode was left, which can be the Start
    // page if simulation began there. After a simulation the model is what should be showing.
    if (perspectiveViewport != null) workspace.activate("perspective");
  }

  // Only the Design layout is written, so a session ending in another mode reopens in Design.
  function persistedWorkspace():DockWorkspaceSnapshot return mode == EditorMode.Design
    || !modeSnapshots.exists(EditorMode.Design.id) ? layoutSnapshot() : modeSnapshots.get(EditorMode.Design.id);

  /**
   * Panels that belong to the session rather than to a layout. They are opened by an explicit action
   * (launch, or the Show Start page command) and are left out of every saved layout, so switching modes
   * or restarting can never bring them back on their own.
   */
  static final TRANSIENT_PANELS:Array<String> = ["start", "sketch"];

  /** The current layout without the transient panels, for the per-mode memory and the workspace file. */
  function layoutSnapshot():DockWorkspaceSnapshot {
    var snapshot = workspace.snapshot();
    var root = snapshot.root;
    var active = snapshot.activePanelId;
    for (id in TRANSIENT_PANELS) {
      root = root.remove(id);
      // The tab that was in front goes with the panel; the model is what should be showing instead.
      if (active == id) active = root.contains("perspective") ? "perspective" : null;
    }
    return new DockWorkspaceSnapshot(root, active);
  }

  function saveWorkspace():Void {
    try {
      var error = workspaceSaves.saveNow(persistedWorkspace());
      if (error != null) log("Workspace save failed: " + error);
    } catch (error:Exception) log("Workspace save failed: " + '$error');
  }

  function queueWorkspaceSave():Void {
    try workspaceSaves.schedule(persistedWorkspace());
    catch (error:Exception) log("Workspace save failed: " + '$error');
  }

  public function log(message:String):Void {
    if (logLines == null) return;
    logLines.push(message);
    var before = consoleDocument.codepointCount;
    consoleDocument.replace(before, before, "> " + message + "\n");
    logLengths.push(consoleDocument.codepointCount - before);
    while (logLines.length > MAX_LOG_LINES) {
      logLines.shift();
      var dropped = logLengths.shift();
      if (dropped != null) consoleDocument.replace(0, dropped, "");
    }
  }

  /** Logs a failed edit or command, and shows it in the status bar: the Console may be closed. */
  public function reportFailure(message:String):Void {
    log(message);
    lastFailure = message;
    lastFailureSelection = scene.treeSelectionKey();
    invalidateView();
  }

  public function clearFailure():Void lastFailure = null;

  /** Opens the Console at a project load failure, which later messages may have pushed out of view. */
  function showLoadFailureInConsole(message:String):Void {
    if (logLines.length == 0 || logLines[logLines.length - 1] != message) log(message);
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }

  function showFailureInConsole():Void {
    lastFailure = null;
    EditorWorkspaceLayout.showPanel(workspace, "console");
    invalidateView();
  }

  @:allow(app.editor.SensorPanel) @:allow(app.editor.InspectorPanel) @:allow(app.editor
    .SheetWorkflowPanel) static function fillStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), height = LayoutAxis.grow()};
    return style;
  }

  /** `REFERENCE_EDITOR_WORKSPACE`, else the user's configuration directory; settings and recent files are kept beside it. */
  static function defaultWorkspacePath():String {
    #if wasm
    // The page keeps the workspace with the editor's other files (app.BrowserFiles); it has no environment or home.
    return "build/reference-editor-workspace.json";
    #else
    var configured = std.process.Environment.variable("REFERENCE_EDITOR_WORKSPACE");
    if (configured != null && configured.length > 0) return configured;
    var directory = std.process.Environment.configurationDirectory();
    if (directory == null) throw "No home directory to keep the editor's workspace in; set REFERENCE_EDITOR_WORKSPACE";
    return directory.join("Materia/workspace.json").toString();
    #end
  }
}

private class FileDockWorkspacePersistence implements DockWorkspacePersistence {
  final path:String;

  public function new(path:String) this.path = path;

  public function load(key:String):Null<String> {
    return std.fs.Files.metadata(path).isOk() ? FileAccess.readText(path) : null;
  }

  public function save(key:String, value:String):Void {
    var slash = path.lastIndexOf("/");
    var backslash = path.lastIndexOf("\\");
    var separator = slash > backslash ? slash : backslash;
    var directory = separator < 0 ? "" : path.substr(0, separator);
    if (directory != null
      && directory.length > 0
      && !std.fs.Files.metadata(directory).isOk()) FileAccess.createDirectory(directory);
    var temporary = path + ".tmp";
    FileAccess.writeText(temporary, value);
    if (std.fs.Files.rename(temporary, path) is Err(error)) {
      throw new Exception('Could not replace $path: ${error.describe()}');
    }
  }
}

/** One recently selected object's inspector state (`ReferenceEditorApp.recentInspectors`). */
private class RecentInspector {
  public final key:String;
  public final state:PropertyInspectorController;

  public function new(key:String, state:PropertyInspectorController) {
    this.key = key;
    this.state = state;
  }
}
