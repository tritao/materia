package tests;

import materia.robot.scenarios.HydraulicRuntimeTests;
import materia.robot.scenarios.PassiveJointRuntimeTests;
import materia.robot.scenarios.SimulationPoseResetTests;
import materia.robot.scenarios.WallFinishingScenarioTests;
import std.test.Shards;

/**
 * Entry point for the separate `robot/tests/mujoco` haxeon project (see
 * ARCHITECTURE.md "Simulated wall-finishing robot (M9)"): runs only the
 * MuJoCo-backend scenarios, collision-MuJoCo checks, and shared hydraulic process drives.
 */
class WallFinishingMuJoCoRunner {
  public static function main():Void {
    Shards.run([{name: "WallFinishingMuJoCo",
      run: () -> {
        SimulationPoseResetTests.run(1);
        final passiveAssertions = PassiveJointRuntimeTests.run(1);
        println('Passive MuJoCo runtime tests passed ($passiveAssertions assertions)');
        final strokeAssertions = HydraulicRuntimeTests.run(1);
        final pressureAssertions = HydraulicRuntimeTests.pressureLoss(1);
        println('Hydraulic MuJoCo runtime tests passed (${strokeAssertions + pressureAssertions} assertions)');
        PneumaticLoadCheckTests.run();
        println("Pneumatic load-check MuJoCo test passed");
        WallFinishingScenarioTests.runMuJoCo();
      }
    },
      {name: "PressFingerContactTests", run: PressFingerContactTests.main},
      {
        name: "CollisionMuJoCoTests",
        run: CollisionMuJoCoTests.main
      }]);
  }
}
