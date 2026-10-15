import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/** Motor face plate with clearance around the screw journal, local +Z along the shaft. */
class PressMotorPlate extends MachineComponent {
	public function new() {
		super("PRESS-MOTOR-PLATE-80x80x10", "Bored press servo face plate", "steel", true);
		addConnector("base", Mount, AssemblyFrames.translation(0, -40, 5));
		addConnector("motor", Mount, Solids.axial(0, 0, 0));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.cut(Solids.named(Part.box(80, 80, 10), "plate"), [
			Solids.named(Part.cylinderSpan(6.5, -1, 11), "journal-clearance")]);
}
