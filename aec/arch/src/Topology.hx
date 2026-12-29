package materia.arch;

import materia.bim.core.Boundary;
import materia.bim.core.Boundary.Face;
import materia.bim.core.FootprintPart;
import materia.bim.core.Space;

private typedef Contact = {
  final start:Int;
  final end:Int;
  final neighbor:String;
}

internal class Topology {
  // Exposed spans run in increasing coordinate order. Adjacent spans of the same
  // face cancel at their common endpoint, independent of which room owns them.
  public static function sameFootprint(before:Array<Boundary>, after:Array<Boundary>):Bool {
    final delta:Map<String, Int> = [];
    function add(key:String, amount:Int):Void delta.set(key, (delta.get(key) ?? 0) + amount);
    function accumulate(edges:Array<Boundary>, sign:Int):Void {
      for (e in edges) {
        if (e.neighbor == null) {
          add('${e.face}/${e.x1}/${e.y1}', sign);
          add('${e.face}/${e.x2}/${e.y2}', -sign);
        }
      }
    }
    accumulate(before, 1);
    accumulate(after, -1);
    for (count in delta) {
      if (count != 0) return false;
    }
    return true;
  }

  public static function resolve(levelId:String, spaces:Array<Space>,
      ?reuse:SpaceProjection):Result<Array<Boundary>, String> {
    final parts:Array<FootprintPart> = [];
    final modified:Array<FootprintPart> = [];
    final south = Map<Int, Array<FootprintPart>>();
    final north = Map<Int, Array<FootprintPart>>();
    final west = Map<Int, Array<FootprintPart>>();
    final east = Map<Int, Array<FootprintPart>>();
    function index(lines:Map<Int, Array<FootprintPart>>, at:Int, part:FootprintPart):Void {
      final line = lines.get(at);
      if (line == null) lines.set(at, [part]);
      else line.push(part);
    }
    final owners = Map<String, String>();
    for (room in spaces) {
      for (part in room.parts) {
        // Two reused spaces already passed overlap validation together.
        final known = reuse != null && reuse.spaces.exists(room.id);
        for (other in (known ? modified : parts)) {
          if (part.overlaps(other))
            return Err('Level #$levelId: spaces #${room.id} and #${owners.get(other.id)} overlap');
        }
        if (!known) modified.push(part);
        index(south, part.y, part);
        index(north, part.north(), part);
        index(west, part.x, part);
        index(east, part.east(), part);
        parts.push(part);
        owners.set(part.id, room.id);
      }
    }
    final result:Array<Boundary>= [];
    // Parts of each owner are contiguous. Only its own runs can merge.
    for (room in spaces) {
      final kept = reuse?.edges?.get(room.id);
      if (kept != null) {
        for (edge in kept) result.push(edge);
        continue;
      }
      final first = result.length;
      for (a in room.parts) {
        for (face in [South, East, North, West]) {
          final owner = owners.get(a.id) ?? a.id;
          final horizontal = face == North || face == South;
          final line = switch face {
            case South: a.y;
            case North: a.north();
            case West: a.x;
            case East: a.east();
          };
          final from = horizontal ? a.x : a.y;
          final to = horizontal ? a.east() : a.north();
          final contacts:Array<Contact>= [];
          final opposite = switch face {
            case South: north;
            case North: south;
            case West: east;
            case East: west;
          };
          for (b in opposite.get(line) ?? []) {
            final start = from.max(horizontal ? b.x : b.y);
            final end = to.min(horizontal ? b.east() : b.north());
            if (start < end) contacts.push({start: start, end: end, neighbor: owners.get(b.id) ?? b.id});
          }
          contacts.sort((l, r) -> std.Comparison.compare(l.start, r.start));
          function emit(lo:Int, hi:Int, neighbor:Null<String>):Void {
            // Internal seams have no architectural boundary. Join contiguous runs
            // across part corners so walls and openings can span a panel seam.
            if (neighbor == owner) return;
            var runIndex = first;
            while (runIndex < result.length) {
              final edge = result[runIndex];
              if (edge.owner == owner && edge.face == face && edge.neighbor == neighbor
                && (horizontal ? edge.y1 : edge.x1) == line) {
                final low = horizontal ? edge.x1 : edge.y1;
                final high = horizontal ? edge.x2 : edge.y2;
                if (high == lo || low == hi) {
                  lo = lo.min(low);
                  hi = hi.max(high);
                  result.splice(runIndex, 1);
                  continue;
                }
              }
              runIndex++;
            }
            result.push(Boundary(levelId, owner, face, neighbor, horizontal ? lo : line, horizontal ? line : lo,
              horizontal ? hi : line, horizontal ? line : hi));
          }
          var cursor = from;
          for (c in contacts) {
            if (cursor < c.start) emit(cursor, c.start, null);
            // Consume both sides of each contact, emitting the shared span exactly once.
            if (face == North || face == East) emit(c.start, c.end, c.neighbor);
            cursor = c.end;
          }
          if (cursor < to) emit(cursor, to, null);
        }
      }
    }
    return Ok(result);
  }
}
