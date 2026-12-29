package materia.human.sim;

import materia.robot.model.CollisionShape;
import materia.robot.model.RobotModel;
import materia.spatial.Transform3;

/** Bounding spheres for a robot model's authored link collision shapes. */
class RobotLinkBounds {
  public static function shapes(model:RobotModel):Array<{link:Int, shape:Int, offset:Array<Float>, radius:Float}> {
    final result = [];
    for (link in 0...model.links.length) {
      for (shape in 0...model.links[link].collisionShapes.length) {
        final collision = model.links[link].collisionShapes[shape];
        result.push({link: link, shape: shape, offset: collision.position.copy(), radius: radius(collision)});
      }
    }
    return result;
  }

  public static function radius(shape:CollisionShape):Float return materia.collision.CollisionBounds.of(shape.geometry,
    Transform3.identity(),
    shape.inflation).radius;

  /** Applies a link's world rotation to a link-local collision centre. */
  public static function worldCenter(position:Array<Float>, rotation:Array<Float>, offset:Array<Float>):Transform3 {
    final x = offset[0];
    final y = offset[1];
    final z = offset[2];
    final qx = rotation[0];
    final qy = rotation[1];
    final qz = rotation[2];
    final qw = rotation[3];
    final tx = 2 * (qy * z - qz * y);
    final ty = 2 * (qz * x - qx * z);
    final tz = 2 * (qx * y - qy * x);
    return Transform3(position[0] + x + qw * tx + qy * tz - qz * ty,
      position[1] + y + qw * ty + qz * tx - qx * tz,
      position[2] + z + qw * tz + qx * ty - qy * tx);
  }
}
