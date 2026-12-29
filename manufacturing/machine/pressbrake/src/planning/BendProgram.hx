package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.SheetState;
import std.collections.ReadonlyArray;

/** Derived executable bend data; authoring edits require planning again. */
class BendProgram {
  final ordered:Array<BendProgramStep>;
  public var expectedTime:Float {
    get {
      var seconds = 0.0;
      for (step in ordered) seconds += step.time.total;
      return seconds;
    }
  }
  public function new(steps:Array<BendProgramStep>) {
    ordered = steps.copy();
  }
  public function steps():ReadonlyArray<BendProgramStep> return ordered;
  public function finalState():SheetState {
    final state = SheetState();
    for (step in ordered) {
      state.set(step.setup.bend, step.setup.process.targetAngle);
    }
    return state;
  }
}
