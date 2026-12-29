import materia.motion.event.EventValue;
import materia.motion.path.OrientationPolicy;
import materia.motion.path.PoseLine;
import materia.motion.path.PosePath;
import materia.motion.path.PoseWaypoint;
import materia.motion.program.MotionOp;
import materia.motion.robot.MotionSession;
import materia.process.ChannelProcessDevice;
import materia.process.FeedChangePolicy;
import materia.process.ProcessRecipe;
import materia.process.ProcessRun;
import materia.process.ProcessRunState;
import materia.robot.execution.FiredProcessEvent;
import materia.robot.execution.ProcessEventValue;
import materia.robot.tool.ChannelToolAdapter;
import materia.robot.tool.SimulatedSprayer;
import materia.spatial.Transform3;
import std.Int64;
import std.test.Shards;

class ProcessKitTests {
  static var assertions = 0;

  public static function main():Void {
    if (std.process.Environment.variable("PROCESSKIT_ONLY") == "wire-heat") {
      WireSweepKerfTests.run();
      WireFoamThermalTests.run();
      WireHeatTests.run();
      WireHeatingDeviceTests.run();
      return;
    }
    if (std.process.Environment.variable("PROCESSKIT_ONLY") == "planning") {
      WelderProcessTests.run();
      WeldPlanningTests.run();
      ProcessRateScheduleTests.run();
      return;
    }
    if (std.process.Environment.variable("PROCESSKIT_ONLY") == "process") {
      observedOwnerRecovery();
      paintFaultRecovery();
      dispenseAdapt();
      rejectOverride();
      pauseOverride();
      WelderProcessTests.run();
      println('Process lifecycle tests passed ($assertions assertions)');
      return;
    }
    final everything = Shards.run([{name: "ProcessKitCore",
      run: () -> {
        observedOwnerRecovery();
        paintFaultRecovery();
        dispenseAdapt();
        rejectOverride();
        pauseOverride();
      }
    },
      {name: "RegripLifecycleChecks", run: RegripLifecycleChecks.run},
      {
        name: "CellSignalsChecks",
        run: CellSignalsChecks.run
      },
      {name: "WelderProcessTests", run: WelderProcessTests.run},
      {name: "WeldPlanningTests", run: WeldPlanningTests.run},
      {
        name: "ProcessRateScheduleTests",
        run: ProcessRateScheduleTests.run
      },
      {
        name: "WeldWeaveTests",
        run: WeldWeaveTests.run
      },
      {name: "WeldPassesTests", run: WeldPassesTests.run},
      {name: "WeldBeadWorkTests", run: WeldBeadWorkTests.run},
      {name: "WeldPassPathTests", run: WeldPassPathTests.run},
      {
        name: "WelderOwnerStopTests",
        run: WelderOwnerStopTests.run
      },
      {
        name: "ContactClockTests",
        run: ContactClockTests.main
      },
      {
        name: "ContactRegistrationTests",
        run: ContactRegistrationTests.main
      },
      {
        name: "ContactSearchMotionTests",
        run: ContactSearchMotionTests.main
      },
      {
        name: "PlanControlRegression",
        run: PlanControlRegression.main
      },
      {
        name: "EnclosureGuardTests",
        run: EnclosureGuardTests.main
      },
      {name: "LaserSeamTests", run: LaserSeamTests.main},
      {name: "ModbusTests", run: ModbusTests.main},
      {name: "WeldPlanningMain", run: WeldPlanningMain.main},
      {name: "WeldRunTests", run: WeldRunTests.main},
      {name: "WeldStationTests", run: WeldStationTests.main},
      {name: "WireSweepKerfTests", run: WireSweepKerfTests.run},
      {
        name: "WireFoamThermalTests",
        run: WireFoamThermalTests.run
      },
      {name: "WireHeatTests", run: WireHeatTests.run},
      {name: "WireHeatingDeviceTests", run: WireHeatingDeviceTests.run},
      {
        name: "FasteningEvidenceTests",
        run: FasteningEvidenceTests.run
      },
      {
        name: "ScrewStartBindingTests",
        run: ScrewStartBindingTests.run
      },
      {
        name: "ClockedTighteningTests",
        run: ClockedTighteningTests.run
      },
      {
        name: "PlanningScrewTests",
        run: PlanningScrewTests.run
      },
      {name: "JointMotionTests", run: JointMotionTests.run},
      {
        name: "KinematicMotionTests",
        run: KinematicMotionTests.run
      },
      {name: "ScrewStopTests", run: ScrewStopTests.run}]);
    if (everything) println('ProcessKit tests passed ($assertions assertions)');
  }

  static function observedOwnerRecovery():Void {
    var stopped = false;
    var released = false;
    final motionState = materia.process.ProcessMotionState(() -> stopped && released);
    final device = simulatedDevice("observed.rate");
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.1,
      standoff: 0.0,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.02,
      quantityPerDistance: 0.4,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: 0.03,
      feedChangePolicy: FeedChangePolicy.Reject
    });
    final run = ProcessRun(recipe, straightPath(), device, "observed.rate", motionState);
    run.start();
    run.update(0.0);
    run.activatePrepared(0.0);
    run.interruptNow(0.4, "observed process fault");
    run.update(0.4);
    check(run.state == ProcessRunState.ControlledInterruption, "Observed process waits for its actual motion owner");
    stopped = true;
    run.update(0.4);
    check(run.state == ProcessRunState.ControlledInterruption,
      "Physical rest alone does not release the logical owner");
    released = true;
    run.update(0.4);
    check(run.state == ProcessRunState.Recovery, "Observed rest and owner release allow the shared process recovery");
    stopped = false;
    var rejected = false;
    try run.activatePrepared(0.37) catch (_:Exception) rejected = true;
    check(rejected, "Recovery activation rechecks the current observed motion state");
    stopped = true;
    run.activatePrepared(0.37);
    check(run.state == ProcessRunState.Active && Math.abs(run.lastProgramStart - 0.37) < 1e-9,
      "Observed recovery retains the shared backoff boundary");
  }

  static function paintFaultRecovery():Void {
    final sprayer = SimulatedSprayer();
    final adapter = ChannelToolAdapter();
    adapter.bindSprayerFlow("paint.flow", sprayer, 1.0);
    final clock = Int64.ofInt(100);
    final device = ChannelProcessDevice(adapter, "paint.flow", () -> clock);
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.1,
      standoff: 0.03,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.05,
      quantityPerDistance: 2.0,
      triggerLeadSeconds: 0.02,
      recoveryBackoff: 0.05,
      feedChangePolicy: FeedChangePolicy.Adapt
    });
    final session = MotionSession();
    final run = ProcessRun(recipe, straightPath(), device, "paint.flow",
      materia.process.ProcessMotionState.planned(session));
    run.start();
    run.update(0.0);
    check(run.state == ProcessRunState.Ready, "Paint waits for a ready device");
    final first = run.takeProgram();
    check(first.ops.length == 2, "Paint compiles approach and process operations");
    check(firstRate(first) == 0.2, "Paint flow matches quantity per distance");
    run.applyRecords([FiredProcessEvent(Int64.ofInt(1),
      "paint.flow",
      ProcessEventValue.Analog(0.2),
      Int64.ofInt(100),
      Int64.ofInt(100),
      1)]);
    check(sprayer.flow() == 0.2, "Channel adapter applies the scheduled paint flow");
    device.setFault("nozzle blocked");
    run.update(0.6);
    check(run.state == ProcessRunState.ControlledInterruption && sprayer.flow() == 0.0,
      "Fault makes the tool safe and interrupts the process");
    device.setFault(null);
    session.begin();
    run.update(0.6);
    check(run.state == ProcessRunState.ControlledInterruption, "Process recovery waits while the arm is running");
    session.hold();
    run.update(0.6);
    check(run.state == ProcessRunState.ControlledInterruption,
      "Process recovery waits while the arm is slowing to a hold");
    session.rest();
    run.update(0.6);
    check(run.state == ProcessRunState.Recovery, "Cleared fault enters recovery");
    session.stop(materia.motion.robot.StopDisposition.Discard, []);
    var blockedWhileStopping = false;
    try run.takeProgram() catch (_:Exception) blockedWhileStopping = true;
    check(blockedWhileStopping, "Process recovery cannot start while motion is stopping");
    session.rest();
    session.reject();
    var blockedWhileFaulted = false;
    try run.takeProgram() catch (_:Exception) blockedWhileFaulted = true;
    check(blockedWhileFaulted, "Process recovery cannot start from a faulted session");
    session.reset();
    final resumed = run.takeProgram();
    check(Math.abs(run.lastProgramStart - 0.55) < 1e-9, "Recovery backs off from the interrupted path distance");
    check(firstX(resumed) >= 0.55 - 1e-9 && firstX(resumed) <= 0.55 + 1e-9,
      "Recovery reapproaches the backed-off path pose");
    var overlap = 0;
    for (cell in 0...1000) {
      final x = (cell + 0.5) / 1000.0;
      if (x <= 0.6 && x >= run.lastProgramStart) overlap++;
    }
    check(Math.abs(overlap / 1000.0 - 0.05) <= 0.001, "Recovery overlaps only the configured backoff span");
    run.update(1.0);
    check(run.state == ProcessRunState.Completion, "Recovered paint pass completes");
    check(run.transitions.length == 7,
      "Preparation, ready, active, interruption, recovery, active and completion are logged");
  }

  static function dispenseAdapt():Void {
    final device = simulatedDevice("dispense.rate");
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.1,
      standoff: 0.01,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.02,
      quantityPerDistance: 0.4,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: 0.03,
      feedChangePolicy: FeedChangePolicy.Adapt
    });
    final run = ProcessRun(recipe, straightPath(), device, "dispense.rate",
      materia.process.ProcessMotionState.planned(MotionSession()));
    run.start();
    run.update(0.0);
    final original = run.takeProgram();
    check(Math.abs(firstRate(original) / 0.1 - 0.4) < 0.008, "Nominal dispense quantity per distance is within 2%");
    run.requestFeed(0.15, 0.4);
    check(run.state == ProcessRunState.ControlledInterruption, "Adapt safely interrupts before changing feed");
    run.update(0.4);
    final adapted = run.takeProgram();
    check(Math.abs(run.lastProgramStart - 0.4) < 1e-9, "Feed adaptation resumes at the current distance");
    check(Math.abs(firstRate(adapted) / 0.15 - 0.4) < 0.008, "Adapt keeps dispense quantity per distance within 2%");
  }

  static function rejectOverride():Void {
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.1,
      standoff: 0.01,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.02,
      quantityPerDistance: 0.4,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: 0.03,
      feedChangePolicy: FeedChangePolicy.Reject
    });
    final run = ProcessRun(recipe,
      straightPath(), simulatedDevice("reject.rate"), "reject.rate",
      materia.process.ProcessMotionState.planned(MotionSession()));
    run.start();
    run.update(0.0);
    run.takeProgram();
    var rejected = false;
    try run.requestFeed(0.15, 0.2) catch (_:Exception) rejected = true;
    check(rejected && run.state == ProcessRunState.Active,
      "Reject refuses a feed override without changing the active run");
  }

  static function pauseOverride():Void {
    final recipe = ProcessRecipe({
      minSpeed: 0.05,
      maxSpeed: 0.2,
      nominalSpeed: 0.1,
      standoff: 0.01,
      orientationPolicy: OrientationPolicy.Interpolated,
      passSpacing: 0.02,
      quantityPerDistance: 0.4,
      triggerLeadSeconds: 0.0,
      recoveryBackoff: 0.03,
      feedChangePolicy: FeedChangePolicy.Pause
    });
    final run = ProcessRun(recipe, straightPath(), simulatedDevice("pause.rate"), "pause.rate",
      materia.process.ProcessMotionState.planned(MotionSession()));
    run.start();
    run.update(0.0);
    run.requestFeed(0.15, 0.0);
    var blocked = false;
    try run.takeProgram() catch (_:Exception) blocked = true;
    check(blocked && run.state == ProcessRunState.Ready, "Pause prevents a program from starting at an override feed");
    run.requestFeed(0.1, 0.0);
    run.takeProgram();
    run.requestFeed(0.15, 0.2);
    run.update(0.2);
    check(run.state == ProcessRunState.ControlledInterruption,
      "Pause holds the process while feed differs from nominal");
    run.requestFeed(0.1, 0.2);
    run.update(0.2);
    check(run.state == ProcessRunState.Recovery, "Pause recovers when nominal feed returns");
    run.takeProgram();
  }

  static function straightPath():PosePath {
    final start = PoseWaypoint(Transform3(0.0, 0.0, 0.0), 0.001, 0.001);
    final end = PoseWaypoint(Transform3(1.0, 0.0, 0.0), 0.001, 0.001);
    return PosePath("work", [PoseLine(start, end, OrientationPolicy.Interpolated, 0.1, 0.1)]);
  }

  static function simulatedDevice(channel:String):ChannelProcessDevice {
    final adapter = ChannelToolAdapter();
    adapter.bind(channel, _ -> {});
    return ChannelProcessDevice(adapter, channel, () -> Int64.ofInt(0));
  }

  static function firstRate(program:materia.motion.program.MotionProgram):Float {
    for (op in program.ops) {
      if (op is MotionOp.FollowPath(_, _, _, events)) {
        return switch events[0].value {
          case EventValue.Analog(rate):
            rate;
          case _:
            -1.0;
        };
      }
    }
    return -1.0;
  }

  static function firstX(program:materia.motion.program.MotionProgram):Float {
    for (op in program.ops) {
      if (op is MotionOp.MoveL(pose, _, _, _)) {
        return pose.x;
      }
    }
    return -1.0;
  }

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
