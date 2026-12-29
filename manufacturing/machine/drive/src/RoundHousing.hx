package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HolePattern;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.component.MountingHoles;

/** One coaxial step of a round housing: a cylinder of `diameter` from z0 to z1. */
struct HousingStep {
  public final z0:Float;
  public final z1:Float;
  public final diameter:Float;
}

/**
 * A round housing along +Z as reducers, gearboxes and encoders are built: coaxial steps (flanges, body, adapters), an optional
 * through bore, and bolt holes through one flange on a circle. Steps follow each other along +Z; every step lies inside the
 * cylinder of the largest diameter over their span, the part's envelope (`RingParts.annulus`).
 */
class RoundHousing {
  /**
   * The housing turned from its steps, the bore named `bore`, with `holes` bolt holes of `holeDiameter` on a circle of
   * `holeCircle` diameter through the step at index `holeStep` (the first at 45 degrees); none when `holes` is zero. `bore`
   * zero leaves the housing solid.
   */
  public static function record(b:DocumentBuilder, steps:Array<HousingStep>, bore:Float, holeStep:Int = -1,
      holes:Int = 0, holeCircle:Float = 0,
      holeDiameter:Float = 0):Feature {
    if (steps.length == 0) throw "A round housing needs at least one step";
    for (k => step in steps) {
      if (!(step.diameter > 0) || !(step.z1 > step.z0)) throw "A housing step needs a positive diameter and length";
      if (k > 0 && Math.abs(step.z0 - steps[k - 1].z1) > 1e-9) throw "Housing steps follow each other along +Z";
    }
    final inner = bore > 0 ? bore / 2 : 0.0;
    final low = steps[0].z0;
    final high = steps[steps.length - 1].z1;
    final section = Outline(inner, low);
    var r = inner;
    for (step in steps) {
      if (step.diameter / 2 != r) section.line(step.diameter / 2, step.z0);
      section.line(step.diameter / 2, step.z1);
      r = step.diameter / 2;
    }
    section.line(inner, high);
    final body = b.label((bore > 0 ? section.close("bore") : section.close()).turned(b), "Housing");
    if (holes <= 0 || holeStep < 0) return body;
    final flange = steps[holeStep];
    return b.label(b.holes(body,
      MountingHoles.placed(MountingHoles.clearance(HolePattern.polar(holes, holeCircle, Math.PI / 4), holeDiameter,
      flange.z1 - flange.z0), AssemblyFrames.translation(0, 0, flange.z0))), "Bolt holes");
  }
}
