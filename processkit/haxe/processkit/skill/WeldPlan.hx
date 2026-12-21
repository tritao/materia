package processkit.skill;

import robotkit.skill.*;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;


/**
 * How a weld is run: the arc (wire speed in metres per minute, voltage in volts), the travel speed along the path
 * in metres per second, and the sequence around it. The torch comes in from `approach` metres out along the wire, strikes
 * the arc at the start and holds until it is established, dwells `startDwell` seconds, travels the path, dwells
 * `craterDwell` seconds at its end to fill the crater, stops the wire, lets the arc burn back for `burnback` seconds
 * and goes out again.
 */
typedef WeldParameters = {
  var wireSpeed:Float;
  var voltage:Float;
  var travelSpeed:Float;
  var approach:Float;
  var startDwell:Float;
  var craterDwell:Float;
  var burnback:Float;
  /** Optional spatial weave; its material direction comes from each CAD segment's open side. */
  @:optional var weave:motionkit.path.WeaveProfile;
}

/**
 * One straight piece of a weld path: the poses of the wire tip at its two ends (+Z along the wire out of the torch, +X
 * along the direction of travel), in the plan's frame. The torch holds its orientation from `start` to `stop`. `name` says
 * which seam it lies along, for messages; `open`, when given, is the unit vector pointing out of the corner into the open
 * side (the bisector of the two faces' outward normals), along which the torch can also come in and leave.
 */
class WeldSegment {
  public final start:Transform3;
  public final stop:Transform3;
  public final name:String;
  public final open:Null<Vec3>;
  public final joint:Null<processkit.WeldJointGeometry>;

  public function new(start:Transform3, stop:Transform3, ?name:String, ?open:Vec3,
      ?joint:processkit.WeldJointGeometry) {
    if (start == null || stop == null) throw "A weld segment needs a start and a stop";
    if (!(stop.translation().sub(start.translation()).norm() > 1e-6)) throw "A weld segment needs a length";
    this.start = start;
    this.stop = stop;
    this.name = name == null ? "" : name;
    this.open = open;
    this.joint = joint;
  }

  public function length():Float return stop.translation().sub(start.translation()).norm();
}

/**
 * A weld to run: a path of segments, each starting where the one before ends (a straight seam is one segment, the four
 * sides of a tube four), and the parameters. The arc is struck at the start of the first segment, stays up along the
 * whole path and ends at the end of the last; where one segment's orientation differs from the next one's the torch
 * turns between them as it passes the corner.
 */
class WeldPlan {
  /** Positions of consecutive segments this close are joined, in metres. */
  public static inline var JOIN:Float = 1e-5;
  /**
   * The least time the arc burns back with the wire stopped before it is switched off, in seconds. With none, wire and
   * arc would stop at the same instant and the wire would stick in the pool (the arc model does not flag that, a real
   * supply's burnback does it).
   */
  public static inline var MIN_BURNBACK:Float = 0.05;

  public final segments:Array<WeldSegment>;
  public final parameters:WeldParameters;
  /** Spatial weave coordinates in the complete derived pass, across run cuts. */
  public final weaveStart:Float;
  public final weaveTotal:Float;

  public function new(segments:Array<WeldSegment>, parameters:WeldParameters, weaveStart:Float = 0.0,
      ?weaveTotal:Float) {
    if (segments == null
      || segments.length == 0 || parameters == null) throw "A weld plan needs segments and parameters";
    for (index in 1...segments.length) if (segments[index].start.translation().sub(segments[index
      - 1].stop.translation()).norm() > JOIN) throw 'Weld segment $index does not start where the one before it ends';
    if (!(parameters.wireSpeed > 0)
      || !(parameters.voltage > 0) || !(parameters.travelSpeed > 0) || !(parameters.approach > 0)
      || !(parameters.startDwell >= 0) || !(parameters.craterDwell >= 0) || !(parameters.burnback
      >= MIN_BURNBACK))
      throw 'A weld plan needs positive wire speed, voltage, travel speed and approach, dwells of zero or more, and a burnback of at least $MIN_BURNBACK s';
    this.segments = segments.copy();
    this.parameters = parameters;
    this.weaveStart = weaveStart;
    this.weaveTotal = weaveTotal == null ? length() : cast weaveTotal;
    if (!Math.isFinite(weaveStart) || weaveStart < 0 || !Math.isFinite(this.weaveTotal)
      || weaveStart + length() > this.weaveTotal + 1e-10) throw "Invalid complete-pass weave coordinates";
  }

  /** A plan for one straight seam from `start` to `stop`. */
  public static function straight(start:Transform3,
      stop:Transform3, parameters:WeldParameters):WeldPlan return new WeldPlan([new WeldSegment(start, stop)],
    parameters);

  /** Where the path starts and ends. */
  public function start():Transform3 return segments[0].start;
  public function stop():Transform3 return segments[segments.length - 1].stop;

  /** The length of the segments together. */
  public function length():Float {
    var sum = 0.0;
    for (segment in segments) sum += segment.length();
    return sum;
  }

  /** Separate checked deposition runs after deriving the full pass geometry.
   * Face-offset mitres, CAD root priors and every retained segment stay exact. */
  public function portion(from:Int, to:Int):WeldPlan {
    if (from < 0 || to <= from || to > segments.length) throw "Weld portion lies outside its authored pass";
    var before = weaveStart;
    for (index in 0...from) before += segments[index].length();
    return new WeldPlan(segments.slice(from, to), parameters, before, weaveTotal);
  }

  /** Reverse travel and its push angle while keeping the wire's component in the faces' cross-section. */
  public function reversed():WeldPlan {
    var reversedSegments:Array<WeldSegment> = [];
    for (index in 0...this.segments.length) {
      var segment = this.segments[this.segments.length - index - 1];
      var travel = segment.stop.translation().sub(segment.start.translation()).normalized();
      function reversed(rotation:Quat):Quat {
        var wire = rotation.rotate(new Vec3(0.0, 0.0, 1.0));
        var crossSection = wire.sub(travel.scale(wire.dot(travel))).normalized();
        return Quat.fromAxisAngle(crossSection, Math.PI).multiply(rotation);
      }
      reversedSegments.push(new WeldSegment(Transform3.from(segment.stop.translation(),
        reversed(segment.stop.rotation())),
        Transform3.from(segment.start.translation(), reversed(segment.start.rotation())),
        segment.name,
        segment.open,
        segment.joint == null ? null : segment.joint.reversed()));
    }
    return new WeldPlan(reversedSegments, parameters, Math.max(0.0, weaveTotal - weaveStart - length()), weaveTotal);
  }

  /** Change the torch's viewing side without moving the authored joint or wire axis. */
  public function rolled(angle:Float):WeldPlan {
    if (!Math.isFinite(angle)) throw "Weld roll must be finite";
    var spin = Quat.fromAxisAngle(new Vec3(0.0, 0.0, 1.0), angle);
    return new WeldPlan([for (segment in segments) new WeldSegment(Transform3.from(segment.start.translation(),
      segment.start.rotation().multiply(spin)),
      Transform3.from(segment.stop.translation(), segment.stop.rotation().multiply(spin)), segment.name, segment.open,
      segment.joint)], parameters, weaveStart, weaveTotal);
  }

  /** The plan in the frame `frame_T_this` leads to: its poses become `frame_T_this * pose`. */
  public function transformed(frame_T_this:Transform3):WeldPlan return new WeldPlan([for (segment in segments)
    new WeldSegment(frame_T_this.compose(segment.start),
    frame_T_this.compose(segment.stop),
    segment.name,
    segment.open == null ? null : frame_T_this.transformVectorVec(segment.open),
    segment.joint == null ? null : segment.joint.transformed(frame_T_this))],
    parameters, weaveStart, weaveTotal);
}
