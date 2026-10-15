package machinekit.control;

import cadkit.modeling.Part;
import materia.project.CabinetKind;
import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;

/** A physical cabinet with individually wired drive and digital I/O terminals. */
class ControllerCabinet extends MachineComponent {
	public final kind:CabinetKind;
	public final axes:Int;
	public final inputs:Int;
	public final outputs:Int;
	public final valves:Int;
	public final analogInputs:Int;
	public final analogOutputs:Int;
	final generalOutputs:Array<String> = [];

	function new(kind:CabinetKind, axes:Int, inputs:Int, outputs:Int, valves:Int, analogInputs:Int, analogOutputs:Int) {
		if (axes < 0 || axes > 16 || inputs < 0 || inputs > 64 || outputs < 0 || outputs > 64 ||
			valves < 0 || valves > 32 || analogInputs < 0 || analogInputs > 16 || analogOutputs < 0 || analogOutputs > 16)
			throw "Controller I/O counts are out of range";
		var name:String = kind;
		// Analog terminals extend the designation only when present, so digital-only cabinets keep their part number.
		var analog = analogInputs + analogOutputs > 0 ? '-A$analogInputs-$analogOutputs' : "";
		super("CONTROLLER-" + name.toUpperCase() + '-$axes-$inputs-$outputs-$valves$analog',
			'$kind controller cabinet', "aluminium 6061");
		this.kind = kind;
		this.axes = axes;
		this.inputs = inputs;
		this.outputs = outputs;
		this.valves = valves;
		this.analogInputs = analogInputs;
		this.analogOutputs = analogOutputs;
		addConnector("mount", Mount, Solids.axial(0, 0, 0));
		for (i in 0...axes) addPort({name: 'axis${i + 1}', kind: Signal, role: Supply,
			iface: Unspecified, required: false});
		for (i in 0...inputs) addPort({name: 'input${i + 1}', kind: Signal, role: Consumer,
			iface: Unspecified, required: false});
		for (i in 0...outputs) {
			var name = 'output${i + 1}';
			generalOutputs.push(name);
			addPort({name: name, kind: Signal, role: Supply, iface: Unspecified, required: false});
		}
		for (i in 0...valves) addPort({name: 'valve${i + 1}', kind: Signal, role: Supply,
			iface: Unspecified, required: false});
		for (i in 0...analogInputs) addPort({name: 'analogInput${i + 1}', kind: Signal, role: Consumer,
			iface: Unspecified, required: false});
		for (i in 0...analogOutputs) addPort({name: 'analogOutput${i + 1}', kind: Signal, role: Supply,
			iface: Unspecified, required: false});
	}

	/** Whether `port` is an analog terminal; every other signal terminal is digital. */
	public function analogTerminal(port:String):Bool {
		for (i in 0...analogInputs) if (port == 'analogInput${i + 1}') return true;
		for (i in 0...analogOutputs) if (port == 'analogOutput${i + 1}') return true;
		return false;
	}

	/** General signal terminals, distinct from drive references and valve coil outputs. */
	public function signalOutputs():Array<String>
		return generalOutputs.concat([for (i in 0...analogOutputs) 'analogOutput${i + 1}']);

	override public function hasGeometry():Bool return true;
	override public function geometry(detail:ComponentDetail = Preview):Part
		return Solids.named(Part.box(180, 180, 280), "controller-module");
}
