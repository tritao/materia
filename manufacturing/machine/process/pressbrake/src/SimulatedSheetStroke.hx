package materia.machine.process.pressbrake;

import materia.cad.modeling.Location;
import materia.cad.sheetmetal.Sheet;
import materia.cad.sheetmetal.process.ProcessTooling;
import materia.machine.pressbrake.planning.BendOrientation;
import materia.machine.pressbrake.planning.ManufacturedSheetMotion;
import materia.machine.pressbrake.planning.PressStationGeometry;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.material.sheetmetal.SheetDiagnosis;
import materia.process.pressbrake.BendFollowTarget;
import materia.process.pressbrake.PressBrakeDevice.PressBrakeFeedback;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Measured displacement from the installed contact pose, in world metres and radians. */
struct SheetRegistrationError {
  public final wall:Int;
  public final displacement:Vec3;
  public final angle:Float;
}

private enum SheetStrokePhase {
  WaitingForContact;
  HeldByPress;
  Released;
}

/** Installed tooling, orientation and press carrier for one physical bend stroke. */
typedef SimulatedStrokeBend = {
  bend:Int,
  tooling:ProcessTooling,
  station:PressStationGeometry,
  orientation:BendOrientation,
  worldFromPress:Transform3,
  baseFromWorld:Transform3,
  carrier:PressCarrier
}

/** Initial robot grip and measured TCP-to-grip offset for a bend stroke. */
typedef SimulatedStrokeGrip = {
  grip:SheetGrip,
  gripFromTcp:Transform3
}

/** Allowed wall-registration displacement (m) and angle (rad) at punch contact. */
typedef SimulatedStrokeRegistration = {
  distance:Float,
  angle:Float
}

/** One physical stroke and its robot target share measured depth and the same manufactured sheet motion. */
class SimulatedSheetStroke implements BendFollowTarget {
  public private(set) var releasedAngle:Null<Float> = null;
  public private(set) var contactRamPositionMm:Null<Float> = null;
  public private(set) var deepestDepthMm:Null<Float> = null;
  public private(set) var loadedAngleBeforeRelease:Null<Float> = null;
  final source:Sheet;
  final tooling:ProcessTooling;
  final station:PressStationGeometry;
  final orientation:BendOrientation;
  final worldFromPress:Transform3;
  final baseFromWorld:Transform3;
  final carrier:PressCarrier;
  final registrationDistance:Float;
  final registrationAngle:Float;
  final motion:ManufacturedSheetMotion;
  var grip:SheetGrip;
  var gripFromTcp:Transform3;
  var phase:SheetStrokePhase = WaitingForContact;

  /** Placements and registration limits use SI; tooling and measured ram travel use millimetres. */
  public function new(source:Sheet,
      final stock:SimulatedSheet,
      bendSpec:SimulatedStrokeBend,
      gripSpec:SimulatedStrokeGrip,
      registration:SimulatedStrokeRegistration) {
    if (source == null || stock == null || bendSpec.tooling == null || bendSpec.station == null
      || bendSpec.orientation == null || gripSpec.grip == null || bendSpec.carrier == null) {
      throw SheetDiagnosis("press.sheet-stroke-binding",
        "Physical bending needs stock, installed tools, explicit frames and a press carrier");
    }
    for (value in [registration.distance, registration.angle]) {
      if (!Math.isFinite(value) || value <= 0)
        throw SheetDiagnosis("press.sheet-registration-limit", "Registration limits must be finite and positive");
    }
    tooling = bendSpec.tooling;
    station = bendSpec.station;
    orientation = bendSpec.orientation;
    worldFromPress = bendSpec.worldFromPress;
    baseFromWorld = bendSpec.baseFromWorld;
    carrier = bendSpec.carrier;
    grip = gripSpec.grip;
    gripFromTcp = gripSpec.gripFromTcp;
    registrationDistance = registration.distance;
    registrationAngle = registration.angle;
    this.source = source.copy();
    motion = ManufacturedSheetMotion(this.source, stock.state(), bendSpec.bend, tooling, station, orientation);
    this.source.wall(grip.wall);
  }

  /** Called before physics. `toolContact` comes from measured contact, `loading` from the robot's active stroke request. */
  public function update(feedback:PressBrakeFeedback, loading:Bool, toolContact:Bool):Void {
    if (feedback == null || !Math.isFinite(feedback.ramPositionMm))
      throw SheetDiagnosis("press.sheet-ram-feedback", "Physical bending needs finite measured ram travel");
    if (feedback.alarm || phase == Released) return;
    final depth = depthAt(feedback.ramPositionMm);
    if (phase == WaitingForContact) {
      if (!loading || !toolContact || depth < motion.contactDepth) return;
      checkRegistration();
      stock.beginStroke(motion.bend, tooling, station, orientation, worldFromPress, carrier);
      contactRamPositionMm = feedback.ramPositionMm;
      phase = HeldByPress;
    }
    if (loading) {
      // Ram settling can separate the punch again after first contact. Until it
      // returns, the sheet stays at contact; there is no negative forming stroke.
      stock.driveAtDepth(Math.max(motion.contactDepth, depth));
      final deepest = deepestDepthMm;
      deepestDepthMm = deepest == null ? depth : Math.max(deepest, depth);
    } else if (feedback.decompressed) {
      loadedAngleBeforeRelease = stock.measuredAngle(motion.bend);
      releasedAngle = stock.release();
      phase = Released;
    }
  }

  /** Change only the observed material grip while the press still owns the unchanged stock root. */
  public function regrip(next:SheetGrip, measuredGripFromTcp:Transform3):Void {
    if (!heldByPress() || next == null)
      throw SheetDiagnosis("press.clamp-regrip", "A material grip change requires confirmed press ownership");
    source.wall(next.wall);
    grip = next;
    gripFromTcp = measuredGripFromTcp;
  }

  /** Authored identity of the physical stroke, for progress and released-angle reporting. */
  public function bendId():Int return motion.bend;

  public function nominalContactRamPositionMm():Float return station.ramTravel(motion.contactDepth);

  /** Motion ownership stays with the press through bottom and measured decompression. */
  public function heldByPress():Bool return phase == HeldByPress;

  public function released():Bool return phase == Released;

  /** Canonical material grip before loading; the live tool offset is applied separately. */
  public function contactGripPose():Transform3 return PressBendFollowTarget.atPose(source,
    motion.atDepth(motion.contactDepth),
    grip,
    baseFromWorld.compose(worldFromPress),
    Transform3.identity());

  public function atRamPosition(ramPositionMm:Float):Transform3 {
    if (!Math.isFinite(ramPositionMm))
      throw SheetDiagnosis("press.sheet-ram-feedback", "Physical bending needs finite measured ram travel");
    // A PLC may acknowledge clamp within its position tolerance before actual tool contact.
    // Free stock keeps its registered contact pose until measured contact transfers ownership.
    final pose = motion.atDepth(phase == WaitingForContact ? motion.contactDepth
      : Math.max(motion.contactDepth, depthAt(ramPositionMm)));
    return PressBendFollowTarget.atPose(source, pose, grip, baseFromWorld.compose(worldFromPress), gripFromTcp);
  }

  /** The measured root and actual released angles remain valid while rebuilt child handles settle. */
  public function releasedGripPose():Transform3 {
    if (phase != Released) throw SheetDiagnosis("press.sheet-release-pose", "Stock has not physically released");
    final evaluation = source.evaluate(stock.state());
    final root = source.walls()[0].id;
    final worldFromSheet = stock.wallFrame(root).compose(transform(evaluation.wall(root)).inverse());
    return baseFromWorld.compose(worldFromSheet)
      .compose(transform(evaluation.wall(grip.wall)))
      .compose(transform(grip.localFrame(source)))
      .compose(gripFromTcp);
  }

  public function registrationErrors():Array<SheetRegistrationError> {
    final contact = motion.atDepth(motion.contactDepth);
    final errors:Array<SheetRegistrationError> = [];
    for (wall in source.walls()) {
      final expected = worldFromPress.compose(transform(contact.wall(wall.id)));
      final measured = stock.wallFrame(wall.id);
      errors.push(SheetRegistrationError(wall: wall.id,
        displacement: measured.translation().sub(expected.translation()),
        angle: expected.rotation().angularDistance(measured.rotation())));
    }
    return errors;
  }

  function checkRegistration():Void {
    for (error in registrationErrors()) {
      final distance = error.displacement.norm();
      if (distance > registrationDistance || error.angle > registrationAngle) {
        throw SheetDiagnosis("press.sheet-registration",
          'Measured wall registration differs by $distance m/${error.angle} rad',
          ["wall:" + error.wall]);
      }
    }
  }

  function depthAt(ramPositionMm:Float):Float {
    var depth = ramPositionMm - (station.openTipHeight - station.dieTopHeight);
    if (Math.abs(depth - motion.contactDepth) <= 1e-9) depth = motion.contactDepth;
    if (Math.abs(depth - motion.limitDepth) <= 1e-9) depth = motion.limitDepth;
    return depth;
  }

  static function transform(location:Location):Transform3 {
    final plane = location.plane;
    final p = plane.origin;
    final x = plane.xDirection;
    final y = plane.yDirection;
    final z = plane.normal;
    return Transform3.from(Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
