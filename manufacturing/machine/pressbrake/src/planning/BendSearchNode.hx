package materia.machine.pressbrake.planning;

/** Action and grip transition that produced a search node. */
typedef BendSearchTransition = {
  action:Int,
  gripIndex:Int,
  ?pending:BendSearchAction
}

/** Search ownership is private to one planning run; the program only receives copied step arrays. */
class BendSearchNode {
  final action:Int;
  public final gripIndex:Int;
  /** The action whose grip this state takes; its grips are checked when the state is first taken. */
  public final pending:Null<BendSearchAction>;

  public function new(public final steps:Array<BendProgramStep>,
      public final completed:Array<Int>,
      public final seconds:Float,
      public final estimate:Float,
      public final serial:Int,
      ?transition:BendSearchTransition) {
    action = transition?.action ?? -1;
    gripIndex = transition?.gripIndex ?? -1;
    pending = transition?.pending;
  }

  public function last():Null<BendProgramStep> return steps.length == 0 ? null : steps[steps.length - 1];
  /** Ordinal action/grip keys preserve exact floats and arbitrary authored station names. */
  public function key():String return keyFor(completed.join(","), action, gripIndex);
  public static function keyFor(completed:String,
      action:Int, gripIndex:Int):String return completed + "/" + action + "/" + gripIndex;

  public static function compare(a:BendSearchNode, b:BendSearchNode):Int {
    if (a.estimate != b.estimate) return a.estimate < b.estimate ? -1 : 1;
    if (a.completed.length != b.completed.length) return a.completed.length > b.completed.length ? -1 : 1;
    if (a.seconds != b.seconds) return a.seconds < b.seconds ? -1 : 1;
    return if (a.serial < b.serial) -1 else if (a.serial > b.serial) 1 else 0;
  }
}
