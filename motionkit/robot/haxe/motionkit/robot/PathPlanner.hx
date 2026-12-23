package motionkit.robot;

import TrajectoryCore;
import motionkit.Feed;
import motionkit.MotionOptions;
import motionkit.axis.MotionAxis;
import motionkit.path.ArcSegment;
import motionkit.path.CornerBlender;
import motionkit.path.GeometricPath;
import motionkit.path.LineSegment;
import motionkit.path.PathPoint;
import motionkit.path.PathPrimitive;
import motionkit.path.PathPrimitiveKind;
import motionkit.planner.JointPathSamples;
import motionkit.planner.PathPlanningOptions;
import motionkit.planner.PathTimingLimits;
import motionkit.planner.ToppraPathTiming;
import motionkit.trajectory.Trajectory;
import motionkit.trajectory.ValidationLimits;
import std.Int64;

typedef PathPlanRequest = {
  var path:GeometricPath;
  var pathOptions:Null<PathPlanningOptions>;
  var motionOptions:Null<MotionOptions>;
}

typedef LinearPathPlanRequest = {
  var target:PathPoint;
  var feed:Feed;
  var options:Null<MotionOptions>;
}

/** Cartesian planner with immutable machine configuration and no request state. */
class PathPlanner {
  final axes:Array<MotionAxis>;
  final fixedTimestepSeconds:Float;
  final modelRevision:Int64;
  final calibrationRevision:Int64;
  final startPositionTolerances:Map<String, Float> = new Map();

  public function new(axes:Array<MotionAxis>,
      fixedTimestepSeconds:Float,
      modelRevision:Int64,
      calibrationRevision:Int64,
      ?startPositionTolerances:Map<String, Float>) {
    this.axes = axes.copy();
    this.fixedTimestepSeconds = fixedTimestepSeconds;
    this.modelRevision = modelRevision;
    this.calibrationRevision = calibrationRevision;
    if (startPositionTolerances != null) for (id => tolerance in startPositionTolerances) {
      if (axis(id) == null || !Math.isFinite(tolerance)
        || tolerance < 0) throw "Path-start tolerances need known axes and finite nonnegative distances";
      this.startPositionTolerances.set(id, tolerance);
    }
  }

  function axis(id:String):Null<MotionAxis> {
    for (value in axes) if (value.id == id) return value;
    return null;
  }

  public function planLinear(start:Array<Float>, request:LinearPathPlanRequest):PlanningResult {
    var target = request.target;
    var feed = request.feed;
    var options = request.options;
    if (target == null || feed == null) throw "Linear move needs a target and feed";
    var xAxis = requireAxis("x");
    var yAxis = requireAxis("y");
    var zAxis = requireAxis("z");
    var current = new PathPoint(xAxis.logicalPosition(start),
      yAxis.logicalPosition(start),
      zAxis.logicalPosition(start));
    var chosen = options == null ? new MotionOptions(feed.value, 0.0, 0.0) : options;
    var maxVelocity = chosen.maxVelocity <= 0.0 ? feed.value : Math.min(feed.value, chosen.maxVelocity);
    var resolved = new MotionOptions(maxVelocity, chosen.maxAcceleration, chosen.maxJerk);
    return plan(start,
      {
        path: GeometricPath.lines([current, target]),
        pathOptions: PathPlanningOptions.exactStopMode(),
        motionOptions: resolved
      });
  }

  public function plan(start:Array<Float>, request:PathPlanRequest):PlanningResult {
    var path = request.path;
    var pathOptions = request.pathOptions;
    var motionOptions = request.motionOptions;
    var diagnostics:Array<String> = [];
    if (path == null) throw "Cartesian path is required";
    var options = pathOptions == null ? PathPlanningOptions.exactStopMode() : pathOptions;
    var planningPath = path;
    if (!options.exactStop && options.blendTolerance > 0.0) {
      // Rounded corners are worth keeping where the axes can take them at a good share of the path speed.
      var cornerSpeed = Math.min(requireAxis("x").maxVelocity, requireAxis("y").maxVelocity);
      var cornerAcceleration = Math.min(requireAxis("x").maxAcceleration, requireAxis("y").maxAcceleration);
      if (motionOptions != null && motionOptions.maxVelocity > 0.0) cornerSpeed = Math.min(cornerSpeed,
        motionOptions.maxVelocity);
      if (motionOptions != null
        && motionOptions.maxAcceleration > 0.0) cornerAcceleration = Math.min(cornerAcceleration,
        motionOptions.maxAcceleration);
      var blended = CornerBlender.blend(path,
        options.blendTolerance * CornerBlender.GEOMETRY_SHARE,
        options.maxBlendTurnAngleRadians,
        CornerBlender.minimumRadius(cornerSpeed, cornerAcceleration));
      planningPath = blended.path;
      diagnostics = blended.diagnostics;
    }
    var xAxis = requireAxis("x");
    var yAxis = requireAxis("y");
    var zAxis = requireAxis("z");
    var first = path.primitives[0].pointAt(0.0);
    checkStartCoordinate(xAxis, "x", start, first.x);
    checkStartCoordinate(yAxis, "y", start, first.y);
    checkStartCoordinate(zAxis, "z", start, first.z);

    var jointCount = start.length;
    var directAxes = [xAxis, yAxis, zAxis];
    validatePathLimits(planningPath, directAxes);
    var maxVelocity:Array<Float> = [];
    var maxAcceleration:Array<Float> = [];
    var jointUnits:Array<Float> = [];
    maxVelocity.resize(jointCount);
    maxAcceleration.resize(jointCount);
    jointUnits.resize(jointCount);
    for (joint in 0...jointCount) {
      maxVelocity[joint] = 1e8;
      maxAcceleration[joint] = 1e8;
      jointUnits[joint] = 1.0;
    }
    var requested = motionOptions == null ? new MotionOptions() : motionOptions;
    var unit:Array<Float> = [];
    unit.resize(jointCount);
    for (direct in directAxes) {
      for (joint in 0...jointCount) unit[joint] = 0.0;
      direct.writeLogicalDelta(unit, 1.0);
      for (joint in direct.jointIndices) {
        var scale = Math.abs(unit[joint]);
        jointUnits[joint] = scale;
        maxVelocity[joint] = direct.maxVelocity * scale;
        maxAcceleration[joint] = direct.maxAcceleration * scale;
        if (requested.maxAcceleration > 0.0) maxAcceleration[joint] = Math.min(maxAcceleration[joint],
          requested.maxAcceleration * scale);
      }
    }
    var segments:Array<{timeFromStartNs:Int64, durationNs:Int64, coefficients:Array<Array<Float>>}> = [];
    // Numerical primitive boundaries are not physical speed constraints.
    // Time each continuous section as a whole; non-C2 joins require rest.
    var sections:Array<Array<PathPrimitive>> = [];
    for (primitive in planningPath.primitives) {
      if (primitive.length() <= 1e-12) continue;
      var current:Null<Array<PathPrimitive>> = sections.length == 0 ? null : sections[sections.length - 1];
      if (current == null || options.exactStop || !GeometricPath.joinsC2(current[current.length - 1], primitive)) {
        current = [];
        sections.push(current);
      }
      current.push(primitive);
    }
    var offset = Int64.ofInt(0);
    var previousEnd:Null<PathPoint> = null;
    var worstTaskDeviation = 0.0;
    var worstTaskTime = 0.0;
    var q:Array<Float> = [];
    var qPrime:Array<Float> = [];
    var qDoublePrime:Array<Float> = [];
    var scratchActual:Array<Float> = [];
    var scratchValues:Array<Float> = [];
    q.resize(jointCount);
    qPrime.resize(jointCount);
    qDoublePrime.resize(jointCount);
    scratchActual.resize(jointCount);
    scratchValues.resize(jointCount);
    var invJointUnits:Array<Float> = [];
    invJointUnits.resize(jointCount);
    for (joint in 0...jointCount) invJointUnits[joint] = 1.0 / jointUnits[joint];
    var limitVelocity:Array<Float> = [];
    var limitAcceleration:Array<Float> = [];
    limitVelocity.resize(jointCount);
    limitAcceleration.resize(jointCount);
    for (joint in 0...jointCount) {
      limitVelocity[joint] = maxVelocity[joint] * invJointUnits[joint] * 0.999;
      limitAcceleration[joint] = maxAcceleration[joint] * invJointUnits[joint] * 0.999;
    }
    for (section in sections) {
      var distances:Array<Float> = [];
      var positions:Array<Array<Float>> = [];
      var firstDerivatives:Array<Array<Float>> = [];
      var second:Array<Array<Float>> = [];
      var sectionDistance = 0.0;
      for (primitive in section) {
        var length = primitive.length();
        var primitiveStart = primitive.pointAt(0.0);
        if (previousEnd != null
          && previousEnd.distanceTo(primitiveStart) > 1e-8) throw "Path primitives must form a connected path";
        previousEnd = primitive.pointAt(length);
        var kind = primitive.kind();
        var count = 1;
        if (kind == PathPrimitiveKind.Arc) {
          var arc = cast(primitive, ArcSegment);
          count = Math.ceil(Math.abs(arc.sweepAngle) * 16.0);
        } else if (kind == PathPrimitiveKind.Circular) {
          var circular = cast(primitive, motionkit.path.CircularSegment);
          count = Math.ceil(Math.abs(circular.sweepAngle) * 16.0);
        } else if (kind == PathPrimitiveKind.Blend) {
          count = 32;
        }
        var circularPrimitive = kind == PathPrimitiveKind.Circular ? cast(primitive,
          motionkit.path.CircularSegment) : null;
        for (index in (distances.length == 0 ? 0 : 1)...(count + 1)) {
          var distance = index == count ? length : length * index / count;
          var point = primitive.pointAt(distance);
          var tangent = primitive.tangentAt(distance);
          var curvature = primitive.curvatureAt(distance);
          var s0:Float;
          var s1:Float;
          var s2:Float;
          if (circularPrimitive != null) {
            var secondDerivative = circularPrimitive.secondDerivativeAt(distance);
            s0 = secondDerivative[0];
            s1 = secondDerivative[1];
            s2 = secondDerivative[2];
          } else {
            s0 = -tangent[1] * curvature;
            s1 = tangent[0] * curvature;
            s2 = 0.0;
          }
          for (joint in 0...jointCount) {
            q[joint] = start[joint];
            qPrime[joint] = 0.0;
            qDoublePrime[joint] = 0.0;
          }
          xAxis.writeLogicalPosition(q, point.x);
          xAxis.writeLogicalDelta(qPrime, tangent[0]);
          xAxis.writeLogicalDelta(qDoublePrime, s0);
          yAxis.writeLogicalPosition(q, point.y);
          yAxis.writeLogicalDelta(qPrime, tangent[1]);
          yAxis.writeLogicalDelta(qDoublePrime, s1);
          zAxis.writeLogicalPosition(q, point.z);
          zAxis.writeLogicalDelta(qPrime, tangent[2]);
          zAxis.writeLogicalDelta(qDoublePrime, s2);
          distances.push(sectionDistance + distance);
          // The lowering tolerance is a Cartesian distance. Retiming and
          // Hermite fitting use equivalent carriage units for every shaft too.
          var posRow:Array<Float> = [];
          var firstRow:Array<Float> = [];
          var secondRow:Array<Float> = [];
          posRow.resize(jointCount);
          firstRow.resize(jointCount);
          secondRow.resize(jointCount);
          for (joint in 0...jointCount) {
            var invScale = invJointUnits[joint];
            posRow[joint] = q[joint] * invScale;
            firstRow[joint] = qPrime[joint] * invScale;
            secondRow[joint] = qDoublePrime[joint] * invScale;
          }
          positions.push(posRow);
          firstDerivatives.push(firstRow);
          second.push(secondRow);
        }
        sectionDistance += length;
      }
      var jointPath = new JointPathSamples(distances, positions, firstDerivatives, second);
      var speedCaps:Array<Float> = [];
      if (requested.maxVelocity > 0.0) {
        var capCount = distances.length - 1;
        if (capCount > 0) {
          speedCaps.resize(capCount);
          for (i in 0...capCount) speedCaps[i] = requested.maxVelocity;
        }
      }
      // Leave room for nanosecond stage rounding and Hermite coefficient
      // roundoff before the runtime validates exact polynomial extrema.
      var limits = new PathTimingLimits(limitVelocity, limitAcceleration, speedCaps, 0.0, 0.0);
      var loweringTolerance = options.exactStop ? 1e-6 : Math.min(1e-6, options.blendTolerance * 0.01);
      var timed = new ToppraPathTiming(loweringTolerance).time(jointPath, limits);
      var pieceDuration = timed.trajectory.durationSeconds();
      var sampleCount = Math.ceil(pieceDuration / 0.001);
      for (sampleIndex in 0...(sampleCount + 1)) {
        var localTime = pieceDuration * sampleIndex / sampleCount;
        timed.trajectory.evaluatePositionsInto(localTime, scratchActual);
        for (joint in 0...jointCount) scratchActual[joint] *= jointUnits[joint];
        var tool = new PathPoint(xAxis.logicalPosition(scratchActual),
          yAxis.logicalPosition(scratchActual),
          zAxis.logicalPosition(scratchActual));
        var deviation = distanceToAuthoredPath(tool, path);
        if (deviation > worstTaskDeviation) {
          worstTaskDeviation = deviation;
          worstTaskTime = Int64.toFloat(offset) * 1e-9 + localTime;
        }
      }
      var pieceSegments = timed.trajectory.segments();
      for (segment in pieceSegments) {
        // Fit each independent coordinate once. Followers come from the axis mapping,
        // rather than independent Hermite fits whose large coefficients can drift apart.
        var powerCount = segment.coefficients[0].length;
        var coefficients:Array<Array<Float>> = [];
        for (joint in 0...jointCount) {
          var srcRow = segment.coefficients[joint];
          var dstRow:Array<Float> = [];
          dstRow.resize(powerCount);
          var scale = jointUnits[joint];
          for (power in 0...powerCount) dstRow[power] = srcRow[power] * scale;
          coefficients.push(dstRow);
        }
        for (power in 0...powerCount) {
          for (joint in 0...jointCount) scratchValues[joint] = coefficients[joint][power];
          for (direct in directAxes) {
            var logical = power
              == 0 ? direct.logicalPosition(scratchValues) : scratchValues[direct.jointIndices[0]]
              / direct.jointScale(0);
            if (power == 0) direct.writeLogicalPosition(scratchValues, logical);
            else direct.writeLogicalDelta(scratchValues, logical);
          }
          for (joint in 0...jointCount) coefficients[joint][power] = scratchValues[joint];
        }
        segments.push({
          timeFromStartNs: Int64.add(offset, segment.timeFromStartNs),
          durationNs: segment.durationNs,
          coefficients: coefficients
        });
      }
      var last = pieceSegments[pieceSegments.length - 1];
      offset = Int64.add(offset, Int64.add(last.timeFromStartNs, last.durationNs));
      timed.releaseDistanceMap();
      timed.trajectory.dispose();
    }
    if (segments.length == 0) return {
      trajectory: Trajectory.fromPositionSamples([0.0, fixedTimestepSeconds], [start, start]),
      report: null,
      diagnostics: diagnostics
    };
    var finalPoint = previousEnd;
    if (finalPoint == null) throw "Cartesian path has no endpoint";
    var finalPosition = start.copy();
    xAxis.writeLogicalPosition(finalPosition, finalPoint.x);
    yAxis.writeLogicalPosition(finalPosition, finalPoint.y);
    zAxis.writeLogicalPosition(finalPosition, finalPoint.z);
    segments.push({
      timeFromStartNs: offset,
      durationNs: Int64.ofInt(1),
      coefficients: [for (position in finalPosition)[position]]
    });
    var result = Trajectory.fromSegments(segments);
    var validation = new ValidationLimits(start.length, modelRevision, calibrationRevision);
    validation.continuity(0, 1e-9);
    for (joint in 0...start.length) {
      validation.velocity(joint, maxVelocity[joint] / jointUnits[joint]);
      validation.acceleration(joint, maxAcceleration[joint] / jointUnits[joint]);
    }
    for (direct in [xAxis, yAxis, zAxis]) {
      var lower = start.copy();
      var upper = start.copy();
      direct.writeLogicalPosition(lower, direct.lowerLimit);
      direct.writeLogicalPosition(upper, direct.upperLimit);
      for (joint in direct.jointIndices) validation.position(joint,
        Math.min(lower[joint], upper[joint]) / jointUnits[joint],
        Math.max(lower[joint], upper[joint]) / jointUnits[joint]);
    }
    // Cartesian claims are in metres. Validate every mapped shaft in equivalent
    // carriage units, so a screw ratio does not turn a 1 nm seam claim into radians.
    var normalized = Trajectory.fromSegments([for (segment in segments) {
      timeFromStartNs: segment.timeFromStartNs, durationNs: segment.durationNs,
      coefficients: [for (joint in 0...start.length)[for (value in segment.coefficients[joint]) value
        / jointUnits[joint]]]
    }]);
    var report = normalized.validate(validation);
    normalized.dispose();
    var tolerance = options.exactStop || options.blendTolerance == 0.0 ? 1e-5 : options.blendTolerance;
    report.setTaskSpace(worstTaskDeviation
      <= tolerance ? TrajectoryCoreConstants.MK_CHECK_PASSED : TrajectoryCoreConstants.MK_CHECK_FAILED,
      worstTaskDeviation,
      worstTaskTime,
      tolerance,
      Int64.ofInt(1000000));
    if (report.hasFailure()) {
      for (index in 0...report.checks.length) {
        var check = report.checks[index];
        if (check.status == TrajectoryCoreConstants.MK_CHECK_FAILED)
          throw 'Timed Cartesian path check $index failed: ${check.value} > ${check.limit} at ${check.timeSeconds}';
      }
    }
    result.controlAcceleration = maxAcceleration.copy();
    return {trajectory: result, report: report, diagnostics: diagnostics};
  }

  function distanceToAuthoredPath(point:PathPoint, path:GeometricPath):Float {
    var closest = Math.POSITIVE_INFINITY;
    for (primitive in path.primitives) {
      if (primitive.kind() == PathPrimitiveKind.Line) {
        var line = cast(primitive, LineSegment);
        var length = line.length();
        if (length <= 0.0) {
          closest = Math.min(closest, point.distanceTo(line.start));
          continue;
        }
        var directionX = (line.end.x - line.start.x) / length;
        var directionY = (line.end.y - line.start.y) / length;
        var directionZ = (line.end.z - line.start.z) / length;
        var projection = (point.x - line.start.x)
          * directionX + (point.y - line.start.y) * directionY + (point.z - line.start.z) * directionZ;
        closest = Math.min(closest, point.distanceTo(line.pointAt(Math.max(0.0, Math.min(length, projection)))));
      } else if (primitive.kind() == PathPrimitiveKind.Arc) {
        var arc = cast(primitive, ArcSegment);
        var angle = Math.atan2(point.y - arc.center.y, point.x - arc.center.x);
        var baseShift = Math.round((arc.startAngle - angle) / (2.0 * Math.PI));
        for (shift in -2...3) {
          var candidate = angle + 2.0 * Math.PI * (baseShift + shift);
          var fraction = arc.sweepAngle == 0.0 ? 0.0 : (candidate - arc.startAngle) / arc.sweepAngle;
          var distance = arc.length() * Math.max(0.0, Math.min(1.0, fraction));
          closest = Math.min(closest, point.distanceTo(arc.pointAt(distance)));
        }
      } else if (primitive.kind() == PathPrimitiveKind.Circular) {
        var circular = cast(primitive, motionkit.path.CircularSegment);
        closest = Math.min(closest, circular.distanceTo(point));
      } else {
        for (sample in 0...129) closest = Math.min(closest,
          point.distanceTo(primitive.pointAt(primitive.length() * sample / 128.0)));
      }
    }
    return closest;
  }

  function validatePathLimits(path:GeometricPath, directAxes:Array<MotionAxis>):Void {
    for (primitive in path.primitives) {
      var length = primitive.length();
      for (sampleIndex in 0...65) {
        var point = primitive.pointAt(length * sampleIndex / 64.0);
        checkAxisLimit(directAxes[0], "x", point.x);
        checkAxisLimit(directAxes[1], "y", point.y);
        checkAxisLimit(directAxes[2], "z", point.z);
      }
    }
  }

  static inline function checkAxisLimit(axis:MotionAxis, name:String, value:Float):Void {
    var roundoff = 1e-12 * Math.max(1.0, axis.upperLimit - axis.lowerLimit);
    if (value < axis.lowerLimit - roundoff || value > axis.upperLimit + roundoff)
      throw 'Axis "$name" path point $value is outside its limits';
  }

  function checkStartCoordinate(axis:MotionAxis, name:String, start:Array<Float>, expected:Float):Void {
    var actual = axis.logicalPosition(start);
    var tolerance = startPositionTolerances.get(name);
    if (Math.abs(actual - expected) > (tolerance == null ? 1e-8 : tolerance))
      throw 'Cartesian path starts at $expected but axis $name is at $actual';
  }

  function requireAxis(id:String):MotionAxis {
    var result = axis(id);
    if (result == null) throw 'Motion system needs a "$id" axis';
    return result;
  }
}
