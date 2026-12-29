package materia.toolpath.path;

/** A master joint by stable machine name, rather than a mechanical transmission. */
class GearTerm {
  public function new(public final master:String, public final ratio:Float) {
    if (master == null || master == ""
      || !Math.isFinite(ratio) || ratio == 0) {
      throw "Electronic gear needs a named master and finite nonzero ratio";
    }
  }
}
