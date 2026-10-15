import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import machinekit.motion.BallNut;
import materia.assembly.AssemblyFrames;

/** Counterbored flange bracket: the flange meets the shoulder, the screw clears the remaining plate. */
class PressNutBracket extends MachineComponent {
	final nut:BallNut;
	final width:Float;
	final depth:Float;
	public function new(nut:BallNut, width:Float = 100, depth:Float = 100) {
		super('PRESS-NUT-BRACKET-${width}x$depth', "Counterbored ball-nut bracket", "steel", true);
		this.nut = nut; this.width = width; this.depth = depth;
		addConnector("mount", Mount, AssemblyFrames.translation(0, 0, 0));
		addConnector("nut", Mount, Solids.axial(0, 0, 8));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.cut(Solids.named(Part.box(width, depth, 16), "bracket"), [
			Solids.named(Part.cylinderSpan(nut.flangeDiameter / 2 + 0.05, -1, 8), "flange-pocket"),
			Solids.named(Part.cylinderSpan(nut.screwDiameter / 2 + 0.5, 7, 17), "screw-clearance")]);
}
