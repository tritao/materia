package materia.robot.perception;

import materia.robot.core.RobotSnapshot;
import materia.robot.core.SensorFrame;
import materia.robot.localization.FrameTree2;
import materia.robot.localization.Localization;
import materia.robot.localization.LocalizationQuality;
import materia.robot.localization.LocalizationState;
import materia.robot.localization.RobotFrameTree2;
import materia.robot.model.RobotModel;
import materia.robot.runtime.RobotRuntimeBlueprint;
import materia.spatial.Pose2;

/**
 * Transforms sensor-frame perception values into the localization frame.
 * `observe()` expects matching localization state; `observeRobotSnapshot()`
 * updates both localization and model frames from one robot observation.
 */
class FrameAwarePerception implements Perception {
  public private(set) var frames:FrameTree2;
  /** Reads the sensor frames before `source` does, with each one's sensor placed in the reference frame. */
  public final scanFilter:Null<ScanFilter>;
  /** Reports, with each observation, the free space the LiDAR scans show (in the reference frame). */
  public final freeSpace:Null<LidarFreeSpace>;

  public function new(public final source:Perception,
      public final localization:Localization,
      ?frames:FrameTree2 = null,
      ?scanFilter:ScanFilter,
      ?freeSpace:LidarFreeSpace) {
    if (source == null || localization == null) throw "Frame-aware perception requires a source and localization";
    this.frames = frames ?? FrameTree2();
    this.scanFilter = scanFilter;
    this.freeSpace = freeSpace;
  }

  public function observe(sensorFrames:Array<SensorFrame>):PerceptionSnapshot {
    if (sensorFrames == null) throw "Perception requires sensor frames";
    final estimate:Null<LocalizationState> = localization.state();
    if (estimate == null || estimate.quality
      == LocalizationQuality.Invalid) {
      throw "Frame-aware perception requires a valid localization state";
    }

    final filter = scanFilter;
    final scans = filter == null
      ? sensorFrames : [for (frame in sensorFrames) filter.applies(frame) ? filter.filter(frame,
      referenceFromFrame(frame.frameId, estimate)) : frame];
    final observed = source.observe(scans);
    final detections = [for (value in observed.detections()) transformDetection(value, estimate)];
    final obstacles = [for (value in observed.obstacles()) Obstacle(transformDetection(value.detection, estimate),
      value.radiusMeters,
      value.halfLengthMeters)];
    final pallets = [for (value in observed.pallets()) Pallet(transformDetection(value.detection, estimate),
      value.lengthMeters,
      value.widthMeters,
      value.heightMeters)];
    final dockingTargets = [for (value in observed.dockingTargets()) {
      final detection = transformDetection(value.detection, estimate);
      DockingTarget(detection, transformPose(value.approachPose, value.detection.frameId, estimate));
    }];
    final layout = freeSpace;
    final views:Array<FreeSpaceView> = layout == null ? [] : [for (frame in sensorFrames) if (frame.kind == "lidar"
      && frame.values.length > 0) layout.viewing(frame,
      referenceFromFrame(frame.frameId, estimate))];
    return PerceptionSnapshot(detections,
      obstacles,
      pallets,
      dockingTargets,
      views.length == 0 ? null : FreeSpaceViews(views));
  }

  /**
   * Updates localization and model kinematics from one observation, then
   * transforms that observation's sensors into the resulting reference frame.
   */
  public function observeRobotSnapshot(snapshot:RobotSnapshot,
      model:RobotModel,
      blueprint:RobotRuntimeBlueprint,
      bodyLinkId:String,
      sensorFrames:Array<SensorFrame>):PerceptionSnapshot {
    if (snapshot == null) throw "Frame-aware perception requires a robot snapshot";
    final currentFrames = RobotFrameTree2.fromSnapshot(model, blueprint, snapshot, bodyLinkId);
    localization.update(snapshot);
    frames = currentFrames;
    return observe(sensorFrames);
  }

  function transformDetection(value:Detection, estimate:LocalizationState):Detection {
    return Detection(value.id, value.kind, value.confidence, transformPose(value.pose, value.frameId, estimate),
      estimate.referenceFrame, {
        sourceSequence: value.sourceSequence,
        sourceTimestampNs: value.sourceTimestampNs,
        receivedTimestampNs: value.receivedTimestampNs,
        sourceClockId: value.sourceClockId,
        receivedClockId: value.receivedClockId
      });
  }

  function transformPose(pose:Pose2, sourceFrame:String, estimate:LocalizationState):Pose2 {
    if (sourceFrame == estimate.referenceFrame) return pose;
    return referenceFromFrame(sourceFrame, estimate).compose(pose);
  }

  function referenceFromFrame(sourceFrame:String, estimate:LocalizationState):Pose2 {
    if (sourceFrame == estimate.referenceFrame) return Pose2();
    return sourceFrame == estimate.bodyFrame ? estimate.pose : estimate.pose.compose(frames.lookup(estimate.bodyFrame,
      sourceFrame));
  }
}

/** Free where any of several views sees it free. */
private class FreeSpaceViews implements FreeSpaceView {
  final views:Array<FreeSpaceView>;

  public function new(views:Array<FreeSpaceView>) this.views = views;

  public function freeAt(x:Float, y:Float, radiusMeters:Float):Bool {
    for (view in views) {
      if (view.freeAt(x, y, radiusMeters)) return true;
    }
    return false;
  }
}
