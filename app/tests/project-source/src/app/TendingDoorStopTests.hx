package app;

import materia.assembly.AssemblyFrames;
import materia.robot.execution.ProcessEventValue;
import materia.toolpath.motion.CncSessionProvider;

/** Isolates the real cell's pneumatic door and cushion from CNC/handling sequencing. */
@:access(materia.machine.sim.ui.ApplicationSimulation) @:access(materia.machine.sim.runtime.SimulationRuntime)
@:access(materia.toolpath.motion.ToolpathPlayer)
@:access(materia.toolpath.motion.CncProgramPlayer)
class TendingDoorStopTests {
  public static function run(root:String):Void {
    final cell = MachineTendingProjectTests.openTendingCell(root);
    final simulation = cell.simulation;
    final session = cell.session;
    var phase = "setup";
    final originalMembers = simulation.members.copy();
    try {
      final mission = materia.process.session.MissionSessionProvider.player(simulation);
      final cnc = CncSessionProvider.player(simulation);
      final physics = simulation.activeSession();
      if (mission == null || cnc == null || physics == null) throw "Door fixture lost its live cell";
      // The real fluid circuit, robot runtimes and collision geometry keep stepping;
      // only the two programs that would overwrite the valve commands are omitted.
      simulation.members.remove(mission);
      simulation.members.remove(cnc);
      final machine = cnc.robot;
      final joint = machine.robot.description().joints.indexOf("mill/door");
      if (joint < 0) throw "Door fixture has no door joint";
      final drives = [for (drive in machine.blueprint.cylinderDrives) if (drive.joint == joint) drive];
      if (drives.length != 1) throw "Door fixture needs its unique physical cylinder";
      final drive = drives[0];
      final limits = machine.blueprint.joints[joint];
      println('door stop: moving mass ${machine.blueprint.links[limits.childLink].mass} kg, '
        + 'time constant ${limits.limitTimeConstant} s, cushion ${limits.overtravel * 1000} mm, '
        + 'rated force ${drive.extensionForce}/${drive.retractionForce} N');
      final parked = materia.spatial.Transform3(10, 10, -10);
      physics.stop();
      final obstructions = [
        for (_ in 0...3) physics.createActor([materia.sim.SimShape.box(0.005, 0.008, 0.005)], [parked])
      ];
      // Publish the first completed physics snapshot before reading raw joints.
      simulation.step();
      function now():Float return Present.of(physics).simulationTime();
      function position():Float return Present.of(simulation.simulation).jointSample(Present.of(cnc).machineRobotIndex,
        joint).get_position();
      function command(open:Bool):Void {
        final toA = open ? drive.extendSign > 0 : drive.extendSign < 0;
        if (drive.channelB == null) {
          machine.runtime.writeOutput(drive.channelA, ProcessEventValue.Digital(toA != drive.normallyToA));
        }
        else {
          machine.runtime.writeOutput(drive.channelA, ProcessEventValue.Digital(toA));
          machine.runtime.writeOutput(drive.channelB, ProcessEventValue.Digital(!toA));
        }
      }
      var low = Math.POSITIVE_INFINITY;
      var high = Math.NEGATIVE_INFINITY;
      function step():Void {
        simulation.step();
        final q = position();
        low = Math.min(low, q);
        high = Math.max(high, q);
        ProjectSourceTestSupport.check(q >= limits.lowerLimit - limits.overtravel
          && q <= limits.upperLimit + limits.overtravel,
          'Door stays inside its declared cushion in $phase at ${now()} s: $q m, velocity ${Present.of(simulation.simulation).jointSample(Present.of(cnc).machineRobotIndex, joint).get_velocity()} m/s');
      }
      function hold(seconds:Float):Void {
        final until = now() + seconds;
        while (now() < until) step();
      }
      function travel(open:Bool):Void {
        phase = open ? "opening" : "closing";
        command(open);
        final target = open ? limits.upperLimit : limits.lowerLimit;
        final deadline = now() + 8;
        while (Math.abs(position() - target) > 0.0005 && now() < deadline) step();
        ProjectSourceTestSupport.check(Math.abs(position() - target) <= 0.0005, 'Door reaches its $phase switch');
        hold(1);
      }
      for (cycle in 0...3) {
        final obstruction = obstructions[cycle];
        travel(true);
        final frame = mission.handling.partFrame("mill/doorSlider");
        final bounds = mission.handling.partBounds("mill/doorSlider");
        final point = AssemblyFrames.transformPoint(frame,
          bounds.minimum[0] - 0.05,
          (bounds.minimum[1] + bounds.maximum[1]) / 2,
          (bounds.minimum[2] + bounds.maximum[2]) / 2);
        obstruction.pushKeyframe(now(),
          [materia.spatial.Transform3(point.x, point.y, point.z, frame.qx, frame.qy, frame.qz, frame.qw)]);
        phase = "closing against the rail obstruction";
        command(false);
        hold(1);
        ProjectSourceTestSupport.check(position() > limits.lowerLimit + 0.01,
          "The physical rail obstruction prevents closure");
        phase = "releasing the obstruction and reversing to the open stop";
        // Withdraw vertically at 0.1 m/s before parking a body that no longer touches the rail.
        obstruction.pushKeyframe(now(),
          [materia.spatial.Transform3(point.x, point.y, point.z, frame.qx, frame.qy, frame.qz, frame.qw)]);
        obstruction.pushKeyframe(now() + 0.5,
          [materia.spatial.Transform3(point.x, point.y, point.z + 0.05, frame.qx, frame.qy, frame.qz, frame.qw)]);
        hold(0.5);
        obstruction.pushKeyframe(now(), [parked]);
        command(true);
        hold(4);
        travel(false);
        println('door stop cycle ${cycle + 1}: bounds ${low * 1000}..${high * 1000} mm');
      }
    } catch (error:Exception) {
      simulation.members = originalMembers;
      try simulation.dispose() catch (_:Exception) {}
      try session.dispose() catch (_:Exception) {}
      throw 'Door stop $phase: $error';
    }
    simulation.members = originalMembers;
    simulation.dispose();
    session.dispose();
  }
}
