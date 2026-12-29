package materia.machine.operator;

/** The pendant refuses to jog `axis` while the machine condition holds. */
class JogRule {
  public function new(public final axis:String, public final blockedWhen:OperatorCondition,
      public final reason:String) {
    OperatorProfile.requireId(axis, "jog rule axis");
    OperatorProfile.requireLabel(reason, 21, "jog rule reason");
  }
}
