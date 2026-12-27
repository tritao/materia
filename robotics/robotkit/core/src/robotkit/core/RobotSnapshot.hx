package robotkit.core;

import std.Int64;
import std.collections.ReadonlyArray;
/** Transport-independent immutable observation of one logical robot. */
class RobotSnapshot {
  public final id:RobotId;
  public final sourceSequence:Int64;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final sourceClockId:String;
  public final receivedClockId:String;
  public final positions:ImmutableFloatArray;
  public final velocities:ImmutableFloatArray;
  public final efforts:ImmutableFloatArray;
  public final sensors:ImmutableSensorArray;
  final sequences:Array<robotkit.streams.StreamSequence>;
  public var streamSequences:ReadonlyArray<robotkit.streams.StreamSequence> {
    get return sequences;
  }
  public final mode:Int;
  public final faultCode:Int;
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
  public final sessionState:Int;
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

  public function new(id:RobotId,
      sourceSequence:Int64,
      sourceTimestampNs:Int64,
      positions:Array<Float>,
      velocities:Array<Float>,
      efforts:Array<Float>,
      mode:Int,
      faultCode:Int,
      ?receivedTimestampNs:Int64,
      ?sensors:Array<SensorFrame>,
      sourceClockId:String = "unspecified",
      receivedClockId:String = "robotkit.monotonic",
      safety:Int = 0,
      trajectoryQueueDepth:Int = 0,
      trajectoryActive:Bool = false,
      ?trajectoryTimeNs:Int64,
      ?trajectoryDurationNs:Int64,
      ?trajectoryTag:Int64,
      ?trajectoryTagTimeNs:Int64,
      sessionState:Int = 0,
      ?activePlanId:Int64,
      ?committedUntilNs:Int64,
      ?queueEndTimeNs:Int64,
      ?setpointPositions:Array<Float>,
      ?streamSequences:ReadonlyArray<robotkit.streams.StreamSequence>,
      ?positionsOwned:ImmutableFloatArray,
      ?velocitiesOwned:ImmutableFloatArray,
      ?effortsOwned:ImmutableFloatArray,
      ?setpointOwned:ImmutableFloatArray) {
    this.id = id;
    this.sourceSequence = sourceSequence;
    this.sourceTimestampNs = sourceTimestampNs;
    this.receivedTimestampNs = receivedTimestampNs ?? Int64.ofInt(0);
    this.sourceClockId = sourceClockId;
    this.receivedClockId = receivedClockId;
    this.positions = positionsOwned ?? new ImmutableFloatArray(positions);
    this.velocities = velocitiesOwned ?? new ImmutableFloatArray(velocities);
    this.efforts = effortsOwned ?? new ImmutableFloatArray(efforts);
    var frames = sensors ?? [];
    this.sensors = new ImmutableSensorArray([for (frame in frames)
      if (robotkit.streams.SensorStreamSample.smallControlFrame(frame)) frame]);
    sequences = streamSequences?.copy() ?? [for (frame in frames) new robotkit.streams.StreamSequence(frame.sensorId,
      frame.kind,
      frame.sequence,
      frame.sourceClockId)];
    this.mode = mode;
    this.faultCode = faultCode;
    this.safety = safety;
    this.trajectoryQueueDepth = trajectoryQueueDepth ?? 0;
    this.trajectoryActive = trajectoryActive == true;
    this.trajectoryTimeNs = trajectoryTimeNs ?? Int64.ofInt(0);
    this.trajectoryDurationNs = trajectoryDurationNs ?? Int64.ofInt(0);
    this.trajectoryTag = trajectoryTag ?? Int64.ofInt(0);
    this.trajectoryTagTimeNs = trajectoryTagTimeNs ?? Int64.ofInt(0);
    this.sessionState = sessionState;
    this.activePlanId = activePlanId ?? Int64.ofInt(0);
    this.committedUntilNs = committedUntilNs ?? Int64.ofInt(0);
    this.queueEndTimeNs = queueEndTimeNs ?? Int64.ofInt(0);
    this.setpointPositions = setpointOwned
      ?? new ImmutableFloatArray(setpointPositions == null ? positions : setpointPositions);
  }

}
