package app.core.project;

import std.collections.ReadonlyArray;

/**
 * One IK drag of a joint-driven assembly occurrence, created by the assembly
 * session host for the viewport (see `AssemblySessionHost.beginDrag`). Points are
 * world coordinates in metres. Updates preview the pose without recording
 * history; `commit` records one undoable edit and `cancel` restores the
 * starting pose.
 */
interface SceneAssemblyDrag {
  /** Moves the grabbed point's target and previews the pose that follows it. */
  function update(x:Float, y:Float, z:Float):Void;
  /** Where the grabbed point is in the current preview. */
  function grabbedPoint():Array<Float>;
  /** The current target. */
  function target():ReadonlyArray<Float>;
  /** True while the grabbed point is on its target. */
  function following():Bool;
  /** Why the pose stopped short (or "Following"), for the user. */
  function message():String;
  /** Lets joints with detents (a rotary switch) rest between them while dragging; by default they click to a position. */
  function setFreeDetents(free:Bool):Void;
  /** Records the previewed pose as one undoable edit; false when nothing changed. */
  function commit():Bool;
  function cancel():Void;
}

/** Keeps the latest pointer target until a host frame; release always applies the final target. */
class FrameAssemblyDrag implements SceneAssemblyDrag {
  final drag:SceneAssemblyDrag;
  var pending:Null<Array<Float>>;
  var freeDetents:Bool = false;
  var finished:Bool = false;

  public function new(drag:SceneAssemblyDrag) this.drag = drag;

  public function update(x:Float, y:Float, z:Float):Void {
    if (!finished && Math.isFinite(x) && Math.isFinite(y) && Math.isFinite(z)) pending = [x, y, z];
  }

  public function flush():Bool {
    final target = pending;
    if (finished || target == null) return false;
    pending = null;
    drag.setFreeDetents(freeDetents);
    drag.update(target[0], target[1], target[2]);
    return true;
  }

  public function setFreeDetents(free:Bool):Void freeDetents = free;
  public function grabbedPoint():Array<Float> return drag.grabbedPoint();
  public function target():ReadonlyArray<Float> return pending ?? drag.target();
  public function following():Bool return drag.following();
  public function message():String return drag.message();

  public function commit():Bool {
    if (finished) return false;
    flush();
    finished = true;
    return drag.commit();
  }

  public function cancel():Void {
    if (finished) return;
    pending = null;
    finished = true;
    drag.cancel();
  }
}
