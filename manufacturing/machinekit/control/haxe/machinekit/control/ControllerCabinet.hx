package machinekit.control;

import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;
import materia.project.CabinetKind;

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

  function new(kind:CabinetKind,
      axes:Int,
      inputs:Int,
      outputs:Int,
      valves:Int,
      analogInputs:Int = 0,
      analogOutputs:Int = 0) {
    if (axes < 0 || axes > 16 || inputs < 0 || inputs > 64 || outputs < 0 || outputs > 64 || valves < 0 || valves > 32
      || analogInputs < 0 || analogInputs > 16 || analogOutputs < 0 || analogOutputs > 16) {
      throw "Controller I/O counts are out of range";
    }
    var name:String = kind;
    // Analog terminals extend the designation only when present, so digital-only cabinets keep their part number.
    var analog = analogInputs + analogOutputs > 0 ? '-A$analogInputs-$analogOutputs' : "";
    super("CONTROLLER-" + name.toUpperCase() + '-$axes-$inputs-$outputs-$valves$analog',
      '$kind controller cabinet',
      "device housing");
    this.kind = kind;
    this.axes = axes;
    this.inputs = inputs;
    this.outputs = outputs;
    this.valves = valves;
    this.analogInputs = analogInputs;
    this.analogOutputs = analogOutputs;
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    for (i in 0...axes) {
      addPort({
        name: 'axis${i + 1}',
        kind: Signal,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
    for (i in 0...inputs) {
      addPort({
        name: 'input${i + 1}',
        kind: Signal,
        role: Consumer,
        iface: Unspecified,
        required: false
      });
    }
    for (i in 0...outputs) {
      var portName = 'output${i + 1}';
      generalOutputs.push(portName);
      addPort({
        name: portName,
        kind: Signal,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
    for (i in 0...valves) {
      addPort({
        name: 'valve${i + 1}',
        kind: Signal,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
    for (i in 0...analogInputs) {
      addPort({
        name: 'analogInput${i + 1}',
        kind: Signal,
        role: Consumer,
        iface: Unspecified,
        required: false
      });
    }
    for (i in 0...analogOutputs) {
      addPort({
        name: 'analogOutput${i + 1}',
        kind: Signal,
        role: Supply,
        iface: Unspecified,
        required: false
      });
    }
    addFacet(new machinekit.component.ControllerCabinetFacet(kind, analogInputs, analogOutputs, generalOutputs));
  }

  /** Whether `port` is an analog terminal; every other signal terminal is digital. */
  public function analogTerminal(port:String):Bool {
    for (i in 0...analogInputs) {
      if (port == 'analogInput${i + 1}') return true;
    }
    for (i in 0...analogOutputs) {
      if (port == 'analogOutput${i + 1}') return true;
    }
    return false;
  }

  /** General signal terminals, distinct from drive references and valve coil outputs. */
  public function signalOutputs():Array<String>
    return generalOutputs.concat([for (i in 0...analogOutputs) 'analogOutput${i + 1}']);

  /** The cabinet module's footprint and height, mm. */
  public static inline final WIDTH:Float = 180;
  public static inline final DEPTH:Float = 180;
  public static inline final HEIGHT:Float = 280;

  override public function hasGeometry():Bool return true;
  /** A housing, not a solid block: mass from the envelope at an assumed effective density. */
  override function effectiveDensity():Null<Float> return machinekit.component.EffectiveDensities.ControlCabinet;

  /** A door with its seam and handle, and louvred sides (`DeviceHousing.enclosure`). */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, WIDTH, DEPTH,
      HEIGHT) : machinekit.power.DeviceHousing.enclosure(b, WIDTH, DEPTH, HEIGHT, {
        door: true,
        louvres: true
      });
  }
}
