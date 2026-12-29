import materia.cnc.CncCompileResult;
import materia.cnc.CncCompiler;
import materia.cnc.CncController;
import materia.cnc.CncWriter;
import materia.spatial.Vec3;
import materia.toolpath.motion.MachineBinding;
import materia.toolpath.path.ToolpathProgram;
import materia.toolpath.setup.Setup;
import materia.toolpath.setup.TravelEnvelope;
import materia.toolpath.tool.ToolLibrary;

/** Controller and physical binding used by CAM integration tests. */
class CamTestRig {
  public final controller:CncController = CncController();
  public final binding:MachineBinding;
  public var toolLibrary:ToolLibrary {
    get return controller.toolLibrary;
  }

  public function new() {
    binding = MachineBinding("work", "x", "y", "z", 0.2, materia.toolpath.motion.ToolpathChannels(""));
  }

  public function setTravelEnvelope(lower:Array<Float>,
      upper:Array<Float>):Void binding.setTravel(TravelEnvelope(Vec3(lower[0], lower[1], lower[2]),
    Vec3(upper[0], upper[1], upper[2])));

  public function compileDetailed(source:String,
      ?start:Vec3):CncCompileResult return CncCompiler.compileDetailed(source,
    controller,
    start,
    binding.travel);

  public function export(program:ToolpathProgram, setup:Setup):String {
    final setups = [setup];
    final ids = Map<String, Bool>();
    ids.set(setup.id, true);
    for (op in program.ops) {
      if (op is SetSetup(id, _)) {
        if (!ids.exists(id)) {
          final offset = controller.workOffset(controller.gCodeForSetup(id));
          setups.push(Setup(id, Vec3(offset[0], offset[1], offset[2])));
          ids.set(id, true);
        }
      }
    }
    return CncWriter.write(ToolpathProgram(program.ops, program.tools, setups), controller, binding.travel);
  }
}
