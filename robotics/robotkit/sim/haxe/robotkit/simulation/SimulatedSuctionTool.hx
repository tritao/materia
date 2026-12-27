package robotkit.simulation;

import nativekit.sim.MotionType;
import nativekit.sim.SimObject;
import robotkit.execution.ProcessEventValue;
import robotkit.runtime.RobotContact;
import robotkit.runtime.RobotContactOtherKind;
import robotkit.runtime.RobotRuntime;
import spatialkit.Transform3;
import spatialkit.Vec3;
import std.Int64;

/** A declared sealing face in the carrier link frame; connector +Y points out of the cup. */
struct SuctionContactFrame {
  public final linkIndex:Int;
  public final linkFromContact:Transform3;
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
  public static inline final REACH:Float = 0.004;
  /** Assumed tilt of the sealed body against the cup that a bellows cup still seals through, in radians (5 degrees). */
  public static inline final SEAL_TILT:Float = 0.0873;

  public final simulation:Simulation;
  public final runtime:RobotRuntime;
  public final robotIndex:Int;
  public final linkIndex:Int;
  public final channel:Null<String>;
  public final sensorId:Null<String>;
  public final sealedKpa:Float;
  /** Root under a retained suction seal, or null; the press may own its motion. */
  public private(set) var held:Null<SimObject> = null;

  final payloads:Array<SimulatedSuctionPayload>;
  var sequence:Int = 0;
  var scripted = false;
  /** The payload, body index in its contact objects, and that body's pose in the cup link's frame when it sealed. */
  var sealedPayload:Null<SimulatedSuctionPayload> = null;
  var sealedIndex:Int = -1;
  final contactFrames:Null<Array<SuctionContactFrame>>;
  /** The gap sealing moves the part to, for a tool whose plans count on one; null leaves the part where it sealed. */
  final holdGap:Null<Float>;
  var sealedOffset:Null<Transform3> = null;

  public function new(simulation:Simulation,
      runtime:RobotRuntime,
      robotIndex:Int,
      linkIndex:Int,
      channel:Null<String>,
      payloads:Array<SimulatedSuctionPayload>,
      sealedKpa:Float = 80.0,
      ?sensorId:String,
      ?contactFrames:Array<SuctionContactFrame>,
      ?holdGap:Float) {
    if (simulation == null || runtime == null || robotIndex < 0 || linkIndex < 0 || payloads == null
      || (!Math.isFinite(sealedKpa) || !(sealedKpa > 0))) {
      throw "Simulated suction tool needs a simulation, robot, link, channel, payloads and a positive vacuum";
    }
    this.simulation = simulation;
    this.runtime = runtime;
    this.robotIndex = robotIndex;
    this.linkIndex = linkIndex;
    this.channel = channel;
    this.payloads = payloads;
    this.sensorId = sensorId;
    this.sealedKpa = sealedKpa;
    if (contactFrames != null && contactFrames.length == 0) throw "Suction needs at least one declared contact face";
    if (contactFrames != null) {
      for (face in contactFrames) {
        if (face == null || face.linkIndex < 0
          || face.linkFromContact == null) {
          throw "Suction contact face needs a carrier and frame";
        }
      }
    }
    this.contactFrames = contactFrames?.copy();
    if (holdGap != null && (!Math.isFinite(holdGap) || holdGap < 0))
      throw "Suction hold gap must be finite and not negative";
    this.holdGap = holdGap;
  }

  /** Root whose motion this tool currently owns, or null during another carrier's hold. */
  @:borrowed public function carriedObject():Null<SimObject> {
    var object = held;
    return (object != null
      && Int64.compare(simulation.objectCarrier(object).rawValue,
      simulation.linkBody(robotIndex, linkIndex).rawValue) == 0) ? object : null;
  }

  /** Turns a tool with no channel on or off; it seals or lets go after the next step. */
  public function actuate(on:Bool):Void {
    if (channel != null) throw "A suction tool with a control channel is worked through it";
    scripted = on;
  }

  public function afterSimulationStep(sourceTimestampNs:Int64):Void {
    var control = channel;
    var on = control == null ? scripted : switch runtime.channelValue(control) {
      case Digital(value):
        value;
      case _:
        throw 'Suction channel "$control" is not digital';
    };
    if (on && held == null) seal();
    else if (!on && held != null) release();
    var object = held;
    // When another carrier lets go, the seal resumes only while the sealed body is still where the cup sealed it.
    if (on && object != null && Int64.compare(simulation.objectCarrier(object).rawValue, Int64.ofInt(0)) == 0) {
      if (stillSealed()) carry(object, simulation.objectPose(object));
      else held = null;
    }
    var sensor = sensorId;
    if (sensor != null) {
      runtime.publishSensorFrame(sensor,
        [held == null ? 0.0 : sealedKpa],
        Int64.ofInt(++sequence),
        sourceTimestampNs,
        runtime.sourceClockId);
    }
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
    // The part stays where it is: moving it off the cup would drive it into whatever it rests on. Only a tool that
    // declares a gap eases it there, along the contact normal.
    var away = touched.normal;
    var toObject = new Vec3(contactPose.x - link.position[0],
      contactPose.y - link.position[1],
      contactPose.z - link.position[2]);
    if (away.dot(toObject) < 0.0) away = new Vec3(-away.x, -away.y, -away.z);
    // A fixture or another tool retains motion ownership during a newly observed handoff seal.
    var free = Int64.compare(simulation.objectCarrier(object).rawValue, Int64.ofInt(0)) == 0;
    var gap = holdGap, shift = free && gap != null ? Math.max(0.0, gap - touched.distance) : 0.0;
    var seated = new Transform3(pose.x + away.x * shift,
      pose.y + away.y * shift,
      pose.z + away.z * shift,
      pose.qx,
      pose.qy,
      pose.qz,
      pose.qw);
    if (free) carry(object, seated);
    held = object;
    sealedPayload = touched.payload;
    sealedIndex = touched.payload.contactObjects().indexOf(touched.contactObject);
    sealedOffset = relativePose(link.position,
      link.rotation,
      new Transform3(contactPose.x + away.x * shift,
      contactPose.y + away.y * shift,
      contactPose.z + away.z * shift,
      contactPose.qx,
      contactPose.qy,
      contactPose.qz,
      contactPose.qw));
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

  function forgetSeal():Void {
    sealedPayload = null;
    sealedIndex = -1;
    sealedOffset = null;
  }

  /** Resume an existing seal when a press lets go, using the measured root pose. */
  function carry(object:SimObject, pose:Transform3):Void {
    var link = simulation.linkPose(robotIndex, linkIndex);
    simulation.holdObjectOnLink(object, robotIndex, linkIndex, relativePose(link.position, link.rotation, pose));
  }

  /** Attaches an explicitly identified screw or part using the same holding path as contact sealing. */
  public function attach(object:SimObject, worldPose:Transform3):Void {
    if (object == null
      || held != null) {
      throw "Suction attach needs an unoccupied tool and a part pose";
    }
    var link = simulation.linkPose(robotIndex, linkIndex);
    simulation.holdObjectOnLink(object, robotIndex, linkIndex, relativePose(link.position, link.rotation, worldPose));
    held = object;
  }

  /** Changes the held part's pose through the existing link attachment. */
  public function placeHeld(worldPose:Transform3):Void {
    var object = held;
    if (object == null) throw "Suction placement needs a held part";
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
      if ((contactFrames == null && contact.linkIndex != linkIndex)
        || contact.otherKind != RobotContactOtherKind.Object || contact.distance > bestDistance) {
        continue;
      }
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
          if (Int64.compare(object.handle.rawValue, contact.otherObject) != 0) continue;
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
    var worldFromLink = Transform3.fromArrays(link.position, link.rotation);
    for (face in frames) {
      if (face.linkIndex == contact.linkIndex) {
        var world = worldFromLink.compose(face.linkFromContact);
        var axis = world.rotation().rotate(new Vec3(0, 1, 0));
        if (Math.abs(contact.normal.dot(axis)) < Math.cos(SEAL_TILT)) continue;
        if (Math.abs(contact.position.sub(world.translation()).dot(axis)) > REACH) continue;
        return axis;
      }
    }
    return null;
  }

  /** The object's pose in the frame of the link that carries it. */
  static function relativePose(linkPosition:Array<Float>, linkRotation:Array<Float>, object:Transform3):Transform3 {
    var link = new Transform3(linkPosition[0],
      linkPosition[1],
      linkPosition[2],
      linkRotation[0],
      linkRotation[1],
      linkRotation[2],
      linkRotation[3]);
    return link.inverse().compose(object);
  }
}
