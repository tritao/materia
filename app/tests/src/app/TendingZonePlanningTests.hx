package app;

import cnckit.controller.RobotInterfaceChannels;
import robotkit.execution.ProcessEventValue;
import robotkit.simulation.SimulatedRobotZoneAdapter;
import robotkit.simulation.Simulation;
import std.Int64;

/** Closed/cutting protection and partially open recovery use distinct collision states. */
@:access(app.ApplicationSimulation)
@:access(robotkit.simulation.Simulation)
@:access(processkit.session.MissionPlayer)
@:access(toolpathkit.motion.ToolpathPlayer)
@:access(toolpathkit.motion.CncProgramPlayer)
class TendingZonePlanningTests {
  public static function run(root:String):Void {
    var cell = MachineTendingProjectTests.openTendingCell(root);
    try {
      var mission = processkit.session.MissionSessionProvider.player(cell.simulation),
        cnc = CncSessionProvider.player(cell.simulation);
      if (mission == null || cnc == null) throw "Zone planning fixture lost its controllers";
      function state(open:Bool, closed:Bool, cutting:Bool):{zones:Int, other:Int} {
        Present.of(cnc).robot.runtime.writeOutput(RobotInterfaceChannels.DOOR_OPEN, ProcessEventValue.Digital(open));
        Present.of(cnc).robot.runtime.writeOutput(RobotInterfaceChannels.DOOR_CLOSED,
          ProcessEventValue.Digital(closed));
        Present.of(cnc).robot.runtime.writeOutput(RobotInterfaceChannels.IN_CYCLE, ProcessEventValue.Digital(cutting));
        var snapshot = ProjectSourceTestSupport.heldSnapshot(Present.of(mission).cellCollisionSnapshot([]));
        var zones = [for (hull in snapshot.hulls) if (hull.id.startsWith("robot-zone/")) hull].length;
        return {zones: zones, other: snapshot.hulls.length - zones};
      }
      var closed = state(false, true, false), partial = state(false, false, false), open = state(true, false, false);
      var cutting = state(true, false, true);
      ProjectSourceTestSupport.check(closed.zones > 0, "Closed mill contributes its protected robot-zone geometry");
      ProjectSourceTestSupport.check(partial.zones == 0,
        "A partially open door permits collision-checked recovery retreat");
      ProjectSourceTestSupport.check(open.zones == 0, "Open idle mill permits handling access");
      ProjectSourceTestSupport.check(cutting.zones == closed.zones,
        "Cutting retains protected-zone geometry independently of door feedback");
      ProjectSourceTestSupport.check(closed.other > 0 && partial.other == closed.other && open.other == closed.other
        && cutting.other == closed.other,
        "Door, machine, robot and workpiece collision geometry remain in every planning state");
    } catch (error:Exception) {
      cell.simulation.dispose();
      cell.session.dispose();
      throw error;
    }
    cell.simulation.dispose();
    cell.session.dispose();
    checkPhysicalDoorReversal(root);
  }

  /** Inject the scanner's occupied field image, then observe the real pneumatic door, not only PLC coils. */
  static function checkPhysicalDoorReversal(root:String):Void {
    var cell = MachineTendingProjectTests.openTendingCell(root);
    try {
      var app = cell.simulation,
        mission = processkit.session.MissionSessionProvider.player(app),
        cnc = CncSessionProvider.player(app),
        active = app.activeSession();
      if (mission == null || cnc == null || active == null) throw "Door reversal fixture lost its controller";
      // Freeze the production mission: this fixture scripts cabinet requests without camera work or CNC cutting.
      ProjectSourceTestSupport.check(app.members.remove(mission),
        "The scripted door test freezes the production mission");
      var runtime = cnc.robot.runtime;
      var door = cnc.robot.robot.description().joints.indexOf("mill/door");
      var bridge = @:privateAccess cnc.interfaceBridge;
      if (door < 0 || bridge == null) throw "Door reversal fixture lost its door or scanner";
      function position():Float return Present.of(cnc).robot.robot.snapshot().positions.get(door);
      function request(channel:String, value:Bool):Void
        Present.of(mission).robot.runtime.writeOutput(channel, ProcessEventValue.Digital(value));
      function wait(label:String, condition:Void->Bool, seconds:Float):Void {
        var deadline = Present.of(active).simulationTime() + seconds;
        while (!condition() && Present.of(active).simulationTime() < deadline) app.step();
        ProjectSourceTestSupport.check(condition(),
          '$label within $seconds s (door ${position() * 1000} mm, alarm ${Present.of(cnc).interfaceAlarm})');
      }
      function doorReportsOpen():Bool {
        var outputs = @:privateAccess Present.of(bridge).lastOutputs;
        return outputs != null && outputs.doorOpen;
      }
      for (_ in 0...20) app.step();
      request(RobotInterfaceChannels.REQUEST_DOOR_OPEN, true);
      wait("The physical door opens before the intrusion test",
        () -> doorReportsOpen(),
        5);
      request(RobotInterfaceChannels.REQUEST_DOOR_OPEN, false);
      for (_ in 0...3) app.step();
      ProjectSourceTestSupport.check(!cnc.robotInZone, "The scanner sees a clear zone before closing");
      var opened = position();
      request(RobotInterfaceChannels.REQUEST_DOOR_CLOSE, true);
      wait("The physical door starts closing", () -> position() < opened - 0.03, 2);
      // Replace only this scanner's simulation adapter with an occupied field-device image.
      // Other field feedback and the valve/cylinder/contact simulation stay live.
      var physical:Simulation = Present.of(@:privateAccess app.simulation);
      for (observer in physical.stepObservers.copy())
        if ((observer.observer is SimulatedRobotZoneAdapter)) physical.removeStepObserver(observer.id);
      var scanner = (@:privateAccess bridge.sensorIds).robotZone;
      var sequence = Int64.ofInt(1);
      for (frame in runtime.snapshot().sensors.toArray()) if (frame.sensorId == scanner)
        sequence = Int64.add(frame.sequence, Int64.ofInt(1));
      runtime.publishSensorFrame(scanner, [1.0], sequence, physical.sourceTimestampNs(), runtime.sourceClockId);
      var entered = position(), least = entered;
      for (_ in 0...10) {
        app.step();
        least = Math.min(least, position());
      }
      ProjectSourceTestSupport.check(cnc.interfaceAlarm == cnckit.controller.RobotInterfaceAlarm.RobotInZone,
        "A scanner intrusion raises the typed closing-door alarm");
      var velocity = cnc.robot.robot.snapshot().velocities.get(door);
      ProjectSourceTestSupport.check(velocity > 0.0 && position() > least,
        'The latched pneumatic door reverses within 0.1 s of intrusion (velocity $velocity m/s)');
      wait("The physical door reopens while the zone remains occupied",
        () -> doorReportsOpen(),
        5);
      ProjectSourceTestSupport.check(cnc.interfaceAlarm == cnckit.controller.RobotInterfaceAlarm.RobotInZone,
        "Reopening does not clear the intrusion alarm or restart closing");
      println('tending door intrusion: reversed in <=0.1 s, additional closure ${(entered - least) * 1000} mm, reopened with alarm latched');
    } catch (error:Exception) {
      cell.simulation.dispose();
      cell.session.dispose();
      throw error;
    }
    cell.simulation.dispose();
    cell.session.dispose();
  }
}
