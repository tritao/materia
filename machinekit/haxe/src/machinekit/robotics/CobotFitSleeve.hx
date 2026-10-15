package machinekit.robotics;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;

/** Assumed fitted annular seat. Its two cylindrical surfaces carry the adjoining parts. */
class CobotFitSleeve extends MachineComponent {
	public final innerRadius:Float;
	public final outerRadius:Float;
	public final low:Float;
	public final high:Float;
	public function new(name:String, innerRadius:Float, outerRadius:Float, low:Float, high:Float, material:String = "aluminium 6061") {
		if (!(innerRadius > 0 && outerRadius > innerRadius && high > low) || !Math.isFinite(innerRadius + outerRadius + low + high))
			throw "Cobot fit sleeve needs finite positive wall and length";
		super('COBOT-SEAT-$name-$innerRadius-$outerRadius-$low-$high', 'Assumed cobot $name seat', material, true);
		this.innerRadius = innerRadius; this.outerRadius = outerRadius; this.low = low; this.high = high;
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
		addConnector("axis", Axis, Solids.axial(0, 0, 0));
	}
	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.cut(Solids.named(Part.cylinderSpan(outerRadius, low, high), "seat"),
			[Solids.named(Part.cylinderSpan(innerRadius, low - 0.1, high + 0.1), "bore")]);
}
