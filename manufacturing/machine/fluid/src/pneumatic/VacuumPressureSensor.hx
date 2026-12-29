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

/** Generic inline vacuum sensor with a pressure feedback signal. */
class VacuumPressureSensor extends MachineComponent {

  public function new(tubeOdMm:Float = 4) {
    if (!Math.isFinite(tubeOdMm) || tubeOdMm <= 0) throw "Vacuum pressure sensor needs a positive tube diameter";
    super('VACUUM-PRESSURE-SENSOR-${tubeOdMm}', "Generic inline vacuum pressure sensor", "plastic", true);
    if (isExactly(VacuumPressureSensor))
      addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "vacuumIn", kind: Vacuum, role: Consumer, iface: PushIn(tubeOdMm), required: true});
    addPort({name: "vacuumOut", kind: Vacuum, role: Supply, iface: PushIn(tubeOdMm), required: false});
    addBridge("vacuumIn", "vacuumOut");
    addPort({name: "pressureSignal", kind: Signal, role: Supply, iface: Plug("analog-vacuum-kpa", 3), required: false});
    addFacet(VacuumPressureSensorFacet("vacuumIn", "pressureSignal"));
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.pneumatic.vacuum-pressure-sensor",
      [ComponentRecipeSupport.length("tubeOdMm", 4)],
      v -> VacuumPressureSensor(v.number("tubeOdMm")),
      true).procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null,
          v.number("tubeOdMm")),
        materia.machine.component.Procurement.ProcurementCodec.choice("output", "analog-vacuum-kpa")
      ]));
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(VacuumPressureSensor)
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

  /** Body with its display window, on its port boss (`PneumaticBodies.sensor`). The envelope box is also the mass model. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, 20, 15,
      25) : materia.machine.fluid.pneumatic.PneumaticBodies.sensor(b, 20, 15, 25);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
}
