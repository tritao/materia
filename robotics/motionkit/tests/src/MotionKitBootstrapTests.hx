import motionkit.testing.MotionKitTestSupport;
import std.test.Shards;

class MotionKitBootstrapTests {
  public static function main():Void {
    if (std.process.Environment.variable("MOTIONKIT_SERVO_ONLY") == "1") {
      var kinematicsTests = new KinematicsTests();
      kinematicsTests.testServoPlans();
      kinematicsTests.testServoSession();
      println('Servo stream tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_SERIAL_RAPID_ONLY") == "1") {
      new SerialPublishedProgramTests().testRapidDerivativeReserve();
      new SerialPublishedProgramTests().testRapidHoldResume();
      println('Serial published rapid tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_SERIAL_PUBLISHED_ONLY") == "1") {
      new SerialPublishedProgramTests().testShapedHistoryThroughSerialRestart();
      new SerialPublishedProgramTests().testOverrideDuringSerialRestart();
      println('Serial published program tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_REACH_ONLY") == "1") {
      RevoluteReachBoundTests.main();
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_SEEDS_ONLY") == "1") {
      CandidateSeedTests.main();
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_ENDPOINT_HOLD_ONLY") == "1") {
      new ProgramTests().testProgramEndpointHoldResume();
      println('Program endpoint hold/resume tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PATH_CONTROL_ONLY") == "1") {
      new ProgramTests().testProgramPathControl();
      println('Program path-control tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_TIME_LAW_ONLY") == "1") {
      new PlannerTests().testClockStepCoordinateAdmission();
      new PlannerTests().testNativePathLowering();
      new PlannerTests().testRetainedCurvedPathLowering();
      new PlannerTests().testRetainedTimingSnapshot();
      new PlannerTests().testRetainedAffineSource();
      new ProgramTests().testRetimingErrorBudget();
      new ProgramTests().testCertifiedPathContext();
      new ProgramTests().testProgramCompiler();
      new PlanCheckTests().testCheckHistory();
      new PathTimingStreamTests().testFilterBuffer();
      new PlannerTests().testPolynomialRestrictions();
      println('Polynomial time-law tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PUBLISHED_CLOCK_ONLY") == "1") {
      new SessionTests().testPublishedClockStream();
      new SessionTests().testPublishedClockSuccessorHold();
      new SessionTests().testPublishedClockCompletedHold();
      new SessionTests().testPublishedClockIdleHold();
      new PublishedProgramTests().testHeldSuccessorRetiresProgramPrefix();
      println('Published clock stream tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_REPLACEMENT_ONLY") == "1") {
      println('Certified replacement tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_HOMING_ONLY") == "1") {
      HomingTests.run();
      return;
    }
    var plannerTests:PlannerTests = new PlannerTests();
    var visibilityTests = new RrtVisibilityTests();
    visibilityTests.testVisibility();
    visibilityTests.testBlockedConnection();
    visibilityTests.testTimedRefinement();
    visibilityTests.testJointPathTiming();
    visibilityTests.testPoseSampling();
    if (std.process.Environment.variable("MOTIONKIT_VISIBILITY_ONLY") == "1") {
      println('Joint path visibility and timing tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    var streamTests:StreamTests = new StreamTests();
    var sessionTests:SessionTests = new SessionTests();
    var programTests:ProgramTests = new ProgramTests();
    var kinematicsTests:KinematicsTests = new KinematicsTests();
    var processTests:ProcessTests = new ProcessTests();

    if (std.process.Environment.variable("MOTIONKIT_SHAPING_ONLY") == "1") {
      plannerTests.testShapingUsesOnlyMovingAxes();
      plannerTests.testShapedTrajectoryIsTheWeightedSumOfDelays();
      plannerTests.testShapingDuringCollections();
      println('Input shaping tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }

    if (std.process.Environment.variable("MOTIONKIT_PAINT_TIMING_ONLY") == "1") {
      programTests.testProcessRunVirtualArmRecovery();
      println('Paint recovery timing tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }

    if (std.process.Environment.variable("MOTIONKIT_POSTURE_ONLY") == "1") {
      programTests.testExternalPathPosture();
      println('External path posture tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_COORDINATED_ONLY") == "1") {
      programTests.testCoordinatedExternalAxes();
      println('Coordinated external axes tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_FREEDOM_ONLY") == "1") {
      var tests = new ToolFreedomTests();
      tests.testFreeSpinPath();
      tests.testNumericalZeroMove();
      tests.testUnreachableTilt();
      tests.testConeAndRedundancy();
      tests.testFullOrientationIdentity();
      tests.testCaNearCableLimit();
      println('Tool freedom tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_ARM_SESSION_ONLY") == "1") {
      programTests.testManipulatorSessionTransitions();
      println('Arm session tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_SETTLE_ONLY") == "1") {
      programTests.testSettleTimeout();
      println('Settle timeout tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PROCESS_RECOVERY_ONLY") == "1") {
      programTests.testProcessRunVirtualArmRecovery();
      println('Process recovery tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }

    if (std.process.Environment.variable("MOTIONKIT_CIRCULAR_ONLY") == "1") {
      plannerTests.testPathStartAdmission();
      plannerTests.testCircularSegments();
      println('Circular focused tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PLANNER_LIMITS_ONLY") == "1") {
      plannerTests.testMoveLinearUsesPlannerLimits();
      println('Planner limits tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_CONTINUOUS_JOG_ONLY") == "1") {
      sessionTests.testContinuousJog();
      println('Continuous jog tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_CHANGES_ONLY") == "1") {
      sessionTests.testMotionChangesStayWithinLimits();
      sessionTests.testContinuousJog();
      sessionTests.testLateJogReplacementRejectsLateArrival();
      println('Motion changes tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_HOLD_SWEEP_ONLY") == "1") {
      sessionTests.testHoldDecelerationStaysWithinLimitsThroughoutMove();
      println('Hold sweep tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_SESSION_END_ONLY") == "1") {
      sessionTests.testImmediateMotionReplacesNativeQueue();
      sessionTests.testSmoothReplacementRetriesLateSubmission();
      sessionTests.testFreeRunningSmoothReplacement();
      sessionTests.testContinuousJog();
      sessionTests.testLateJogReplacementRejectsLateArrival();
      sessionTests.testPathHoldsStayOnPathWithinLimits();
      sessionTests.testDualMotorAxisChangesStayWithinJointLimits();
      println('Session end tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_BLEND_ONLY") == "1") {
      plannerTests.testToleranceBlend();
      println('Blend focused tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PLANCHECK_ONLY") == "1") {
      new PlanCheckTests().testPlanningLimits();
      new PlanCheckTests().testHandlingUsesCoupledLimits();
      new PlanCheckTests().testPlanCheck();
      new PlanCheckTests().testCheckHistory();
      new PlanCheckTests().testStepperSlip();
      new PlanCheckTests().testEncoderSeesStepperSlip();
      new PlanCheckTests().testLoadSideEncoderReportsPathError();
      new PlanCheckTests().testCompilerRunsPlanCheck();
      new PlanCheckTests().testDirectMotionRunsPlanCheck();
      new PlanCheckTests().testServoStreamRunsPlanCheck();
      println('Plan check tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_MACHINEKIT_ONLY") == "1") {
      processTests.testLinearAxisCompilesToRobotModel();
      processTests.testCompiledXYZGantryRunsThroughSimulation();
      processTests.testMachineKitLeadScrewThroughVirtualDevice();
      println('MachineKit compiler tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_PATH_STREAM_ONLY") == "1") {
      PathTimingStreamTests.run();
      println('Path timing stream tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_COREXY_ONLY") == "1") {
      new CoreXyTests().testTwoBeltCompliance();
      new CoreXyTests().testMotorSpaceTiming();
      new CoreXyTests().testBeltDisplay();
      new CoreXyTests().testPlotterDrawsASquare();
      new CoreXyTests().testDerivedPulleysFollowBothAxes();
      new CoreXyTests().testPlanCheckAddsTheAxesOnASharedMotor();
      println('CoreXY tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_REDUNDANCY_ONLY") == "1") {
      kinematicsTests.testKinematicsContract();
      programTests.testProgramCompiler();
      programTests.testRedundantArmPaths();
      programTests.testExternalPathPosture();
      programTests.testCoordinatedExternalAxes();
      println('Redundancy focused tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_COMPILED_ONLY") == "1") {
      programTests.testCompiledManipulatorMotion();
      programTests.testProgramPlanner();
      programTests.testManipulatorMotion();
      motionkit.robot.ProgramPlanner.shutdown();
      println('Compiled motion focused tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    if (std.process.Environment.variable("MOTIONKIT_C4_ONLY") == "1") {
      kinematicsTests.testAxisKinematics();
      kinematicsTests.testEaikKinematics();
      kinematicsTests.testCartesianAnalyticIk();
      kinematicsTests.testExternalOpwIk();
      kinematicsTests.testExternalUrIk();
      kinematicsTests.testNumericBranchFallback();
      kinematicsTests.testOrientationLattice();
      kinematicsTests.testCandidateProblem();
      kinematicsTests.testRedundancySpline();
      kinematicsTests.testOrientationDifferential();
      println('C4 focused tests passed (${MotionKitTestSupport.assertions} assertions)');
      return;
    }
    var freedomTests = new ToolFreedomTests();
    // Each group is independent of the others, so that the workspace can run them as parallel shards.
    var everything = Shards.run([
      {name: "KinematicReplayTests.run", run: () -> KinematicReplayTests.run(), weight: 0.05},
      {name: "ExternalAxisAdmissionTests.run", run: () -> ExternalAxisAdmissionTests.run(), weight: 0.05},
      {name: "PathTimingStreamTests.run", run: () -> PathTimingStreamTests.run(), weight: 0.1},
      {name: "DistanceDriveCompilerTests.run", run: () -> DistanceDriveCompilerTests.run(), weight: 0.1},
      {name: "RevoluteReachBoundTests.main", run: () -> RevoluteReachBoundTests.main(), weight: 1.0},
      {name: "CandidateSeedTests.main", run: () -> CandidateSeedTests.main(), weight: 1.0},
      {name: "HomingTests.run", run: () -> HomingTests.run(), weight: 1.0},
      {name: "PairedHomingTests.run", run: () -> PairedHomingTests.run(), weight: 0.2},
      {name: "WireKinematicsTests.run", run: () -> WireKinematicsTests.run(), weight: 0.2},
      {name: "freedomTests.testFreeSpinPath", run: () -> freedomTests.testFreeSpinPath(), weight: 1.0},
      {name: "freedomTests.testNumericalZeroMove", run: () -> freedomTests.testNumericalZeroMove(), weight: 1.0},
      {name: "freedomTests.testUnreachableTilt", run: () -> freedomTests.testUnreachableTilt(), weight: 1.0},
      {name: "freedomTests.testConeAndRedundancy", run: () -> freedomTests.testConeAndRedundancy(), weight: 1.0},
      {
        name: "freedomTests.testFullOrientationIdentity",
        run: () -> freedomTests.testFullOrientationIdentity(),
        weight: 1.0
      },
      {name: "freedomTests.testCaNearCableLimit", run: () -> freedomTests.testCaNearCableLimit(), weight: 1.0},
      {name: "PlanCheckTests.testPlanningLimits", run: () -> new PlanCheckTests().testPlanningLimits(), weight: 1.0},
      {
        name: "PlanCheckTests.testHandlingUsesCoupledLimits",
        run: () -> new PlanCheckTests().testHandlingUsesCoupledLimits(),
        weight: 1.0
      },
      {
        name: "PlanCheckTests.testDirectMotionRunsPlanCheck",
        run: () -> new PlanCheckTests().testDirectMotionRunsPlanCheck(),
        weight: 1.0
      },
      {
        name: "PlanCheckTests.testServoStreamRunsPlanCheck",
        run: () -> new PlanCheckTests().testServoStreamRunsPlanCheck(),
        weight: 1.0
      },
      {name: "CoreXyTests.testMotorSpaceTiming", run: () -> new CoreXyTests().testMotorSpaceTiming(), weight: 1.0},
      {name: "CoreXyTests.testBeltDisplay", run: () -> new CoreXyTests().testBeltDisplay(), weight: 1.0},
      {name: "programTests.testExternalPathPosture", run: () -> programTests.testExternalPathPosture(), weight: 1.0},
      {name: "PlanCheckTests.testCheckHistory", run: () -> new PlanCheckTests().testCheckHistory(), weight: 0.05},
      {name: "PlanCheckTests.testPlanCheck", run: () -> new PlanCheckTests().testPlanCheck(), weight: 0.05},
      {name: "PlanCheckTests.testStepperSlip", run: () -> new PlanCheckTests().testStepperSlip(), weight: 0.05},
      {
        name: "PlanCheckTests.testEncoderSeesStepperSlip",
        run: () -> new PlanCheckTests().testEncoderSeesStepperSlip(),
        weight: 0.3
      },
      {
        name: "PlanCheckTests.testLoadSideEncoderReportsPathError",
        run: () -> new PlanCheckTests().testLoadSideEncoderReportsPathError(),
        weight: 0.05
      },
      {
        name: "PlanCheckTests.testCompilerRunsPlanCheck",
        run: () -> new PlanCheckTests().testCompilerRunsPlanCheck(),
        weight: 0.1
      },
      {name: "CoreXyTests.testTwoBeltCompliance", run: () -> new CoreXyTests().testTwoBeltCompliance(), weight: 0.05},
      {name: "CoreXyTests.testPlotterDrawsASquare",
        run: () -> new CoreXyTests().testPlotterDrawsASquare(), weight: 0.5},
      {
        name: "CoreXyTests.testDerivedPulleysFollowBothAxes",
        run: () -> new CoreXyTests().testDerivedPulleysFollowBothAxes(),
        weight: 0.1
      },
      {
        name: "CoreXyTests.testPlanCheckAddsTheAxesOnASharedMotor",
        run: () -> new CoreXyTests().testPlanCheckAddsTheAxesOnASharedMotor(),
        weight: 0.5
      },
      {name: "processTests.testPoseProcessPath", run: () -> processTests.testPoseProcessPath(), weight: 0.05},
      {name: "processTests.testMotionEventContracts", run: () -> processTests.testMotionEventContracts(), weight: 0.05},
      {
        name: "kinematicsTests.testKinematicsContract",
        run: () -> kinematicsTests.testKinematicsContract(),
        weight: 0.05
      },
      {
        name: "kinematicsTests.testSharedGroupAcrossThreads",
        run: () -> kinematicsTests.testSharedGroupAcrossThreads(),
        weight: 0.1
      },
      {name: "kinematicsTests.testEaikKinematics", run: () -> kinematicsTests.testEaikKinematics(), weight: 0.05},
      {
        name: "kinematicsTests.testCartesianAnalyticIk",
        run: () -> kinematicsTests.testCartesianAnalyticIk(),
        weight: 0.05
      },
      {name: "kinematicsTests.testExternalOpwIk", run: () -> kinematicsTests.testExternalOpwIk(), weight: 0.1},
      {name: "kinematicsTests.testExternalUrIk", run: () -> kinematicsTests.testExternalUrIk(), weight: 0.1},
      {
        name: "kinematicsTests.testNumericBranchFallback",
        run: () -> kinematicsTests.testNumericBranchFallback(),
        weight: 0.1
      },
      {
        name: "kinematicsTests.testOrientationLattice",
        run: () -> kinematicsTests.testOrientationLattice(),
        weight: 0.05
      },
      {name: "kinematicsTests.testCandidateProblem", run: () -> kinematicsTests.testCandidateProblem(), weight: 0.05},
      {name: "kinematicsTests.testRedundancySpline", run: () -> kinematicsTests.testRedundancySpline(), weight: 0.05},
      {
        name: "kinematicsTests.testOrientationDifferential",
        run: () -> kinematicsTests.testOrientationDifferential(),
        weight: 0.05
      },
      {
        name: "programTests.testMotionProgramContracts",
        run: () -> programTests.testMotionProgramContracts(),
        weight: 0.05
      },
      {name: "programTests.testProgramCompiler", run: () -> programTests.testProgramCompiler(), weight: 0.1},
      {name: "programTests.testRedundantArmPaths", run: () -> programTests.testRedundantArmPaths(), weight: 0.3},
      {
        name: "programTests.testCoordinatedExternalAxes",
        run: () -> programTests.testCoordinatedExternalAxes(),
        weight: 8.7
      },
      {
        name: "programTests.testProgramStartTolerances",
        run: () -> programTests.testProgramStartTolerances(),
        weight: 0.1
      },
      {name: "programTests.testProgramPlanner", run: () -> programTests.testProgramPlanner(), weight: 0.2},
      {name: "kinematicsTests.testAxisKinematics", run: () -> kinematicsTests.testAxisKinematics(), weight: 0.05},
      {name: "kinematicsTests.testManipulatorServo", run: () -> kinematicsTests.testManipulatorServo(), weight: 0.05},
      {name: "kinematicsTests.testServoSession", run: () -> kinematicsTests.testServoSession(), weight: 0.1},
      {name: "kinematicsTests.testServoPlans", run: () -> kinematicsTests.testServoPlans(), weight: 3.7},
      {
        name: "programTests.testCompiledManipulatorMotion",
        run: () -> programTests.testCompiledManipulatorMotion(),
        weight: 0.1
      },
      {name: "programTests.testManipulatorMotion", run: () -> programTests.testManipulatorMotion(), weight: 0.05},
      {
        name: "programTests.testManipulatorSessionTransitions",
        run: () -> programTests.testManipulatorSessionTransitions(),
        weight: 0.05
      },
      {
        name: "programTests.testProcessRunVirtualArmRecovery",
        run: () -> programTests.testProcessRunVirtualArmRecovery(),
        weight: 0.1
      },
      {name: "programTests.testSettleTimeout", run: () -> programTests.testSettleTimeout(), weight: 0.1},
      {
        name: "plannerTests.testSimplePathTimingContract",
        run: () -> plannerTests.testSimplePathTimingContract(),
        weight: 0.05
      },
      {name: "plannerTests.testNativePathLowering", run: () -> plannerTests.testNativePathLowering(), weight: 0.05},
      {
        name: "plannerTests.testRetainedCurvedPathLowering",
        run: () -> plannerTests.testRetainedCurvedPathLowering(),
        weight: 0.05
      },
      {name: "programTests.testRetimingErrorBudget", run: () -> programTests.testRetimingErrorBudget(), weight: 0.01},
      {name: "programTests.testCertifiedPathContext", run: () -> programTests.testCertifiedPathContext(), weight: 0.05},
      {name: "programTests.testProgramPathControl", run: () -> programTests.testProgramPathControl(), weight: 0.1},
      {
        name: "programTests.testProgramEndpointHoldResume",
        run: () -> programTests.testProgramEndpointHoldResume(),
        weight: 0.1
      },
      {name: "plannerTests.testRetainedAffineSource", run: () -> plannerTests.testRetainedAffineSource(), weight: 0.05},
      {
        name: "plannerTests.testRetainedTimingSnapshot",
        run: () -> plannerTests.testRetainedTimingSnapshot(),
        weight: 0.05
      },
      {
        name: "plannerTests.testPolynomialRestrictions",
        run: () -> plannerTests.testPolynomialRestrictions(),
        weight: 0.05
      },
      {name: "plannerTests.testToppraPathTiming", run: () -> plannerTests.testToppraPathTiming(), weight: 0.05},
      {name: "plannerTests.testDistanceDrive", run: () -> plannerTests.testDistanceDrive(), weight: 0.1},
      {name: "plannerTests.testLongPathQueries", run: () -> plannerTests.testLongPathQueries(), weight: 0.2},
      {
        name: "plannerTests.testGeometricPathPrimitives",
        run: () -> plannerTests.testGeometricPathPrimitives(),
        weight: 0.05
      },
      {
        name: "plannerTests.testNativeTrajectoryRoundTrip",
        run: () -> plannerTests.testNativeTrajectoryRoundTrip(),
        weight: 0.05
      },
      {
        name: "plannerTests.testClockStepCoordinateAdmission",
        run: () -> plannerTests.testClockStepCoordinateAdmission(),
        weight: 0.01
      },
      {
        name: "plannerTests.testNativeValidationAndPlan",
        run: () -> plannerTests.testNativeValidationAndPlan(),
        weight: 0.05
      },
      {
        name: "plannerTests.testPlannerIsDeterministicAndBounded",
        run: () -> plannerTests.testPlannerIsDeterministicAndBounded(),
        weight: 0.05
      },
      {
        name: "plannerTests.testToppraExactStopsAndBindings",
        run: () -> plannerTests.testToppraExactStopsAndBindings(),
        weight: 0.05
      },
      {
        name: "plannerTests.testMergedSegmentsFollowTheOriginals",
        run: () -> plannerTests.testMergedSegmentsFollowTheOriginals(),
        weight: 0.1
      },
      {
        name: "plannerTests.testShapedTrajectoryIsTheWeightedSumOfDelays",
        run: () -> plannerTests.testShapedTrajectoryIsTheWeightedSumOfDelays(),
        weight: 0.1
      },
      {
        name: "plannerTests.testShapingDuringCollections",
        run: () -> plannerTests.testShapingDuringCollections(),
        weight: 3.0
      },
      {
        name: "plannerTests.testShapingUsesOnlyMovingAxes",
        run: () -> plannerTests.testShapingUsesOnlyMovingAxes(),
        weight: 0.1
      },
      {
        name: "plannerTests.testToppraCircleAcceleration",
        run: () -> plannerTests.testToppraCircleAcceleration(),
        weight: 0.05
      },
      {name: "plannerTests.testPathStartAdmission", run: () -> plannerTests.testPathStartAdmission(), weight: 0.1},
      {name: "plannerTests.testCircularSegments", run: () -> plannerTests.testCircularSegments(), weight: 1.7},
      {
        name: "processTests.testLinearAxisCompilesToRobotModel",
        run: () -> processTests.testLinearAxisCompilesToRobotModel(),
        weight: 0.05
      },
      {
        name: "processTests.testLeadScrewActuatorRateLimitsPlans",
        run: () -> processTests.testLeadScrewActuatorRateLimitsPlans(),
        weight: 0.05
      },
      {
        name: "kinematicsTests.testTransmissionDerivedAxisMapping",
        run: () -> kinematicsTests.testTransmissionDerivedAxisMapping(),
        weight: 0.05
      },
      {
        name: "processTests.testCompiledAxisRunsThroughSimulation",
        run: () -> processTests.testCompiledAxisRunsThroughSimulation(),
        weight: 0.05
      },
      {name: "processTests.testHomingAndJogging", run: () -> processTests.testHomingAndJogging(), weight: 0.05},
      {
        name: "plannerTests.testMoveLinearUsesPlannerLimits",
        run: () -> plannerTests.testMoveLinearUsesPlannerLimits(),
        weight: 0.1
      },
      {
        name: "processTests.testCompiledXYZGantryRunsThroughSimulation",
        run: () -> processTests.testCompiledXYZGantryRunsThroughSimulation(),
        weight: 0.1
      },
      {
        name: "processTests.testMachineKitLeadScrewThroughVirtualDevice",
        run: () -> processTests.testMachineKitLeadScrewThroughVirtualDevice(),
        weight: 1
      },
      {
        name: "kinematicsTests.testDualMotorAxisRunsThroughSimulation",
        run: () -> kinematicsTests.testDualMotorAxisRunsThroughSimulation(),
        weight: 0.05
      },
      {name: "streamTests.testBufferedExecution", run: () -> streamTests.testBufferedExecution(), weight: 0.1},
      {
        name: "sessionTests.testNormalAbortWaitsForRest",
        run: () -> sessionTests.testNormalAbortWaitsForRest(),
        weight: 0.05
      },
      {
        name: "sessionTests.testMotionSessionTransitions",
        run: () -> sessionTests.testMotionSessionTransitions(),
        weight: 0.2
      },
      {
        name: "streamTests.testPlanCapableReplayRecordsMotionPlan",
        run: () -> streamTests.testPlanCapableReplayRecordsMotionPlan(),
        weight: 0.05
      },
      {name: "streamTests.testLongBufferedExecution", run: () -> streamTests.testLongBufferedExecution(), weight: 0.1},
      {
        name: "streamTests.testHoldRefillsNearChunkBoundary",
        run: () -> streamTests.testHoldRefillsNearChunkBoundary(),
        weight: 0.1
      },
      {
        name: "sessionTests.testHoldDecelerationStaysWithinLimitsThroughoutMove",
        run: () -> sessionTests.testHoldDecelerationStaysWithinLimitsThroughoutMove(),
        weight: 14.5
      },
      {
        name: "sessionTests.testRuntimeSynchronizedHolding",
        run: () -> sessionTests.testRuntimeSynchronizedHolding(),
        weight: 0.2
      },
      {
        name: "sessionTests.testImmediateMotionReplacesNativeQueue",
        run: () -> sessionTests.testImmediateMotionReplacesNativeQueue(),
        weight: 0.05
      },
      {name: "sessionTests.testPublishedClockStream", run: () -> sessionTests.testPublishedClockStream(), weight: 0.05},
      {
        name: "sessionTests.testPublishedClockSuccessorHold",
        run: () -> sessionTests.testPublishedClockSuccessorHold(),
        weight: 0.05
      },
      {
        name: "sessionTests.testPublishedClockCompletedHold",
        run: () -> sessionTests.testPublishedClockCompletedHold(),
        weight: 0.05
      },
      {
        name: "sessionTests.testPublishedClockIdleHold",
        run: () -> sessionTests.testPublishedClockIdleHold(),
        weight: 0.05
      },
      {
        name: "publishedProgramTests.testHeldSuccessorRetiresProgramPrefix",
        run: () -> new PublishedProgramTests().testHeldSuccessorRetiresProgramPrefix(),
        weight: 0.05
      },
      {
        name: "serialPublishedProgramTests.testShapedHistoryThroughSerialRestart",
        run: () -> new SerialPublishedProgramTests().testShapedHistoryThroughSerialRestart(),
        weight: 0.1
      },
      {
        name: "serialPublishedProgramTests.testOverrideDuringSerialRestart",
        run: () -> new SerialPublishedProgramTests().testOverrideDuringSerialRestart(),
        weight: 0.1
      },
      {
        name: "serialPublishedProgramTests.testRapidDerivativeReserve",
        run: () -> new SerialPublishedProgramTests().testRapidDerivativeReserve(),
        weight: 0.1
      },
      {
        name: "serialPublishedProgramTests.testRapidHoldResume",
        run: () -> new SerialPublishedProgramTests().testRapidHoldResume(),
        weight: 0.1
      },
      {
        name: "sessionTests.testSmoothReplacementRetriesLateSubmission",
        run: () -> sessionTests.testSmoothReplacementRetriesLateSubmission(),
        weight: 0.05
      },
      {
        name: "sessionTests.testFreeRunningSmoothReplacement",
        run: () -> sessionTests.testFreeRunningSmoothReplacement(),
        weight: 0.1
      },
      {
        name: "sessionTests.testMotionChangesStayWithinLimits",
        run: () -> sessionTests.testMotionChangesStayWithinLimits(),
        weight: 11
      },
      {name: "sessionTests.testContinuousJog", run: () -> sessionTests.testContinuousJog(), weight: 1.9},
      {
        name: "sessionTests.testLateJogReplacementRejectsLateArrival",
        run: () -> sessionTests.testLateJogReplacementRejectsLateArrival(),
        weight: 0.1
      },
      {
        name: "sessionTests.testPathHoldsStayOnPathWithinLimits",
        run: () -> sessionTests.testPathHoldsStayOnPathWithinLimits(),
        weight: 14
      },
      {name: "plannerTests.testToleranceBlend", run: () -> plannerTests.testToleranceBlend(), weight: 1},
      {
        name: "sessionTests.testDualMotorAxisChangesStayWithinJointLimits",
        run: () -> sessionTests.testDualMotorAxisChangesStayWithinJointLimits(),
        weight: 0.4
      },
      {name: "ClearanceValidationTests", run: ClearanceValidationTests.main, weight: 2.0},
      {name: "FreeSpacePlannerTests", run: FreeSpacePlannerTests.main, weight: 2.0},
      {name: "WeaveTests", run: WeaveTests.main, weight: 0.2},
      {
        name: "coreXyTests.testCompiledExactStopClock",
        run: () -> new CoreXyTests().testCompiledExactStopClock(),
        weight: 0.5
      }
    ]);
    if (everything) println('MotionKit bootstrap tests passed (${MotionKitTestSupport.assertions} assertions)');
  }

}
