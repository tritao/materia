import materia.cnc.CncCompileResult;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncDialect;
import materia.spatial.Vec3;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.ToolLibrary;

typedef CncTestRigOptions = {
  ?initialPosition:Array<Float>,
  ?positionTolerance:Float,
  ?orientationTolerance:Float,
  ?dialect:CncDialect,
  ?maxBlendTurnAngleRadians:Float
}

/** Test fixture that keeps controller settings separate from physical binding. */
class CncTestRig {
  public final controller:CncController;
  public final binding:MachineBinding;
  public final start:Vec3;
  public var toolLibrary:ToolLibrary {
    get return controller.toolLibrary;
  }

  public function new(frameId:String,
      xAxisId:String,
      yAxisId:String,
      zAxisId:String,
      rapidSpeed:Float,
      ?options:CncTestRigOptions) {
    final dialect = options?.dialect ?? CncDialect.LinuxCnc;
    final positionTolerance = options?.positionTolerance ?? 0.0005;
    final orientationTolerance = options?.orientationTolerance ?? 0.02;
    final maxBlendTurnAngleRadians = options?.maxBlendTurnAngleRadians ?? (Math.PI * 5.0 / 6.0);
    controller = CncController(dialect);
    binding = MachineBinding(frameId,
      xAxisId,
      yAxisId,
      zAxisId,
      rapidSpeed,
      materia.toolpath.motion.ToolpathChannels(""), {
        positionTolerance: positionTolerance,
        orientationTolerance: orientationTolerance,
        maxBlendTurnAngleRadians: maxBlendTurnAngleRadians
      });
    final initial = options?.initialPosition ?? [0.0, 0.0, 0.0];
    if (initial.length != 3) throw "CNC test start needs three coordinates";
    start = Vec3(initial[0], initial[1], initial[2]);
  }

  public function setTravelEnvelope(lower:Array<Float>,
      upper:Array<Float>):Void binding.setTravel(TravelEnvelope(Vec3(lower[0], lower[1], lower[2]),
    Vec3(upper[0], upper[1], upper[2])));

  public function compileDetailed(source:String):CncCompileResult return CncCompiler.compileDetailed(source,
    controller,
    start,
    binding.travel);
}
