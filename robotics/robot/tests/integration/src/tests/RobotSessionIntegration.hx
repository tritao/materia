package tests;

import RobotKitRuntime;
import haxeon.platform.app.Runtime;
import materia.robot.client.RobotClient;
import nativekit.ffi.NativeKit;
import std.Int64;

/** Exercises controller leases, observer fanout, and reconnect sessions. */
class RobotSessionIntegration {
  public static function runDevice(host:String, port:Int):Void {
    final runtime = Runtime.start();
    final first = RobotClient("device-controller", "controller", IntegrationCredentials.controller());
    final second = RobotClient("device-reconnect", "controller", IntegrationCredentials.controller());
    var failure:Null<Exception> = null;
    try {
      first.connectWithEvents(host, port, runtime.events);
      waitFor(first,
        () -> first.hasControlLease() && first.latestState != null,
        "device controller did not connect");
      if (safetyOf(first) != RobotKitRuntimeConstants.RK_SAFETY_READY) throw "RKD6 device did not start ready";
      final syncStart = NativeKit.nk_time_now_ns();
      while (Int64.compare(Int64.sub(NativeKit.nk_time_now_ns(), syncStart), Int64.ofInt(1200000000)) < 0) {
        if (!first.poll()) first.wait(0.01);
      }
      first.submitPlan(materia.robot.execution.ExecutionPlanSubmission(Int64.ofInt(901), Int64.ofInt(1), Int64.ofInt(0),
        0, {
          position: [0.0, 0.0, 0.0],
          velocity: [0.0, 0.0, 0.0],
          acceleration: [0.0, 0.0, 0.0]
        }, [materia.robot.execution.TrajectorySegment(Int64.ofInt(0),
        Int64.ofInt(1000000000),
        [[0.0, 0.1], [0.0, 0.0], [0.0, 0.0]])], {
          positionTolerances: [0.01, 0.01, 0.01],
          endsAtRest: true
        }));
      waitFor(first,
        () -> first.latestState != null && first.latestState.q.length > 0 && first.latestState.q[0] > 0.05,
        'RKD6 plan did not reach minimal device: safety=${safetyOf(first)} '
        + 'position=${positionOf(first)} fault=${first.lastFault}');
      first.close();
      second.connectWithEvents(host, port, runtime.events);
      waitFor(second,
        () -> second.hasControlLease() && second.latestState != null,
        "device reconnect did not receive control lease");
      waitFor(second,
        () -> safetyOf(second) == RobotKitRuntimeConstants.RK_SAFETY_FAULT
        || safetyOf(second) == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
        "old plan survived controller disconnect");
      println("robotd RKD6 minimal-device integration passed");
    } catch (error:Exception) failure = error;
    first.close();
    second.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  public static function runLeaseTimeout(host:String, port:Int):Void {
    final runtime = Runtime.start();
    final controller = RobotClient("silent-controller", "controller", IntegrationCredentials.controller());
    final replacement = RobotClient("replacement-controller", "controller", IntegrationCredentials.controller());
    var failure:Null<Exception> = null;
    try {
      controller.connectWithEvents(host, port, runtime.events);
      waitFor(controller,
        () -> controller.hasControlLease() && controller.latestState != null,
        "lease test controller did not connect");
      final welcome = controller.welcome;
      if (welcome == null || welcome.leaseTimeoutMs <= 0) throw "robotd did not advertise a control lease timeout";
      final timeoutMs = welcome.leaseTimeoutMs;

      // Keep the normal event loop alive beyond one lease period to prove the
      // client renews while its TCP connection is otherwise idle.
      controller.stop("lease heartbeat test setup", true);
      waitFor(controller,
        () -> safetyOf(controller) == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
        "lease test could not establish a stopped starting state");
      controller.resetSafety();
      waitFor(controller,
        () -> safetyOf(controller) == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "lease test controller could not reset safety");
      // An unrefreshed remote velocity target must expire quickly (~100 ms) rather than running
      // until the 3 s control lease timeout.
      controller.sendJointTarget(0, 2, 1.0);
      waitFor(controller,
        () -> velocityOf(controller) == 1.0,
        "lease test velocity command did not reach robotd");
      waitFor(controller,
        () -> Math.abs(velocityOf(controller)) < 1e-3,
        "unrefreshed remote velocity target did not expire and brake to zero");

      // Keep the normal event loop alive beyond one lease period to prove the
      // client renews while its TCP connection is otherwise idle.
      controller.sendJointTarget(0, 1, 0.25);
      waitFor(controller,
        () -> Math.abs(positionOf(controller) - 0.25) < 1e-3,
        "lease test position command did not reach robotd");
      final activeStart = NativeKit.nk_time_now_ns();
      final activeDuration = Int64.fromFloat(timeoutMs * 1200000.0);
      while (Int64.compare(Int64.sub(NativeKit.nk_time_now_ns(), activeStart), activeDuration) < 0) {
        final hadEvent = controller.poll();
        if (!hadEvent) controller.wait(0.01);
      }
      if (!controller.hasControlLease()
        || Math.abs(positionOf(controller) - 0.25) > 1e-3) {
        throw "active RobotClient did not keep its control lease renewed";
      }

      // A silent controller must also lose a plan that is still in flight.
      controller.stop("prepare lease plan", false);
      waitFor(controller, () -> {
        final state = controller.latestState;
        return state != null && state.safety == RobotKitRuntimeConstants.RK_SAFETY_READY
          && state.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE && Math.abs(state.dq[0]) < 1e-3;
      }, "lease test did not settle before plan submission");
      final settled = controller.latestState;
      if (settled == null) throw "lease test has no settled state";
      final anchor = settled.q.copy();
      final anchorSequence = settled.sequence;
      controller.sendJointTargets([for (joint in 0...anchor.length) materia.robot.core.JointTarget.position(joint,
        anchor[joint])]);
      waitFor(controller, () -> {
        final state = controller.latestState;
        return state != null && Int64.compare(state.sequence, anchorSequence) > 0
          && state.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE && Math.abs(state.q[0] - anchor[0]) < 1e-6;
      }, "lease test did not establish a commanded position anchor");
      controller.submitPlan(materia.robot.execution.ExecutionPlanSubmission(Int64.ofInt(801), Int64.ofInt(1),
        Int64.ofInt(0),
        0, {
          position: anchor,
          velocity: [0.0, 0.0, 0.0],
          acceleration: [0.0, 0.0, 0.0]
        }, [for (index in 0...4) materia.robot.execution.TrajectorySegment(Int64.fromFloat(index * 2000000000.0),
        Int64.ofInt(2000000000),
        [[anchor[0] + index * 0.02, 0.01], [anchor[1], 0.0], [anchor[2], 0.0]])], {endsAtRest: false}));
      waitFor(controller,
        () -> controller.latestState != null && Int64.compare(controller.latestState.activePlanId,
        Int64.ofInt(801)) == 0,
        'lease test plan did not start: fault=${controller.lastFault} id=${controller.latestState == null ? "null" : ("" + controller.latestState.activePlanId)} safety=${controller.latestState?.safety ?? -1} q=${controller.latestState == null ? -1.0 : controller.latestState.q[0]}');

      // Do not poll, wait, or send anything during the silent interval. The
      // controller socket stays open locally while robotd's monotonic timer
      // expires the lease and applies emergency stop.
      std.time.Clock.sleep((timeoutMs + 500) / 1000.0);
      if (!controller.isConnected()) throw "silent controller observed a close before lease timeout";
      final closeWaitStart = NativeKit.nk_time_now_ns();
      final closeWaitLimit = Int64.fromFloat(1500000000.0);
      while (controller.isConnected() && Int64.compare(Int64.sub(NativeKit.nk_time_now_ns(), closeWaitStart),
        closeWaitLimit) < 0) {
        try {
          final hadEvent = controller.poll();
          if (!hadEvent) controller.wait(0.01);
        } catch (_:Exception) {
          // Socket errors are expected once robotd closes the expired lease connection.
        }
      }
      if (controller.isConnected()) throw "robotd left the silent controller socket open after lease expiry";
      controller.close();

      replacement.connectWithEvents(host, port, runtime.events);
      waitFor(replacement,
        () -> replacement.hasControlLease() && replacement.latestState != null,
        "new controller did not receive the expired lease");
      waitFor(replacement,
        () -> safetyOf(replacement) == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP
        && velocityOf(replacement) == 0.0,
        'lease expiry state mismatch: safety=${safetyOf(replacement)} '
        + 'velocity=${velocityOf(replacement)} fault=${replacement.lastFault}');
      final stoppedState = replacement.latestState;
      if (stoppedState == null) throw "new controller has no stopped state";
      final stoppedSequence = stoppedState.sequence;
      replacement.sendJointTarget(0, 2, 0.5);
      waitFor(replacement,
        () -> hasStateAfter(replacement, stoppedSequence)
        && safetyOf(replacement) == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP && velocityOf(replacement) == 0.0,
        "new lease owner moved the robot before resetting safety");
      replacement.resetSafety();
      waitFor(replacement,
        () -> safetyOf(replacement) == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "new lease owner could not explicitly reset the expired safety stop");
      println('robotd lease heartbeat and timeout test passed (${timeoutMs}ms)');
    } catch (error:Exception) failure = error;
    controller.close();
    replacement.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  public static function runLocalOwner(host:String, port:Int):Void {
    final first = RobotClient("denied-controller", "controller", IntegrationCredentials.controller());
    final observer = RobotClient("local-observer", "observer", IntegrationCredentials.observer());
    final runtime = Runtime.start();
    var failure:Null<Exception> = null;
    try {
      first.connectWithEvents(host, port, runtime.events);
      waitFor(first, () -> first.isReady(), "local-owner server did not greet client");
      if (first.hasControlLease()) throw "remote controller stole local behavior ownership";
      var rejected = false;
      try first.sendJointTarget(0, 2, 1.0) catch (_:Exception) rejected = true;
      if (!rejected) throw "remote command was accepted while local behavior owned control";
      observer.connectWithEvents(host, port, runtime.events);
      waitFor(observer, () -> observer.isReady(), "local observer did not connect");
      if (observer.hasControlLease()) throw "observer obtained local behavior control";
      final initial = positionOf(observer);
      waitFor(observer,
        () -> positionOf(observer) != initial,
        "local behavior stopped producing state after denied controller request");
      first.close();
      final afterClose = positionOf(observer);
      waitFor(observer,
        () -> positionOf(observer) != afterClose,
        "denied controller disconnect stopped local behavior");
      println("robotd local behavior ownership test passed");
    } catch (error:Exception) failure = error;
    first.close();
    observer.close();
    runtime.dispose();
    if (failure != null) throw failure;
  }

  public static function run(host:String, port:Int):Void {
    final observer = RobotClient("observer", "observer", IntegrationCredentials.observer());
    final controller = RobotClient("controller", "controller", IntegrationCredentials.controller());
    final runtime = Runtime.start();
    var observerState = false;
    observer.stateListener = _ -> observerState = true;
    var failure:Null<Exception> = null;
    var stage = "start";
    try {
      /* Connect the observer first to prove it does not permanently consume
       * the controller slot. The server promotes it out of the provisional
       * slot after reading Hello. */
      stage = "observer connect";
      observer.connectWithEvents(host, port, runtime.events);
      stage = "observer ready";
      waitFor(observer, () -> observer.isReady(), "observer did not become ready");
      if (observer.hasControlLease()) throw "observer unexpectedly received the control lease";

      stage = "controller connect";
      controller.connectWithEvents(host, port, runtime.events);
      stage = "controller ready";
      waitFor(controller,
        () -> controller.hasControlLease(),
        "controller did not receive the control lease");
      if (Int64.compare(sessionOf(observer),
        sessionOf(controller)) == 0) {
        throw "observer and controller reused a session ID";
      }

      var observerCommandRejected = false;
      try {
        observer.sendJointTarget(0, 1, 0.25);
      } catch (_:Exception) {
        observerCommandRejected = true;
      }
      if (!observerCommandRejected) throw "observer command was not rejected by the client lease boundary";
      var observerPlanRejected = false;
      try observer.submitPlan(materia.robot.execution.ExecutionPlanSubmission(Int64.ofInt(800), Int64.ofInt(1),
        Int64.ofInt(0), 0, {
          position: [0.0, 0.0, 0.0],
          velocity: [0.0, 0.0, 0.0],
          acceleration: [0.0, 0.0, 0.0]
        }, [materia.robot.execution.TrajectorySegment(Int64.ofInt(0),
        Int64.ofInt(100000000),
        [[0.0, 0.0], [0.0, 0.0], [0.0, 0.0]])])) catch (_:Exception) observerPlanRejected = true;
      if (!observerPlanRejected) throw "observer plan was not rejected by the client lease boundary";

      var observerNormalStopRejected = false;
      try observer.stop("observer normal stop", false) catch (_:Exception) observerNormalStopRejected = true;
      if (!observerNormalStopRejected)
        throw "observer non-emergency stop was not rejected by the client lease boundary";
      // Emergency stop must remain transmissible even without a control lease.
      stage = "observer emergency stop";
      observer.stop("observer emergency stop", true);
      waitFor(controller,
        () -> controller.latestState != null
        && controller.latestState.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
        "observer emergency stop did not latch emergency stop on robotd");
      controller.resetSafety("clear observer emergency stop");
      waitFor(controller,
        () -> controller.latestState != null
        && controller.latestState.safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
        "controller could not reset safety after observer emergency stop");

      stage = "controller command";
      controller.sendJointTarget(0, 1, 0.5);
      waitFor(controller,
        () -> controller.latestState != null
        && controller.latestState.q.length > 0 && controller.latestState.q[0] == 0.5,
        "controller command did not reach the runtime");
      waitFor(observer, () -> observerState, "observer did not receive read-only state fanout");
      controller.submitPlan(materia.robot.execution.ExecutionPlanSubmission(Int64.ofInt(802), Int64.ofInt(1),
        Int64.ofInt(0),
        0, {
          position: [0.0, 0.0, 0.0],
          velocity: [0.0, 0.0, 0.0],
          acceleration: [0.0, 0.0, 0.0]
        }, [materia.robot.execution.TrajectorySegment(Int64.ofInt(0),
        Int64.ofInt(100000000),
        [[0.0, 0.0], [0.0, 0.0], [0.0, 0.0]])]));
      waitFor(controller, () -> controller.lastFault != null, "rejected plan did not return a fault");
      final planFault = controller.lastFault;
      if (planFault == null || planFault.code
        != RobotKitRuntimeConstants.RK_ERROR_INVALID_STATE) {
        throw "rejected plan lost its native error code";
      }

      final oldSession = sessionOf(controller);
      stage = "controller disconnect";
      controller.close();
      waitFor(observer,
        () -> observer.latestState != null
        && observer.latestState.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP,
        "controller disconnect did not latch emergency stop");
      final reconnect = RobotClient("reconnected", "controller", IntegrationCredentials.controller());
      try {
        stage = "reconnect connect";
        reconnect.connectWithEvents(host, port, runtime.events);
        stage = "reconnect ready";
        // Welcome (with the lease) and the first State are separate messages
        // that may arrive in different reads, so wait for both before
        // checking the state the new controller inherited.
        waitFor(reconnect,
          () -> reconnect.hasControlLease() && reconnect.latestState != null,
          "reconnected controller did not receive the lease and first state");
        if (Int64.compare(oldSession,
          sessionOf(reconnect)) == 0) {
          throw "reconnect reused the old controller session ID";
        }
        if (reconnect.latestState == null
          || reconnect.latestState.safety != RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP) {
          throw "new controller did not inherit latched emergency stop";
        }
        stage = "reconnect reset";
        reconnect.resetSafety();
        waitFor(reconnect,
          () -> reconnect.latestState != null
          && reconnect.latestState.safety == RobotKitRuntimeConstants.RK_SAFETY_READY,
          "new controller could not explicitly reset safety");
        stage = "reconnect command";
        reconnect.sendJointTarget(0, 1, 0.25);
        waitFor(reconnect,
          () -> reconnect.latestState != null
          && reconnect.latestState.q.length > 0 && reconnect.latestState.q[0] == 0.25,
          "reconnected controller command did not reach runtime");
        println('robotd session test passed: observer=${sessionOf(observer)} '
          + 'controller=${oldSession} reconnect=${sessionOf(reconnect)}');
      } catch (error:Exception) {
        failure = Exception('$stage: $error');
      }
      reconnect.close();
    } catch (error:Exception) {
      failure = Exception('$stage: $error');
    }
    controller.close();
    observer.close();
    runtime.dispose();
    if (failure != null) {
      println('robotd session test failure: ${failure}');
      throw failure;
    }
  }

  static function waitFor(client:RobotClient, condition:() -> Bool, failure:String):Void {
    final start = NativeKit.nk_time_now_ns();
    final timeout = Int64.fromFloat(5000000000.0);
    while (Int64.compare(Int64.sub(NativeKit.nk_time_now_ns(), start), timeout) < 0) {
      final hadEvent = client.poll();
      if (condition()) return;
      if (!hadEvent) client.wait(0.01);
    }
    throw failure;
  }

  static function sessionOf(client:RobotClient):Int64 {
    final welcome = client.welcome;
    if (welcome == null) throw "RobotClient has no Welcome session";
    return welcome.sessionId;
  }

  static function hasStateAfter(client:RobotClient, sequence:Int64):Bool {
    final state = client.latestState;
    return state != null && Int64.compare(state.sequence, sequence) > 0;
  }

  static function positionOf(client:RobotClient):Float {
    final state = client.latestState;
    return state == null || state.q.length == 0 ? -1000.0 : state.q[0];
  }

  static function velocityOf(client:RobotClient):Float {
    final state = client.latestState;
    return state == null || state.dq.length == 0 ? -1000.0 : state.dq[0];
  }

  static function safetyOf(client:RobotClient):Int {
    final state = client.latestState;
    return state?.safety ?? -1;
  }
}
