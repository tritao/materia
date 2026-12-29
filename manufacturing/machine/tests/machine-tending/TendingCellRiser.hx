import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.milling.MillPanel;
import materia.machine.robotics.CobotArm;

/** The fabricated pedestal shared by the reach model and the assembled tending cell. */
class TendingCellRiser extends MillPanel {
  public static inline final WIDTH:Float = 120;
  public static inline final DEPTH:Float = 120;

  public function new(height:Float) super(WIDTH, DEPTH, height, "steel");

  /** World frame of the arm's floor connector at its selected subassembly placement. */
  public static function armFloorFrame(arm:CobotArm, placement:AssemblyFrame):AssemblyFrame {
    final poses = arm.solvedPoses();
    final baseFlange = poses.get("baseFlange");
    if (baseFlange == null) throw "Cobot arm has no solved base flange";
    return AssemblyFrames.compose(placement,
      AssemblyFrames.compose(baseFlange, arm.memberConnectorFrame("baseFlange", "floor")));
  }

  /** Riser-local seat frame that leaves the arm subassembly at its selected placement. */
  public static function armSeatFrame(arm:CobotArm,
      riserPose:AssemblyFrame,
      placement:AssemblyFrame):AssemblyFrame return AssemblyFrames.compose(AssemblyFrames.inverse(riserPose),
    armFloorFrame(arm, placement));
}
