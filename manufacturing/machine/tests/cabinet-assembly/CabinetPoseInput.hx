import materia.machine.process.assembly.AssemblyPoseInput;
import materia.machine.process.assembly.AssemblyPoseInput.AssemblyPoseEstimate;
import materia.machine.process.assembly.AssemblyPoseInput.AssemblyPoseObservation;
import materia.robot.core.SensorFrame;
import materia.robot.spatial.FrameTransform3;
import materia.robot.spatial.FrameTree3;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;
import std.collections.ReadonlyArray;

typedef CabinetPlacementEstimates = {part:AssemblyPoseEstimate, backplate:AssemblyPoseEstimate};
typedef CabinetPosePair = {part:AssemblyPoseEstimate, fixture:AssemblyPoseEstimate};

/** Consumes calibrated pose inputs; it has no access to simulator truth.
 * Both observations qualify atomically at operation start. The reference trays
 * and fixture stay stationary until capture; continuous visual servo is outside
 * this planning example.
 */
class CabinetPoseInput {
  final history:Array<AssemblyPoseEstimate> = [];
  public function new(final input:AssemblyPoseInput,
      final observe:(Array<String>, Int64) -> Array<AssemblyPoseObservation>) {
    if (input == null || observe == null) throw "Cabinet placement needs an explicit pose source";
  }
  public function placement(id:String, nowNs:Int64):CabinetPlacementEstimates {
    final result = pair("work/" + id, "work/backplate", nowNs);
    return {part: result.part, backplate: result.fixture};
  }
  public function pair(member:String, fixture:String, nowNs:Int64):CabinetPosePair {
    if (member == null || fixture == null
      || member == fixture) {
      throw "Placement needs distinct identified part/fixture poses";
    }
    final required = [member, fixture];
    final observed = observe(required.copy(), nowNs);
    if (observed == null || observed.length != 2) throw "Placement needs both module and fixture pose estimates";
    for (value in observed) {
      if (value == null || !required.contains(value.member))
        throw "Placement pose batch contains an unexpected member";
    }
    final accepted = input.qualifyBatch(observed, nowNs);
    for (value in accepted) {
      if (value.frameId != "cabinet-cell" || value.clockId != "cabinet-planning")
        throw "Placement estimates must use the cabinet cell frame and planning clock";
    }
    final part = [for (value in accepted) if (value.member == member) value][0];
    final reference = [for (value in accepted) if (value.member == fixture) value][0];
    if (part == null || reference == null) throw "Placement is missing an identified pose";
    for (value in accepted) history.push(value);
    return {part: part, fixture: reference};
  }
  public function used():ReadonlyArray<AssemblyPoseEstimate> return history;

  /** Explicit synthetic observation producer. Truth is used here only to
   * emulate upstream detection; the consuming adapter above only sees frames.
   * Error/accuracy values are reference inputs, not a camera qualification.
   */
  public static function reference(truth:(String) -> Transform3, ?localBias:(String) -> Transform3):CabinetPoseInput {
    if (truth == null) throw "Reference observations need an independent truth producer";
    final camera = Transform3.from(Vec3(0, -0.2, 1.2), Quat(1, 0, 0, 0));
    final frames = FrameTree3();
    frames.add(FrameTransform3("cabinet-cell", "overhead-camera", camera));
    final input = AssemblyPoseInput(frames, {
      sensorId: "reference-overhead",
      sourceFrame: "overhead-camera",
      targetFrame: "cabinet-cell",
      clockId: "cabinet-planning",
      calibrationId: "reference-overhead-v1",
      maximumAgeNs: Int64.ofInt(50000000),
      minimumConfidence: 0.9,
      maximumPositionErrorM: 0.00002,
      maximumAngleErrorRad: 0.00002,
      calibrationPositionErrorM: 0,
      calibrationAngleErrorRad: 0
    });
    var sequence = Int64.ofInt(0);
    return CabinetPoseInput(input, (members, now) -> {
      sequence = sequence + Int64.ofInt(1);
      final frame = SensorFrame("reference-overhead", "pose_estimate", "overhead-camera", sequence, now, [], {
        receivedTimestampNs: now,
        linkId: "",
        sourceClockId: "cabinet-planning",
        receivedClockId: "cabinet-planning"
      });
      final biasFn = localBias;
      return [for (member in members) {
        final bias = biasFn == null ? Transform3.identity() : biasFn(member);
        {
          member: member, frame: frame, frameTmember: camera.inverse().compose(truth(member)).compose(bias),
          confidence: 1.0, positionErrorM: Math.max(0.000005, bias.translation().norm()),
          angleErrorRad: Math.max(0.000005, bias.rotation().angularDistance(Quat.identity()))
        };
      }];
    });
  }
}
