package materia.machine.component;

/** Simple envelope geometry only; engineering facts belong to optional facets.
    Each is recorded into the caller's document. */
class ComponentEnvelopes {
  public static function validateBlock(v:ComponentValues):Void {
    for (k in ["width", "depth", "height"]) {
      if (v.number(k) <= 0) throw "invalid block envelope";
    }
  }
  public static function validateAnnular(v:ComponentValues):Void {
    if (v.number("bore") < 0 || v.number("bore") >= v.number("outside")
      || v.number("outside") <= 0 || v.number("height") <= 0) {
      throw "invalid annular envelope";
    }
  }
  /** Records a block in `b`: a box centred in X/Y on its base. */
  public static function recordBlock(b:materia.cad.parametric.recording.DocumentBuilder,
      v:ComponentValues):materia.cad.parametric.Feature {
    validateBlock(v);
    final w = v.number("width") / 2;
    final d = v.number("depth") / 2;
    return b.label(b.boxBetween(-w, w, -d, d, 0, v.number("height")), "Body");
  }

  /** Records an annulus in `b`: a cylinder on its base, bored through when it has a bore. */
  public static function recordAnnular(b:materia.cad.parametric.recording.DocumentBuilder,
      v:ComponentValues):materia.cad.parametric.Feature {
    validateAnnular(v);
    final h = v.number("height");
    final body = b.label(b.cylinderZ(v.number("outside") / 2, 0, h), "Body");
    if (v.number("bore") == 0) return body;
    return b.label(b.cutAll(body, [b.cylinderZ(v.number("bore") / 2, -0.1,
      h + 0.1)], ["Bore"]), "Bored body");
  }
}
