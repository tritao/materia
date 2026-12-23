package framingkit.geometry;

import cadkit.modeling.Location;
import cadkit.modeling.Part;
import cadkit.modeling.Plane;
import cadkit.modeling.Vector;
import framingkit.FramingMachining.MachiningOperation;

/** Local profile axes are across the web, along the member, and up the flange. */
class MachinedProfile {
  /** Orient a profile about the centre of its nominal box in a wall or horizontal frame. */
  public static function placement(web:Float, flange:Float, length:Float, horizontal:Bool, flipped:Bool,
      verticalWall:Bool, floor:Bool = false):Plane {
    final along = verticalWall ? Vector.Y() : Vector.X();
    final up = floor ? Vector.Y() : Vector.Z();
    final station = horizontal ? along : up;
    final normal = (horizontal ? up : along).scale(flipped ? -1 : 1);
    final across = station.cross(normal);
    final origin = across.scale(-web / 2).add(station.scale(-length / 2)).add(normal.scale(-flange / 2));
    return new Plane(origin, across, normal);
  }

  public static function placementFor(member:framingkit.SteelFraming.CutMember, verticalWall:Bool):Plane {
    final item = member.component;
    final section = item.section ?? throw new Exception('Missing section for ${item.id}');
    final line = member.strap;
    if (line != null) {
      final along = verticalWall ? Vector.Y() : Vector.X();
      return new Plane(new Vector(), along.scale(line.dx).add(Vector.Z().scale(line.dz)),
        Vector.Z().scale(line.dx).add(along.scale(-line.dz)));
    }
    if (member.role == "opening-header") return placement(item.width, item.height, member.length, true, true, true);
    if (member.role == "block-clip")
      return new Plane(new Vector(), verticalWall ? Vector.X().scale(-1) : Vector.Y(), Vector.Z());
    if (member.sheetPiece != null) return Plane.XY();
    if (member.braceRise != 0) {
      final dx = member.braceRun() / member.length;
      final dz = member.braceRise / member.length;
      final axis = new Vector(dx, 0, dz);
      final side = new Vector(dz, 0, -dx);
      final web = axis.cross(side);
      return new Plane(web.scale(-item.depth / 2).add(axis.scale(-member.length / 2))
        .add(side.scale(-item.width / 2)), web, side);
    }
    if (member.trackSlope == 0)
      return placement(item.depth, section.horizontal ? item.height : item.width,
        member.length, section.horizontal, section.flipped, verticalWall,
        member.role == "joist" || member.role == "rim-track");
    final along = verticalWall ? Vector.Y() : Vector.X();
    final cosine = 1 / member.trackFactor();
    final sine = member.trackSlope * cosine;
    final station = along.scale(cosine).add(Vector.Z().scale(sine));
    final normal = along.scale(sine).add(Vector.Z().scale(-cosine));
    final across = station.cross(normal);
    return new Plane(across.scale(-item.depth / 2).add(station.scale(-member.length / 2)), across, normal);
  }

  public static function forMember(entry:framingkit.FramingMachining.MemberSchedule):Part {
    final stock = undrilled(entry);
    if (!entry.operations.exists(op -> op.kind == ConnectionHole && op.bore != null)) return stock;
    defer stock.close();
    final tools:Array<Part> = [];
    defer close(tools);
    final m = entry.member;
    final plane = placementFor(m, false);
    for (op in entry.operations) {
      final b = op.bore;
      if (b == null || op.kind == FlangeDimple) continue;
      if (m.strap != null) {
        tools.push(Part.cylinderAlong((op.diameter ?? 0) / 2,
          new Vector(op.station - m.length / 2, -m.component.depth, 0),
          Vector.Y(), 2 * m.component.depth));
        continue;
      }
      final center = m.role == "block-clip"
        || m.role == "opening-header" ? new Vector(b.x, op.station - m.length / 2, b.z)
        : m.role == "stud" ? new Vector(b.x, b.y, op.station - m.length / 2)
        : m.role == "joist" ? new Vector(b.y, op.station - m.length / 2, b.z)
        : new Vector(op.station - m.length / 2, b.y, b.z);
      final axis = new Vector(b.dx, b.dy, b.dz);
      if (m.braceRise != 0) {
        final origin = new Vector(m.component.depth / 2 + b.y - 2, op.station, m.component.width / 2 + b.z);
        tools.push(Part.cylinderAlong((op.diameter ?? 0) / 2, origin, Vector.X(), 4));
        continue;
      }
      final reach = Math.max(2, (m.component.section?.thickness ?? 0) + 0.1);
      final start = plane.toLocal(center.subtract(axis.scale(reach)));
      final end = plane.toLocal(center.add(axis.scale(reach)));
      tools.push(Part.cylinderAlong((op.diameter ?? 0) / 2, start, end.subtract(start).scale(0.5 / reach), 2 * reach));
    }
    final result = stock.subtractAll(tools);
    defer result.close();
    return result.refined();
  }

  static function undrilled(entry:framingkit.FramingMachining.MemberSchedule):Part {
    final member = entry.member;
    final item = member.component;
    final section = item.section ?? throw new Exception('Missing section for ${item.id}');
    if (member.role == "opening-header")
      return build(item.width, item.height, section.lip, section.thickness, member.length, entry.operations);
    final piece = member.sheetPiece;
    if (piece != null) {
      final points = [for (v in piece.points) new Vector(v.y - piece.centerY, v.z - piece.centerZ)];
      final stock = Part.prism(points, -member.length / 2, member.length / 2);
      defer stock.close();
      return stock.placed(Plane.YZ().location());
    }
    final flange = section.horizontal ? item.height : item.width;
    final track = member.trackSlope;
    final head = member.headSlope * (member.flipped ? -1 : 1);
    if (track == 0 && head == 0)
      return build(item.depth, flange, section.lip, section.thickness, member.length, entry.operations);

    final start = Math.min(0, -track * flange);
    final operations = start == 0
      ? entry.operations : [for (op in entry.operations) op.with(station: op.station - start)];
    final stock = build(item.depth, flange, section.lip, section.thickness,
      member.length + Math.abs(track) * flange, operations);
    defer stock.close();
    final placed = stock.translated(new Vector(0, start, 0));
    defer placed.close();
    final low = -1.0, high = flange + 1;
    final tip = member.length - Math.max(0, head * flange);
    final cut = track != 0 ? [
      new Vector(-track * low, low), new Vector(member.length - track * low, low),
      new Vector(member.length - track * high, high), new Vector(-track * high, high)
    ] : [
      new Vector(-1, low), new Vector(tip + head * low, low),
      new Vector(tip + head * high, high), new Vector(-1, high)
    ];
    final prism = Part.prism(cut, -1, item.depth + 1);
    defer prism.close();
    final envelope = prism.placed(Plane.YZ().location());
    defer envelope.close();
    final fitted = placed.intersect(envelope);
    defer fitted.close();
    return fitted.refined();
  }

  static function close(parts:Array<Part>):Void for (part in parts) part.close();

  static function edge(x:Float, length:Float, direction:Int, swages:Array<MachiningOperation>):Array<Vector> {
    final points:Array<Vector> = [];
    var y = 0.0;
    var at = x;
    if (swages.length > 0) {
      final first = swages[0];
      if (first.station <= (first.lead ?? 0)) at += (first.step ?? 0) * direction;
    }
    function add():Void {
      final last = points[points.length - 1];
      if (last == null || last.x != at || last.y != y) points.push(new Vector(at, y));
    }
    points.push(new Vector(at, y));
    for (op in swages) {
      final lead = op.lead ?? 0, step = direction * (op.step ?? 0);
      if (op.station - y >= lead) {
        y = op.station - lead;
        add();
        at += step;
        y += lead;
        add();
      }
      y = Math.min(y + (op.length ?? 0), length);
      add();
      if (length - y > lead) {
        y += lead;
        at -= step;
        add();
      }
    }
    y = length;
    add();
    return points;
  }

  static function strip(x0:Float, x1:Float, z0:Float, z1:Float, length:Float, left:Int, right:Int,
      swages:Array<MachiningOperation>):Part {
    final a = edge(x0, length, left, left == 0 ? [] : swages);
    final b = edge(x1, length, right, right == 0 ? [] : swages);
    b.reverse();
    return Part.prism(a.concat(b), z0, z1);
  }

  static function box(x0:Float, x1:Float, y:Float, length:Float, z0:Float, z1:Float):Part {
    final blank = Part.box(x1 - x0, length, z1 - z0, Min, Min, Min);
    defer blank.close();
    return blank.translated(new Vector(x0, y, z0));
  }

  static function flangeTool(points:Array<Vector>, x:Float, depth:Float, flange:Float):Part {
    final blank = Part.prism(points, 0, depth);
    defer blank.close();
    return blank.placed(new Location(new Plane(new Vector(x, 0, flange), new Vector(0, 0, -1), new Vector(1, 0, 0))));
  }

  public static function build(web:Float, flange:Float, lip:Float, thickness:Float, length:Float,
      operations:Array<MachiningOperation>):Part {
    final swages = operations.filter(op -> op.kind == Swage);
    swages.sort((a, b) -> std.Comparison.compare(a.station, b.station));
    final strips:Array<Part> = [];
    defer close(strips);
    strips.push(strip(0, web, 0, thickness, length, 1, -1, swages));
    strips.push(strip(0, thickness, thickness, flange, length, 1, 1, swages));
    strips.push(strip(web - thickness, web, thickness, flange, length, -1, -1, swages));
    if (lip > 0) {
      strips.push(strip(thickness, lip, flange - thickness, flange, length, 1, 0, swages));
      strips.push(strip(web - lip, web - thickness, flange - thickness, flange, length, 0, -1, swages));
    }
    final blank = Part.fuseAll(strips);
    defer blank.close();
    final tools:Array<Part> = [];
    defer close(tools);
    final pocket = thickness * 4;
    for (op in operations) {
      final y = op.station;
      final size = op.length ?? 0.0;
      switch op.kind {
        case WebNotch:
          tools.push(box(thickness, web - thickness, y, size, thickness - pocket, thickness));
        case ServiceHole:
          tools.push(Part.cylinderSpan((op.diameter ?? 0) / 2, thickness - pocket, thickness, web / 2, y));
        case FlangeDimple:
          final lift = flange / 2 + op.flangeLift();
          final radius = (op.diameter ?? 0) / 2;
          for (x in [0.0, web - pocket])
            tools.push(Part.cylinderAlong(radius, new Vector(x, y, lift), new Vector(1, 0, 0), pocket));
          final seat = op.bore?.seat ?? 0;
          if (seat != 0) tools.push(Part.cylinderAlong(op.bore?.seatRadius ?? framingkit.ConnectionPattern.headRadius,
            new Vector(seat > 0 ? web - seat : 0, y, lift), Vector.X(), Math.abs(seat)));
        case LipNotch:
          final step = op.step ?? 0;
          for (left in [true, false]) {
            final inner = left ? lip : web - lip;
            final outer = left ? thickness : web - thickness;
            tools.push(Part.prism([
              new Vector(inner, y - step),
              new Vector(outer, y),
              new Vector(outer, y + size),
              new Vector(inner, y + size + step)
            ], flange - pocket, flange));
          }
        case Chamfer:
          tools.push(box(thickness, web - thickness, y, size, thickness - pocket, thickness));
          final shift = swages.find(swage -> y >= swage.station && y <= swage.station + (swage.length ?? 0))?.step ?? 0;
          tools.push(box(thickness + shift, lip + shift, y, size, flange - pocket, flange));
          tools.push(box(web - lip - shift, web - thickness - shift, y, size, flange - pocket, flange));
          final tipY = op.reversed ? y + size : y;
          for (x in [0.0, web - pocket]) {
            tools.push(flangeTool([new Vector(0, y), new Vector(size, tipY), new Vector(0, y + size)],
              x, pocket, flange));
            tools.push(flangeTool([new Vector(flange - size, tipY), new Vector(flange, y),
              new Vector(flange, y + size)], x, pocket, flange));
          }
        case Swage | ConnectionHole:
      }
    }
    final result = blank.subtractAll(tools);
    defer result.close();
    return result.refined();
  }
}
