package materia.robot.collision;

import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionMargins;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.CollisionViolation;
import materia.collision.CollisionWorld;
import materia.collision.DescribedObject;
import materia.kinematics.ClearanceMotionBounds;
import materia.kinematics.ClearanceMotionEnvelope;
import materia.robot.manipulation.ClearanceChange;
import materia.robot.manipulation.ClearanceScene;
import materia.robot.manipulation.ClearanceViolation;
import materia.robot.manipulation.ClearanceWorld;
import materia.robot.manipulation.KinematicGroup;
import materia.robot.model.CollisionShape;
import materia.robot.model.LinkId;
import materia.robot.tool.ConvexSolid;
import materia.spatial.Transform3;
import std.collections.ReadonlyArray;

private struct ClearanceWindow {
  public final aName:String;
  public final bName:String;
  public final a:Array<Int>;
  public final b:Array<Int>;
  public final margin:Null<Float>;
}

/**
 * Point and motion clearance against one CollisionDescription. Standalone
 * hull fixtures use the shared builder before entering this adapter.
 * Kinematics supply body poses and conservative motion bounds; CollisionKit
 * owns geometry, pair rules, margins, and transfers of held bodies.
 * Temporary contact windows scope a margin or permission to one named pair.
 */
class CollisionClearance implements ClearanceWorld implements ClearanceScene {
  /** The distance bodies must keep, in metres. */
  public static inline final MARGIN:Float = 0.005;
  /** The distance a tool body must keep from fixed bodies where it works, in metres. */
  public static inline final CONTACT_MARGIN:Float = 0.0005;

  public private(set) var world:CollisionWorld;
  final reference:Array<Float>;
  final mapping:materia.collision.kinematics.ModelBodies;
  var described:Null<materia.collision.CollisionBuild> = null;
  var snapshot:Null<materia.kinematics.KinematicSnapshot> = null;
  var mechanics:Null<materia.collision.kinematics.ModelBodies> = null;
  final names:Array<String> = [];
  final bodyLinks:Array<LinkId> = [];
  final corners:Array<Array<Float>> = [];
  final moving:Array<Bool> = [];
  final bodies:Array<Int> = [];
  final objects:Array<Int> = [];
  var checkedPairs = 0;
  final poses:Array<Float> = [];
  /** Open windows name every piece on both CAD members and retain their exact pair policy. */
  final windows:Array<ClearanceWindow> = [];
  var airMarginCache:Null<{wanted:Null<Float>, table:CollisionMargins}> = null;
  var contactMarginCache:Null<{wanted:Null<Float>, table:CollisionMargins}> = null;

  /** Exact placement clearance against an authored obstacle description. */
  public static function placementClear(description:CollisionDescription,
      position:materia.spatial.Vec3,
      clearance:Float,
      makeWorld:() -> CollisionWorld):Bool {
    final scene = description.copy();
    final body = scene.addBody("placement probe",
      1, false, Transform3.fromTranslation(position.x, position.y, position.z));
    scene.addObject("placement probe", body, Transform3.identity(), Sphere(1e-12));
    final world = makeWorld();
    defer world.dispose();
    scene.build(world);
    var groups = 1;
    for (existing in scene.bodies) groups = Math.max(groups, existing.group + 1).toInt();
    final clear = world.violation(CollisionMargins(groups, clearance)) == null;
    return clear;
  }

  /** Combines scene fragments; geometry and role information stay in the description. */
  public static function combine(parts:Array<CollisionDescription>):CollisionDescription {
    final result = CollisionDescription(MARGIN);
    for (part in parts) result.append(part);
    return result;
  }

  /** Shapes on a named link, with explicit tool identity and margin classes. */
  public static function shapes(link:String, shapes:Array<CollisionShape>, isTool:Bool = false):CollisionDescription {
    final result = CollisionDescription(MARGIN);
    result.setGroupMargins(materia.collision.CollisionMarginClass.Tool,
      materia.collision.CollisionMarginClass.Air,
      MARGIN,
      CONTACT_MARGIN);
    final body = result.addBody(link,
      isTool ? materia.collision.CollisionMarginClass.Tool : materia.collision.CollisionMarginClass.Installed,
      false);
    for (i in 0...shapes.length) {
      final shape = shapes[i];
      final invalid = shape.validate();
      if (invalid != null) throw invalid;
      final p = shape.position;
      final q = shape.rotation;
      result.addObject(shape.name == "" ? link + "/shape/" + i : shape.name,
        body,
        Transform3(p[0], p[1], p[2], q[0], q[1], q[2], q[3]),
        shape.geometry,
        {
          inflation: shape.inflation,
          source: "authored shape",
          tool: isTool
        });
    }
    return result;
  }

  public static function convex(name:String,
      link:String, vertices:Array<Float>, isTool:Bool = false):CollisionDescription {
    final shape = CollisionShape(Convex(vertices));
    shape.name = name;
    return shapes(link, [shape], isTool);
  }

  public static function link(data:CollisionDescription, object:DescribedObject):String {
    if (object.body < 0) throw "A carried collision shape requires a body";
    return data.bodies[object.body].name;
  }

  public static function isTool(object:DescribedObject):Bool return object.tool;

  /** Finite, link-local points for motion bounds; queries retain exact geometry. */
  public static function vertices(object:DescribedObject):Array<Float> {
    switch object.geometry {
      case Convex(points) if (object.inflation == 0):
        return placed(ConvexSolid(points).cornerPoints(), object.offset);
      case _:
        final bounds = materia.collision.CollisionBounds.of(object.geometry, object.offset, object.inflation);
        return bounds.corners();
    }
  }

  /** The complete described cell and its kinematic mapping; every fixture builds a description first. */
  public function new(public final arm:KinematicGroup,
      final data:CollisionDescription,
      reference:Array<Float>,
      final makeWorld:() -> CollisionWorld,
      ?mapping:materia.collision.kinematics.ModelBodies) {
    if (arm == null || data == null || reference == null || makeWorld
      == null) {
      throw "Collision clearance needs an arm, a description, a reference configuration and a world";
    }
    this.reference = reference.copy();
    this.mapping = mapping ?? materia.collision.kinematics.ModelBodies.bind(data,
      arm.model, arm.stateOf(reference));
    world = makeWorld();
    resetState();
  }

  /** Rebuild the original description, with no transfer or window applied. */
  function build():Void {
    world = makeWorld();
    resetState();
  }

  function resetState():Void {
    names.truncate(0);
    bodyLinks.truncate(0);
    corners.truncate(0);
    moving.truncate(0);
    bodies.truncate(0);
    objects.truncate(0);
    poses.truncate(0);
    windows.truncate(0);
    airMarginCache = null;
    contactMarginCache = null;
    checkedPairs = 0;
    buildDescription();
  }

  function buildDescription():Void {
    final source = mapping;
    final built = data.build(world);
    described = built;
    mechanics = source.copyForDescription(built.description);
    snapshot = materia.kinematics.KinematicSnapshot(source.model);
    for (i in 0...data.bodies.length) {
      if (built.bodies[i] != i) throw "Described clearance requires an initially empty collision world";
      final carrier = descriptionMechanics().carrier(i);
      final link = carrier < 0 ? arm.rootLink : source.model.bodyIds[carrier];
      names.push(data.bodies[i].name);
      bodyLinks.push(link);
      corners.push(bodyCorners(data, i));
      moving.push(carrier >= 0 && arm.moves(link));
      bodies.push(built.bodies[i]);
    }
    for (object in built.objects) objects.push(object);
    for (_ in 0...7 * bodies.length) poses.push(0.0);
    for (i in 0...objects.length) {
      for (j in i + 1...objects.length) {
        if (world.pairStatus(objects[i],
          objects[j]) == CollisionPairStatus.Checked) {
          checkedPairs++;
        }
      }
    }
  }

  public function reset():Void {
    world.dispose();
    build();
  }

  public function apply(change:ClearanceChange, q:Array<Float>):Void {
    switch change {
      case Attach(body, link, contacts):
        final named:Array<Int> = [];
        for (name in contacts) {
          final matching = [for (i in 0...data.objects.length) if (data.objects[i].name == name
            || data.objects[i].member == name) i];
          if (matching.length == 0) throw 'Clearance attachment has unknown contact "$name"';
          for (index in matching) {
            if (!named.contains(index)) named.push(index);
          }
        }
        move(hull(body), link, q, named, false);
      case Detach(body):
        move(hull(body), arm.rootLink, q, [], true);
      case OpenWindow(a, b, margin):
        if (a == b) throw 'Clearance window needs two different named bodies, got "$a"';
        final first = objectsNamed(a);
        final second = objectsNamed(b);
        for (window in windows) {
          if (overlaps(first,
            window.a) || overlaps(first, window.b) || overlaps(second, window.a) || overlaps(second,
            window.b)) {
            throw 'Clearance window $a / $b overlaps an open window';
          }
        }
        if (margin != null && !(margin >= 0.0)) throw 'Clearance window $a / $b needs a nonnegative margin';
        windows.push(ClearanceWindow(aName: a, bName: b, a: first, b: second, margin:));
        invalidateMarginCaches();
        descriptionBuild().openObjectWindow(first, second, margin);
      case CloseWindow(a, b):
        var found = -1;
        for (k in 0...windows.length) {
          if ((windows[k].aName == a
            && windows[k].bName == b) || (windows[k].aName == b && windows[k].bName == a)) {
            found = k;
          }
        }
        if (found < 0) throw 'No clearance window is open for $a / $b';
        final window = windows.splice(found, 1)[0];
        descriptionBuild().closeObjectWindow(window.a, window.b);
        invalidateMarginCaches();
    }
  }

  function objectsNamed(name:String):Array<Int> {
    final result:Array<Int> = [];
    for (i in 0...data.objects.length) {
      final object = data.objects[i];
      if (object.name == name || object.member == name || object.name.startsWith(name + "#")
        || (object.member != null && object.member.startsWith(name + "#"))) {
        result.push(i);
      }
    }
    if (result.length == 0) throw 'Clearance world has no body "$name"';
    return result;
  }

  static function overlaps(first:Array<Int>, second:Array<Int>):Bool {
    for (index in first) {
      if (second.contains(index)) return true;
    }
    return false;
  }

  function hull(name:String):Int {
    for (object in data.objects) {
      if (object.name == name || object.member == name) return object.body;
    }
    throw 'Clearance world has no body "$name"';
  }

  function move(i:Int, link:LinkId, q:Array<Float>, contacts:Array<Int>, detached:Bool):Void {
    for (window in windows) {
      for (index in window.a.concat(window.b)) {
        if (data.objects[index].body
          == i) {
          throw 'Close contact window ${window.aName} / ${window.bName} before transferring its body';
        }
      }
    }
    final source = mapping;
    final carrier = source.model.bodyIndex(link);
    if (carrier < 0) throw 'Clearance attachment has unknown link "$link"';
    // A carrier's mechanical body cannot be transferred like a workpiece.
    if (source.bodies.contains(i)) throw "A clearance attachment needs an independent part body";
    fill(q);
    final current = Transform3.readFlat(poses, 7 * i);
    final target = detached ? current : descriptionSnapshot().bodyPose(carrier);
    final delta = target.inverse().compose(current);
    corners[i] = placed(corners[i], delta);
    descriptionMechanics().transfer(descriptionBuild(), i, {
      current: current,
      target: target,
      fixed: detached || !arm.moves(link),
      carrier: detached ? -1 : carrier,
      contacts: contacts,
      releasedPolicy: detached ? data : null
    });
    bodyLinks[i] = link;
    moving[i] = !detached && arm.moves(link);
    invalidateMarginCaches();
  }

  /** Windows use only sparse object overrides; only the cached query tables change. */
  function invalidateMarginCaches():Void {
    airMarginCache = null;
    contactMarginCache = null;
  }

  public function group():KinematicGroup return arm;

  public function withGroup(group:KinematicGroup):ClearanceWorld return copyForGroup(group);

  /** A concrete owned copy, for callers responsible for the native world's lifetime. */
  public function copyForGroup(group:KinematicGroup):CollisionClearance return CollisionClearance(group,
    data,
    reference,
    makeWorld,
    mapping);

  public function pairCount():Int return checkedPairs;

  public function bodyCount():Int return bodies.length;

  /** The described body index used by displacement/envelope arrays for a named object. */
  public function bodyIndex(name:String):Int return hull(name);

  public function movingNames():Array<String> return [for (object in data.objects) if (object.body >= 0
    && moving[object.body]) object.name];

  public function distanceBetween(q:Array<Float>, first:String, second:String):Float {
    final build = descriptionBuild();
    final objects = build.description.objects;
    final a = [for (i in 0...objects.length) if (objects[i].name == first || objects[i].member == first) i];
    final b = [for (i in 0...objects.length) if (objects[i].name == second || objects[i].member == second) i];
    if (a.length == 0 || b.length == 0) throw 'Clearance distance needs known objects "$first" and "$second"';
    final pairs:Array<materia.collision.CollisionPair> = [];
    for (i in a) {
      for (j in b) {
        if (i != j) {
          pairs.push(materia.collision.CollisionPair(build.objects[i],
            build.objects[j],
            build.bodies[objects[i].body],
            build.bodies[objects[j].body]));
        }
      }
    }
    if (pairs.length == 0) throw "Clearance distance needs distinct geometry";
    place(q);
    var distance = Math.POSITIVE_INFINITY;
    for (found in world.pairDistances(pairs)) distance = Math.min(distance, found.distance);
    return distance;
  }

  public function violation(q:Array<Float>,
      ?contactFlag:Bool, ?wanted:Float, ?displacements:Array<Float>):Null<ClearanceViolation> {
    // Defaults are applied here: through `ClearanceWorld` an omitted argument arrives as null.
    final contact = contactFlag == true;
    if (displacements != null
      && displacements.length != bodies.length) {
      throw "Clearance displacement count differs from bodies";
    }
    if (displacements != null) {
      for (value in displacements) {
        if (!Math.isFinite(value)
          || value < 0) {
          throw "Clearance displacements must be finite and nonnegative";
        }
      }
    }
    place(q);
    return named(world.violation(margins(contact, wanted), displacements));
  }

  public function closest(q:Array<Float>, ?contactFlag:Bool, ?wanted:Float):Null<ClearanceViolation> {
    final contact = contactFlag == true;
    place(q);
    return named(world.closest(margins(contact, wanted)));
  }

  public function sweep(from:Array<Float>,
      to:Array<Float>,
      ?contactFlag:Bool,
      ?step:Float,
      ?wanted:Float,
      ?contactAt:(Array<Float>) -> Bool,
      ?endpoints:Bool):Null<ClearanceViolation> {
    // Defaults are applied here: through `ClearanceWorld` an omitted argument arrives as null.
    final contact = contactFlag == true;
    final maxJointStep:Float = step ?? 0.02;
    final endpointsChecked = endpoints == true;
    if (from == null || to == null || from.length != to.length
      || !(maxJointStep > 0.0)) {
      throw "A clearance sweep needs matching joint values and a positive step";
    }
    var steps = 1;
    for (joint in 0...from.length) {
      steps = Math.max(steps,
        Math.ceil(Math.abs(to[joint] - from[joint]) / maxJointStep)).toInt();
    }
    final samples = [for (stepIndex in (endpointsChecked ? 1 : 0)...(endpointsChecked ? steps : steps + 1)) {
      final t = stepIndex / steps;
      [for (joint in 0...from.length) from[joint] + (to[joint] - from[joint]) * t];
    }];
    if (contactAt != null) {
      // The margins can change at every sample: one query each.
      for (q in samples) {
        final found = violation(q, contactAt(q), wanted);
        if (found != null) return found;
      }
      return null;
    }
    if (samples.length == 0 || checkedPairs == 0) return null;
    // Every sample's poses in one batched call.
    final sets:Array<Float> = [];
    for (q in samples) {
      fill(q);
      for (value in poses) sets.push(value);
    }
    return named(world.firstViolation(sets, margins(contact, wanted)));
  }

  public function closestSweep(from:Array<Float>,
      to:Array<Float>, ?contactFlag:Bool, ?step:Float, ?wanted:Float):Null<ClearanceViolation> {
    final contact = contactFlag == true;
    final maxJointStep:Float = step ?? 0.02;
    if (from == null || to == null || from.length != to.length || !Math.isFinite(maxJointStep)
      || maxJointStep <= 0) {
      throw "A closest-clearance sweep needs matching joints and a finite positive step";
    }
    var steps = 1;
    for (joint in 0...from.length) {
      if (!Math.isFinite(from[joint]) || !Math.isFinite(to[joint])) throw "Clearance sweep joints must be finite";
      steps = Math.max(steps, Math.ceil(Math.abs(to[joint] - from[joint]) / maxJointStep)).toInt();
    }
    var best:Null<ClearanceViolation> = null;
    for (stepIndex in 0...steps + 1) {
      final t = stepIndex / steps;
      final found = closest([for (joint in 0...from.length) from[joint] + (to[joint] - from[joint]) * t],
        contact, wanted);
      if (found != null && (best == null || found.distance < best.distance)) best = found;
    }
    return best;
  }

  public function jointStep(from:Array<Float>, to:Array<Float>, maxToolStep:Float):Float {
    if (!Math.isFinite(maxToolStep) || maxToolStep <= 0) throw "Tool sampling distance must be positive";
    final errors = [for (i in 0...from.length) Math.abs(to[i] - from[i])];
    final lower = [for (i in 0...from.length) Math.min(from[i], to[i])];
    final upper = [for (i in 0...from.length) Math.max(from[i], to[i])];
    var motion = 0.0;
    var delta = 0.0;
    for (bound in motionEnvelope(lower, upper).bounds(errors)) motion = Math.max(motion, bound);
    for (value in errors) delta = Math.max(delta, value);
    return motion > 0 && delta > 0 ? maxToolStep * delta / motion : maxToolStep;
  }

  public function displacementBounds(q:Array<Float>, errors:Array<Float>):Array<Float> {
    final bounds = ClearanceMotionBounds(arm.model,
      [for (id in arm.group.jointIds) arm.model.dofIndex(id)],
      arm.stateOf(q, mapping.reference.q),
      errors,
      arm.model.frameIndex(arm.flangeFrame),
      arm.flangeTTcp,
      arm.workFrame == null ? -1 : arm.model.frameIndex(arm.workFrame));
    return [for (i in 0...bodies.length) bounds.hull(arm.model.bodyIndex(bodyLinks[i]), corners[i])];
  }

  public function motionEnvelope(lower:Array<Float>,
      upper:Array<Float>):ClearanceMotionEnvelope return ClearanceMotionEnvelope(arm.model,
    arm.stateOf([for (i in 0...lower.length) lower[i] + (upper[i] - lower[i]) * 0.5], mapping.reference.q),
    {dofs: [for (id in arm.group.jointIds) arm.model.dofIndex(id)], lower: lower, upper: upper},
    {bodies: [for (link in bodyLinks) arm.model.bodyIndex(link)], corners: corners},
    {
      flangeFrame: arm.model.frameIndex(arm.flangeFrame),
      tcpOffset: arm.flangeTTcp,
      workFrame: arm.workFrame == null ? -1 : arm.model.frameIndex(arm.workFrame)
    });

  public function tcpDisplacementBound(q:Array<Float>,
      errors:Array<Float>):Float return ClearanceMotionBounds(arm.model,
    [for (id in arm.group.jointIds) arm.model.dofIndex(id)],
    arm.stateOf(q, mapping.reference.q),
    errors,
    arm.model.frameIndex(arm.flangeFrame),
    arm.flangeTTcp,
    arm.workFrame == null ? -1 : arm.model.frameIndex(arm.workFrame)).tcp();

  public function auditDisplacement(q:Array<Float>,
      perturbed:Array<Float>,
      errors:Array<Float>,
      ?envelope:ClearanceMotionEnvelope):Float {
    final bounds = envelope?.bounds(errors) ?? displacementBounds(q, errors);
    fill(q);
    final first = poses.copy();
    fill(perturbed);
    var ratio = 0.0;
    for (i in 0...bodies.length) {
      final at = 7 * i;
      final a = placed(corners[i], Transform3.fromArrays(first.slice(at, at + 3), first.slice(at + 3, at + 7)));
      final b = placed(corners[i], Transform3.fromArrays(poses.slice(at, at + 3), poses.slice(at + 3, at + 7)));
      for (j in 0...(a.length / 3).toInt()) {
        final dx = a[3 * j] - b[3 * j];
        final dy = a[3 * j + 1] - b[3 * j + 1];
        final dz = a[3 * j + 2] - b[3 * j + 2];
        final moved = Math.sqrt(dx * dx + dy * dy + dz * dz);
        if (moved > bounds[i] + 1e-10) throw 'Hull displacement exceeds described bound for ${names[i]}';
        if (bounds[i] > 0) ratio = Math.max(ratio, moved / bounds[i]);
      }
    }
    final moved = arm.tcpPose(q).translation().sub(arm.tcpPose(perturbed).translation()).norm();
    final tcp = envelope?.tcp(errors) ?? tcpDisplacementBound(q, errors);
    if (moved > tcp + 1e-10) throw "TCP displacement exceeds described contact neighborhood bound";
    return ratio;
  }

  function margins(contact:Bool, wanted:Null<Float>):CollisionMargins {
    if (wanted != null
      && (!Math.isFinite(wanted) || wanted < 0)) {
      throw "Clearance margin must be finite and nonnegative";
    }
    // A window's margin is a pair override, which a tighter requested margin still lowers.
    for (window in windows) {
      final margin = window.margin;
      if (margin != null) {
        descriptionBuild().openObjectWindow(window.a,
          window.b,
          wanted == null ? margin : Math.min(margin, wanted));
      }
    }
    final original = contact ? data.contactMargins : data.margins;
    if (windows.length == 0 && wanted == null) return original;
    final cached = contact ? contactMarginCache : airMarginCache;
    if (cached != null && cached.wanted == wanted) return cached.table;
    final table = CollisionMargins(original.groups, 0.0, contact, wanted);
    for (g in 0...original.groups) {
      for (h in g...original.groups) {
        final value = original.between(g, h);
        table.set(g, h, wanted == null ? value : Math.min(value, wanted));
      }
    }
    if (contact) contactMarginCache = {wanted: wanted, table: table};
    else airMarginCache = {wanted: wanted, table: table};
    return table;
  }

  /** Every body's pose (its link's, in the arm's reference frame) for `q`, into `poses`. */
  function fill(q:Array<Float>):Void {
    final source = mapping;
    final snapshot = descriptionSnapshot();
    final observed = arm.stateOf(q, source.reference.q).q;
    snapshot.evaluate(source.state(observed));
    for (i in 0...bodies.length) {
      final carrier = descriptionMechanics().carrier(i);
      if (carrier >= 0) {
        snapshot.bodyPoseInto(carrier, poses, 7 * i);
      }
      else {
        final at = descriptionBuild().description.bodies[i].pose;
        final o = 7 * i;
        poses[o] = at.x;
        poses[o + 1] = at.y;
        poses[o + 2] = at.z;
        poses[o + 3] = at.qx;
        poses[o + 4] = at.qy;
        poses[o + 5] = at.qz;
        poses[o + 6] = at.qw;
      }
    }
  }

  function place(q:Array<Float>):Void {
    fill(q);
    world.setBodyPoses(0, poses);
  }

  function named(found:Null<CollisionViolation>):Null<ClearanceViolation> {
    if (found == null) return null;
    final built = descriptionBuild();
    final a = built.objectOf(found.a);
    final b = built.objectOf(found.b);
    if (a < 0 || b < 0) throw "Clearance violation lost its described object";
    return {
      a: data.objects[a].name,
      b: data.objects[b].name,
      distance: Math.max(0.0, found.distance),
      required: found.required
    };
  }

  function descriptionMechanics():materia.collision.kinematics.ModelBodies {
    final value = mechanics;
    if (value == null) throw "Collision clearance has no live mechanical mapping";
    return value;
  }

  function descriptionBuild():materia.collision.CollisionBuild {
    final built = described;
    if (built == null) throw "Clearance cell description has not been built";
    return built;
  }

  function descriptionSnapshot():materia.kinematics.KinematicSnapshot {
    final built = snapshot;
    if (built == null) throw "Clearance cell kinematics have not been initialized";
    return built;
  }

  public static function placed(points:ReadonlyArray<Float>, pose:Transform3):Array<Float> {
    final out:Array<Float> = [];
    for (i in 0...(points.length / 3).toInt()) {
      final p = pose.transformPointVec(materia.spatial.Vec3(points[3 * i], points[3 * i + 1], points[3 * i + 2]));
      out.push(p.x);
      out.push(p.y);
      out.push(p.z);
    }
    return out;
  }

  static function bodyCorners(description:CollisionDescription, body:Int):Array<Float> {
    final result:Array<Float> = [];
    for (object in description.objects) {
      if (object.body == body) {
        for (value in vertices(object)) result.push(value);
      }
    }
    return result;
  }
}
