package materia.machine.pressbrake.planning;

/** One action's preparation and timing, shared across its checked grip candidates. */
class BendPreparation {
  public final flip:Bool;
  final previousGrip:Null<SheetGrip>;
  final heldTime:BendTimeBreakdown;
  final changedTime:BendTimeBreakdown;
  public function new(previous:Null<BendProgramStep>,
      public final setup:BendSetupResult,
      public final gauge:BackgaugeStroke,
      timing:BendTimeModel,
      initialFaceAUp:Bool = true) {
    flip = previous
      == null ? initialFaceAUp != setup.orientation.faceAUp : previous.setup.orientation.faceAUp
      != setup.orientation.faceAUp;
    previousGrip = previous?.grip;
    heldTime = timing.measure(previous, setup, gauge, flip, false);
    changedTime = previous == null ? heldTime : timing.measure(previous, setup, gauge, flip, true);
  }
  public function regrip(grip:SheetGrip):Bool {
    final held = previousGrip;
    return held != null && !BendTimeModel.sameGrip(held, grip);
  }
  public function time(grip:SheetGrip):BendTimeBreakdown return regrip(grip) ? changedTime : heldTime;
}
