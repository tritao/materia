package materia.cadbridge;

import materia.cadbridge.EndEffectorCollision.EndEffectorCollisionOptions;
import materia.cad.modeling.AssemblyState;
import materia.machine.component.ComponentDetail;
import materia.machine.robotics.EndEffector;
import materia.machine.robotics.EndEffector.EndEffectorSolvedContext;
import materia.machine.robotics.EndEffectorFrames;
import materia.assembly.AssemblyFrames;
import materia.robot.model.CollisionShape;
import materia.robot.spatial.Inertia3;
import materia.robot.tool.MassProperties;
import materia.robot.tool.Tool;
import materia.robot.tool.ToolGeometry;
import materia.spatial.Millimetres;
import materia.spatial.Quat;
import materia.spatial.Vec3;

/** Convert one end-effector working frame into a RobotKit tool. */
class EndEffectorBridge {
  public static function toTool(endEffector:EndEffector,
      frameName:String,
      ?state:AssemblyState,
      ?id:String,
      ?collisionOptions:EndEffectorCollisionOptions,
      boxCollision:Bool = false):Tool {
    if (endEffector == null) throw "End effector is required";
    endEffector.validate();
    final solved = endEffector.solve(state);
    final transform = EndEffectorFrames.toRobotFrame(endEffector.mountTFrame(frameName, state, solved));
    final properties = endEffector.massPropertiesAtMount(state, solved);
    if (properties.unaccounted.length
      != 0) {
      throw 'End effector has unaccounted BOM mass: ${properties.unaccounted.join(", ")}';
    }
    if (!Math.isFinite(properties.mass) || properties.mass <= 0) throw "End effector requires positive mass";
    final centre = EndEffectorFrames.pointYToZ(properties.centreOfMass.x,
      properties.centreOfMass.y,
      properties.centreOfMass.z);
    final tensor = properties.inertia;
    final inertia = tensor == null ? null : Inertia3(tensor.xx * 1e-6,
      tensor.xy * 1e-6,
      tensor.xz * 1e-6,
      tensor.yy * 1e-6,
      tensor.yz * 1e-6,
      tensor.zz * 1e-6).rotated(Quat(Math.sqrt(0.5),
      0,
      0,
      Math.sqrt(0.5)));
    final mass = MassProperties(properties.mass,
      Vec3(Millimetres.of(centre.x).toMetres().value,
      Millimetres.of(centre.y).toMetres().value,
      Millimetres.of(centre.z).toMetres().value),
      inertia);
    var collision:Array<CollisionShape>;
    if (boxCollision) {
      final bounds = envelopeBox(endEffector, solved);
      collision = ToolGeometry.box(bounds.halfExtents, bounds.centre);
    } else {
      final result = EndEffectorCollision.pieces(endEffector, state, collisionOptions, solved);
      collision = ToolGeometry.convex([for (piece in result.pieces) piece.vertices], result.padding);
    }
    return Tool(id ?? frameName, frameName, transform, collision, properties.mass, mass);
  }

  /** Axis-aligned bounds of all component envelopes in the robot flange frame. */
  static function envelopeBox(endEffector:EndEffector, solved:EndEffectorSolvedContext):{
    centre:Vec3,
    halfExtents:Vec3
  } {
    final mountInverse = AssemblyFrames.inverse(solved.mountWorld);
    var minX = Math.POSITIVE_INFINITY, minY = Math.POSITIVE_INFINITY, minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY, maxY = Math.NEGATIVE_INFINITY, maxZ = Math.NEGATIVE_INFINITY;
    for (member in endEffector.components()) {
      if (endEffector.collisionExcluded(member.id)) continue;
      final part = member.component.geometry(Envelope);
      var bounds:CadKit.Bounds;
      {
        defer part.close();
        bounds = part.shape.bounds();
      }
      final min = bounds.get_min(), max = bounds.get_max();
      final pose = solved.poses.get(member.id);
      if (pose == null) throw 'Missing solved pose for "${member.id}"';
      final relative = AssemblyFrames.compose(mountInverse, pose);
      for (x in [min.get_x(),
        max.get_x()]) {
        for (y in [min.get_y(), max.get_y()]) {
          for (z in [min.get_z(), max.get_z()]) {
            final point = AssemblyFrames.transformPoint(relative, x, y, z);
            final robot = EndEffectorFrames.pointYToZ(point.x, point.y, point.z);
            minX = Math.min(minX, robot.x);
            minY = Math.min(minY, robot.y);
            minZ = Math.min(minZ, robot.z);
            maxX = Math.max(maxX, robot.x);
            maxY = Math.max(maxY, robot.y);
            maxZ = Math.max(maxZ, robot.z);
          }
        }
      }
    }
    if (!Math.isFinite(minX) || !Math.isFinite(maxX)) throw "End effector needs envelope geometry for collision";
    return {
      centre: Vec3(Millimetres.of((minX + maxX) * 0.5).toMetres().value,
        Millimetres.of((minY + maxY) * 0.5).toMetres().value,
        Millimetres.of((minZ + maxZ) * 0.5).toMetres().value),
      halfExtents: Vec3(Millimetres.of((maxX - minX) * 0.5).toMetres().value,
        Millimetres.of((maxY - minY) * 0.5).toMetres().value,
        Millimetres.of((maxZ - minZ) * 0.5).toMetres().value)
    };
  }
}
