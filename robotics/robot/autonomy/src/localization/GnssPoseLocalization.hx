package materia.robot.localization;

import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.model.RobotModel;
import materia.spatial.Pose2;
import std.Int64;

/** Local ENU origin latitude and longitude in WGS84 degrees. */
typedef GnssOrigin = {
  latitudeDegrees:Float,
  longitudeDegrees:Float
}

/** Optional variance, freshness, and sensor frame filter settings for GnssPoseLocalization. */
typedef GnssPoseOptions = {
  ?positionVarianceMetersSquared:Float,
  ?yawVarianceRadiansSquared:Float,
  ?maximumAgeNs:Float,
  ?sensorFrameId:String
}

/**
 * Converts a dual-antenna GNSS pose fix into a local ENU frame.
 *
 * Sensor values are latitude degrees, longitude degrees, and ENU yaw radians,
 * as published for a `gnss_pose` sensor. The configured antenna pose is the
 * antenna origin expressed in the robot body frame. Altitude is intentionally
 * ignored by this planar localization service. A fix is used while it lies
 * within `maximumAgeNs` of the robot snapshot, measured on its source clock
 * when that matches the snapshot's, or else on the shared local receive clock;
 * a fix from an unrelated clock is ignored. Feed valid states to
 * `PoseFusionLocalization.fuse` to correct wheel odometry.
 */
class GnssPoseLocalization implements Localization {
  static inline final WGS84_A:Float = 6378137.0;
  static inline final WGS84_F:Float = 1.0 / 298.257223563;

  public final originLatitudeDegrees:Float;
  public final originLongitudeDegrees:Float;
  public final positionVarianceMetersSquared:Float;
  public final yawVarianceRadiansSquared:Float;
  public final sensorFrameId:Null<String>;
  public final antennaPoseInBody:Pose2;
  public final maximumAgeNs:Int64;

  var originEcef:Array<Float>;
  var originSinLatitude:Float;
  var originCosLatitude:Float;
  var originSinLongitude:Float;
  var originCosLongitude:Float;
  var correction:Pose2 = Pose2();
  var pendingReset:Null<Pose2> = null;
  var lastRawPose:Null<Pose2> = null;
  var currentState:Null<LocalizationState> = null;

  public function new(public final sensorId:String,
      public final referenceFrame:String,
      public final bodyFrame:String,
      origin:GnssOrigin,
      antennaPoseInBody:Pose2,
      ?options:GnssPoseOptions) {
    final originLatitudeDegrees = origin.latitudeDegrees;
    final originLongitudeDegrees = origin.longitudeDegrees;
    final positionVarianceMetersSquared = options?.positionVarianceMetersSquared ?? 0.25;
    final yawVarianceRadiansSquared = options?.yawVarianceRadiansSquared ?? 0.04;
    final maximumAgeNs = options?.maximumAgeNs ?? 500000000.0;
    final sensorFrameId = options?.sensorFrameId;
    if (sensorId == null || sensorId == ""
      || referenceFrame == null || referenceFrame == "" || bodyFrame == null || bodyFrame == ""
      || referenceFrame == bodyFrame || !validLatitude(originLatitudeDegrees) || !validLongitude(originLongitudeDegrees)
      || antennaPoseInBody == null || !Math.isFinite(positionVarianceMetersSquared)
      || positionVarianceMetersSquared < 0.0 || !Math.isFinite(yawVarianceRadiansSquared)
      || yawVarianceRadiansSquared < 0.0 || !Math.isFinite(maximumAgeNs) || maximumAgeNs < 0.0 || maximumAgeNs > 1.0e15
      || (sensorFrameId != null && sensorFrameId == "")) {
      throw "GNSS pose localization configuration is invalid";
    }
    this.originLatitudeDegrees = originLatitudeDegrees;
    this.originLongitudeDegrees = originLongitudeDegrees;
    this.positionVarianceMetersSquared = positionVarianceMetersSquared;
    this.yawVarianceRadiansSquared = yawVarianceRadiansSquared;
    this.sensorFrameId = sensorFrameId;
    this.antennaPoseInBody = Pose2(antennaPoseInBody.x, antennaPoseInBody.y, antennaPoseInBody.yaw);
    this.maximumAgeNs = Int64.fromFloat(maximumAgeNs);

    final latitude = radians(originLatitudeDegrees);
    final longitude = radians(originLongitudeDegrees);
    originSinLatitude = Math.sin(latitude);
    originCosLatitude = Math.cos(latitude);
    originSinLongitude = Math.sin(longitude);
    originCosLongitude = Math.cos(longitude);
    originEcef = ecef(latitude, longitude);
  }

  /** Builds the GNSS source and antenna lever arm from authored robot frames. */
  public static function fromRobotModel(model:RobotModel,
      sensorId:String,
      bodyLinkId:String,
      referenceFrame:String,
      bodyFrame:String,
      origin:GnssOrigin,
      ?options:GnssPoseOptions):GnssPoseLocalization {
    if (model == null || sensorId == null
      || sensorId == "") {
      throw "Model-driven GNSS configuration requires a robot model and sensor ID";
    }
    var sensor:Null<materia.robot.model.Sensor> = null;
    for (candidate in model.sensors) {
      if (candidate != null && candidate.id == sensorId) {
        if (sensor != null) throw 'GNSS sensor ID "$sensorId" is ambiguous';
        sensor = candidate;
      }
    }
    if (sensor == null) throw 'GNSS sensor "$sensorId" is missing from the robot model';
    if (sensor.kind != "gnss_pose") throw 'Sensor "$sensorId" must use the gnss_pose kind';
    final frameTree = FrameTree2.fromRobotModel(model, bodyLinkId);
    final sensorFrame = sensor.frame?.id ?? bodyLinkId;
    var antennaPose:Pose2;
    try {
      antennaPose = frameTree.lookup(bodyLinkId, sensorFrame);
    } catch (_:Exception) {
      throw 'GNSS sensor "$sensorId" must be mounted on body link "$bodyLinkId"';
    }
    return GnssPoseLocalization(sensorId,
      referenceFrame,
      bodyFrame,
      origin,
      antennaPose,
      {
        positionVarianceMetersSquared: options?.positionVarianceMetersSquared,
        yawVarianceRadiansSquared: options?.yawVarianceRadiansSquared,
        maximumAgeNs: options?.maximumAgeNs,
        sensorFrameId: sensorFrame
      });
  }

  public function update(snapshot:RobotSnapshot):LocalizationState {
    if (snapshot == null) throw "GNSS pose localization requires a robot snapshot";
    final fix = latestFix(snapshot);
    if (fix == null) return invalidState(snapshot);

    final position = enu(fix.latitude, fix.longitude);
    final antennaPose = Pose2(position.x, position.y, fix.yaw);
    final rawPose = removeAntennaOffset(antennaPose, antennaPoseInBody);
    final resetPose = pendingReset;
    if (resetPose != null) {
      correction = resetPose.compose(inverse(rawPose));
      pendingReset = null;
    }
    lastRawPose = rawPose;
    final pose = correction.compose(rawPose);
    final rawCovariance = bodyCovariance(rawPose,
      antennaPoseInBody,
      positionVarianceMetersSquared,
      yawVarianceRadiansSquared);
    final covariance = rotateCovariance(rawCovariance, correction.yaw);
    currentState = LocalizationState(fix.sequence, pose, referenceFrame, bodyFrame, covariance,
      LocalizationQuality.Degraded, {
        sourceTimestampNs: fix.sourceTimestampNs,
        receivedTimestampNs: fix.receivedTimestampNs,
        sourceClockId: fix.sourceClockId,
        receivedClockId: fix.receivedClockId
      });
    return currentState;
  }

  public function state():Null<LocalizationState> return currentState;

  public function reset(?pose:Pose2):Void {
    final previousRaw = lastRawPose;
    if (pose == null) {
      correction = Pose2();
      pendingReset = null;
      lastRawPose = null;
    } else if (previousRaw == null) {
      pendingReset = Pose2(pose.x, pose.y, pose.yaw);
    } else {
      correction = pose.compose(inverse(previousRaw));
      pendingReset = null;
    }
    currentState = null;
  }

  function latestFix(snapshot:RobotSnapshot):Null<GnssFix> {
    var selected:Null<SensorFrame> = null;
    for (frame in snapshot.sensors.toArray()) {
      if (frame == null || frame.sensorId != sensorId
        || frame.kind != "gnss_pose" || (sensorFrameId != null && frame.frameId != sensorFrameId)
        || frame.values.length < 3 || frame.sourceClockId == null || frame.sourceClockId == ""
        || frame.receivedClockId == null || frame.receivedClockId == "") {
        continue;
      }
      // A fix newer than the robot state (negative age) is as usable as an
      // older one; both are bounded by the same window.
      final age = sampleAgeNs(frame, snapshot);
      if (age == null) continue;
      var span:Int64 = age;
      if (Int64.compare(span, Int64.ofInt(0)) < 0) span = Int64.sub(Int64.ofInt(0), span);
      if (Int64.compare(span, maximumAgeNs) > 0) continue;
      if (selected == null || Int64.compare(frame.sourceTimestampNs, selected.sourceTimestampNs) > 0) selected = frame;
    }
    if (selected == null) return null;
    final latitude = selected.values.get(0);
    final longitude = selected.values.get(1);
    final yaw = selected.values.get(2);
    if (!validLatitude(latitude) || !validLongitude(longitude) || !Math.isFinite(yaw)) return null;
    return GnssFix(selected.sequence,
      selected.sourceTimestampNs,
      selected.receivedTimestampNs,
      selected.sourceClockId,
      selected.receivedClockId,
      {latitude: latitude, longitude: longitude, yaw: yaw});
  }

  /**
   * Age of a fix at the snapshot, on the source clock when both share it, or
   * else on the shared local receive clock; null when neither is shared.
   */
  static function sampleAgeNs(frame:SensorFrame, snapshot:RobotSnapshot):Null<Int64> {
    if (frame.sourceClockId == snapshot.sourceClockId) {
      return Int64.sub(snapshot.sourceTimestampNs,
        frame.sourceTimestampNs);
    }
    if (frame.receivedClockId == snapshot.receivedClockId) {
      return Int64.sub(snapshot.receivedTimestampNs,
        frame.receivedTimestampNs);
    }
    return null;
  }

  function enu(latitudeDegrees:Float, longitudeDegrees:Float):Pose2 {
    final position = ecef(radians(latitudeDegrees), radians(longitudeDegrees));
    final dx = position[0] - originEcef[0];
    final dy = position[1] - originEcef[1];
    final dz = position[2] - originEcef[2];
    final east = -originSinLongitude * dx + originCosLongitude * dy;
    final north = -originSinLatitude
      * originCosLongitude * dx - originSinLatitude * originSinLongitude * dy + originCosLatitude * dz;
    return Pose2(east, north);
  }

  static function ecef(latitude:Float, longitude:Float):Array<Float> {
    final eccentricitySquared = WGS84_F * (2.0 - WGS84_F);
    final sinLatitude = Math.sin(latitude);
    final cosLatitude = Math.cos(latitude);
    final normalRadius = WGS84_A / Math.sqrt(1.0 - eccentricitySquared * sinLatitude * sinLatitude);
    return [
      normalRadius * cosLatitude * Math.cos(longitude),
      normalRadius * cosLatitude * Math.sin(longitude),
      normalRadius * (1.0 - eccentricitySquared) * sinLatitude
    ];
  }

  static function removeAntennaOffset(antennaPose:Pose2, antennaPoseInBody:Pose2):Pose2 {
    final bodyYaw = Pose2.wrapAngle(antennaPose.yaw - antennaPoseInBody.yaw);
    final cosine = Math.cos(bodyYaw);
    final sine = Math.sin(bodyYaw);
    return Pose2(antennaPose.x - cosine * antennaPoseInBody.x + sine * antennaPoseInBody.y,
      antennaPose.y - sine * antennaPoseInBody.x - cosine * antennaPoseInBody.y,
      bodyYaw);
  }

  static function bodyCovariance(bodyPose:Pose2,
      antennaPoseInBody:Pose2, positionVariance:Float, yawVariance:Float):PoseCovariance2 {
    final cosine = Math.cos(bodyPose.yaw);
    final sine = Math.sin(bodyPose.yaw);
    final dxYaw = sine * antennaPoseInBody.x + cosine * antennaPoseInBody.y;
    final dyYaw = -cosine * antennaPoseInBody.x + sine * antennaPoseInBody.y;
    return PoseCovariance2(positionVariance + dxYaw * dxYaw * yawVariance,
      dxYaw * dyYaw * yawVariance,
      dxYaw * yawVariance,
      positionVariance + dyYaw * dyYaw * yawVariance,
      dyYaw * yawVariance,
      yawVariance);
  }

  static function rotateCovariance(covariance:PoseCovariance2, yaw:Float):PoseCovariance2 {
    final cosine = Math.cos(yaw);
    final sine = Math.sin(yaw);
    final xx = covariance.xx;
    final xy = covariance.xy;
    final xYaw = covariance.xYaw;
    final yy = covariance.yy;
    final yYaw = covariance.yYaw;
    return PoseCovariance2(cosine * cosine * xx - 2.0 * cosine * sine * xy + sine * sine * yy,
      cosine * sine * (xx - yy) + (cosine * cosine - sine * sine) * xy,
      cosine * xYaw - sine * yYaw,
      sine * sine * xx + 2.0 * cosine * sine * xy + cosine * cosine * yy,
      sine * xYaw + cosine * yYaw,
      covariance.yawYaw);
  }

  static function inverse(pose:Pose2):Pose2 {
    final cosine = Math.cos(pose.yaw);
    final sine = Math.sin(pose.yaw);
    return Pose2(-cosine * pose.x - sine * pose.y, sine * pose.x - cosine * pose.y, -pose.yaw);
  }

  function invalidState(snapshot:RobotSnapshot):LocalizationState {
    final pose = currentState?.pose ?? Pose2();
    currentState = LocalizationState(snapshot.sourceSequence, pose, referenceFrame, bodyFrame,
      PoseCovariance2(1.0e30, 0.0, 0.0, 1.0e30, 0.0, 1.0e30), LocalizationQuality.Invalid, {
        sourceTimestampNs: snapshot.sourceTimestampNs,
        receivedTimestampNs: snapshot.receivedTimestampNs,
        sourceClockId: snapshot.sourceClockId,
        receivedClockId: snapshot.receivedClockId
      });
    return currentState;
  }

  static inline function radians(degrees:Float):Float return degrees * Math.PI / 180.0;
  static inline function validLatitude(value:Float):Bool return Math.isFinite(value) && value >= -90.0 && value <= 90.0;
  static inline function validLongitude(value:Float):Bool return Math.isFinite(value)
    && value >= -180.0 && value <= 180.0;
}

private typedef GnssFixReading = {
  latitude:Float,
  longitude:Float,
  yaw:Float
}

private class GnssFix {
  public final latitude:Float;
  public final longitude:Float;
  public final yaw:Float;

  public function new(public final sequence:Int64,
      public final sourceTimestampNs:Int64,
      public final receivedTimestampNs:Int64,
      public final sourceClockId:String,
      public final receivedClockId:String,
      reading:GnssFixReading) {
    latitude = reading.latitude;
    longitude = reading.longitude;
    yaw = reading.yaw;
  }
}
