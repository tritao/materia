package materia.robot.collision;

import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.kinematics.ModelBodies;
import materia.kinematics.KinematicModel;
import materia.kinematics.KinematicState;
import materia.robot.kinematics.RobotKinematics;
import materia.robot.model.CollisionShape;
import materia.robot.model.RobotModel;
import materia.robot.tool.Tool;
import materia.spatial.Transform3;

/** A named source shape on a robot link, using the shared CollisionShape vocabulary. */
class RobotLinkShape {
  /** Optional margin class on a follower body; -1 keeps the link's class. */
  public final group:Int;
  public final member:String;

  public function new(public final link:Int, public final name:String, public final shape:CollisionShape,
      group:Int = -1, ?member:String) {
    this.group = group;
    this.member = member ?? name;
  }
}

/** How `RobotCollision.describe` places and groups a robot. */
class RobotCollisionOptions {
  /** Pair-class groups (CL-D4) of the links and of the tool. */
  public var linkGroup:Int = 0;
  public var toolGroup:Int = 1;
  /** A robot bolted down: its root link, and what is rigid to it, is fixed in the cell. */
  public var fixedBase:Bool = true;
  /** Where the robot's root sits in the cell (identity when null). */
  public var rootPose:Null<Transform3> = null;
  /** The reference configuration, as DOF values of the compiled model (zero, within limits, when null). */
  public var reference:Null<Array<Float>> = null;
  /** What the reference is called in the report (e.g. "home"). */
  public var referenceName:String = "zero";
  public var linkShapes:Null<Array<RobotLinkShape>> = null;
  public var tool:Null<Tool> = null;
  /** The flange frame the tool's geometry is in; else `toolLink`'s frame. */
  public var toolFrame:Null<String> = null;
  public var toolLink:Null<String> = null;
  /** The runtime blueprint's self-collision flag: simulation-only, recorded when off (CL-D10). */
  public var selfCollision:Bool = true;
  /** A cell builder can add follower bodies before declaring the articulation. */
  public var declareArticulation:Bool = true;

  public function new(public final name:String) {}
}

/** Tool body index and described tool shape object IDs for RobotCollisionBodies. */
typedef RobotCollisionTool = {
  body:Int,
  objects:Array<Int>
}

/** A robot in a `CollisionDescription`: its model bodies, and the described objects of its shapes, hulls and tool. */
class RobotCollisionBodies {
  /** Per link, the described objects of its shapes, in `collisionShapes` order. */
  public final shapes:Array<Array<Int>>;
  /** Stable object ids of explicitly supplied live source shapes. */
  public final sourceObjects:Array<Int>;
  /** The tool's described body (following its flange link), or -1. */
  public final toolBody:Int;
  public final toolObjects:Array<Int>;

  public function new(public final robot:RobotModel,
      public final model:KinematicModel,
      public final bodies:ModelBodies,
      shapes:Array<Array<Int>>,
      public final hulls:Array<Int>,
      tool:RobotCollisionTool,
      sourceObjects:Array<Int>) {
    this.shapes = shapes;
    this.sourceObjects = sourceObjects;
    this.toolBody = tool.body;
    this.toolObjects = tool.objects;
  }

  /** The described body of a link. */
  public function linkBody(link:String):Int {
    final body = model.bodyIndex(link);
    if (body < 0) throw 'Robot "${bodies.name}" has no link "$link"';
    return bodies.bodies[body];
  }
}

/**
 * A RobotKit robot's collision geometry (COLLISION.md CL3a): one body per
 * link from the compiled model, the kit's rigid, adjacent and closure pairs
 * as rules, link primitives and hulls, the tool on a body of its own group
 * following its flange link (hull padding as inflation), and the robot as
 * one articulation at its reference configuration.
 *
 * Contact settings are mapped per CL-D10: `ShapeContact` and the
 * blueprint's self-collision opt-out are simulation-only and are recorded as
 * ignored; each `ContactPair` becomes an allow rule with the reason
 * "declared contact". A link's mesh reference (`collisionGeometry`) is
 * recorded and left out: meshes are not loaded.
 */
class RobotCollision {
  public static function describe(description:CollisionDescription,
      robot:RobotModel, options:RobotCollisionOptions):RobotCollisionBodies {
    final model = RobotKinematics.compile(robot);
    final reference = KinematicState(model, options.reference ?? zeroWithinLimits(model));
    if (options.rootPose != null) {
      final root = options.rootPose;
      for (body in 0...model.bodyCount()) {
        if (model.bodyParentJoint[body] < 0) {
          reference.setRootPose(body,
            root.compose(model.bodyRootPoses[body]));
        }
      }
    }
    final name = options.name;
    final bodies = ModelBodies.describe(description,
      model,
      name,
      options.linkGroup,
      reference,
      options.referenceName,
      options.fixedBase);
    if (!options.selfCollision)
      description.note('Robot "$name": the simulation\'s self-collision opt-out is simulation-only and ignored (CL-D10)');

    final shapes:Array<Array<Int>> = [];
    final hulls:Array<Int> = [];
    for (link in robot.links) {
      final body = bodies.bodies[model.bodyIndex(link.id)];
      final objects:Array<Int> = [];
      for (index in 0...(options.linkShapes == null ? link.collisionShapes.length : 0)) {
        final shape = link.collisionShapes[index];
        final object = description.addObject(shape.name == "" ? '$name/${link.id}/shape$index' : '$name/${shape.name}',
          body, offsetOf(shape), shape.geometry, {inflation: shape.inflation,
          source: switch shape.geometry {
            case Convex(_):
              "hull";
            case _:
              "primitive";
          }
        });
        objects.push(object);
        if (shape.geometry is Convex(_)) {
          hulls.push(object);
        }
        final simulationOnly = switch shape.contact {
          case Layers:
            false;
          case _:
            true;
        }
        if (simulationOnly)
          description.note('Robot "$name": the contact setting ${shape.contact} of ${link.id} shape $index is simulation-only and ignored (CL-D10)');
      }
      shapes.push(objects);
      if (link.collisionGeometry != null)
        description.note('Robot "$name": link ${link.id} references mesh "${link.collisionGeometry}", which is not loaded');
    }
    function linkIndex(id:String):Int {
      for (i in 0...robot.links.length) {
        if (robot.links[i].id == id) return i;
      }
      throw 'Robot "$name" has no link "$id"';
    }
    if (options.linkShapes == null) {
      for (pair in robot.contactPairs) {
        final a = shapes[linkIndex(pair.linkA)][pair.shapeA];
        final b = shapes[linkIndex(pair.linkB)][pair.shapeB];
        description.setObjectRule(a, b, CollisionPairRule.Allow, CollisionPairStatus.DeclaredContact);
      }
    }

    final sourceObjects:Array<Int> = [];
    final hullBodies = Map<String, Int>();
    for (hull in options.linkShapes ?? []) {
      final invalid = hull.shape.validate();
      if (invalid != null) throw invalid;
      if (hull.link < 0 || hull.link >= robot.links.length) throw "Source shape needs a valid robot link";
      final link = robot.links[hull.link];
      var body = bodies.bodies[model.bodyIndex(link.id)];
      if (hull.group >= 0) {
        final existing = hullBodies.get(hull.member);
        body = existing ?? bodies.follow(model.bodyIndex(link.id), hull.member, hull.group);
        hullBodies.set(hull.member, body);
      }
      sourceObjects.push(description.addObject('$name/${hull.name}',
        body,
        Transform3(hull.shape.position[0],
        hull.shape.position[1],
        hull.shape.position[2],
        hull.shape.rotation[0],
        hull.shape.rotation[1],
        hull.shape.rotation[2],
        hull.shape.rotation[3]),
        hull.shape.geometry,
        {
          inflation: hull.shape.inflation,
          source: "source shape",
          member: hull.member
        }));
    }

    var toolBody = -1;
    final toolObjects:Array<Int> = [];
    final tool = options.tool;
    final toolShape = tool?.collision ?? [];
    final hasTool = toolShape.length > 0;
    if (hasTool && tool != null) {
      var flangeBody:Int;
      var flange:Transform3;
      if (options.toolFrame != null) {
        final frame = model.frameIndex(options.toolFrame);
        if (frame < 0) throw 'Robot "$name" has no tool frame "${options.toolFrame}"';
        flangeBody = model.frameBody[frame];
        flange = model.frameTransform(frame);
      } else {
        final link = options.toolLink ?? robot.links[robot.links.length - 1].id;
        flangeBody = model.bodyIndex(link);
        if (flangeBody < 0) throw 'Robot "$name" has no tool link "$link"';
        flange = Transform3.identity();
      }
      toolBody = bodies.follow(flangeBody, 'tool/${tool.id}', options.toolGroup);
      for (i in 0...toolShape.length) {
        final shape = toolShape[i];
        final p = shape.position;
        final q = shape.rotation;
        final local = Transform3(p[0], p[1], p[2], q[0], q[1], q[2], q[3]);
        toolObjects.push(description.addObject('$name/tool/piece$i',
          toolBody,
          flange.compose(local),
          shape.geometry,
          {
            inflation: shape.inflation,
            source: "tool shape",
            tool: true
          }));
      }
    }
    if (options.declareArticulation) bodies.declare();
    return RobotCollisionBodies(robot, model, bodies, shapes, hulls, {body: toolBody, objects: toolObjects},
      sourceObjects);
  }

  /** Adds another description's carried shapes to this robot's model/tool bodies. */
  public static function addDescriptionShapes(description:CollisionDescription,
      robot:RobotCollisionBodies,
      data:CollisionDescription):Array<Int> {
    return [for (object in data.objects) {
      final link = CollisionClearance.link(data, object);
      final tool = CollisionClearance.isTool(object);
      final on = tool ? robot.toolBody : robot.linkBody(link);
      if (tool && on < 0) throw 'Tool shape "${object.name}" needs a declared tool body';
      if (tool && robot.model.bodyIndex(link) != robot.bodies
        .followed[robot.bodies.followers.indexOf(on)]) {
        throw 'Tool shape "${object.name}" is not on the tool link';
      }
      final name = '${robot.bodies.name}/${object.name}';
      var existing = -1;
      for (i in 0...description.objects.length) {
        if (description.objects[i].name == name) {
          existing = i;
          break;
        }
      }
      if (existing >= 0) {
        description.objects[existing] = materia.collision.DescribedObject(name,
          on,
          object.offset,
          object.geometry,
          {
            inflation: object.inflation,
            source: object.source,
            member: object.member,
            tool: object.tool
          });
        existing;
      } else {
        description.addObject(name,
          on,
          object.offset,
          object.geometry,
          {
            inflation: object.inflation,
            source: object.source,
            member: object.member,
            tool: object.tool
          });
      }
    }];
  }

  /**
   * The robot's link pairs the simulation should exclude (COLLISION.md CL3b,
   * CL-D10): link index pairs (two per pair) between which some object pair
   * is allowed in the built world (or that carry no objects), the tool
   * counting as its flange link. Passed to `Simulation.addRobotAtPose
   * (linkExcludes)`, the simulation excludes these pairs instead of computing
   * its own. Excludes are per link, rules per object: a link pair with one
   * allowed object pair is excluded whole, so the simulation may exclude
   * more than the clearance world, never fewer (CL-D10).
   */
  public static function simulationExcludes(description:CollisionDescription,
      build:materia.collision.CollisionBuild,
      robot:RobotCollisionBodies):Array<Int> {
    final links = robot.model.bodyCount();
    final objectsOf = [for (_ in 0...links) Array<Int>()];
    for (index in 0...description.objects.length) {
      final link = linkOf(robot, description.objects[index].body);
      if (link >= 0) objectsOf[link].push(build.objects[index]);
    }
    final pairs:Array<Int> = [];
    for (a in 0...links) {
      for (b in a + 1...links) {
        var allowed = objectsOf[a].length == 0 || objectsOf[b].length == 0;
        for (x in objectsOf[a]) {
          for (y in objectsOf[b]) {
            if (!allowed && build.world.pairStatus(x,
              y) != CollisionPairStatus.Checked) {
              allowed = true;
            }
          }
        }
        if (allowed) {
          pairs.push(a);
          pairs.push(b);
        }
      }
    }
    return pairs;
  }

  /** The robot link (model body) of a described body, a follower (the tool) counting as the link it follows, or -1. */
  static function linkOf(robot:RobotCollisionBodies, body:Int):Int {
    final link = robot.bodies.bodies.indexOf(body);
    if (link >= 0) return link;
    final follower = robot.bodies.followers.indexOf(body);
    return follower >= 0 ? robot.bodies.followed[follower] : -1;
  }

  static function zeroWithinLimits(model:KinematicModel):Array<Float> return [for (dof in 0...model.dofCount())
    Math.min(Math.max(0.0, model.dofLower[dof]),
    model.dofUpper[dof])];

  static function offsetOf(shape:CollisionShape):Transform3 {
    final p = shape.position ?? [0.0, 0.0, 0.0];
    final r = shape.rotation ?? [0.0, 0.0, 0.0, 1.0];
    return Transform3(p[0], p[1], p[2], r[0], r[1], r[2], r[3]);
  }

}
