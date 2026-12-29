package materia.gear;

import materia.spatial.Vec2;
import materia.spatial.Vec3;

/** Right-hand hob from a numerically conjugated normal rack. The outside diameter
    includes the recovered cutter-tip height. Rake faces are planes parallel to Z;
    positive rake tilts the face at the outside circle. The generating cutter has no
    implicit sharpening allowance; backing relief is a separate explicit section. */
class HobDesign {
  public final pitchDiameter:Float;
  public final leadAngle:Float;
  public final axialPitch:Float;
  public final lead:Float;
  public final rootHeight:Float;
  final normalRegion:Array<Vec2>;

  public function new(public final rack:ConjugateRack,
      public final starts:Int,
      public final outsideDiameter:Float,
      public final gashes:Int,
      public final rake:Float = 0,
      ?rootHeight:Float) {
    if (starts < 1 || gashes < 2) throw "hob needs positive starts and at least two gashes";
    if (!Math.isFinite(outsideDiameter)
      || outsideDiameter <= 0) {
      throw "hob outside diameter must be finite and positive";
    }
    if (!Math.isFinite(rake)
      || Math.abs(rake) >= Math.PI / 4) {
      throw "hob rake must be finite and less than pi/4 in magnitude";
    }
    // The complete recovered rake region includes the cutter-root blend.
    var upper = rack.rootSamples();
    if (upper.length == 0) upper = rack.flankSamples();
    this.rootHeight = rootHeight ?? upper[upper.length - 1].y;
    normalRegion = rack.cutterRegion(this.rootHeight);
    final tipHeight = -rack.cornerSamples()[0].y;
    pitchDiameter = outsideDiameter - 2 * tipHeight;
    if (pitchDiameter <= starts * rack.module) throw "hob pitch diameter must exceed starts times normal module";
    leadAngle = Math.asin(starts * rack.module / pitchDiameter);
    axialPitch = Math.PI * rack.module / Math.cos(leadAngle);
    lead = starts * axialPitch;
    final minimumRadius = pitchDiameter / 2 - this.rootHeight;
    if (minimumRadius <= outsideDiameter / 2 * Math.abs(Math.sin(rake))) throw "rake plane misses the hob tooth root";
  }

  /** One closed rake-face tooth region. thread=0..starts-1, turn is any axial turn
      of that thread. Consecutive thread starts are one axial pitch apart. */
  public function rakeFaceRegion(gash:Int, thread:Int = 0, turn:Int = 0):Array<Vec3> {
    return relievedFaceRegion(gash, thread, turn, 0, 0);
  }

  /** Section behind the cutting face. Zero retreat/relief is exactly the rake cutter.
      Radial relief tapers linearly to zero at the root; the rake-plane offset is
      retained at each rotated section, including nonzero rake. This is an explicit
      backing-surface design assumption, not a supplier grinding specification. */
  public function relievedFaceRegion(gash:Int, thread:Int, turn:Int, behind:Float, tipRelief:Float):Array<Vec3> {
    if (gash < 0 || gash >= gashes || thread < 0 || thread >= starts) throw "hob gash or thread index is out of range";
    final rootRadius = pitchDiameter / 2 - rootHeight;
    final toothHeight = outsideDiameter / 2 - rootRadius;
    if (!Math.isFinite(behind) || behind < 0
      || !Math.isFinite(tipRelief) || tipRelief < 0 || tipRelief >= toothHeight) {
      throw "invalid hob backing section";
    }
    final phase = 2 * Math.PI * gash / gashes;
    final result:Array<Vec3> = [];
    for (p in normalRegion) {
      final original = pitchDiameter / 2 - p.y;
      final radius = original - tipRelief * (original - rootRadius) / toothHeight;
      final faceAngle = Math.asin(outsideDiameter / 2 * Math.sin(rake) / radius) - rake;
      final angle = phase + faceAngle - behind;
      final z = p.x / Math.cos(leadAngle) + lead * angle / (2 * Math.PI) + thread * axialPitch + turn * lead;
      result.push(Vec3(radius * Math.cos(angle), radius * Math.sin(angle), z));
    }
    return result;
  }
}
