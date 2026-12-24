package motionkit.robot;

import std.Int64;
import std.thread.Mutex;

/**
 * Hands out the tags that name submitted plans, each to one caller. Streams and drivers of every robot in the process draw
 * from one counter per kind of plan, on whichever thread they run, so a tag never names two plans.
 */
class PlanTagCounter {
  final lock = new Mutex();
  var next:Int64;

  /** The first tag handed out is `first`. */
  public function new(first:Int64) next = first;

  /** A tag nobody else has. */
  public function take():Int64 {
    lock.acquire();
    defer lock.release();
    var tag = next;
    next = Int64.add(next, Int64.ofInt(1));
    return tag;
  }

  /** Returns a tag that named nothing in the end. It is handed out again unless a later one was taken meanwhile; then it is skipped. */
  public function giveBack(tag:Int64):Void {
    lock.acquire();
    defer lock.release();
    if (Int64.compare(Int64.add(tag, Int64.ofInt(1)), next) == 0) next = tag;
  }
}
