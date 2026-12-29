package materia.robot.world;

import materia.robot.core.RobotId;
import materia.robot.core.RobotSnapshot;

import std.Int64;
/** Immutable-by-ownership view of all observable world state. */
class WorldSnapshot {
  /** Zero for a mixed-clock world; inspect each robot's source timestamp. */
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  final robotMap:Map<RobotId, RobotSnapshot>;

  public function new(public final sequence:Int,
      public final topologyRevision:Int,
      sourceTimestampNs:Int64,
      source:Map<RobotId, RobotSnapshot>,
      ?receivedTimestampNs:Int64) {
    this.sourceTimestampNs = sourceTimestampNs;
    this.receivedTimestampNs = receivedTimestampNs ?? Int64.ofInt(0);
    robotMap = Map<RobotId, RobotSnapshot>();
    for (id => entry in source) {
      final value = entry;
      if (value != null) {
        robotMap.set(id,
          RobotSnapshot(value.id, value.sourceSequence, value.sourceTimestampNs, {
            positions: value.positions.toArray(),
            velocities: value.velocities.toArray(),
            efforts: value.efforts.toArray(),
            setpointPositions: value.setpointPositions.toArray()
          }, value.mode, value.faultCode, {
            receivedTimestampNs: value.receivedTimestampNs,
            sensors: value.sensors.toArray(),
            sourceClockId: value.sourceClockId,
            receivedClockId: value.receivedClockId,
            safety: value.safety,
            trajectoryQueueDepth: value.trajectoryQueueDepth,
            trajectoryActive: value.trajectoryActive,
            trajectoryTimeNs: value.trajectoryTimeNs,
            trajectoryDurationNs: value.trajectoryDurationNs,
            trajectoryTag: value.trajectoryTag,
            trajectoryTagTimeNs: value.trajectoryTagTimeNs,
            sessionState: value.sessionState,
            activePlanId: value.activePlanId,
            committedUntilNs: value.committedUntilNs,
            queueEndTimeNs: value.queueEndTimeNs,
            streamSequences: value.streamSequences
          }));
      }
    }
  }

  /** Looks up one immutable robot observation by logical ID. */
  public function robot(id:RobotId):Null<RobotSnapshot> return robotMap.get(id);

  public function robotIds():Array<RobotId> {
    final result:Array<RobotId> = [];
    for (id in robotMap.keys()) result.push(id);
    result.sort((left, right) -> std.Comparison.compare(left, right));
    return result;
  }

  /** Returns a copy of the immutable observations in deterministic ID order. */
  public function robots():Array<RobotSnapshot> {
    final result:Array<RobotSnapshot> = [];
    for (id in robotIds()) {
      final snap = robotMap.get(id);
      if (snap != null) result.push(snap);
    }
    return result;
  }
}
