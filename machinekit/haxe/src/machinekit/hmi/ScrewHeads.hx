package machinekit.hmi;

import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;

/** Screw heads for the terminals of bought devices, drawn pointing back (-z) with their base at `z`. */
class ScrewHeads {
  /**
   * A pan head `height` tall with a cross recess `recess` across and `depth` deep, of radius `radius` at its widest, on the axis
   * through (x, y) with its base at z.
   */
  public static function pan(b:DocumentBuilder, radius:Float, height:Float, recess:Float, depth:Float, x:Float = 0, y:Float = 0,
      z:Float = 0):Feature {
    var head = new cadkit.parametric.recording.Outline(0.0, z).to("bearing", radius, z).to("flare", radius * 1.05, z - height * 0.4)
      .to("dome", radius * 0.86, z - height * 0.9).to("crown", radius * 0.55, z - height).to("top", 0.0, z - height).close("axis")
      .turned(b, new Vector(x, y, 0));
    var narrow = 0.3 * recess / 2.8 + 0.3;
    function slot(w:Float, l:Float):Feature return b.boxBetween(x - w / 2, x + w / 2, y - l / 2, y + l / 2, z - height - 0.2, z - height + depth);
    return b.cutAll(head, [slot(recess, narrow), slot(narrow, recess)], ["recess across", "recess along"]);
  }
}
