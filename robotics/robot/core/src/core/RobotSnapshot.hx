package materia.robot.core;

import std.Int64;
import std.collections.ReadonlyArray;
/** Joint position, velocity, effort, and setpoint arrays (or pre-owned immutable buffers). */
typedef RobotJointState = {
  ?positions:Array<Float>,
  ?velocities:Array<Float>,
  ?efforts:Array<Float>,
  ?setpointPositions:Array<Float>,
  ?positionsOwned:ImmutableFloatArray,
  ?velocitiesOwned:ImmutableFloatArray,
  ?effortsOwned:ImmutableFloatArray,
  ?setpointOwned:ImmutableFloatArray
}

/** Optional clocks, sensors, safety, trajectory queue, and session metadata for a RobotSnapshot. */
typedef RobotSnapshotOptions = {
  ?receivedTimestampNs:Int64,
  ?sensors:Array<SensorFrame>,
  ?sourceClockId:String,
  ?receivedClockId:String,
  ?safety:Int,
  ?trajectoryQueueDepth:Int,
  ?trajectoryActive:Bool,
  ?trajectoryTimeNs:Int64,
  ?trajectoryDurationNs:Int64,
  ?trajectoryTag:Int64,
  ?trajectoryTagTimeNs:Int64,
  ?sessionState:Int,
  ?activePlanId:Int64,
  ?committedUntilNs:Int64,
  ?queueEndTimeNs:Int64,
  ?streamSequences:ReadonlyArray<materia.robot.streams.StreamSequence>
}

/** Transport-independent immutable observation of one logical robot. */
class RobotSnapshot {
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  public final sessionState:Int;
  public final positions:ImmutableFloatArray;
  public final velocities:ImmutableFloatArray;
  public final efforts:ImmutableFloatArray;
  public final sensors:ImmutableSensorArray;
  final sequences:Array<materia.robot.streams.StreamSequence>;
  public var streamSequences:ReadonlyArray<materia.robot.streams.StreamSequence> {
    get return sequences;
  }
  /** Current runtime safety state: ready, stopping, emergency-stop, or fault. */
  public final safety:Int;
  /** Number of timestamped trajectory points currently owned by the runtime. */
  public final trajectoryQueueDepth:Int;
  /** Whether the runtime is currently consuming a timestamped trajectory. */
  public final trajectoryActive:Bool;
  /** Runtime trajectory clock, in the runtime's owner timebase. */
  public final trajectoryTimeNs:Int64;
  /** Timestamp of the last point currently owned by the runtime. */
  public final trajectoryDurationNs:Int64;
  /** Stable identity of the chunk currently running or last stopped. */
  public final trajectoryTag:Int64;
  /** Time within trajectoryTag, in nanoseconds. */
  public final trajectoryTagTimeNs:Int64;
  public final activePlanId:Int64;
  public final committedUntilNs:Int64;
  public final queueEndTimeNs:Int64;
  /**
   * Where the robot holds each joint and anchors the next plan: the last
   * commanded position, which a measured position may miss by a step or a
   * following error. A plan started while idle begins here. Equals
   * `positions` where the source does not report it.
   */
  public final setpointPositions:ImmutableFloatArray;

  public function new(public final id:RobotId,
      public final sourceSequence:Int64,
      public final sourceTimestampNs:Int64,
      joints:RobotJointState,
      public final mode:Int,
      public final faultCode:Int,
      ?options:RobotSnapshotOptions) {
    this.receivedTimestampNs = options?.receivedTimestampNs ?? Int64.ofInt(0);
    this.sourceClockId = options?.sourceClockId ?? "unspecified";
    this.receivedClockId = options?.receivedClockId ?? "robotkit.monotonic";
    this.sessionState = options?.sessionState ?? 0;
    this.positions = joints.positionsOwned ?? ImmutableFloatArray(joints.positions ?? []);
    this.velocities = joints.velocitiesOwned ?? ImmutableFloatArray(joints.velocities ?? []);
    this.efforts = joints.effortsOwned ?? ImmutableFloatArray(joints.efforts ?? []);
    final frames = options?.sensors ?? [];
    this.sensors = ImmutableSensorArray([for (frame in frames)
      if (materia.robot.streams.SensorStreamSample.smallControlFrame(frame)) frame]);
    sequences = options?.streamSequences?.copy()
      ?? [for (frame in frames) materia.robot.streams.StreamSequence(frame.sensorId,
      frame.kind,
      frame.sequence,
      frame.sourceClockId)];
    this.safety = options?.safety ?? 0;
    this.trajectoryQueueDepth = options?.trajectoryQueueDepth ?? 0;
    this.trajectoryActive = options?.trajectoryActive == true;
    this.trajectoryTimeNs = options?.trajectoryTimeNs ?? Int64.ofInt(0);
    this.trajectoryDurationNs = options?.trajectoryDurationNs ?? Int64.ofInt(0);
    this.trajectoryTag = options?.trajectoryTag ?? Int64.ofInt(0);
    this.trajectoryTagTimeNs = options?.trajectoryTagTimeNs ?? Int64.ofInt(0);
    this.activePlanId = options?.activePlanId ?? Int64.ofInt(0);
    this.committedUntilNs = options?.committedUntilNs ?? Int64.ofInt(0);
    this.queueEndTimeNs = options?.queueEndTimeNs ?? Int64.ofInt(0);
    final setpointOwned = joints.setpointOwned;
    final setpointRaw = joints.setpointPositions;
    this.setpointPositions = if (setpointOwned != null) setpointOwned
      else if (setpointRaw != null) ImmutableFloatArray(setpointRaw)
      else this.positions;
  }

}
