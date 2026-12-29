import materia.machine.assembly.AssemblyPreview;
import materia.machine.robotics.CobotArm;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;

/** One invocation's reference assemblies and artifacts, shared by hashing and validation.
 * Custom study cells stay invocation-local; only the fixed reference inputs may use disk caching.
 */
class TendingReachInputs {
  public final cell:EnclosedBenchMill;
  public final source:CobotArm;
  public final tool:materia.machine.robotics.DualArmGripperTool;
  public final assembly:materia.machine.assembly.MachineAssembly;
  public final millScene:SceneArtifactData;
  public final armScene:SceneArtifactData;

  public function new(customCell:Null<EnclosedBenchMill>, persistent:Bool = false) {
    // A supplied cell may have runtime overrides: never reuse its disk artifact.
    final cache = TendingGeometryCache(persistent && customCell == null);
    this.cell = customCell ?? EnclosedBenchMill();
    tool = TendingReach.tendingTool();
    source = CobotArm(TendingReach.ARM_CLASS, tool);
    assembly = TendingReach.armAssembly(source);
    final mill = cache.scene("reach-mill", () -> AssemblyPreview.scene(this.cell, "reach-mill"));
    final arm = cache.scene("reach-arm", () -> AssemblyPreview.scene(assembly, "reach-arm"));
    millScene = mill.data;
    armScene = arm.data;
  }
}
