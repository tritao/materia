package materia.motion.path;

import materia.motion.event.PathEvent;
import materia.motion.program.MotionPath;
import materia.spatial.Transform3;

/** Ordered path in one explicit frame, measured in metres of path progress. */
class PosePath implements MotionPath {
  public final primitives:Array<PosePrimitive>;
  public final events:Array<PathEvent>;
  /** Original geometry for paths that replace corners with tolerance blends. */
  public private(set) var authoredGeometry:Null<GeometricPath> = null;
  public private(set) var blendTolerance:Float = 0.0;
  /** Proven deviation of the rounded geometry itself; null when the author supplies no bound. */
  public private(set) var geometryDeviationBound:Null<Float> = null;
  /** A joint driven by distance along the path (an extruder), if any. */
  public private(set) var drive:Null<DistanceDrive> = null;
  /** Primitive boundaries that must be reached at rest, even with matching tangents. */
  var restBoundaries:Array<Int> = [];
  final totalLength:Float;
  /** Where each primitive ends along the path, summed in order. */
  final ends:Array<Float> = [];

  public function new(public final frameId:String, primitives:Array<PosePrimitive>, ?events:Array<PathEvent>) {
    if (frameId == null || frameId.trim() == "") throw "Pose path needs a frame";
    if (primitives == null || primitives.length == 0) throw "Pose path needs primitives";
    this.primitives = primitives.copy();
    var sum = 0.0;
    for (i in 0...this.primitives.length) {
      final primitive = this.primitives[i];
      if (primitive == null) throw "Pose path contains a null primitive";
      if (i > 0 && PoseMath.distance(this.primitives[i - 1].endWaypoint().pose,
        primitive.startWaypoint().pose) > 1e-8) {
        throw "Pose path has disconnected primitives";
      }
      if (i > 0) {
        final before = this.primitives[i - 1];
        final wireBefore = (before is RuledPathPrimitive);
        if (wireBefore != (primitive is RuledPathPrimitive))
          throw "Pose path cannot mix tool-point and ruled-station coordinates";
        if (before is RuledPathPrimitive && primitive is RuledPathPrimitive) {
          final end = before.stationCoordinatesAt(before.length());
          final start = primitive.stationCoordinatesAt(0);
          if (end == null || start == null || end.length != 6 || start.length != 6)
            throw "Pose path needs both wire station points";
          for (axis in 0...6) {
            if (!Math.isFinite(end[axis]) || !Math.isFinite(start[axis])
              || Math.abs(end[axis] - start[axis]) > 1e-8) {
              throw "Pose path has disconnected wire station points";
            }
          }
        }
      }
      sum += primitive.length();
      ends.push(sum);
    }
    totalLength = sum;
    this.events = events?.copy() ?? [];
    var previous = 0.0;
    for (event in this.events) {
      if (event == null || event.distance < previous
        || event.distance > sum) {
        throw "Pose path events must be sorted and within the path";
      }
      previous = event.distance;
    }
  }

  public function length():Float return totalLength;

  public function withRestBoundaries(indices:Array<Int>):PosePath {
    if (indices == null) throw "Rest boundaries are required";
    var previous = 0;
    for (index in indices) {
      if (index <= previous
        || index >= primitives.length) {
        throw "Rest boundaries must be sorted unique interior primitive indices";
      }
      previous = index;
    }
    restBoundaries = indices.copy();
    return this;
  }

  public function requiresRestBefore(index:Int):Bool {
    var low = 0;
    var high = restBoundaries.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (restBoundaries[middle] < index) low = middle + 1;
      else high = middle;
    }
    return low < restBoundaries.length && restBoundaries[low] == index;
  }

  public function withAuthoredGeometry(geometry:GeometricPath, tolerance:Float, ?deviationBound:Float):PosePath {
    if (geometry == null
      || !Math.isFinite(tolerance) || tolerance <= 0.0) {
      throw "Authored geometry needs a positive blend tolerance";
    }
    authoredGeometry = geometry;
    blendTolerance = tolerance;
    if (deviationBound != null && (!Math.isFinite(deviationBound)
      || deviationBound < 0 || deviationBound > tolerance)) {
      throw "Authored geometry deviation must fit its tolerance";
    }
    geometryDeviationBound = deviationBound;
    return this;
  }
  public function withDrive(value:DistanceDrive):PosePath {
    if (value == null || Math.abs(value.pathLength - totalLength) > 1e-9 * Math.max(1.0,
      totalLength)) {
      throw "A path drive must span its path";
    }
    drive = value;
    return this;
  }

  /** The primitives from `first` up to (not including) `last` as a path of their own, with the geometry and drive that belong to them. */
  public function sub(first:Int, last:Int):PosePath {
    if (first < 0 || last > primitives.length || first >= last) throw "Path slice is out of range";
    final result = PosePath(frameId, primitives.slice(first, last));
    result.withRestBoundaries([for (index in restBoundaries) if (index > first && index < last) index - first]);
    if (authoredGeometry != null) result.withAuthoredGeometry(authoredGeometry, blendTolerance, geometryDeviationBound);
    final currentDrive = drive;
    if (currentDrive != null) {
      final from = startOf(first);
      final to = ends[last - 1];
      final driven = currentDrive.slice(from, to);
      // The slice spans the pieces' lengths as summed from zero; keep the path's own.
      if (driven
        != null) {
        result.drive = Math.abs(driven.pathLength - result.length()) <= 1e-9
          ? driven : DistanceDrive(driven.joint,
          driven.intervals,
          result.length(),
          driven.ramp);
      }
    }
    return result;
  }

  public function poseAt(distance:Float):Transform3 return waypointAt(distance).pose;

  /** The first primitive that ends at or after `distance` (the last one past the end), by bisection. */
  public function indexAt(distance:Float):Int {
    var low = 0;
    var high = primitives.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (distance <= ends[middle]) high = middle;
      else low = middle + 1;
    }
    return low;
  }

  /** The first primitive that ends after `distance` (the last one past the end). */
  public function indexAfter(distance:Float):Int {
    var low = 0;
    var high = primitives.length - 1;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (distance < ends[middle]) high = middle;
      else low = middle + 1;
    }
    return low;
  }

  /** Where primitive `index` starts along the path. */
  public function startOf(index:Int):Float return index == 0 ? 0.0 : ends[index - 1];

  public function orientationPolicyAt(distance:Float):OrientationPolicy {
    if (!Math.isFinite(distance)
      || distance < -1e-12 || distance > totalLength + 1e-12) {
      throw "Pose-path distance outside path";
    }
    distance = Math.min(totalLength, Math.max(0.0, distance));
    return primitives[indexAt(distance)].orientationPolicy();
  }

  public function waypointAt(distance:Float):PoseWaypoint {
    if (!Math.isFinite(distance)
      || distance < -1e-12 || distance > totalLength + 1e-12) {
      throw "Pose-path distance outside path";
    }
    distance = Math.min(totalLength, Math.max(0.0, distance));
    final index = indexAt(distance);
    final primitive = primitives[index];
    return primitive.waypointAt(Math.min(primitive.length(), Math.max(0.0, distance - startOf(index))));
  }
}
