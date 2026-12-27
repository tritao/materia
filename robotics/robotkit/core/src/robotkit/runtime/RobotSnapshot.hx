package robotkit.runtime;

import RobotKitRuntime;
import robotkit.core.ImmutableFloatArray;
import robotkit.core.ImmutableSensorArray;
import robotkit.core.SensorFrame;
import std.Int64;
import std.collections.ReadonlyArray;

/** Runtime mode, safety, endpoint, and fault codes for a runtime RobotSnapshot. */
typedef RuntimeStatusState = {
  mode:Int,
  safety:Int,
  endpoint:Int,
  faultCode:Int
}

/** Joint position, velocity, effort, and setpoint arrays (or pre-owned immutable buffers). */
typedef RuntimeJointState = {
  ?q:ReadonlyArray<Float>,
  ?dq:ReadonlyArray<Float>,
  ?effort:ReadonlyArray<Float>,
  ?setpoint:Array<Float>,
  ?qOwned:ImmutableFloatArray,
  ?dqOwned:ImmutableFloatArray,
  ?effortOwned:ImmutableFloatArray,
  ?setpointOwned:ImmutableFloatArray
}

/** Optional receipt time, sensors, trajectory queue, revisions, and session metadata for a runtime RobotSnapshot. */
typedef RuntimeSnapshotOptions = {
  ?receivedTimestampNs:Int64,
  ?sensors:Array<SensorFrame>,
  ?sensorsOwned:ImmutableSensorArray,
  ?trajectoryQueueDepth:Int,
  ?trajectoryActive:Bool,
  ?trajectoryTimeNs:Int64,
  ?trajectoryDurationNs:Int64,
  ?trajectoryTag:Int64,
  ?trajectoryTagTimeNs:Int64,
  ?modelRevision:Int64,
  ?calibrationRevision:Int64,
  ?sessionState:Int,
  ?activePlanId:Int64,
  ?committedUntilNs:Int64,
  ?queueEndTimeNs:Int64
}

/**
 * Immutable-by-ownership copy of one robot runtime observation.
 *
 * The arrays belong to this snapshot and are never reused by the runtime.
 * Consumers must treat them as read-only and retain the snapshot instead of
 * reaching back into mutable runtime state.
 */
class RobotSnapshot {
  static final EMPTY_FLOATS:ReadonlyArray<Float> = ReadonlyArray.fromArray([]);
  public final mode:Int;
  public final safety:Int;
  public final endpoint:Int;
  public final faultCode:Int;
  public final modelRevision:Int64;
  public final calibrationRevision:Int64;
  public final receivedTimestampNs:Int64;
  public final q:ImmutableFloatArray;
  public final dq:ImmutableFloatArray;
  public final effort:ImmutableFloatArray;
  public final sensors:ImmutableSensorArray;
  public final trajectoryQueueDepth:Int;
  public final trajectoryActive:Bool;
  public final trajectoryTimeNs:Int64;
  public final trajectoryDurationNs:Int64;
  public final trajectoryTag:Int64;
  public final trajectoryTagTimeNs:Int64;
  public final sessionState:Int;
  public final activePlanId:Int64;
  public final committedUntilNs:Int64;
  public final queueEndTimeNs:Int64;
  /** Where the runtime holds each joint and anchors the next plan (the last commanded position). */
  public final setpoint:ImmutableFloatArray;

  public function new(public final robotId:Int64,
      public final sequence:Int64,
      public final sourceTimestampNs:Int64,
      status:RuntimeStatusState,
      joints:RuntimeJointState,
      ?options:RuntimeSnapshotOptions) {
    this.mode = status.mode;
    this.safety = status.safety;
    this.endpoint = status.endpoint;
    this.faultCode = status.faultCode;
    this.modelRevision = options?.modelRevision ?? Int64.ofInt(0);
    this.calibrationRevision = options?.calibrationRevision ?? Int64.ofInt(0);
    this.receivedTimestampNs = options?.receivedTimestampNs ?? Int64.ofInt(0);
    this.q = if (joints.qOwned != null) joints.qOwned
      else if (joints.q != null) ImmutableFloatArray.copyOf(joints.q)
      else ImmutableFloatArray.EMPTY;
    this.dq = if (joints.dqOwned != null) joints.dqOwned
      else if (joints.dq != null) ImmutableFloatArray.copyOf(joints.dq)
      else ImmutableFloatArray.EMPTY;
    this.effort = if (joints.effortOwned != null) joints.effortOwned
      else if (joints.effort != null) ImmutableFloatArray.copyOf(joints.effort)
      else ImmutableFloatArray.EMPTY;
    this.sensors = options?.sensorsOwned ?? ImmutableSensorArray(options?.sensors);
    this.trajectoryQueueDepth = options?.trajectoryQueueDepth ?? 0;
    this.trajectoryActive = options?.trajectoryActive == true;
    this.trajectoryTimeNs = options?.trajectoryTimeNs ?? Int64.ofInt(0);
    this.trajectoryDurationNs = options?.trajectoryDurationNs ?? Int64.ofInt(0);
    this.trajectoryTag = options?.trajectoryTag ?? Int64.ofInt(0);
    this.trajectoryTagTimeNs = options?.trajectoryTagTimeNs ?? Int64.ofInt(0);
    this.sessionState = options?.sessionState ?? 0;
    this.activePlanId = options?.activePlanId ?? Int64.ofInt(0);
    this.committedUntilNs = options?.committedUntilNs ?? Int64.ofInt(0);
    this.queueEndTimeNs = options?.queueEndTimeNs ?? Int64.ofInt(0);
    this.setpoint = if (joints.setpointOwned != null) joints.setpointOwned
      else if (joints.setpoint != null) ImmutableFloatArray.copyOf(joints.setpoint)
      else this.q;
  }

  /** Converts the native ABI value while leaving the semantic robot ID unset. */
  @:allow(robotkit.runtime.RobotRuntime) static function fromNative(value:rk_robot_snapshot,
      layout:Array<RobotRuntimeSensorBlueprint>,
      sourceClockId:String):RobotSnapshot {
    final count = value.get_joint_count();
    var positionsOwned:ImmutableFloatArray;
    var velocitiesOwned:ImmutableFloatArray;
    var effortsOwned:ImmutableFloatArray;
    var setpointOwned:ImmutableFloatArray;
    if (count == 0) {
      positionsOwned = ImmutableFloatArray.EMPTY;
      velocitiesOwned = ImmutableFloatArray.EMPTY;
      effortsOwned = ImmutableFloatArray.EMPTY;
      setpointOwned = ImmutableFloatArray.EMPTY;
    } else {
      final positions:Array<Float> = [];
      final velocities:Array<Float> = [];
      final efforts:Array<Float> = [];
      final setpoint:Array<Float> = [];
      positions.resize(count);
      velocities.resize(count);
      efforts.resize(count);
      setpoint.resize(count);
      for (index in 0...count) {
        setpoint[index] = value.get_setpoint_position(index);
        positions[index] = value.get_position(index);
        velocities[index] = value.get_velocity(index);
        efforts[index] = value.get_effort(index);
      }
      positionsOwned = ImmutableFloatArray.wrapOwned(positions);
      velocitiesOwned = ImmutableFloatArray.wrapOwned(velocities);
      effortsOwned = ImmutableFloatArray.wrapOwned(efforts);
      setpointOwned = ImmutableFloatArray.wrapOwned(setpoint);
    }
    final sensorCount = value.get_sensor_count();
    if (sensorCount > layout.length) throw "Runtime published more sensor slots than its compiled blueprint";
    var frames:Null<Array<SensorFrame>> = null;
    for (i in 0...sensorCount) {
      final sample = value.get_sensors(i);
      if (sample.get_sequence() == Int64.ofInt(0)) continue;
      if (frames == null) frames = [];
      final config = layout[i];
      final valueCount = sample.get_value_count();
      var valuesOwned:ImmutableFloatArray;
      if (valueCount == 0) {
        valuesOwned = ImmutableFloatArray.EMPTY;
      } else {
        final offset = sample.get_value_offset();
        final values:Array<Float> = [];
        values.resize(valueCount);
        for (j in 0...valueCount) values[j] = value.get_sensor_values(offset + j);
        valuesOwned = ImmutableFloatArray.wrapOwned(values);
      }
      frames.push(SensorFrame(config.id,
        config.kind,
        config.frameId,
        sample.get_sequence(),
        sample.get_source_timestamp_ns(),
        EMPTY_FLOATS,
        {
          receivedTimestampNs: sample.get_received_timestamp_ns(),
          linkId: config.linkId,
          sourceClockId: sourceClockId,
          receivedClockId: "robotkit.monotonic",
          sharedMount: config.mount,
          valuesOwned: valuesOwned
        }));
    }
    // Standalone endpoints may only report joint state; expose configured
    // encoders from that actual state, never synthesize other sensor kinds.
    if (sensorCount == 0 && value.get_sequence() != Int64.ofInt(0)) {
      for (config in layout) {
        if (config.kind == "joint_encoder") {
          if (frames == null) frames = [];
          frames.push(SensorFrame(config.id,
            config.kind,
            config.frameId,
            value.get_sequence(),
            value.get_source_timestamp_ns(),
            EMPTY_FLOATS,
            {
              receivedTimestampNs: value.get_received_timestamp_ns(),
              linkId: config.linkId,
              sourceClockId: sourceClockId,
              receivedClockId: "robotkit.monotonic",
              sharedMount: config.mount,
              valuesOwned: positionsOwned
            }));
        }
      }
    }
    final sensorsOwned = frames == null ? ImmutableSensorArray.EMPTY : ImmutableSensorArray.wrapOwned(frames);
    return RobotSnapshot(Int64.ofInt(0),
      value.get_sequence(),
      value.get_source_timestamp_ns(),
      {
        mode: value.get_mode(),
        safety: value.get_safety(),
        endpoint: value.get_endpoint(),
        faultCode: value.get_fault_code()
      },
      {
        qOwned: positionsOwned,
        dqOwned: velocitiesOwned,
        effortOwned: effortsOwned,
        setpointOwned: setpointOwned
      },
      {
        receivedTimestampNs: value.get_received_timestamp_ns(),
        sensorsOwned: sensorsOwned,
        trajectoryQueueDepth: value.get_trajectory_queue_depth(),
        trajectoryActive: value.get_trajectory_active() != 0,
        trajectoryTimeNs: value.get_trajectory_time_ns(),
        trajectoryDurationNs: value.get_trajectory_duration_ns(),
        trajectoryTag: value.get_trajectory_tag(),
        trajectoryTagTimeNs: value.get_trajectory_tag_time_ns(),
        modelRevision: value.get_revision(),
        calibrationRevision: value.get_calibration_revision(),
        sessionState: value.get_session_state(),
        activePlanId: value.get_active_plan_id(),
        committedUntilNs: value.get_committed_until_ns(),
        queueEndTimeNs: value.get_queue_end_time_ns()
      });
  }

  /** Returns a snapshot sharing immutable joint arrays with replaced sensor frames. */
  @:allow(robotkit.runtime.RobotRuntime) function withSensors(frames:Array<SensorFrame>):RobotSnapshot return RobotSnapshot(robotId,
    sequence,
    sourceTimestampNs,
    {mode: mode, safety: safety, endpoint: endpoint, faultCode: faultCode},
    {qOwned: q, dqOwned: dq, effortOwned: effort, setpointOwned: setpoint},
    {
      receivedTimestampNs: receivedTimestampNs,
      sensorsOwned: ImmutableSensorArray.wrapOwned(frames),
      trajectoryQueueDepth: trajectoryQueueDepth,
      trajectoryActive: trajectoryActive,
      trajectoryTimeNs: trajectoryTimeNs,
      trajectoryDurationNs: trajectoryDurationNs,
      trajectoryTag: trajectoryTag,
      trajectoryTagTimeNs: trajectoryTagTimeNs,
      modelRevision: modelRevision,
      calibrationRevision: calibrationRevision,
      sessionState: sessionState,
      activePlanId: activePlanId,
      committedUntilNs: committedUntilNs,
      queueEndTimeNs: queueEndTimeNs
    });

  /** Returns an immutable copy associated with a caller-provided robot ID. */
  public function withRobotId(value:Int64):RobotSnapshot return RobotSnapshot(value,
    sequence,
    sourceTimestampNs,
    {mode: mode, safety: safety, endpoint: endpoint, faultCode: faultCode},
    {qOwned: q, dqOwned: dq, effortOwned: effort, setpointOwned: setpoint},
    {
      receivedTimestampNs: receivedTimestampNs,
      sensorsOwned: sensors,
      trajectoryQueueDepth: trajectoryQueueDepth,
      trajectoryActive: trajectoryActive,
      trajectoryTimeNs: trajectoryTimeNs,
      trajectoryDurationNs: trajectoryDurationNs,
      trajectoryTag: trajectoryTag,
      trajectoryTagTimeNs: trajectoryTagTimeNs,
      modelRevision: modelRevision,
      calibrationRevision: calibrationRevision,
      sessionState: sessionState,
      activePlanId: activePlanId,
      committedUntilNs: committedUntilNs,
      queueEndTimeNs: queueEndTimeNs
    });
}
