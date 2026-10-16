/** Focused shared screwdriver regressions, including controller ownership. */
class ScrewdrivingTests {
  public static function main():Void {
    ScrewdriverProcessTests.run();ScrewdrivingMissionTests.run();
    ScrewFinalPassTests.run();ScrewRecoveryTests.run();
    ControllerWiringTests.run();FasteningTests.run();
    Sys.println("Shared screwdriver process, mission, final pass, recovery, wiring and fastening checks passed.");
  }
}
