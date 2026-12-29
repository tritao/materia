package materia.machine.hmi;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;

/** Dimensions and placement of a cross-recessed pan screw head pointing along -Z from its bearing plane. */
typedef PanHeadSpec = {
  radius:Float,
  height:Float,
  recess:Float,
  depth:Float,
  ?x:Float,
  ?y:Float,
  ?z:Float
}

/** Screw heads for the terminals of bought devices, drawn pointing back (-z) with their base at `z`. */
class ScrewHeads {
  /**
   * A pan head `spec.height` tall with a cross recess `spec.recess` across and `spec.depth` deep, of radius `spec.radius`
   * at its widest, on the axis through (`spec.x`, `spec.y`) with its base at `spec.z`.
   */
  public static function pan(b:DocumentBuilder, spec:PanHeadSpec):Feature {
    final radius = spec.radius;
    final height = spec.height;
    final recess = spec.recess;
    final depth = spec.depth;
    final x = spec.x ?? 0.0;
    final y = spec.y ?? 0.0;
    final z = spec.z ?? 0.0;
    final head = materia.cad.parametric.recording.Outline(0.0, z).to("bearing", radius, z).to("flare", radius * 1.05,
      z - height * 0.4)
      .to("dome", radius * 0.86, z - height * 0.9).to("crown", radius * 0.55, z - height).to("top", 0.0,
      z - height).close("axis")
      .turned(b, Vector(x, y, 0));
    final narrow = 0.3 * recess / 2.8 + 0.3;
    function slot(w:Float, l:Float):Feature return b.boxBetween(x - w / 2, x + w / 2, y - l / 2, y + l / 2,
      z - height - 0.2, z - height + depth);
    return b.cutAll(head, [slot(recess, narrow), slot(narrow, recess)], ["recess across", "recess along"]);
  }
}
