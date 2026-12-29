package materia.arch;

import materia.bim.core.Boundary;
import materia.bim.core.Space;
import materia.bim.core.Wall;
import std.text.TextCursor;

/** Derived IDs follow the contact topology, independent of coordinates and HXON override blocks. */
internal class WallIdentity {
  public static function generated(owner:String, side:String, neighbor:String, span:String):String
    return 'auto-$owner-$side-' + (if (neighbor == "") span else neighbor + (if (span == "shared") "" else "-" + span));

  public static function selector(w:Wall):String {
    final prefix = generated(w.owner, w.face, "", "");
    final cursor = TextCursor(w.id);
    final suffix = if (cursor.skipText(prefix)) w.id.slice(cursor.index()) else {
      final bytes = w.id.utf8Bytes();
      final off = prefix.byteLength();
      off < bytes.length ? w.id.slice(bytes.textIndex(off)) : "";
    };
    if (w.neighbor == "") return suffix;
    if (suffix == w.neighbor) return "shared";
    final nCursor = TextCursor(suffix);
    if (nCursor.skipText(w.neighbor + "-")) return suffix.slice(nCursor.index());
    final bytes = suffix.utf8Bytes();
    final off = w.neighbor.byteLength() + 1;
    return off < bytes.length ? suffix.slice(bytes.textIndex(off)) : "";
  }

  public static function remap(span:String, ids:Map<String, String>):String
    return [for (part in span.split("-")) ids.get(part) ?? part].join("-");

  public static function span(edge:Boundary, spaces:Array<Space>):String {
    final vertical = edge.x1 == edge.x2;
    final start = vertical ? edge.y1 : edge.x1;
    var ownerPart = edge.owner;
    var oppositePart = edge.neighbor;
    var before = "start";
    var after = "end";
    for (room in spaces) {
      for (s in room.parts) {
        final covers = vertical ? s.y <= start && s.north() > start : s.x <= start && s.east() > start;
        if (covers && room.id == edge.owner) {
          final owns = switch edge.face {
            case East: s.east() == edge.x1;
            case West: s.x == edge.x1;
            case North: s.north() == edge.y1;
            case South: s.y == edge.y1;
          };
          if (owns) ownerPart = s.id;
        }
        final adjacent = switch edge.face {
          case East: s.x == edge.x1;
          case West: s.east() == edge.x1;
          case North: s.y == edge.y1;
          case South: s.north() == edge.y1;
        };
        if (!adjacent) continue;
        if (covers && room.id == edge.neighbor) oppositePart = s.id;
        if (vertical ? s.north() == edge.y1 : s.east() == edge.x1) before = s.id;
        if (vertical ? s.y == edge.y2 : s.x == edge.x2) after = s.id;
      }
    }
    if (edge.neighbor != null) {
      return ownerPart == edge.owner && oppositePart == edge.neighbor
        ? "shared" : 'shared-$ownerPart-$oppositePart';
    }
    return ownerPart == edge.owner ? '$before-$after' : 'part-$ownerPart-$before-$after';
  }
}
