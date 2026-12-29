package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.robot.model.RobotModel;

/** 3D camera mount translation and xyzw quaternion relative to the body link. */
typedef DepthCameraMount = {
  position:Array<Float>,
  rotation:Array<Float>
}

/** Valid optical depth range bounds in metres. */
typedef DepthCameraRange = {
  minMeters:Float,
  maxMeters:Float
}

/** Range, obstacle radius, confidence, and point-cloud clustering parameters for depth-camera obstacles. */
typedef DepthCameraObstacleOptions = {
  maxRangeMeters:Float,
  obstacleRadiusMeters:Float,
  ?minRangeMeters:Float,
  ?minConfidence:Float,
  ?clusterDistanceMeters:Float,
  ?minHeightMeters:Float,
  ?maxHeightMeters:Float,
  ?minClusterPoints:Int,
  ?maxPointCount:Int
}

/**
 * Unprojects calibrated depth images into a mounted 3D point cloud, then
 * clusters the points into planar obstacle observations.
 */
class DepthCameraObstaclePerception implements Perception {
  public final minRangeMeters:Float;
  public final maxRangeMeters:Float;

  final mountPosition:Array<Float>;
  final mountRotation:Array<Float>;

  function new(public final sensorId:String,
      public final sensorFrameId:String,
      public final bodyLinkId:String,
      public final intrinsics:PinholeCameraIntrinsics,
      public final pointCloudPerception:PointCloudObstaclePerception,
      mount:DepthCameraMount,
      range:DepthCameraRange) {
    final mountPosition = mount.position;
    final mountRotation = mount.rotation;
    final minRangeMeters = range.minMeters;
    final maxRangeMeters = range.maxMeters;
    if (sensorId == null || sensorId == "" || sensorFrameId == null || sensorFrameId == ""
      || bodyLinkId == null || bodyLinkId == "" || intrinsics == null || pointCloudPerception
      == null) {
      throw "Depth camera perception requires authored camera identity, calibration, and point-cloud settings";
    }
    if (mountPosition == null || mountPosition.length != 3 || mountRotation == null
      || mountRotation.length != 4) {
      throw "Depth camera mount requires a translation and xyzw quaternion";
    }
    for (value in mountPosition) {
      if (!Math.isFinite(value)) throw "Depth camera mount translation must be finite";
    }
    for (value in mountRotation) {
      if (!Math.isFinite(value)) throw "Depth camera mount rotation must be finite";
    }
    var norm = 0.0;
    for (value in mountRotation) norm += value * value;
    if (Math.abs(norm - 1.0) > 0.000001) throw "Depth camera mount rotation must be a unit quaternion";
    if (!Math.isFinite(minRangeMeters) || minRangeMeters < 0.0 || !Math.isFinite(maxRangeMeters)
      || maxRangeMeters <= minRangeMeters) {
      throw "Depth camera range must be finite, non-negative, and ordered";
    }
    this.minRangeMeters = minRangeMeters;
    this.maxRangeMeters = maxRangeMeters;
    this.mountPosition = mountPosition.copy();
    this.mountRotation = mountRotation.copy();
  }

  /** Builds the image projection and 3D mount transform from an authored camera. */
  public static function fromRobotModel(model:RobotModel,
      sensorId:String,
      bodyLinkId:String,
      bodyFrameId:String,
      outputFrameId:String,
      intrinsics:PinholeCameraIntrinsics,
      options:DepthCameraObstacleOptions):DepthCameraObstaclePerception {
    final maxRangeMeters = options.maxRangeMeters;
    final obstacleRadiusMeters = options.obstacleRadiusMeters;
    final minRangeMeters = options.minRangeMeters ?? 0.05;
    final minConfidence = options.minConfidence ?? 0.85;
    final clusterDistanceMeters = options.clusterDistanceMeters ?? 0.25;
    final minHeightMeters = options.minHeightMeters ?? -0.25;
    final maxHeightMeters = options.maxHeightMeters ?? 2.5;
    final minClusterPoints = options.minClusterPoints ?? 3;
    final maxPointCount = options.maxPointCount ?? 100000;
    if (model == null || sensorId == null
      || sensorId == "") {
      throw "Model-driven depth perception requires a robot model and camera sensor ID";
    }
    var sensor:Null<materia.robot.model.Sensor> = null;
    for (candidate in model.sensors) {
      if (candidate != null && candidate.id == sensorId) {
        if (sensor != null) throw 'Camera sensor ID "$sensorId" is ambiguous';
        sensor = candidate;
      }
    }
    if (sensor == null) throw 'Camera sensor "$sensorId" is missing from the robot model';
    if (sensor.kind != "camera") throw 'Sensor "$sensorId" must use the camera kind for depth images';
    if (bodyFrameId == null || bodyFrameId == ""
      || outputFrameId != bodyLinkId) {
      throw "Depth obstacle output must use the authored body link frame";
    }
    if (sensor.frame != null
      && sensor.frame.link.id != bodyLinkId) {
      throw "Depth camera must be mounted on the body link";
    }
    final sourceFrame = sensor.frame?.id ?? bodyLinkId;
    final position = sensor.frame?.position?.copy() ?? [0.0, 0.0, 0.0];
    final rotation = sensor.frame?.rotation?.copy() ?? [0.0, 0.0, 0.0, 1.0];
    if (!Math.isFinite(maxRangeMeters) || maxRangeMeters <= 0.0 || !Math.isFinite(minRangeMeters) || minRangeMeters
      < 0.0 || minRangeMeters >= maxRangeMeters) {
      throw "Depth camera range must be finite, non-negative, and ordered";
    }
    final mountDistance = Math.sqrt(position[0] * position[0] + position[1] * position[1] + position[2] * position[2]);
    final bodyPointCloudMaxRange = maxRangeMeters + mountDistance + 1e-6;
    if (!Math.isFinite(bodyPointCloudMaxRange))
      throw "Depth camera maximum range and mount must have a finite combined range";
    final cloud = PointCloudObstaclePerception(bodyPointCloudMaxRange,
      obstacleRadiusMeters,
      {
        minRangeMeters: 0.0,
        minConfidence: minConfidence,
        clusterDistanceMeters: clusterDistanceMeters,
        minHeightMeters: minHeightMeters,
        maxHeightMeters: maxHeightMeters,
        minClusterPoints: minClusterPoints,
        maxPointCount: maxPointCount,
        sensorKind: "point_cloud"
      });
    return DepthCameraObstaclePerception(sensorId,
      sourceFrame,
      bodyLinkId,
      intrinsics,
      cloud,
      {position: position, rotation: rotation},
      {minMeters: minRangeMeters, maxMeters: maxRangeMeters});
  }

  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Perception requires sensor frames";
    final detections:Array<Detection> = [];
    final obstacles:Array<Obstacle> = [];
    for (frame in frames) {
      if (frame == null || frame.sensorId != sensorId
        || frame.kind != "camera" || frame.frameId != sensorFrameId || frame.image == null) {
        continue;
      }
      final image = frame.image;
      if (image.encoding != "depth32f") throw 'Depth camera sensor "$sensorId" requires depth32f images';
      if (intrinsics.principalPointXPixels >= image.width || intrinsics.principalPointYPixels
        >= image.height) {
        throw 'Depth camera sensor "$sensorId" image is smaller than its principal point';
      }
      final stride = sampleStride(image.width, image.height, pointCloudPerception.maxPointCount);
      final points:Array<Float> = [];
      for (v in 0...image.height) {
        if (v % stride != 0) continue;
        for (u in 0...image.width) {
          if (u % stride != 0) continue;
          final depth = image.depthAt(u, v);
          if (!Math.isFinite(depth) || depth <= 0.0) continue;
          // The rectified image uses optical axes: +x right, +y down, +z forward.
          final opticalX = (u - intrinsics.principalPointXPixels) * depth / intrinsics.focalLengthXPixels;
          final opticalY = (v - intrinsics.principalPointYPixels) * depth / intrinsics.focalLengthYPixels;
          final opticalRange = Math.sqrt(opticalX * opticalX + opticalY * opticalY + depth * depth);
          if (opticalRange <= minRangeMeters || opticalRange >= maxRangeMeters) continue;
          final mounted = rotate(mountRotation, opticalX, opticalY, depth);
          points.push(mounted.x + mountPosition[0]);
          points.push(mounted.y + mountPosition[1]);
          points.push(mounted.z + mountPosition[2]);
        }
      }
      if (points.length == 0) continue;
      final bodyCloud = SensorFrame(sensorId, "point_cloud", bodyLinkId, frame.sequence, frame.sourceTimestampNs,
        points, {
          receivedTimestampNs: frame.receivedTimestampNs,
          linkId: bodyLinkId,
          mountPosition: [0.0, 0.0, 0.0],
          mountRotation: [0.0, 0.0, 0.0, 1.0],
          sourceClockId: frame.sourceClockId,
          receivedClockId: frame.receivedClockId
        });
      final result = pointCloudPerception.observe([bodyCloud]);
      for (detection in result.detections()) detections.push(detection);
      for (obstacle in result.obstacles()) obstacles.push(obstacle);
    }
    return PerceptionSnapshot(detections, obstacles);
  }

  static function sampleStride(width:Int, height:Int, maxPointCount:Int):Int {
    final pixels = width * height;
    var stride = 1;
    if (pixels > maxPointCount) stride = Math.ceil(Math.sqrt(pixels / maxPointCount));
    while (sampledWidth(width, stride) * sampledWidth(height, stride) > maxPointCount) stride++;
    return stride;
  }

  static function sampledWidth(size:Int, stride:Int):Int return ((size + stride - 1) / stride).toInt();

  static function rotate(rotation:Array<Float>, x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} {
    final qx = rotation[0];
    final qy = rotation[1];
    final qz = rotation[2];
    final qw = rotation[3];
    final tx = 2.0 * (qy * z - qz * y);
    final ty = 2.0 * (qz * x - qx * z);
    final tz = 2.0 * (qx * y - qy * x);
    return {x: x + qw * tx + qy * tz - qz * ty, y: y + qw * ty + qz * tx - qx * tz, z: z + qw * tz + qx * ty - qy * tx};
  }
}
