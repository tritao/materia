package app;

import TendingCell.TendingMissionChecks;
import app.ApplicationSimulation;
import app.MachineTendingProjectTests.TendingCheck;
import app.ProjectSourceSuite.ProjectSourceCase;

/** Save and reopen a generated project without persisting its mesh buffers. */
class ProjectSourceTests {
  public static function main():Int {
    if (std.process.Environment.arguments().indexOf("--project-command-fixture") >= 0)
      return ProjectCommandTests.child();
    var code = checks();
    // No worker may still be planning when the process exits: the native library's destructors would run under it.
    var planning = motionkit.robot.ProgramPlanner.active();
    if (planning > 0) println('$planning program planners still planning at the end; waiting for them');
    var running = motionkit.robot.ProgramPlanner.shutdown();
    if (running != 0) throw 'The process is ending with $running program planners still running';
    return code;
  }

  static function checks():Int {
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/cadkit/examples/modeling/materia.project.toml").isOk()) {
      var parent = ({var _p = std.fs.Path.of(root).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == root || parent.length == 0) throw "Could not locate Materia repository";
      root = parent;
    }
    std.fs.Files.setWorkingDirectory(root).unwrap();
    return ProjectSourceSuite.run(root, cases());
  }

  /** Every project-source case: the default suite in order, then focused variants and groups. */
  static function cases():Array<ProjectSourceCase> {
    var suite = ProjectSourceCase.suite, focused = ProjectSourceCase.focused, group = ProjectSourceCase.group;
    return [suite("core", CoreProjectSourceTests.checkCore),
      suite("bending-controllers", MatesAndPressBrakeProjectTests.checkBendingControllers),
      suite("bending-stock", MatesAndPressBrakeProjectTests.checkBendingStock),
      suite("bending-handling", MatesAndPressBrakeProjectTests.checkBendingHandling),
      suite("press-brake", MatesAndPressBrakeProjectTests.checkPressBrake), suite("press-controller",
      MatesAndPressBrakeProjectTests.checkPressController), suite("sheet-press",
      root -> PressBrakeSimulationChecks.run(root, true)),
      suite("press-extraction", root -> PressBrakeSimulationChecks.run(root, false, true)),
      suite("sheet-extraction", root -> PressBrakeSimulationChecks.run(root, true, true)),
      suite("screwdriver-simulation",
      _ -> ScrewdriverSimulationTests.run()), suite("screwdriver-equipment",
      ScrewdrivingProjectTests.checkScrewdrivingEquipment), suite("screwdriver-cad",
      root -> ScrewdrivingProjectTests.checkScrewdrivingOne(root)), suite("screwdriver-virtual",
      root -> ScrewdrivingProjectTests.checkScrewdrivingOne(root, true)), suite("screwdriver-assembly",
      root -> ScrewdrivingProjectTests.checkScrewdrivingAssembly(root)),
      focused("screwdriver-assembly-deterministic-damaged",
      root -> ScrewdrivingProjectTests.checkScrewdrivingAssembly(root, ApplicationSimulation.DETERMINISTIC, true)),
      suite("screwdriver-required",
      RequiredFasteningTests.run), suite("robot-recovery",
      RobotOnlyRecoveryTests.run), focused("screwdriver-pick-place",
      PickPlaceFastenTests.run), suite("screwdriver-registration",
      ScrewdrivingProjectTests.checkScrewdriverTouchRegistration), suite("screwdriver-feeder",
      ScrewdrivingProjectTests.checkScrewFeeder), suite("screwdriver-blow-feed",
      ScrewdrivingProjectTests.checkBlowFeed), suite("screwdriver-force-search",
      ScrewdrivingProjectTests.checkScrewEntrySearch), suite("screwdriver-physical-thread",
      ScrewdrivingProjectTests.checkScrewPhysicalThread), suite("screwdriver-staged",
      ScrewdrivingProjectTests.checkScrewdrivingStaged), suite("screwdriver-loss",
      ScrewdrivingProjectTests.checkScrewdrivingLoss),
      suite("press-brake-cell", MatesAndPressBrakeProjectTests.checkPressBrakeCell),
      suite("press-brake-clamp-regrip", root -> BendingCellTests.run(root, "p1-clamp-regrip")),
      suite("press-brake-p2", root -> BendingCellTests.run(root, "p2")),
      suite("press-brake-p3", root -> BendingCellTests.run(root, "p3")),
      suite("press-brake-p4", root -> BendingCellTests.run(root, "p4")),
      suite("arm",
      ManipulatorProjectTests.checkRobotArm), suite("gripper",
      MachineTendingProjectTests.checkParallelGripperMission), suite("cobot",
      root -> ManipulatorProjectTests.checkCobotArms(root)), suite("gantry",
      root -> ManipulatorProjectTests.checkGantryPicker(root)), suite("gantry-yaw",
      root -> ManipulatorProjectTests.checkGantryPicker(root, true)), suite("gantry-welder",
      WelderProjectTests.checkGantryWelder), suite("track-arm",
      ManipulatorProjectTests.checkTrackArm), suite("overhead-arm",
      OverheadArmTests.run), suite("clearance", root -> {
        ManipulatorProjectTests.checkJointSceneClearance(root);
        ManipulatorProjectTests.checkHeldJointSceneClearance(root);
        ManipulatorProjectTests.checkHeldJointSceneClearance(root, true);
      }), suite("welder",
        WelderProjectTests.checkRobotWelder), suite("mates", MatesAndPressBrakeProjectTests.checkMates),
        suite("flexspline-hobber", MachiningProjectTests.checkFlexsplineHobber),
        suite("flexspline-hobber-interactive",
        root -> MachiningProjectTests.checkHobberInteractive(root)), suite("flexspline-hobber-loading",
        root -> MachiningProjectTests.checkHobberInteractive(root, true)), suite("bench-mill",
        root -> MachiningProjectTests.checkBenchMill(root)), focused("bench-mill-fine",
        root -> MachiningProjectTests.checkBenchMill(root, 0.005)), focused("drill-tap",
        root -> MachiningProjectTests.checkDrillTap(root)), suite("enclosed-mill",
        MachiningProjectTests.checkEnclosedMillProject), suite("vise-poses", MachiningProjectTests.checkVisePoses),
        suite("router-device-home",
        MachiningProjectTests.checkVirtualRouterHoming), suite("cell",
        MachineTendingProjectTests.checkTendingControllers), suite("interface",
        root -> MachineTendingProjectTests.checkTendingRobotInterface(root)), focused("interface-estop",
        root -> MachineTendingProjectTests.checkTendingRobotInterface(root, true)), suite("tending",
        root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Production)), suite("tending-offset",
        root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.OffsetTrays)), suite("tending-faults",
        MachineTendingProjectTests.checkTendingFaults), suite("sheet-router",
        MachiningProjectTests.checkSheetRouter), suite("cnc-router",
        root -> MachiningProjectTests.checkCncRouter(root)), suite("belts",
        MachiningProjectTests.checkBeltRouter), suite("corexy",
        PrinterProjectTests.checkCoreXyPlotter), suite("printer-project",
        PrinterProjectTests.checkPrinter), suite("printer-stiffness",
        PrinterProjectTests.checkPrinterStiffness),
        // The short cube's ideal print, then SmallTab and the short cube on MuJoCo against their ideal prints (RF3).
        suite("printer-cube-short-physical",
        root -> PrinterProjectTests.checkPrinterPhysical(root,
        PrinterProjectTests.checkPrinterCube(root, "cube-short", 4.0, true))), suite("printer-shaping",
        PrinterProjectTests.checkPrinterShaping), suite("printer-mirror",
        PrinterProjectTests.checkPrinterMirror), suite("printer-frame",
        PrinterProjectTests.checkPrinterFrame), suite("mobile-base",
        MobileBaseProjectTests.checkMobileBase), suite("mobile-mission",
        MobileBaseProjectTests.checkMobileMission), suite("mobile-obstacle",
        MobileBaseProjectTests.checkMobileObstacle), suite("overlay-edge",
        _ -> MobileBaseProjectTests.checkMissionOverlayEdge()), suite("controls",
        MachiningProjectTests.checkCncControls), suite("background",
        CoreProjectSourceTests.checkBackgroundLaunch), focused("mobile-welder-registration-boundary",
        root -> MobileWelderTests.runRegistration(root, true)), focused("mobile-welder-registration-boundary-mujoco",
        root -> MobileWelderTests.runRegistration(root, true, false, ApplicationSimulation.MUJOCO)),
        focused("mobile-welder-registration",
        root -> MobileWelderTests.runRegistration(root)), focused("mobile-welder-voltage-cutoff",
        root -> MobileWelderTests.runRegistration(root, false, true)), focused("mobile-welder-wire-clearance",
        MobileWelderTests.runWireClearance), focused("mobile-welder-frames",
        MobileWelderTests.runFrames), focused("mobile-welder-mission",
        root -> MobileWelderTests.runMission(root)), focused("mobile-welder-mission-mujoco",
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.MUJOCO)), focused("mobile-welder-energy",
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.MUJOCO, true)),
        focused("mobile-welder-energy-test-backend",
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.DETERMINISTIC, true)),
        focused("mobile-welder-joint-handoff",
        MobileWelderTests.runJointHandoff), focused("mobile-welder",
        MobileWelderTests.run), focused("project-command",
        _ -> ProjectCommandTests.run()), focused("laser-source",
        root -> LaserSourceTests.run(root)), focused("laser-weld",
        root -> LaserSourceTests.run(root)), focused("printer-cube",
        root -> PrinterProjectTests.checkPrinterCube(root, "cube", 20.0, false)), focused("printer-cube-short",
        root -> PrinterProjectTests.checkPrinterCube(root, "cube-short", 4.0, true)), focused("printer-sag",
        PrinterProjectTests.checkPrinterSag), focused("printer-physical",
        root -> PrinterProjectTests.checkPrinterTab(root,
        ApplicationSimulation.MUJOCO,
        PrinterProjectTests.checkPrinterTab(root, ApplicationSimulation.DETERMINISTIC))), focused("track-weld",
        root -> WelderProjectTests.checkWholeWeldment(root, ApplicationSimulation.MUJOCO, "track MuJoCo", "track-arm")),
        focused("gantry-starts", root -> {
      ManipulatorProjectTests.checkGantryPicker(root,
        false,
        false,
        "far");
      ManipulatorProjectTests.checkGantryPicker(root, false, false, "unreferenced");
    }), focused("gantry-realtime", root -> ManipulatorProjectTests.checkGantryPicker(root, false, true)),
      focused("cobot-analytic",
      ManipulatorProjectTests.checkCobotAnalytic), focused("arm-analytic",
      ManipulatorProjectTests.checkRobotArmAnalytic), focused("gantry-analytic",
      ManipulatorProjectTests.checkCartesianAnalyticExamples), focused("welder-whole", root -> {
      WelderProjectTests.checkWholeWeldment(root,
        ApplicationSimulation.MUJOCO,
        "MuJoCo");
      WelderProjectTests.checkWholeWeldment(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    }), focused("cobot850", root -> ManipulatorProjectTests.checkCobotArms(root, [850])),
      focused("brake", MachiningProjectTests.checkMillBrakeProject),
      focused("rapid-drive-limits", _ -> RapidDriveLimitTests.run()), focused("gouge-depth",
      _ -> GougeDepthEvidence.controls()), focused("tending-plan",
      _ -> TendingCyclePlan.TendingCyclePlanChecks.run()), focused("tending-mission",
      _ -> TendingMissionChecks.run()), focused("tending-door-stop", TendingDoorStopTests.run),
      focused("tending-vision-frame", TendingVisionFrameTests.run), focused("tending-zone-planning",
      TendingZonePlanningTests.run), focused("tending-route",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Route)),
      focused("tending-realtime-route",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.RealtimeRoute)),
      focused("tending-performance",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Performance)),
      focused("tending-interactive",
      MachineTendingProjectTests.checkTendingInteractive), focused("tending-reach",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Reach)), focused("tending-vise",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Vise)), focused("tending-exchange",
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Exchange)), focused("identity",
      MachiningProjectTests.checkEnclosedCabinetIdentity), focused("clearance-retained",
      root -> ManipulatorProjectTests.checkHeldJointSceneClearance(root, true)), focused("welder-plate",
      WelderProjectTests.checkFarPlateWeld), focused("welder-air",
      WelderProjectTests.checkWeldInTheAir), focused("welder-quality",
      WelderProjectTests.checkWeldQualities), focused("welder-seam", root -> {
      WelderProjectTests.checkRobotWelderOn(root,
        ApplicationSimulation.MUJOCO,
        "MuJoCo");
      WelderProjectTests.checkRobotWelderOn(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    }), group("mill", ["bench-mill", "enclosed-mill", "interface"]), group("printer",
      [
        "printer-stiffness",
        "printer-project",
        "printer-shaping",
        "printer-mirror",
        "printer-frame"
      ]), group("mobile",
      [
        "mobile-base",
        "mobile-mission",
        "mobile-obstacle",
        "overlay-edge"
      ]), group("router",
      [
        "cnc-router",
        "belts"
      ]), group("screwdriver-process",
      [
        "screwdriver-simulation",
        "screwdriver-equipment"
      ]), group("screwdriver",
      [
        "screwdriver-simulation",
        "screwdriver-equipment",
        "screwdriver-cad",
        "screwdriver-virtual",
        "screwdriver-assembly",
        "screwdriver-required",
        "screwdriver-pick-place",
        "screwdriver-registration",
        "screwdriver-feeder",
        "screwdriver-blow-feed",
        "screwdriver-force-search",
        "screwdriver-physical-thread",
        "screwdriver-staged",
        "screwdriver-loss"
      ])].concat(PickPlaceFastenTests.matrixCases());
  }
}
