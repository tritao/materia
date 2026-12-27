package robotkit.planning;

import collisionkit.CollisionGeometry;
import collisionkit.CollisionMargins;
import collisionkit.CollisionPairRule;
import collisionkit.CollisionPairStatus;
import collisionkit.CollisionWorld;
import spatialkit.Transform3;

private class CellBody {
  public final index:Int;
  public var pose:Transform3;
  public var parent:Null<String>;
  public var relative:Transform3;
  public final fixed:Bool;

  public function new(index:Int, pose:Transform3, parent:Null<String>, relative:Transform3, fixed:Bool) {
    this.index = index;
    this.pose = pose;
    this.parent = parent;
    this.relative = relative;
    this.fixed = fixed;
  }
}

/**
 * A continuous planning scene. CollisionKit owns geometry queries; this owner
 * supplies kinematic poses and attachments, without a rigid-body solver.
 * Robot reach/IK remains the caller's robot-model responsibility.
 */
class KinematicCell implements std.Disposable {
  final world:CollisionWorld;
  final margins:CollisionMargins;
  final bodies:Map<String, CellBody> = [];
  var disposed = false;
  // Poses/attachments are authoritative here. The private collision world is
  // a query cache; observations need no native work until a query consumes it.
  var posesDirty = false;
  public private(set) var timeSeconds = 0.0;

  public function new(world:CollisionWorld, clearanceM:Float) {
    if (world == null || world.bodyCount() != 0) throw "Kinematic cell requires an empty collision world";
    this.world = world;
    margins = CollisionMargins.uniform(clearanceM);
  }

  public function add(id:String,
      pose:Transform3,
      ?hulls:Array<Array<Float>>,
      fixed:Bool = false,
      ?primitives:Array<{pose:Transform3, geometry:CollisionGeometry}>):Void {
    live();
    validate(pose);
    if (id == null || id == "" || bodies.exists(id)) throw "Cell body identity must be nonempty and unique";
    // Validate authored input before allocating any world bodies or objects.
    if (hulls != null) {
      for (hull in hulls) {
        if (hull == null || hull.length < 12 || hull.length % 3 != 0) throw "Cell needs complete convex hull vertices";
        for (value in hull) {
          if (!Math.isFinite(value)) throw "Cell hull is not finite";
        }
      }
    }
    if (primitives != null) {
      for (piece in primitives) {
        validate(piece.pose);
        var values = switch piece.geometry {
          case Box(x, y, z): [x, y, z];
          case Sphere(r): [r];
          case Capsule(r, h) | Cylinder(r, h):
            if (!Math.isFinite(h) || h < 0) throw "Cell axial primitive needs finite nonnegative half length";
            [r];
          case _: throw "Cell primitive path supports boxes, spheres, cylinders and capsules";
        };
        for (value in values) {
          if (!Math.isFinite(value) || value <= 0)
            throw "Cell primitive dimensions must be finite and positive";
        }
      }
    }
    var index = world.addBody(0);
    world.setBodyStatic(index, fixed);
    world.setBodyPose(index, pose);
    if (hulls != null) {
      for (hull in hulls) world.add(index, Transform3.identity(), Convex(hull.copy()));
    }
    if (primitives != null) {
      for (piece in primitives) world.add(index, piece.pose, piece.geometry);
    }
    bodies.set(id, new CellBody(index, pose, null, Transform3.identity(), fixed));
  }

  public function pose(id:String):Transform3 {
    var body = get(id);
    var parentId = body.parent;
    return parentId == null ? body.pose : pose(parentId).compose(body.relative);
  }

  public function parent(id:String):Null<String> return get(id).parent;

  /**
   * Accept an external observation or a qualified robot FK sample. This is
   * a pose update, not a certificate for the path between observations.
   * The external motion owner supplies that proof and advances the clock.
   */
  public function observe(id:String, pose:Transform3):Void {
    observeAll([{id: id, pose: pose}]);
  }

  public function observeAll(observations:Array<{id:String, pose:Transform3}>):Void {
    live();
    var seen:Map<String, Bool> = [];
    for (observation in observations) {
      validate(observation.pose);
      var body = get(observation.id);
      if (seen.exists(observation.id) || body.fixed || body.parent != null)
        throw "External poses need distinct free movable roots";
      seen.set(observation.id, true);
    }
    for (observation in observations) get(observation.id).pose = observation.pose;
    if (observations.length > 0) posesDirty = true;
  }

  /** Named designed interfaces only; other objects remain checked. */
  public function allowInterface(first:String, second:String):Void
    world.setBodyRule(get(first).index, get(second).index, CollisionPairRule.Allow,
      CollisionPairStatus.DeclaredContact);

  /**
   * Transfer at a qualified measured mating frame, preserving the current pose.
   * No tool lock/identity claim is made here: use ToolChangeTransaction for that.
   */
  public function attach(child:String,
      parent:String,
      childMate:Transform3,
      parentMate:Transform3,
      positionLimitM:Float,
      angleLimitRad:Float):Void {
    live();
    validate(childMate);
    validate(parentMate);
    if (!Math.isFinite(positionLimitM) || positionLimitM <= 0 || !Math.isFinite(angleLimitRad) || angleLimitRad <= 0)
      throw "Attachment requires positive finite mating limits";
    var body = get(child), ancestor:Null<String> = parent;
    get(parent);
    if (body.fixed) throw "A fixed cell body cannot be transferred";
    while (ancestor != null) {
      if (ancestor == child) throw "Cell attachment would create a cycle";
      ancestor = get(ancestor).parent;
    }
    var before = pose(child), destination = pose(parent), a = before.compose(childMate);
    var b = destination.compose(parentMate);
    if (a.translation().sub(b.translation()).norm() > positionLimitM
      || a.rotation().angularDistance(b.rotation()) > angleLimitRad) {
      throw "Cell attachment mating frames exceed their limits";
    }
    body.relative = destination.inverse().compose(before);
    body.parent = parent;
    posesDirty = true;
  }

  /** Release ownership at the current world pose; the shared clock is unchanged. */
  public function detach(child:String):Void {
    var body = get(child), before = pose(child);
    body.parent = null;
    body.pose = before;
    posesDirty = true;
  }

  /**
   * Translate a free body with constant attitude. Each edge is conservatively
   * inflated by its entire displacement, so a thin obstacle between samples
   * cannot be skipped. Rotation belongs to the robot's certified joint planner.
   * The caller may step a process/physics owner on the same clock at each sample.
   */
  public function translate(id:String,
      target:Transform3,
      durationSeconds:Float,
      maximumStepM:Float,
      ?onStep:(Float) -> Void):Void {
    live();
    validate(target);
    var body = get(id), start = pose(id);
    if (body.fixed || body.parent != null) throw "Only a free movable root can be commanded";
    if (start.rotation().angularDistance(target.rotation()) > 1e-8)
      throw "Cell translation cannot certify an attitude change";
    if (!Math.isFinite(durationSeconds) || durationSeconds <= 0 || !Math.isFinite(maximumStepM) || maximumStepM <= 0)
      throw "Cell motion requires positive finite duration and step length";
    var delta = target.translation().sub(start.translation()), length = delta.norm();
    var samples = Math.max(1, Math.ceil(length / maximumStepM));
    if (!Math.isFinite(samples) || samples > 1000000) throw "Cell motion exceeds one million edge checks";
    var count = samples.toInt(), dt = durationSeconds / count;
    for (step in 1...count + 1) {
      synchronize();
      var inflation = [for (_ in 0...world.bodyCount()) 0.0];
      for (name in bodies.keys()) {
        if (root(name) == id) inflation[get(name).index] = length / count;
      }
      var violation = world.violation(margins, inflation);
      if (violation != null) throw 'Kinematic path blocked by objects ${violation.a}/${violation.b}';
      body.pose = Transform3.from(start.translation().add(delta.scale(step / count)), start.rotation());
      posesDirty = true;
      synchronize();
      timeSeconds += dt;
      if (onStep != null) onStep(dt);
    }
  }

  public function wait(seconds:Float, ?onStep:(Float) -> Void):Void {
    live();
    if (!Math.isFinite(seconds) || seconds <= 0) throw "Cell wait requires positive finite duration";
    timeSeconds += seconds;
    if (onStep != null) onStep(seconds);
  }

  public function check():Void {
    synchronize();
    var violation = world.violation(margins);
    if (violation != null) throw 'Cell collision between objects ${violation.a}/${violation.b}';
  }

  public function dispose():Void {
    if (!disposed) {
      world.dispose();
      disposed = true;
    }
  }

  function root(id:String):String {
    var p = get(id).parent;
    return p == null ? id : root(p);
  }

  function synchronize():Void {
    live();
    if (!posesDirty) return;
    for (id in bodies.keys()) world.setBodyPose(get(id).index, pose(id));
    posesDirty = false;
  }

  function get(id:String):CellBody {
    live();
    var result = bodies.get(id);
    if (result == null) throw 'Unknown cell body "$id"';
    return result;
  }

  function live():Void {
    if (disposed) throw "Kinematic cell is disposed";
  }

  static function validate(p:Transform3):Void {
    for (v in [p.x, p.y, p.z, p.qx, p.qy, p.qz, p.qw]) {
      if (!Math.isFinite(v)) throw "Cell pose must be finite";
    }
    if (Math.abs(p.qx * p.qx + p.qy * p.qy + p.qz * p.qz + p.qw * p.qw - 1) > 1e-6)
      throw "Cell pose needs a unit quaternion";
  }
}
