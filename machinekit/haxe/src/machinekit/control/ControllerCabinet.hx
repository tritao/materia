package machinekit.control;

import machinekit.component.ComponentDetail;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** A physical cabinet with individually wired drive and digital I/O terminals. */
class ControllerCabinet extends MachineComponent {
  public final kind:String;
  public final axes:Int;
  public final inputs:Int;
  public final outputs:Int;
  public final valves:Int;

  function new(kind:String, axes:Int, inputs:Int, outputs:Int, valves:Int) {
    if (axes < 0 || axes > 16 || inputs < 0 || inputs > 64
      || outputs < 0 || outputs > 64 || valves < 0 || valves > 32) throw "Controller I/O counts are out of range";
    super("CONTROLLER-" + kind.toUpperCase() + '-$axes-$inputs-$outputs-$valves',
      '$kind controller cabinet',
      "device housing");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.kind = kind;
    this.axes = axes;
    this.inputs = inputs;
    this.outputs = outputs;
    this.valves = valves;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    for (i in 0...axes) addPort({name: 'axis${i + 1}',
      kind: Signal, role: Supply, iface: Unspecified, required: false});
    for (i in 0...inputs) addPort({
      name: 'input${i + 1}',
      kind: Signal,
      role: Consumer,
      iface: Unspecified,
      required: false
    });
    for (i in 0...outputs) addPort({
      name: 'output${i + 1}',
      kind: Signal,
      role: Supply,
      iface: Unspecified,
      required: false
    });
    for (i in 0...valves) addPort({
      name: 'valve${i + 1}',
      kind: Signal,
      role: Supply,
      iface: Unspecified,
      required: false
    });
  }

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
