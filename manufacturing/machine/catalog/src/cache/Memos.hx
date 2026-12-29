package materia.machine.cache;

import materia.cad.Shape;
import materia.cad.modeling.Part;
import materia.machine.cache.Memo.MemoStats;
import materia.machine.cache.Memo.MemoTable;

/** Every memo in the process, for profiling (`report`) and tests (`clearAll`). Memos join when they are built. */
class Memos {
  /** No initialiser: memos register from other classes' static initialisers, which may run before this class's. */
  @:processWide("every memo of the process, under its own lock; made before the program has a second thread")
  static var registry:Null<MemoRegistry>;

  static function __init__():Void shared();

  /**
   * The registry. It is made by whichever comes first, this class's `__init__` or a memo built by another class's static
   * initialiser; those all run on the thread that starts the program, before there is another.
   */
  static function shared():MemoRegistry {
    var known = registry;
    if (known == null) {
      known = MemoRegistry();
      registry = known;
    }
    return known;
  }

  /** Native solids, each caller getting its own deep copy (see `Memo`). */
  public static function parts(name:String,
      capacity:Int):materia.machine.cache.Memo<Part> return materia.machine.cache.Memo<Part>(name, capacity,
    part -> Part(independent(part.shape)),
    part -> part.close());

  /** Native shapes, each caller getting its own deep copy (see `Memo`). */
  public static function shapes(name:String,
      capacity:Int):materia.machine.cache.Memo<Shape> return materia.machine.cache.Memo<Shape>(name, capacity,
    shape -> independent(shape),
    shape -> shape.close());

  /**
   * A copy of `shape` with topology of its own and the same geometry, names and surface attributes. The copy is the shape
   * moved by nothing with copying asked for (OCCT's transform with `copy`), which rebuilds every vertex, edge and face and drops
   * any triangulation; the coordinates are unchanged to the bit.
   */
  public static function independent(shape:Shape):Shape return shape.translate(materia.cad.modeling.Vector(0, 0,
    0).native());

  public static function register(table:MemoTable):Void {
    final memos = shared();
    memos.lock.acquire();
    defer memos.lock.release();
    memos.tables.push(table);
  }

  /** The memos so far, as a copy: each has a lock of its own, which is not taken under this one. */
  static function registered():Array<MemoTable> {
    final memos = shared();
    memos.lock.acquire();
    defer memos.lock.release();
    return memos.tables.copy();
  }

  public static function all():Array<MemoStats> {
    final result = [for (table in registered()) table.stats()];
    result.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    return result;
  }

  public static function clearAll():Void {
    for (table in registered()) table.clear();
  }

  /** One line per memo: hits, misses, evictions, entries and the time spent computing misses. */
  public static function report():Array<String> return [for (s in all()) s.name + ": " + s.hits + " hits, " + s.misses
    + " misses, " + s.evictions + " evicted, " + s.size + "/" + s.capacity + " kept, "
    + Math.round(s.computeSeconds * 1000)
    + " ms computing"];
}

/** The memos built so far and the lock that guards the list. */
private class MemoRegistry {
  public final lock = std.thread.Mutex();
  public final tables:Array<MemoTable> = [];

  public function new() {}
}
