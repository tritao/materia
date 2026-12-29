package materia.machine.operator;

/** One controllable axis or joint, named by the stable id the motion layer uses. */
class OperatorAxis {
  public static inline final MAX_LABEL:Int = 12;
  public function new(public final id:String, public final label:String) {
    OperatorProfile.requireId(id, "axis id");
    OperatorProfile.requireLabel(label, MAX_LABEL, "axis label");
  }
}
