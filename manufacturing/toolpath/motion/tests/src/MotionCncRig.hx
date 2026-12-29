import materia.cnc.CncController;
import materia.spatial.Vec3;
import materia.toolpath.motion.MachineBinding;

/** CNC controller and physical binding for integration tests pending relocation. */
class MotionCncRig {
  public final controller:CncController = CncController();
  public final binding:MachineBinding;
  public final start:Vec3;

  public function new(frameId:String,
      xAxisId:String,
      yAxisId:String,
      zAxisId:String,
      rapidSpeed:Float,
      ?initialPosition:Array<Float>,
      positionTolerance:Float = 0.0005) {
    binding = MachineBinding(frameId,
      xAxisId,
      yAxisId,
      zAxisId,
      rapidSpeed,
      materia.toolpath.motion.ToolpathChannels(""),
      {positionTolerance: positionTolerance});
    final initial = initialPosition ?? [0.0, 0.0, 0.0];
    start = Vec3(initial[0], initial[1], initial[2]);
  }
}
