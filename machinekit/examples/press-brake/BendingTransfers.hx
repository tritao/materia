import cadkit.sheetmetal.Sheet;
import cadkit.sheetmetal.SheetDiagnosis;
import machinekit.pressbrake.planning.BendProgramStep;
import machinekit.pressbrake.planning.BendTransitionCheck;
import machinekit.pressbrake.planning.SheetGrip;

typedef BendingClampTransfer = {
	var entry:Array<Float>;
	var approach:Array<Float>;
}

/** Choose real table support, or retain the stock under a checked press clamp while changing grips. */
class BendingTransfers implements BendTransitionCheck {
	final cell:BendingCell;
	final factory:BendingRobotGripFactory;
	var placement:Null<BendingSupportPlacement>;
	final supportChecks:Map<String, Null<String>> = [];

	public function new(cell:BendingCell, factory:BendingRobotGripFactory) {
		this.cell = cell;
		this.factory = factory;
	}

	public function rejection(sheet:Sheet, previous:Null<BendProgramStep>, next:BendProgramStep):Null<SheetDiagnosis> {
		if (!next.regrip) return null;
		if (previous == null) throw "A regrip needs its previous material grip";
		if (placement == null) placement = new BendingSupportPlacement(cell, sheet);
		var grip = next.grip;
		var reason = supportRejection(sheet, previous.grip, next);
		return reason == null || checkedHandoff(sheet, previous.grip, next) != null ? null
			: new SheetDiagnosis("press.regrip-support", reason, ["wall:" + grip.wall]);
	}

	public function clampEntry(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<BendingClampTransfer> {
		if (placement == null) placement = new BendingSupportPlacement(cell, sheet);
		if (supportRejection(sheet, previous, next) == null) return null;
		return checkedHandoff(sheet, previous, next);
	}

	function supportRejection(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<String> {
		var evaluation = next.setup.stroke()[0].evaluation;
		var key = [for (bend in sheet.bends()) evaluation.bend(bend.id).angle].join(",") + "/"
			+ haxe.Json.stringify({held: {wall: previous.wall, x: previous.center.x, y: previous.center.y,
				faceA: previous.faceA, rotation: previous.rotation}, next: {wall: next.grip.wall,
				x: next.grip.center.x, y: next.grip.center.y, faceA: next.grip.faceA, rotation: next.grip.rotation}});
		if (supportChecks.exists(key)) return supportChecks.get(key);
		if (placement == null) placement = new BendingSupportPlacement(cell, sheet);
		var reason = factory.supportRejection(placement, cell, sheet, previous, next);
		supportChecks.set(key, reason);
		return reason;
	}

	function checkedHandoff(sheet:Sheet, previous:SheetGrip, next:BendProgramStep):Null<BendingClampTransfer> {
		var entry = factory.checkedClamp(sheet, next, previous);
		if (entry == null) return null;
		var approach = factory.checkedApproach(sheet, next, previous, entry);
		return approach == null ? null : {entry: entry, approach: approach};
	}
}
