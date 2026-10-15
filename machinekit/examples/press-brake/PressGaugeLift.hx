import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import materia.assembly.AssemblyFrames;

/** Lift beam with forward arms and integral hinge pins; its lower face is z=0. */
class PressGaugeLift extends MachineComponent {
	final halfSpacing:Float;
	public function new(halfSpacing:Float) {
		super('PRESS-GAUGE-LIFT-$halfSpacing', "Backgauge lift beam and finger hinges", "steel", true);
		this.halfSpacing = halfSpacing;
		var rotation = {x: 0.0, y: 0.0, z: 0.0, qx: 0.0, qy: 0.0, qz: 1.0, qw: 0.0};
		addConnector("nutBracket", Mount, AssemblyFrames.translation(450, 53, 40));
		for (side in [-1, 1]) {
			var name = side < 0 ? "Left" : "Right";
			addConnector('block$name', Mount, AssemblyFrames.compose(AssemblyFrames.translation(side * 200, 20, 20), rotation));
			addConnector('finger$name', Mount, Solids.axial(side * halfSpacing, -167, 20));
		}
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.building([], parts -> {
			parts.push(Solids.named(Part.box(800, 40, 40), "beam"));
			parts.push(Solids.named(Part.box(50, 33, 10).translated(new Vector(375, 16.5, 30)), "nut-bracket-pad"));
			for (side in [-1, 1]) {
				var name = side < 0 ? "left" : "right";
				parts.push(Solids.named(Part.box(40, 152, 17.5).translated(new Vector(side * halfSpacing, -96, 0)), '$name-arm'));
				parts.push(Solids.named(Part.cylinderAlong(3, new Vector(side * halfSpacing - 15, -167, 20), new Vector(1, 0, 0), 30), '$name-pin'));
			}
			return Solids.union(parts);
		});
}
