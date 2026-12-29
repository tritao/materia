import materia.machine.process.assembly.AssemblyPoseInput;
import materia.machine.process.assembly.AssemblyPoseInput.AssemblyPoseObservation;
import materia.machine.process.assembly.AssemblyPoseInput.AssemblyPosePolicy;
import materia.robot.core.SensorFrame;
import materia.robot.spatial.FrameTransform3;
import materia.robot.spatial.FrameTree3;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

class AssemblyPoseTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }

  static function refuses(work:() -> Void):Void {
    var failed = false;
    try work() catch (_:Exception) failed = true;
    check(failed, "Invalid pose input must refuse");
  }

  static function frames(pose:Transform3):FrameTree3 {
    final result = FrameTree3();
    result.add(FrameTransform3("cell", "camera", pose));
    return result;
  }

  static function policy():AssemblyPosePolicy return {
    sensorId: "camera-1",
    sourceFrame: "camera",
    targetFrame: "cell",
    clockId: "scene",
    calibrationId: "reference-calibration",
    maximumAgeNs: Int64.ofInt(50000000),
    minimumConfidence: 0.9,
    maximumPositionErrorM: 0.00005,
    maximumAngleErrorRad: 0.00005,
    calibrationPositionErrorM: 0.000002,
    calibrationAngleErrorRad: 0.00001
  };

  static function observation(member:String = "part"):AssemblyPoseObservation {
    final sequence = Int64.parseString("9007199254740993");
    final time = Int64.parseString("9007199254740993");
    return {
      member: member,
      frame: SensorFrame("camera-1", "pose_estimate", "camera", sequence, time, [], {
        receivedTimestampNs: time,
        linkId: "",
        sourceClockId: "scene",
        receivedClockId: "scene"
      }),
      frameTmember: Transform3.from(Vec3(0.1, 0.2, 0.7), Quat.fromRollPitchYaw(0.1, 0.2, 0.3)),
      confidence: 0.95,
      positionErrorM: 0.000003,
      angleErrorRad: 0.000004
    };
  }

  public static function run():Void {
    final calibration = Transform3.from(Vec3(0.3, -0.2, 1), Quat.fromRollPitchYaw(0.2, -0.1, 0.7));
    var authored = policy();
    final input = AssemblyPoseInput(frames(calibration), authored);
    final raw = observation();
    final now = raw.frame.receivedTimestampNs;
    final expected = calibration.compose(raw.frameTmember);
    final estimated = input.qualify(raw, now);
    check(estimated.pose.translation().sub(expected.translation()).norm() < 1e-12
      && estimated.pose.rotation().angularDistance(expected.rotation()) < 1e-7,
      "Full 3D calibration must preserve height, roll, pitch and transform direction");
    check('${estimated.sequence}' == "9007199254740993" && '${estimated.acquiredAtNs}' == "9007199254740993",
      "Sequence/timestamp identity beyond double precision must survive qualification");
    check(estimated.positionErrorM > 0.000005 && Math.abs(estimated.angleErrorRad - 0.000014) < 1e-15,
      "Calibration rotation must contribute range-dependent position and angular error");
    refuses(() -> input.qualify(raw, now));
    for (fault in [
      "source",
      "frame",
      "clock",
      "receipt-clock",
      "kind",
      "zero-sequence",
      "stale",
      "future",
      "receipt",
      "confidence",
      "position",
      "angle",
      "nan"
    ]) {
      final f = observation().frame;
      var sourceTime = f.sourceTimestampNs;
      var received = f.receivedTimestampNs;
      var seq = f.sequence;
      if (fault == "zero-sequence") seq = Int64.ofInt(0);
      if (fault == "stale") sourceTime = sourceTime - Int64.ofInt(50000001);
      if (fault == "future") sourceTime = sourceTime + Int64.ofInt(1);
      if (fault == "receipt") received = sourceTime - Int64.ofInt(1);
      final baseBad = observation();
      final bad:AssemblyPoseObservation = {
        member: baseBad.member,
        frame: SensorFrame(fault == "source" ? "other" : f.sensorId, fault == "kind" ? "lidar" : f.kind,
          fault == "frame" ? "other" : f.frameId, seq, sourceTime, [], {
            receivedTimestampNs: received,
            linkId: "",
            sourceClockId: fault == "clock" ? "other" : f.sourceClockId,
            receivedClockId: fault == "receipt-clock" ? "other" : f.receivedClockId
          }),
        frameTmember: baseBad.frameTmember,
        confidence: fault == "confidence" ? 0.1 : baseBad.confidence,
        positionErrorM: if (fault == "position") 0.001 else if (fault == "nan") Math.NaN else baseBad.positionErrorM,
        angleErrorRad: fault == "angle" ? 0.001 : baseBad.angleErrorRad
      };
      final gate = AssemblyPoseInput(frames(calibration), policy());
      refuses(() -> gate.qualify(bad, now));
      gate.qualify(observation(), now);
    }
    final atomic = AssemblyPoseInput(frames(calibration), policy());
    final a = observation("part");
    final baseB = observation("plate");
    final bBad:AssemblyPoseObservation = {
      member: baseB.member,
      frame: baseB.frame,
      frameTmember: baseB.frameTmember,
      confidence: baseB.confidence,
      positionErrorM: 1,
      angleErrorRad: baseB.angleErrorRad
    };
    refuses(() -> atomic.qualifyBatch([a, bBad], now));
    final b:AssemblyPoseObservation = {
      member: baseB.member,
      frame: baseB.frame,
      frameTmember: baseB.frameTmember,
      confidence: baseB.confidence,
      positionErrorM: 0.000003,
      angleErrorRad: baseB.angleErrorRad
    };
    check(atomic.qualifyBatch([a, b], now).length == 2,
      "A refused batch must not consume its valid member's sequence");
    final duplicate = AssemblyPoseInput(frames(calibration), policy());
    refuses(() -> duplicate.qualifyBatch([a, a], now));
    duplicate.qualify(a, now);
    authored = {
      sensorId: authored.sensorId,
      sourceFrame: authored.sourceFrame,
      targetFrame: authored.targetFrame,
      clockId: authored.clockId,
      calibrationId: authored.calibrationId,
      maximumAgeNs: authored.maximumAgeNs,
      minimumConfidence: authored.minimumConfidence,
      maximumPositionErrorM: 100,
      maximumAngleErrorRad: authored.maximumAngleErrorRad,
      calibrationPositionErrorM: authored.calibrationPositionErrorM,
      calibrationAngleErrorRad: authored.calibrationAngleErrorRad
    };
    final baseTooWide = observation("new");
    final tooWide:AssemblyPoseObservation = {
      member: baseTooWide.member,
      frame: baseTooWide.frame,
      frameTmember: baseTooWide.frameTmember,
      confidence: baseTooWide.confidence,
      positionErrorM: 0.01,
      angleErrorRad: baseTooWide.angleErrorRad
    };
    refuses(() -> input.qualify(tooWide, now));
    final baseLater = observation();
    final later:AssemblyPoseObservation = {
      member: baseLater.member,
      frame: SensorFrame("camera-1", "pose_estimate", "camera", raw.frame.sequence + Int64.ofInt(1),
        now - Int64.ofInt(1), [], {
          receivedTimestampNs: now,
          linkId: "",
          sourceClockId: "scene",
          receivedClockId: "scene"
        }),
      frameTmember: baseLater.frameTmember,
      confidence: baseLater.confidence,
      positionErrorM: baseLater.positionErrorM,
      angleErrorRad: baseLater.angleErrorRad
    };
    refuses(() -> input.qualify(later, now));
    refuses(() -> AssemblyPoseInput(FrameTree3(), policy()));
    // Estimator sees the authored calibration, while truth uses a separately
    // perturbed camera. The propagated bounds must contain this independent error.
    final delta = Transform3.from(Vec3(0.000001, 0, 0), Quat.fromRollPitchYaw(0, 0.000005, 0));
    final actual = calibration.compose(delta).compose(raw.frameTmember);
    check(actual.translation().sub(estimated.pose.translation()).norm() <= estimated.positionErrorM
      && actual.rotation().angularDistance(estimated.pose.rotation()) <= estimated.angleErrorRad,
      "Calibration/observation error must be checked against independent truth");
    println("Assembly pose input: full-frame calibration, exact clocks, uncertainty, atomic freshness and independent-truth checks passed.");
  }
}
