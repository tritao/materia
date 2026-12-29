package materia.machine.pressbrake.planning;

import materia.cad.sheetmetal.Sheet;
import materia.material.sheetmetal.SheetDiagnosis;

/** Check the physical transfer between already selected grips before admitting a successor. */
interface BendTransitionCheck {
  function rejection(sheet:Sheet, previous:Null<BendProgramStep>, next:BendProgramStep):Null<SheetDiagnosis>;
}
