package humankit.ui;

import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import humankit.HumanDisplay;
import humankit.HumanDisplays;
import humankit.facility.FacilityRouteDemo;
import humankit.sim.CharacterPreview;
import humankit.sim.WorkforceSessionProvider;
import materia.project.CanonicalJson;
import processkit.session.SessionMembers;
import processkit.session.SessionParticipant;
import processkit.session.SessionRuntimeGeometry;
import projectkit.scene.RepositoryFiles;
import std.Disposable;
import std.json.Json;

/** Optional simulation-host bridge stored under `HumanLaunchContributor.SIMULATION_KEY`. */
interface HumanSimulationHost {
  public function members():SessionMembers;
  public function addParticipant(participant:SessionParticipant):Void;
  public function removeParticipant(participant:SessionParticipant):Void;
}

/** Owns an active `CharacterPreview` attached to a `WorkbenchHost.extensions` slot. */
class CharacterPreviewSlot implements Disposable {
  var disposed = false;

  public function new(public final preview:CharacterPreview) {}

  public function dispose():Void {
    if (disposed) return;
    disposed = true;
    preview.dispose();
  }
}

/** Options for enabling a transient animated glTF character preview on an editor host. */
typedef CharacterPreviewOptions = {
  ?clipName:String,
  ?propPath:String,
  ?display:HumanDisplay,
  ?route:Array<Array<Float>>,
  ?reachTarget:Array<Float>,
  ?reachClip:String
}

/**
 * Launch contributor handling `--character*` and `--worker-demo*` CLI flags, headless worker-demo
 * snapshot runs, and transient `CharacterPreview` lifecycle stored in `WorkbenchHost.extensions`.
 */
class HumanLaunchContributor implements LaunchContributor {
  public static inline final ID = "humankit.launch";
  public static inline final WORKER_RACK_TO_TABLE = "app/examples/worker-rack-to-table.materia";
  public static inline final WORKER_GALLERY = "app/examples/worker-gallery.materia";

  public static final SIMULATION_KEY = ExtensionKey<HumanSimulationHost>("humankit.simulation-host",
    raw -> raw as? HumanSimulationHost);
  public static final PREVIEW_KEY = ExtensionKey<CharacterPreviewSlot>("humankit.character-preview",
    raw -> raw as? CharacterPreviewSlot);

  public function new() {}

  public function id():String return ID;

  public function ownsArgument(arg:String):Bool
    return arg.startsWith("--character=") || arg.startsWith("--character-clip=")
      || arg.startsWith("--character-hold=") || arg.startsWith("--character-display=")
      || arg.startsWith("--character-route=") || arg.startsWith("--character-facility-route=")
      || arg.startsWith("--character-reach=") || arg.startsWith("--character-reach-clip=")
      || arg == "--worker-demo=rack-to-table" || arg == "--worker-demo=gallery"
      || arg.startsWith("--worker-demo-step=") || arg == "--worker-demo-trace";

  public function usageSummary():String
    return "[--character=GLTF [--character-clip=NAME] [--character-hold=GLTF] "
      + "[--character-display=mesh|capsules|skeleton] "
      + "[--character-route=X,Y;X,Y;... | --character-facility-route=FROM,TO] "
      + "[--character-reach=X,Y,Z [--character-reach-clip=NAME]]] "
      + "[--worker-demo=rack-to-table|gallery [--worker-demo-step=N [--worker-demo-trace]]]";

  public function hasExplicitContent(args:Array<String>):Bool
    return args.contains("--worker-demo=rack-to-table") || args.contains("--worker-demo=gallery")
      || args.any(arg -> arg.startsWith("--character="));

  public function wantsContinuousFrames(_args:Array<String>, editor:Null<WorkbenchHost>):Bool
    return editor != null && hasCharacterPreview(editor);

  public function tryRunStandalone(args:Array<String>, host:LaunchHost):Null<Int> {
    if (args.contains("--worker-demo=gallery")) {
      runGallerySnapshot(args, host);
      return 0;
    }
    if (args.contains("--worker-demo=rack-to-table")) {
      runRackToTableSnapshot(args, host);
      return 0;
    }
    return null;
  }

  public function applyLaunchArgs(args:Array<String>, host:LaunchHost):Void {
    final editor = host.editor();
    for (arg in args) {
      if (arg.startsWith("--character=")) {
        final options = parseCharacterOptions(args);
        enableCharacterPreview(editor, arg.removePrefix("--character="), options);
        host.requestFrame();
      }
    }
    if (args.contains("--worker-demo=rack-to-table")) enableWorkerDemo(host, workerDemoSteps(args), true);
    if (args.contains("--worker-demo=gallery")) enableWorkerDemo(host, workerDemoSteps(args), true, WORKER_GALLERY);
  }

  /** Whether `host` currently has a transient animated character preview attached. */
  public static function hasCharacterPreview(host:WorkbenchHost):Bool
    return host.extensions.has(PREVIEW_KEY);

  /** Shows an animated glTF character walking around the origin; it is not saved. */
  public static function enableCharacterPreview(host:WorkbenchHost, path:String,
      ?options:CharacterPreviewOptions):Void {
    final sim = host.extensions.get(SIMULATION_KEY)
      ?? throw Exception("Character preview requires a registered HumanSimulationHost");
    releaseCharacterPreview(host);
    final preview = CharacterPreview(path, options?.clipName, options?.propPath,
      options?.display ?? HumanDisplay.Mesh, options?.route, options?.reachTarget, options?.reachClip);
    host.extensions.set(PREVIEW_KEY, CharacterPreviewSlot(preview));
    // A humanoid preview walks through the shared simulation as a person.
    sim.addParticipant(preview);
    host.invalidateView();
  }

  /** Releases and removes the active transient character preview on `host`, if any. */
  public static function releaseCharacterPreview(host:WorkbenchHost):Void {
    final slot = host.extensions.get(PREVIEW_KEY);
    if (slot == null) return;
    final sim = host.extensions.get(SIMULATION_KEY);
    sim?.removeParticipant(slot.preview);
    host.extensions.remove(PREVIEW_KEY);
  }

  /** Advances the active character preview on `scene`; returns true when a frame should be requested. */
  public static function advancePreview(host:WorkbenchHost, scene:SessionRuntimeGeometry):Bool {
    final slot = host.extensions.get(PREVIEW_KEY);
    if (slot == null) return false;
    slot.preview.advance(scene);
    return true;
  }

  /** Opens a saved worker example and steps or starts its simulation. */
  public static function enableWorkerDemo(host:LaunchHost, advanceTicks:Int = 0, realtime:Bool = false,
      document:String = WORKER_RACK_TO_TABLE):Void {
    if (advanceTicks < 0) throw "Worker demo ticks must be non-negative";
    host.openExampleDocument(RepositoryFiles.resolve(document));
    host.selectFirstObjectOfKind(HumanWorkerKind.KIND);
    host.rebuildAndRunSimulation(advanceTicks, realtime);
  }

  static function runGallerySnapshot(args:Array<String>, host:LaunchHost):Void {
    // Every worker of the gallery runs its job; the tick each finished at is kept, and the run stops when all have.
    enableWorkerDemo(host, 0, false, WORKER_GALLERY);
    final sim = host.editor().extensions.get(SIMULATION_KEY)
      ?? throw Exception("Worker demo requires a registered HumanSimulationHost");
    final members = sim.members();
    final ids = WorkforceSessionProvider.workerIds(members);
    final finished:Map<String, Int> = Map();
    for (tick in 0...workerDemoSteps(args)) {
      host.simulationStep();
      for (id in ids) {
        final worker = WorkforceSessionProvider.worker(members, id);
        if (!finished.exists(id) && worker != null && worker.currentJobDone()) finished.set(id, tick);
      }
      var all = true;
      for (id in ids) {
        if (!finished.exists(id)) all = false;
      }
      if (all) break;
    }
    final environment = host.environmentPoses();
    final workers:Array<{
      id:String,
      jobDone:Bool,
      doneAt:Null<Int>,
      jobFailure:Null<String>,
      part:Null<Array<Float>>
    }> = [];
    for (id in ids) {
      final worker = WorkforceSessionProvider.worker(members, id);
      final thing = [for (entry in environment) if (entry.id == id.replace("-worker", "-part")) entry];
      workers.push({
        id: id,
        jobDone: worker != null && worker.currentJobDone(),
        doneAt: finished.get(id),
        jobFailure: worker == null ? "missing" : worker.currentJobFailure(),
        part: thing.length == 0 ? null : thing[0].position
      });
    }
    println(Json.print(CanonicalJson.toJsonValue({workerDemo: "gallery", workers: workers})));
  }

  static function runRackToTableSnapshot(args:Array<String>, host:LaunchHost):Void {
    // With --worker-demo-trace the ticks are stepped one at a time and what the worker was doing is kept, so a
    // tool can pick the moments of a job (arriving, grasping, setting down) without guessing their times.
    final trace = args.contains("--worker-demo-trace");
    final ticks = workerDemoSteps(args);
    enableWorkerDemo(host, trace ? 0 : ticks, false);
    final sim = host.editor().extensions.get(SIMULATION_KEY)
      ?? throw Exception("Worker demo requires a registered HumanSimulationHost");
    final members = sim.members();
    final worker = WorkforceSessionProvider.worker(members, "worker-demo");
    final timeline:Array<{tick:Int, seconds:Float, step:Null<Int>, action:String, crouch:Float, walking:Bool}> = [];
    if (trace && worker != null) {
      var last = "";
      final timestep = host.simulationTimestep();
      for (tick in 0...ticks) {
        if (worker.currentJobDone()) break;
        host.simulationStep();
        final label = worker.currentActionLabel() + "/" + worker.currentStep();
        if (label == last) continue;
        last = label;
        timeline.push({
          tick: tick,
          seconds: tick * timestep,
          step: worker.currentStep(),
          action: worker.currentActionLabel(),
          crouch: worker.body.crouchAmount(),
          walking: worker.body.walker.isWalking()
        });
      }
    }
    final signals = WorkforceSessionProvider.signals(members, "worker-demo");
    final environment = host.environmentPoses();
    final part = [for (entry in environment) if (entry.id == "worker-demo-part") entry];
    println(Json.print(CanonicalJson.toJsonValue({
      workerDemo: "rack-to-table",
      timeline: timeline,
      jobDone: worker != null && worker.currentJobDone(),
      jobFailure: worker == null ? "missing worker" : worker.currentJobFailure(),
      part: part.length == 0 ? null : part[0].position,
      zones: signals?.zones ?? [],
      separation: signals?.separation?.get(host.primaryRobotId())
    })));
  }

  static function parseCharacterOptions(args:Array<String>):CharacterPreviewOptions {
    var clip:Null<String> = null;
    var hold:Null<String> = null;
    var display = HumanDisplay.Mesh;
    var route:Null<Array<Array<Float>>> = null;
    var facilityRoute = false;
    var reachTarget:Null<Array<Float>> = null;
    var reachClip:Null<String> = null;
    for (option in args) {
      if (option.startsWith("--character-clip=")) clip = option.removePrefix("--character-clip=");
      if (option.startsWith("--character-hold=")) hold = option.removePrefix("--character-hold=");
      if (option.startsWith("--character-display=")) {
        display = HumanDisplays.parse(option.removePrefix("--character-display="));
      }
      if (option.startsWith("--character-route=")) {
        if (facilityRoute) throw "--character-route cannot be combined with --character-facility-route";
        route = [for (point in option.removePrefix("--character-route=").split(";")) {
          final coordinates = point.split(",");
          if (coordinates.length != 2) throw "--character-route takes X,Y points separated by ;";
          [
            Float.parse(coordinates[0].trim()).unwrapOr(Math.NaN),
            Float.parse(coordinates[1].trim()).unwrapOr(Math.NaN)
          ];
        }];
      }
      if (option.startsWith("--character-facility-route=")) {
        if (route != null) throw "--character-facility-route cannot be combined with --character-route";
        final stations = option.removePrefix("--character-facility-route=").split(",");
        if (stations.length != 2) throw "--character-facility-route takes FROM,TO station IDs";
        route = FacilityRouteDemo.route(stations[0], stations[1]);
        facilityRoute = true;
      }
      if (option.startsWith("--character-reach=")) {
        final coordinates = option.removePrefix("--character-reach=").split(",");
        if (coordinates.length != 3) throw "--character-reach takes an X,Y,Z model-space target";
        reachTarget = [for (value in coordinates) Float.parse(value.trim()).unwrapOr(Math.NaN)];
      }
      if (option.startsWith("--character-reach-clip="))
        reachClip = option.removePrefix("--character-reach-clip=");
    }
    return {
      clipName: clip,
      propPath: hold,
      display: display,
      route: route,
      reachTarget: reachTarget,
      reachClip: reachClip
    };
  }

  static function workerDemoSteps(args:Array<String>):Int {
    for (arg in args) {
      if (arg.startsWith("--worker-demo-step=")) {
        final value = (switch Int.parse(arg.removePrefix("--worker-demo-step=").trim()) {
          case Ok(v): (v:Null<Int>);
          case Err(_): null;
        });
        if (value == null || value < 0 || value > 3600) throw "--worker-demo-step needs 0 to 3600 ticks";
        return value;
      }
    }
    return 0;
  }
}
