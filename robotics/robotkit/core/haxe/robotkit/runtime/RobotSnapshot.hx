package robotkit.runtime;

import RobotKitRuntime;
import robotkit.core.ImmutableFloatArray;
import robotkit.core.ImmutableSensorArray;
import robotkit.core.SensorFrame;
import std.Int64;
import std.collections.ReadonlyArray;

/**
 * Immutable-by-ownership copy of one robot runtime observation.
 *
 * The arrays belong to this snapshot and are never reused by the runtime.
 * Consumers must treat them as read-only and retain the snapshot instead of
 * reaching back into mutable runtime state.
 */
class RobotSnapshot {
  static final EMPTY_FLOATS:ReadonlyArray<Float> = ReadonlyArray.fromArray([]);
  public final robotId:Int64;
  public final modelRevision:Int64;
  public final calibrationRevision:Int64;
  public final sequence:Int64;
  public final sourceTimestampNs:Int64;
  public final receivedTimestampNs:Int64;
  public final mode:Int;
  public final safety:Int;
  public final endpoint:Int;
  public final faultCode:Int;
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

  public function new(robotId:Int64,
      sequence:Int64,
      sourceTimestampNs:Int64,
      mode:Int,
      safety:Int,
      endpoint:Int,
      faultCode:Int,
      q:ReadonlyArray<Float>,
      dq:ReadonlyArray<Float>,
      effort:ReadonlyArray<Float>,
      ?receivedTimestampNs:Int64,
      ?sensors:Array<SensorFrame>,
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
      ?queueEndTimeNs:Int64,
      ?setpoint:Array<Float>,
      ?qOwned:ImmutableFloatArray,
      ?dqOwned:ImmutableFloatArray,
      ?effortOwned:ImmutableFloatArray,
      ?setpointOwned:ImmutableFloatArray,
      ?sensorsOwned:ImmutableSensorArray) {
    this.robotId = robotId;
    this.modelRevision = modelRevision == null ? Int64.ofInt(0) : modelRevision;
    this.calibrationRevision = calibrationRevision == null ? Int64.ofInt(0) : calibrationRevision;
    this.sequence = sequence;
    this.sourceTimestampNs = sourceTimestampNs;
    this.receivedTimestampNs = receivedTimestampNs == null ? Int64.ofInt(0) : receivedTimestampNs;
    this.mode = mode;
    this.safety = safety;
    this.endpoint = endpoint;
    this.faultCode = faultCode;
    this.q = qOwned != null ? qOwned : ImmutableFloatArray.copyOf(q);
    this.dq = dqOwned != null ? dqOwned : ImmutableFloatArray.copyOf(dq);
    this.effort = effortOwned != null ? effortOwned : ImmutableFloatArray.copyOf(effort);
    this.sensors = sensorsOwned != null ? sensorsOwned : new ImmutableSensorArray(sensors);
    this.trajectoryQueueDepth = trajectoryQueueDepth == null ? 0 : trajectoryQueueDepth;
    this.trajectoryActive = trajectoryActive == true;
    this.trajectoryTimeNs = trajectoryTimeNs == null ? Int64.ofInt(0) : trajectoryTimeNs;
    this.trajectoryDurationNs = trajectoryDurationNs == null ? Int64.ofInt(0) : trajectoryDurationNs;
    this.trajectoryTag = trajectoryTag == null ? Int64.ofInt(0) : trajectoryTag;
    this.trajectoryTagTimeNs = trajectoryTagTimeNs == null ? Int64.ofInt(0) : trajectoryTagTimeNs;
    this.sessionState = sessionState == null ? 0 : sessionState;
    this.activePlanId = activePlanId == null ? Int64.ofInt(0) : activePlanId;
    this.committedUntilNs = committedUntilNs == null ? Int64.ofInt(0) : committedUntilNs;
    this.queueEndTimeNs = queueEndTimeNs == null ? Int64.ofInt(0) : queueEndTimeNs;
    this.setpoint = setpointOwned != null ? setpointOwned : ImmutableFloatArray.copyOf(setpoint == null ? q : setpoint);
  }

  /** Converts the native ABI value while leaving the semantic robot ID unset. */
  @:allow(robotkit.runtime.RobotRuntime) static function fromNative(value:rk_robot_snapshot,
      layout:Array<RobotRuntimeSensorBlueprint>,
      sourceClockId:String):RobotSnapshot {
    var count = value.get_joint_count();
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
      var positions:Array<Float> = [];
      var velocities:Array<Float> = [];
      var efforts:Array<Float> = [];
      var setpoint:Array<Float> = [];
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
    var sensorCount = value.get_sensor_count();
    if (sensorCount > layout.length) throw "Runtime published more sensor slots than its compiled blueprint";
    var frames:Null<Array<SensorFrame>> = null;
    for (i in 0...sensorCount) {
      var sample = value.get_sensors(i);
      if (sample.get_sequence() == Int64.ofInt(0)) continue;
      if (frames == null) frames = [];
      var config = layout[i];
      var valueCount = sample.get_value_count();
      var valuesOwned:ImmutableFloatArray;
      if (valueCount == 0) {
        valuesOwned = ImmutableFloatArray.EMPTY;
      } else {
        var offset = sample.get_value_offset();
        var values:Array<Float> = [];
        values.resize(valueCount);
        for (j in 0...valueCount) values[j] = value.get_sensor_values(offset + j);
        valuesOwned = ImmutableFloatArray.wrapOwned(values);
      }
      frames.push(new SensorFrame(config.id,
        config.kind,
        config.frameId,
        sample.get_sequence(),
        sample.get_source_timestamp_ns(),
        EMPTY_FLOATS,
        sample.get_received_timestamp_ns(),
        config.linkId,
        null,
        null,
        sourceClockId,
        "robotkit.monotonic",
        null,
        config.mount,
        valuesOwned));
    }
    // Standalone endpoints may only report joint state; expose configured
    // encoders from that actual state, never synthesize other sensor kinds.
    if (sensorCount == 0 && value.get_sequence() != Int64.ofInt(0)) {
      for (config in layout) if (config.kind == "joint_encoder") {
        if (frames == null) frames = [];
        frames.push(new SensorFrame(config.id,
          config.kind,
          config.frameId,
          value.get_sequence(),
          value.get_source_timestamp_ns(),
          EMPTY_FLOATS,
          value.get_received_timestamp_ns(),
          config.linkId,
          null,
          null,
          sourceClockId,
          "robotkit.monotonic",
          null,
          config.mount,
          positionsOwned));
      }
    }
    var sensorsOwned = frames == null ? ImmutableSensorArray.EMPTY : ImmutableSensorArray.wrapOwned(frames);
    return fromOwned(Int64.ofInt(0),
      value.get_sequence(),
      value.get_source_timestamp_ns(),
      value.get_mode(),
      value.get_safety(),
      value.get_endpoint(),
      value.get_fault_code(),
      positionsOwned,
      velocitiesOwned,
      effortsOwned,
      value.get_received_timestamp_ns(),
      sensorsOwned,
      value.get_trajectory_queue_depth(),
      value.get_trajectory_active() != 0,
      value.get_trajectory_time_ns(),
      value.get_trajectory_duration_ns(),
      value.get_trajectory_tag(),
      value.get_trajectory_tag_time_ns(),
      value.get_revision(),
      value.get_calibration_revision(),
      value.get_session_state(),
      value.get_active_plan_id(),
      value.get_committed_until_ns(),
      value.get_queue_end_time_ns(),
      setpointOwned);
  }

  static function fromOwned(robotId:Int64,
      sequence:Int64,
      sourceTimestampNs:Int64,
      mode:Int,
      safety:Int,
      endpoint:Int,
      faultCode:Int,
      q:ImmutableFloatArray,
      dq:ImmutableFloatArray,
      effort:ImmutableFloatArray,
      receivedTimestampNs:Int64,
      sensors:ImmutableSensorArray,
      trajectoryQueueDepth:Int,
      trajectoryActive:Bool,
      trajectoryTimeNs:Int64,
      trajectoryDurationNs:Int64,
      trajectoryTag:Int64,
      trajectoryTagTimeNs:Int64,
      modelRevision:Int64,
      calibrationRevision:Int64,
      sessionState:Int,
      activePlanId:Int64,
      committedUntilNs:Int64,
      queueEndTimeNs:Int64,
      setpoint:ImmutableFloatArray):RobotSnapshot {
    return new RobotSnapshot(robotId,
      sequence,
      sourceTimestampNs,
      mode,
      safety,
      endpoint,
      faultCode,
      EMPTY_FLOATS,
      EMPTY_FLOATS,
      EMPTY_FLOATS,
      receivedTimestampNs,
      null,
      trajectoryQueueDepth,
      trajectoryActive,
      trajectoryTimeNs,
      trajectoryDurationNs,
      trajectoryTag,
      trajectoryTagTimeNs,
      modelRevision,
      calibrationRevision,
      sessionState,
      activePlanId,
      committedUntilNs,
      queueEndTimeNs,
      null,
      q,
      dq,
      effort,
      setpoint,
      sensors);
  }

  /** Returns a snapshot sharing immutable joint arrays with replaced sensor frames. */
  @:allow(robotkit.runtime
    .RobotRuntime) function withSensors(frames:Array<SensorFrame>):RobotSnapshot return fromOwned(robotId,
    sequence,
    sourceTimestampNs,
    mode,
    safety,
    endpoint,
    faultCode,
    q,
    dq,
    effort,
    receivedTimestampNs,
    ImmutableSensorArray.wrapOwned(frames),
    trajectoryQueueDepth,
    trajectoryActive,
    trajectoryTimeNs,
    trajectoryDurationNs,
    trajectoryTag,
    trajectoryTagTimeNs,
    modelRevision,
    calibrationRevision,
    sessionState,
    activePlanId,
    committedUntilNs,
    queueEndTimeNs,
    setpoint);

  /** Returns an immutable copy associated with a caller-provided robot ID. */
  public function withRobotId(value:Int64):RobotSnapshot return fromOwned(value,
    sequence,
    sourceTimestampNs,
    mode,
    safety,
    endpoint,
    faultCode,
    q,
    dq,
    effort,
    receivedTimestampNs,
    sensors,
    trajectoryQueueDepth,
    trajectoryActive,
    trajectoryTimeNs,
    trajectoryDurationNs,
    trajectoryTag,
    trajectoryTagTimeNs,
    modelRevision,
    calibrationRevision,
    sessionState,
    activePlanId,
    committedUntilNs,
    queueEndTimeNs,
    setpoint);
}
