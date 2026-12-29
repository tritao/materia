package materia.collision.kinematics;

import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionDistance;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.kinematics.AvoidancePair;
import materia.kinematics.BodyPairRelation;
import materia.kinematics.KinematicBodyPairs;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicSnapshot;
import materia.kinematics.KinematicState;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/** Parameters for transferring a described body and its mechanical follower. */
typedef BodyTransferSpec = {
  current:Transform3,
  target:Transform3,
  fixed:Bool,
  carrier:Int,
  contacts:Array<Int>,
  ?releasedPolicy:CollisionDescription
}

/**
 * A `KinematicModel`'s bodies in a `CollisionDescription` (CL-D1, CL-D3):
 * one described body per model body, the kit's rigid, adjacent and closure
 * pairs as rules, posed at a reference configuration and declared as one
 * articulation. Extra bodies can follow a model body rigidly (a tool in its
 * own group); they take that body's rules. `place` poses them all from a
 * snapshot of the model.
 */
class ModelBodies {
  /** Described body of each model body. */
  public final bodies:Array<Int>;
  /** Described bodies that follow a model body, and the model body each follows. */
  public final followers:Array<Int> = [];
  public final followed:Array<Int> = [];
  final snapshot:KinematicSnapshot;
  final poseScratch:Array<Float> = [for (_ in 0...7) 0.0];
  var articulation = -1;

  function new(final description:CollisionDescription,
      public final model:KinematicModel,
      public final name:String,
      bodies:Array<Int>,
      public final reference:KinematicState,
      public final referenceName:String) {
    this.bodies = bodies;
    snapshot = KinematicSnapshot(model);
  }

  /**
   * Bind authored link-named bodies without replacing their geometry. The
   * model's rigid, adjacent and closure pairs become rules, as in
   * `describe`, and a second body on one link follows it, as in `follow`.
   * A rule the description already authors for a pair is kept.
   */
  public static function bind(description:CollisionDescription,
      model:KinematicModel, reference:KinematicState):ModelBodies {
    if (reference.model != model) throw "Collision mapping needs a state of its model";
    final direct = [for (_ in 0...model.bodyCount()) -1];
    final result = ModelBodies(description, model, "description", direct, reference, "authored reference");
    for (i in 0...description.bodies.length) {
      final body = description.bodies[i];
      if (body.fixed) continue;
      final carrier = model.bodyIndex(body.name);
      if (carrier < 0) throw 'Collision body "${body.name}" needs a named mechanical carrier';
      if (direct[carrier] < 0) {
        direct[carrier] = i;
      }
      else {
        result.followers.push(i);
        result.followed.push(carrier);
      }
    }
    function structural(a:Int,
        b:Int, reason:CollisionPairStatus):Void if (description.bodyRule(a, b) == null) description.setBodyRule(a,
      b,
      CollisionPairRule.Allow,
      reason);
    for (pair in KinematicBodyPairs.of(model)) {
      if (direct[pair.a] >= 0
        && direct[pair.b] >= 0) {
        structural(direct[pair.a],
          direct[pair.b],
          reasonOf(pair.relation));
      }
    }
    for (i in 0...result.followers.length) {
      final follower = result.followers[i];
      final target = direct[result.followed[i]];
      structural(target, follower, CollisionPairStatus.Rigid);
      for (rule in description.bodyRules.copy()) {
        if (rule.rule != CollisionPairRule.Allow) continue;
        if (rule.a == target && rule.b != follower) structural(follower, rule.b, rule.reason);
        else if (rule.b == target && rule.a != follower) structural(rule.a, follower, rule.reason);
      }
    }
    return result;
  }

  /**
   * Adds `model`'s bodies to `description` in `group`, named
   * `name/bodyId`, posed at `reference` (called `referenceName`). With
   * `fixedRoots`, bodies rigid to a root of the model are fixed in the cell
   * (a robot bolted down); otherwise only the model's structure decides.
   */
  public static function describe(description:CollisionDescription,
      model:KinematicModel,
      name:String,
      group:Int,
      reference:KinematicState,
      referenceName:String,
      fixedRoots:Bool):ModelBodies {
    if (reference.model != model) throw 'Reference of "$name" must be a state of its model';
    final groups = KinematicBodyPairs.rigidGroups(model);
    final bodies = [for (body in 0...model.bodyCount()) description.addBody('$name/${model.bodyIds[body]}',
      group,
      fixedRoots && model.bodyParentJoint[groups[body]] < 0)];
    final result = ModelBodies(description, model, name, bodies, reference, referenceName);
    for (pair in KinematicBodyPairs.of(model)) {
      description.setBodyRule(bodies[pair.a],
        bodies[pair.b],
        CollisionPairRule.Allow,
        reasonOf(pair.relation));
    }
    result.poseDescription();
    return result;
  }

  /**
   * Adds a body in `group` that moves rigidly with model body `body` (a tool
   * on its flange link): it is rigid with that body and takes its rules.
   */
  public function follow(body:Int, followerName:String, group:Int):Int {
    return addFollower(body, followerName, group, true);
  }

  /** Carried stock follows the pose without inheriting structural contact exemptions. */
  public function carry(body:Int, followerName:String, group:Int):Int {
    final follower = addFollower(body, followerName, group, false);
    description.setHeldContacts(follower, []);
    return follower;
  }

  function addFollower(body:Int, followerName:String, group:Int, structural:Bool):Int {
    if (articulation >= 0) throw 'Bodies of "$name" are already declared as an articulation';
    final target = bodies[body];
    final follower = description.addBody('$name/$followerName',
      group,
      description.bodies[target].fixed,
      description.bodies[target].pose);
    if (structural) description.setBodyRule(target, follower, CollisionPairRule.Allow, CollisionPairStatus.Rigid);
    if (structural) {
      for (rule in description.bodyRules.copy()) {
        if (rule.rule != CollisionPairRule.Allow) continue;
        if (rule.a == target && rule.b != follower) description.setBodyRule(follower, rule.b, rule.rule, rule.reason);
        else if (rule.b == target && rule.a != follower) {
          description.setBodyRule(rule.a,
            follower, rule.rule, rule.reason);
        }
      }
    }
    followers.push(follower);
    followed.push(body);
    return follower;
  }

  /** Declares the bodies (and followers) as one articulation at the reference; call once all followers exist. */
  public function declare():Int {
    if (articulation < 0) articulation = description.addArticulation(name, all(), referenceName);
    return articulation;
  }

  /** Every described body of this model, followers last. */
  public function all():Array<Int> return [for (body in bodies.concat(followers)) if (body >= 0) body];

  /** An independently mutable mapping for a world's live copy of the description. */
  public function copyForDescription(live:CollisionDescription):ModelBodies {
    final result = ModelBodies(live, model, name, bodies.copy(), reference.copy(), referenceName);
    for (follower in followers) result.followers.push(follower);
    for (body in followed) result.followed.push(body);
    result.articulation = articulation;
    return result;
  }

  /** Model body followed by a described body, or -1 for independent geometry. */
  public function carrier(body:Int):Int {
    final direct = bodies.indexOf(body);
    if (direct >= 0) return direct;
    final follower = followers.indexOf(body);
    return follower < 0 ? -1 : followed[follower];
  }

  /** Transfer collision geometry and its mechanical follower together. */
  public function transfer(build:CollisionBuild, body:Int, spec:BodyTransferSpec):Void {
    if (build.description != description) throw "Transfer needs this mapping's live collision description";
    if (bodies.contains(body) || spec.carrier < -1
      || spec.carrier >= model.bodyCount()) {
      throw "Transfer needs an independent part and a valid mechanical carrier";
    }
    build.transferBody(body, spec.current, spec.target, spec.fixed, spec.contacts, spec.releasedPolicy);
    final follower = followers.indexOf(body);
    if (spec.carrier < 0) {
      if (follower >= 0) {
        followers.splice(follower, 1);
        followed.splice(follower, 1);
      }
    } else if (follower >= 0) {
      followed[follower] = spec.carrier;
    }
    else {
      followers.push(body);
      followed.push(spec.carrier);
    }
  }

  /** A state of the model at DOF values `q`, with the root poses of the reference (where the model sits in the cell). */
  public function state(q:Array<Float>):KinematicState {
    final state = KinematicState(model, q);
    for (body in 0...model.bodyCount()) {
      if (model.bodyParentJoint[body] < 0) {
        state.setRootPose(body,
          reference.rootPose(body));
      }
    }
    return state;
  }

  /** Update caller-owned scratch, including the reference's current root poses. */
  public function stateInto(q:Array<Float>, state:KinematicState):KinematicState {
    if (state == null || q == null || state.model != model
      || q.length != model.dofCount()) {
      throw "Collision scratch state has the wrong model or dimension";
    }
    for (i in 0...q.length) {
      if (!Math.isFinite(q[i])) throw "Collision coordinates must be finite";
      state.q[i] = q[i];
    }
    for (body in 0...model.bodyCount()) {
      if (model.bodyParentJoint[body] < 0) {
        state.setRootPose(body,
          reference.rootPose(body));
      }
    }
    return state;
  }

  /** Poses the built world's bodies of this model for `state` (its root poses included: see `state`). */
  public function place(build:CollisionBuild, state:KinematicState):Void {
    if (state.model != model) throw 'State must be of the model of "$name"';
    snapshot.evaluate(state);
    final poses = poseScratch;
    for (body in 0...bodies.length) {
      if (bodies[body] >= 0) {
        snapshot.bodyPoseInto(body, poses, 0);
        build.world.setBodyPoses(build.bodies[bodies[body]], poses);
      }
    }
    for (i in 0...followers.length) {
      snapshot.bodyPoseInto(followed[i], poses, 0);
      build.world.setBodyPoses(build.bodies[followers[i]], poses);
    }
  }

  /** Every body's pose for `state` (seven numbers each, in `all()` order): a pose set for batched checks. */
  public function poses(state:KinematicState):Array<Float> {
    final out:Array<Float> = [];
    posesInto(state, out);
    return out;
  }

  /** Write a batch pose set into caller-owned storage without allocating another array. */
  public function posesInto(state:KinematicState, out:Array<Float>):Void {
    snapshot.evaluate(state);
    var count = followers.length;
    for (body in bodies) {
      if (body >= 0) count++;
    }
    out.resize(7 * count);
    var offset = 0;
    for (body in 0...bodies.length) {
      if (bodies[body] >= 0) {
        snapshot.bodyPoseInto(body, out, offset);
        offset += 7;
      }
    }
    for (i in 0...followers.length) {
      snapshot.bodyPoseInto(followed[i], out, offset);
      offset += 7;
    }
  }

  /**
   * Avoidance pairs for this model (COLLISION.md CL5) from a built world's
   * distances: each pair with a body of this model, as model bodies (a side
   * outside it, or a follower such as the tool, maps to its model body or
   * -1), with the pair's safety margin and influence distance.
   */
  public function avoidancePairs(build:CollisionBuild,
      found:Array<CollisionDistance>, safety:Float, influence:Float):Array<AvoidancePair> {
    function modelBody(worldBody:Int):Int {
      final described = build.bodyOf(worldBody);
      if (described < 0) return -1;
      final direct = bodies.indexOf(described);
      if (direct >= 0) return direct;
      final follower = followers.indexOf(described);
      return follower >= 0 ? followed[follower] : -1;
    }
    final pairs:Array<AvoidancePair> = [];
    for (d in found) {
      final a = modelBody(d.bodyA);
      final b = modelBody(d.bodyB);
      if (a < 0 && b < 0) continue;
      pairs.push(AvoidancePair(a,
        b,
        Vec3(d.pointA[0], d.pointA[1], d.pointA[2]),
        Vec3(d.pointB[0], d.pointB[1], d.pointB[2]),
        Vec3(d.normal[0], d.normal[1], d.normal[2]),
        d.distance,
        {safety: safety, influence: influence}));
    }
    return pairs;
  }

  function poseDescription():Void {
    snapshot.evaluate(reference);
    for (body in 0...bodies.length) description.bodies[bodies[body]].pose = snapshot.bodyPose(body);
  }

  static function reasonOf(relation:BodyPairRelation):CollisionPairStatus {
    return switch relation {
      case BodyPairRelation.Rigid:
        CollisionPairStatus.Rigid;
      case BodyPairRelation.Adjacent:
        CollisionPairStatus.Adjacent;
      case _:
        CollisionPairStatus.Closure;
    }
  }
}
