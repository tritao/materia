package materia.cam;

import materia.spatial.Vec3;
import materia.toolpath.geometry.PathGeometry;
import materia.toolpath.path.ToolpathOp;

/** Installed logical-axis travel in mm/radians plus speed limits. Supplied by the machine adapter. */
class HobbingLimits {
  public function new(public final lower:Vec3, public final upper:Vec3, public final minTilt:Float,
      public final maxTilt:Float, public final maxHobRpm:Float, public final maxTableRpm:Float) {
    for (v in [lower.x, lower.y, lower.z, upper.x, upper.y,
      upper.z, minTilt, maxTilt, maxHobRpm, maxTableRpm]) {
      if (!Math.isFinite(v)) throw "Hobber limits must be finite";
    }
    if (lower.x > upper.x || lower.y > upper.y || lower.z > upper.z
      || minTilt > maxTilt || maxHobRpm <= 0 || maxTableRpm <= 0) {
      throw "Invalid hobber travel or spindle limits";
    }
  }
  public function check(job:HobbingJob):Void {
    if (job.rpm > maxHobRpm) throw 'Hob spindle overspeed: ${job.rpm} rpm exceeds $maxHobRpm';
    if (job.tableRpm > maxTableRpm) throw 'Table overspeed: ${job.tableRpm} rpm exceeds $maxTableRpm';
    if (-job.hob.leadAngle < minTilt || -job.hob.leadAngle > maxTilt) throw "Hob tilt exceeds swivel travel";
    for (op in job.program.ops) {
      switch op {
        case Move(_, Line(a, b), _, _, _):
          point(a);
          point(b);
        case _:
          // Auxiliary named positions checked by their derived pass envelope below.
      }
    }
    for (pass in job.passes) {
      point(Vec3(job.safeX / 1000, pass.shift / 1000, pass.zStart / 1000));
      point(Vec3(job.safeX / 1000, pass.shift / 1000, pass.zEnd / 1000));
    }
  }
  function point(p:Vec3):Void {
    final value = [p.x * 1000,
      p.y * 1000, p.z * 1000];
    final lo = [lower.x, lower.y, lower.z];
    final hi = [upper.x, upper.y, upper.z];
    final axis = [
      "X",
      "Y",
      "Z"
    ];
    for (i in 0...3) {
      if (value[i] < lo[i] - 1e-9
        || value[i] > hi[i] + 1e-9) {
        throw 'Hobber ${axis[i]} position ${value[i]} mm exceeds travel [${lo[i]},${hi[i]}]';
      }
    }
  }
}
