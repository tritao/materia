package materia.cad.sketch;

import std.collections.ReadonlyArray;

/** One validated outer boundary and its directly nested holes, retaining authored entity identity. */
class ProfileRegion {
  final outerCurves:Array<ProfileCurve>;
  final holeCurves:Array<Array<ProfileCurve>>;
  public function new(public final id:String, outer:Array<ProfileCurve>, holes:Array<Array<ProfileCurve>>) {
    outerCurves = outer.copy();
    holeCurves = [for (hole in holes) hole.copy()];
  }
  public function outer():ReadonlyArray<ProfileCurve> {
    return outerCurves;
  }
  public function holes():Array<Array<ProfileCurve>> {
    return [for (hole in holeCurves) hole.copy()];
  }
}
