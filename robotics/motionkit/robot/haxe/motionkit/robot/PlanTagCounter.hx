package motionkit.robot;

import std.Int64;
import std.thread.Guarded;

private class PlanTagState {
  public var next:Int64;

  public function new(first:Int64) next = first;
}

/**
 * Hands out the tags that name submitted plans, each to one caller. Streams and drivers of every robot in the process draw
 * from one counter per kind of plan, on whichever thread they run, so a tag never names two plans.
 */
class PlanTagCounter {
  final state:Guarded<PlanTagState>;

  /** The first tag handed out is `first`. */
  public function new(first:Int64) state = new Guarded(new PlanTagState(first));

  /** A tag nobody else has. */
  public function take():Int64 {
    return state.with(s -> {
      var tag = s.next;
      s.next = Int64.add(s.next, Int64.ofInt(1));
      tag;
    });
  }

  /** Returns a tag that named nothing in the end. It is handed out again unless a later one was taken meanwhile; then it is skipped. */
  public function giveBack(tag:Int64):Void {
    state.withVoid(s -> {
      if (Int64.compare(Int64.add(tag, Int64.ofInt(1)), s.next) == 0) s.next = tag;
    });
  }
}
