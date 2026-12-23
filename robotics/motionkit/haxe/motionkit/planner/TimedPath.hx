package motionkit.planner;

import motionkit.path.PathTimeLaw;
import motionkit.trajectory.Trajectory;
import std.collections.ReadonlyArray;

/** Lowered trajectory plus its exact path-distance timing contract. */
class TimedPath {
  public final trajectory:Trajectory;
  /** Which limit bound each stage of the time law; read lazily, and only while the time law is still held. */
  public var bindingConstraints(get, never):Array<BindingConstraint>;
  var bindings:Null<Array<BindingConstraint>>;
  final bindingSupplier:Null<Void->Array<BindingConstraint>>;
  final distanceToTimeMap:Float->Float;
  final releaseMap:Null<Void->Void>;
  final timesToDistancesMap:Null<Array<Float>->Array<Float>>;
  var mapReleased:Bool = false;
  var nativeLaw:Null<PathTimeLaw> = null;
  final timingSupplier:Null<Void->PathTimingSnapshot>;
  @:allow(motionkit.planner.TimedPathSeries) var selectedJoints:Null<ReadonlyArray<Int>> = null;

  /**
   * `timesToDistancesMap`, when the timing backend can invert its time law directly, maps many times to
   * path distances in one step; callers otherwise search with `distanceToTime`.
   */
  public function new(trajectory:Trajectory,
      distanceToTimeMap:Float->Float,
      bindingConstraints:Array<BindingConstraint>,
      ?releaseMap:Void->Void,
      ?timesToDistancesMap:Array<Float>->Array<Float>,
      ?lazyBindings:Void->Array<BindingConstraint>,
      ?timingSupplier:Void->PathTimingSnapshot) {
    this.timesToDistancesMap = timesToDistancesMap;
    this.timingSupplier = timingSupplier;
    if (trajectory == null || distanceToTimeMap == null
      || bindingConstraints == null) throw "Timed path needs a trajectory, distance map, and constraint report";
    this.trajectory = trajectory;
    this.distanceToTimeMap = distanceToTimeMap;
    bindings = lazyBindings == null ? bindingConstraints.copy() : null;
    bindingSupplier = lazyBindings;
    this.releaseMap = releaseMap;
  }

  /** Transfer a law and its lowered candidate into one shared lifetime. */
  public static function ownLaw(law:PathTimeLaw, trajectory:Trajectory):TimedPath {
    try {
      var result = new TimedPath(trajectory,
        distance -> law.distanceToTime(distance),
        [],
        () -> law.dispose(),
        seconds -> law.timesToDistances(seconds),
        () -> law.bindingConstraints());
      result.nativeLaw = law;
      return result;
    } catch (error:Exception) {
      trajectory.dispose();
      law.dispose();
      throw error;
    }
  }

  /** Independent native-law ownership for execution timing context. */
  public function retainLaw():PathTimeLaw {
    if (mapReleased || nativeLaw == null) throw "Timed path has no live native law to retain";
    return nativeLaw.retain();
  }

  /** Independent window-law ownership for both whole and streaming consumers. */
  public function retainTimingSnapshot():Null<PathTimingSnapshot> {
    if (mapReleased) throw "Timed path distance map has been released";
    if (timingSupplier != null) return timingSupplier();
    if (nativeLaw == null) return null;
    var retained = nativeLaw.retain();
    try return PathTimingSnapshot.single(retained, trajectory.durationNanoseconds());
    catch (error:Exception) {
      retained.dispose();
      throw error;
    }
  }

  public function outputJoints():Null<ReadonlyArray<Int>> return selectedJoints;

  /** Consume this result, transferring its distance-law ownership to a selected-joint copy.
   * Failure leaves the original result live. The selected copy preserves lazy binding diagnostics.
   */
  public function takeSelectedJoints(indices:Array<Int>):TimedPath {
    if (mapReleased) throw "Timed path distance map has been released";
    var selected = trajectory.selectJoints(indices);
    try {
      var result = new TimedPath(selected,
        distanceToTimeMap,
        bindings == null ? [] : bindings,
        releaseMap,
        timesToDistancesMap,
        bindings == null ? bindingSupplier : null,
        timingSupplier);
      result.nativeLaw = nativeLaw;
      result.selectedJoints = selectedJoints == null ? indices.copy() : [for (index in indices) selectedJoints[index]];
      mapReleased = true;
      trajectory.dispose();
      return result;
    } catch (error:Exception) {
      selected.dispose();
      throw error;
    }
  }

  function get_bindingConstraints():Array<BindingConstraint> {
    if (bindings == null) {
      if (mapReleased) throw "Timed path bindings must be read before its distance map is released";
      var supplier = bindingSupplier;
      if (supplier == null) throw "Timed path has no binding constraints";
      bindings = supplier();
    }
    return bindings;
  }

  public function distanceToTime(distance:Float):Float {
    if (mapReleased) throw "Timed path distance map has been released";
    return distanceToTimeMap(distance);
  }

  public function hasDirectInverse():Bool return timesToDistancesMap != null;

  /** Path distance reached at each time; only valid when `hasDirectInverse()`. */
  public function timesToDistances(seconds:Array<Float>):Array<Float> {
    if (mapReleased) throw "Timed path distance map has been released";
    if (timesToDistancesMap == null) throw "Timed path has no direct time-to-distance map";
    return timesToDistancesMap(seconds);
  }

  /** Releases the native time law after all path events have been lowered. */
  public function releaseDistanceMap():Void {
    if (mapReleased) return;
    mapReleased = true;
    if (releaseMap != null) releaseMap();
  }
}
