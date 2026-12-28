package machinekit.pneumatic;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.MachineComponent;
import machinekit.component.PortInterface;
import machinekit.component.PortKind;
import machinekit.component.PortRole;
import materia.assembly.AssemblyFrames;

/** Generic normally closed valve in a vacuum line, commanded by a signal. */
class VacuumControlValve extends MachineComponent {

  public function new(tubeOdMm:Float = 4) {
    if (!Math.isFinite(tubeOdMm) || tubeOdMm <= 0) throw "Vacuum control valve needs a positive tube diameter";
    super('VACUUM-CONTROL-VALVE-${tubeOdMm}', "Generic normally closed vacuum control valve", "plastic", true);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "vacuumIn", kind: Vacuum, role: Consumer, iface: PushIn(tubeOdMm), required: true});
    addPort({name: "vacuumOut", kind: Vacuum, role: Supply, iface: PushIn(tubeOdMm), required: false});
    addBridge("vacuumIn", "vacuumOut");
    addPort({name: "control", kind: Signal, role: Consumer, iface: Plug("digital-valve", 2), required: true});
    addFacet(VacuumValveFacet("control"));
  }

  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipeTypeCache = machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.pneumatic.vacuum-control-valve",
      [ComponentRecipeSupport.length("tubeOdMm", 4)],
      v -> VacuumControlValve(v.number("tubeOdMm")),
      true));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(VacuumControlValve)
    ? recipeType() : null;

  override public function values():machinekit.component.ComponentValues return machinekit.component.ComponentValues()
    .setNumber("tubeOdMm", switch port("vacuumIn").iface {
      case PushIn(d):
        d;
      case _:
        0;
    }).setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  /** A valve body with its solenoid coil (`PneumaticBodies.valve`). The envelope box is also the mass model. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, 18, 16,
      26) : machinekit.pneumatic.PneumaticBodies.valve(b,
      {
        width: 18,
        depth: 16,
        height: 26,
        spool: 11,
        coils: 1,
        ports: [],
        portDiameter: 0
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
