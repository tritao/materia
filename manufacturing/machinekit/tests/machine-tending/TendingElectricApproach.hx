import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyState;
import materia.robot.collision.CollisionSceneBuilder.CollisionOwner;

/** The physical state during an approach; grasp/release are separate transitions. */
class TendingElectricApproach {
  public final stockOwner:CollisionOwner;
  public final jawOpeningMm:Float;
  public function new(public final station:String,
      public final side:String,
      public final targetWrist:AssemblyFrame,
      flangeLink:String,
      public final isTransport:Bool = false,
      public final isWithdrawal:Bool = false) {
    if (side != "a" && side != "b") throw "Electric approach needs a selected gripper";
    final pick = !isTransport && (station == "vise-seat" || station.startsWith("infeedTray-"));
    final fixedStock = isWithdrawal ? !pick : pick;
    stockOwner = fixedStock ? Fixture : Held("electric-arm", flangeLink);
    jawOpeningMm = fixedStock ? 25 : 17;
  }
  public static function transport(flangeLink:String):TendingElectricApproach return TendingElectricApproach("transport",
    "a",
    AssemblyFrames.identity(),
    flangeLink,
    true);
  public static function withdrawal(station:String,
      side:String, wrist:AssemblyFrame,
      flangeLink:String):TendingElectricApproach return TendingElectricApproach(station,
    side,
    wrist,
    flangeLink,
    false,
    true);
  public function stockFixed():Bool return switch (stockOwner) {
    case Fixture:
      true;
    default:
      false;
  }
  public function stockPose(tool:AssemblyState):AssemblyFrame return AssemblyFrames.compose(targetWrist,
    tool.worldPose(side + "-blank-60"));
}
