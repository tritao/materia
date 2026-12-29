import materia.toolpath.motion.ToolpathLoweringResult;
import materia.toolpath.motion.ToolpathMotion;

/** Execution used only by CAM integration tests. */
class CamTestLowering {
  public static function lower(program:materia.toolpath.path.ToolpathProgram,
      machine:CamTestRig):ToolpathLoweringResult {
    return ToolpathMotion.lower(program, machine.binding);
  }
}
