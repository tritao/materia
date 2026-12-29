package materia.arch;

import materia.arch.BuildingRoomInput.LevelInput;
import materia.arch.BuildingStructureInput.DeckInput;
import materia.bim.core.Assembly;
import materia.bim.core.ExteriorDeck;
import materia.bim.core.PolygonRoom.Corner;
import materia.bim.core.PolygonRoom.PolygonPart;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

/** Along increases east or north, matching wall openings. Depth always
    projects away from the owner, measured from the outside wall face plus wallGap. */
internal class DeckLayout {
  public static function add(level:Storey, input:BuildingInput, spec:LevelInput,
      assemblies:Map<String, Assembly>):Result<Bool, String> {
    for (host in input.wall) {
      if (host.deck.length > 0 && level.spaces.exists(s -> s.id == host.owner)) {
        final key = host.span == "" ? try Plan.identity(host.header)
          : WallIdentity.generated(host.owner, host.face, host.neighbor ?? "", host.span);
        final wall = level.walls.find(w -> w.id == key);
        if (wall == null || wall.independent() || wall.neighbor != "")
          return Err("Decks require an exterior room wall");
        final room = spec.space.find(s -> s.header.id == wall.owner);
        final floor = assemblies.get(room?.floorFinish ?? "");
        final finished = level.elevation + (floor?.thickness ?? 0.0);
        for (d in host.deck) level.decks.push(try create(level, wall, d, finished, assemblies));
      }
    }
    return Ok(true);
  }

  static function create(level:Storey, w:Wall, d:DeckInput, finished:Float,
      assemblies:Map<String, Assembly>):Result<ExteriorDeck, String> {
    final id = try Plan.identity(d.header);
    final label = d.header.labels[0];
    final framed = d.guard == "glass" || d.guard == "metal";
    final guarded = framed || d.guard == "solid" || (d.guard == "auto" && d.kind == "balcony");
    final along = try Plan.mm(d.along, id);
    final width = try Plan.mm(d.width, id, true);
    final depth = try Plan.mm(d.depth, id, true);
    final thick = try Plan.mm(d.thickness, id, true);
    final drop = try Plan.mm(d.drop, id);
    final t = framed ? 40.0 : try Plan.mm(d.guardThickness, id, true);
    final h = try Plan.mm(d.guardHeight, id, true);
    if (along < 0 || along > w.length - width || drop < 0)
      return Err('Deck #$id must fit along its wall and have a nonnegative drop');
    if (guarded && (2.0 * t >= width || t >= depth)) return Err('Guard leaves no usable deck on #$id');
    final surface = assemblies.get(d.surface ?? "");
    if (surface != null && surface.wallContribution != "")
      return Err('Choose a layered surface for deck #$id');
    final top = finished - drop;
    final base = top - (surface?.thickness ?? 0.0);
    final v = w.vertical;
    final positive = w.face == "east" || w.face == "north";
    final gap = try Plan.mm(d.wallGap, id);
    final fall = try Plan.mm(d.outwardFall, id);
    final joint = try Plan.mm(d.jointWidth, id);
    if (fall < 0 || fall >= depth || (fall > 0 && (guarded || d.kind != "terrace")))
      return Err('Outward fall on #$id needs an open terrace and a positive run greater than the fall');
    final grade = fall / depth;
    if (joint != 0) {
      // The trial cover bears only on the outside floor. Keep the seal below the product top.
      if (joint < 1 || joint > 15 || gap < 66 || gap > 96 || fall == 0 || drop < grade * gap
        || drop > 8 || (surface?.thickness ?? 0) > 65 || thick < 110) {
        return Err('Deck #$id does not fit the supported movement joint');
      }
      final doors = w.openings.filter(o -> o.kind == "door" && o.along < along + width && o.along + o.width > along);
      if (doors.length == 0 || doors.exists(o -> o.along < along || o.along + o.width > along + width
        || o.bracketPitch <= 0 || o.trim?.threshold != "flush" || o.sill + level.elevation != top + drop
        || o.cutBelow() < 15 || o.cutBelow() > 25)) {
        return Err('Deck #$id needs a complete supported flush door within its span');
      }
    }
    if (gap < 0) return Err('Negative deck wall gap on #$id');
    final edge = if (v)(if (positive) w.right() else w.left()) else if (positive) w.top() else w.bottom();
    final origin = (v ? w.y : w.x) * 1.0 + along;
    function point(u:Float, r:Float):Corner {
      final a = origin + u;
      final b = edge + (positive ? gap + r : -gap - r);
      return Corner("", "", v ? b : a, v ? a : b);
    }
    final parts:Array<PolygonPart> = [];
    function box(suffix:String, title:String, u:Float, r:Float, end:Float, far:Float, z:Float, height:Float,
        ?assembly:Assembly, ?role:String):Void {
      final a = point(u, r);
      final b = point(end, far);
      final x = Math.min(a.x, b.x);
      final y = Math.min(a.y, b.y);
      final right = Math.max(a.x, b.x);
      final back = Math.max(a.y, b.y);
      final path = [
        Corner("", "", x, y),
        Corner("", "", right, y),
        Corner("", "", right, back),
        Corner("", "", x, back)
      ];
      final slope = positive ? -grade : grade;
      final bottom = z - grade * (positive ? r : far);
      parts.push(PolygonPart(id + suffix, label + title, true, path, bottom, height, path[0], path[1], 0,
        assembly:, slopeX: v ? slope : 0, slopeY: v ? 0 : slope, role: role ?? ""));
    }
    box("", "", 0, 0, width, depth, base - thick, thick);
    if (surface != null) box(":derived:surface", " / Surface", 0, 0, width, depth, base, surface.thickness, surface);
    if (joint > 0) {
      // Distances are relative to the inner paving edge. The door drip projects 25 mm.
      box(":derived:seal", " / Flexible seal", 0, -gap, width, joint - gap, top - 4, 4, null, "movement-seal");
      box(":derived:cover", " / Non-slip cover", 0, joint - gap, width, 0, top - 6, 6, null, "joint-cover");
      box(":derived:web", " / Deck edge support", 0, -4, width, 0, top - 100, 94, null, "edge-web");
      box(":derived:seat", " / Bearing ledge", 0, -34, width, -4, top - 12, 6, null, "edge-seat");
    }
    if (guarded) {
      for (o in w.openings) {
        if (o.kind == "door" && o.along < along + width && o.along + o.width > along
          && (o.along < along + t || o.along + o.width > along + width - t)) {
          return Err('Side guard on deck #$id crosses door #${o.id}');
        }
      }
      if (!framed) {
        box(":derived:guard-start", " / Start guard", 0, 0, t, depth - t, top, h);
        box(":derived:guard-end", " / End guard", width - t, 0, width, depth - t, top, h);
        box(":derived:guard-front", " / Front guard", 0, depth - t, width, depth, top, h);
      } else {
        final spacing = try Plan.mm(d.postSpacing, id, true);
        final glass = d.guard == "glass";
        if (h <= 150 || spacing < 100 || depth <= 100 || width <= 100)
          return Err('Insufficient height, span or post spacing for railing on #$id');
        if ((width + 2 * depth) / Math.min(spacing, 110) > 512)
          return Err('Too many railing members on #$id');
        final cap = top + h - t;
        // The front cap owns both corners. Each return owns its corner post.
        box(":derived:guard-rail-start", " / Start rail", 0, 0, t, depth - t, cap, t);
        box(":derived:guard-rail-end", " / End rail", width - t, 0, width, depth - t, cap, t);
        box(":derived:guard-rail-front", " / Front rail", 0, depth - t, width, depth, cap, t);
        function run(side:String, front:Bool, cross:Float, span:Float):Void {
          final bays = Math.ceil((span - t) / spacing);
          final pitch = (span - t) / bays;
          function member(role:String, index:String, start:Float, end:Float, size:Float, z:Float, height:Float):Void {
            final key = ":derived:guard-" + role + "-" + side + "-" + index;
            final title = " / " + side + " " + role + " " + index;
            final lo = cross + (t - size) / 2;
            final hi = lo + size;
            if (front) box(key, title, start, lo, end, hi, z, height);
            else box(key, title, lo, start, hi, end, z, height);
          }
          for (i in 0...bays + 1) {
            final x = i * pitch;
            if (!front || (i > 0 && i < bays)) member("post", "" + i, x, x + t, t, top, h - t);
            if (i == bays) continue;
            final left = x + t;
            final right = (i + 1) * pitch;
            if (glass) {
              member("glass", "" + i, left + 5, right - 5, 12, top + 60, h - t - 65);
            }
            else {
              member("base", "" + i, left, right, t, top + 60, t);
              final bars = Math.ceil((right - left) / 110) - 1;
              for (j in 0...bars) {
                final centre = left + (j + 1) * (right - left) / (bars + 1);
                member("bar", i + "-" + j, centre - 8, centre + 8, 16, top + 100, h - t - 100);
              }
            }
          }
        }
        run("start", false, 0, depth);
        run("end", false, width - t, depth);
        run("front", true, depth - t, width);
      }
    }
    final a = parts[0].path[0];
    final b = parts[0].path[2];
    if (a.x < -2147483647 || a.y < -2147483647 || b.x > 2147483647 || b.y > 2147483647)
      return Err('Deck #$id exceeds plan coordinate range');
    final deck = ExteriorDeck(id, label, d.kind, w.id, a.x, a.y, b.x, b.y, top,
      guarded ? width + 2.0 * (depth - t) : 0, parts, fall, joint, gap);
    for (other in level.decks) {
      if (deck.overlaps(other.west, other.south, other.east, other.north))
        return Err('Deck #$id overlaps deck #${other.id}');
    }
    for (room in level.spaces) {
      for (p in room.parts) {
        if (deck.overlaps(p.x, p.y, p.east(), p.north()))
          return Err('Deck #$id projects into room #${room.id}');
      }
    }
    for (room in level.polygons) {
      if (materia.bim.core.PolygonRoom.overlaps(room.outer, deck.west, deck.south, deck.east, deck.north))
        return Err('Deck #$id projects into room #${room.id}');
    }
    for (wall in level.walls) {
      if (wall.id != w.id
        && deck.overlaps(wall.left(), wall.bottom(), wall.right(), wall.top())) {
        return Err('Deck #$id intersects wall #${wall.id}');
      }
    }
    return Ok(deck);
  }
}
