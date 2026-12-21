package tests;

import std.test.Shards;

/**
 * Entry point for the separate `robotkit/tests/mujoco` haxeon project (see
 * ARCHITECTURE.md "Simulated wall-finishing robot (M9)"): runs only the
 * MuJoCo-backend scenarios, collision-MuJoCo checks, and shared hydraulic process drives.
 */
class WallFinishingMuJoCoRunner {
  public static function main():Void {
    Shards.run([{name: "WallFinishingMuJoCo",
      run: () -> {
        SimulationPoseResetTests.run(1);
        var passiveAssertions = PassiveJointRuntimeTests.run(1);
        Sys.println('Passive MuJoCo runtime tests passed ($passiveAssertions assertions)');
        var contactAssertions = PressFingerContactTests.run();
        Sys.println('Press finger contact tests passed ($contactAssertions assertions)');
        var strokeAssertions = HydraulicRuntimeTests.run(1);
        var pressureAssertions = HydraulicRuntimeTests.pressureLoss(1);
        Sys.println('Hydraulic MuJoCo runtime tests passed (${strokeAssertions + pressureAssertions} assertions)');
        RobotWorldTests.testPneumaticLoadChecksMuJoCo();
        Sys.println("Pneumatic load-check MuJoCo test passed");
        WallFinishingScenarioTests.runMuJoCo();
      }
    },
      {name: "CollisionMuJoCoTests", run: CollisionMuJoCoTests.main}]);
  }
}
