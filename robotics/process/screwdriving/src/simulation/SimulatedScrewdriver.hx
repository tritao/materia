package materia.process.screwdriving.simulation;

import NativeKitSim;
import nativekit.sim.SimObject;
import materia.process.screwdriving.ScrewdriverFeedback;
import materia.process.screwdriving.ScrewdriverProcessDevice;
import materia.process.screwdriving.ScrewdriverReading;
import materia.process.screwdriving.ScrewdriverSensor;
import materia.process.screwdriving.TighteningModel;
import materia.process.screwdriving.TighteningModel.TighteningInput;
import materia.process.screwdriving.TighteningProgram;
import materia.process.screwdriving.ScrewdriverProcessDevice.ScrewdriverChannelNames;
import materia.process.screwdriving.TighteningModel.TighteningJoint;
import materia.robot.runtime.RobotRuntime;
import materia.robot.simulation.SimulatedSuctionTool;
import materia.robot.simulation.Simulation;
import materia.robot.simulation.SimulationObjectFixture;
import materia.robot.simulation.SimulationStepObserver;
import materia.robot.tool.ScrewdriverContract;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.Int64;

/** Starting head/socket frame (+Z into the screw), body pose and lead-in point, following the live work in metres. */
struct ScrewdriverWorkState {
  public final head:Transform3;
  public final screwPose:Transform3;
  public final engagementPoint:Array<Float>;
  public final hole:Array<Float>;
  public final direction:Array<Float>;
  public final damagedLeadIn:Bool;
}
/** A qualified slot binds one identified screw and a live work frame, not a proximity guess. */
typedef ScrewdriverSetup = {
  var program:TighteningProgram;
  var joint:TighteningJoint;
  var screw:Null<SimObject>;
  var work:() -> ScrewdriverWorkState;
  /** +1 for right-hand tightening, -1 for left-hand. */
  var hand:Float;
  /** On successful release, retain the actual seated body on its identified threaded member. */
  @:optional var fixture:SimulationObjectFixture;
  /** CAD member under this head, when it is a free dynamic part. Final preload retains it on the fixture. */
  @:optional var clamped:SimObject;
  /** Exact CAD connection; required when a released joint can be continued. */
  @:optional var connection:{fastening:String, member:String, face:String};
  @:optional var retightening:Bool;
  /** Selects the solver-coupled screw body instead of the process-model pose. */
  @:optional var physicalThread:Bool;
  /** CAD thread lead, distinct from the qualified feed-stroke model, in millimetres per revolution. */
  @:optional var threadLeadMm:Float;
  /** Explicit simulation force cap for the solver-coupled physical thread slide, in newtons. */
  @:optional var physicalThreadMaxForceN:Float;
  /** Axial stiffness of the engaged thread, in N/m. */
  @:optional var physicalThreadStiffnessNPerM:Float;
  /** The arm owns axial search, engagement or recovery motion; lock the compliant feed slide. */
  @:optional var armOwnsAxialMotion:Null<() -> Bool>;
};

/**
 * How the bit carries the identified screw. Exactly one body path owns the screw at a time, and the
 * topology changes only between physics ticks.
 */
private enum ScrewCarriage {
  Empty;
  /** Held by vacuum on the bit link; the process model places it while it is driven. */
  Suction(screw:SimObject);
  /** A rigid physical joint to the bit link while the arm owns axial motion, so contact loads the feed and arm. */
  Welded(screw:SimObject, joint:nksim_joint);
  /** On a helical joint in its threaded member, turned through the socket: the solver carries run-down. */
  Threaded(screw:SimObject, joint:nksim_joint);
  /**
   * Seated after a physical run-down: retained on its member at the measured seat, still in the socket. The
   * process model turns the final angle, so the frictionless thread never carries the clamp load.
   */
  Seated(screw:SimObject);
  /**
   * Held by the thread start on its threaded member (the process model's anchor), turned there by the process model
   * through the socket. Its contacts with the work are the member's, not tool load.
   */
  Engaged(screw:SimObject);
}

private typedef RetainedEngagement = {
  var fastening:String;
  var member:String;
  var face:String;
  var screw:SimObject;
  var hand:Float;
  var model:TighteningModel;
  var anchor:Transform3;
  var bodyToHead:Transform3;
  var leadInHead:Vec3;
  var fixture:SimulationObjectFixture;
};

/** Robot link, joints and bit geometry where a `SimulatedScrewdriver` is mounted. */
typedef SimulatedScrewdriverMount = {
  robotIndex:Int,
  linkIndex:Int,
  feedJoint:Int,
  spindleJoint:Int,
  tipPosition:Array<Float>,
  axis:Array<Float>,
  spindleAxisAlignment:Float
};

/** Mechanical ratings and inertia for a `SimulatedScrewdriver`. */
typedef SimulatedScrewdriverRatings = {
  strokeLimitMm:Float,
  maxSpeed:Float,
  maxTorque:Float,
  springRate:Float,
  spindleInertia:Float,
  feedMass:Float
};

/** Deterministic screw process on a compliant tool; only its two tool joints are driven. */
class SimulatedScrewdriver implements SimulationStepObserver implements ScrewdriverFeedback {
  public final robotIndex:Int;
  final linkIndex:Int;
  public final feedJoint:Int;
  public final spindleJoint:Int;
  final strokeLimitMm:Float;
  final maxSpeed:Float;
  final maxTorque:Float;
  final springRate:Float;
  public final holding:SimulatedSuctionTool;
  public private(set) var model:Null<TighteningModel> = null;
  public var supply:Null<SimulationScrewdriverSupply> = null;
  /** Everything the spindle turns, about its axis (kg m^2). */
  final spindleInertia:Float;
  /** Everything the feed slide carries (kg). */
  final feedMass:Float;
  final tipPosition:Array<Float>;
  final axis:Array<Float>;
  /** Signed alignment of positive spindle rotation with the screwdriver's +Z axis. */
  final spindleAxisAlignment:Float;
  final setups:Map<Int, ScrewdriverSetup> = Map();
  var selected:Null<ScrewdriverSetup> = null;
  var lastTime:Null<Int64> = null;
  var sequence = 0;
  var angle = 0.0;
  var reversed = false;
  var reverseTargetAngle = 0.0;
  var origin = 0.0;
  var activeSlot = 0;
  var lastStart = false;
  var observed:ScrewdriverReading;
  /** Starting body relative to the live socket frame, after physical lead-in contact. */
  var anchoredBody:Null<Transform3> = null;
  final retained:Array<RetainedEngagement> = [];
  var pendingEngagement:Null<RetainedEngagement> = null;
  var carriage:ScrewCarriage = Empty;
  /** Time into the current stall window of a run-down on a physical thread (s), and the angle it opened at. */
  var stallSeconds = 0.0;
  var stallAngle = 0.0;
  static inline final STALL_SECONDS:Float = 0.1;
  /** A driven run-down that averages less than this share of its programmed speed over a window has stopped. */
  static inline final STALL_SPEED_SHARE:Float = 0.01;

  public function new(public final simulation:Simulation,
      public final runtime:RobotRuntime,
      mount:SimulatedScrewdriverMount,
      public final channels:ScrewdriverChannelNames,
      public final sensorId:String,
      ratings:SimulatedScrewdriverRatings) {
    if (simulation == null || runtime == null || mount == null || channels == null || sensorId == null
      || ratings == null || mount.robotIndex < 0 || mount.linkIndex < 0 || mount.feedJoint < 0
      || mount.spindleJoint < 0 || mount.feedJoint == mount.spindleJoint || mount.tipPosition == null
      || mount.tipPosition.length != 3 || mount.axis == null || mount.axis.length != 3) {
      throw "Simulated screwdriver needs its mounted tool, joints, channels and sensor";
    }
    for (value in [
      ratings.strokeLimitMm,
      ratings.maxSpeed,
      ratings.maxTorque,
      ratings.springRate,
      ratings.spindleInertia,
      ratings.feedMass
    ]) {
      if (!Math.isFinite(value)
        || value <= 0) {
        throw "Simulated screwdriver needs positive finite ratings and spindle inertia";
      }
    }
    final norm = Math.sqrt(mount.axis[0] * mount.axis[0] + mount.axis[1] * mount.axis[1]
      + mount.axis[2] * mount.axis[2]);
    if (!Math.isFinite(norm) || norm <= 0) throw "Simulated screwdriver needs a finite tool axis";
    if (!Math.isFinite(mount.spindleAxisAlignment) || Math.abs(mount.spindleAxisAlignment)
      > 1.0 + 1e-8) {
      throw "Simulated screwdriver needs a finite spindle-axis alignment";
    }
    robotIndex = mount.robotIndex;
    linkIndex = mount.linkIndex;
    feedJoint = mount.feedJoint;
    spindleJoint = mount.spindleJoint;
    strokeLimitMm = ratings.strokeLimitMm;
    maxSpeed = ratings.maxSpeed;
    maxTorque = ratings.maxTorque;
    springRate = ratings.springRate;
    tipPosition = mount.tipPosition.copy();
    spindleInertia = ratings.spindleInertia;
    feedMass = ratings.feedMass;
    axis = [for (value in mount.axis) value / norm];
    spindleAxisAlignment = Math.max(-1, Math.min(1, mount.spindleAxisAlignment));
    holding = SimulatedSuctionTool(simulation, runtime, robotIndex, linkIndex, null, [], {sealedKpa: 80.0});
    observed = ScrewdriverSensor.idle();
  }
  public function configure(slot:Int,
      setup:ScrewdriverSetup):Null<materia.process.screwdriving.ScrewPlan.ScrewFinalContact> {
    if (slot <= 0 || setup == null || setup.program == null || setup.joint == null || setup.work == null || (setup.hand
      != 1 && setup.hand != -1)) {
      throw "Screwdriver slot needs an identified screw, live frame and qualified program";
    }
    if (lastStart) throw "Cannot configure a screwdriver while its start output is on";
    if (threadedScrew() != null && threadedScrew()
      != setup.screw) {
      throw "Cannot replace the qualified screw while its physical thread slide is attached";
    }
    final settings = setup.program.settings;
    if (settings.runDownSpeed > maxSpeed || settings.finalSpeed > maxSpeed
      || settings.finalTorqueLimit > maxTorque || settings.maximumStroke > strokeLimitMm || setup.joint.springRate
      != springRate) {
      throw "Screwdriver program exceeds its capacity, stroke or spring rating";
    }
    TighteningModel(setup.program, setup.joint);
    if (carried() != null && carried() != setup.screw) throw "Qualified slot does not describe the held screw";
    final connection = setup.connection;
    if (setup.clamped != null
      && (setup.fixture == null || setup.clamped == setup.screw
      || setup.clamped.motion != nativekit.sim.MotionType.Dynamic)) {
      throw "A clamped member needs its own dynamic body and identified threaded fixture";
    }
    if (setup.physicalThread == true) {
      requiredPositive(setup.threadLeadMm, "Physical screw engagement needs a positive CAD thread lead");
      requiredPositive(setup.physicalThreadMaxForceN,
        "Physical screw engagement needs an explicit positive axial force cap");
      requiredPositive(setup.physicalThreadStiffnessNPerM,
        "Physical screw engagement needs an explicit positive thread stiffness");
      if (setup.screw == null || setup.fixture == null
        || connection == null) {
        throw "Physical screw engagement needs its identified screw and retained fixture";
      }
    }
    if (setup.physicalThread == true && Math.abs(Math.abs(spindleAxisAlignment) - 1.0)
      > 1e-6) {
      throw "Physical screw engagement requires the spindle axis to be collinear with the tool thread axis";
    }
    if (setup.fixture != null || setup.retightening == true) {
      if (connection == null || connection.fastening == null || connection.fastening == "" || connection.member
        == null || connection.member == "" || connection.face == null || connection.face
        == "") {
        throw "Retained screw needs its exact fastening, threaded member and named face";
      }
    }
    var contact:Null<materia.process.screwdriving.ScrewPlan.ScrewFinalContact> = null;
    if (setup.retightening == true) {
      if (carried() != null) throw "Final setup needs a successfully released screw";
      final engagement = retainedFor(setup);
      final continued = engagement.model.retighten(setup.program, setup.joint);
      final socket = simulation.objectPose(engagement.screw).compose(engagement.bodyToHead);
      contact = {socket: socket, advanceMm: continued.advanceMm};
    }
    setups.set(slot, setup);
    if (activeSlot == slot) {
      activeSlot = 0;
      selected = null;
      model = null;
    }
    return contact;
  }
  /** Only an accepted final preload joins the clamped member; snug and failed attempts leave it free. */
  function retainClamped(setup:ScrewdriverSetup):Void {
    final body = setup.clamped;
    final fixture = setup.fixture;
    if (body == null || fixture == null || setup.program.stopAtSeat || fixture.carries(body)) return;
    if (simulation.objectCarrier(body).rawValue
      != 0) {
      throw "Cannot fasten a clamped member still owned by another carrier";
    }
    fixture.retainRigid(body);
    if (!fixture.carries(body)) throw "Final preload did not retain its named clamped member";
  }

  function retainedFor(setup:ScrewdriverSetup):RetainedEngagement {
    final connection = setup.connection;
    if (connection == null
      || setup.screw == null) {
      throw "Final setup needs its identified released screw and connection";
    }
    for (engagement in retained) {
      if (engagement.screw == setup.screw && engagement.fastening == connection.fastening
        && engagement.member == connection.member && engagement.face == connection.face) {
        if (engagement.hand != setup.hand) throw "Final setup cannot change the engaged thread hand";
        if (!engagement.fixture.carries(engagement.screw)) {
          retained.remove(engagement);
          throw 'Fastening "${connection.fastening}" is no longer retained by its named threaded member "${connection.member}"';
        }
        final fixture = setup.fixture;
        if (fixture == null || fixture != engagement.fixture || !fixture.carries(engagement.screw))
          throw 'Fastening "${connection.fastening}" final setup does not identify its original release fixture for member "${connection.member}"';
        return engagement;
      }
    }
    throw 'Fastening "${connection.fastening}" has no retained successful engagement for its exact screw, member and face';
  }
  /** Absolute measured shaft coordinate, used to align the next free-bit approach. */
  public function spindlePosition():Float return supply?.joints()?.spindlePosition
    ?? runtime.snapshot().q.get(spindleJoint);
  /** Receiving interlock uses measured angular/feed speeds with explicit commissioned limits. */
  public function receivingReady(angularSpeed:Float, feedSpeed:Float):Bool {
    if (!Math.isFinite(angularSpeed) || angularSpeed <= 0 || !Math.isFinite(feedSpeed)
      || feedSpeed <= 0) {
      throw "Receiving speed bounds must be commissioned positive values";
    }
    if (carried() != null) return false;
    final measured = runtime.snapshot();
    for (i in 0...measured.dq.length) {
      if (Math.abs(measured.dq.get(i))
        > (i == feedJoint ? feedSpeed : angularSpeed)) {
        return false;
      }
    }
    return !digital(channels.start) && !digital(channels.direction);
  }
  public function reading():ScrewdriverReading return supply?.reading()
    ?? ScrewdriverSensor.reading(ScrewdriverSensor.values(observed));
  public function reset():Void {
    beforeReset();
    holding.reset();
    carriage = Empty;
    anchoredBody = null;
    model = null;
    selected = null;
    lastTime = null;
    angle = 0;
    reversed = false;
    reverseTargetAngle = 0;
    origin = 0;
    activeSlot = 0;
    lastStart = false;
    stallSeconds = 0;
    stallAngle = 0;
    observed = ScrewdriverSensor.idle();
    retained.truncate(0);
    pendingEngagement = null;
    supply?.reset();
  }
  /** The identified screw the bit carries by any path, or null. */
  @:borrowed public function carried():Null<SimObject> return switch carriage {
    case Empty:
      null;
    case Suction(screw):
      screw;
    case Welded(screw, _):
      screw;
    case Threaded(screw, _):
      screw;
    case Seated(screw):
      screw;
    case Engaged(screw):
      screw;
  };
  function jointOf():Null<nksim_joint> return switch carriage {
    case Welded(_, joint):
      joint;
    case Threaded(_, joint):
      joint;
    case _:
      null;
  };
  function threadedScrew():Null<SimObject> return switch carriage {
    case Threaded(screw, _):
      screw;
    case _:
      null;
  };
  function suctionScrew():Null<SimObject> return switch carriage {
    case Suction(screw):
      screw;
    case _:
      null;
  };
  function seatedScrew():Null<SimObject> return switch carriage {
    case Seated(screw):
      screw;
    case _:
      null;
  };
  function engagedScrew():Null<SimObject> return switch carriage {
    case Engaged(screw):
      screw;
    case _:
      null;
  };
  /** Places the anchored screw on its threaded member at the process model's turned pose. */
  function engage(screw:SimObject, fixture:SimulationObjectFixture, placed:Transform3):Void {
    if (suctionScrew() != null) holding.release();
    carriage = Engaged(screw);
    fixture.retain(screw, placed);
  }
  /** Removes runtime screw joints before the session restores authored object poses. */
  public function beforeReset():Void {
    final joint = jointOf();
    if (joint == null) return;
    simulation.stopForTopologyChange();
    simulation.destroyObjectJoint(joint);
    carriage = Empty;
  }
  /** Whether the qualified screw is in the socket on a physical thread: running down or seated on its member. */
  public function physicalThreadAttached():Bool return threadedScrew() != null || seatedScrew() != null;
  /** Whether the screw is rigidly jointed to the bit for an arm-owned search. */
  public function welded():Bool return switch carriage {
    case Welded(_, _):
      true;
    case _:
      false;
  };
  /**
   * Runs before the next physics step. While the arm owns axial motion the held screw is a rigid physical
   * child of the bit, so its contacts load the feed spring and the arm; once the process model takes over it
   * is held by vacuum again at its measured pose. A physical thread engages after the mission's approach.
   */
  public function prepareCarriage():Void {
    final setup = selected;
    final axialOwner = setup?.armOwnsAxialMotion;
    final armOwnsAxialMotion = axialOwner != null && axialOwner();
    final held = suctionScrew();
    // Once the thread start holds the screw (anchored), the bit no longer carries it.
    if (held != null
      && armOwnsAxialMotion && setup != null && held == setup.screw && !reversed && anchoredBody == null) {
      weld(held);
    }
    else if (welded() && !armOwnsAxialMotion) unjoin(true);
    // An arm-owned search keeps the screw on the bit until it hands the seat over.
    final screwObj = setup?.screw;
    if (setup == null || setup.physicalThread != true || threadedScrew() != null || seatedScrew() != null
      || reversed || armOwnsAxialMotion || screwObj == null || carried() != screwObj) {
      return;
    }
    final state = setup.work();
    if (state == null || state.hole == null || state.hole.length != 3 || state.direction == null
      || state.direction.length != 3 || state.engagementPoint == null
      || state.engagementPoint.length != 3) {
      throw "Physical thread engagement lost its qualified CAD work frame";
    }
    final referenceHead = state.head;
    final actualBody = simulation.objectPose(screwObj);
    final bodyToHead = state.screwPose.inverse().compose(referenceHead);
    final actualHead = actualBody.compose(bodyToHead);
    final leadInHead = referenceHead.inverse().transformPointVec(Vec3.fromArray(state.engagementPoint));
    final lead = actualHead.transformPointVec(leadInHead);
    final holeAxis = Vec3.fromArray(state.direction).normalized();
    final leadError = lead.sub(Vec3.fromArray(state.hole));
    final along = leadError.dot(holeAxis);
    final radial = Math.sqrt(Math.max(0, leadError.dot(leadError) - along * along)) * 1000;
    final link = simulation.linkPose(robotIndex, linkIndex);
    final linkFrame = Transform3.from(Vec3.fromArray(link.position),
      Quat(link.rotation[0], link.rotation[1], link.rotation[2], link.rotation[3]));
    final toolAxis = linkFrame.transformVectorVec(Vec3.fromArray(axis)).normalized();
    final headAxis = actualHead.transformVectorVec(Vec3(0, 0, 1)).normalized();
    final pickAlignment = Math.acos(Math.max(-1, Math.min(1, headAxis.dot(toolAxis))));
    final screwAlignment = Math.acos(Math.max(-1, Math.min(1, headAxis.dot(holeAxis))));
    final alignment = Math.max(pickAlignment, screwAlignment);
    // The thread engages where the process model's would: the screw's lead-in point within the qualified lead-in of
    // the hole's entry, on axis. Earlier, the screw is still carried by the bit.
    if (radial <= setup.joint.leadInMm && Math.abs(along) * 1000 <= setup.joint.leadInMm
      && alignment <= setup.joint.maximumAxisAngle) {
      attachPhysicalThread(setup,
        referenceHead,
        actualBody,
        lead,
        holeAxis);
    }
  }
  /** Holds the identified screw by vacuum at `worldPose`. */
  function grip(screw:SimObject, worldPose:Transform3):Void {
    if (carried() != null) throw "Screwdriver suction needs an empty bit";
    holding.attach(screw, worldPose);
    carriage = Suction(screw);
  }
  /** Replaces the vacuum hold with a rigid joint at the measured pose, between ticks. */
  function weld(screw:SimObject):Void {
    simulation.stopForTopologyChange();
    final pose = simulation.objectPose(screw);
    holding.release();
    carriage = Empty;
    try {
      carriage = Welded(screw, simulation.createObjectFixedFollower(robotIndex, linkIndex, screw));
    } catch (error:Exception) {
      grip(screw, pose);
      throw error;
    }
  }
  /** Removes a welded or threaded joint at the live pose, optionally regripping by vacuum. */
  function unjoin(regrip:Bool):Transform3 {
    final screw = carried();
    final joint = jointOf();
    if (screw == null || joint == null) throw "Screwdriver has no jointed screw to release";
    simulation.stopForTopologyChange();
    final currentPose = simulation.objectPose(screw);
    simulation.destroyObjectJoint(joint);
    carriage = Empty;
    if (regrip) grip(screw, currentPose);
    return currentPose;
  }
  /** Lets the screw go by whichever path holds it, returning its live pose. */
  function letGo():Null<Transform3> {
    final engaged = engagedScrew();
    if (engaged != null) {
      // Unfastened, the thread start lets it go free where it stands; a fastened release retains it again.
      final pose = simulation.objectPose(engaged);
      simulation.releaseObject(engaged);
      carriage = Empty;
      return pose;
    }
    final seated = seatedScrew();
    if (seated != null) {
      // Already retained by its member: the bit lifts out of the socket.
      carriage = Empty;
      return simulation.objectPose(seated);
    }
    final screw = suctionScrew();
    if (screw == null) return jointOf() == null ? null : unjoin(false);
    final pose = simulation.objectPose(screw);
    holding.release();
    carriage = Empty;
    return pose;
  }
  /**
   * Threads the screw into its member: a helical joint along the hole axis through the screw's own lead-in point,
   * turned by the spindle through the socket. The thread's axial reaction stays between the screw and the member.
   */
  function attachPhysicalThread(setup:ScrewdriverSetup,
      referenceHead:Transform3,
      actualBody:Transform3,
      leadPoint:Vec3,
      holeAxis:Vec3):Void {
    final screw = setup.screw;
    final fixture = setup.fixture;
    if (threadedScrew() != null || screw == null || fixture == null || carried() != screw || setup.physicalThread
      != true) {
      throw "Physical thread attachment needs the qualified screw held at the screwdriver over its fixture";
    }
    final leadMm = requiredPositive(setup.threadLeadMm, "Physical thread lost its CAD lead");
    final stiffness = requiredPositive(setup.physicalThreadStiffnessNPerM, "Physical thread lost its stiffness");
    final settings = setup.program.settings;
    // Every turn the program may take, either way, with a turn to spare.
    final span = settings.maximumRunDownAngle + settings.maximumAngle + 2 * Math.PI;
    final lead = setup.hand * leadMm / 1000.0;
    if (welded()) unjoin(true);
    final member = fixture.threadedBody();
    simulation.stopForTopologyChange();
    holding.release();
    carriage = Empty;
    try {
      carriage = Threaded(screw,
        simulation.createObjectScrewJoint(robotIndex,
        spindleJoint,
        member,
        screw,
        {
          axisPoint: leadPoint.toArray(),
          axis: holeAxis.toArray(),
          lead: lead,
          lowerLimit: -span,
          upperLimit: span,
          socketRatio: spindleAxisAlignment < 0 ? -1 : 1,
          threadStiffness: stiffness,
          threadDampingRatio: 1.0,
          advanceArmature: threadArmature(lead / (2 * Math.PI))
        }));
      anchoredBody = referenceHead.inverse().compose(actualBody);
    } catch (error:Exception) {
      grip(screw, actualBody);
      throw error;
    }
  }
  /** The run-down torque the spindle may apply through a physical thread: the program's limit, and no more than
   * the commissioned axial force cap through the lead. */
  function threadTorqueLimit(setup:ScrewdriverSetup):Float {
    final leadM = requiredPositive(setup.threadLeadMm, "Physical thread lost its CAD lead") / 1000.0;
    final cap = requiredPositive(setup.physicalThreadMaxForceN, "Physical thread lost its axial force cap");
    return Math.min(setup.program.settings.runDownTorqueLimit, cap * leadM / (2 * Math.PI));
  }
  /**
   * The least a run-down turns in one stall window unless its head bears (rad). A heavy spindle on the thread's small
   * torque is slow from rest too, so this is never more than half of what that torque turns it from rest.
   */
  function stallTravel(setup:ScrewdriverSetup):Float {
    final cruising = STALL_SPEED_SHARE * setup.program.settings.runDownSpeed * STALL_SECONDS;
    final spinningUp = 0.5 * threadTorqueLimit(setup) / spindleInertia * STALL_SECONDS * STALL_SECONDS;
    return Math.min(cruising, 0.5 * spinningUp);
  }
  /** At the model's seat the screw leaves the thread for its member, retained at its measured seated pose. */
  function seat(setup:ScrewdriverSetup):Void {
    final screw = threadedScrew();
    final fixture = setup.fixture;
    if (screw == null || fixture == null) throw "Seating a physical thread lost its screw or fixture";
    unjoin(false);
    fixture.retainRigid(screw);
    if (!fixture.carries(screw)) throw "Seating a physical thread did not retain the screw on its member";
    carriage = Seated(screw);
  }
  /**
   * While the arm owns axial motion the feed slide is what it is mechanically: a spring of the commissioned rate,
   * resting extended and critically damped, which takes up contact the arm's force loop has not yet answered.
   */
  function springFeed():Void {
    final stiffness = springRate * 1000.0;
    simulation.springProcessJoint(robotIndex, feedJoint, 0, stiffness, 2.0 * Math.sqrt(stiffness * feedMass));
  }

  /**
   * Inertia on the thread's advance. A rigid thread reflects the spindle's turning inertia onto the screw axis as
   * `inertia / ratio^2` (`ratio` in metres per radian); a tenth of it lets the step resolve a stiff thread on a light
   * screw while adding only a tenth to what the spindle drive accelerates.
   */
  function threadArmature(ratio:Float):Float return 0.1 * spindleInertia / (ratio * ratio);

  static function requiredPositive(value:Null<Float>, diagnostic:String):Float {
    if (value == null) throw diagnostic;
    if (!Math.isFinite(value) || value <= 0) throw diagnostic;
    return value;
  }
  public function afterSimulationStep(timestamp:Int64):Void {
    final previous = lastTime;
    lastTime = timestamp;
    final dt = previous == null ? 0.0 : Math.max(0, Int64.toFloat(Int64.sub(timestamp, previous)) * 1e-9);
    final controls = supply?.controls();
    final joints = supply?.joints();
    final start = controls?.start ?? digital(channels.start);
    final vacuum = controls?.vacuum ?? digital(channels.vacuum);
    final reverse = controls?.reverse ?? digital(channels.direction);
    final slotValue = controls?.program ?? analog(channels.program);
    final slot = ScrewdriverProcessDevice.programSlot(slotValue, true);
    if (start && lastStart && slot != activeSlot) throw "Screwdriver program cannot change during a cycle";
    // A successful cycle can release vacuum and select the next fastening in
    // the same sampled controller image. Resolve the old thread before the
    // slot guard below, while its qualified process and fixture are still live.
    var threadedBody = threadedScrew();
    if (threadedBody == null) threadedBody = seatedScrew();
    // Removing vacuum cannot unscrew a mechanically engaged thread. Keep its
    // qualified model through an idle safety image until it is backed out or accepted.
    final unfinishedThread = threadedBody != null && model != null && model.reading.result != ScrewdriverContract.OK;
    if (!vacuum && threadedBody != null && !unfinishedThread) {
      final oldSetup = selected;
      final oldProcess = model;
      final threaded:SimObject = threadedBody;
      if (oldSetup == null || oldProcess == null) throw "Physical thread release lost its qualified screw setup";
      final releasedPose = letGo();
      final fastened = oldProcess.reading.result == ScrewdriverContract.OK;
      if (fastened && oldSetup.fixture != null) {
        final fixture = oldSetup.fixture;
        final anchor = anchoredBody;
        final state = oldSetup.work();
        final connection = oldSetup.connection;
        if (releasedPose == null || anchor == null || state == null
          || connection == null) {
          throw "Successful physical thread release lost its qualified engagement";
        }
        fixture.retainRigid(threaded);
        if (!fixture.carries(threaded))
          throw "Successful physical thread release did not retain its screw on the named fixture";
        retainClamped(oldSetup);
        final head = state.head;
        retained.push({
          fastening: connection.fastening,
          member: connection.member,
          face: connection.face,
          screw: threaded,
          hand: oldSetup.hand,
          model: oldProcess,
          anchor: anchor,
          bodyToHead: state.screwPose.inverse().compose(head),
          leadInHead: head.inverse().transformPointVec(Vec3.fromArray(state.engagementPoint)),
          fixture: fixture
        });
      }
      anchoredBody = null;
    }
    if ((slot != activeSlot || (start && selected == null)) && !(slot == 0 && !start && unfinishedThread)) {
      final setup = setups.get(slot);
      if (setup == null && start) throw 'Screwdriver slot $slot has no qualified joint program';
      if ((threadedScrew() != null || seatedScrew() != null) && (setup == null
        || carried() != setup.screw)) {
        throw "Cannot select another fastening while a screw is threaded in the socket";
      }
      anchoredBody = null;
      selected = setup;
      activeSlot = slot;
      model = setup == null ? null : TighteningModel(setup.program, setup.joint);
      angle = 0;
      reversed = false;
      reverseTargetAngle = 0;
      origin = joints?.spindlePosition ?? runtime.snapshot().q.get(spindleJoint);
      pendingEngagement = null;
      if (setup != null) {
        if (setup.retightening == true) {
          final engagement = retainedFor(setup);
          final continued = engagement.model.retighten(setup.program, setup.joint);
          model = continued;
          angle = continued.reading.angle;
          origin -= setup.hand * angle;
          pendingEngagement = engagement;
        }
        // Once selected, an attempt owns this body's engagement. A failed
        // continuation cannot later resurrect the preceding successful state.
        final old = [for (item in retained) if (item.screw == setup.screw) item];
        for (item in old) retained.remove(item);
      }
    }
    if (start && reverse && model == null) throw "Cannot reverse without a configured screw cycle";
    lastStart = start;
    final setup = selected;
    final process = model;
    final state = setup?.work();
    final axialOwner = setup?.armOwnsAxialMotion;
    final armOwnsAxialMotion = axialOwner != null && axialOwner();
    if (state != null && (state.hole == null || state.hole.length != 3 || state.direction == null
      || state.direction.length != 3 || state.engagementPoint == null
      || state.engagementPoint.length != 3)) {
      throw "Screwdriver live work needs a head and hole axis";
    }
    if (start && !reverse && reversed) throw "Screwdriver needs a newly configured cycle after reversal";
    if (setup != null && process != null && threadedScrew() != null && reversed && !start && !reverse && vacuum) {
      final shaft = joints?.spindlePosition ?? runtime.snapshot().q.get(spindleJoint);
      angle = Math.max(0, setup.hand * (shaft - origin));
      if (angle < 1e-6) angle = 0;
      if (angle == 0) unjoin(true);
    }
    if (!vacuum && !(physicalThreadAttached() && process != null && process.reading.result != ScrewdriverContract.OK)) {
      final released = carried();
      final fixture = setup?.fixture;
      final fastened = process != null && process.reading.result == ScrewdriverContract.OK && anchoredBody != null;
      final releasedPose = letGo();
      if (fastened && fixture != null) {
        if (released == null
          || releasedPose == null) {
          throw "Successful release lost the identified screw body or its live pose";
        }
        fixture.retainRigid(released);
        if (!fixture.carries(released)) throw "Successful release did not retain the screw on its named fixture";
        if (setup == null) throw "Successful release lost its qualified setup";
        retainClamped(setup);
        final connection = setup.connection;
        final anchor = anchoredBody;
        if (connection == null || anchor == null
          || process == null || state == null) {
          throw "Successful release lost its qualified engagement";
        }
        final head = state.head;
        retained.push({
          fastening: connection.fastening,
          member: connection.member,
          face: connection.face,
          screw: released,
          hand: setup.hand,
          model: process,
          anchor: anchor,
          bodyToHead: state.screwPose.inverse().compose(head),
          leadInHead: head.inverse().transformPointVec(Vec3.fromArray(state.engagementPoint)),
          fixture: fixture
        });
      }
      anchoredBody = null;
    }
    if (setup != null && process != null) {
      if (state == null) throw "Screwdriver lost its sampled live work";
      final link = simulation.linkPose(robotIndex, linkIndex);
      final orientation = Quat(link.rotation[0],
        link.rotation[1],
        link.rotation[2],
        link.rotation[3]);
      final localTip = orientation.rotate(Vec3(tipPosition[0], tipPosition[1], tipPosition[2]));
      final tip = [link.position[0] + localTip.x, link.position[1] + localTip.y, link.position[2] + localTip.z];
      final rotatedAxis = orientation.rotate(Vec3(axis[0], axis[1], axis[2]));
      final direction = [rotatedAxis.x, rotatedAxis.y, rotatedAxis.z];
      var holeAxis = state.direction;
      final norm = Math.sqrt(dot(holeAxis, holeAxis));
      if (!Math.isFinite(norm) || norm <= 0) throw "Screwdriver work axis must be finite and nonzero";
      holeAxis = [for (value in holeAxis) value / norm];
      // Undo the actual feed retraction before comparing the commanded free tip with the head.
      final measured = runtime.snapshot();
      final q = measured.q;
      var driveSpeed = 0.0;
      final feed = joints?.feedPosition ?? q.get(feedJoint);
      final freeTip = [for (i in 0...3) tip[i] - direction[i] * feed];
      final screw = setup.screw;
      final referenceHead = state.head;
      final bodyToHead = state.screwPose.inverse().compose(referenceHead);
      final leadInHead = referenceHead.inverse().transformPointVec(Vec3.fromArray(state.engagementPoint));
      final actualBody = screw == null ? state.screwPose : simulation.objectPose(screw);
      final actualHead = actualBody.compose(bodyToHead);
      final headAxis = actualHead.transformVectorVec(Vec3(0, 0, 1));
      final pickError = actualHead.translation().sub(Vec3.fromArray(tip));
      final pickAlignment = Math.acos(Math.max(
        -1,
        Math.min(1, headAxis.x * direction[0] + headAxis.y * direction[1] + headAxis.z * direction[2])));
      // The named socket is calibrated against the body's collision origin. Only the
      // identified body can seal; another screw near the bit is never substituted.
      if (vacuum && screw != null && carried() == null
        && pickError.norm() <= SimulatedSuctionTool.REACH && pickAlignment <= setup.joint.maximumAxisAngle) {
        final fixture = setup.fixture;
        if (pendingEngagement != null && fixture != null && fixture.carries(screw)) fixture.releaseRigid(screw);
        grip(screw, actualBody);
      }
      final lead = actualHead.transformPointVec(leadInHead);
      final leadError = lead.sub(Vec3.fromArray(state.hole));
      var along = leadError.dot(Vec3.fromArray(holeAxis));
      var radial = Math.sqrt(Math.max(0, leadError.dot(leadError) - along * along)) * 1000;
      final sealed = vacuum && carried() == screw && (!physicalThreadAttached()
        || (pickError.norm() <= SimulatedSuctionTool.REACH && pickAlignment <= setup.joint.maximumAxisAngle));
      final screwAlignment = Math.acos(Math.max(
        -1,
        Math.min(1, headAxis.x * holeAxis[0] + headAxis.y * holeAxis[1] + headAxis.z * holeAxis[2])));
      final alignment = Math.max(pickAlignment, screwAlignment);
      var anchor = anchoredBody;
      final pending = pendingEngagement;
      if (anchor == null && pending != null && suctionScrew() != null) {
        if (suctionScrew() != pending.screw
          || bodyToHead.translation().sub(pending.bodyToHead.translation()).norm() > 1e-9
          || Math.abs(quaternionDot(bodyToHead.rotation(),
          pending.bodyToHead.rotation())) < 1 - 1e-12 || leadInHead.sub(pending.leadInHead).norm()
          > 1e-9) {
          throw 'Fastening "${pending.fastening}" on "${pending.member}" face "${pending.face}": final recontact changed its retained socket or thread-entry geometry';
        }
        final initial = referenceHead.compose(pending.anchor);
        final expected = turnedPose(initial,
          initial.compose(bodyToHead).translation(),
          holeAxis,
          setup.hand * angle,
          process.advanceAtAngle(angle) / 1000);
        if (actualBody.translation().sub(expected.translation()).norm() > 1e-6
          || Math.abs(quaternionDot(actualBody.rotation(),
          expected.rotation())) < 1
          - 1e-8) {
          throw 'Fastening "${pending.fastening}" on "${pending.member}" face "${pending.face}": final recontact no longer describes the actual retained seated screw';
        }
        anchor = pending.anchor;
        anchoredBody = anchor;
        pendingEngagement = null;
      }
      // Thread teeth are not collision geometry, so the thread start is this anchor: a screw reaching the entry
      // within the qualified lead-in stops there until it is turned, also under an arm-owned search.
      if (anchor == null && setup.physicalThread != true && setup.retightening != true
        && (suctionScrew() != null || welded()) && !reversed && radial <= setup.joint.leadInMm
        && Math.abs(along) * 1000 <= setup.joint.leadInMm && alignment <= setup.joint.maximumAxisAngle) {
        if (welded()) unjoin(true);
        // Retain the actual contact pose rather than snapping to the nominal CAD axis.
        anchor = referenceHead.inverse().compose(actualBody);
        anchoredBody = anchor;
      }
      var startingBody = anchor == null ? actualBody : referenceHead.compose(anchor);
      final startingHead = startingBody.compose(bodyToHead);
      var head = startingHead.translation();
      final leadStart = startingHead.transformPointVec(leadInHead);
      final headError = leadStart.sub(Vec3.fromArray(state.hole));
      along = headError.dot(Vec3.fromArray(holeAxis));
      radial = Math.sqrt(Math.max(0, headError.dot(headError) - along * along)) * 1000;
      final toolError = [for (i in 0...3) freeTip[i] - state.hole[i]];
      final toolAlong = dot(toolError, holeAxis);
      radial = Math.max(radial, Math.sqrt(Math.max(0, dot(toolError, toolError) - toolAlong * toolAlong)) * 1000);
      final advanced = process.advanceAtAngle(angle) / 1000;
      final toHead = [
        head.x + holeAxis[0] * advanced - freeTip[0],
        head.y + holeAxis[1] * advanced - freeTip[1],
        head.z + holeAxis[2] * advanced - freeTip[2]
      ];
      // During transfer the bit carries the screw freely. Compliance only compresses
      // against a contacted thread, never against the distant authored work frame.
      var stroke = armOwnsAxialMotion || anchor == null ? 0.0 : Math.max(0, -dot(toHead, direction) * 1000);
      if (anchor != null && reversed && angle == 0 && !start && dot(toHead, direction) > SimulatedSuctionTool.REACH) {
        anchoredBody = null;
        anchor = null;
        stroke = 0;
        // Backed out to the thread start and lifted: the bit's vacuum carries it again.
        final engaged = engagedScrew();
        if (engaged != null) {
          final live = simulation.objectPose(engaged);
          carriage = Empty;
          grip(engaged, live);
        }
      }
      if (reverse && start) {
        if (seatedScrew() != null) throw "Backing out a physically seated screw is not modelled; release it first";
        if (!reversed) {
          reversed = true;
          reverseTargetAngle = angle;
        }
        reverseTargetAngle = Math.max(0, reverseTargetAngle - setup.program.settings.runDownSpeed * dt);
        angle = Math.max(0, setup.hand * ((joints?.spindlePosition ?? q.get(spindleJoint)) - origin));
        // Numerical zero for a settled spindle, while retaining measured reversal feedback.
        if (angle < 1e-6) angle = 0;
        final nextSpeed = angle == 0 ? 0.0 : -setup.program.settings.runDownSpeed;
        driveSpeed = nextSpeed;
        observed = observed with {torqueNm: 0, angle: angle, speed: nextSpeed, strokeMm: stroke, vacuum: sealed};
      } else if (!reversed) {
        if (start) {
          angle = Math.max(angle,
            setup.hand * ((joints?.spindlePosition ?? q.get(spindleJoint)) - origin));
        }
        // The solver stops a threaded screw where its head meets the parts, which need not stand at their drawn height.
        if (start && threadedScrew() != null && process.reading.phase == ScrewdriverContract.RUN_DOWN) {
          stallSeconds += dt;
          if (stallSeconds >= STALL_SECONDS) {
            if (angle - stallAngle < stallTravel(setup)) {
              process.bearAt(angle);
            }
            stallSeconds = 0;
            stallAngle = angle;
          }
        } else {
          stallSeconds = 0;
          stallAngle = angle;
        }
        final screwRetained = setup.screw != null && carried() == setup.screw;
        observed = process.step(TighteningInput(screwPresent: setup.screw != null && screwRetained,
          vacuum: sealed && screwRetained,
          start:,
          angle:,
          strokeMm: stroke,
          radialErrorMm: radial,
          axialErrorMm: along * 1000,
          axisAngle: alignment,
          damagedLeadIn: state.damagedLeadIn));
        if (observed.result != ScrewdriverContract.NONE) angle = observed.angle;
        driveSpeed = observed.speed;
        final seatedPhase = observed.phase == ScrewdriverContract.SNUG
          || observed.phase == ScrewdriverContract.FINAL || observed.result == ScrewdriverContract.OK;
        if (threadedScrew() != null && seatedPhase) seat(setup);
        // Seated heads bear on the authored plane. Thread-entry axial error includes the
        // tilted lead-in's lever arm, so aligning the head alone leaves a residual gap.
        // Keep the corrected pose as the anchor for subsequent tightening passes.
        if (seatedPhase && anchoredBody != null && setup.physicalThread != true) {
          final axis = Vec3.fromArray(holeAxis);
          startingBody = seatedOnPlane(startingBody,
            bodyToHead,
            axis,
            referenceHead.translation().add(axis.scale(setup.joint.runDownMm / 1000)),
            process.advanceAtAngle(angle) / 1000);
          head = startingBody.compose(bodyToHead).translation();
          anchoredBody = referenceHead.inverse().compose(startingBody);
        }
      }
      // Vacuum feedback remains live after reversal has stopped, even though
      // the tightening result and driven angle are retained for recovery.
      observed = observed with {vacuum: sealed};
      if (!start) {
        driveSpeed = 0;
        if (reversed) reverseTargetAngle = angle;
      }
      if (armOwnsAxialMotion) springFeed();
      else simulation.driveProcessJoint(robotIndex, feedJoint, -Math.min(strokeLimitMm, stroke) / 1000, 0);
      final targetAngle = start && reverse ? reverseTargetAngle : angle + driveSpeed * dt;
      simulation.driveProcessJoint(robotIndex,
        spindleJoint,
        origin + setup.hand * targetAngle,
        setup.hand * driveSpeed,
        threadedScrew() != null ? threadTorqueLimit(setup) : 0);
      observed =
        observed with {speed: setup.hand * (joints?.spindleSpeed ?? measured.dq.get(spindleJoint))};
      final anchoredScrew = suctionScrew() != null ? suctionScrew() : engagedScrew();
      if (anchoredScrew != null && anchor != null) {
        final advance = process.advanceAtAngle(angle) / 1000;
        final placed = turnedPose(startingBody, head, holeAxis, setup.hand * angle, advance);
        final fixture = setup.fixture;
        if (fixture != null) engage(anchoredScrew, fixture, placed);
        else holding.placeHeld(placed);
      }
    } else {
      final idle = ScrewdriverSensor.idle();
      final measured = runtime.snapshot();
      observed = idle with {
        speed: joints?.spindleSpeed ?? measured.dq.get(spindleJoint),
        strokeMm: Math.max(0, -(joints?.feedPosition ?? measured.q.get(feedJoint)) * 1000),
        vacuum: vacuum && carried() != null
      };
      simulation.driveProcessJoint(robotIndex, feedJoint, 0, 0);
      simulation.driveProcessJoint(robotIndex,
        spindleJoint,
        joints?.spindlePosition ?? measured.q.get(spindleJoint),
        0);
    }
    // The process result retains its final angle. Live feedback follows the
    // measured shaft through stopping and reversal, including physical coast.
    final measuredAngle = selected == null ? observed.angle : Math.max(0,
      selected.hand * ((joints?.spindlePosition ?? runtime.snapshot().q.get(spindleJoint)) - origin));
    observed = observed with {angle: measuredAngle};
    if (supply != null) supply.publish(observed);
    else runtime.publishSensorFrame(sensorId,
      ScrewdriverSensor.values(observed),
      Int64.ofInt(++sequence),
      runtime.snapshot().sourceTimestampNs,
      runtime.endpoint.sourceClockId());
  }
  static function dot(a:Array<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
  /** `body` turned about its head point so the head's +Z lies on `holeAxis`; null when it already does. */
  static function seatedOnAxis(body:Transform3, bodyToHead:Transform3, holeAxis:Vec3):Null<Transform3> {
    final head = body.compose(bodyToHead);
    final axis = head.transformVectorVec(Vec3(0, 0, 1)).normalized();
    final target = holeAxis.normalized();
    final cross = axis.cross(target);
    final sine = cross.norm();
    final cosine = axis.dot(target);
    if (sine < 1e-12) return null;
    final turn = Quat.fromAxisAngle(cross.scale(1 / sine), Math.atan2(sine, cosine));
    final offset = turn.rotate(body.translation().sub(head.translation()));
    return Transform3.from(head.translation().add(offset), turn.multiply(body.rotation()));
  }
  /** Align a seated head and constrain its advanced bearing point to its seat, preserving lateral offset. */
  static function seatedOnPlane(body:Transform3,
      bodyToHead:Transform3, axis:Vec3, seatPlane:Vec3, advance:Float):Transform3 {
    final aligned = seatedOnAxis(body, bodyToHead, axis);
    final seated = aligned ?? body;
    final reached = seated.compose(bodyToHead).translation().add(axis.scale(advance));
    final gap = seatPlane.sub(reached).dot(axis);
    return Transform3.from(seated.translation().add(axis.scale(gap)), seated.rotation());
  }
  static function quaternionDot(a:Quat, b:Quat):Float return a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
  static function turnedPose(startingBody:Transform3,
      head:Vec3, holeAxis:Array<Float>, angle:Float, advance:Float):Transform3 {
    final rotation = Quat.fromAxisAngle(Vec3(holeAxis[0], holeAxis[1], holeAxis[2]), angle);
    final turned = rotation.multiply(startingBody.rotation());
    final offset = rotation.rotate(Vec3(startingBody.translation().x - head.x,
      startingBody.translation().y - head.y,
      startingBody.translation().z - head.z));
    return Transform3(head.x + offset.x + holeAxis[0] * advance,
      head.y + offset.y + holeAxis[1] * advance,
      head.z + offset.z + holeAxis[2] * advance,
      turned.x,
      turned.y,
      turned.z,
      turned.w);
  }
  function digital(channel:String):Bool return switch runtime.channelValue(channel) {
    case Digital(on):
      on;
    case _:
      throw 'Screwdriver channel "$channel" needs digital values';
  };
  function analog(channel:String):Float return switch runtime.channelValue(channel) {
    case Analog(value):
      value;
    case _:
      throw 'Screwdriver channel "$channel" needs analog values';
  };
}
