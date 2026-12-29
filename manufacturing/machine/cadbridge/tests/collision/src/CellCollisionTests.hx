import materia.cadbridge.AssemblyPhysicalPartView;
import materia.cadbridge.AssemblySimulationBridge;
import materia.cadbridge.AssemblySimulationBridge.AssemblySimulationModel;
import materia.cadbridge.CadCollision;
import materia.cadbridge.CadCollision.CadCollisionMesh;
import materia.cadbridge.CadCollision.CadDecompositionCache;
import materia.cadbridge.CadCollision.CadPartCollision;
import materia.cad.Shape;
import materia.cad.modeling.AssemblyModel;
import materia.collision.CollisionDescription;
import materia.collision.CollisionGeometry;
import materia.collision.CollisionPair;
import materia.collision.CollisionPairStatus;
import materia.collision.native.NativeCollisionWorld;
import materia.collision.native.NativeConvexDecomposer;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.process.collision.HeightMapCollision;
import materia.process.work.HeightMap;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.RobotCollision;
import materia.robot.collision.RobotCollision.RobotCollisionOptions;
import materia.robot.model.CollisionShape;
import materia.robot.model.CollisionShape.ShapeContact;
import materia.robot.model.ContactPair;
import materia.robot.model.Frame;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.tool.Tool;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Quat;
import materia.spatial.Transform3;
import materia.spatial.Vec3;
import std.bytes.Bytes;

/**
 * A cell's collision geometry (COLLISION.md CL3a): a robot with primitives,
 * a hull, finger pads with a contact pair and a tool; a CAD mechanism posed
 * from its own model; terrain from a height map; a fixture through the
 * robot reported as a layout error; the CL-D10 mapping; and a decomposed
 * non-convex CAD part whose pieces enclose its tessellation.
 */
class CellCollisionTests {
  static var assertions = 0;

  public static function main():Void {
    testRobotMechanismAndTerrain();
    testFixtureThroughTheRobotIsALayoutError();
    testSimulationContactSettings();
    testDecomposedPartEnclosesItsTessellation();
    testAssemblySnapshotPreservesAuthoredHoles();
    testClearanceBodies();
    assertions += CellCollisionCorpus.run();
    println('Cell collision tests passed ($assertions assertions)');
  }

  static function prismHull(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Array<Float> return [
    for (x in [x0, x1]) for (y in [y0, y1]) for (z in [z0, z1]) for (v in [x, y, z]) v
  ];

  static function testAssemblySnapshotPreservesAuthoredHoles():Void {
    final assembly = AssemblyModel();
    assembly.add("base");
    assembly.add("slider");
    assembly.add("fixture", AssemblyFrames.translation(200, 0, 0));
    final definition = assembly.definition("snapshot-authored-pieces");
    var componentIndex = -1;
    for (i in 0...definition.definitions.length) {
      if (definition.definitions[i].id == "fixture") componentIndex = i;
    }
    final component = definition.definitions[componentIndex];
    // 100x100x10 mm plate with a 20x20 mm centered through-hole partitioned into 4 convex solids.
    final pieces = [
      prismHull(-50, -10, -50, 50, 0, 10),
      prismHull(10, 50, -50, 50, 0, 10),
      prismHull(-10, 10, -50, -10, 0, 10),
      prismHull(-10, 10, 10, 50, 0, 10)
    ];
    definition.definitions[componentIndex] = {
      id: component.id,
      connectors: component.connectors,
      robotFlangeConnector: component.robotFlangeConnector,
      collisionHulls: pieces
    };
    final physical:materia.assembly.AssemblyPhysical.AssemblyPhysicalData = {
      metresPerUnit: 0.001,
      parts: [
        {
          id: "fixture",
          materialId: "machined-steel",
          volume: 100000,
          density: 7850,
          centerOfMass: [0.0, 0.0, 5.0],
          inertia: [1.0, 0, 0, 0, 1.0, 0, 0, 0, 1.0],
          collisionHull: cube(0, 0, 5, 50)
        }
      ]
    };
    final captured = materia.cadbridge.CellCollisionSnapshot.fromAssembly("slider", definition, physical,
      materia.cad.modeling.AssemblyState(definition), slider(), []);
    check(captured.parts.length == 1, "only the independent fixture enters the CAD snapshot");
    check(switch captured.parts[0].collision {
      case Pieces(hulls): hulls.length == pieces.length;
      case _: false;
    }, "the independent fixture uses authored solids rather than its enclosing hull");
    final original = pieces[0][0];
    pieces[0][0] += 1000;
    check(switch captured.parts[0].collision {
      case Pieces(hulls): hulls[0][0] == original;
      case _: false;
    }, "the captured solids do not change when source arrays are subsequently edited");
    final description = CollisionDescription();
    final objects = CadCollision.describePart(description, "fixture", captured.parts[0].frame,
      captured.parts[0].metresPerUnit, captured.parts[0].collision, 0);
    final world = NativeCollisionWorld();
    description.build(world);
    final body = world.addBody(0);
    world.add(body, Transform3.identity(), CollisionGeometry.Sphere(0.005));
    world.setBodyPose(body, Transform3.fromTranslation(0.2, 0, 0.005));
    check(world.colliding(0).length == 0, "a gauge fits the hole at the captured fixture pose and SI scale");
    world.setBodyPose(body, Transform3.fromTranslation(0.217, 0, 0.005));
    check(world.colliding(0).length > 0, "the same gauge cannot pass through solid fixture material");
    check(objects.length == pieces.length && captured.fixedBounds().length == pieces.length,
      "collision and fixed navigation bounds retain every authored piece");
    world.dispose();
    final invalid = CollisionDescription();
    var rejected = false;
    try CadCollision.describePart(invalid, "bad-compound", AssemblyFrames.identity(), 0.001, Pieces([]), 0)
    catch (_:Exception) rejected = true;
    check(rejected && invalid.bodies.length == 0 && invalid.objects.length == 0,
      "an invalid authored compound is rejected before changing a collision description");

    // CadKinematicCell builds the same authored solids in a solver-free planning scene.
    final cellAssembly = AssemblyModel();
    cellAssembly.add("fixture", AssemblyFrames.translation(200, 0, 0));
    final cellDef = cellAssembly.definition("cad-kinematic-cell");
    var cellCompIndex = -1;
    for (i in 0...cellDef.definitions.length) {
      if (cellDef.definitions[i].id == "fixture") cellCompIndex = i;
    }
    final cellComp = cellDef.definitions[cellCompIndex];
    cellDef.definitions[cellCompIndex] = {
      id: cellComp.id,
      connectors: cellComp.connectors,
      robotFlangeConnector: cellComp.robotFlangeConnector,
      collisionHulls: [
        prismHull(-50, -10, -50, 50, 0, 10),
        prismHull(10, 50, -50, 50, 0, 10),
        prismHull(-10, 10, -50, -10, 0, 10),
        prismHull(-10, 10, 10, 50, 0, 10)
      ]
    };
    final cell = materia.cadbridge.CadKinematicCell.build(cellDef, 0.001, NativeCollisionWorld(), [], 0.0);
    defer cell.dispose();
    cell.add("gauge", Transform3.fromTranslation(0.2, 0, 0.005), null, false,
      [{pose: Transform3.identity(), geometry: CollisionGeometry.Sphere(0.005)}]);
    cell.check();
    cell.observe("gauge", Transform3.fromTranslation(0.217, 0, 0.005));
    var hit = false;
    try cell.check() catch (_:Exception) hit = true;
    check(hit, "CadKinematicCell enforces collisions against authored CAD solid pieces");
  }

  /** Base -> shoulder (z) -> upper -> elbow (z, x = 1) -> fore; a flange frame at the forearm's tip (x = 1). */
  static function arm():RobotModel {
    final model = RobotModel("arm");
    final base = model.addLink(Link("base"));
    final upper = model.addLink(Link("upper"));
    final fore = model.addLink(Link("fore"));
    final shoulder = model.addJoint(Joint("shoulder", JointType.Revolute, base, upper));
    shoulder.axis = [0.0, 0, 1];
    shoulder.limits.lower = -3;
    shoulder.limits.upper = 3;
    final elbow = model.addJoint(Joint("elbow", JointType.Revolute, upper, fore));
    elbow.axis = [0.0, 0, 1];
    elbow.limits.lower = -3;
    elbow.limits.upper = 3;
    elbow.parentFramePosition = [1.0, 0, 0];
    final flange = model.addFrame(Frame("flange", fore));
    flange.position = [1.0, 0, 0];
    base.collisionShapes.push(CollisionShape(Box(0.1, 0.1, 0.1)));
    upper.collisionShapes.push(CollisionShape(Box(0.4, 0.05, 0.05), [0.5, 0, 0]));
    fore.collisionShapes.push(CollisionShape(Box(0.4, 0.05, 0.05), [0.5, 0, 0]));
    // Two finger pads meant to touch each other: simulation-only contact settings and a contact pair.
    final left = CollisionShape(Box(0.02, 0.02, 0.02), [0.95, 0.015, 0.1]);
    left.contact = ShapeContact.PairsOnly;
    final right = CollisionShape(Box(0.02, 0.02, 0.02), [0.95, -0.015, 0.1]);
    right.contact = ShapeContact.PairsOnly;
    fore.collisionShapes.push(left);
    fore.collisionShapes.push(right);
    model.contactPairs.push(ContactPair(fore.id, 1, fore.id, 2));
    model.links[1].collisionShapes.push(CollisionShape(Convex(cube(0.2, 0, 0, 0.04))));
    return model;
  }

  static function armOptions(name:String):RobotCollisionOptions {
    final options = RobotCollisionOptions(name) {
      tool = Tool("probe",
        "probe",
        Transform3.from(Vec3(0.1, 0, 0), Quat(0, 0, 0, 1)),
        ToolGeometry.box(Vec3(0.05, 0.05, 0.05), Vec3(0.05, 0, 0))),
      toolFrame = "flange"
    };
    return options;
  }

  /** A slider mechanism from CAD, its two parts carrying hulls (mm). */
  static function slider():AssemblySimulationModel {
    final assembly = AssemblyModel();
    assembly.add("base");
    assembly.add("slider");
    assembly.connector("base", "mount", AssemblyFrames.identity());
    assembly.connector("slider", "mount", AssemblyFrames.identity());
    assembly.mateOnAxis("slide",
      "prismatic",
      {occurrence: "base", connector: "mount"},
      {occurrence: "slider", connector: "mount"},
      AssemblyVector(0, 1, 0),
      0,
      {lower: 0, upper: 100, velocity: 20, effort: 50});
    final points = cube(0, 0, 0, 50);
    final vertices = Bytes.alloc(points.length * 8);
    for (index in 0...points.length) vertices.setDouble(index * 8, points[index]);
    final parts = AssemblyPhysicalPartView.fromSceneArtifact({
      metresPerUnit: 0.001,
      parts: [for (id in ["base", "slider"]) {
        id: id, name: id, red: 0.5,
        green: 0.5, blue: 0.5, materialId: "machined-steel", materialDensity: 7850.0, volume: 1000000.0, centerOfMass: [
          0.0,
          0.0,
          0.0
        ], inertia: [
          10000000000.0,
          0,
          0,
          0,
          10000000000.0,
          0,
          0,
          0,
          10000000000.0
        ], vertexCount: 8, indexCount: 0, vertices: vertices, normals: Bytes.alloc(0), indices: Bytes.alloc(0),
        faceRanges: []
      }]
    });
    return AssemblySimulationBridge.toRobotModel(assembly.definition("slider"), parts);
  }

  static function testRobotMechanismAndTerrain():Void {
    final description = CollisionDescription();
    final robot = RobotCollision.describe(description, arm(), armOptions("arm"));
    final mechanismOptions = RobotCollisionOptions("slider") {
      linkGroup = 2,
      rootPose = Transform3.from(Vec3(0, 3, 0), Quat(0, 0, 0, 1))
    };
    final mechanism = CadCollision.describeMechanism(description, slider(), mechanismOptions);
    final map = HeightMap("cell", -2, -2, 0.5, 9, 9);
    final terrain = HeightMapCollision.describe(description,
      "terrain", map, -3, Transform3.fromTranslation(0, 0, -0.5), 3);
    check(description.articulations.length == 2, "the robot and the mechanism are articulations");
    check(robot.toolBody >= 0 && robot.toolObjects.length == 1 && robot.hulls.length == 1, "tool and hull described");
    check(mechanism.hulls.length == 2, 'the mechanism carries its CAD hulls (${mechanism.hulls.length})');

    final world = NativeCollisionWorld();
    final build = description.build(world);
    check(build.layoutErrors.length == 0, 'a clean layout has no errors (${build.layoutErrors.length})');
    final objectId = (described:Int) -> build.objects[described];
    final foreBox = objectId(robot.shapes[2][0]);
    final toolBox = objectId(robot.toolObjects[0]);
    check(world.pairStatus(foreBox, toolBox) == CollisionPairStatus.Rigid, "the tool is rigid with its flange link");
    check(world.pairStatus(objectId(robot.shapes[1][0]), toolBox) == CollisionPairStatus.Adjacent,
      "the tool takes its link's adjacency");
    check(world.pairStatus(objectId(robot.shapes[0][0]), objectId(mechanism.hulls[0])) == CollisionPairStatus.Static,
      "two fixed bases are static");
    check(world.pairStatus(toolBox, objectId(terrain)) == CollisionPairStatus.Checked,
      "the tool is checked against terrain");
    check(world.pairStatus(toolBox, objectId(mechanism.hulls[1])) == CollisionPairStatus.Checked,
      "the tool is checked against the mechanism's moving part");

    // Turn the arm toward the mechanism (shoulder 90 degrees): its tool box reaches y = 2.1; the slider's
    // cube (50 mm half side) spans y 2.95..3.05 at rest.
    robot.bodies.place(build, robot.bodies.state([Math.PI / 2, 0.0]));
    var gap = world.pairDistances([CollisionPair(toolBox, objectId(mechanism.hulls[1]), -1, -1)])[0].distance;
    check(Math.abs(gap - (2.95 - 2.1)) < 1e-6, 'the tool against the slider ($gap)');
    // The slider moves out of the mechanism's own model: 0.1 m along y.
    mechanism.bodies.place(build, mechanism.bodies.state([0.1]));
    gap = world.pairDistances([CollisionPair(toolBox, objectId(mechanism.hulls[1]), -1, -1)])[0].distance;
    check(Math.abs(gap - (3.05 - 2.1)) < 1e-6, 'the slider follows its own model ($gap)');
    // Digging is a height update in the field's layout; the terrain stays clear of the arm.
    map.lowerTo(4, 4, -1.0);
    world.setHeights(build.objects[terrain], HeightMapCollision.heights(map));
    final near = world.distances(0.6).filter(d -> d.a == build.objects[terrain] || d.b == build.objects[terrain]);
    check(near.length > 0 && near[0].distance > 0.3, "the terrain lies under the arm");
    check(description.assumptions.length > 0, "the description records its assumptions");
    world.dispose();
  }

  /** A fixture through the robot at its reference is a layout error, not an allowed overlap (CL-D3). */
  static function testFixtureThroughTheRobotIsALayoutError():Void {
    final description = CollisionDescription();
    final robot = RobotCollision.describe(description, arm(), armOptions("arm"));
    final fixture = description.addFixed("fixture",
      Transform3.fromTranslation(1.5, 0, 0),
      CollisionGeometry.Box(0.1, 0.1, 0.1),
      3,
      0.0,
      "primitive");
    final world = NativeCollisionWorld();
    final build = description.build(world);
    final foreBox = build.objects[robot.shapes[2][0]];
    final errors = build.layoutErrors.filter(p -> (p.a == foreBox
      || p.b == foreBox) && (p.a == build.objects[fixture] || p.b == build.objects[fixture]));
    check(errors.length == 1, 'the fixture through the forearm is a layout error (${build.layoutErrors.length})');
    check(world.pairStatus(foreBox, build.objects[fixture]) == CollisionPairStatus.Checked, "and stays checked");
    world.dispose();
  }

  /** CL-D10: a PairsOnly shape is still checked against a fixture, and the contact pair is allowed with its reason. */
  static function testSimulationContactSettings():Void {
    final description = CollisionDescription();
    final robot = RobotCollision.describe(description, arm(), armOptions("arm"));
    final fixture = description.addFixed("fixture",
      Transform3.fromTranslation(1.95, 0.0, 0.3),
      CollisionGeometry.Box(0.05, 0.05, 0.05),
      3,
      0.0,
      "primitive");
    final world = NativeCollisionWorld();
    final build = description.build(world);
    final left = build.objects[robot.shapes[2][1]];
    final right = build.objects[robot.shapes[2][2]];
    check(world.pairStatus(left, right) == CollisionPairStatus.DeclaredContact,
      "a contact pair is allowed as declared contact");
    check(world.pairStatus(left, build.objects[fixture]) == CollisionPairStatus.Checked,
      "a PairsOnly shape is still checked against a fixture");
    final pads = world.distances(1.0).filter(d -> d.b == build.objects[fixture] && (d.a == left || d.a == right));
    check(pads.length == 2 && Math.abs(pads[0].distance - (0.25 - 0.12)) < 1e-6,
      'the pads are measured (${pads.length})');
    final ignored = description.assumptions.filter(a -> a.contains("simulation-only"));
    check(ignored.length == 2, 'the ignored settings are recorded (${ignored.length})');
    final flagged = RobotCollisionOptions("arm-2") {
      selfCollision = false,
      rootPose = Transform3.from(Vec3(0, -5, 0), Quat(0, 0, 0, 1))
    };
    RobotCollision.describe(description, arm(), flagged);
    check(description.assumptions.count(a -> a.contains("self-collision")) == 1,
      "the self-collision opt-out is recorded as ignored");
    world.dispose();
  }

  /** A non-convex L-shaped part decomposes into pieces that, inflated, enclose its tessellation; the cache reuses them. */
  static function testDecomposedPartEnclosesItsTessellation():Void {
    final a = Shape.box(100, 25, 20);
    final b = Shape.box(25, 100, 20);
    final part = a.fuse(b);
    final decomposer = NativeConvexDecomposer(50000);
    final cache = CadDecompositionCache();
    final description = CollisionDescription();
    final pieces = CadCollision.describePart(description,
      "bracket",
      AssemblyFrames.identity(),
      0.001,
      CadPartCollision.Decomposed(part, 0.1, 8),
      3,
      {decomposer: decomposer, cache: cache});
    check(pieces.length >= 2, 'the L needs several pieces (${pieces.length})');
    final inflation = description.objects[pieces[0]].inflation;
    check(inflation > 0 && inflation < 0.005, 'the inflation is small against the part ($inflation)');
    final recorded = description.assumptions.filter(t -> t.contains("bracket") && t.contains("inflated"));
    check(recorded.length == 1, "the inflation is recorded");
    if (recorded.length == 1) println(recorded[0]);
    // Again: the cached pieces are reused.
    CadCollision.describePart(description,
      "bracket",
      AssemblyFrames.identity(),
      0.001,
      CadPartCollision.Decomposed(part, 0.1, 8),
      3,
      {decomposer: decomposer, cache: cache});
    check(cache.decompositions == 1, "a part is decomposed once");

    // Every tessellation vertex, and points across its triangles, lies inside the inflated pieces.
    final mesh = CadCollisionMesh.of(part.tessellate(0.1), 0.001);
    final world = NativeCollisionWorld();
    final probeBody = world.addBody(0);
    final objects = [for (i in 0...pieces.length) {
      final object = description.objects[pieces[i]];
      final id = world.add(-1, Transform3.identity(), object.geometry);
      world.setInflation(id, object.inflation);
      id;
    }];
    final probe = world.add(probeBody, Transform3.identity(), CollisionGeometry.Sphere(1e-7));
    var worst = Math.NEGATIVE_INFINITY;
    var t = 0;
    while (t + 2 < mesh.indices.length) {
      for (weights in [[1.0, 0, 0], [0, 1.0, 0], [0, 0, 1.0], [1 / 3, 1 / 3, 1 / 3], [0.5, 0.5, 0], [0.2, 0.1, 0.7]]) {
        final p = [for (k in 0...3) weights[0] * mesh.vertices[3 * mesh.indices[t] + k] + weights[1]
          * mesh.vertices[3 * mesh.indices[t + 1] + k] + weights[2] * mesh.vertices[3 * mesh.indices[t + 2] + k]];
        world.setBodyPose(probeBody, Transform3.fromTranslation(p[0], p[1], p[2]));
        var nearest = Math.POSITIVE_INFINITY;
        for (d in world.pairDistances([for (o in objects) CollisionPair(probe,
          o, probeBody, -1)])) {
          nearest = Math.min(nearest,
            d.distance + 1e-7);
        }
        worst = Math.max(worst, nearest);
      }
      t += 3;
    }
    check(worst <= 1e-9, 'the inflated pieces enclose the tessellation (worst $worst)');
    world.dispose();
    part.close();
    a.close();
    b.close();
  }

  /** The hulls CollisionClearance is given (link hulls, a tool hull, parts and welds on the base link) land on the same bodies. */
  static function testClearanceBodies():Void {
    final description = CollisionDescription();
    final robot = RobotCollision.describe(description, arm(), armOptions("arm"));
    final objects = RobotCollision.addDescriptionShapes(description,
      robot,
      CollisionClearance.combine([
        CollisionClearance.convex("upper-hull", "upper", cube(0.5, 0, 0, 0.05), false),
        CollisionClearance.convex("torch", "fore", cube(1.05, 0, 0, 0.03), true),
        CollisionClearance.convex("workpiece", "base", cube(1.5, 1.0, 0, 0.1), false)
      ]));
    check(description.objects[objects[0]].body == robot.linkBody("upper"), "a link hull is on its link");
    check(description.objects[objects[1]].body == robot.toolBody, "a tool hull is on the tool body");
    check(description.objects[objects[2]].body == robot.linkBody("base"), "a part carried by the base is on the base");
    final world = NativeCollisionWorld();
    final build = description.build(world);
    check(build.layoutErrors.length == 0, "the clearance scene lays out cleanly");
    check(world.pairStatus(build.objects[objects[1]], build.objects[objects[2]]) == CollisionPairStatus.Checked,
      "the torch is checked against the workpiece");
    world.dispose();
  }

  /** A cube's corners (x, y, z triples) centred at (x, y, z) with half side `half`. */
  static function cube(x:Float,
      y:Float, z:Float, half:Float):Array<Float> return [for (i in 0...8) for (axis in 0...3)(if (axis
    == 0) x else if (axis == 1) y else z) + (if (((i >> axis) & 1) == 1) half else -half)];

  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw 'assertion failed: $message';
  }
}
