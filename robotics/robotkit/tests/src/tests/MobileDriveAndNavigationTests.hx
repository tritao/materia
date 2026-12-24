package tests;

import tests.RobotWorldTestSupport.runSuite;

/** Runs the mobile drive, navigation and drive plant test groups as one suite. */
class MobileDriveAndNavigationTests {
  public static function run():Int {
    return runSuite(() -> {
      MobileLayerTests.run();
      NavigationTests.run();
      MotionGuardAndGridPlanningTests.run();
      NavigatorTests.run();
      DrivePlantKinematicsTests.run();
    });
  }
}
