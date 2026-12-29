package materia.machine.standard;

import materia.cad.threads.ThreadSpec;
import materia.machine.component.Dimension;

/** Nominal metric designation from the catalog dimensions, including custom fine pitches. */
class FastenerThreads {
  /** Coarse pitch comes from the shared fastener catalog, never from a size-string guess. */
  public static function coarse(diameter:Float):ThreadSpec {
    final name = "M" + Dimension.format(diameter);
    final spec = SocketHeadCapScrew.catalog().get(name);
    return metric(diameter, spec.pitch);
  }

  public static function metric(diameter:Float, pitch:Float):ThreadSpec {
    final name = "M" + Dimension.format(diameter);
    final coarse = SocketHeadCapScrew.catalog();
    final designation = (coarse.exists(name)
      && coarse.get(name).pitch == pitch) ? name : name + "x" + Dimension.format(pitch);
    return ThreadSpec(designation, diameter, pitch);
  }
}
