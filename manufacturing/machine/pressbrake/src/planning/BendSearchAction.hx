package materia.machine.pressbrake.planning;

/** Feasibility depends on completed bends; preparation costs depend on the preceding search state. */
class BendSearchAction {
  /** Bends completed before this action, for failure records made when its grips are checked. */
  public final before:Array<Int>;
  /** Per-grip outcome, filled the first time the search takes one of this action's states. */
  public var accepted:Null<Array<Bool>> = null;

  public function new(public final id:Int,
      public final setup:BendSetupResult,
      public final gauge:BackgaugeStroke,
      public final grips:Array<SheetGrip>,
      before:Array<Int>) {
    this.before = before;
  }
}
