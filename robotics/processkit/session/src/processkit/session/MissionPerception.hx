package processkit.session;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.project.SceneArtifact.SceneArtifactLook;
import materia.project.SceneArtifact.SceneArtifactMissionStep;
import materia.project.SceneArtifact.SceneArtifactPlace;
import materia.project.SceneArtifact.SceneArtifactPrintedPattern;
import robotkit.core.RobotSnapshot;
import robotkit.core.SensorFrame;
import robotkit.perception.BoxTopMeasurement;
import robotkit.perception.BoxTopMeasurement.BoxTop;
import robotkit.perception.MarkerLayoutRegistration;
import robotkit.perception.MarkerLayoutRegistration.MarkerCorners;
import robotkit.perception.MarkerLayoutRegistration.MarkerRegistration;
import robotkit.perception.PinholeCameraIntrinsics;
import robotkit.runtime.RobotRuntimeSensorBlueprint;
import robotkit.skill.Skill;
import robotkit.skill.SkillLifecycle;
import robotkit.skill.SkillResult;
import robotkit.skill.SkillStatus;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;
import visionkit.CameraModel;
import visionkit.HandEye;
import visionkit.ImageView;
import visionkit.MarkerDetector;

/** One calibration view: where the camera's mount link stood and where the camera saw the target. */
private typedef CalibrationView = {
  link:Transform3,
  cameraTTarget:Transform3,
  objectPoints:Array<{x:Float, y:Float, z:Float}>,
  imagePoints:Array<{x:Float, y:Float}>
};

/** A failed look: what went wrong, and whether a part was expected but missing. */
class PerceptionFailure {

  public function new(public final message:String, public final missingPart:Bool = false,
      public final unexpectedPart:Bool = false) {}
}

/**
 * What the robot's cameras have seen. A `calibrate` look adds a hand-eye view; `solveCamera` solves the camera's
 * mount on its link from them; a `measure` look registers a marker target through that solved mount and measures
 * the part at each site from depth. Handling then picks a measured part where it was measured and sets parts down
 * on a registered target's places where the target really is. Design geometry (the target's own layout, its places
 * and a part's size) comes from the assembly; where things are comes only from the camera.
 */
class MissionPerception {
  /** A depth camera's colour stream, `rgb8`. */
  public static inline final COLOR = "color";
  /** A depth camera's depth stream, `depth32f` camera-forward metres. */
  public static inline final DEPTH = "depth";
  /** How long a triggered frame may take to arrive. */
  public static inline final FRAME_TIMEOUT_SECONDS:Float = 2.0;
  /** Every calibration view must agree on the target within these, or the solve is refused. */
  public static inline final CALIBRATION_SPREAD_M:Float = 0.001;
  public static inline final CALIBRATION_SPREAD_RAD:Float = 0.0035;
  /** A registration needs this many of its target's markers and must reproject within this. */
  public static inline final MINIMUM_MARKERS:Int = 3;
  public static inline final REGISTRATION_RMS_PIXELS:Float = 1.5;
  /** A part's face must show this many depth points. */
  public static inline final MINIMUM_FACE_POINTS:Int = 200;

  /** A part's design extent in its own frame, metres: the box its collision pieces span. */
  final partBounds:(String) -> {minimum:Array<Float>, maximum:Array<Float>};
  final patterns:Array<SceneArtifactPrintedPattern>;
  public var trigger:Null<(String) -> Void> = null;
  final views = Map<String, Array<CalibrationView>>();
  final extrinsics = Map<String, Transform3>();
  /** Measured world frames of parts and of registered targets' places. */
  final measuredParts = Map<String, AssemblyFrame>();
  final registeredPlaces = Map<String, AssemblyFrame>();
  /** The most recent registration of each target, in the world. */
  public final targets = Map<String, AssemblyFrame>();

  public function new(final robot:AssemblyRobot,
      final linkPose:(Int) -> Transform3,
      final partFrame:(String) -> AssemblyFrame,
      final connectorFrame:(SceneArtifactPlace) -> AssemblyFrame,
      partBounds:(String) -> {minimum:Array<Float>, maximum:Array<Float>},
      final metres:Float,
      patterns:Array<SceneArtifactPrintedPattern>) {
    this.partBounds = partBounds;
    this.patterns = patterns.copy();
  }

  /** The camera's solved mount on its link, or null before calibration. */
  public function extrinsic(camera:String):Null<Transform3> return extrinsics.get(camera);

  /** A part's measured world frame, or null when no look measured it since it was last moved. */
  public function measuredPart(occurrence:String):Null<AssemblyFrame> return measuredParts.get(occurrence);

  /** A place's world frame as its registered target sets it, or null when no look registered it. */
  public function registeredPlace(at:SceneArtifactPlace):Null<AssemblyFrame> return registeredPlaces.get(key(at));

  /** Handling moved the part: what the camera saw of it no longer holds. */
  public function forget(occurrence:String):Void measuredParts.remove(occurrence);

  public function look(step:SceneArtifactMissionStep):Skill {
    final view = step.look;
    if (view == null) throw "Camera step has no view";
    return step.kind == "solveCamera" ? SolveCameraSkill(this, view) : LookSkill(this, view);
  }

  public function reset():Void {
    views.clear();
    extrinsics.clear();
    measuredParts.clear();
    registeredPlaces.clear();
    targets.clear();
  }

  @:allow(processkit.session.LookSkill)
  function sensor(camera:String):RobotRuntimeSensorBlueprint {
    final colour = [
      for (item in robot.blueprint.externalSensorLayout()) if (item.id == camera + "/" + COLOR) item
    ];
    if (colour.length != 1) throw 'The robot has no camera "$camera"';
    return colour[0];
  }

  @:allow(processkit.session.LookSkill)
  function latest(stream:String):Null<SensorFrame> {
    for (frame in robot.robot.streams().latestFrames()) {
      if (frame.sensorId == stream) return frame;
    }
    return null;
  }

  internal function robotSnapshot():RobotSnapshot return robot.robot.snapshot();

  internal function mountLinkPose(camera:String):Transform3 return linkPose(sensor(camera).link);

  /** Registers the target in one colour frame: its pose in the camera, or a failure. */
  @:allow(processkit.session.LookSkill)
  function register(view:SceneArtifactLook, colour:SensorFrame):Result<MarkerRegistration, PerceptionFailure> {
    final mount = sensor(view.camera);
    final k = mount.camera;
    if (k == null) throw 'Camera "${view.camera}" has no intrinsics';
    final image = colour.image;
    if (image == null || image.encoding != "rgb8") throw 'Camera "${view.camera}" sent no colour image';
    final model = CameraModel(k.width, k.height, k.fx, k.fy, k.cx, k.cy);
    final target = partFrame(view.target);
    final targetInverse = AssemblyFrames.inverse(target);
    final layout:Array<MarkerCorners> = [];
    var dictionary = -1;
    final markers = view.markers;
    if (markers == null) throw 'Look view on "${view.camera}" has no markers';
    for (marker in markers) {
      final printed =
        [for (pattern in patterns) if (pattern.occurrence == marker && pattern.marker != null) pattern][0];
      final printedMarker = printed.marker;
      if (printedMarker == null) throw 'Marker "$marker" is not printed';
      if (dictionary >= 0 && dictionary != printedMarker.dictionary) throw "A target's markers share one dictionary";
      dictionary = printedMarker.dictionary;
      // The target's own layout is design geometry: each marker's pattern frame in the target's frame.
      final face = AssemblyFrames.compose(AssemblyFrames.compose(targetInverse, partFrame(marker)),
        AssemblyFrame(printed.position[0] * metres, printed.position[1] * metres, printed.position[2] * metres,
        printed.rotation[0], printed.rotation[1], printed.rotation[2], printed.rotation[3]));
      layout.push(MarkerLayoutRegistration.squareCorners(printedMarker.id, transform(face), printed.widthMm * metres));
    }
    final detector = MarkerDetector(dictionary);
    // The detector's own per-marker poses are not used; the layout registration solves all corners together.
    final seen = detector.detect(ImageView(k.width, k.height, k.width * 3, 1, image.bytes()), model, 0.02);
    detector.dispose();
    final registration = MarkerLayoutRegistration.register(model,
      layout,
      seen,
      Math.min(MINIMUM_MARKERS, layout.length).toInt());
    if (registration == null)
      return Err(PerceptionFailure('camera "${view.camera}" saw ${seen.length} markers, too few of target "${view.target}"'));
    if (registration.rmsPixels > REGISTRATION_RMS_PIXELS)
      return Err(PerceptionFailure('target "${view.target}" registers ${registration.rmsPixels} px off its markers'));
    return Ok(registration);
  }

  @:allow(processkit.session.LookSkill)
  function addCalibrationView(view:SceneArtifactLook, link:Transform3, registration:MarkerRegistration):Void {
    var list = views.get(view.camera);
    if (list == null) views.set(view.camera, list = []);
    list.push({
      link: link,
      cameraTTarget: registration.cameraTTarget,
      objectPoints: registration.objectPoints,
      imagePoints: registration.imagePoints
    });
  }

  @:allow(processkit.session.SolveCameraSkill)
  function solve(view:SceneArtifactLook):Null<PerceptionFailure> {
    final list = views.get(view.camera);
    if (list == null || list.length < 3)
      return PerceptionFailure('camera "${view.camera}" has ${list?.length ?? 0} calibration views, not three');
    final k = sensor(view.camera).camera;
    if (k == null) throw "Calibration camera has no intrinsics";
    final points:Array<{x:Float, y:Float, z:Float}> = [];
    final pixels:Array<{x:Float, y:Float}> = [];
    final indices:Array<Int> = [];
    for (index in 0...list.length) {
      for (corner in 0...list[index].objectPoints.length) {
        points.push(list[index].objectPoints[corner]);
        pixels.push(list[index].imagePoints[corner]);
        indices.push(index);
      }
    }
    final solution = HandEye.refine(CameraModel(k.width, k.height, k.fx, k.fy, k.cx, k.cy),
      [for (item in list) item.link],
      [for (item in list) item.cameraTTarget],
      points,
      pixels,
      indices);
    if (solution.translationSpread > CALIBRATION_SPREAD_M || solution.rotationSpread > CALIBRATION_SPREAD_RAD) {
      return PerceptionFailure('camera "${view.camera}" calibration views disagree by ${solution.translationSpread * 1000} mm and '
        + '${solution.rotationSpread} rad');
    }
    extrinsics.set(view.camera, solution.flangeTCamera);
    views.remove(view.camera);
    return null;
  }

  /** Measures each site of a registered target from one depth frame. */
  @:allow(processkit.session.LookSkill)
  function measure(view:SceneArtifactLook,
      link:Transform3,
      cameraTTarget:Transform3,
      depth:SensorFrame):Null<PerceptionFailure> {
    final extrinsic = extrinsics.get(view.camera);
    if (extrinsic == null) return PerceptionFailure('camera "${view.camera}" measures before its calibration');
    final k = sensor(view.camera).camera;
    final image = depth.image;
    if (k == null || image == null || image.encoding != "depth32f")
      throw 'Camera "${view.camera}" sent no depth image';
    final registered = frame(link.compose(extrinsic).compose(cameraTTarget));
    targets.set(view.target, registered);
    final designTarget = AssemblyFrames.inverse(partFrame(view.target));
    final intrinsics = PinholeCameraIntrinsics(k.fx, k.fy, k.cx, k.cy);
    final pixels = image.bytes();
    final targetTCamera = cameraTTarget.inverse();
    final sites = view.sites;
    if (sites == null) throw 'Look view on "${view.camera}" has no measurement sites';
    for (site in sites) {
      // The place in the target's frame is design geometry; the registration puts it in the world.
      final place = AssemblyFrames.compose(designTarget, placeFrame(site.at));
      registeredPlaces.set(key(site.at), AssemblyFrames.compose(registered, place));
      // The search volume stands on the place, centred over it.
      final size = [for (value in site.regionMm) value * 0.001];
      final region = AssemblyFrames.compose(place, AssemblyFrames.translation(0, 0, size[2] / 2));
      final top = BoxTopMeasurement.measure({depth: pixels, width: k.width, height: k.height, intrinsics: intrinsics},
        transform(region).inverse().compose(targetTCamera), {
          halfExtents: Vec3(size[0] / 2, size[1] / 2, size[2] / 2),
          floorClearance: FLOOR_CLEARANCE_M,
          faceBand: FACE_BAND_M,
          minimumPoints: MINIMUM_FACE_POINTS,
          farPlane: Math.POSITIVE_INFINITY
        });
      final part = site.part;
      if (part == null) {
        if (top != null) return PerceptionFailure('place ${site.at.occurrence} is not empty', false, true);
        continue;
      }
      if (top == null) return PerceptionFailure('no part at ${site.at.occurrence}', true);
      measuredParts.set(part, AssemblyFrames.compose(AssemblyFrames.compose(registered, region),
        partInRegion(top, part, size[2] / 2)));
    }
    return null;
  }

  /** Depth points this far above a place count as a part on it. */
  static inline final FLOOR_CLEARANCE_M:Float = 0.003;
  /** A face is the points within this of the highest. */
  static inline final FACE_BAND_M:Float = 0.002;

  /**
   * The measured part's frame in its search region (centred `halfHeight` above the place): its face centre, less
   * its height down to its origin, turned by its yaw. The face's long axis gives the yaw up to half a turn; the part
   * lies as it was placed, so the turn nearest the place's own axes is taken.
   */
  function partInRegion(top:BoxTop, part:String, _halfHeight:Float):AssemblyFrame {
    final bounds = partBounds(part);
    final longAlongY = bounds.maximum[1] - bounds.minimum[1] > bounds.maximum[0] - bounds.minimum[0];
    var yaw = top.yaw - (longAlongY ? Math.PI / 2 : 0.0);
    // A square's equivalent faces differ by a quarter turn. Choose the
    // equivalent orientation nearest the pocket's axes.
    final square = Math.abs((bounds.maximum[1] - bounds.minimum[1]) - (bounds.maximum[0] - bounds.minimum[0])) < 1e-6;
    if (square) {
      while (yaw > Math.PI / 4) yaw -= Math.PI / 2;
      while (yaw <= -Math.PI / 4) yaw += Math.PI / 2;
    }
    while (yaw > Math.PI / 2) yaw -= Math.PI;
    while (yaw <= -Math.PI / 2) yaw += Math.PI;
    // The part's origin is where its face stands its height below: the top of its bounds.
    final height = bounds.maximum[2];
    final s = Math.sin(yaw / 2);
    final c = Math.cos(yaw / 2);
    return AssemblyFrame(top.x, top.y, top.height - height, 0, 0, s, c);
  }

  function placeFrame(at:SceneArtifactPlace):AssemblyFrame {
    final connector = connectorFrame(at);
    return AssemblyFrames.compose(partFrame(at.occurrence),
      AssemblyFrame(connector.x * metres, connector.y * metres, connector.z * metres, connector.qx, connector.qy,
      connector.qz, connector.qw));
  }

  static function key(at:SceneArtifactPlace):String return at.occurrence + "#" + at.connector;

  static function transform(frame:AssemblyFrame):Transform3 return AssemblyFrames.toTransform(frame);

  static function frame(value:Transform3):AssemblyFrame return AssemblyFrames.fromTransform(value);
}

/** Triggers the camera, waits for the colour and depth pair, then calibrates or measures from it. */
class LookSkill implements Skill {
  final lifecycle = SkillLifecycle();
  var colourBefore:Int64 = Int64.ofInt(-1);
  var depthBefore:Int64 = Int64.ofInt(-1);
  var triggeredAtNs:Int64 = Int64.ofInt(0);
  var sourceClockId:String = "";
  var link:Transform3 = Transform3.identity();
  var elapsed = 0.0;
  public private(set) var failure:Null<PerceptionFailure> = null;

  public function new(final perception:MissionPerception, final view:SceneArtifactLook) {}

  public function start():Void {
    elapsed = 0.0;
    failure = null;
    lifecycle.begin();
    final trigger = perception.trigger;
    if (trigger == null) {
      fail(PerceptionFailure('camera "${view.camera}" has no trigger'));
      return;
    }
    final snapshot = perception.robotSnapshot();
    triggeredAtNs = snapshot.sourceTimestampNs;
    sourceClockId = snapshot.sourceClockId;
    final colour = perception.latest(view.camera + "/" + MissionPerception.COLOR);
    final depth = perception.latest(view.camera + "/" + MissionPerception.DEPTH);
    colourBefore = colour?.sequence ?? Int64.ofInt(-1);
    depthBefore = depth?.sequence ?? Int64.ofInt(-1);
    // The arm holds still for the exposure, so the mount link's pose now is its pose in the frame.
    link = perception.mountLinkPose(view.camera);
    trigger(view.camera);
  }

  public function update(_snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    final colour = perception.latest(view.camera + "/" + MissionPerception.COLOR);
    final depth = perception.latest(view.camera + "/" + MissionPerception.DEPTH);
    if (colour != null && depth != null && Int64.compare(colour.sequence, colourBefore) > 0
      && Int64.compare(depth.sequence, depthBefore) > 0 && Int64.compare(colour.sequence, depth.sequence) == 0
      && colour.sourceClockId == sourceClockId && depth.sourceClockId == sourceClockId
      && Int64.compare(colour.sourceTimestampNs, depth.sourceTimestampNs) == 0
      && Int64.compare(colour.sourceTimestampNs, triggeredAtNs) >= 0) {
      switch perception.register(view, colour) {
        case Err(reason):
          fail(reason);
        case Ok(registration) if (view.purpose == "calibrate"):
          perception.addCalibrationView(view, link, registration);
          lifecycle.succeed('camera "${view.camera}" saw target "${view.target}" for calibration');
        case Ok(registration):
          final measured = perception.measure(view, link, registration.cameraTTarget, depth);
          if (measured != null) fail(measured);
          else lifecycle.succeed('camera "${view.camera}" measured target "${view.target}"');
      }
      return lifecycle.status();
    }
    elapsed += durationSeconds;
    if (elapsed >= MissionPerception.FRAME_TIMEOUT_SECONDS)
      fail(PerceptionFailure('camera "${view.camera}" sent no frame within ${MissionPerception.FRAME_TIMEOUT_SECONDS} s'));
    return lifecycle.status();
  }

  function fail(reason:PerceptionFailure):Void {
    failure = reason;
    lifecycle.fail(reason.message);
  }

  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}

/** Solves a camera's mount from its calibration views, at once. */
class SolveCameraSkill implements Skill {
  final lifecycle = SkillLifecycle();
  public private(set) var failure:Null<PerceptionFailure> = null;

  public function new(final perception:MissionPerception, final view:SceneArtifactLook) {}

  public function start():Void {
    lifecycle.begin();
    failure = perception.solve(view);
    if (failure == null) lifecycle.succeed('camera "${view.camera}" calibrated');
    else lifecycle.fail(failure.message);
  }

  public function update(_snapshot:RobotSnapshot, _durationSeconds:Float):SkillStatus return lifecycle.status();
  public function cancel():Void lifecycle.cancel();
  public function status():SkillStatus return lifecycle.status();
  public function result():Null<SkillResult> return lifecycle.result();
}
