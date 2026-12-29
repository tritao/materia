package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.spatial.Pose2;

/** Optional range, confidence, height, clustering, and sensor-kind settings for PointCloudObstaclePerception. */
typedef PointCloudObstacleOptions = {
  ?minRangeMeters:Float,
  ?minConfidence:Float,
  ?clusterDistanceMeters:Float,
  ?minHeightMeters:Float,
  ?maxHeightMeters:Float,
  ?minClusterPoints:Int,
  ?maxPointCount:Int,
  ?sensorKind:String
}

/** Extracts planar obstacle clusters from XYZ point-cloud sensor frames. */
class PointCloudObstaclePerception implements Perception {
  public final minRangeMeters:Float;
  public final minConfidence:Float;
  public final clusterDistanceMeters:Float;
  public final minHeightMeters:Float;
  public final maxHeightMeters:Float;
  public final minClusterPoints:Int;
  public final maxPointCount:Int;
  public final sensorKind:String;

  public function new(public final maxRangeMeters:Float,
      public final obstacleRadiusMeters:Float,
      ?options:PointCloudObstacleOptions) {
    final minRangeMeters = options?.minRangeMeters ?? 0.05;
    final minConfidence = options?.minConfidence ?? 0.85;
    final clusterDistanceMeters = options?.clusterDistanceMeters ?? 0.25;
    final minHeightMeters = options?.minHeightMeters ?? -0.25;
    final maxHeightMeters = options?.maxHeightMeters ?? 2.5;
    final minClusterPoints = options?.minClusterPoints ?? 3;
    final maxPointCount = options?.maxPointCount ?? 100000;
    final sensorKind = options?.sensorKind ?? "point_cloud";
    if (!Math.isFinite(maxRangeMeters) || maxRangeMeters <= 0.0
      || !Math.isFinite(obstacleRadiusMeters) || obstacleRadiusMeters <= 0.0 || !Math.isFinite(minRangeMeters)
      || minRangeMeters < 0.0 || minRangeMeters >= maxRangeMeters || !Math.isFinite(minConfidence)
      || minConfidence < 0.0 || minConfidence > 1.0 || !Math.isFinite(clusterDistanceMeters)
      || clusterDistanceMeters <= 0.0 || !Math.isFinite(minHeightMeters) || !Math.isFinite(maxHeightMeters)
      || minHeightMeters >= maxHeightMeters || minClusterPoints < 1 || maxPointCount < minClusterPoints
      || sensorKind == null || sensorKind == "") {
      throw "Point-cloud perception configuration is invalid";
    }
    this.minRangeMeters = minRangeMeters;
    this.minConfidence = minConfidence;
    this.clusterDistanceMeters = clusterDistanceMeters;
    this.minHeightMeters = minHeightMeters;
    this.maxHeightMeters = maxHeightMeters;
    this.minClusterPoints = minClusterPoints;
    this.maxPointCount = maxPointCount;
    this.sensorKind = sensorKind;
  }

  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Perception requires sensor frames";
    final detections:Array<Detection> = [];
    final obstacles:Array<Obstacle> = [];
    for (frame in frames) {
      if (frame == null || frame.kind != sensorKind || frame.values.length == 0) continue;
      if (frame.values.length % 3 != 0) throw 'Point-cloud sensor "${frame.sensorId}" must provide XYZ triples';
      final count = (frame.values.length / 3).toInt();
      if (count > maxPointCount) throw 'Point-cloud sensor "${frame.sensorId}" exceeds the configured point limit';
      final points:Array<CloudPoint> = [];
      final cellSize = clusterDistanceMeters;
      final buckets = Map<String, Array<Int>>();
      for (index in 0...count) {
        final x = frame.values.get(index * 3);
        final y = frame.values.get(index * 3 + 1);
        final z = frame.values.get(index * 3 + 2);
        if (!Math.isFinite(x)
          || !Math.isFinite(y) || !Math.isFinite(z) || z < minHeightMeters || z > maxHeightMeters) {
          continue;
        }
        final rangeSquared = x * x + y * y + z * z;
        if (rangeSquared <= minRangeMeters * minRangeMeters
          || rangeSquared >= maxRangeMeters * maxRangeMeters) {
          continue;
        }
        final point = CloudPoint(index, x, y);
        final pointIndex = points.length;
        points.push(point);
        final key = bucketKey(cellSize, x, y);
        var bucket = buckets.get(key);
        if (bucket == null) {
          bucket = [];
          buckets.set(key, bucket);
        }
        bucket.push(pointIndex);
      }

      final visited:Array<Bool> = [for (_ in 0...points.length) false];
      final distanceSquared = clusterDistanceMeters * clusterDistanceMeters;
      for (seed in 0...points.length) {
        if (visited[seed]) continue;
        final queue:Array<Int> = [seed];
        final cluster:Array<Int> = [];
        visited[seed] = true;
        var cursor = 0;
        while (cursor < queue.length) {
          final currentIndex = queue[cursor++];
          cluster.push(currentIndex);
          final current = points[currentIndex];
          final cellX = Math.floor(current.x / cellSize);
          final cellY = Math.floor(current.y / cellSize);
          for (neighborX in (cellX - 1)...(cellX + 2)) {
            for (neighborY in (cellY - 1)...(cellY + 2)) {
              final neighbors = buckets.get('$neighborX,$neighborY');
              if (neighbors == null) continue;
              for (neighborIndex in neighbors) {
                if (visited[neighborIndex]) continue;
                final neighbor = points[neighborIndex];
                final dx = current.x - neighbor.x;
                final dy = current.y - neighbor.y;
                if (dx * dx + dy * dy <= distanceSquared) {
                  visited[neighborIndex] = true;
                  queue.push(neighborIndex);
                }
              }
            }
          }
        }
        if (cluster.length < minClusterPoints) continue;
        var centerX = 0.0;
        var centerY = 0.0;
        var firstIndex = count;
        for (pointIndex in cluster) {
          final point = points[pointIndex];
          centerX += point.x;
          centerY += point.y;
          if (point.sourceIndex < firstIndex) firstIndex = point.sourceIndex;
        }
        centerX /= cluster.length;
        centerY /= cluster.length;
        var extent = 0.0;
        for (pointIndex in cluster) {
          final point = points[pointIndex];
          final dx = point.x - centerX;
          final dy = point.y - centerY;
          final distance = Math.sqrt(dx * dx + dy * dy);
          if (distance > extent) extent = distance;
        }
        final point = Pose2(centerX, centerY);
        final outputFrame = frame.frameId;
        final detection = Detection('${frame.sensorId}:${frame.sequence}:$firstIndex', "obstacle", minConfidence, point,
          outputFrame, {
            sourceSequence: frame.sequence,
            sourceTimestampNs: frame.sourceTimestampNs,
            receivedTimestampNs: frame.receivedTimestampNs,
            sourceClockId: frame.sourceClockId,
            receivedClockId: frame.receivedClockId
          });
        detections.push(detection);
        obstacles.push(Obstacle(detection, obstacleRadiusMeters + extent));
      }
    }
    return PerceptionSnapshot(detections, obstacles);
  }

  static function bucketKey(cellSize:Float,
      x:Float, y:Float):String return '${Math.floor(x / cellSize)},${Math.floor(y / cellSize)}';
}

private class CloudPoint {

  public function new(public final sourceIndex:Int, public final x:Float, public final y:Float) {}
}
