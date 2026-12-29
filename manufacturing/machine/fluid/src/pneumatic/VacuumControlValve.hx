package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortInterface;
import materia.machine.component.PortKind;
import materia.machine.component.PortRole;
import std.thread.Once;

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

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.pneumatic.vacuum-control-valve",
      [ComponentRecipeSupport.length("tubeOdMm", 4)],
      v -> VacuumControlValve(v.number("tubeOdMm")),
      true));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(VacuumControlValve)
    ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues return materia.machine
    .component.ComponentValues()
    .setNumber("tubeOdMm", switch port("vacuumIn").iface {
      case PushIn(d):
        d;
      case _:
        0;
    }).setToken("material", materialSpec());

  override public function hasGeometry():Bool return true;

  /** A valve body with its solenoid coil (`PneumaticBodies.valve`). The envelope box is also the mass model. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, 18, 16,
      26) : materia.machine.fluid.pneumatic.PneumaticBodies.valve(b,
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
