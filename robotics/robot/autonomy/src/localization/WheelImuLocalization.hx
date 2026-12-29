package materia.robot.localization;

import materia.robot.autonomy.mobile.DifferentialOdometry;
import materia.robot.autonomy.mobile.MobileBase;
import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.model.RobotModel;
import materia.spatial.Pose2;
import std.Int64;

/** Optional frames, fusion weight, noise, freshness, and mount settings for WheelImuLocalization. */
typedef WheelImuOptions = {
  ?referenceFrame:String,
  ?bodyFrame:String,
  ?fusionWeight:Float,
  ?imuYawVariance:Float,
  ?maximumAgeNs:Float,
  ?sensorFrameId:String,
  ?mountRotation:Array<Float>
}

/** Wheel displacement with heading increments corrected by the IMU gyro z rate. */
class WheelImuLocalization implements Localization {
  public final referenceFrame:String;
  public final bodyFrame:String;
  public final fusionWeight:Float;
  public final imuYawVariance:Float;
  public final sensorFrameId:Null<String>;
  public final maximumAgeNs:Int64;

  final odometry:DifferentialOdometry;
  final mountRotation:Array<Float>;
  var pose:Pose2 = Pose2();
  var previousTimestamp:Null<Int64> = null;
  var previousClock:Null<String> = null;
  var variancePosition:Float = 0.0;
  var varianceYaw:Float = 0.0;
  var currentState:Null<LocalizationState> = null;

  /** `options.mountRotation` is the sensor's xyzw orientation in the body frame. */
  public function new(public final base:MobileBase,
      public final imuSensorId:String,
      ?options:WheelImuOptions) {
    final referenceFrame = options?.referenceFrame ?? "odom";
    final bodyFrame = options?.bodyFrame ?? "base";
    final fusionWeight = options?.fusionWeight ?? 0.5;
    final imuYawVariance = options?.imuYawVariance ?? 0.01;
    final maximumAgeNs = options?.maximumAgeNs ?? 200000000.0;
    final sensorFrameId = options?.sensorFrameId;
    final mountRotation = options?.mountRotation;
    if (base == null
      || imuSensorId == null || imuSensorId == "" || referenceFrame == null || referenceFrame == ""
      || bodyFrame == null || bodyFrame == "" || referenceFrame == bodyFrame || !Math.isFinite(fusionWeight)
      || fusionWeight < 0.0 || fusionWeight > 1.0 || !Math.isFinite(imuYawVariance) || imuYawVariance < 0.0
      || !Math.isFinite(maximumAgeNs) || maximumAgeNs <= 0.0 || maximumAgeNs > 1.0e15 || (sensorFrameId != null
      && sensorFrameId == "")) {
      throw "Wheel and IMU localization configuration is invalid";
    }
    final configuredOdometry = base.driveModel.createOdometry();
    if (configuredOdometry == null) throw "Wheel and IMU localization requires differential wheel odometry";
    final rotation = mountRotation ?? [0.0, 0.0, 0.0, 1.0];
    if (rotation.length != 4) throw "IMU mount rotation requires an xyzw quaternion";
    var norm = 0.0;
    for (component in rotation) {
      if (!Math.isFinite(component)) throw "IMU mount rotation must be finite";
      norm += component * component;
    }
    if (norm < 1e-12) throw "IMU mount rotation must be nonzero";
    this.referenceFrame = referenceFrame;
    this.bodyFrame = bodyFrame;
    this.fusionWeight = fusionWeight;
    this.imuYawVariance = imuYawVariance;
    this.sensorFrameId = sensorFrameId;
    this.maximumAgeNs = Int64.fromFloat(maximumAgeNs);
    this.odometry = configuredOdometry;
    this.mountRotation = [for (component in rotation) component / Math.sqrt(norm)];
  }

  /** Resolves the IMU and its mount from the authored model. */
  public static function fromRobotModel(base:MobileBase,
      model:RobotModel,
      imuSensorId:String,
      bodyLinkId:String,
      ?options:WheelImuOptions):WheelImuLocalization {
    if (model == null || imuSensorId == null
      || imuSensorId == "") {
      throw "Model-driven IMU localization requires a robot model and sensor ID";
    }
    var sensor:Null<materia.robot.model.Sensor> = null;
    for (candidate in model.sensors) {
      if (candidate != null && candidate.id == imuSensorId) {
        if (sensor != null) throw 'IMU sensor ID "$imuSensorId" is ambiguous';
        sensor = candidate;
      }
    }
    if (sensor == null || sensor.kind != "imu") throw 'IMU sensor "$imuSensorId" is missing or not an imu';
    final frameId = sensor.frame?.id ?? bodyLinkId;
    if (sensor.frame != null && sensor.frame.link.id
      != bodyLinkId) {
      throw 'IMU sensor "$imuSensorId" must be mounted on body link "$bodyLinkId"';
    }
    return WheelImuLocalization(base,
      imuSensorId,
      {
        referenceFrame: options?.referenceFrame,
        bodyFrame: options?.bodyFrame,
        fusionWeight: options?.fusionWeight,
        imuYawVariance: options?.imuYawVariance,
        maximumAgeNs: options?.maximumAgeNs,
        sensorFrameId: frameId,
        mountRotation: sensor.frame?.rotation
      });
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    if (snapshot == null) throw "Wheel and IMU localization requires a robot snapshot";
    odometry.update(snapshot);
    final clockChanged = previousClock != null && previousClock != snapshot.sourceClockId;
    final prevTimestamp = previousTimestamp;
    final advancing = prevTimestamp != null && !clockChanged && Int64.compare(snapshot.sourceTimestampNs,
      prevTimestamp) > 0;
    final wheelHeading = advancing ? odometry.lastHeadingChange : 0.0;
    final distance = advancing ? odometry.lastDistance : 0.0;
    var heading = wheelHeading;
    final imu = advancing ? latestImu(snapshot) : null;
    if (imu != null && prevTimestamp != null) {
      final intervalSeconds = Int64.toFloat(Int64.sub(snapshot.sourceTimestampNs, prevTimestamp)) * 1e-9;
      final gyroHeading = imu * intervalSeconds;
      heading += fusionWeight * Pose2.wrapAngle(gyroHeading - wheelHeading);
      varianceYaw += imuYawVariance * intervalSeconds * intervalSeconds;
    }
    pose = pose.integrateDisplacement(distance, heading);
    variancePosition += 0.01 * Math.abs(distance);
    varianceYaw += 0.02 * Math.abs(wheelHeading);
    if (!advancing && (previousTimestamp == null || clockChanged)) {
      previousTimestamp = snapshot.sourceTimestampNs;
      previousClock = snapshot.sourceClockId;
    } else if (advancing) previousTimestamp = snapshot.sourceTimestampNs;
    currentState = LocalizationState(snapshot.sourceSequence, pose, referenceFrame, bodyFrame,
      PoseCovariance2(variancePosition, 0.0, 0.0, variancePosition, 0.0, varianceYaw), LocalizationQuality.Degraded, {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
    return currentState;
  }

  public function state():Null<LocalizationState> return currentState;

  public function reset(?newPose:Pose2):Void {
    pose = newPose == null ? Pose2() : Pose2(newPose.x, newPose.y, newPose.yaw);
    odometry.reset();
    previousTimestamp = null;
    previousClock = null;
    variancePosition = 0.0;
    varianceYaw = 0.0;
    currentState = null;
  }

  function latestImu(snapshot:RobotSnapshot):Null<Float> {
    var selected:Null<SensorFrame> = null;
    for (frame in snapshot.sensors.toArray()) {
      if (frame == null || frame.sensorId != imuSensorId || frame.kind != "imu"
        || (sensorFrameId != null && frame.frameId != sensorFrameId) || frame.values.length < 3) {
        continue;
      }
      var age:Null<Int64> = null;
      if (frame.sourceClockId == snapshot.sourceClockId) {
        age = Int64.sub(snapshot.sourceTimestampNs,
          frame.sourceTimestampNs);
      }
      else if (frame.receivedClockId == snapshot.receivedClockId) {
        age = Int64.sub(snapshot.receivedTimestampNs,
          frame.receivedTimestampNs);
      }
      if (age == null) continue;
      var absoluteAge:Int64 = age;
      if (Int64.compare(absoluteAge, Int64.ofInt(0)) < 0) absoluteAge = Int64.sub(Int64.ofInt(0), absoluteAge);
      if (Int64.compare(absoluteAge, maximumAgeNs) > 0) continue;
      if (selected == null || Int64.compare(frame.sourceTimestampNs, selected.sourceTimestampNs) > 0) selected = frame;
    }
    if (selected == null) return null;
    final x = selected.values.get(0);
    final y = selected.values.get(1);
    final z = selected.values.get(2);
    if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(z)) return null;
    // Rotate the sensor-frame angular velocity into the body frame, then use z.
    final qx = mountRotation[0];
    final qy = mountRotation[1];
    final qz = mountRotation[2];
    final qw = mountRotation[3];
    return 2.0 * (qx * qz - qw * qy) * x + 2.0 * (qy * qz + qw * qx) * y + (1.0 - 2.0 * (qx * qx + qy * qy)) * z;
  }
}
