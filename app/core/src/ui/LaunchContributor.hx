package app.core.ui;

import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.platform.event.EventPump;
import std.collections.ReadonlyArray;

/** Environment object pose entry exposed to headless launch snapshot contributors. */
typedef LaunchEnvironmentPose = {
  final id:String;
  final position:Array<Float>;
}

/**
 * Narrow editor and runtime bridge exposed to domain `LaunchContributor`s during headless snapshots
 * and interactive startup without coupling `app-core` to upper domain kits.
 */
interface LaunchHost {
  public function editor():WorkbenchHost;
  public function events():Null<EventPump>;
  public function requestFrame():Void;
  public function openExampleDocument(path:String):Void;
  public function selectFirstObjectOfKind(kind:String):Void;
  public function rebuildAndRunSimulation(advanceTicks:Int, realtime:Bool):Void;
  public function simulationStep():Void;
  public function simulationTimestep():Float;
  public function environmentPoses():Array<LaunchEnvironmentPose>;
  public function primaryRobotId():String;
  public function toggleSketchSlice():Void;
}

/**
 * Domain-contributed CLI flags, usage summaries, headless snapshot modes, and post-editor launch
 * hooks plugged into `EditorLauncher` without coupling `app` to domain demo/remote implementations.
 */
interface LaunchContributor {
  public function id():String;

  /** Whether this contributor recognizes and owns CLI argument `arg`. */
  public function ownsArgument(_arg:String):Bool return false;

  /** Optional usage summary fragment appended to `materia` CLI usage text. */
  public function usageSummary():String return "";

  /** Validates contributor-owned CLI flags; return `false` (after printing diagnostic) to abort launch. */
  public function validateArgs(_args:Array<String>):Bool return true;

  /** Whether contributor-owned flags select explicit content (suppressing the Start page). */
  public function hasExplicitContent(_args:Array<String>):Bool return false;

  /** Whether contributor-owned flags or active runtime state require continuous frame rendering. */
  public function wantsContinuousFrames(_args:Array<String>, _editor:Null<WorkbenchHost>):Bool return false;

  /** Runs a standalone / headless `--snapshot` mode; return an exit code or `null` to continue launch. */
  public function tryRunStandalone(_args:Array<String>, _host:LaunchHost):Null<Int> return null;

  /** Applies contributor-owned CLI flags after editor creation (demos, previews, remote connections). */
  public function applyLaunchArgs(_args:Array<String>, _host:LaunchHost):Void {}
}

/**
 * Registry of `LaunchContributor`s plus process-wide defaults installed by the composition root at
 * startup (mirroring `SceneRenderContributors`).
 */
class LaunchContributors {
  @:processWide("default launch contributors registered at startup on the editor's thread")
  static var defaultContributors:Array<LaunchContributor> = [];

  final contributors:Array<LaunchContributor> = [];

  public function new(?initial:ReadonlyArray<LaunchContributor>) {
    if (initial != null) {
      for (contributor in initial) contributors.push(contributor);
    }
  }

  /** Register a default contributor included in every `createWithDefaults()` registry (idempotent by id). */
  public static function registerDefault(contributor:LaunchContributor):Void {
    final id = contributor.id();
    if (id == "") throw Exception("Launch contributor id must be non-empty");
    if (defaultContributors.exists(existing -> existing.id() == id)) return;
    defaultContributors = defaultContributors.concat([contributor]);
  }

  /** Unregister a default contributor by id; returns true if removed. */
  public static function unregisterDefault(id:String):Bool {
    if (!defaultContributors.exists(existing -> existing.id() == id)) return false;
    defaultContributors = [for (existing in defaultContributors) if (existing.id() != id) existing];
    return true;
  }

  /** Clear all process-wide default contributors (primarily for tests). */
  public static function resetDefaults():Void defaultContributors = [];

  /** Default contributors currently registered process-wide. */
  public static function defaults():ReadonlyArray<LaunchContributor> return defaultContributors;

  /** Create a new registry seeded with the current process-wide defaults. */
  public static function createWithDefaults():LaunchContributors return LaunchContributors(defaultContributors);

  /** Register a contributor on this registry; rejects empty or duplicate ids. */
  public function register(contributor:LaunchContributor):Void {
    final id = contributor.id();
    if (id == "") throw Exception("Launch contributor id must be non-empty");
    if (contributors.exists(existing -> existing.id() == id))
      throw Exception('Duplicate launch contributor "$id"');
    contributors.push(contributor);
  }

  /** Remove a contributor by id; returns true if found and removed. */
  public function unregister(id:String):Bool {
    for (index in 0...contributors.length) {
      if (contributors[index].id() == id) {
        contributors.splice(index, 1);
        return true;
      }
    }
    return false;
  }

  public function find(id:String):Null<LaunchContributor> {
    for (contributor in contributors) {
      if (contributor.id() == id) return contributor;
    }
    return null;
  }

  public function all():ReadonlyArray<LaunchContributor> return contributors;

  public function ownsArgument(arg:String):Bool {
    for (contributor in contributors) {
      if (contributor.ownsArgument(arg)) return true;
    }
    return false;
  }

  public function usageSummaries():Array<String> {
    final result:Array<String> = [];
    for (contributor in contributors) {
      final summary = contributor.usageSummary();
      if (summary != "") result.push(summary);
    }
    return result;
  }

  public function validateAll(args:Array<String>):Bool {
    for (contributor in contributors) {
      if (!contributor.validateArgs(args)) return false;
    }
    return true;
  }

  public function hasExplicitContent(args:Array<String>):Bool {
    for (contributor in contributors) {
      if (contributor.hasExplicitContent(args)) return true;
    }
    return false;
  }

  public function wantsContinuousFrames(args:Array<String>, editor:Null<WorkbenchHost>):Bool {
    for (contributor in contributors) {
      if (contributor.wantsContinuousFrames(args, editor)) return true;
    }
    return false;
  }

  public function tryRunStandalone(args:Array<String>, host:LaunchHost):Null<Int> {
    for (contributor in contributors) {
      final code = contributor.tryRunStandalone(args, host);
      if (code != null) return code;
    }
    return null;
  }

  public function applyAll(args:Array<String>, host:LaunchHost):Void {
    for (contributor in contributors) contributor.applyLaunchArgs(args, host);
  }
}
