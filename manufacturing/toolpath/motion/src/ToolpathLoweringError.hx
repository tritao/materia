package materia.toolpath.motion;

/** Typed lowering failures returned by `ToolpathLowering.tryLower`. */
enum ToolpathLoweringError {
  MissingWireBinding(message:String);
  UnprojectedMachineMove(message:String);
  InvalidInput(message:String);
}

/** Human-readable formatting helpers for `ToolpathLoweringError`. */
class ToolpathLoweringErrors {
  public static function format(error:ToolpathLoweringError):String return switch error {
    case MissingWireBinding(message): message;
    case UnprojectedMachineMove(message): message;
    case InvalidInput(message): message;
  };
}
