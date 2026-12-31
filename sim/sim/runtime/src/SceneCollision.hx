package materia.sim.runtime;

import materia.collision.CollisionBuild;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPairRule;
import materia.collision.CollisionPairStatus;
import materia.collision.CollisionWorld;
import materia.collision.native.NativeCollisionWorld;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyPhysical;
import materia.assembly.AssemblyPhysical.AssemblyPhysicalPart;
import materia.project.scene.SceneObjectData;
import materia.sim.runtime.SimulationHostSurface.SimulationProjectHost;
import materia.spatial.Transform3;

/** Box collision bounds for an object whose collision shape differs from its authored extents (e.g. a CAD part). */
typedef CollisionBoxBounds = {
  center:Array<Float>,
  halfExtents:Array<Float>
}

/** Optional pose override and assembly generation passed to `SceneCollision.query`. */
typedef SceneCollisionQueryOptions = {
  final ?poses:Array<SimulationPoseVisual>;
  final ?posesRevision:Int;
  final ?projectGeneration:Int;
}

/** Headless scene surface queried by `SceneCollision` without coupling to `EditorScene`. */
interface SceneCollisionSource {
  public var revision:Int {
    get;
  }
  public var contentRevision:Int {
    get;
  }
  public function records():Array<SceneObjectData>;
  public function isCadPart(id:String):Bool;
  public function hasCollisionBody(id:String):Bool;
  public function partCollisionBounds(id:String):Null<CollisionBoxBounds>;
}

/** Two scene objects closer than the near distance, colliding when overlapping by more than the contact tolerance. */
class SceneCollisionEntry {
  /** Scene object ids, in a stable order. */
  public final a:String;
  /** Signed distance in metres: negative is penetration depth. */
  public final distance:Float;
  /** The closest points, in world metres (on `a`, then on `b`). */
  public final pointA:Array<Float>;

  public function new(a:String, public final b:String, distance:Float, pointA:Array<Float>,
      public final pointB:Array<Float>, final overlapping:Bool) {
    this.a = a;
    this.distance = distance;
    this.pointA = pointA;
  }

  /** Overlapping by more than the contact tolerance; resting or flush objects are only touching. */
  public function colliding():Bool return overlapping;
}

/**
 * Headless scene collision world (COLLISION.md CL-D14, CL8a): a scene's collision-enabled objects,
 * and an open project's assembly occurrences with their collision pieces, in one materia-collision world.
 * The world is rebuilt only when what collides changes (objects, shapes, the collision flag, the
 * assembly); a moved object or a jogged joint only re-poses its body. `query` answers the pairs
 * closer than the near distance at the scene's current poses, once per scene revision.
 *
 * Within an assembly, the rules are CL-D3's: occurrences of one rigid body never collide, nor do
 * the bodies on either side of a moving joint, and the assembly is an articulation whose reference
 * is its as-designed state (default joint values), so parts that touch by design are allowed.
 * Every other object is a movable box (CAD parts by their collision bounds), so laying two objects
 * into each other shows.
 */
class SceneCollision implements std.Disposable {
  /** Objects laid flush (a box on a table) touch rather than collide: 0.1 mm while editing. */
  public static inline final EDITING_CONTACT:Float = 1e-4;
  /**
   * Physics lets resting bodies sink in a little: 5 mm while simulating. The generated arm's
   * workpiece rests 2.04 mm into the table under MuJoCo and its suction cup grips 0.95 mm in.
   */
  public static inline final SIMULATION_CONTACT:Float = 5e-3;

  /** How many times the world was built; a pose-only change must not add one. */
  public private(set) var builds:Int = 0;

  var world:Null<CollisionWorld> = null;
  var build:Null<CollisionBuild> = null;
  var contentKey:Null<String> = null;
  var contentScene:Null<SceneCollisionSource>;
  var contentRevision:Int = -1;
  var contentProject:Null<SimulationProjectHost>;
  var contentGeneration:Int = -1;
  /** The scene object behind each described body, and how to pose that body. */
  var bodyObjects:Array<String> = [];
  var bodyCentres:Array<Null<Array<Float>>> = [];
  var queriedRevision = "";
  var queriedNear = -1.0;
  var queried:Array<SceneCollisionEntry> = [];

  /** `makeWorld` gives an empty world (such as a `NativeCollisionWorld`). */
  public function new(final makeWorld:() -> CollisionWorld) {
    if (makeWorld == null) throw Exception("Scene collision needs a world");
  }

  /** Construct a `SceneCollision` backed by the default `NativeCollisionWorld`. */
  public static function native():SceneCollision return SceneCollision(() -> NativeCollisionWorld());

  /**
   * The pairs closer than `near` metres, closest first, one per pair of scene objects; a pair
   * overlapping by more than `contact` metres collides. Bodies are where the scene has them or, while
   * a simulation runs, where `options.poses` (geometry-centred poses, by scene id) puts them.
   * `project` supplies the assembly of a generated project, when one is open.
   */
  public function query(scene:SceneCollisionSource,
      project:Null<SimulationProjectHost>,
      near:Float,
      contact:Float = EDITING_CONTACT,
      ?options:SceneCollisionQueryOptions):Array<SceneCollisionEntry> {
    if (!Math.isFinite(near) || near < 0) throw Exception("The near distance must be finite and nonnegative");
    if (!Math.isFinite(contact) || contact < 0) throw Exception("The contact tolerance must be finite and nonnegative");
    final poses = options?.poses;
    final posesRevision = options?.posesRevision ?? 0;
    final revision = scene.revision + ":" + contact + (poses == null ? "" : ":sim" + posesRevision);
    if (revision == queriedRevision && near == queriedNear) return queried;
    final generation = options?.projectGeneration ?? -1;
    if (contentKey == null || contentScene != scene || contentRevision != scene.contentRevision
      || contentProject != project || contentGeneration != generation) {
      final key = keyOf(scene, project, generation);
      if (key != contentKey) rebuild(scene, project, key);
      contentScene = scene;
      contentRevision = scene.contentRevision;
      contentProject = project;
      contentGeneration = generation;
    }
    queried = pairs(scene, near, contact, poses);
    queriedRevision = revision;
    queriedNear = near;
    return queried;
  }

  /**
   * The toolbar's line for `pairs`: how many collide and how many are near, and the closest pair by
   * name with its depth or gap in millimetres; null when there are none.
   */
  public static function summary(pairs:Array<SceneCollisionEntry>, name:(String) -> String):Null<String> {
    if (pairs.length == 0) return null;
    final colliding = pairs.count(pair -> pair.colliding());
    final near = pairs.length - colliding;
    final counts:Array<String> = [];
    if (colliding > 0) counts.push(colliding + (colliding == 1 ? " collision" : " collisions"));
    if (near > 0) counts.push(near + " near");
    final closest = pairs[0];
    final millimetres = Math.fround(Math.abs(closest.distance) * 10000.0) / 10.0;
    return counts.join(", ") + " · " + name(closest.a)
      + " / " + name(closest.b) + " " + millimetres + (closest.colliding() ? " mm deep" : " mm apart");
  }

  public function dispose():Void {
    world?.dispose();
    world = null;
    build = null;
    contentKey = null;
    queriedRevision = "";
  }

  /** What the world is built from; poses are left out on purpose. */
  public static function keyOf(scene:SceneCollisionSource, project:Null<SimulationProjectHost>,
      projectGeneration:Int = -1):String {
    final parts:Array<String> = [];
    if (project != null) {
      final assembly = project.projectAssemblyDefinition;
      if (assembly != null && project.projectPhysical != null) {
        parts.push('assembly:$projectGeneration:${assembly.occurrences.length}');
      }
    }
    for (item in scene.records()) {
      if (item.collisionEnabled) {
        final bounds = scene.isCadPart(item.id) ? scene.partCollisionBounds(item.id) : null;
        parts.push(item.id + "|" + item.type + "|" + item.width + "|" + item.height + "|" + item.depth + (bounds
          == null ? "" : "|" + bounds.center[0] + "," + bounds.center[1] + ","
          + bounds.center[2] + "," + bounds.halfExtents[0] + "," + bounds.halfExtents[1] + ","
          + bounds.halfExtents[2]));
      }
    }
    return parts.join(";");
  }

  function rebuild(scene:SceneCollisionSource, project:Null<SimulationProjectHost>, key:String):Void {
    world?.dispose();
    final description = CollisionDescription();
    bodyObjects = [];
    bodyCentres = [];
    final records = scene.records();
    final byId = Map<String, SceneObjectData>();
    for (item in records) byId.set(item.id, item);
    final assemblyObjects = describeAssembly(description, byId, project);
    for (item in records) {
      if (item.collisionEnabled && !assemblyObjects.exists(item.id) && scene.hasCollisionBody(item.id)) {
        final box = boxOf(scene, item);
        final body = description.addBody(item.id, 0, false, posed(item, null));
        description.addObject(item.id,
          body,
          Transform3.fromTranslation(box.offset[0], box.offset[1], box.offset[2]),
          CollisionGeometry.Box(box.half[0], box.half[1], box.half[2]),
          {inflation: 0.0, source: "box"});
        bodyObjects.push(item.id);
        bodyCentres.push(null);
      }
    }
    final created = makeWorld();
    build = description.build(created);
    world = created;
    contentKey = key;
    builds++;
  }

  /**
   * The open project's assembly occurrences, posed at the as-designed state for the articulation's
   * reference; returns the scene objects it described.
   */
  function describeAssembly(description:CollisionDescription,
      byId:Map<String, SceneObjectData>,
      project:Null<SimulationProjectHost>):Map<String, Bool> {
    final described = Map<String, Bool>();
    if (project == null) return described;
    final assembly = project.projectAssemblyDefinition;
    final physical = project.projectPhysical;
    if (assembly == null || physical == null) return described;
    final flat = AssemblyDefinitionFlattener.flattenView(assembly);
    final scale = physical.metresPerUnit;
    final designed = project.assemblyPlacement(assembly, null);
    final components = Map<String, AssemblyComponentDefinition>();
    for (component in flat.definitions) components.set(component.id, component);
    final parts = Map<String, AssemblyPhysicalPart>();
    for (part in physical.parts) parts.set(part.id, part);
    final bodyOf = Map<String, Int>();
    for (occurrence in flat.occurrences) {
      final id = project.assemblySceneId(occurrence.id);
      final item = byId.get(id);
      if (item == null || !item.collisionEnabled) continue;
      final component = components.get(occurrence.definition);
      if (component == null) continue;
      final pieces = AssemblyPhysical.collisionPieces(occurrence.id, component, parts.get(occurrence.definition));
      if (pieces.length == 0) continue;
      final frame = designed.worldPose(occurrence.id);
      final body = description.addBody(id, 0, false, AssemblyFrames.toTransform(frame, scale));
      for (index in 0...pieces.length) {
        description.addObject('$id#$index',
          body,
          Transform3.identity(),
          CollisionGeometry.Convex([for (value in pieces[index]) value * scale]),
          {inflation: 0.0, source: "assembly hull"});
      }
      final centre = project.assemblyPreviewCenter(occurrence.definition);
      if (centre == null) throw Exception('Assembly component "${occurrence.definition}" has no preview centre');
      bodyObjects.push(id);
      bodyCentres.push([for (value in centre) value * scale]);
      bodyOf.set(occurrence.id, body);
      described.set(id, true);
    }
    // CL-D3: one rigid body never collides with itself, nor with the bodies one moving joint away.
    final rigid = AssemblyBodies.of(flat);
    final members = Map<String, Array<Int>>();
    for (group in rigid) members.set(group.id, [for (id in group.occurrences) if (bodyOf.exists(id)) bodyOf.get(id)]);
    function membersOf(group:String):Array<Int> {
      final found = members.get(group);
      return found ?? [];
    }
    for (group in rigid) {
      final mine = membersOf(group.id);
      for (i in 0...mine.length) {
        for (j in i + 1...mine.length) {
          description.setBodyRule(mine[i],
            mine[j],
            CollisionPairRule.Allow,
            CollisionPairStatus.Rigid);
        }
      }
      // A body's parent is named by its root occurrence, which is the parent group's id.
      final parent = group.parent;
      if (parent != null) {
        for (x in mine) {
          for (y in membersOf(parent)) {
            description.setBodyRule(x,
              y,
              CollisionPairRule.Allow,
              CollisionPairStatus.Adjacent);
          }
        }
      }
    }
    final all = [for (id in bodyOf) id];
    if (all.length > 1) description.addArticulation("assembly", all, "as designed");
    return described;
  }

  /** The pairs within `near`, with every body posed where the scene has its object now. */
  function pairs(scene:SceneCollisionSource,
      near:Float,
      contact:Float,
      poses:Null<Array<SimulationPoseVisual>>):Array<SceneCollisionEntry> {
    final current = world;
    final built = build;
    if (current == null || built == null || bodyObjects.length == 0) return [];
    final items = Map<String, SceneObjectData>();
    for (item in scene.records()) items.set(item.id, item);
    final simulated = Map<String, SimulationPoseVisual>();
    if (poses != null) {
      for (pose in poses) simulated.set(pose.id, pose);
    }
    for (index in 0...bodyObjects.length) {
      final item = items.get(bodyObjects[index]);
      if (item == null) throw Exception('Scene object "${bodyObjects[index]}" vanished without a rebuild');
      final live = simulated.get(item.id);
      current.setBodyPose(built.bodies[index],
        live == null ? posed(item, bodyCentres[index]) : placed(live.position, live.rotation, bodyCentres[index]));
    }
    final closest = Map<String, SceneCollisionEntry>();
    for (found in current.distances(near)) {
      final a = bodyObjects[built.bodyOf(found.bodyA)];
      final b = bodyObjects[built.bodyOf(found.bodyB)];
      final swap = a > b;
      final key = swap ? b + "\n" + a : a + "\n" + b;
      final known = closest.get(key);
      if (known != null && known.distance <= found.distance) continue;
      final overlapping = found.distance < -contact;
      closest.set(key,
        swap ? SceneCollisionEntry(b,
        a, found.distance, found.pointB, found.pointA, overlapping) : SceneCollisionEntry(a,
        b,
        found.distance,
        found.pointA,
        found.pointB,
        overlapping));
    }
    final result = [for (pair in closest) pair];
    result.sort((x,
      y) -> if (x.distance < y.distance) -1 else if (x.distance > y.distance) 1 else std.Comparison.compare(x.a + x.b,
      y.a + y.b));
    return result;
  }

  /**
   * The body's world pose: an object's centre and rotation, or, for an assembly occurrence, its
   * part frame (the centre less the preview centre, rotated).
   */
  static function posed(item:SceneObjectData, centre:Null<Array<Float>>):Transform3 return placed([
    item.x,
    item.y,
    item.z
  ],
    item.rotation,
    centre);

  /** A geometry-centred pose as the body's pose (less the preview centre, for an assembly occurrence). */
  static function placed(position:Array<Float>, rotation:Null<Array<Float>>, centre:Null<Array<Float>>):Transform3 {
    final r = rotation ?? [0.0, 0.0, 0.0, 1.0];
    if (centre == null) return Transform3(position[0], position[1], position[2], r[0], r[1], r[2], r[3]);
    final offset = rotateOffset(centre[0], centre[1], centre[2], rotation);
    return Transform3(position[0] - offset[0],
      position[1] - offset[1],
      position[2] - offset[2],
      r[0],
      r[1],
      r[2],
      r[3]);
  }

  /** The object's box, as the simulation builds it: its extents, or a CAD part's collision bounds. */
  static function boxOf(scene:SceneCollisionSource, item:SceneObjectData):{offset:Array<Float>, half:Array<Float>} {
    if (!scene.isCadPart(item.id)) {
      return {
        offset: [0.0, 0.0, 0.0],
        half: [item.width / 2.0, item.height / 2.0, item.depth / 2.0]
      };
    }
    final bounds = scene.partCollisionBounds(item.id);
    if (bounds == null) throw Exception("CAD collision bounds are unavailable for: " + item.id);
    return {
      offset: [bounds.center[0], bounds.center[1], bounds.center[2]],
      half: [bounds.halfExtents[0], bounds.halfExtents[1], bounds.halfExtents[2]]
    };
  }

  public static function rotateOffset(x:Float, y:Float, z:Float, rotation:Null<Array<Float>>):Array<Float> {
    if (rotation == null) return [x, y, z];
    final qx = rotation[0];
    final qy = rotation[1];
    final qz = rotation[2];
    final qw = rotation[3];
    final tx = 2 * (qy * z - qz * y);
    final ty = 2 * (qz * x - qx * z);
    final tz = 2 * (qx * y - qy * x);
    return [x + qw * tx + qy * tz - qz * ty, y + qw * ty + qz * tx - qx * tz, z + qw * tz + qx * ty - qy * tx];
  }
}
