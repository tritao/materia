package materia.robot.testing;

import materia.collision.CollisionGeometry;
import materia.collision.CollisionMarginClass;
import materia.robot.collision.CollisionClearance;
import materia.robot.collision.CollisionClearanceLayout;
import materia.robot.collision.CollisionSceneBuilder;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;
import materia.robot.collision.RobotCollision.RobotLinkShape;
import materia.robot.manipulation.KinematicGroup;
import materia.spatial.Transform3;

/** Standalone fixtures author mechanisms and work/obstacles explicitly through the kit adapters. */
class CollisionFixture {
  final reference:Array<Float>;
  final hulls:Array<{hull:RobotLinkShape, tool:Bool}> = [];
  final fixtures:Array<{name:String, vertices:Array<Float>, pose:Transform3, work:Bool}> = [];

  public function new(final arm:KinematicGroup, reference:Array<Float>, final margin:Float = 0.005,
      final contactMargin:Float = 0.0005) {
    this.reference = reference.copy();
  }

  public function mechanism(name:String, link:String, vertices:Array<Float>, tool:Bool = false):Void {
    var index = -1;
    for (i in 0...arm.robot.links.length) {
      if (arm.robot.links[i].id == link) index = i;
    }
    if (index < 0) throw 'Fixture hull "$name" has unknown link "$link"';
    hulls.push({
      hull: RobotLinkShape(index,
        name,
        materia.robot.model.CollisionShape(CollisionGeometry.Convex(vertices)),
        tool ? CollisionMarginClass.Tool : CollisionMarginClass.Installed),
      tool: tool
    });
  }

  public function fixture(name:String, vertices:Array<Float>, work:Bool,
      ?pose:Transform3):Void fixtures.push({
        name: name,
        vertices: vertices,
        pose: pose ?? Transform3.identity(),
        work: work
      });

  public function layout():CollisionClearanceLayout {
    final scene = CollisionSceneBuilder(arm,
      reference,
      "fixture",
      margin,
      arm.stateOf(reference),
      [for (entry in hulls) entry.hull]);
    for (entry in hulls) scene.identify(entry.hull.name, Mechanism("fixture", arm.robot.links[entry.hull.link].id));
    for (part in fixtures) {
      final at = part.pose;
      scene.addGeometry(part.name,
        part.work ? Loose : Fixture,
        CollisionGeometry.Convex(part.vertices),
        Transform3.fromArrays([at.x, at.y, at.z], [at.qx, at.qy, at.qz, at.qw]));
    }
    scene.description.setGroupMargins(CollisionMarginClass.Tool, CollisionMarginClass.Work, margin, contactMargin);
    scene.bodies.declare();
    return CollisionClearanceLayout(scene.description, scene.bodies);
  }

  public function clearance():CollisionClearance {
    final layout = layout();
    return CollisionClearance(arm,
      layout.description,
      reference,
      () -> materia.collision.native.NativeCollisionWorld(),
      layout.bodies);
  }
}
