package materia.motion.robot;

import RobotKitRuntime;
import materia.motion.robot.HomingDriver.HomingObservation;
import materia.motion.robot.HomingDriver.HomingSwitchObservation;
import materia.robot.core.Robot;
import materia.robot.core.SensorFrame;
import materia.robot.runtime.JointSwitchFrame;

/** Reads homing observations from the same immutable snapshot as the robot's joint state.
 * Position snapshots use runtime logical coordinates, while switch captures use
 * physical endpoint coordinates. Explicit translations handle those two source
 * domains separately; velocities remain unchanged. */
class RuntimeHomingObserver {
  final axes:Map<Int, HomingAxis> = Map();

  public function new(final robot:Robot,
      axes:Array<HomingAxis>,
      final translatePosition:(Int, Float) -> Float,
      final translateEdge:(Int, Float) -> Float) {
    if (robot == null || axes == null || axes.length == 0 || translatePosition == null
      || translateEdge == null) {
      throw "Runtime homing observation requires robot, axes and coordinate translation";
    }
    final ids = Map<String, Bool>();
    for (axis in axes) {
      if (axis == null || this.axes.exists(axis.joint)) throw "Duplicate or null homing axis";
      this.axes.set(axis.joint, axis);
      for (contact in axis.switches) {
        if (ids.exists(contact.id)) throw "A homing switch belongs to multiple axes";
        ids.set(contact.id, true);
      }
    }
  }

  public function observe(joint:Int):HomingObservation {
    final axis = axes.get(joint);
    if (axis == null) throw "Homing observation requested an unknown joint";
    final snapshot = robot.snapshot();
    if (snapshot == null || joint < 0 || joint >= snapshot.positions.length || snapshot.velocities.length
      != snapshot.positions.length || snapshot.setpointPositions.length != snapshot.positions.length) {
      throw "Homing runtime returned an invalid joint observation";
    }
    if (snapshot.faultCode != 0
      || snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_FAULT
      || snapshot.safety == RobotKitRuntimeConstants.RK_SAFETY_EMERGENCY_STOP) {
      throw 'Homing runtime has a safety fault ${snapshot.faultCode} on joint $joint';
    }
    final sensorCount = snapshot.sensors.length;
    for (i in 0...sensorCount) {
      final frame = snapshot.sensors.get(i);
      if (frame == null) throw "Homing snapshot has duplicate or null sensor frames";
      for (j in (i + 1)...sensorCount) {
        final other = snapshot.sensors.get(j);
        if (other != null && other.sensorId == frame.sensorId)
          throw "Homing snapshot has duplicate or null sensor frames";
      }
    }
    final signals:Array<HomingSwitchObservation> = [];
    for (switchIndex in 0...axis.switches.length) {
      final contact = axis.switches[switchIndex];
      var frame:Null<SensorFrame> = null;
      for (i in 0...sensorCount) {
        final candidate = snapshot.sensors.get(i);
        if (candidate.sensorId == contact.id) {
          frame = candidate;
          break;
        }
      }
      if (frame == null
        || frame.frameId != contact.frameId) {
        throw 'Homing switch "${contact.id}" has no matching mounted frame';
      }
      final reading = JointSwitchFrame(frame);
      final edge = reading.closingEdgePosition;
      final translatedEdge:Null<Float> = edge == null ? null : translateEdge(joint, edge);
      // A digital-only source has no edge identity; it uses sampled-position budgets.
      final count:Null<Int> = frame.values.length == 4 ? reading.closingEdges : null;
      signals.push(HomingSwitchObservation(contact.id,
        reading.active,
        {
          sequence: frame.sequence,
          timestampNs: frame.sourceTimestampNs,
          clockId: frame.sourceClockId
        },
        {
          edgePosition: translatedEdge,
          closingEdges: count,
          capturesEdges: reading.capturesEdges
        }));
    }
    var ready = snapshot.sessionState == RobotKitRuntimeConstants.RK_SESSION_IDLE
      && snapshot.trajectoryQueueDepth == 0 && !snapshot.trajectoryActive;
    if (ready) {
      for (i in 0...snapshot.velocities.length) {
        if (Math.abs(snapshot.velocities.get(i)) > 1e-6) {
          ready = false;
          break;
        }
      }
    }
    return HomingObservation(translatePosition(joint, snapshot.positions.get(joint)),
      snapshot.velocities.get(joint),
      signals,
      snapshot.sourceTimestampNs,
      snapshot.sourceClockId,
      ready,
      translatePosition(joint, snapshot.setpointPositions.get(joint)));
  }
}
