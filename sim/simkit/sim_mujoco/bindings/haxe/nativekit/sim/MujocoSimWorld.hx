package nativekit.sim;

import NativeKitSim;
import NativeKitSimMujoco;
import nativekit.scene.NodeId;
import nativekit.scene.Scene;
import spatialkit.Transform3;

/** Creates the engine-neutral simulation façade with the MuJoCo backend. */
class MujocoSimWorld implements std.Disposable {
  /** Unloaded velocity-mode response rate; force limits and contacts may reduce tracking. */
  public static function velocityResponseRate():Float return NativeKitSimMujoco.nksim_mujoco_velocity_response_rate();
  final world:SimWorld;

  private function new(world:SimWorld) {
    this.world = world;
  }

  public function configureIntegration(substeps:Int, integrator:Int):Void world.configureIntegration(substeps,
    integrator);

  public static function create(scene:Scene, ?options:SimWorldOptions):MujocoSimWorld {
    var desc = SimWorld.makeDescription(scene, options);
    var result = NativeKitSimMujoco.nksim_mujoco_world_create(desc);
    SimWorld.check(result.status, "mujocoWorld.create");
    // The successful MuJoCo factory resolves default to Physical; Ideal is
    // its only other supported level. Keep world-only checks in the guard.
    var actual = options != null && options.fidelity == SimulationFidelity.Ideal
      ? SimulationFidelity.Ideal : SimulationFidelity.Physical;
    try SimulationAcceptance.observe(actual) catch (error:Exception) {
      result.out_world.close();
      throw error;
    }
    return new MujocoSimWorld(SimWorld.fromNativeOwner(scene, result.out_world));
  }

  public function asSimWorld():SimWorld return world;

  public function nativeHandle():nksim_world return world.nativeHandle();

  public function beginTopologyUpdate():Void world.beginTopologyUpdate();

  public function endTopologyUpdate():Void world.endTopologyUpdate();

  public function reset():Void world.reset();

  public function createShapeBox(x:Float, y:Float, z:Float):Shape return world.createShapeBox(x, y, z);

  public function createShapeSphere(radius:Float):Shape return world.createShapeSphere(radius);

  public function createShapeCapsule(radius:Float, height:Float):Shape return world.createShapeCapsule(radius, height);

  public function createShapePlane(normalX:Float,
      normalY:Float, normalZ:Float, offset:Float):Shape return world.createShapePlane(normalX,
    normalY,
    normalZ,
    offset);

  public function createBody(node:NodeId, motion:MotionType, mass:Float,
      ?shape:Shape):Body return world.createBody(node,
    motion,
    mass,
    shape);

  public function createBodyWithOptions(node:NodeId, motion:MotionType, mass:Float, ?shape:Shape,
      ?options:SimBodyOptions):Body return world.createBodyWithOptions(node, motion, mass, shape, options);

  /** Local rest frames must meet at the same world pivot; axis is body A's +Z. */
  public function createJoint(type:JointType, bodyA:Body, bodyB:Body, frameA:Transform3,
      frameB:Transform3):Joint return world.createJoint(type, bodyA, bodyB, frameA, frameB);

  public function createJointWithOptions(type:JointType, bodyA:Body, bodyB:Body, frameA:Transform3, frameB:Transform3,
      ?options:SimJointOptions):Joint return world.createJointWithOptions(type, bodyA, bodyB, frameA, frameB, options);

  public function step():StepResult return world.step();

  public function snapshot():SimSnapshot return world.snapshot();

  public function dispose():Void world.dispose();

  public function isDisposed():Bool return world.isDisposed();
}
