package app;

import TendingCell.TendingMissionChecks;
import app.MachineTendingProjectTests.TendingCheck;
import app.ProjectSourceSuite.ProjectSourceCase;
import materia.machine.sim.ui.ApplicationSimulation;
import materia.sim.SimulationFidelity;
import materia.sim.SimulationRequirement;

/** Save and reopen a generated project without persisting its mesh buffers. */
class ProjectSourceTests {
  public static function main():Int {
    app.desktop.BuiltinWorkbenches.install();
    if (std.process.Environment.arguments().contains("--project-command-fixture"))
      return ProjectCommandTests.child();
    final code = checks();
    // No worker may still be planning when the process exits: the native library's destructors would run under it.
    final planning = materia.motion.robot.ProgramPlanner.active();
    if (planning > 0) println('$planning program planners still planning at the end; waiting for them');
    final running = materia.motion.robot.ProgramPlanner.shutdown();
    if (running != 0) throw 'The process is ending with $running program planners still running';
    return code;
  }

  static function checks():Int {
    materia.machine.artifacts.MachineJobs.register();
    var root = std.fs.Files.workingDirectory().toString();
    while (!std.fs.Files.metadata(root + "/cad/examples/modeling/materia.project.hxon").isOk()) {
      final parent = ({final _p = std.fs.Path.of(root).parent();
      _p?.toString() ?? "";
      });
      if (parent == root || parent == "") throw "Could not locate Materia repository";
      root = parent;
    }
    std.fs.Files.setWorkingDirectory(root).unwrap();
    return ProjectSourceSuite.run(root, cases());
  }

  /** Every project-source case: the default suite in order, then focused variants and groups. */
  static function cases():Array<ProjectSourceCase> {
    final suite = ProjectSourceCase.suite;
    final focused = ProjectSourceCase.focused;
    final group = ProjectSourceCase.group;
    final model = SimulationRequirement.Model;
    final physical = SimulationRequirement.AtLeast(SimulationFidelity.Physical, false);
    final mixed = SimulationRequirement.AtLeast(SimulationFidelity.Physical, true);
    final diagnostic = SimulationRequirement.AtLeast(SimulationFidelity.Test, false);
    final kinematic = SimulationRequirement.AtLeast(SimulationFidelity.Kinematic, false);
    final ideal = SimulationRequirement.AtLeast(SimulationFidelity.Ideal, false);
    // Existing diagnostic backend filters declare Test explicitly; they cannot
    // turn a Test-only debugging run into reported Physical acceptance.
    final registrationLevel = std.process.Environment.variable("PROJECT_SOURCE_DETERMINISTIC_ONLY") == "1"
      ? diagnostic : mixed;
    final feederLevel = std.process.Environment.variable("PROJECT_SOURCE_FEEDER_BACKEND") == "deterministic"
      ? diagnostic : mixed;
    final pickPlaceLevel = std.process.Environment.variable("PICK_PLACE_BACKEND") == "0" ? diagnostic : mixed;
    return [suite("ideal-contact", ideal, _ -> IdealContactAcceptanceTests.run()),
      suite("cross-level-geometry", kinematic, _ -> CrossLevelGeometryTests.run()),
      suite("printer-preview", kinematic, root -> PrinterPreviewAcceptanceTests.run(root)),
      focused("printer-cube-kinematic", kinematic, root -> KinematicCubeAcceptanceTests.run(root)),
      suite("kinematic-stock", kinematic, _ -> KinematicReplayGeometryTests.main()),
      suite("core", mixed, CoreProjectSourceTests.checkCore),
      suite("bending-controllers", physical, PressBrakeProjectTests.checkBendingControllers),
      suite("bending-stock", physical, PressBrakeProjectTests.checkBendingStock),
      suite("bending-handling", physical, PressBrakeProjectTests.checkBendingHandling),
      suite("press-brake", physical, PressBrakeProjectTests.checkPressBrake),
      suite("press-controller", physical, PressBrakeProjectTests.checkPressController),
      suite("sheet-press", physical, root -> PressBrakeSimulationChecks.run(root, true)),
      suite("press-extraction", physical, root -> PressBrakeSimulationChecks.run(root, false, true)),
      suite("sheet-extraction", physical, root -> PressBrakeSimulationChecks.run(root, true, true)),
      focused("bending-stroke", physical, _ -> BendingStrokeTests.run()),
      suite("screwdriver-simulation", mixed, _ -> ScrewdriverSimulationTests.run()),
      suite("screwdriver-equipment", mixed, ScrewdrivingProjectTests.checkScrewdrivingEquipment),
      suite("screwdriver-cad", mixed, root -> ScrewdrivingProjectTests.checkScrewdrivingOne(root)),
      suite("screwdriver-virtual", mixed, root -> ScrewdrivingProjectTests.checkScrewdrivingOne(root, true)),
      suite("screwdriver-assembly", mixed, root -> ScrewdrivingProjectTests.checkScrewdrivingAssembly(root)),
      focused("screwdriver-assembly-deterministic",
      diagnostic,
      root -> ScrewdrivingProjectTests.checkScrewdrivingAssembly(root, ApplicationSimulation.DETERMINISTIC, false)),
      focused("screwdriver-assembly-deterministic-damaged",
      diagnostic,
      root -> ScrewdrivingProjectTests.checkScrewdrivingAssembly(root, ApplicationSimulation.DETERMINISTIC, true)),
      suite("screwdriver-required", mixed, RequiredFasteningTests.run),
      suite("robot-recovery", mixed, RobotOnlyRecoveryTests.run),
      focused("screwdriver-pick-place", pickPlaceLevel, PickPlaceFastenTests.run),
      suite("screwdriver-registration", registrationLevel, ScrewdrivingProjectTests.checkScrewdriverTouchRegistration),
      suite("screwdriver-feeder", feederLevel, ScrewdrivingProjectTests.checkScrewFeeder),
      suite("screwdriver-blow-feed", mixed, ScrewdrivingProjectTests.checkBlowFeed),
      suite("screwdriver-force-search", physical, ScrewdrivingProjectTests.checkScrewEntrySearch),
      suite("screwdriver-physical-thread", physical, ScrewdrivingProjectTests.checkScrewPhysicalThread),
      suite("screwdriver-staged", mixed, ScrewdrivingProjectTests.checkScrewdrivingStaged),
      suite("screwdriver-loss", mixed, ScrewdrivingProjectTests.checkScrewdrivingLoss),
      suite("press-brake-cell", physical, PressBrakeProjectTests.checkPressBrakeCell),
      suite("press-brake-clamp-regrip", physical, root -> BendingCellTests.run(root, "p1-clamp-regrip")),
      suite("press-brake-p2", physical, root -> BendingCellTests.run(root, "p2")),
      suite("press-brake-p3", physical, root -> BendingCellTests.run(root, "p3")),
      suite("press-brake-p4", physical, root -> BendingCellTests.run(root, "p4")),
      suite("arm", physical, ManipulatorProjectTests.checkRobotArm),
      suite("gripper", physical, MachineTendingProjectTests.checkParallelGripperMission),
      suite("cobot", physical, root -> ManipulatorProjectTests.checkCobotArms(root)),
      suite("gantry", physical, root -> ManipulatorProjectTests.checkGantryPicker(root)),
      suite("gantry-yaw", physical, root -> ManipulatorProjectTests.checkGantryPicker(root, true)),
      suite("gantry-welder", physical, WelderProjectTests.checkGantryWelder),
      suite("track-arm", physical, ManipulatorProjectTests.checkTrackArm),
      suite("overhead-arm", physical, OverheadArmTests.run),
      suite("clearance", physical, root -> {
        ManipulatorProjectTests.checkJointSceneClearance(root);
        ManipulatorProjectTests.checkHeldJointSceneClearance(root);
        ManipulatorProjectTests.checkHeldJointSceneClearance(root, true);
      }),
        suite("welder", mixed, WelderProjectTests.checkRobotWelder),
        suite("mates", model, MatesProjectTests.checkMates),
        suite("flexspline-hobber", physical, MachiningProjectTests.checkFlexsplineHobber),
        suite("flexspline-hobber-interactive", physical, root -> MachiningProjectTests.checkHobberInteractive(root)),
        suite("flexspline-hobber-loading", physical, root -> MachiningProjectTests.checkHobberInteractive(root, true)),
        suite("bench-mill", physical, root -> MachiningProjectTests.checkBenchMill(root)),
        focused("bench-mill-fine", physical, root -> MachiningProjectTests.checkBenchMill(root, 0.005)),
        focused("drill-tap", physical, root -> MachiningProjectTests.checkDrillTap(root)),
        suite("enclosed-mill", physical, MachiningProjectTests.checkEnclosedMillProject),
        suite("vise-poses", physical, MachiningProjectTests.checkVisePoses),
        suite("router-device-home", diagnostic, MachiningProjectTests.checkVirtualRouterHoming),
        suite("cell", physical, MachineTendingProjectTests.checkTendingControllers),
        suite("interface", physical, root -> MachineTendingProjectTests.checkTendingRobotInterface(root)),
        focused("interface-estop", physical, root -> MachineTendingProjectTests.checkTendingRobotInterface(root, true)),
        suite("tending", physical,
        root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Production)),
        suite("tending-offset",
        physical,
        root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.OffsetTrays)),
        suite("tending-faults", physical, MachineTendingProjectTests.checkTendingFaults),
        suite("sheet-router", physical, MachiningProjectTests.checkSheetRouter),
        suite("cnc-router", physical, root -> MachiningProjectTests.checkCncRouter(root)),
        suite("belts", physical, MachiningProjectTests.checkBeltRouter),
        suite("corexy", physical, PrinterProjectTests.checkCoreXyPlotter),
        suite("printer-project", mixed, PrinterProjectTests.checkPrinter),
        suite("printer-stiffness", model, PrinterProjectTests.checkPrinterStiffness),
        // The short cube's ideal print, then SmallTab and the short cube on MuJoCo against their ideal prints (RF3).
        suite("printer-cube-short-physical",
        mixed,
        root -> PrinterProjectTests.checkPrinterPhysical(root,
        PrinterProjectTests.checkPrinterCube(root, "cube-short", 4.0, true))),
        suite("printer-shaping", physical, PrinterProjectTests.checkPrinterShaping),
        suite("printer-mirror", model, PrinterProjectTests.checkPrinterMirror),
        suite("printer-link", model, _ -> PrinterProjectTests.checkPrinterLink()),
        suite("printer-panel", model, PrinterPreviewAcceptanceTests.checkPrinterPanel),
        suite("printer-frame", mixed, PrinterProjectTests.checkPrinterFrame),
        suite("foam-cutter", physical, WireCuttingProjectTests.checkFoamCutter),
        suite("wire-configuration", physical, WireCutConfigurationTests.run),
        suite("wire-visuals", model, WireVisualsTests.run),
        suite("wire-stock", physical, _ -> WireCuttingStockTests.runDefault()),
        suite("wire-player", physical, WireCutPlayerTests.run),
        suite("wire-player-hot", physical, WireCutPlayerTests.runHot),
        suite("wire-player-multi", physical, WireCutPlayerTests.runMulti),
        suite("wire-cam-artifacts", model, WireCamJobTests.run),
        focused("wire-player-star", physical, WireCamPlayerTests.star),
        focused("wire-player-wing", physical, WireCamPlayerTests.wing),
        suite("mobile-base", mixed, MobileBaseProjectTests.checkMobileBase),
        suite("mobile-mission", physical, MobileBaseProjectTests.checkMobileMission),
        suite("mobile-obstacle", physical, MobileBaseProjectTests.checkMobileObstacle),
        suite("overlay-edge", model, _ -> MobileBaseProjectTests.checkMissionOverlayEdge()),
        suite("controls", physical, MachiningProjectTests.checkCncControls),
        suite("background", model, CoreProjectSourceTests.checkBackgroundLaunch),
        focused("mobile-welder-registration-boundary", mixed, root -> MobileWelderTests.runRegistration(root, true)),
        focused("mobile-welder-registration-boundary-mujoco",
        physical,
        root -> MobileWelderTests.runRegistration(root, true, false, ApplicationSimulation.MUJOCO)),
        focused("mobile-welder-registration", mixed, root -> MobileWelderTests.runRegistration(root)),
        focused("mobile-welder-voltage-cutoff", mixed, root -> MobileWelderTests.runRegistration(root, false, true)),
        focused("mobile-welder-wire-clearance", diagnostic, MobileWelderTests.runWireClearance),
        focused("mobile-welder-frames", mixed, MobileWelderTests.runFrames),
        focused("mobile-welder-mission", mixed, root -> MobileWelderTests.runMission(root)),
        focused("mobile-welder-mission-mujoco",
        physical,
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.MUJOCO)),
        focused("mobile-welder-energy",
        physical,
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.MUJOCO, true)),
        focused("mobile-welder-energy-test-backend",
        diagnostic,
        root -> MobileWelderTests.runMission(root, ApplicationSimulation.DETERMINISTIC, true)),
        focused("mobile-welder-joint-handoff", mixed, MobileWelderTests.runJointHandoff),
        focused("mobile-welder", mixed, MobileWelderTests.run),
        focused("project-command", model, _ -> ProjectCommandTests.run()),
        focused("laser-source", physical, root -> LaserSourceTests.run(root)),
        focused("laser-weld", physical, root -> LaserSourceTests.run(root)),
        focused("printer-cube", diagnostic, root -> PrinterProjectTests.checkPrinterCube(root, "cube", 20.0, false)),
        focused("printer-cube-short",
        diagnostic,
        root -> PrinterProjectTests.checkPrinterCube(root, "cube-short", 4.0, true)),
        focused("printer-sag", physical, PrinterProjectTests.checkPrinterSag),
        focused("printer-physical",
        mixed,
        root -> PrinterProjectTests.checkPrinterTab(root,
        ApplicationSimulation.MUJOCO,
        PrinterProjectTests.checkPrinterTab(root, ApplicationSimulation.DETERMINISTIC))),
        focused("track-weld",
        physical,
        root -> WelderProjectTests.checkWholeWeldment(root, ApplicationSimulation.MUJOCO, "track MuJoCo", "track-arm")),
        focused("gantry-starts", physical, root -> {
      ManipulatorProjectTests.checkGantryPicker(root, false, false, "far");
      ManipulatorProjectTests.checkGantryPicker(root, false, false, "unreferenced");
    }),
      focused("gantry-realtime", physical, root -> ManipulatorProjectTests.checkGantryPicker(root, false, true)),
      focused("cobot-analytic", model, ManipulatorProjectTests.checkCobotAnalytic),
      focused("arm-analytic", model, ManipulatorProjectTests.checkRobotArmAnalytic),
      focused("gantry-analytic", model, ManipulatorProjectTests.checkCartesianAnalyticExamples),
      focused("welder-whole", mixed, root -> {
      WelderProjectTests.checkWholeWeldment(root, ApplicationSimulation.MUJOCO, "MuJoCo");
      WelderProjectTests.checkWholeWeldment(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    }),
      focused("cobot850", physical, root -> ManipulatorProjectTests.checkCobotArms(root, [850])),
      focused("brake", physical, MachiningProjectTests.checkMillBrakeProject),
      focused("rapid-drive-limits", model, _ -> RapidDriveLimitTests.run()),
      focused("gouge-depth", model, _ -> GougeDepthEvidence.controls()),
      focused("tending-plan", model, _ -> TendingCyclePlan.TendingCyclePlanChecks.run()),
      focused("tending-mission", model, _ -> TendingMissionChecks.run()),
      focused("tending-door-stop", physical, TendingDoorStopTests.run),
      focused("tending-vision-frame", physical, TendingVisionFrameTests.run),
      focused("tending-zone-planning", physical, TendingZonePlanningTests.run),
      focused("tending-route", physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Route)),
      focused("tending-realtime-route",
      physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.RealtimeRoute)),
      focused("tending-performance",
      physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Performance)),
      focused("tending-interactive", physical, MachineTendingProjectTests.checkTendingInteractive),
      focused("tending-reach", physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Reach)),
      focused("tending-vise", physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Vise)),
      focused("tending-exchange",
      physical,
      root -> MachineTendingProjectTests.checkMachineTending(root, TendingCheck.Exchange)),
      focused("identity", physical, MachiningProjectTests.checkEnclosedCabinetIdentity),
      focused("clearance-retained",
      physical,
      root -> ManipulatorProjectTests.checkHeldJointSceneClearance(root, true)),
      focused("welder-plate", physical, WelderProjectTests.checkFarPlateWeld),
      focused("welder-air", physical, WelderProjectTests.checkWeldInTheAir),
      focused("welder-quality", mixed, WelderProjectTests.checkWeldQualities),
      focused("welder-seam", mixed, root -> {
      WelderProjectTests.checkRobotWelderOn(root, ApplicationSimulation.MUJOCO, "MuJoCo");
      WelderProjectTests.checkRobotWelderOn(root, ApplicationSimulation.DETERMINISTIC, "test backend");
    }),
      focused("welder-device", physical, root -> WelderDeviceTests.run(root)),
      group("sheet-press-integration", [
        "bending-stroke",
        "press-brake",
        "sheet-press",
        "press-extraction",
        "sheet-extraction",
        "bending-handling",
        "press-brake-cell"
      ]),
      group("mill", [
        "bench-mill",
        "enclosed-mill",
        "interface"
      ]),
      group("printer", [
        "printer-stiffness",
        "printer-project",
        "printer-shaping",
        "printer-mirror",
        "printer-link",
        "printer-frame"
      ]),
      group("wire-cutting", [
        "foam-cutter",
        "wire-configuration",
        "wire-visuals",
        "wire-stock",
        "wire-player",
        "wire-player-hot",
        "wire-player-multi",
        "wire-cam-artifacts"
      ]),
      group("mobile", [
        "mobile-base",
        "mobile-mission",
        "mobile-obstacle",
        "overlay-edge"
      ]),
      group("router", [
        "cnc-router",
        "belts"
      ]),
      group("screwdriver-process", [
        "screwdriver-simulation",
        "screwdriver-equipment"
      ]),
      group("screwdriver", [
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
