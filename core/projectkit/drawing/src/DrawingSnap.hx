package projectkit.drawing;

enum SnapKind {
  Endpoint;
  Midpoint;
  Centre;
  Face;
  Alignment;
  Guide;
  Grid;
}

/** One coordinate on the movement axis and its witness on the perpendicular axis. */
struct SnapTarget {
  public final at:Float;
  public final across:Float;
  public final kind:SnapKind;
  /** A sliding opening can snap its centre or far jamb while tracking the start. */
  public final guideOffset:Float = 0.0;

  public function label():String return switch kind {
    case Endpoint: "Endpoint";
    case Midpoint: "Midpoint";
    case Centre: "Centreline";
    case Face: "Face";
    case Alignment: "Align";
    case Guide: "Guide";
    case Grid: "Grid";
  };
}

/** Resolve a constrained drag in model coordinates, measuring proximity in pixels. */
class DrawingSnap {
  final targets:Array<SnapTarget> = [];
  public function new() {}

  public function add(at:Float, across:Float, kind:SnapKind, guideOffset:Float = 0.0):Void
    targets.push(new SnapTarget(at, across, kind, guideOffset));

  static function rank(kind:SnapKind):Int return switch kind {
    case Endpoint: 0;
    case Midpoint: 1;
    case Centre: 2;
    case Face: 3;
    case Alignment: 4;
    case Guide: 4;
    case Grid: 5;
  };

  static function earlier(a:SnapTarget, b:SnapTarget):Bool {
    if (a.kind != b.kind) return rank(a.kind) < rank(b.kind);
    return a.at < b.at || (a.at == b.at && a.across < b.across);
  }

  /** Prefer the nearest geometric target. Grid is a fallback within the same tolerance. */
  public function pick(at:Float, across:Float, scale:Float, grid:Float, radius:Float = 8):Null<SnapTarget> {
    var best:Null<SnapTarget> = null;
    var limit = radius * radius;
    for (item in targets) {
      final dx = (item.at - at) * scale;
      final dy = item.kind == Endpoint || item.kind == Midpoint ? (item.across - across) * scale : 0.0;
      // A point must be within the radius in both dimensions. Once eligible,
      // rank by displacement along the constrained axis so its own alignment
      // projection cannot mask it whenever the cursor is slightly off centre.
      if (dx * dx + dy * dy > radius * radius) continue;
      final d = dx * dx;
      if (d > limit || (d == limit && best != null && !earlier(item, best))) continue;
      limit = d;
      best = item.kind == Guide ? new SnapTarget(item.at, across, Guide, item.guideOffset) : item;
    }
    if (best != null || grid <= 0) return best;
    final mark = DrawingCamera.quantize(at, grid);
    return Math.abs(mark - at) * scale <= radius ? new SnapTarget(mark, across, Grid) : null;
  }
}
