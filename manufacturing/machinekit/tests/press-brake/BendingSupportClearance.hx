import materia.collision.CollisionDescription;
import materia.robot.collision.CollisionClearance;

/** Working proximity to the selected support top, only during its Cartesian handling stroke.
 * Typed cups may approach that top at the existing working margin; bars, columns and all
 * other fixtures retain the ordinary air margin. Transport never uses this policy.
 */
class BendingSupportClearance {
  public static function describe(scene:CollisionDescription, support:String, cups:Array<Int>):Void {
    final tops = [for (i in 0...scene.objects.length)
      if (scene.objects[i].name == support || scene.objects[i].name.startsWith(support + "/piece-")) i];
    if (tops.length == 0) throw "Handling contact support has no collision geometry: " + support;
    for (top in tops) {
      final body = scene.objects[top].body;
      if (body < 0 || !scene.bodies[body].fixed) throw "Handling contact support must be fixed";
      for (cup in cups) {
        scene.setObjectMargins(top, cup, CollisionClearance.CONTACT_MARGIN,
          CollisionClearance.CONTACT_MARGIN);
      }
    }
  }
}
