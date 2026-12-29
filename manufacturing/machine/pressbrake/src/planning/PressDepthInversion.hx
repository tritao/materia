package materia.machine.pressbrake.planning;

import materia.material.sheetmetal.SheetDiagnosis;

/** One bracketed inverse of the canonical contact construction for predicted or actual stock. */
class PressDepthInversion {
  public final contactDepth:Float;
  public final limitDepth:Float;
  public function new(final bend:Int, final limitAngle:Float, final pose:(Float) -> PressSheetPose) {
    contactDepth = pose(0).depth;
    limitDepth = pose(limitAngle).depth;
    if (limitDepth <= contactDepth) {
      throw SheetDiagnosis("press.stroke-depth",
        "Loaded depth must exceed first contact",
        ["bend:" + bend]);
    }
  }
  public function atDepth(depth:Float):PressSheetPose {
    if (!Math.isFinite(depth) || depth < contactDepth
      || depth > limitDepth) {
      throw SheetDiagnosis("press.measured-depth",
        "Measured depth " + depth + " mm lies outside the contact stroke [" + contactDepth + ", " + limitDepth + "] mm",
        ["bend:" + bend]);
    }
    if (depth == contactDepth) return pose(0);
    if (depth == limitDepth) return pose(limitAngle);
    var low = 0.0;
    var high = 1.0;
    var lowDepth = contactDepth;
    var highDepth = limitDepth;
    for (_ in 0...48) {
      final fraction = (low + high) / 2;
      final sample = pose(limitAngle * fraction);
      if (sample.depth < lowDepth || sample.depth > highDepth) {
        throw SheetDiagnosis("press.stroke-depth",
          "Contact depth is not monotonic across the stroke",
          ["bend:" + bend]);
      }
      if (Math.abs(sample.depth - depth) <= 1e-12) return sample;
      if (sample.depth < depth) {
        low = fraction;
        lowDepth = sample.depth;
      } else {
        high = fraction;
        highDepth = sample.depth;
      }
    }
    throw SheetDiagnosis("press.measured-depth", "Measured depth inversion did not converge", ["bend:" + bend]);
  }
}
