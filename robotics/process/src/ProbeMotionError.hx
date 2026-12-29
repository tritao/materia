package materia.process;

/** Typed planning failures returned by `ProbeMotionPlanner.try*`. */
enum ProbeMotionError {
  InvalidInput(message:String);
  NoIkSolution(message:String);
  Collision(message:String);
  PlanningFailed(message:String);
}

/** Human-readable formatting helpers for `ProbeMotionError`. */
class ProbeMotionErrors {
  public static function format(error:ProbeMotionError):String return switch error {
    case InvalidInput(message): message;
    case NoIkSolution(message): message;
    case Collision(message): message;
    case PlanningFailed(message): message;
  };
}
