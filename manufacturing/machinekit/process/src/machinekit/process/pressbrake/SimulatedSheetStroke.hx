package machinekit.process.pressbrake;

import cadkit.modeling.Location;
import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.process.ProcessTooling;
import machinekit.pressbrake.planning.BendOrientation;
import machinekit.pressbrake.planning.ManufacturedSheetMotion;
import machinekit.pressbrake.planning.PressStationGeometry;
import machinekit.pressbrake.planning.SheetGrip;
import materialkit.sheetmetal.SheetDiagnosis;
import processkit.pressbrake.BendFollowTarget;
import processkit.pressbrake.PressBrakeDevice.PressBrakeFeedback;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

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

/** One physical stroke and its robot target share measured depth and the same manufactured sheet motion. */
class SimulatedSheetStroke implements BendFollowTarget {
  public private(set) var releasedAngle:Null<Float> = null;
  public private(set) var contactRamPositionMm:Null<Float> = null;
  public private(set) var deepestDepthMm:Null<Float> = null;
  public private(set) var loadedAngleBeforeRelease:Null<Float> = null;
  final source:Sheet;
  final stock:SimulatedSheet;
  final motion:ManufacturedSheetMotion;
  final tooling:ProcessTooling;
  final station:PressStationGeometry;
  final orientation:BendOrientation;
  final worldFromPress:Transform3;
  final baseFromWorld:Transform3;
  final carrier:PressCarrier;
  var grip:SheetGrip;
  var gripFromTcp:Transform3;
  final registrationDistance:Float;
  final registrationAngle:Float;
  var phase:SheetStrokePhase = WaitingForContact;

  /** Placements and registration limits use SI; tooling and measured ram travel use millimetres. */
  public function new(source:Sheet,
      stock:SimulatedSheet,
      bend:Int,
      tooling:ProcessTooling,
      station:PressStationGeometry,
      orientation:BendOrientation,
      worldFromPress:Transform3,
      baseFromWorld:Transform3,
      carrier:PressCarrier,
      grip:SheetGrip,
      gripFromTcp:Transform3,
      registrationDistance:Float,
      registrationAngle:Float) {
    if (source == null || stock == null || tooling == null || station == null || orientation == null || grip == null
      || carrier == null) {
      throw new SheetDiagnosis("press.sheet-stroke-binding",
        "Physical bending needs stock, installed tools, explicit frames and a press carrier");
    }
    for (value in [registrationDistance, registrationAngle]) {
      if (!Math.isFinite(value) || value <= 0)
        throw new SheetDiagnosis("press.sheet-registration-limit", "Registration limits must be finite and positive");
    }
    this.source = source.copy();
    this.stock = stock;
    this.tooling = tooling;
    this.station = station;
    this.orientation = orientation;
    this.worldFromPress = worldFromPress;
    this.baseFromWorld = baseFromWorld;
    this.carrier = carrier;
    this.grip = grip;
    this.gripFromTcp = gripFromTcp;
    this.registrationDistance = registrationDistance;
    this.registrationAngle = registrationAngle;
    motion = new ManufacturedSheetMotion(this.source, stock.state(), bend, tooling, station, orientation);
    this.source.wall(grip.wall);
  }

  /** Called before physics. `toolContact` comes from measured contact, `loading` from the robot's active stroke request. */
  public function update(feedback:PressBrakeFeedback, loading:Bool, toolContact:Bool):Void {
    if (feedback == null || !Math.isFinite(feedback.ramPositionMm))
      throw new SheetDiagnosis("press.sheet-ram-feedback", "Physical bending needs finite measured ram travel");
    if (feedback.alarm || phase == Released) return;
    var depth = depthAt(feedback.ramPositionMm);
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
      var deepest = deepestDepthMm;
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
      throw new SheetDiagnosis("press.clamp-regrip", "A material grip change requires confirmed press ownership");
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
      throw new SheetDiagnosis("press.sheet-ram-feedback", "Physical bending needs finite measured ram travel");
    // A PLC may acknowledge clamp within its position tolerance before actual tool contact.
    // Free stock keeps its registered contact pose until measured contact transfers ownership.
    var pose = motion.atDepth(phase == WaitingForContact ? motion.contactDepth
      : Math.max(motion.contactDepth, depthAt(ramPositionMm)));
    return PressBendFollowTarget.atPose(source, pose, grip, baseFromWorld.compose(worldFromPress), gripFromTcp);
  }

  /** The measured root and actual released angles remain valid while rebuilt child handles settle. */
  public function releasedGripPose():Transform3 {
    if (phase != Released) throw new SheetDiagnosis("press.sheet-release-pose", "Stock has not physically released");
    var evaluation = source.evaluate(stock.state()), root = source.walls()[0].id;
    var worldFromSheet = stock.wallFrame(root).compose(transform(evaluation.wall(root)).inverse());
    return baseFromWorld.compose(worldFromSheet)
      .compose(transform(evaluation.wall(grip.wall)))
      .compose(transform(grip.localFrame(source)))
      .compose(gripFromTcp);
  }

  public function registrationErrors():Array<SheetRegistrationError> {
    var contact = motion.atDepth(motion.contactDepth);
    var errors:Array<SheetRegistrationError> = [];
    for (wall in source.walls()) {
      var expected = worldFromPress.compose(transform(contact.wall(wall.id)));
      var measured = stock.wallFrame(wall.id);
      errors.push(new SheetRegistrationError(wall: wall.id,
        displacement: measured.translation().sub(expected.translation()),
        angle: expected.rotation().angularDistance(measured.rotation())));
    }
    return errors;
  }

  function checkRegistration():Void {
    for (error in registrationErrors()) {
      var distance = error.displacement.norm();
      if (distance > registrationDistance || error.angle > registrationAngle) {
        throw new SheetDiagnosis("press.sheet-registration",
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
    var plane = location.plane, p = plane.origin, x = plane.xDirection, y = plane.yDirection, z = plane.normal;
    return Transform3.from(new Vec3(p.x * 0.001, p.y * 0.001, p.z * 0.001),
      Quat.fromColumnMajorMatrix([x.x, x.y, x.z, y.x, y.y, y.z, z.x, z.y, z.z]));
  }
}
