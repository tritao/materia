package materia.robot.collision;

import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMarginClass;
import materia.collision.CollisionMargins;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.CollisionWorld;
import materia.collision.kinematics.ModelBodies;
import materia.robot.collision.RobotCollision.RobotCollisionOptions;
import materia.robot.collision.RobotCollision;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Ownership is independent of a hull's name and its pose in a snapshot. */
enum CollisionOwner {
  Mechanism(controller:String, link:String);
  Fixture;
  Loose;
  Held(controller:String, link:String);
}

/** Ownership and tool identity supplement the collision description; geometry does not. */
typedef CollisionOwnership = {
  var owner:CollisionOwner;
}

/**
 * One cell description for static, process and conservative motion checks.
 * Poses and ownership are supplied by the current CAD or simulation snapshot;
 * fixtures and loose stock never become part of an articulation merely by
 * intersecting its reference pose. Named pair data owns contact permissions.
 */
class CollisionSceneBuilder {
  public final description:CollisionDescription;
  public final bodies:ModelBodies;
  public final reference:Array<Float>;
  public final ownership:Map<String, CollisionOwnership> = Map();
  public final objects:Map<String, Int> = Map();
  final memberBodies:Map<String, Int> = Map();
  var sealed = false;

  public function new(public final arm:KinematicGroup,
      reference:Array<Float>,
      public final owner:String,
      margin:Float,
      ?observed:materia.kinematics.KinematicState,
      ?hulls:Array<materia.robot.collision.RobotCollision.RobotLinkShape>) {
    if (owner == null || owner == "" || !Math.isFinite(margin)
      || margin < 0) {
      throw "Cell collision scene needs an owner and finite nonnegative margin";
    }
    this.reference = reference.copy();
    description = CollisionDescription(margin);
    if (observed != null) {
      if (observed.model.dofCount() != arm.model.dofCount()) throw "Observed state belongs to another mechanism";
      for (dof in 0...arm.model.dofCount()) {
        if (observed.model.dofId(dof)
          != arm.model.dofId(dof)) {
          throw "Observed state uses a different DOF ordering";
        }
      }
    }
    final state = arm.stateOf(reference, observed?.q);
    final options = RobotCollisionOptions(owner) {
      reference = state.q,
      linkGroup = CollisionMarginClass.Installed,
      referenceName = "cell snapshot",
      declareArticulation = false
    };
    if (hulls != null) options.linkShapes = hulls;
    final converted = RobotCollision.describe(description, arm.robot, options);
    bodies = converted.bodies;
    // Preserve the source's stable object ids; the adapter owns all geometry and adjacency.
    if (hulls != null) {
      for (i in 0...hulls.length) {
        final index = converted.sourceObjects[i];
        final before = description.objects[index];
        description.objects[index] = materia.collision.DescribedObject(hulls[i].name,
          before.body,
          before.offset,
          before.geometry,
          {
            inflation: before.inflation,
            source: before.source,
            member: before.member,
            tool: before.tool
          });
      }
    }
    // The other coordinates are held by this snapshot. In particular a
    // stopped mobile wheel is not a moving obstacle to its support floor.
    for (index in bodies.all()) {
      final before = description.bodies[index];
      final fixed = !arm.moves(bodies.model.bodyIds[bodies.carrier(index)]);
      if (before.fixed != fixed) {
        description.bodies[index] = materia.collision.DescribedBody(before.name,
          before.group,
          fixed,
          before.pose);
      }
    }
    description.note('Controller "$owner" holds coordinates outside the selected motion at the supplied snapshot');
    for (i in 0...description.objects.length) objects.set(description.objects[i].name, i);
  }

  /** Tool identity follows the margin class its source adapter gave the object's body. */
  function toolClass(object:materia.collision.DescribedObject):Bool return object.body >= 0
    && description.bodies[object.body].group == CollisionMarginClass.Tool;

  /** Ownership facts for an object already emitted by a canonical source adapter. */
  public function identify(id:String, owner:CollisionOwner):Void {
    final index = object(id);
    ownership.set(id, {owner: owner});
    final object = description.objects[index];
    description.objects[index] = materia.collision.DescribedObject(object.name,
      object.body,
      object.offset,
      object.geometry,
      {
        inflation: object.inflation,
        source: object.source,
        member: object.member,
        tool: toolClass(object)
      });
    memberBodies.set(description.objects[index].member, description.objects[index].body);
  }

  public function add(id:String,
      owner:CollisionOwner,
      vertices:Array<Float>,
      ?at:Transform3,
      tool:Bool = false,
      ?member:String):Void {
    if (vertices == null || vertices.length < 12 || vertices.length % 3 != 0) throw "Cell hull needs xyz vertices";
    for (value in vertices) {
      if (!Math.isFinite(value)) throw 'Cell hull "$id" has a nonfinite vertex';
    }
    addGeometry(id, owner, CollisionGeometry.Convex(vertices.copy()), at, tool, member);
  }

  /** Primitives and CAD hulls share the description's ownership and pair-policy path. */
  public function addGeometry(id:String,
      owner:CollisionOwner,
      geometry:CollisionGeometry,
      ?at:Transform3,
      tool:Bool = false,
      ?member:String):Void {
    if (sealed) throw "Cell collision scene is already built";
    if (objects.exists(id)) throw 'Duplicate cell collision id "$id"';
    var offset = at ?? Transform3.identity();
    final group:Int = switch owner {
      case Held(_, _):
        CollisionMarginClass.Held;
      case Mechanism(controller, _):
        if (controller == this.owner)
          (if (tool) CollisionMarginClass.Tool else CollisionMarginClass.Installed) else CollisionMarginClass.Air;
      case Loose:
        CollisionMarginClass.Work;
      case Fixture:
        CollisionMarginClass.Air;
    };
    var body:Int;
    final physical = member ?? id;
    final existing = memberBodies.get(physical);
    if (existing != null) {
      body = existing;
      final bodyPose = description.bodies[body].pose;
      switch owner {
        case Mechanism(controller, _) | Held(controller, _):
          if (controller != this.owner) offset = bodyPose.inverse().compose(offset);
        case Fixture | Loose:
          offset = bodyPose.inverse().compose(offset);
      }
    } else {
      switch owner {
        case Mechanism(controller, link) | Held(controller, link):
          if (controller == this.owner) {
            final index = bodies.model.bodyIndex(link);
            if (index < 0) throw 'Hull "$id" has unknown link "$link"';
            body = switch owner {
              case Held(_, _):
                bodies.carry(index, physical, group);
              case _:
                bodies.follow(index, physical, group);
            };
          } else {
            body = description.addBody(physical, group, true, offset);
            offset = Transform3.identity();
          }
        case Fixture | Loose:
          body = description.addBody(physical, group, true, offset);
          offset = Transform3.identity();
      }
    }
    memberBodies.set(physical, body);
    objects.set(id,
      description.addObject(id, body, offset, geometry, {
        inflation: 0,
        source: "cell CAD/simulation hull",
        member: physical,
        tool: tool
      }));
    ownership.set(id, {owner: owner});
  }

  public function pair(first:String,
      second:String,
      rule:CollisionPairRule,
      reason:CollisionPairStatus,
      ?margin:Float,
      ?contactMargin:Float):Void {
    if (sealed) throw "Cell collision scene is already built";
    final a = object(first);
    final b = object(second);
    description.setObjectRule(a, b, rule, reason);
    description.setObjectMargins(a, b, margin, contactMargin);
  }

  /** Held parts cannot inherit structural or reference-overlap exemptions. */
  public function payload(id:String,
      contacts:Array<String>,
      rule:CollisionPairRule,
      reason:CollisionPairStatus,
      contactMargin:Float):Void {
    final held = object(id);
    description.setHeldContacts(description.objects[held].body,
      [for (i in 0...description.objects.length) if (contacts.contains(description.objects[i].name)
      || contacts.contains(description.objects[i].member)) i],
      rule,
      reason,
      contactMargin);
  }

  public function contacts(members:Array<String>):Array<String> {
    final result:Array<String> = [];
    for (object in description.objects) {
      if (members.contains(object.member)) result.push(object.name);
    }
    return result;
  }

  /** Every convex piece of the supplied physical CAD members, without interpreting object names. */
  public function memberObjects(members:Array<String>):Array<Int> return [for (name in contacts(members)) object(name)];

  public function toolObjects():Array<Int> {
    final result:Array<Int> = [];
    for (i in 0...description.objects.length) {
      if (description.objects[i].tool) result.push(i);
    }
    return result;
  }

  public function object(id:String):Int {
    final found = objects.get(id);
    if (found == null) throw 'Cell collision scene has no object "$id"';
    return found;
  }

  /** Register identities emitted by a source adapter; the description retains all geometry. */
  public function register(indices:Array<Int>, owner:CollisionOwner):Void {
    if (sealed) throw "Cell collision scene is already built";
    for (index in indices) {
      if (index < 0 || index >= description.objects.length) throw "Collision adapter returned an unknown object";
      final object = description.objects[index];
      if (objects.exists(object.name)) throw 'Duplicate cell collision id "${object.name}"';
      objects.set(object.name, index);
      ownership.set(object.name, {owner: owner});
      description.objects[index] = materia.collision.DescribedObject(object.name,
        object.body,
        object.offset,
        object.geometry,
        {
          inflation: object.inflation,
          source: object.source,
          member: object.member,
          tool: toolClass(object)
        });
      memberBodies.set(object.member, object.body);
    }
  }

  public function margins(contact:Bool = false):CollisionMargins return contact
    ? description.contactMargins : description.margins;

  public function build(world:CollisionWorld):CollisionBuild {
    sealed = true;
    bodies.declare();
    final build = description.build(world);
    return build;
  }

  /** The same geometry and named pair policy through RobotKit's process adapter. */
  public function clearance(makeWorld:() -> CollisionWorld):materia.robot.collision.CollisionClearance {
    sealed = true;
    bodies.declare();
    return materia.robot.collision.CollisionClearance(arm, description, reference, makeWorld, bodies);
  }
}
