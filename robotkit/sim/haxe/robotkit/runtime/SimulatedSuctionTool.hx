package robotkit.runtime;

import haxe.Int64;
import nativekit.sim.MotionType;
import nativekit.sim.SimObject;
import nativekit.sim.SimPose;
import robotkit.spatial.Vec3;
import robotkit.execution.ProcessEventValue;

/** A declared sealing face in the carrier link frame; connector +Y points out of the cup. */
typedef SuctionContactFrame = {
  var linkIndex:Int;
  var linkFromContact:robotkit.spatial.Transform3;
}

/**
 * A suction tool on one link of a simulated robot, worked by its control channel as the valve of a
 * real ejector is: once the channel is on, it seals on a free payload touching the link and the
 * simulation carries its root on the link; once it is off, it lets go. With nothing under it the
 * vacuum finds no seal and holds nothing. A tool with a vacuum sensor publishes the vacuum it pulls
 * there, `sealedKpa` while it holds and none otherwise, so skills tell a grip as they would on a real
 * robot. Add it to the simulation as a step observer; it acts after each step.
 *
 * A tool with no channel is worked by `actuate` instead, for scripted playback of a robot that runs
 * no trajectory plans to carry channel events.
 */
class SimulatedSuctionTool implements SimulationStepObserver {
  /** How far from the link an object may be for the vacuum to seal on it, in metres. */
  public static inline var REACH:Float = 0.004;
  /**
   * The gap left between the cup and what it holds. A held object follows its carrier and cannot
   * yield, so a contact between them would push back on the robot; a gap far above the contact's own
   * tolerance keeps that force at zero and is invisible at this scale.
   */
  public static inline var CLEARANCE:Float = 0.001;
  /** Assumed tilt of the sealed body against the cup that a bellows cup still seals through, in radians (5 degrees). */
  public static inline var SEAL_TILT:Float = 0.0873;

  public final simulation:Simulation;
  public final runtime:RobotRuntime;
  public final robotIndex:Int;
  public final linkIndex:Int;
  public final channel:Null<String>;
  public final sensorId:Null<String>;
  public final sealedKpa:Float;
  /** Root under a retained suction seal, or null; the press may own its motion. */
  public var held(default, null):Null<SimObject> = null;

  final payloads:Array<SimulatedSuctionPayload>;
  var sequence:Int = 0;
  var scripted = false;
  /** The payload, body index in its contact objects, and that body's pose in the cup link's frame when it sealed. */
  var sealedPayload:Null<SimulatedSuctionPayload> = null;
  var sealedIndex:Int = -1;
  final contactFrames:Null<Array<SuctionContactFrame>>;
  var sealedOffset:Null<SimPose> = null;

  public function new(simulation:Simulation, runtime:RobotRuntime, robotIndex:Int, linkIndex:Int, channel:Null<String>,
      payloads:Array<SimulatedSuctionPayload>, sealedKpa:Float, ?sensorId:String, ?contactFrames:Array<SuctionContactFrame>) {
    if (simulation == null || runtime == null || robotIndex < 0 || linkIndex < 0 || payloads == null ||
        (!Math.isFinite(sealedKpa) || !(sealedKpa > 0)))
      throw "Simulated suction tool needs a simulation, robot, link, channel, payloads and a positive vacuum";
    this.simulation = simulation;
    this.runtime = runtime;
    this.robotIndex = robotIndex;
    this.linkIndex = linkIndex;
    this.channel = channel;
    this.payloads = payloads;
    this.sensorId = sensorId;
    this.sealedKpa = sealedKpa;
    if (contactFrames != null && contactFrames.length == 0) throw "Suction needs at least one declared contact face";
    if (contactFrames != null) for (face in contactFrames)
      if (face == null || face.linkIndex < 0 || face.linkFromContact == null) throw "Suction contact face needs a carrier and frame";
    this.contactFrames = contactFrames == null ? null : contactFrames.copy();
  }

  /** Root whose motion this tool currently owns, or null during another carrier's hold. */
  public function carriedObject():Null<SimObject> {
    var object = held;
    return object != null && simulation.objectCarrier(object).rawValue() ==
      simulation.linkBody(robotIndex, linkIndex).rawValue() ? object : null;
  }

  /** Turns a tool with no channel on or off; it seals or lets go after the next step. */
  public function actuate(on:Bool):Void {
    if (channel != null) throw "A suction tool with a control channel is worked through it";
    scripted = on;
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    var control = channel;
    var on = control == null ? scripted : switch runtime.channelValue(control) {
      case Digital(value): value;
      case _: throw 'Suction channel "$control" is not digital';
    };
    if (on && held == null) seal();
    else if (!on && held != null) release();
    var object = held;
    // When another carrier lets go, the seal resumes only while the sealed body is still where the cup sealed it.
    if (on && object != null && simulation.objectCarrier(object).rawValue() == 0) {
      if (stillSealed()) carry(object, simulation.objectPose(object));
      else held = null;
    }
    var sensor = sensorId;
    if (sensor != null)
      runtime.publishSensorFrame(sensor, [held == null ? 0.0 : sealedKpa], Int64.ofInt(++sequence), sourceTimestampNs,
        runtime.sourceClockId);
  }

  /** The session reset restored every object and the robot's channels: forget what was held. */
  public function reset():Void {
    var object = held;
    if (object != null) simulation.unbindObjectFromLink(object);
    held = null;
    scripted = false;
    forgetSeal();
  }

  function seal():Void {
    var touched = candidate();
    if (touched == null) return;
    var link = simulation.linkPose(robotIndex, linkIndex);
    var object = touched.payload.rootObject();
    var pose = simulation.objectPose(object);
    var contactPose = simulation.objectPose(touched.contactObject);
    // Ease the object to the clearance along the contact normal, away from the cup.
    var away = touched.normal;
    var toObject = new Vec3(contactPose.x - link.position[0], contactPose.y - link.position[1], contactPose.z - link.position[2]);
    if (away.dot(toObject) < 0.0) away = new Vec3(-away.x, -away.y, -away.z);
    // A fixture or another tool retains motion ownership during a newly observed handoff seal.
    var free = simulation.objectCarrier(object).rawValue() == 0;
    var shift = free ? Math.max(0.0, CLEARANCE - touched.distance) : 0.0;
    var seated = new SimPose(pose.x + away.x * shift, pose.y + away.y * shift, pose.z + away.z * shift,
      pose.qx, pose.qy, pose.qz, pose.qw);
    if (free) carry(object, seated);
    held = object;
    sealedPayload = touched.payload;
    sealedIndex = touched.payload.contactObjects().indexOf(touched.contactObject);
    sealedOffset = relativePose(link.position, link.rotation, new SimPose(contactPose.x + away.x * shift,
      contactPose.y + away.y * shift, contactPose.z + away.z * shift, contactPose.qx, contactPose.qy, contactPose.qz, contactPose.qw));
  }

  /** Whether the sealed body, as the payload resolves it now, is still within seal reach and tilt of where it sealed. */
  function stillSealed():Bool {
    var payload = sealedPayload, offset = sealedOffset;
    if (payload == null || offset == null) return false;
    var objects = payload.contactObjects();
    if (sealedIndex < 0 || sealedIndex >= objects.length) return false;
    var link = simulation.linkPose(robotIndex, linkIndex);
    var now = relativePose(link.position, link.rotation, simulation.objectPose(objects[sealedIndex]));
    var dx = now.x - offset.x, dy = now.y - offset.y, dz = now.z - offset.z;
    var dot = Math.abs(now.qx * offset.qx + now.qy * offset.qy + now.qz * offset.qz + now.qw * offset.qw);
    return Math.sqrt(dx * dx + dy * dy + dz * dz) <= REACH && 2 * Math.acos(Math.min(1.0, dot)) <= SEAL_TILT;
  }

  function forgetSeal():Void { sealedPayload = null; sealedIndex = -1; sealedOffset = null; }

  /** Resume an existing seal when a press lets go, using the measured root pose. */
  function carry(object:SimObject, pose:SimPose):Void {
    var link = simulation.linkPose(robotIndex, linkIndex);
    simulation.holdObjectOnLink(object, robotIndex, linkIndex, relativePose(link.position, link.rotation, pose));
  }

  /** Attaches an explicitly identified screw or part using the same holding path as contact sealing. */
  public function attach(object:SimObject, worldPose:SimPose):Void {
    if (object == null || worldPose == null || held != null) throw "Suction attach needs an unoccupied tool and a part pose";
    var link = simulation.linkPose(robotIndex, linkIndex);
    simulation.holdObjectOnLink(object, robotIndex, linkIndex, relativePose(link.position, link.rotation, worldPose));
    held = object;
  }

  /** Changes the held part's pose through the existing link attachment. */
  public function placeHeld(worldPose:SimPose):Void {
    var object = held;
    if (object == null || worldPose == null) throw "Suction placement needs a held part";
    var link = simulation.linkPose(robotIndex, linkIndex);
    simulation.holdObjectOnLink(object, robotIndex, linkIndex, relativePose(link.position, link.rotation, worldPose));
  }

  public function release():Void {
    var object = carriedObject();
    held = null;
    forgetSeal();
    if (object != null) simulation.releaseObject(object);
  }

  /** The nearest sealable contact; an existing carrier keeps ownership until its own release. */
  function candidate():Null<{payload:SimulatedSuctionPayload, contactObject:SimObject, normal:Vec3, distance:Float}> {
    var best:Null<{payload:SimulatedSuctionPayload, contactObject:SimObject, normal:Vec3, distance:Float}> = null;
    var bestDistance = REACH;
    for (contact in simulation.robotContacts(runtime)) {
      if ((contactFrames == null && contact.linkIndex != linkIndex) || contact.otherKind != RobotContactOtherKind.Object ||
          contact.distance > bestDistance) continue;
      var sealingNormal = contact.normal;
      if (contactFrames != null) {
        var faceNormal = contactFaceNormal(contact);
        if (faceNormal == null) continue;
        sealingNormal = faceNormal;
      }
      for (payload in payloads) {
        var root = payload.rootObject();
        if (root.motion != MotionType.Dynamic) continue;
        for (object in payload.contactObjects()) {
          if (object.handle.rawValue() != contact.otherObject) continue;
          best = {payload: payload, contactObject: object, normal: sealingNormal, distance: contact.distance};
          bestDistance = contact.distance;
        }
      }
    }
    return best;
  }

  /** A nearby side or mounting contact cannot seal a declared cup face. */
  function contactFaceNormal(contact:RobotContact):Null<Vec3> {
    var frames = contactFrames;
    if (frames == null) return null;
    var link = simulation.linkPose(robotIndex, contact.linkIndex);
    var worldFromLink = robotkit.spatial.Transform3.fromArrays(link.position, link.rotation);
    for (face in frames) if (face.linkIndex == contact.linkIndex) {
      var world = worldFromLink.compose(face.linkFromContact);
      var axis = world.rotation.rotate(new Vec3(0, 1, 0));
      if (Math.abs(contact.normal.dot(axis)) < Math.cos(SEAL_TILT)) continue;
      if (Math.abs(contact.position.sub(world.translation).dot(axis)) > REACH) continue;
      return axis;
    }
    return null;
  }

  /** The object's pose in the frame of the link that carries it. */
  static function relativePose(linkPosition:Array<Float>, linkRotation:Array<Float>, object:SimPose):SimPose {
    var x = -linkRotation[0], y = -linkRotation[1], z = -linkRotation[2], w = linkRotation[3];
    var v = [object.x - linkPosition[0], object.y - linkPosition[1], object.z - linkPosition[2]];
    var tx = 2 * (y * v[2] - z * v[1]), ty = 2 * (z * v[0] - x * v[2]), tz = 2 * (x * v[1] - y * v[0]);
    return new SimPose(v[0] + w * tx + y * tz - z * ty, v[1] + w * ty + z * tx - x * tz, v[2] + w * tz + x * ty - y * tx,
      w * object.qx + x * object.qw + y * object.qz - z * object.qy,
      w * object.qy - x * object.qz + y * object.qw + z * object.qx,
      w * object.qz + x * object.qy - y * object.qx + z * object.qw,
      w * object.qw - x * object.qx - y * object.qy - z * object.qz);
  }
}
