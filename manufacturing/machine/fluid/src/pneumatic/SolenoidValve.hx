package materia.machine.fluid.pneumatic;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.fluid.ValveSpec;
import std.thread.Once;

/** Reference 5/2 valve. Exhausts are atmospheric; P supplies A or B, never both.
 * A single coil reverses the spring-return state. Double coils select and latch A/B.
 * Installed 6 mm fittings and the valve envelope are assumed.
 */
class SolenoidValve extends MachineComponent implements ValveSpec {
  /** Assumed installed body envelope, in mm. Geometry and mounting clearances use these same dimensions. */
  public final bodyWidth:Float;
  public final bodyDepth:Float;
  /** Physical dual pilot-check block; ideal leakage and 3:1 pilot area ratio are assumed. */
  public final pilotChecks:Bool;
  public final bodyHeight:Float = 30;
  /** Outside diameter (mm) of the tube its push-in ports take. */
  static inline final TUBE_DIAMETER = 6;
  static final recipe = Once<ComponentType>();
  public function new(public final doubleSolenoid:Bool = false, public final normallyToA:Bool = false,
      pilotChecks:Bool = false) {
    super((doubleSolenoid ? "VALVE-5/2-DOUBLE" : "VALVE-5/2-SINGLE") + (pilotChecks ? "-PILOT-CHECKS" : ""),
      pilotChecks ? "Reference pneumatic valve with load-holding checks" : "Reference pneumatic directional valve",
      "aluminium 6061",
      true);
    this.pilotChecks = pilotChecks;
    // The check block adds an assumed 20 mm to the installed valve depth.
    bodyDepth = pilotChecks ? 45 : 25;
    bodyWidth = doubleSolenoid ? 100 : 80;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("portP", Face, AssemblyFrames.axial(0, 0, 30));
    addConnector("portA", Face, AssemblyFrames.axial(-25, 0, 30));
    addConnector("portB", Face, AssemblyFrames.axial(25, 0, 30));
    addPort({
      name: "P",
      kind: Pneumatic,
      role: Consumer,
      iface: PushIn(TUBE_DIAMETER),
      required: true,
      connector: "portP"
    });
    for (name in ["A", "B"]) {
      addPort({
        name: name,
        kind: Pneumatic,
        role: Supply,
        iface: PushIn(TUBE_DIAMETER),
        required: false,
        connector: name == "A" ? "portA" : "portB"
      });
      addBridge("P", name);
    }
    addPort({name: "coilA", kind: Signal, role: Consumer, iface: Plug("24V-coil", 2), required: false});
    if (doubleSolenoid) {
      addPort({
        name: "coilB",
        kind: Signal,
        role: Consumer,
        iface: Plug("24V-coil", 2),
        required: false
      });
    }
  }
  /** Pure spool transition. Retain the previous state when double coils agree. */
  public function routesToA(coilA:Bool, coilB:Bool, previousToA:Bool):Bool return if (doubleSolenoid)
    (if (coilA == coilB) previousToA else coilA) else if (coilA) !normallyToA else normallyToA;
  public function controlSpec():materia.machine.fluid.ValveControlSpec return pilotChecks ? PressureHeld(doubleSolenoid,
    normallyToA) : PressureEffort(doubleSolenoid, normallyToA);
  override public function valveSpec():Null<ValveSpec> return this;
  override public function hasGeometry():Bool return true;
  /** Spool body, solenoid coils and its P, A and B ports at their connectors (`PneumaticBodies.valve`). The envelope box is also the mass model. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope
      ? materia.machine.control.power.DeviceHousing.envelope(b, bodyWidth, bodyDepth, bodyHeight)
      : materia.machine.fluid.pneumatic.PneumaticBodies.valve(b,
      {
        width: bodyWidth,
        depth: bodyDepth,
        height: bodyHeight,
        spool: 60,
        coils: bodyWidth > 80 ? 2 : 1,
        ports: [-25.0, 0.0, 25.0],
        portDiameter: TUBE_DIAMETER
      });
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.pneumatic.solenoid-valve",
      [
        ComponentRecipeSupport.choice("solenoids", ["single", "double"], "single"),
        ComponentRecipeSupport.choice("normalOutlet", ["A", "B"], "B"),
        ComponentRecipeSupport.choice("loadChecks", ["none", "pilot-operated"], "none")
      ],
      v -> SolenoidValve(v.token("solenoids") == "double", v.token("normalOutlet") == "A",
      v.token("loadChecks") == "pilot-operated"))
      .numbered(v -> 'VALVE-ASSUMED-5/2-${v.token("solenoids").toUpperCase()}-N${v.token("normalOutlet")}'
      + (v.token("loadChecks") == "pilot-operated" ? "-CHECK" : ""))
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        materia.machine.component.Procurement.ProcurementCodec.choice("configuration", "5/2"),
        materia.machine.component.Procurement.ProcurementCodec.choice("solenoids", v.token("solenoids")),
        materia.machine.component.Procurement.ProcurementCodec.choice("normalOutlet", v.token("normalOutlet")),
        materia.machine.component.Procurement.ProcurementCodec.choice("loadChecks", v.token("loadChecks")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null,
          TUBE_DIAMETER)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("solenoids",
    doubleSolenoid ? "double" : "single").setToken("normalOutlet",
    normallyToA ? "A" : "B").setToken("loadChecks",
    pilotChecks ? "pilot-operated" : "none").setToken("material",
    materialSpec());
}
