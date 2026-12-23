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
  public final message:String;
  public final missingPart:Bool;
  public final unexpectedPart:Bool;

  public function new(message:String, missingPart:Bool = false, unexpectedPart:Bool = false) {
    this.message = message;
    this.missingPart = missingPart;
    this.unexpectedPart = unexpectedPart;
  }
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

  final robot:AssemblyRobot;
  final linkPose:Int->Transform3;
  final partFrame:String->AssemblyFrame;
  final connectorFrame:SceneArtifactPlace->AssemblyFrame;
  /** A part's design extent in its own frame, metres: the box its collision pieces span. */
  final partBounds:String-> {minimum:Array<Float>, maximum:Array<Float>};
  final metres:Float;
  final patterns:Array<SceneArtifactPrintedPattern>;
  public var trigger:Null<String->Void> = null;
  final views = new Map<String, Array<CalibrationView>>();
  final extrinsics = new Map<String, Transform3>();
  /** Measured world frames of parts and of registered targets' places. */
  final measuredParts = new Map<String, AssemblyFrame>();
  final registeredPlaces = new Map<String, AssemblyFrame>();
  /** The most recent registration of each target, in the world. */
  public final targets = new Map<String, AssemblyFrame>();

  public function new(robot:AssemblyRobot,
      linkPose:Int->Transform3,
      partFrame:String->AssemblyFrame,
      connectorFrame:SceneArtifactPlace->AssemblyFrame,
      partBounds:String-> {minimum:Array<Float>, maximum:Array<Float>},
      metres:Float,
      patterns:Array<SceneArtifactPrintedPattern>) {
    this.robot = robot;
    this.linkPose = linkPose;
    this.partFrame = partFrame;
    this.connectorFrame = connectorFrame;
    this.partBounds = partBounds;
    this.metres = metres;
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
    var view = step.look;
    if (view == null) throw "Camera step has no view";
    return step.kind == "solveCamera" ? new SolveCameraSkill(this, view) : new LookSkill(this, view);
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
    var colour = [
      for (item in robot.blueprint.externalSensorLayout()) if (item.id == camera + "/" + COLOR) item
    ];
    if (colour.length != 1) throw 'The robot has no camera "$camera"';
    return colour[0];
  }

  @:allow(processkit.session.LookSkill)
  function latest(stream:String):Null<SensorFrame> {
    for (frame in robot.robot.streams().latestFrames()) if (frame.sensorId == stream) return frame;
    return null;
  }

  /** Registers the target in one colour frame: its pose in the camera, or a failure. */
  @:allow(processkit.session.LookSkill)
  function register(view:SceneArtifactLook, colour:SensorFrame):Dynamic {
    var mount = sensor(view.camera);
    var k = mount.camera;
    if (k == null) throw 'Camera "${view.camera}" has no intrinsics';
    var image = colour.image;
    if (image == null || image.encoding != "rgb8") throw 'Camera "${view.camera}" sent no colour image';
    var model = new CameraModel(k.width, k.height, k.fx, k.fy, k.cx, k.cy);
    var target = partFrame(view.target);
    var targetInverse = AssemblyFrames.inverse(target);
    var layout:Array<MarkerCorners> = [];
    var dictionary = -1;
    var markers = view.markers;
    if (markers == null) throw 'Look view on "${view.camera}" has no markers';
    for (marker in markers) {
      var printed = [for (pattern in patterns) if (pattern.occurrence == marker && pattern.marker != null) pattern][0];
      var printedMarker = printed.marker;
      if (printedMarker == null) throw 'Marker "$marker" is not printed';
      if (dictionary >= 0 && dictionary != printedMarker.dictionary) throw "A target's markers share one dictionary";
      dictionary = printedMarker.dictionary;
      // The target's own layout is design geometry: each marker's pattern frame in the target's frame.
      var face = AssemblyFrames.compose(AssemblyFrames.compose(targetInverse, partFrame(marker)),
        {
          x: printed.position[0] * metres,
          y: printed.position[1] * metres,
          z: printed.position[2] * metres,
          qx: printed.rotation[0],
          qy: printed.rotation[1],
          qz: printed.rotation[2],
          qw: printed.rotation[3]
        });
      layout.push(MarkerLayoutRegistration.squareCorners(printedMarker.id, transform(face), printed.widthMm * metres));
    }
    var detector = new MarkerDetector(dictionary);
    // The detector's own per-marker poses are not used; the layout registration solves all corners together.
    var seen = detector.detect(new ImageView(k.width, k.height, k.width * 3, 1, image.bytes()), model, 0.02);
    detector.dispose();
    var registration = MarkerLayoutRegistration.register(model,
      layout,
      seen,
      Math.min(MINIMUM_MARKERS, layout.length).toInt());
    if (registration == null)
      return new PerceptionFailure('camera "${view.camera}" saw ${seen.length} markers, too few of target "${view.target}"');
    if (registration.rmsPixels > REGISTRATION_RMS_PIXELS)
      return new PerceptionFailure('target "${view.target}" registers ${registration.rmsPixels} px off its markers');
    return registration;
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
    var list = views.get(view.camera);
    if (list == null || list.length < 3)
      return new PerceptionFailure('camera "${view.camera}" has ${list == null ? 0 : list.length} calibration views, not three');
    var k = sensor(view.camera).camera;
    if (k == null) throw "Calibration camera has no intrinsics";
    var points:Array<{x:Float, y:Float, z:Float}> = [],
      pixels:Array<{x:Float, y:Float}> = [],
      indices:Array<Int> = [];
    for (index in 0...list.length) for (corner in 0...list[index].objectPoints.length) {
      points.push(list[index].objectPoints[corner]);
      pixels.push(list[index].imagePoints[corner]);
      indices.push(index);
    }
    var solution = HandEye.refine(new CameraModel(k.width, k.height, k.fx, k.fy, k.cx, k.cy),
      [for (item in list) item.link],
      [for (item in list) item.cameraTTarget],
      points,
      pixels,
      indices);
    if (solution.translationSpread > CALIBRATION_SPREAD_M || solution.rotationSpread > CALIBRATION_SPREAD_RAD)
      return new PerceptionFailure('camera "${view.camera}" calibration views disagree by ${solution.translationSpread * 1000} mm and '
        + '${solution.rotationSpread} rad');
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
    var extrinsic = extrinsics.get(view.camera);
    if (extrinsic == null) return new PerceptionFailure('camera "${view.camera}" measures before its calibration');
    var k = sensor(view.camera).camera;
    var image = depth.image;
    if (k == null || image == null || image.encoding != "depth32f")
      throw 'Camera "${view.camera}" sent no depth image';
    var registered = frame(link.compose(extrinsic).compose(cameraTTarget));
    targets.set(view.target, registered);
    var designTarget = AssemblyFrames.inverse(partFrame(view.target));
    var intrinsics = new PinholeCameraIntrinsics(k.fx, k.fy, k.cx, k.cy);
    var pixels = image.bytes();
    var targetTCamera = cameraTTarget.inverse();
    var sites = view.sites;
    if (sites == null) throw 'Look view on "${view.camera}" has no measurement sites';
    for (site in sites) {
      // The place in the target's frame is design geometry; the registration puts it in the world.
      var place = AssemblyFrames.compose(designTarget, placeFrame(site.at));
      registeredPlaces.set(key(site.at), AssemblyFrames.compose(registered, place));
      // The search volume stands on the place, centred over it.
      var size = [for (value in site.regionMm) value * 0.001];
      var region = AssemblyFrames.compose(place, AssemblyFrames.translation(0, 0, size[2] / 2));
      var top = BoxTopMeasurement.measure(pixels,
        k.width,
        k.height,
        intrinsics,
        transform(region).inverse().compose(targetTCamera),
        new Vec3(size[0] / 2, size[1] / 2, size[2] / 2),
        FLOOR_CLEARANCE_M,
        FACE_BAND_M,
        MINIMUM_FACE_POINTS,
        Math.POSITIVE_INFINITY);
      var part = site.part;
      if (part == null) {
        if (top != null) return new PerceptionFailure('place ${site.at.occurrence} is not empty', false, true);
        continue;
      }
      if (top == null) return new PerceptionFailure('no part at ${site.at.occurrence}', true);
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
  function partInRegion(top:BoxTop, part:String, halfHeight:Float):AssemblyFrame {
    var bounds = partBounds(part);
    var longAlongY = bounds.maximum[1] - bounds.minimum[1] > bounds.maximum[0] - bounds.minimum[0];
    var yaw = top.yaw - (longAlongY ? Math.PI / 2 : 0.0);
    // A square's equivalent faces differ by a quarter turn. Choose the
    // equivalent orientation nearest the pocket's axes.
    var square = Math.abs((bounds.maximum[1] - bounds.minimum[1]) - (bounds.maximum[0] - bounds.minimum[0])) < 1e-6;
    if (square) {
      while (yaw > Math.PI / 4) yaw -= Math.PI / 2;
      while (yaw <= -Math.PI / 4) yaw += Math.PI / 2;
    }
    while (yaw > Math.PI / 2) yaw -= Math.PI;
    while (yaw <= -Math.PI / 2) yaw += Math.PI;
    // The part's origin is where its face stands its height below: the top of its bounds.
    var height = bounds.maximum[2];
    var s = Math.sin(yaw / 2), c = Math.cos(yaw / 2);
    return {x: top.x, y: top.y, z: top.height - height, qx: 0, qy: 0, qz: s, qw: c};
  }

  function placeFrame(at:SceneArtifactPlace):AssemblyFrame {
    var connector = connectorFrame(at);
    return AssemblyFrames.compose(partFrame(at.occurrence),
      {
        x: connector.x * metres,
        y: connector.y * metres,
        z: connector.z * metres,
        qx: connector.qx,
        qy: connector.qy,
        qz: connector.qz,
        qw: connector.qw
      });
  }

  static function key(at:SceneArtifactPlace):String return at.occurrence + "#" + at.connector;

  static function transform(frame:AssemblyFrame):Transform3 return AssemblyFrames.toTransform(frame);

  static function frame(value:Transform3):AssemblyFrame return AssemblyFrames.fromTransform(value);
}

/** Triggers the camera, waits for the colour and depth pair, then calibrates or measures from it. */
class LookSkill implements Skill {
  final perception:MissionPerception;
  final view:SceneArtifactLook;
  final lifecycle = new SkillLifecycle();
  var colourBefore:Int64 = Int64.ofInt(-1);
  var depthBefore:Int64 = Int64.ofInt(-1);
  var triggeredAtNs:Int64 = Int64.ofInt(0);
  var sourceClockId:String = "";
  var link:Transform3 = Transform3.identity();
  var elapsed = 0.0;
  public var failure(default, null):Null<PerceptionFailure> = null;

  public function new(perception:MissionPerception, view:SceneArtifactLook) {
    this.perception = perception;
    this.view = view;
  }

  public function start():Void {
    elapsed = 0.0;
    failure = null;
    lifecycle.begin();
    var trigger = perception.trigger;
    if (trigger == null) {
      fail(new PerceptionFailure('camera "${view.camera}" has no trigger'));
      return;
    }
    var snapshot = @:privateAccess perception.robot.robot.snapshot();
    triggeredAtNs = snapshot.sourceTimestampNs;
    sourceClockId = snapshot.sourceClockId;
    var colour = perception.latest(view.camera + "/" + MissionPerception.COLOR);
    var depth = perception.latest(view.camera + "/" + MissionPerception.DEPTH);
    colourBefore = colour == null ? Int64.ofInt(-1) : colour.sequence;
    depthBefore = depth == null ? Int64.ofInt(-1) : depth.sequence;
    // The arm holds still for the exposure, so the mount link's pose now is its pose in the frame.
    @:privateAccess link = perception.linkPose(perception.sensor(view.camera).link);
    trigger(view.camera);
  }

  public function update(_snapshot:RobotSnapshot, durationSeconds:Float):SkillStatus {
    if (!lifecycle.isRunning()) return lifecycle.status();
    var colour = perception.latest(view.camera + "/" + MissionPerception.COLOR);
    var depth = perception.latest(view.camera + "/" + MissionPerception.DEPTH);
    if (colour != null && depth != null && Int64.compare(colour.sequence, colourBefore) > 0
      && Int64.compare(depth.sequence, depthBefore) > 0 && Int64.compare(colour.sequence, depth.sequence) == 0
      && colour.sourceClockId == sourceClockId && depth.sourceClockId == sourceClockId
      && Int64.compare(colour.sourceTimestampNs, depth.sourceTimestampNs) == 0
      && Int64.compare(colour.sourceTimestampNs, triggeredAtNs) >= 0) {
      var registered:Dynamic = perception.register(view, colour);
      if ((registered is PerceptionFailure)) {
        fail(cast(registered, PerceptionFailure));
        return lifecycle.status();
      }
      var registration = (cast registered:MarkerRegistration);
      var cameraTTarget = registration.cameraTTarget;
      if (view.purpose == "calibrate") {
        perception.addCalibrationView(view, link, registration);
        lifecycle.succeed('camera "${view.camera}" saw target "${view.target}" for calibration');
      } else {
        var measured = perception.measure(view, link, cameraTTarget, depth);
        if (measured != null) fail(measured);
        else lifecycle.succeed('camera "${view.camera}" measured target "${view.target}"');
      }
      return lifecycle.status();
    }
    elapsed += durationSeconds;
    if (elapsed >= MissionPerception.FRAME_TIMEOUT_SECONDS)
      fail(new PerceptionFailure('camera "${view.camera}" sent no frame within ${MissionPerception.FRAME_TIMEOUT_SECONDS} s'));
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
  final perception:MissionPerception;
  final view:SceneArtifactLook;
  final lifecycle = new SkillLifecycle();
  public var failure(default, null):Null<PerceptionFailure> = null;

  public function new(perception:MissionPerception, view:SceneArtifactLook) {
    this.perception = perception;
    this.view = view;
  }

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
