import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Shared bottom-datum convention; pure math keeps the runtime checks headless. */
class TendingStockDatum {
  public static function local(reference:{grasp:Array<Float>, offset:Array<Float>}, profile:String):AssemblyFrame {
    final g = reference.grasp, o = reference.offset;
    if (g.length != 3 || o.length != 3) throw "Stock datum requires its reviewed reference frame";
    for (v in g.concat(o)) {
      if (!Math.isFinite(v)) throw "Stock datum must be finite";
    }
    return switch profile {
      case "reference-side-entry":
        AssemblyFrame(g[0], g[1], g[2] - 10, 0.0, 0.0, 0.0, 1.0);
      case "tending-top-entry":
        AssemblyFrame(g[0], 50 + o[1], g[2], Math.sqrt(0.5), 0.0, 0.0, Math.sqrt(0.5));
      default:
        throw "Unknown stock datum profile";
    }
  }
  public static function checks():Int {
    final r = {grasp: [-4.8, 108.2783, 37.5], offset: [-199.303, 48.2783, -269.589]};
    final top = local(r, "tending-top-entry");
    final x = 0.0;
    final y = 30.0;
    final z = 20.0;
    final tx = 2 * (top.qy * z - top.qz * y);
    final ty = 2 * (top.qz * x - top.qx * z);
    final tz = 2 * (top.qx * y - top.qy * x);
    final cx = top.x + x + top.qw * tx + top.qy * tz - top.qz * ty;
    final cy = top.y + y + top.qw * ty + top.qz * tx - top.qx * tz;
    final cz = top.z + z + top.qw * tz + top.qx * ty - top.qy * tx;
    if (Math.abs(cx + 4.8) > 1e-9 || Math.abs(cy - 78.2783) > 1e-9
      || Math.abs(cz - 67.5) > 1e-9) {
      throw "Top-entry bottom datum changed its physical stock axes";
    }
    final side = local(r, "reference-side-entry");
    if (side.z != 27.5 || side.y != 108.2783) throw "Side-entry datum changed";
    var rejected = false;
    try local(r, "unreviewed") catch (_:Exception) rejected = true;
    if (!rejected) throw "Stock datum accepted an unknown grasp convention";
    return 3;
  }
}
