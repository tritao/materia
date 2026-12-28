package app.recipe;

import cadkit.scene.CadSceneGeometry;
import machinekit.authoring.RecipeDocument;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

/** The displayed motion is cheap. Only a settled dependent group needs the full recipe edit. */
typedef PlacementPreview = {
  final base:RecipeDocument;
  final id:String;
  final center:Array<Float>;
  final motion:Transform3;
  final value:Float;
  final proposal:() -> std.Result<RecipeDocument, String>;
}

/** Relative motion from a placement edit in recipe coordinates (world millimetres). */
class PlacementMotion {
  /** A tilted bore travels more than one millimetre per millimetre of its independent coordinate. */
  public static function slide(direction:Array<Float>, change:Float):Transform3 {
    final delta = Vec3.fromArray(direction).scale(change);
    return Transform3.fromTranslation(delta.x, delta.y, delta.z);
  }

  /** Rotate about the authored joint line, or about world Z through the placement origin for yaw. */
  public static function turn(origin:Array<Float>, degrees:Float, ?direction:Array<Float>):Transform3 {
    final pivot = Vec3.fromArray(origin);
    final rotation = Quat.fromAxisAngle(direction == null ? Vec3.unitZ() : Vec3.fromArray(direction),
      degrees * Math.PI / 180);
    return Transform3.from(pivot.sub(rotation.rotate(pivot)), rotation);
  }

  /** The viewport overrides the mesh centre in metres and rotates the already placed mesh. */
  public static function preview(id:String, center:Array<Float>,
      motion:Transform3):simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual {
    final visual = motion.scaled(CadSceneGeometry.METRES_PER_MILLIMETRE);
    return {
      id: RecipeScene.objectId(id),
      position: visual.transformPointVec(Vec3.fromArray(center)).toArray(),
      rotation: visual.rotationArray()
    };
  }
}
