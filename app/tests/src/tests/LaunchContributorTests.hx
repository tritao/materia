package tests;

import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchEnvironmentPose;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.workbench.Workbench.WorkbenchHost;
import app.workbench.BuiltinWorkbenches;
import cadkit.ui.SketchLaunchContributor;
import haxeon.platform.event.EventPump;
import humankit.ui.HumanLaunchContributor;
import simkit.ui.RobotLaunchContributor;

/** Verifies `LaunchContributor` argument ownership, standalone dispatch, validation, and registry reset. */
class LaunchContributorTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function refused(action:() -> Void):Bool {
    try action() catch (_:Exception) return true;
    return false;
  }

  public static function run():Void {
    BuiltinWorkbenches.ensureFactoriesInstalled();
    final defaults = LaunchContributors.createWithDefaults();
    check(defaults.find(SketchLaunchContributor.ID) != null, "SketchLaunchContributor missing");
    check(defaults.find(RobotLaunchContributor.ID) != null, "RobotLaunchContributor missing");
    check(defaults.find(HumanLaunchContributor.ID) != null, "HumanLaunchContributor missing");

    // Default contributors recognize all domain CLI flags and report usage fragments.
    check(defaults.ownsArgument("--sketch-demo") && defaults.ownsArgument("--sketch-demo=slice"),
      "Sketch flags should be owned");
    check(defaults.ownsArgument("--robot=127.0.0.1:9000"), "Robot flag should be owned");
    check(defaults.ownsArgument("--character=worker.glb")
      && defaults.ownsArgument("--character-facility-route=a,b")
      && defaults.ownsArgument("--worker-demo=rack-to-table")
      && defaults.ownsArgument("--worker-demo=gallery")
      && defaults.ownsArgument("--worker-demo-step=10")
      && defaults.ownsArgument("--worker-demo-trace"),
      "Human/worker flags should be owned");
    check(!defaults.ownsArgument("--unknown-flag"), "Unknown flag must not be owned");
    check(defaults.usageSummaries().length >= 3, "Expected usage summaries from default contributors");

    // Explicit content and continuous-frame flags route through contributors.
    check(defaults.hasExplicitContent(["--character=worker.glb"]), "Character flag should mark explicit content");
    check(defaults.hasExplicitContent(["--worker-demo=gallery"]), "Worker demo flag should mark explicit content");
    check(!defaults.hasExplicitContent(["--sketch-demo"]), "Sketch demo flag should match previous explicit rules");
    check(defaults.wantsContinuousFrames(["--robot=localhost:7777"], null),
      "Robot endpoint should request continuous frames");
    check(!defaults.validateAll(["--robot=bad-endpoint"]), "Invalid --robot endpoint should fail validation");
    check(defaults.validateAll(["--robot=127.0.0.1:9000"]), "Valid --robot endpoint should pass validation");

    // Isolated registry registration, duplicate/empty rejection, standalone dispatch, and reset.
    final custom = LaunchContributors();
    final first = FakeContributor("test.first", "--alpha", 42);
    final second = FakeContributor("test.second", "--beta", 7);
    check(refused(() -> custom.register(FakeContributor("", "--empty", 1))), "Empty contributor id should fail");
    custom.register(first);
    check(refused(() -> custom.register(FakeContributor("test.first", "--dup", 2))),
      "Duplicate contributor id should fail");
    custom.register(second);
    check(custom.ownsArgument("--alpha") && custom.ownsArgument("--beta") && !custom.ownsArgument("--gamma"),
      "Custom flag ownership mismatch");
    final host = DummyLaunchHost();
    check(custom.tryRunStandalone(["--beta"], host) == 7, "Standalone dispatch should return contributor exit code");
    check(custom.tryRunStandalone(["--none"], host) == null, "Unmatched standalone args should return null");
    custom.applyAll(["--alpha"], host);
    check(first.appliedCount == 1 && second.appliedCount == 0, "applyAll should invoke registered contributors");
    check(custom.unregister("test.second") && !custom.unregister("test.second"),
      "unregister should return true once");
    check(!custom.ownsArgument("--beta"), "Unregistered contributor should stop owning flags");

    // Process-wide default registration/unregistration and reset preserve installed defaults.
    final savedDefaults = [for (c in LaunchContributors.defaults()) c];
    {
      defer {
        LaunchContributors.resetDefaults();
        for (c in savedDefaults) LaunchContributors.registerDefault(c);
      }
      final extra = FakeContributor("test.extra", "--extra", 9);
      LaunchContributors.registerDefault(extra);
      check(LaunchContributors.createWithDefaults().ownsArgument("--extra"),
        "Default registration should appear in subsequent createWithDefaults()");
      check(LaunchContributors.unregisterDefault("test.extra"), "Default contributor should unregister");
      LaunchContributors.resetDefaults();
      check(LaunchContributors.defaults().length == 0, "resetDefaults should clear default registry");
    }
    check(LaunchContributors.defaults().length == savedDefaults.length, "Default contributors should be restored");
  }
}

private class FakeContributor implements LaunchContributor {
  public var appliedCount:Int = 0;

  public function new(final contributorId:String, final flag:String, final exitCode:Int) {}

  public function id():String return contributorId;

  public function ownsArgument(arg:String):Bool return arg == flag;

  public function usageSummary():String return '[$flag]';

  public function tryRunStandalone(args:Array<String>, _host:LaunchHost):Null<Int>
    return args.contains(flag) ? exitCode : null;

  public function applyLaunchArgs(args:Array<String>, _host:LaunchHost):Void {
    if (args.contains(flag)) appliedCount++;
  }
}

private class DummyLaunchHost implements LaunchHost {
  public function new() {}

  public function editor():WorkbenchHost throw Exception("Unused in LaunchContributorTests");
  public function events():Null<EventPump> return null;
  public function requestFrame():Void {}
  public function openExampleDocument(_path:String):Void {}
  public function selectFirstObjectOfKind(_kind:String):Void {}
  public function rebuildAndRunSimulation(_advanceTicks:Int, _realtime:Bool):Void {}
  public function simulationStep():Void {}
  public function simulationTimestep():Float return 0.01;
  public function environmentPoses():Array<LaunchEnvironmentPose> return [];
  public function primaryRobotId():String return "";
  public function toggleSketchSlice():Void {}
}
