package bimkit.core;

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
    return wall.id + (along == 0 ? ":start" : through() ? ":through" : ":end");
}

class WallJunction {
  public final x:Int;
  public final y:Int;
  public final contacts:Array<WallContact>;
  public final kind:JunctionKind;
  public final id:String;

  /** The continuous baseline wins. With four ends the horizontal pair owns the centre. */
  public function hostVertical():Bool {
    final through = contacts.find(c -> c.through());
    if (through != null) return through.wall.vertical;
    return kind == Tee && contacts.filter(c -> c.wall.vertical).length == 2;
  }

  public function new(x:Int, y:Int, contacts:Array<WallContact>) {
    this.x = x;
    this.y = y;
    this.contacts = contacts;
    contacts.sort((a, b) -> a.wall.id < b.wall.id ? -1 : a.wall.id > b.wall.id ? 1 : 0);
    id = [for (contact in contacts) contact.key()].join("|");
    var west = false, east = false, south = false, north = false;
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
  final runs = new Map<String, Array<WallJunction>>();
  final points = new Map<String, WallJunction>();

  public function new(walls:Array<Wall>) {
    final ordered = walls.copy();
    ordered.sort((a, b) -> a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
    for (w in ordered) runs.set(w.id, []);
    // Index collinear runs so intersection lookup visits only walls on the two axes.
    final columns = new Map<Int, Array<Wall>>();
    final rows = new Map<Int, Array<Wall>>();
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
        if (at >= start && at <= start + w.length) contacts.push(new WallContact(w, at - start));
      }
    }
    function add(x:Int, y:Int):Void {
      final key = x + "," + y;
      if (points.exists(key)) return;
      final contacts:Array<WallContact> = [];
      collect(columns.get(x), y, contacts);
      collect(rows.get(y), x, contacts);
      final node = new WallJunction(x, y, contacts);
      points.set(key, node);
      junctions.push(node);
      for (c in contacts) {
        final run = runs.get(c.wall.id);
        if (run != null) run.push(node);
      }
    }
    // Endpoints already cover corners and tees. Search only columns strictly
    // inside a horizontal run for crossings through both wall interiors.
    final axes = [for (axis in columns.keys()) axis];
    axes.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
    for (w in ordered) {
      add(w.x, w.y);
      add(w.vertical ? w.x : w.x + w.length, w.vertical ? w.y + w.length : w.y);
      if (w.vertical) continue;
      var lo = 0, hi = axes.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (axes[mid] <= w.x) lo = mid + 1;
        else hi = mid;
      }
      final crossings:Array<Wall> = [];
      while (lo < axes.length && axes[lo] < w.endX()) {
        for (v in columns.get(axes[lo++]) ?? [])
          if (w.y > v.y && w.y < v.endY()) crossings.push(v);
      }
      // Preserve the public junction order regardless of coordinate order.
      crossings.sort((a, b) -> a.id < b.id ? -1 : a.id > b.id ? 1 : 0);
      for (v in crossings) add(v.x, w.y);
    }
    for (w in ordered) {
      final run = runs.get(w.id);
      if (run != null) run.sort((a, b) -> w.vertical ? (a.y < b.y ? -1 : a.y > b.y ? 1 : 0)
        : (a.x < b.x ? -1 : a.x > b.x ? 1 : 0));
    }
  }

  public function at(x:Int, y:Int):Null<WallJunction> return points.get(x + "," + y);

  /** Junctions in baseline order, including both ends. */
  public function along(id:String):Array<WallJunction> return runs.get(id) ?? [];

  public function neighbors(id:String):Array<String> {
    final ids:Array<String> = [];
    for (node in along(id)) for (c in node.contacts)
      if (c.wall.id != id && !ids.contains(c.wall.id)) ids.push(c.wall.id);
    return ids;
  }
}
