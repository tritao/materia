import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/** Sheet enclosure with two mounting trays; all electronics sit on a tray rather than in free space. */
class PressCabinet extends MachineComponent {
	public function new() {
		super("PRESS-CABINET-350x400x205", "Press electrical cabinet with two trays", "steel", true);
		addConnector("mount", Mount, AssemblyFrames.translation(175, 0, 0));
		addConnector("power", Mount, Solids.axial(0, -100, 110));
		for (index in 1...4) addConnector('driver$index', Mount, Solids.axial(0, -140 + (index - 1) * 120, 10));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.building([], parts -> {
			parts.push(Solids.named(Part.box(350, 400, 10), "floor"));
			parts.push(Solids.named(Part.box(350, 400, 5).translated(new Vector(0, 0, 200)), "roof"));
			for (side in [-1, 1]) {
				parts.push(Solids.named(Part.box(5, 400, 190).translated(new Vector(side * 172.5, 0, 10)), side < 0 ? "left" : "right"));
				parts.push(Solids.named(Part.box(340, 5, 190).translated(new Vector(0, side * 197.5, 10)), side < 0 ? "front" : "rear"));
			}
			parts.push(Solids.named(Part.box(340, 390, 10).translated(new Vector(0, 0, 100)), "upper-tray"));
			return Solids.union(parts);
		});
}
