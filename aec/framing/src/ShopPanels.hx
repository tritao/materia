package materia.framing;

import materia.framing.ResolvedFraming.ResolvedWallFraming;
import std.text.StringBuilder;

/** Common road limits for an ordinary lorry. The haulier confirms the real vehicle and rack. */
struct LorryLimits {
  public final deck:Float = 1100;
  public final height:Float = 4000;
  public final width:Float = 2550;
  public final length:Float = 13600;

  /** Leaning angle from upright, or null when this edge cannot stand on the deck. */
  public function tilt(stand:Float, along:Float, thickness:Float):Null<Int> {
    if (along > length) return null;
    for (degrees in 0...91) {
      final a = degrees * Math.PI / 180;
      if (stand * Math.cos(a) + thickness * Math.sin(a) <= height - deck
        && stand * Math.sin(a) + thickness * Math.cos(a) <= width) {
        return degrees;
      }
    }
    return null;
  }

  public function carry(length:Float, height:Float, thickness:Float):String {
    final upright = tilt(height, length, thickness);
    final turned = tilt(length, height, thickness);
    if (upright == null && turned == null) return "OVERSIZE";
    if (upright != null && (turned == null || upright <= turned)) return upright == 0 ? "upright" : 'lean $upright deg';
    return turned == 0 ? "on end" : 'on end, lean $turned deg';
  }
}

/** One wall frame with the layers, doors and windows fitted before delivery. */
struct ShopPanel {
  /** Planning weight of a double glazed window or entrance door, in kg per m². The supplier replaces it. */
  public static inline final openingWeight = 40.0;

  public final id:String;
  public final run:ResolvedWallFraming;
  public final start:Float;
  public final length:Float;
  public final height:Float;
  public final thickness:Float;
  public final members:Int;
  public final steel:Float;
  public final layers:Float;
  public final glazing:Float;
  /** Balance point from the left end and the underside, seen as the wall is drawn. */
  public final balanceX:Float;
  public final balanceZ:Float;
  public final openings:Array<materia.bim.core.Opening>;
  /** Areas in m² left for the site: outside layers, inside boards and cavity fill. */
  public final closingOutside:Float;
  public final closingInside:Float;
  public final closingFill:Float;
  public final anchors:Int;

  public function kg():Float return steel + layers + glazing;

  /** Distance on plan from a point to the steel of this panel. */
  public function distance(x:Float, y:Float):Float {
    final wall = run.wall;
    final along = (wall.vertical ? y - wall.y : x - wall.x) - wall.startTrim;
    final across = wall.vertical ? x - wall.x : y - wall.y;
    final a = Math.max(0, Math.max(start - along, along - start - length));
    final b = Math.max(0, Math.abs(across) - wall.assembly.coreThickness / 2);
    return Math.sqrt(a * a + b * b);
  }

  static function resolve(frame:ResolvedFraming, run:ResolvedWallFraming, id:String):Result<ShopPanel, String> {
    final wall = run.wall;
    final seam = wall.panelBreak;
    final joint = seam == null ? wall.span() : seam.along - wall.startTrim;
    final left = seam == null || id != seam.id;
    function here(x:Float):Bool return seam == null || (x < joint) == left;
    var low = Math.POSITIVE_INFINITY;
    var high = Math.NEGATIVE_INFINITY;
    var top = 0.0;
    var steel = 0.0;
    var layers = 0.0;
    var sumX = 0.0;
    var sumZ = 0.0;
    var count = 0;
    var outside = 0.0;
    var inside = 0.0;
    var fill = 0.0;
    var glazing = 0.0;
    function add(kg:Float, x:Float, z:Float):Void {
      sumX += kg * x;
      sumZ += kg * z;
    }
    for (entry in run.schedule) {
      final m = entry.member;
      final c = m.component;
      if (!here(m.centerX())) continue;
      final stock = SteelPreset.catalog().find(p -> p.profile == m.profile);
      if (stock == null) return Err('Panel $id has no weight for profile ${m.profile}');
      final kg = stock.stockKg(m.length);
      count++;
      steel += kg;
      add(kg, m.centerX(), m.centerZ());
      low = Math.min(low, c.along);
      high = Math.max(high, c.along + m.extentX());
      if (m.role == "stud") top = Math.max(top, c.base + m.length);
    }
    var depth = wall.assembly.coreThickness;
    for (l in wall.assembly.layers) {
      if (l.workshop
        && (l.face == "exterior" || l.face == "interior")) {
        depth += l.thickness;
      }
    }
    for (p in run.sheathing) {
      final c = p.component;
      final source = p.source;
      if (source == null || !source.workshop || !here(c.along + c.width / 2)) continue;
      if (!p.inWorkshop()) {
        final area = p.area() / 1e6;
        switch source.face {
          case "interior": inside += area;
          case "cavity": fill += area;
          default: outside += area;
        }
        continue;
      }
      final material = source.definition;
      if (material == null) return Err('Workshop layer #${source.id} needs a material with a density');
      final kg = p.area() * p.thickness / 1e9 * material.physical.density;
      layers += kg;
      add(kg, c.along + c.width / 2, c.base + c.height / 2);
    }
    if (count == 0) return Err('Panel $id has no steel');
    final openings = wall.openings.filter(o -> here(o.along - wall.startTrim + o.width / 2));
    for (o in openings) {
      if (o.workshop) {
        final kg = 1.0 * o.width * o.height / 1e6 * openingWeight;
        glazing += kg;
        add(kg, o.along - wall.startTrim + o.width / 2, o.sill + o.height / 2);
      }
    }
    final total = steel + layers + glazing;
    return Ok(ShopPanel(id, run, low, high - low, top, depth, count, steel, layers, glazing, sumX / total - low,
      sumZ / total, openings, outside, inside, fill,
      frame.anchors.count(a -> a.run.storey.id == run.storey.id && a.run.wall.id == wall.id
      && here((wall.vertical ? a.y - wall.y : a.x - wall.x) - wall.startTrim))));
  }

  public static function all(frame:ResolvedFraming):Result<Array<ShopPanel>, String> {
    final result:Array<ShopPanel> = [];
    for (run in frame.walls) {
      if (run.schedule.length == 0) continue;
      final seam = run.wall.panelBreak;
      result.push(try resolve(frame, run, seam == null ? run.wall.id : run.wall.id + "/start"));
      if (seam != null) result.push(try resolve(frame, run, seam.id));
    }
    return Ok(result);
  }

  public static function csv(panels:Array<ShopPanel>, limits:LorryLimits):String {
    function n(value:Float):Float return value.roundTo(1);
    final out = StringBuilder();
    out.append("storey,wall,name,panel,length_mm,height_mm,thickness_mm,members,steel_kg,layers_kg,"
      + "openings_kg,total_kg,balance_x_mm,balance_z_mm,workshop_openings,site_openings,closing_outside_m2,"
      + "closing_inside_m2,closing_fill_m2,raft_anchors,transport\n");
    for (p in panels) {
      final wall = p.run.wall;
      function named(workshop:Bool):String
        return SteelFraming.quote([for (o in p.openings) if (o.workshop == workshop) o.id].join(" "));
      out.append([for (s in [p.run.storey.id, wall.id, wall.label, p.id]) SteelFraming.quote(s)].join(",") + ","
        + [p.length, p.height, p.thickness, p.members, p.steel, p.layers, p.glazing, p.kg(), p.balanceX,
        p.balanceZ].map(n).join(",")
        + "," + named(true) + "," + named(false) + "," + [p.closingOutside, p.closingInside,
        p.closingFill].map(n).join(",")
        + ',${p.anchors},' + SteelFraming.quote(limits.carry(p.length, p.height, p.thickness)) + "\n");
    }
    return out.toString();
  }
}
