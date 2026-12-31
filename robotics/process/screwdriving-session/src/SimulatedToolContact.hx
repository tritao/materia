package materia.process.screwdriving.session;

import materia.robot.runtime.RobotContact;
import materia.robot.runtime.RobotContactOtherKind;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationStepObserver;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Publishes fresh digital contact only when the screwdriver bit's front profile touches CAD. */
class SimulatedToolContact implements SimulationStepObserver {
  var nextSequence:Int64 = Int64.ofInt(0);

  public function new(final simulation:Simulation,
      final runtime:RobotRuntime,
      final robotIndex:Int,
      final linkIndex:Int,
      final sensorId:String,
      final tcp:Transform3) {
    if (simulation == null
      || runtime == null || !simulation.ownsRobot(runtime) || robotIndex < 0 || linkIndex < 0 || sensorId == null
      || sensorId == "" || tcp == null) {
      throw "Simulated contact needs its mounted robot link, sensor and TCP";
    }
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    // Timestamp the geometry observation on the robot's own clock. The
    // session callback time can stay monotonic across a physics reset while
    // the robot starts a new source-clock epoch at zero.
    final jointTime = runtime.jointObservation().sourceTimestampNs;
    final link = simulation.linkPose(robotIndex, linkIndex);
    final worldLink = Transform3.from(Vec3(link.position[0], link.position[1], link.position[2]),
      Quat(link.rotation[0], link.rotation[1], link.rotation[2], link.rotation[3]));
    final worldTcp = worldLink.compose(tcp);
    var touching = false;
    final contacts = simulation.robotContacts(runtime);
    for (contact in contacts) {
      if (contact != null
        && contact.active && contact.linkIndex == linkIndex && (contact.otherKind == RobotContactOtherKind.Object
        || contact.otherKind == RobotContactOtherKind.RobotLink) && contact.position != null) {
        final hit = nearTip(contact, worldTcp);
        if (hit) touching = true;
      }
    }
    nextSequence = Int64.add(nextSequence, Int64.ofInt(1));
    runtime.publishSensorFrame(sensorId, [touching ? 1.0 : 0.0], nextSequence, jointTime, runtime.sourceClockId);
  }

  function nearTip(contact:RobotContact, worldTcp:Transform3):Bool {
    if (contact == null
      || !contact.active || contact.linkIndex != linkIndex || (contact.otherKind != RobotContactOtherKind.Object
      && contact.otherKind != RobotContactOtherKind.RobotLink) || contact.position == null) {
      return false;
    }
    final point = worldTcp.inverse().transformPointVec(contact.position);
    // The CAD bit's front profile is at the declared TCP. Side contact on its
    // shank or sleeve must not masquerade as a touch-probe observation.
    final radius = materia.process.tool.ToolContactProfile.FRONT_RADIUS_METERS;
    return point.z >= -0.001 && point.z <= 0.001 && point.x * point.x + point.y * point.y <= radius * radius;
  }

  public function reset():Void {
    // RobotRuntime retains the last published frame across a physics reset,
    // so this source's sequence must remain monotonic for the runtime's life.
  }
}
