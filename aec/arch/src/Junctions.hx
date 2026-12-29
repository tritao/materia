package materia.arch;

import materia.bim.core.Wall;
import materia.bim.core.WallNetwork;
import materia.bim.core.WallNetwork.WallContact;
import materia.bim.core.WallNetwork.WallJunction;

/** Butt joints on a half-millimetre grid. Offsets are relative to the authored baseline. */
internal class Junctions {
  static function trim(w:Wall, node:WallJunction):Float {
    var across = 0.0;
    final atStart = node.x == w.x && node.y == w.y;
    var straight = false;
    for (c in node.contacts) {
      if (c.wall.vertical != w.vertical) {
        final towardRun = atStart == w.vertical;
        final positive = node.kind == Corner && !w.vertical ? !towardRun : towardRun;
        across = across.max(c.wall.faceDepth(positive));
      }
      else if (c.wall.id != w.id) straight = true;
    }
    return switch node.kind {
      case FreeEnd, Straight: 0.0;
      case Corner: w.vertical ? across : -across;
      case Tee: straight ? 0.0 : across;
      case Cross: w.vertical == node.hostVertical() ? 0.0 : across;
    };
  }

  // Rectangular boundaries split whenever either incident room changes. Every
  // junction is already an endpoint. Multipart seams and free walls need the
  // full network since they can pass through a junction without splitting.
  static function endpoints(walls:Array<Wall>):(Wall) -> Array<WallJunction> {
    final groups = Map<String, Array<WallContact>>();
    function add(key:String, wall:Wall, at:Int):Void {
      final contacts = groups.get(key);
      final contact = WallContact(wall, at);
      if (contacts == null) groups.set(key, [contact]);
      else contacts.push(contact);
    }
    for (w in walls) {
      add(w.x + "," + w.y, w, 0);
      add(w.endX() + "," + w.endY(), w, w.length);
    }
    final result = Map<String, WallJunction>();
    for (key => contacts in groups) {
      final first = contacts[0];
      final w = first.wall;
      result.set(key, WallJunction(first.along == 0 ? w.x : w.endX(),
        first.along == 0 ? w.y : w.endY(), contacts));
    }
    return w -> {
      final start = result.get(w.x + "," + w.y);
      final finish = result.get(w.endX() + "," + w.endY());
      return start == null || finish == null ? [] : [start, finish];
    };
  }

  static function contacts(walls:Array<Wall>, splitAtContacts:Bool):(Wall) -> Array<WallJunction> {
    if (splitAtContacts) return endpoints(walls);
    final network = WallNetwork(walls);
    return w -> network.along(w.id);
  }

  public static function trimmed(w:Wall, start:Float, end:Float):Wall
    return start == w.startTrim && end == w.endTrim ? w : Wall(w.id, w.label, w.owner, w.face,
      w.neighbor, w.assembly, w.x, w.y, w.vertical, w.length, w.openings, start, end, w.cabinetRun, w.machining,
      w.steelPreset, w.exteriorPositive, w.panelBreak, w.backingStuds, w.studOverrides, w.steelRoofHead, w.steelBase,
      w.fastening, w.bracing, w.bearing, w.steelTrack, w.studSpacing);

  public static function checkOpenings(w:Wall):Result<Void, String> {
    for (o in w.openings) {
      if (o.along < w.startTrim || o.along + o.width > w.length - w.endTrim)
        return Err('Opening #${o.id} intersects junction on ${w.id}');
    }
    return Ok();
  }

  public static function resolve(walls:Array<Wall>, splitAtContacts:Bool):Result<Array<Wall>, String> {
    final result:Array<Wall>= [];
    final alongWall = contacts(walls, splitAtContacts);
    for (w in walls) {
      final nodes = alongWall(w);
      if (nodes.length < 2) return Err('Missing endpoints on ${w.id}');
      final a = trim(w, nodes[0]);
      final b = trim(w, nodes[nodes.length - 1]);
      // Always recheck contact trims, even on retained wall runs.
      final joined = trimmed(w, a, b);
      if (joined.span() <= 0) return Err('Junction consumes wall ${w.id}');
      try checkOpenings(joined);
      for (o in w.openings) {
        if (o.intersectsJunction(w, nodes))
          return Err('Opening #${o.id} intersects junction on ${w.id}');
      }
      result.push(joined);
    }
    try WallBounds(result).validate();
    return Ok(result);
  }
}
