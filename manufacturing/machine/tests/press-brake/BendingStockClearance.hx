import materia.collision.CollisionDescription;
import materia.collision.CollisionWorld;
import materia.machine.fluid.pneumatic.SuctionFacet;
import materia.machine.robotics.EndEffector;

/** Stock approaches only typed suction contacts; all other tool and arm members keep the air margin. */
class BendingStockClearance {
  public static inline final CUP_MARGIN:Float = BendingVacuumTool.HOLD_GAP_METRES / 2;

  public static function contacts(tool:EndEffector, prefix:String = ""):Array<String>
    return [for (member in tool.components()) if (SuctionFacet.of(member.component) != null) prefix + member.id];

  public static function apply(world:CollisionWorld, stock:Array<Int>, cups:Array<Int>):Void {
    for (part in stock) {
      for (cup in cups) world.setObjectMargins(part, cup, CUP_MARGIN, CUP_MARGIN);
    }
  }

  public static function describe(scene:CollisionDescription, stock:Array<Int>, cups:Array<Int>):Void {
    for (part in stock) {
      for (cup in cups) scene.setObjectMargins(part, cup, CUP_MARGIN, CUP_MARGIN);
    }
  }
}
