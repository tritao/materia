package materia.bim.core;

enum JunctionKind {
  FreeEnd;
  Straight;
  Corner;
  Tee;
  Cross;
}

/** One incident wall at a junction. Through walls contribute two directions. */
struct WallContact {
  public final wall:Wall;
  public final along:Int;

  public function through():Bool return along > 0 && along < wall.length;

  public function key():String
    return wall.id + (if (along == 0) ":start" else if (through()) ":through" else ":end");
}

class WallJunction {
  public final kind:JunctionKind;
  public final id:String;

  /** The continuous baseline wins. With four ends the horizontal pair owns the centre. */
  public function hostVertical():Bool {
    final through = contacts.find(c -> c.through());
    if (through != null) return through.wall.vertical;
    return kind == Tee && contacts.count(c -> c.wall.vertical) == 2;
  }

  public function new(public final x:Int, public final y:Int, public final contacts:Array<WallContact>) {
    contacts.sort((a, b) -> std.Comparison.compare(a.wall.id, b.wall.id));
    id = [for (contact in contacts) contact.key()].join("|");
    var west = false;
    var east = false;
    var south = false;
    var north = false;
    for (c in contacts) {
      if (c.wall.vertical) {
        if (c.along > 0) south = true;
        if (c.along < c.wall.length) north = true;
      } else {
        if (c.along > 0) west = true;
        if (c.along < c.wall.length) east = true;
      }
    }
    final degree = (west ? 1 : 0) + (east ? 1 : 0) + (north ? 1 : 0) + (south ? 1 : 0);
    kind = switch degree {
      case 4: Cross;
      case 3: Tee;
      case 2: (east && west) || (north && south) ? Straight : Corner;
      default: FreeEnd;
    };
  }
}

/** Storey-local incidence on untrimmed baselines. No wall is split at a through contact. */
class WallNetwork {
  public final junctions:Array<WallJunction> = [];
  final runs = Map<String, Array<WallJunction>>();
  final points = Map<String, WallJunction>();

  public function new(walls:Array<Wall>) {
    final ordered = walls.copy();
    ordered.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (w in ordered) runs.set(w.id, []);
    // Index collinear runs so intersection lookup visits only walls on the two axes.
    final columns = Map<Int, Array<Wall>>();
    final rows = Map<Int, Array<Wall>>();
    for (w in ordered) {
      final index = w.vertical ? columns : rows;
      final axis = w.vertical ? w.x : w.y;
      final line = index.get(axis);
      if (line == null) index.set(axis, [w]);
      else line.push(w);
    }
    function collect(line:Null<Array<Wall>>, at:Int, contacts:Array<WallContact>):Void {
      if (line == null) return;
      for (w in line) {
        final start = w.vertical ? w.y : w.x;
        if (at >= start && at <= start + w.length) contacts.push(WallContact(w, at - start));
      }
    }
    function add(x:Int, y:Int):Void {
      final key = x + "," + y;
      if (points.exists(key)) return;
      final contacts:Array<WallContact> = [];
      collect(columns.get(x), y, contacts);
      collect(rows.get(y), x, contacts);
      final node = WallJunction(x, y, contacts);
      points.set(key, node);
      junctions.push(node);
      for (c in contacts) {
        final run = runs.get(c.wall.id);
        run?.push(node);
      }
    }
    // Endpoints already cover corners and tees. Search only columns strictly
    // inside a horizontal run for crossings through both wall interiors.
    final axes = [for (axis in columns.keys()) axis];
    axes.sort((a, b) -> std.Comparison.compare(a, b));
    for (w in ordered) {
      add(w.x, w.y);
      add(w.vertical ? w.x : w.x + w.length, w.vertical ? w.y + w.length : w.y);
      if (w.vertical) continue;
      var lo = 0;
      var hi = axes.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (axes[mid] <= w.x) lo = mid + 1;
        else hi = mid;
      }
      final crossings:Array<Wall> = [];
      while (lo < axes.length && axes[lo] < w.endX()) {
        for (v in columns.get(axes[lo++]) ?? []) {
          if (w.y > v.y && w.y < v.endY()) crossings.push(v);
        }
      }
      // Preserve the public junction order regardless of coordinate order.
      crossings.sort((a, b) -> std.Comparison.compare(a.id, b.id));
      for (v in crossings) add(v.x, w.y);
    }
    for (w in ordered) {
      final run = runs.get(w.id);
      run?.sort((a, b) -> if (w.vertical)(if (a.y < b.y) -1 else if (a.y > b.y) 1 else 0) else if (a.x < b.x)
        -1 else if (a.x > b.x) 1 else 0);
    }
  }

  public function at(x:Int, y:Int):Null<WallJunction> return points.get(x + "," + y);

  /** Junctions in baseline order, including both ends. */
  public function along(id:String):Array<WallJunction> return runs.get(id) ?? [];

  public function neighbors(id:String):Array<String> {
    final ids:Array<String> = [];
    for (node in along(id)) {
      for (c in node.contacts) {
        if (c.wall.id != id && !ids.contains(c.wall.id)) ids.push(c.wall.id);
      }
    }
    return ids;
  }
}
