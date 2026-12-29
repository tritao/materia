package materia.machine.operator;

/** One of the three profile keys beside the fixed Start, Hold and Stop keys. */
class OperatorKey {
  public static inline final MAX_LABEL:Int = 6;
  public function new(public final action:KeyAction, public final label:String) {
    if (action == Unused) {
      if (label != "") throw "An unused key has no label";
    } else {
      OperatorProfile.requireLabel(label, MAX_LABEL, "key label");
    }
  }
}
