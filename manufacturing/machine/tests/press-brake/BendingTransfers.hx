import materia.cad.sheetmetal.Sheet;
import materia.machine.pressbrake.planning.BendProgramStep;
import materia.machine.pressbrake.planning.BendTransitionCheck;
import materia.machine.pressbrake.planning.SheetGrip;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

typedef BendingClampTransfer = {
  var entry:ReadonlyArray<Float>;
  var approach:Array<Float>;
}

/** Choose real table support, or retain the stock under a checked press clamp while changing grips. */
class BendingTransfers implements BendTransitionCheck {
  var placement:Null<BendingSupportPlacement>;
  final supportChecks:Map<String, Null<String>> = [];

  public function new(final cell:BendingCell, final factory:BendingRobotGripFactory) {}

  public function rejection(sheet:Sheet, previous:Null<BendProgramStep>, next:BendProgramStep):Null<SheetDiagnosis> {
    if (!next.regrip) return null;
    if (previous == null) throw "A regrip needs its previous material grip";
    if (placement == null) placement = BendingSupportPlacement(cell, sheet);
    final grip = next.grip;
    final reason = supportRejection(sheet, previous.grip, next);
    return reason == null || checkedHandoff(sheet, previous.grip, next) != null ? null
      : SheetDiagnosis("press.regrip-support", reason, ["wall:" + grip.wall]);
  }

  public function clampEntry(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<BendingClampTransfer> {
    if (placement == null) placement = BendingSupportPlacement(cell, sheet);
    if (supportRejection(sheet, previous, next) == null) return null;
    return checkedHandoff(sheet, previous, next);
  }

  function supportRejection(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<String> {
    final evaluation = next.setup.stroke()[0].evaluation;
    final key = [for (bend in sheet.bends()) evaluation.bend(bend.id).angle].join(",")
      + '/${previous.wall}:${previous.center.x}:${previous.center.y}:${previous.faceA}:${previous.rotation}'
      + '->${next.grip.wall}:${next.grip.center.x}:${next.grip.center.y}:${next.grip.faceA}:${next.grip.rotation}';
    if (supportChecks.exists(key)) return supportChecks.get(key);
    if (placement == null) placement = BendingSupportPlacement(cell, sheet);
    final reason = factory.supportRejection(placement, cell, sheet, previous, next);
    supportChecks.set(key, reason);
    return reason;
  }

  function checkedHandoff(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<BendingClampTransfer> {
    final entry = factory.checkedClamp(sheet, next, previous);
    if (entry == null) return null;
    final approach = factory.checkedApproach(sheet, next, previous, entry);
    return approach == null ? null : {entry: entry, approach: approach};
  }
}
