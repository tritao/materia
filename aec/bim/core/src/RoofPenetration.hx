package materia.bim.core;

import materia.bim.core.RoofOpening.HostPlane;
import materia.bim.core.RoofSurface.RoofVertex;

/** A straight vertical sleeve between two parallel planes. Width and depth
    are outside dimensions. A zero bore denotes a solid plate. */
struct RoofSleeve {
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final depth:Float;
  public final innerWidth:Float;
  public final innerDepth:Float;
  public final round:Bool;
  public final base:Float;
  public final height:Float;
  public final dx:Float = 0;
  public final dy:Float = 0;

  public function volume():Float
    return (width * depth - innerWidth * innerDepth) * (round ? Math.PI / 4 : 1) * height;

  public function key():String
    return [x, y, width, depth, innerWidth, innerDepth, base, height, dx, dy].join(",") + (round ? "c" : "r");

  public function z(u:Float, v:Float):Float return base + (u - x) * dx + (v - y) * dy;

  public function span(horizontal:Bool, offset:Float, inner:Bool):Float {
    final w = inner ? innerWidth : width;
    final d = inner ? innerDepth : depth;
    final delta = offset - (horizontal ? y : x);
    final limit = (horizontal ? d : w) / 2;
    if (delta < -limit || delta >= limit) return 0;
    return if (round) Math.sqrt(Math.max(0, limit * limit - delta * delta)) else (if (horizontal) w else d) / 2;
  }
}

/** Short roof terminal. Height is measured above the highest finished
    roof contact. The sleeve continues below the lowest deck contact. */
struct RoofPenetration {
  public final id:String;
  public final label:String;
  public final kind:String;
  public final profile:String;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  public final height:Int;
  public final body:Layer;
  public final flashing:Layer;

  public function round():Bool return profile == "circular";
  public function sizeY():Int return round() ? width : depth;

  public function opening():Result<RoofOpening, String> {
    if ((switch kind {
      case "chimney" | "vent" | "pipe": false;
      default: true;
    })) {
      return Err("Choose chimney, vent or pipe");
    }
    if ((switch profile {
      case "rectangular" | "circular": false;
      default: true;
    })) {
      return Err("Choose a rectangular or circular profile");
    }
    if (body.thickness <= 0 || width <= 2 * body.thickness || sizeY() <= 2 * body.thickness)
      return Err('Leave an open bore inside #$id');
    if (height < 150 || flashing.thickness <= 0 || flashing.thickness >= 100)
      return Err("Leave at least 150 mm above the roof for flashing and collar");
    final w = width / 2 + 100;
    final d = sizeY() / 2 + 100;
    final clearance:Array<RoofVertex> = [];
    if (round()) {
      // Circumscribe the apron for conservative polygon collision checks.
      final radius = w / Math.cos(Math.PI / 64);
      for (i in 0...64) {
        final a = (2 * i + 1) * Math.PI / 64;
        clearance.push({x: x + radius * Math.cos(a), y: y + radius * Math.sin(a), z: 0.0});
      }
    } else {
      for (p in [{x: x - w, y: y - d}, {x: x + w, y: y - d}, {x: x + w, y: y + d}, {x: x - w, y: y + d}])
        clearance.push({x: p.x, y: p.y, z: 0.0});
    }
    return Ok(RoofOpening(id, x, y, width, sizeY(), clearance:, round: round()));
  }

  public function build(host:HostPlane, thickness:Int, parts:Array<RoofTrim>):Result<Void, String> {
    final w = width * 1.0;
    final d = sizeY() * 1.0;
    final t = body.thickness;
    final g = flashing.thickness;
    final slope = Math.sqrt(host.dx * host.dx + host.dy * host.dy);
    final rise = round() ? w / 2 * slope : (w * Math.abs(host.dx) + d * Math.abs(host.dy)) / 2;
    final finish = host.z + thickness;
    final bottom = host.z - rise - 100;
    final top = finish + rise + height;
    if (top + 100 > 2147483647.0 || bottom < -2147483648.0) return Err("Roof penetration exceeds elevation range");
    function add(suffix:String, name:String, layer:Layer, sleeves:Array<RoofSleeve>):Void {
      final key = suffix == "" ? id : id + ":derived:" + suffix;
      final title = label.toLowerCase() == name ? label : label + " " + name;
      parts.push(RoofTrim(key, title, layer, RoofPanels([]), 0, [], sleeves:));
    }
    add("", kind, body, [RoofSleeve(x, y, w, d, w - 2 * t, d - 2 * t, round(), bottom, top - bottom)]);
    add("flashing", "flashing", flashing, [
      RoofSleeve(x, y, w + 200, d + 200, w, d, round(), finish, g, host.dx, host.dy),
      RoofSleeve(x, y, w + 2 * g, d + 2 * g, w, d, round(), finish + g, 100, host.dx, host.dy)
    ]);
    if (kind == "chimney") {
      // Projecting coping retains the full flue opening.
      add("cap", "coping", body, [RoofSleeve(x, y, w + 100, d + 100, w - 2 * t, d - 2 * t, round(), top, 60)]);
    } else if (kind == "vent") {
      final hood = [RoofSleeve(x, y, w + 80, d + 80, 0, 0, round(), top + 60, g)];
      // Two posts stand on the wall section without blocking the air path.
      for (side in [-1, 1]) hood.push(RoofSleeve(x + side * (w - t) / 2, y, t, t, 0, 0, true, top, 60));
      add("hood", "vent hood", flashing, hood);
    }
    return Ok();
  }
}
