package materia.machine.enclosure;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.MachineAssembly;
import materia.machine.structural.RectTubeMember;

/** Geometric guide and leaf with a real prismatic joint. Closed/open coordinate switches are exported with the assembly. */
class SlidingDoor extends MachineAssembly {
  public final stroke:Float;
  public final leaf:EnclosurePanel;
  public static inline final SPEED_MM_PER_SECOND:Float = 200;
  public static inline final SWITCH_TOLERANCE_MM:Float = 0.5;

  public function new(width:Float, height:Float, constructionId:String = "polycarbonate-6", gap:Float = 10) {
    if (!(gap > 0) || !Math.isFinite(gap)) throw "Door needs a finite positive running gap";
    super();
    leaf = EnclosurePanel(width, height, constructionId);
    stroke = width + gap;
    final railPose = AssemblyFrames.fromRotationMatrix(-width / 2, 0, height + gap + 10, [0, 0, 1, 1, 0, 0, 0, 1, 0]);
    addComponent("rail", RectTubeMember(20, 20, 2, width + stroke), railPose);
    addComponent("leaf", leaf);
    addMemberConnector("rail",
      "slide",
      AssemblyFrames.compose(AssemblyFrames.inverse(railPose), leaf.connector("mount").frame));
    addMateOnAxis("slide",
      "prismatic",
      "rail",
      "slide",
      "leaf",
      "mount",
      {
        axis: AssemblyVector(1, 0, 0),
        value: 0,
        limits: {
          lower: 0,
          upper: stroke,
          velocity: SPEED_MM_PER_SECOND,
          acceleration: 400,
          effort: null,
          overtravel: SWITCH_TOLERANCE_MM
        }
      });
    addSwitch("closed",
      "slide",
      {lower: -SWITCH_TOLERANCE_MM, upper: SWITCH_TOLERANCE_MM, velocity: null, effort: null});
    addSwitch("open",
      "slide",
      {lower: stroke - SWITCH_TOLERANCE_MM, upper: stroke + SWITCH_TOLERANCE_MM, velocity: null, effort: null});
    addMemberConnector("rail", "mount", AssemblyFrames.inverse(railPose));
    exposeConnector("mount", "rail", "mount");
  }
}
