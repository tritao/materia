import materia.machine.process.assembly.AssemblyPoseInput;
import materia.robot.core.SensorFrame;
import materia.robot.spatial.FrameTransform3;
import materia.robot.spatial.FrameTree3;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Real CAD placement consumes observations; canonical poses independently
 * check capture, collision and seating. No image or contact-physics simulation.
 */
class BackplatePerceptionTests {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw message;
  }
  static function faulty(assembly:CabinetBackplateAssembly, fault:String):CabinetPoseInput {
    final frames = FrameTree3();
    frames.add(FrameTransform3(fault == "target" ? "other-cell" : "cabinet-cell", "camera", Transform3.identity()));
    final input = AssemblyPoseInput(frames, {
      sensorId: "camera",
      sourceFrame: "camera",
      targetFrame: fault == "target" ? "other-cell" : "cabinet-cell",
      clockId: fault == "target-clock" ? "other-planning" : "cabinet-planning",
      calibrationId: "test-v1",
      maximumAgeNs: Int64.ofInt(50000000),
      minimumConfidence: 0.9,
      maximumPositionErrorM: 0.00002,
      maximumAngleErrorRad: 0.00002,
      calibrationPositionErrorM: 0,
      calibrationAngleErrorRad: 0
    });
    return CabinetPoseInput(input,
      (members, now) -> [for (member in members) if (fault != "missing" || member != "work/backplate") {
        final acquired = fault == "stale" ? now - Int64.ofInt(50000001) : now;
        {
          member: member, frame: SensorFrame("camera", "pose_estimate", fault == "frame" ? "wrong" : "camera",
            Int64.ofInt(1), acquired, [], {
              receivedTimestampNs: now,
              linkId: "",
              sourceClockId: if (fault == "clock") "wrong" else if (fault == "target-clock") "other-planning"
                else "cabinet-planning",
              receivedClockId: fault == "target-clock" ? "other-planning" : "cabinet-planning"
            }),
          frameTmember: assembly.owner.worldPose(member), confidence: 1.0,
          positionErrorM: fault == "uncertain" ? 0.001 : 0.000005, angleErrorRad: 0.000005
        };
      }]);
  }
  public static function main():Void {
    final assets = CabinetToolExchange.prepare(CabinetBackplateCell.scene(), CabinetToolSet.backplateTools());
    final assembly = CabinetBackplateAssembly(assets);
    defer assembly.dispose();
    final owner = assembly.owner;
    final clock = owner.cell.timeSeconds;
    final start = owner.cell.pose("work/power");
    final q = owner.planner.coordinates();
    for (fault in ["missing", "stale", "uncertain", "frame", "clock", "target", "target-clock"]) {
      final input = faulty(assembly, fault);
      assembly.observeWith(input);
      var refused = false;
      try assembly.place("power") catch (_:Exception) refused = true;
      check(refused && input.used().length == 0, "Invalid observation must refuse before placement: " + fault);
      check(owner.cell.timeSeconds == clock && owner.cell.parent("work/power") == null
        && owner.cell.pose("work/power").translation().sub(start.translation()).norm() < 1e-12
        && assembly.recipe.run.completed().length == 8,
        "Refused pose inputs must preserve time, ownership, module pose and recipe");
      final after = owner.planner.coordinates();
      for (i in 0...q.length) check(q[i] == after[i], "Refused pose input moved the arm");
    }
    // Independent kit displacement is visible only to the synthetic producer.
    // Add a smaller observation error so capture/seating checks still have
    // their own truth and cannot pass by copying the commanded target.
    final shifted = Transform3.from(start.translation().add(Vec3(0.0001, 0, 0)), start.rotation());
    owner.cell.observe("work/power", shifted);
    owner.planner.observationsChanged();
    final bias = Transform3.from(Vec3(0.000002, 0, 0), Quat.identity());
    final source = CabinetPoseInput.reference(owner.worldPose, _ -> bias);
    assembly.observeWith(source);
    assembly.place("power");
    final used = source.used();
    check(used.length == 2, "Placement must use both module and fixture observations");
    final part = [for (value in used) if (value.member == "work/power") value][0];
    check(part != null && part.pose.translation().sub(shifted.translation()).norm() > 0.000001
      && part.pose.translation().sub(shifted.translation()).norm() <= part.positionErrorM,
      "Placement must consume the biased observation while retaining independent truth");
    check(owner.cell.parent("work/power") == "work/backplate" && owner.cell.timeSeconds > clock
      && assembly.recipe.run.completed().contains("place-power"),
      "Observed placement must complete actual capture, seating and recipe");
    owner.requireSeatedModule("work/power");
    println("Backplate perception: seven input faults preserve state; displaced kit and biased 3D observations drive real CAD capture and seating.");
  }
}
