package machinekit.pressbrake.planning;

import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;

/** Check the physical transfer between already selected grips before admitting a successor. */
interface BendTransitionCheck {
  function rejection(sheet:Sheet, previous:Null<BendProgramStep>, next:BendProgramStep):Null<SheetDiagnosis>;
}
