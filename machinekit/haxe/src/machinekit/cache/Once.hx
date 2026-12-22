package machinekit.cache;

import std.thread.Mutex;

/**
 * A value built on first use, exactly once, for any number of threads: the lazily built recipes, catalogues and axes that
 * classes keep in statics. The first caller builds it under the lock (later callers wait for it); after that it is read
 * without locking. A build that throws keeps nothing, and the next caller tries again. The value is shared by every caller,
 * so it must not be changed after it is built: finish it inside `make`.
 *
 * Declare it `static final cache = new Once<T>();` and read it with `cache.get(() -> build())`.
 */
class Once<T> {
  final lock:Mutex;
  var slot:Null<{value:T}>;

  public function new() {
    lock = new Mutex();
    slot = null;
  }

  public function get(make:() -> T):T {
    var existing = slot;
    if (existing != null) return existing.value;
    lock.acquire();
    try {
      var current = slot;
      if (current == null) {
        current = {value: make()};
        slot = current;
      }
      lock.release();
      return current.value;
    } catch (error:Exception) {
      lock.release();
      throw error;
    }
  }
}
