package processkit.perception;

import processkit.perception.LaserSeamEstimator.LaserSeamObservation;
import sensorkit.LaserCalibration;
import sensorkit.LaserProfile;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** A delivered profile carries its pose at capture, on the same source clock. */
class LaserProfileCapture {
  public final profile:LaserProfile;
  public final calibration:LaserCalibration;
  public final captureToWork:Transform3;
  public final workFrame:String;
  public final poseTime:Float;

  public function new(profile:LaserProfile, calibration:LaserCalibration, captureToWork:Transform3, workFrame:String,
      poseTime:Float, poseClock:String) {
    if (profile == null || calibration == null || captureToWork == null || workFrame == null || workFrame.length == 0
      || !Math.isFinite(poseTime) || Math.abs(poseTime - profile.captureTime) > 1e-9 || poseClock != profile.clock)
      throw "Laser capture requires its synchronized capture-time pose";
    this.profile = profile;
    this.calibration = calibration;
    this.captureToWork = captureToWork;
    this.workFrame = workFrame;
    this.poseTime = poseTime;
  }
}

/** Retains stamped measurements; missing or stale observations cannot produce nominal corrections. */
class LaserSeamTracker {
  public final sensorFrame:String;
  public final workFrame:String;
  public final clock:String;
  public final maxAgeSeconds:Float;
  public final estimator:LaserSeamEstimator;
  var latest:Null<LaserProfileCapture> = null;
  var sequence:Int = -1;
  var captureTime:Float = -1;
  var lastNow:Float = -1;

  public function new(sensorFrame:String, workFrame:String, clock:String, maxAgeSeconds:Float,
      ?estimator:LaserSeamEstimator) {
    if (sensorFrame == null || sensorFrame.length == 0 || workFrame == null || workFrame.length == 0
      || clock == null || clock.length == 0 || !Math.isFinite(maxAgeSeconds) || maxAgeSeconds <= 0)
      throw "Laser tracking needs explicit frames, source clock and freshness limit";
    this.sensorFrame = sensorFrame;
    this.workFrame = workFrame;
    this.clock = clock;
    this.maxAgeSeconds = maxAgeSeconds;
    this.estimator = estimator == null ? new LaserSeamEstimator() : estimator;
  }

  /** Out-of-order packets are ignored; malformed context and undelivered observations fail. */
  public function receive(capture:LaserProfileCapture, now:Float):Bool {
    checkTime(now);
    if (capture == null || capture.profile.frame != sensorFrame || capture.workFrame != workFrame
      || capture.profile.clock != clock) throw "Laser tracking observation frame or clock differs";
    var profile = capture.profile;
    if (profile.deliveryTime > now + 1e-9) throw "Laser observation has not been delivered on the source clock";
    if (profile.sequence <= sequence || profile.captureTime <= captureTime) return false;
    latest = capture;
    sequence = profile.sequence;
    captureTime = profile.captureTime;
    return true;
  }

  public function measure(now:Float, nominalPoint:Vec3, tangent:Vec3, faceA:Vec3, faceB:Vec3):LaserSeamObservation {
    checkTime(now);
    var capture = latest;
    if (capture == null) throw "Missing laser seam observation";
    if (now - capture.profile.captureTime > maxAgeSeconds) throw "Stale laser seam observation";
    return estimator.estimate(capture.profile, capture.calibration, capture.captureToWork, nominalPoint, tangent,
      faceA, faceB);
  }

  /** A new run needs a new observation, even if the previous run ended moments ago. */
  public function reset():Void {
    latest = null;
  }

  function checkTime(now:Float):Void {
    if (!Math.isFinite(now) || now < 0 || now + 1e-9 < lastNow) throw "Laser tracking source clock moved backwards";
    lastNow = now;
  }
}
