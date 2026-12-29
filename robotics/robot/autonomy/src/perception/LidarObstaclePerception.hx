package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.robot.runtime.RobotRuntimeSensorBlueprint;
import materia.spatial.Pose2;

/** Optional angular scan window and line-simplification tolerance for LidarObstaclePerception. */
typedef LidarScanGeometry = {
  ?startAngleRadians:Float,
  ?fieldOfViewRadians:Float,
  ?segmentToleranceMeters:Float
}

/** Groups adjacent planar LiDAR returns into circular obstacle observations. */
class LidarObstaclePerception implements Perception {
  public final startAngleRadians:Float;
  public final fieldOfViewRadians:Float;
  /** How far (m) hits may stray from a straight run before it is split into two obstacles. */
  public final segmentToleranceMeters:Float;

  /** Builds a scan processor from the LiDAR settings compiled from a robot model. */
  public static function fromSensor(sensor:RobotRuntimeSensorBlueprint,
      obstacleRadiusMeters:Float,
      minRangeMeters:Float = 0.05,
      minConfidence:Float = 0.5,
      maxClusterGapMeters:Float = 0.1):LidarObstaclePerception {
    if (sensor == null || sensor.kind != "lidar") throw "LiDAR perception requires a compiled LiDAR sensor";
    return LidarObstaclePerception(sensor.maxRange,
      obstacleRadiusMeters,
      minRangeMeters,
      minConfidence,
      maxClusterGapMeters,
      {
        startAngleRadians: sensor.startAngleRadians,
        fieldOfViewRadians: sensor.fieldOfViewRadians
      });
  }

  /** Builds perception from a sensor selected by its stable authored ID. */
  public static function fromBlueprint(blueprint:RobotRuntimeBlueprint,
      sensorId:String,
      obstacleRadiusMeters:Float,
      minRangeMeters:Float = 0.05,
      minConfidence:Float = 0.5,
      maxClusterGapMeters:Float = 0.1):LidarObstaclePerception {
    if (blueprint == null) throw "LiDAR perception requires a compiled robot blueprint";
    final sensor = blueprint.sensorById(sensorId);
    if (sensor == null) throw 'Compiled robot has no sensor with ID "$sensorId"';
    return fromSensor(sensor, obstacleRadiusMeters, minRangeMeters, minConfidence, maxClusterGapMeters);
  }

  public function new(public final maxRangeMeters:Float,
      public final obstacleRadiusMeters:Float,
      public final minRangeMeters:Float = 0.05,
      public final minConfidence:Float = 0.5,
      public final maxClusterGapMeters:Float = 0.1,
      ?scan:LidarScanGeometry) {
    final startAngleRadians = scan?.startAngleRadians ?? 0.0;
    final fieldOfViewRadians = scan?.fieldOfViewRadians ?? Math.PI * 2.0;
    final segmentToleranceMeters = scan?.segmentToleranceMeters ?? 0.05;
    if (!Math.isFinite(maxRangeMeters) || maxRangeMeters <= 0.0
      || !Math.isFinite(obstacleRadiusMeters) || obstacleRadiusMeters <= 0.0 || !Math.isFinite(minRangeMeters)
      || minRangeMeters < 0.0 || minRangeMeters >= maxRangeMeters || !Math.isFinite(minConfidence)
      || minConfidence < 0.0 || minConfidence > 1.0 || !Math.isFinite(maxClusterGapMeters) || maxClusterGapMeters < 0.0
      || !Math.isFinite(startAngleRadians) || !Math.isFinite(fieldOfViewRadians) || fieldOfViewRadians <= 0.0
      || fieldOfViewRadians > Math.PI * 2.0 + 1e-6 || !Math.isFinite(segmentToleranceMeters)
      || segmentToleranceMeters < 0.0) {
      throw "LiDAR perception configuration is invalid";
    }
    this.startAngleRadians = startAngleRadians;
    this.fieldOfViewRadians = fieldOfViewRadians;
    this.segmentToleranceMeters = segmentToleranceMeters;
  }

  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Perception requires sensor frames";
    final detections:Array<Detection> = [];
    final obstacles:Array<Obstacle> = [];
    for (frame in frames) {
      if (frame == null || frame.kind != "lidar" || frame.values.length == 0) continue;
      final rays = frame.values.length;
      final fullCircle = Math.abs(fieldOfViewRadians - Math.PI * 2.0) <= 1e-6;
      final angleIncrement = increment(rays, fieldOfViewRadians);
      final clusters:Array<Array<LidarPoint>> = [];
      var active:Array<LidarPoint> = [];
      for (index in 0...rays) {
        final range = frame.values.get(index);
        if (!Math.isFinite(range) || range <= minRangeMeters || range >= maxRangeMeters) {
          if (active.length > 0) clusters.push(active);
          active = [];
          continue;
        }
        final angle = bearing(index, rays, startAngleRadians, fieldOfViewRadians);
        final point = LidarPoint(index, range * Math.cos(angle), range * Math.sin(angle), range);
        if (active.length > 0 && !connects(active[active.length - 1], point, angleIncrement)) {
          clusters.push(active);
          active = [];
        }
        active.push(point);
      }
      if (active.length > 0) clusters.push(active);

      // A complete scan has adjacent first and last rays. Join them only if both
      // edge rays were observed and their measured points are spatially close.
      if (fullCircle && clusters.length > 1) {
        final first = clusters[0];
        final last = clusters[clusters.length - 1];
        if (first[0].rayIndex == 0 && last[last.length - 1].rayIndex == rays - 1 && connects(last[last.length - 1],
          first[0],
          angleIncrement)) {
          final merged = last.concat(first);
          clusters[0] = merged;
          clusters.pop();
        }
      }

      for (clusterIndex in 0...clusters.length) {
        final cluster = clusters[clusterIndex];
        var centerX = 0.0;
        var centerY = 0.0;
        for (point in cluster) {
          centerX += point.x;
          centerY += point.y;
        }
        centerX /= cluster.length;
        centerY /= cluster.length;
        final confidence = Math.min(1.0, minConfidence + (cluster.length - 1) * 0.03);
        function detect(id:String, pose:Pose2):Detection return Detection(id, "obstacle", confidence, pose,
          frame.frameId, {
            sourceSequence: frame.sequence,
            sourceTimestampNs: frame.sourceTimestampNs,
            receivedTimestampNs: frame.receivedTimestampNs,
            sourceClockId: frame.sourceClockId,
            receivedClockId: frame.receivedClockId
          });
        final baseId = '${frame.sensorId}:${frame.sequence}:$clusterIndex';
        detections.push(detect(baseId, Pose2(centerX, centerY, 0.0)));
        // The obstacle follows the hits along the visible surface: a capsule per straight run of them, so a
        // flat wall is a thin segment, a corner two, and a lone return a disk.
        final corners = simplify(cluster, 0, cluster.length - 1);
        if (corners.length == 1) {
          obstacles.push(Obstacle(detect(baseId,
            Pose2(cluster[0].x, cluster[0].y, 0.0)), obstacleRadiusMeters));
        } else {
          for (index in 1...corners.length) {
            final from = cluster[corners[index - 1]];
            final to = cluster[corners[index]];
            final dx = to.x - from.x;
            final dy = to.y - from.y;
            final length = Math.sqrt(dx * dx + dy * dy);
            final mid = Pose2((from.x + to.x) * 0.5, (from.y + to.y) * 0.5, Math.atan2(dy, dx));
            obstacles.push(Obstacle(detect(corners.length == 2 ? baseId : '$baseId.${index - 1}', mid),
              obstacleRadiusMeters,
              length * 0.5));
          }
        }
      }
    }
    return PerceptionSnapshot(detections, obstacles);
  }

  /**
   * Indices of the hits at the ends of the straight runs `points[first..last]` follow, to within
   * `segmentToleranceMeters` (Douglas-Peucker): the ends, plus wherever the run bends.
   */
  function simplify(points:Array<LidarPoint>, first:Int, last:Int):Array<Int> {
    if (last <= first) return [first];
    final a = points[first];
    final b = points[last];
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final length = Math.sqrt(dx * dx + dy * dy);
    var farthest = -1;
    var farthestDistance = 0.0;
    for (index in first + 1...last) {
      final p = points[index];
      final distance = length <= 1e-9 ? Math.sqrt((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y))
        : Math.abs(dx * (p.y - a.y) - dy * (p.x - a.x)) / length;
      if (distance > farthestDistance) {
        farthest = index;
        farthestDistance = distance;
      }
    }
    if (farthest < 0 || farthestDistance <= segmentToleranceMeters) return [first, last];
    final left = simplify(points, first, farthest);
    final right = simplify(points, farthest, last);
    return left.concat(right.slice(1));
  }

  /** Angle between adjacent rays of a scan of `rays` returns over `fieldOfViewRadians`. */
  static function increment(rays:Int, fieldOfViewRadians:Float):Float {
    final fullCircle = Math.abs(fieldOfViewRadians - Math.PI * 2.0) <= 1e-6;
    return if (fullCircle) fieldOfViewRadians / rays else if (rays <= 1) 0.0 else fieldOfViewRadians / (rays - 1);
  }

  /** Bearing of ray `index` in the sensor frame, as the simulated sensor lays its rays out. */
  public static function bearing(index:Int,
      rays:Int, startAngleRadians:Float, fieldOfViewRadians:Float):Float return startAngleRadians + increment(rays,
    fieldOfViewRadians) * index;

  function connects(from:LidarPoint, to:LidarPoint, angularStep:Float):Bool {
    final dx = to.x - from.x;
    final dy = to.y - from.y;
    final distance = Math.sqrt(dx * dx + dy * dy);
    final range = Math.max(from.rangeMeters, to.rangeMeters);
    final gapLimit = maxClusterGapMeters + range * Math.abs(angularStep) * 1.5;
    return distance <= gapLimit;
  }
}

private class LidarPoint {

  public function new(public final rayIndex:Int, public final x:Float, public final y:Float,
      public final rangeMeters:Float) {}
}
