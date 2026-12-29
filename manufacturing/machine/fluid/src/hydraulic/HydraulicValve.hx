package materia.machine.fluid.hydraulic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.ValveControlSpec;
import materia.machine.fluid.ValveSpec;
import std.thread.Once;

/** Assumed 4/3 hydraulic valve block: agreeing coils close every work port.
 * P is the regulated feed, T the tank return, and A/B the cylinder work outlets.
 */
class HydraulicValve extends MachineComponent implements ValveSpec {
  static final recipe = Once<ComponentType>();
  public function new() {
    super("HYDRAULIC-VALVE-CLOSED-CENTRE", "Assumed closed-centre hydraulic valve block", "steel", true);
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "P", kind: Hydraulic, role: Consumer, iface: Thread("G1/2"), required: true});
    addPort({name: "T", kind: Hydraulic, role: Supply, iface: Thread("G1/2"), required: false});
    for (name in ["A", "B"]) {
      addPort({name: name, kind: Hydraulic, role: Supply, iface: Thread("G1/2"), required: false});
      addBridge("P", name);
    }
    for (name in ["coilA", "coilB"]) {
      addPort({
        name: name,
        kind: Signal,
        role: Consumer,
        iface: Plug("24V-coil", 2),
        required: false
      });
    }
  }
  public function controlSpec():ValveControlSpec return ClosedCentre;
  override public function valveSpec():Null<ValveSpec> return this;
  override public function hasGeometry():Bool return true;
  /** A double-solenoid spool valve on its block. Envelope detail is the block, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? materia.machine.control.power.DeviceHousing.envelope(b, 120, 60,
      60) : materia.machine.fluid.pneumatic.PneumaticBodies.valve(b,
      {
        width: 120,
        depth: 60,
        height: 60,
        spool: 70,
        coils: 2,
        ports: [-22.0, 0.0, 22.0],
        portDiameter: 7
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pressbrake.hydraulic-valve",
      [],
      _ -> HydraulicValve()).numbered(_ -> "HYD-VALVE-ASSUMED-4/3-CLOSED").procured(_ -> Buy(null, null,
      null)).requiring(_ -> [
        materia.machine.component.Procurement.ProcurementCodec.choice("configuration", "4/3 closed centre"),
        materia.machine.component.Procurement.ProcurementCodec.choice("portThread", "G1/2"),
        materia.machine.component.Procurement.ProcurementCodec.requirement("coilVoltage", "V", null, null, 24)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("material", materialSpec());
}
