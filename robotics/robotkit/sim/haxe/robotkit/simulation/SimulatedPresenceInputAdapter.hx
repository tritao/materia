package robotkit.simulation;

import nativekit.sim.SimObject;
import robotkit.runtime.RobotRuntime;
import robotkit.runtime.RobotRuntimeBlueprint;
import robotkit.runtime.RobotRuntimeSensorBlueprint;
import spatialkit.Transform3;
import std.Int64;

/** Samples authored cabinet presence inputs from free-object geometry after each physics tick. */
class SimulatedPresenceInputAdapter implements SimulationStepObserver {
  final simulation:Simulation;
  final runtime:RobotRuntime;
  final robotIndex:Int;
  final linkCount:Int;
  final sensors:Array<RobotRuntimeSensorBlueprint>;
  final objects:Array<SimObject>;
  var robotBodies:Null<Array<Int64>> = null;
  var sequence:Int64 = Int64.ofInt(0);

  public function new(simulation:Simulation,
      runtime:RobotRuntime,
      blueprint:RobotRuntimeBlueprint,
      robotIndex:Int,
      objects:Array<SimObject>) {
    if (simulation == null || runtime == null || blueprint == null || robotIndex < 0 || objects
      == null) {
      throw "Simulated presence inputs need a simulation, runtime, blueprint, robot and scene objects";
    }
    this.simulation = simulation;
    this.runtime = runtime;
    this.robotIndex = robotIndex;
    linkCount = blueprint.linkCount;
    this.objects = objects.copy();
    sensors = [for (sensor in blueprint.externalSensorLayout()) if (sensor.kind == "presence_input") sensor];
    var ids = new Map<String, Bool>();
    for (sensor in sensors) {
      if (sensor.id == null || sensor.id == "" || ids.exists(sensor.id)
        || sensor.link < 0 || sensor.link >= blueprint.linkCount || !Math.isFinite(sensor.maxRange)
        || sensor.maxRange <= 0.0) {
        throw 'Presence input "${sensor.id}" has an invalid mount or sensing volume';
      }
      ids.set(sensor.id, true);
    }
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    sequence = Int64.add(sequence, Int64.ofInt(1));
    for (sensor in sensors) {
      var link = simulation.linkPose(robotIndex, sensor.link);
      var parent = new Transform3(link.position[0],
        link.position[1],
        link.position[2],
        link.rotation[0],
        link.rotation[1],
        link.rotation[2],
        link.rotation[3]);
      var local = new Transform3(sensor.position.get(0),
        sensor.position.get(1),
        sensor.position.get(2),
        sensor.rotation.get(0),
        sensor.rotation.get(1),
        sensor.rotation.get(2),
        sensor.rotation.get(3));
      var mount = parent.compose(local);
      var direction = mount.transformVector(0.0, 0.0, 1.0);
      var range = sensor.maxRange;
      var volume = new Transform3(mount.x + direction.x * range * 0.5,
        mount.y + direction.y * range * 0.5,
        mount.z + direction.z * range * 0.5,
        mount.qx,
        mount.qy,
        mount.qz,
        mount.qw);
      var halfExtents = [range, range, range * 0.5];
      var present = false;
      for (object in objects) {
        if (object.overlapsVolume(volume, halfExtents)
          || (carriedByRobot(object) && object.overlapsVolumeIncludingCarried(volume, halfExtents))) {
          present = true;
          break;
        }
      }
      runtime.publishSensorFrame(sensor.id, [present ? 1.0 : 0.0], sequence, sourceTimestampNs, runtime.sourceClockId);
    }
  }

  /** Tool-mounted presence sensors (such as blow-feed receipt) still detect parts held by this robot's own tool. */
  function carriedByRobot(object:SimObject):Bool {
    var carrier = simulation.objectCarrier(object).rawValue;
    if (Int64.compare(carrier, Int64.ofInt(0)) == 0) return false;
    var bodies = robotBodies;
    if (bodies == null) {
      bodies = [for (link in 0...linkCount) simulation.linkBody(robotIndex, link).rawValue];
      robotBodies = bodies;
    }
    for (body in bodies) {
      if (Int64.compare(carrier, body) == 0) return true;
    }
    return false;
  }
}
