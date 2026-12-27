package bimkit.core;

/** Local boxes measured from the opening start, wall low-Y face and floor datum. */
struct TrimBox {
  public final x:Float;
  public final y:Float;
  public final z:Float;
  public final width:Float;
  public final depth:Float;
  public final height:Float;
}

struct DoorTrim {
  public final interior:String = "none";
  public final exterior:String = "none";
  public final width:Int = 70;
  public final depth:Int = 16;
  public final finish:String = "white";
  public final threshold:String = "none";
  public final thickness:Int = 16;
  public final recess:Int = 8;
  public final thresholdFinish:String = "aluminium";

  public function cased():Bool return interior != "none" || exterior != "none";
  public function lip(o:Opening):Float return Math.min(12, Math.min(o.frame() / 2, width / 2));
  public function overhang(o:Opening):Float return cased() ? width - lip(o) : 0.0;
  public function rise():Int return threshold == "raised" ? thickness : 0;
  public function pocket():Float return switch threshold {
    case "flush": thickness;
    case "recessed": thickness * 1.0 + recess;
    default: 0.0;
  }
  public function key():String return '$interior:$exterior:$width:$depth:$threshold:$thickness:$recess';

  public function problem(o:Opening):Null<String> {
    final profiles = ["none", "flat", "stepped"];
    final finishes = ["white", "black", "timber", "aluminium"];
    if (!profiles.contains(interior) || !profiles.contains(exterior)) return "Unknown casing profile";
    if (!finishes.contains(finish) || !finishes.contains(thresholdFinish)) return "Unknown trim finish";
    if ((switch threshold {
      case "none" | "raised" | "flush" | "recessed": false;
      default: true;
    })) {
      return "Unknown threshold profile";
    }
    if (width <= 0 || depth <= 0 || thickness <= 0 || recess < 0 || rise() >= o.height - o.frame())
      return "Invalid casing or threshold dimensions";
    return null;
  }

  /** Line the jambs from the actual frame to each selected face. The outer step
      sits on the face board, leaving the clear leaf width unchanged. */
  public function casing(o:Opening, wall:Float):Array<TrimBox> {
    final result:Array<TrimBox> = [];
    final lip = this.lip(o);
    final bottom = rise();
    for (side in [-1, 1]) {
      final profile = side == o.inside ? interior : exterior;
      if (profile == "none") continue;
      function surround(x:Float, y:Float, b:Float, d:Float):Void {
        final h = o.height - x - b;
        result.push(new TrimBox(x, y, bottom, b, d, h - bottom));
        result.push(new TrimBox(o.width - x - b, y, bottom, b, d, h - bottom));
        result.push(new TrimBox(x, y, h, o.width - 2 * x, d, b));
      }
      final start = o.frameStart(wall);
      final reveal = side < 0 ? start : wall - start - o.depthIn(wall);
      if (reveal > 0) surround(0, side < 0 ? 0.0 : wall - reveal, lip, reveal);
      final board = profile == "stepped" ? depth * 0.6 : depth * 1.0;
      surround(lip - width, side < 0 ? -board : wall, width, board);
      if (profile == "stepped") surround(lip - width, side < 0 ? -depth * 1.0 : wall + board, width / 3, depth - board);
    }
    return result;
  }

  public function plan(o:Opening, wall:Float, draw:(Float, Float, Float, Float, Bool) -> Void):Void {
    if (threshold != "none") draw(0, -wall / 2, o.width, wall, true);
    for (p in casing(o, wall)) {
      if (p.z == rise()) draw(p.x, p.y - wall / 2, p.width, p.depth, false);
    }
  }

  public function strip(o:Opening, wall:Float):TrimBox
    return new TrimBox(0, 0, -pocket(), o.width, wall, thickness);
}
