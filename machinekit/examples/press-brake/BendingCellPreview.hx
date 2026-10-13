import machinekit.robotics.CobotClass;
import materia.project.SceneArtifact;

/** The one-bend cell uses checked mounted-tool reach, all installed supports and physical stock. */
class BendingCellPreview {
	public static function preview():haxe.io.Bytes {
		var phases = PressBrake.referencePhaseSpeeds().withWorkingSpeed(BendingCellMotion.WORKING_SPEED_MM_PER_SECOND);
		var part = new BendingPartPlan(1, phases), cell = new BendingCell(part, Reach1300, 450, 550);
		var tool = cell.arm.tool;
		if (tool == null) throw "Bending cell needs its mounted vacuum tool";
		var robot = new BendingRobotGeometry(cell.arm);
		// Press members are evaluated through each moving stroke sample; cell fixtures stay fixed.
		var separatelyChecked = [for (member in part.press.components()) "press/" + member.id];
		var extra = BendingHandlingReach.fixtures(cell, cell.baseFromPress.compose(cell.cellFromPress.inverse()), separatelyChecked);
		var factory = new BendingRobotGripFactory(tool, robot.arm, cell.arm.ready(),
			cell.baseFromPress, BendingVacuumTool.gripFromTcp(), extra);
		var program = switch part.plan(factory, 100000, cell.sourceFaceAUp) {
			case Planned(value): value;
			case NoSequence(failures): throw "Bending cell has no checked program: " +
				[for (failure in failures) failure.diagnosis.toString()].join("; ");
			case SearchLimit(_, reason): throw "Bending cell reach search is incomplete: " + reason.toString();
		};
		cell.addStock(program.steps()[0].grip);
		var scene = cell.scene(program);
		if (scene.robotTools == null || scene.robotTools.length != 1) throw "Bending cell lost its grouped handling tool";
		scene.mission = BendingMission.generate(cell, part, program, robot, factory, scene.robotTools[0].channel);
		return SceneArtifact.encode(scene);
	}
	public static function main():Void {
		var scene = SceneArtifact.decode(preview());
		Sys.println('Bending cell generated with ${scene.parts.length} parts');
	}
}
