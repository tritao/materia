package materia.robot.perception;

import materia.robot.core.SensorFrame;
import materia.robot.localization.FrameTransform2;
import materia.robot.localization.FrameTree2;
import materia.robot.model.RobotModel;
import materia.spatial.Pose2;
import materia.spatial.Transform3;

/** Optional frame tree, output/source frame IDs, and 3D camera mount for FiducialPerception. */
typedef FiducialFrameConfig = {
  ?frameTree:FrameTree2,
  ?outputFrameId:String,
  ?sensorFrameId:String,
  ?cameraMountPose3:Transform3,
  ?bodyLinkId:String
}

/** Maps camera detector fiducials to configured pallet and dock targets. */
class FiducialPerception implements Perception {
  public final sensorFrameId:Null<String>;
  public final frameTree:Null<FrameTree2>;
  public final outputFrameId:Null<String>;
  public final bodyLinkId:Null<String>;

  final targetsByMarkerId:Map<Int, FiducialTargetConfig>;
  final cameraMountPose3:Null<Transform3>;

  public function new(public final sensorId:String,
      targets:Array<FiducialTargetConfig>,
      public final minConfidence:Float = 0.5,
      ?frames:FiducialFrameConfig) {
    final frameTree = frames?.frameTree;
    final outputFrameId = frames?.outputFrameId;
    final sensorFrameId = frames?.sensorFrameId;
    final cameraMountPose3 = frames?.cameraMountPose3;
    final bodyLinkId = frames?.bodyLinkId;
    if (sensorId == null || sensorId == "" || targets == null
      || targets.length == 0 || !Math.isFinite(minConfidence) || minConfidence < 0.0 || minConfidence > 1.0
      || (sensorFrameId != null && sensorFrameId == "")) {
      throw "Fiducial perception configuration is invalid";
    }
    if (outputFrameId != null && (outputFrameId == ""
      || frameTree == null)) {
      throw "Fiducial output frame requires a non-empty frame ID and a frame tree";
    }
    if ((cameraMountPose3 == null) != (bodyLinkId == null) || (bodyLinkId != null
      && bodyLinkId == "")) {
      throw "3D fiducial transformation requires both a camera mount and body link ID";
    }
    this.sensorFrameId = sensorFrameId;
    this.frameTree = frameTree;
    this.outputFrameId = outputFrameId;
    this.cameraMountPose3 = cameraMountPose3;
    this.bodyLinkId = bodyLinkId;
    targetsByMarkerId = Map<Int, FiducialTargetConfig>();
    for (target in targets) {
      if (target == null) throw "Fiducial target configuration cannot be null";
      if (targetsByMarkerId.exists(target.markerId))
        throw 'Fiducial marker ID ${target.markerId} is configured more than once';
      targetsByMarkerId.set(target.markerId, target);
    }
  }

  /** Builds camera mount handling and source-frame checks from the robot model. */
  public static function fromRobotModel(model:RobotModel,
      sensorId:String,
      bodyLinkId:String,
      bodyFrameId:String,
      outputFrameId:String,
      targets:Array<FiducialTargetConfig>,
      minConfidence:Float = 0.5):FiducialPerception {
    if (model == null || sensorId == null
      || sensorId == "") {
      throw "Model-driven fiducial configuration requires a robot model and sensor ID";
    }
    var bodyCount = 0;
    for (link in model.links) {
      if (link != null && link.id == bodyLinkId) bodyCount++;
    }
    if (bodyCount != 1) throw 'Fiducial body link "$bodyLinkId" is missing or ambiguous';
    var sensor:Null<materia.robot.model.Sensor> = null;
    for (candidate in model.sensors) {
      if (candidate != null && candidate.id == sensorId) {
        if (sensor != null) throw 'Camera sensor ID "$sensorId" is ambiguous';
        sensor = candidate;
      }
    }
    if (sensor == null) throw 'Camera sensor "$sensorId" is missing from the robot model';
    if (sensor.kind != "camera"
      && sensor.kind != "camera_detections") {
      throw 'Sensor "$sensorId" must use the camera kind';
    }
    if (outputFrameId != bodyLinkId
      && outputFrameId != bodyFrameId) {
      throw "Model-driven 3D fiducials must output in the body frame";
    }
    if (sensor.frame != null
      && sensor.frame.link.id != bodyLinkId) {
      throw "Fiducial camera must be mounted on the body link";
    }
    final sourceFrame = sensor.frame?.id ?? bodyLinkId;
    final mountPose = sensor.frame == null ? Transform3.identity()
      : Transform3.checked(Transform3.fromArrays(sensor.frame.position, sensor.frame.rotation),
      "Camera mount",
      1e-6);
    var tree:Null<FrameTree2> = null;
    if (sensor.frame != null
      && Math.abs(sensor.frame.rotation[0]) < 1e-6 && Math.abs(sensor.frame.rotation[1]) < 1e-6) {
      tree = FrameTree2();
      tree.add(FrameTransform2(bodyLinkId, sourceFrame, Pose2(mountPose.x, mountPose.y, mountPose.toYaw())));
    }
    return FiducialPerception(sensorId,
      targets,
      minConfidence,
      {
        frameTree: tree,
        outputFrameId: tree == null ? null : bodyLinkId,
        sensorFrameId: sourceFrame,
        cameraMountPose3: mountPose,
        bodyLinkId: bodyLinkId
      });
  }

  /**
   * Reads legacy five-value detector records: marker ID, x, y, ENU yaw,
   * confidence. Unknown markers, low confidence, and non-finite poses are ignored.
   */
  public function observe(frames:Array<SensorFrame>):PerceptionSnapshot {
    if (frames == null) throw "Perception requires sensor frames";
    final detections:Array<Detection> = [];
    final pallets:Array<Pallet> = [];
    final dockingTargets:Array<DockingTarget> = [];
    for (frame in frames) {
      if (frame == null || frame.sensorId != sensorId || (frame.kind != "camera_detections" && frame.kind != "camera")
        || (sensorFrameId != null && frame.frameId != sensorFrameId) || frame.values.length == 0) {
        continue;
      }
      if (frame.values.length % 5 != 0) throw 'Camera sensor "$sensorId" must provide five-value fiducial records';
      final records = (frame.values.length / 5).toInt();
      for (index in 0...records) {
        final markerValue = frame.values.get(index * 5);
        if (!Math.isFinite(markerValue)
          || markerValue < 0.0 || markerValue > 2147483647.0 || markerValue != Math.floor(markerValue)) {
          continue;
        }
        final x = frame.values.get(index * 5 + 1);
        final y = frame.values.get(index * 5 + 2);
        final yaw = frame.values.get(index * 5 + 3);
        final confidence = frame.values.get(index * 5 + 4);
        if (!Math.isFinite(x) || !Math.isFinite(y) || !Math.isFinite(yaw) || !Math.isFinite(confidence) || confidence
          < minConfidence || confidence > 1.0 || !targetsByMarkerId.exists(markerValue.toInt())) {
          continue;
        }
        appendObservation(frame,
          index,
          FiducialMarkerObservation(markerValue.toInt(), Pose2(x, y, yaw), confidence),
          detections,
          pallets,
          dockingTargets);
      }
    }
    return PerceptionSnapshot(detections, [], pallets, dockingTargets);
  }

  /** Runs an injected detector on camera images and maps typed results to targets. */
  public function observeCameraFrames(frames:Array<SensorFrame>, detector:FiducialDetector):PerceptionSnapshot {
    if (frames == null || detector == null) throw "Camera perception requires sensor frames and a detector";
    final detections:Array<Detection> = [];
    final pallets:Array<Pallet> = [];
    final dockingTargets:Array<DockingTarget> = [];
    for (frame in frames) {
      if (frame == null || frame.sensorId != sensorId || frame.kind != "camera"
        || frame.image == null || (sensorFrameId != null && frame.frameId != sensorFrameId)) {
        continue;
      }
      final observations = detector.detect(frame);
      if (observations == null) throw 'Fiducial detector returned null for camera sensor "$sensorId"';
      for (index in 0...observations.length) {
        final observation = observations[index];
        if (observation == null) continue;
        appendObservation(frame, index, observation, detections, pallets, dockingTargets);
      }
    }
    return PerceptionSnapshot(detections, [], pallets, dockingTargets);
  }

  function appendObservation(frame:SensorFrame,
      index:Int,
      observation:FiducialMarkerObservation,
      detections:Array<Detection>,
      pallets:Array<Pallet>,
      dockingTargets:Array<DockingTarget>):Void {
    if (observation == null || observation.confidence < minConfidence) return;
    final target = targetsByMarkerId.get(observation.markerId);
    if (target == null) return;
    var pose = observation.pose;
    var outputFrame = outputFrameId ?? frame.frameId;
    var sourceFrame = frame.frameId;
    final observationPose3 = observation.pose3;
    if (observationPose3 != null && cameraMountPose3 != null && bodyLinkId != null) {
      final worldPose = cameraMountPose3.compose(observationPose3);
      pose = Pose2(worldPose.x, worldPose.y, worldPose.toYaw());
      sourceFrame = bodyLinkId;
      outputFrame = bodyLinkId;
    }
    if (outputFrame != sourceFrame) {
      final transforms = frameTree;
      if (transforms == null) throw "Fiducial output frame requires a frame tree";
      pose = transforms.lookup(outputFrame, sourceFrame).compose(pose);
    }
    final detection = Detection('${sensorId}:${frame.sequence}:$index', target.targetKind, observation.confidence, pose,
      outputFrame, {
        sourceSequence: frame.sequence,
        sourceTimestampNs: frame.sourceTimestampNs,
        receivedTimestampNs: frame.receivedTimestampNs,
        sourceClockId: frame.sourceClockId,
        receivedClockId: frame.receivedClockId
      });
    detections.push(detection);
    switch target.targetKind {
      case "pallet":
        pallets.push(Pallet(detection, target.lengthMeters, target.widthMeters, target.heightMeters));
      case "dock":
        final approachOffset = target.approachOffset;
        if (approachOffset == null) throw "Dock fiducial target requires an approach offset";
        dockingTargets.push(DockingTarget(detection, pose.compose(approachOffset)));
      case _:
        // Constructor validation makes other kinds unreachable.
    }
  }
}
