package materia.process.screwdriving.simulation;

import materia.process.screwdriving.ScrewdrivingMotion;
import materia.spatial.Transform3;

/** Optional timing and routing overrides for `JointScrewdrivingMotion`. */
typedef JointScrewdrivingMotionOptions = {
  ?contactScale:Float,
  ?accelerations:Array<Float>,
  ?route:(Array<Float>, Array<Float>, Bool) -> Array<Array<Float>>
};

/**
 * Planning playback of certified straight joint-space edges. An optional
 * route provider supplies a detour; every edge is qualified before any motion.
 * IK supplies the endpoint; the qualifier certifies the exact interpolation, including
 * its payload. Contact requests remain explicit to that qualifier: a joint
 * curve does not imply a straight TCP approach or contact-physics qualification.
 */
class JointScrewdrivingMotion implements ScrewdrivingMotion {
  final speeds:Array<Float>;
  final contactScale:Float;
  final accelerations:Null<Array<Float>>;
  final route:Null<(Array<Float>, Array<Float>, Bool) -> Array<Array<Float>>>;
  var pending:Array<Array<Float>> = [];
  var contact = false;
  var origin:Null<Array<Float>>;
  var goal:Null<Array<Float>>;
  var expected:Array<Float>;
  var duration = 0.0;
  var elapsed = 0.0;
  var fault:Null<String>;

  public function new(final read:() -> Array<Float>,
      final write:(Array<Float>, Float) -> Void,
      final solve:(Transform3) -> Array<Float>,
      final qualify:(Array<Float>, Array<Float>, Bool) -> Void,
      speeds:Array<Float>,
      ?options:JointScrewdrivingMotionOptions) {
    final contactScaleValue = options?.contactScale ?? 0.1;
    final accelerationsValue = options?.accelerations;
    final routeValue = options?.route;
    if (read == null || write == null || solve == null || qualify == null || speeds == null || speeds.length == 0
      || !Math.isFinite(contactScaleValue) || contactScaleValue <= 0 || contactScaleValue > 1) {
      throw "Joint planning motion needs a state owner, IK, edge certifier and bounded speeds";
    }
    for (speed in speeds) {
      if (!Math.isFinite(speed) || speed <= 0)
        throw "Joint playback speeds must be positive and finite";
    }
    if (accelerationsValue != null) {
      if (accelerationsValue.length != speeds.length) throw "Joint acceleration count must match the arm";
      for (value in accelerationsValue) {
        if (!Math.isFinite(value) || value <= 0)
          throw "Joint accelerations must be positive and finite";
      }
    }
    contactScale = contactScaleValue;
    route = routeValue;
    this.speeds = speeds.copy();
    accelerations = accelerationsValue?.copy();
    expected = coordinates(read());
  }

  public function move(target:Transform3, contact:Bool):Void {
    final existingFault = fault;
    if (existingFault != null) throw existingFault;
    final start = coordinates(read());
    final end = coordinates(solve(target));
    final router = route;
    final proposed = router == null ? [start, end] : router(start.copy(), end.copy(), contact);
    if (proposed == null || proposed.length < 2) throw "Joint route needs both endpoints";
    final path = [for (point in proposed) coordinates(point)];
    for (i in 0...speeds.length) {
      if (path[0][i] != start[i] || path[path.length - 1][i] != end[i])
        throw "Joint route changed its requested endpoints";
    }
    // Qualify every edge before playing any prefix. Defensive copies prevent
    // callbacks or a route owner from rewriting the accepted interpolation.
    for (i in 1...path.length) qualify(path[i - 1].copy(), path[i].copy(), contact);
    final actual = coordinates(read());
    for (i in 0...actual.length) {
      if (actual[i] != start[i]) throw "Joint state changed during route qualification";
    }
    this.contact = contact;
    pending = path.slice(2);
    beginEdge(start, path[1]);
  }

  function beginEdge(start:Array<Float>, end:Array<Float>):Void {
    duration = 0;
    final accels = accelerations;
    for (i in 0...speeds.length) {
      final distance = Math.abs(end[i] - start[i]);
      final rate = speeds[i] * (contact ? contactScale : 1);
      if (accels == null) {
        duration = Math.max(duration, distance / rate);
      }
      else {
        // Quintic time law: peak s'=15/8 and peak |s''|=10/sqrt(3).
        duration = Math.max(duration,
          Math.max(1.875 * distance / rate, Math.sqrt((10 / Math.sqrt(3)) * distance / accels[i])));
      }
    }
    origin = start;
    goal = end;
    expected = start.copy();
    elapsed = 0;
  }

  public function update(dt:Float):Void advance(dt, false);

  function advance(dt:Float, finish:Bool):Void {
    if (!Math.isFinite(dt) || dt <= 0) throw "Joint playback needs positive finite elapsed time";
    final end = goal;
    final start = origin;
    if (end == null || start == null || fault != null) return;
    try {
      var actual = coordinates(read());
      for (i in 0...actual.length) {
        if (Math.abs(actual[i] - expected[i]) > 1e-9)
          throw "Joint playback state changed outside its certified edge";
      }
      elapsed = finish ? duration : Math.min(duration, elapsed + dt);
      final fraction = duration == 0 ? 1.0 : elapsed / duration;
      final progress = accelerations == null ? fraction : fraction * fraction * fraction * (10
        + fraction * (-15 + 6 * fraction));
      final sample = fraction == 1
        ? end.copy() : [for (i in 0...speeds.length) start[i] + (end[i] - start[i]) * progress];
      write(sample.copy(), dt);
      actual = coordinates(read());
      for (i in 0...actual.length) {
        if (Math.abs(actual[i] - sample[i]) > 1e-9)
          throw "Joint pose owner did not commit the certified sample";
      }
      expected = sample;
      if (fraction == 1) completeEdge(sample);
    } catch (error:Exception) {
      fault = '$error';
      goal = null;
      origin = null;
      pending = [];
    }
  }

  /**
   * Offline planning: consume the remaining duration of one already certified
   * edge analytically. The same state/commit guards apply; this does not qualify
   * a new curve or advance a physical controller. Intermediate samples add no
   * collision proof after the complete edge has already been certified.
   */
  public function finishEdge():Void {
    if (goal == null || fault != null) return;
    if (duration > elapsed) {
      advance(duration - elapsed, true);
      return;
    }
    // Coincident endpoints require no movement and invent no dwell time.
    try {
      final actual = coordinates(read());
      for (i in 0...actual.length) {
        if (Math.abs(actual[i] - expected[i]) > 1e-9)
          throw "Joint playback state changed outside its certified edge";
      }
      qualify(actual.copy(), actual.copy(), contact);
      final checked = coordinates(read());
      for (i in 0...checked.length) {
        if (Math.abs(checked[i] - expected[i]) > 1e-9)
          throw "Joint state changed during zero-length edge qualification";
      }
      completeEdge(expected.copy());
    } catch (error:Exception) {
      fault = '$error';
      goal = null;
      origin = null;
      pending = [];
    }
  }

  function completeEdge(sample:Array<Float>):Void {
    goal = null;
    origin = null;
    final next = pending.shift();
    if (next != null) beginEdge(sample, next);
  }

  public function completed():Bool return goal == null && fault == null;

  public function failure():Null<String> return fault;

  public function synchronize():Void {
    final existingFault = fault;
    if (existingFault != null) throw existingFault;
    stop();
  }

  public function stop():Void {
    goal = null;
    origin = null;
    pending = [];
  }

  public function stopped():Bool return completed();

  public function resetAfterSafety():Void {
    final actual = coordinates(read());
    stop();
    expected = actual;
    fault = null;
  }

  public function abort():Void {
    stop();
    if (fault == null) fault = "Joint planning motion aborted";
  }

  function coordinates(q:Array<Float>):Array<Float> {
    if (q == null || q.length != speeds.length) throw "Joint motion coordinate count differs from the qualified arm";
    for (v in q) {
      if (!Math.isFinite(v)) throw "Joint motion coordinates must be finite";
    }
    return q.copy();
  }
}
