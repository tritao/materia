package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.robot.streams.ImageDetectionObservation;
import materia.spatial.Pose2;
import materia.spatial.Transform3;
import materia.vision.CameraModel;
import std.Int64;

/** Synchronous image-to-planar adapter. Depth is axial camera X in metres. */
class ImageDetectionLifter implements Perception {
  public final depthSensorId:Null<String>;
  public final parentFrameId:Null<String>;
  public final parentFromCamera:Null<Transform3>;

  /** Supply depthSensorId for aligned depth, or a camera mount and parent frame for floor intersection. */
  public function new(public final camera:CameraModel,
      public final cameraSensorId:String,
      final observations:(SensorFrame) -> ImageDetectionObservation,
      ?depthSensorId:String,
      ?parentFrameId:String,
      ?parentFromCamera:Transform3) {
    if (camera == null || cameraSensorId == null || cameraSensorId == ""
      || observations == null) {
      throw "Image lifter requires a camera, sensor ID, and observation source";
    }
    if ((depthSensorId == null || depthSensorId == "") == (parentFrameId == null || parentFrameId == ""
      || parentFromCamera == null)) {
      throw "Image lifter requires exactly one depth or ground-plane mode";
    }
    this.depthSensorId = depthSensorId;
    this.parentFrameId = parentFrameId;
    this.parentFromCamera = parentFromCamera;
  }

  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Image lifter requires sensor frames";
    var source:Null<SensorFrame> = null;
    var depth:Null<SensorFrame> = null;
    for (frame in frames) {
      if (frame.sensorId == cameraSensorId) {
        if (source != null) throw "Image lifter received duplicate camera frames";
        source = frame;
      }
      if (depthSensorId != null && frame.sensorId == depthSensorId) {
        if (depth != null) throw "Image lifter received duplicate depth frames";
        depth = frame;
      }
    }
    if (source == null || source.image == null || source.image.encoding != "rgb8" || source.image.width != camera.width
      || source.image.height != camera.height) {
      throw "Image lifter requires a matching rgb8 camera frame";
    }
    final observation = observations(source);
    if (observation == null
      || observation.sensorId != source.sensorId || observation.sourceFrameId != source.frameId
      || Int64.compare(observation.sequence,
      source.sequence) != 0 || Int64.compare(observation.sourceTimestampNs,
      source.sourceTimestampNs) != 0 || Int64.compare(observation.receivedTimestampNs,
      source.receivedTimestampNs) != 0 || observation.sourceClockId != source.sourceClockId
      || observation.receivedClockId
      != source.receivedClockId) {
      throw "Image detection observation does not match camera frame";
    }
    if (depthSensorId != null) {
      if (depth == null || depth.image == null || depth.image.encoding != "depth32f" || depth.image.width
        != camera.width || depth.image.height != camera.height || depth.frameId != source.frameId
        || Int64.compare(depth.sequence,
        source.sequence) != 0 || Int64.compare(depth.sourceTimestampNs,
        source.sourceTimestampNs) != 0 || Int64.compare(depth.receivedTimestampNs,
        source.receivedTimestampNs) != 0 || depth.sourceClockId != source.sourceClockId
        || depth.receivedClockId != source.receivedClockId) {
        throw "Aligned depth frame does not match camera frame";
      }
    }
    final result:Array<Detection> = [];
    var index = 0;
    for (box in observation.detections) {
      final pixel = {x: box.x + box.width * 0.5, y: depth == null ? box.y + box.height : box.y + box.height * 0.5};
      final ray = camera.unproject([pixel])[0];
      var point:{x:Float, y:Float, z:Float};
      var frameId:String;
      if (depth != null) {
        final depthImage = depth.image;
        if (depthImage == null) throw "Aligned depth frame has no depth image";
        final values:Array<Float> = [];
        final left = Math.max(0, Math.floor(box.x)).toInt();
        final top = Math.max(0, Math.floor(box.y)).toInt();
        final right = Math.min(camera.width, Math.ceil(box.x + box.width)).toInt();
        final bottom = Math.min(camera.height, Math.ceil(box.y + box.height)).toInt();
        for (y in top...bottom) {
          for (x in left...right) {
            final value = depthImage.depthAt(x, y);
            if (Math.isFinite(value) && value > 0) values.push(value);
          }
        }
        if (values.length == 0) {
          index++;
          continue;
        }
        values.sort((a, b) -> std.Comparison.compare(a, b));
        final metres = values[(values.length / 2).toInt()];
        point = {x: metres, y: metres * ray.y / ray.x, z: metres * ray.z / ray.x};
        frameId = source.frameId;
      } else {
        final mount = parentFromCamera;
        final parentFrame = parentFrameId;
        if (mount == null
          || parentFrame == null) {
          throw "Ground-plane projection requires a camera mount and parent frame";
        }
        final rotated = mount.transformVector(ray.x, ray.y, ray.z);
        if (rotated.z >= -1e-9 || mount.z <= 0) {
          index++;
          continue;
        }
        final scale = -mount.z / rotated.z;
        point = {x: mount.x + scale * rotated.x, y: mount.y + scale * rotated.y, z: 0};
        frameId = parentFrame;
      }
      result.push(Detection(observation.pipelineId + "/" + '$index', box.label, box.score, Pose2(point.x, point.y, 0),
        frameId, {
          sourceSequence: observation.sequence,
          sourceTimestampNs: observation.sourceTimestampNs,
          receivedTimestampNs: observation.receivedTimestampNs,
          sourceClockId: observation.sourceClockId,
          receivedClockId: observation.receivedClockId
        }));
      index++;
    }
    return PerceptionSnapshot(result);
  }
}
