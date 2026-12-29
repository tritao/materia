package materia.sim.blueprint.ui;

import app.core.ui.PerspectiveCamera;
import app.core.ui.PerspectiveCamera.PerspectiveRay;
import app.core.ui.PerspectiveCamera.PerspectiveScreenPoint;
import materia.cad.scene.CadSceneGeometry;
import materia.spatial.Transform3;
import materia.spatial.Vec3;

/**
 * The viewport camera as seen from a part placed in an assembly: rays come out in the part's own frame and points of
 * that frame project to where the placed part shows them. A `PerspectiveCamera` orbits about world Z and so cannot
 * itself be moved into a tipped frame.
 */
class BlueprintPartFrameCamera extends PerspectiveCamera {
  /** `pose` is part to assembly, translation in millimetres. */
  public function new(var viewer:PerspectiveCamera, final pose:Transform3) super();

  /** Look through `next` from now on. */
  public function follow(next:PerspectiveCamera):Void viewer = next;

  override public function screenRay(x:Float, y:Float, width:Float, height:Float):PerspectiveRay {
    final ray = viewer.screenRay(x, y, width, height);
    final inverse = pose.inverse();
    final origin = inverse.transformPointVec(Vec3(ray.originX, ray.originY, ray.originZ)
      .scale(1.0 / CadSceneGeometry.METRES_PER_MILLIMETRE)).scale(CadSceneGeometry.METRES_PER_MILLIMETRE);
    final along = inverse.transformVectorVec(Vec3(ray.directionX, ray.directionY, ray.directionZ));
    return PerspectiveRay(origin.x, origin.y, origin.z, along.x, along.y, along.z);
  }

  override public function project(x:Float, y:Float, z:Float, width:Float, height:Float):Null<PerspectiveScreenPoint> {
    final world = pose.transformPointVec(Vec3(x, y, z).scale(1.0 / CadSceneGeometry.METRES_PER_MILLIMETRE))
      .scale(CadSceneGeometry.METRES_PER_MILLIMETRE);
    return viewer.project(world.x, world.y, world.z, width, height);
  }
}
