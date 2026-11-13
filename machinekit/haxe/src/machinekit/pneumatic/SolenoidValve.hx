package machinekit.pneumatic;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Part;
import machinekit.fluid.ValveSpec;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.MachineComponent;

/** Reference 5/2 valve. Exhausts are atmospheric; P supplies A or B, never both.
 * A single coil reverses the spring-return state. Double coils select and latch A/B.
 * Installed 6 mm fittings and the valve envelope are assumed.
 */
class SolenoidValve extends MachineComponent implements ValveSpec {
  public final doubleSolenoid:Bool;
  public final normallyToA:Bool;
  /** Assumed installed body envelope, in mm. Geometry and mounting clearances use these same dimensions. */
  public final bodyWidth:Float;
  public final bodyDepth:Float = 25;
  public final bodyHeight:Float = 30;
  /** Outside diameter (mm) of the tube its push-in ports take. */
  static inline final TUBE_DIAMETER = 6;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public function new(doubleSolenoid:Bool = false, normallyToA:Bool = false) {
    super(
      doubleSolenoid ? "VALVE-5/2-DOUBLE" : "VALVE-5/2-SINGLE",
      "Reference pneumatic directional valve",
      "aluminium 6061",
      true
    );
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.doubleSolenoid = doubleSolenoid;
    this.normallyToA = normallyToA;
    bodyWidth = doubleSolenoid ? 100 : 80;
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("portP", Face, AssemblyFrames.axial(0, 0, 30));
    addConnector("portA", Face, AssemblyFrames.axial(-25, 0, 30));
    addConnector("portB", Face, AssemblyFrames.axial(25, 0, 30));
    addPort({name: "P", kind: Pneumatic, role: Consumer, iface: PushIn(TUBE_DIAMETER), required: true, connector: "portP"});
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
    if (doubleSolenoid) addPort({
      name: "coilB",
      kind: Signal,
      role: Consumer,
      iface: Plug("24V-coil", 2),
      required: false
    });
  }
  /** Pure spool transition. Retain the previous state when double coils agree. */
  public function routesToA(coilA:Bool, coilB:Bool, previousToA:Bool):Bool return doubleSolenoid
    ? (coilA == coilB ? previousToA : coilA) : (coilA ? !normallyToA : normallyToA);
  public function controlSpec():machinekit.fluid.ValveControlSpec return PressureEffort(doubleSolenoid, normallyToA);
  override public function valveSpec():Null<ValveSpec> return this;
  override public function hasGeometry():Bool return true;
  /** Spool body, solenoid coils and its P, A and B ports at their connectors (`PneumaticBodies.valve`). The envelope box is also the mass model. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, bodyWidth, bodyDepth, bodyHeight) : machinekit.pneumatic.PneumaticBodies.valve(b, bodyWidth, bodyDepth, bodyHeight, 60, bodyWidth > 80 ? 2 : 1, [-25.0, 0.0, 25.0], TUBE_DIAMETER);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType(
      "machinekit.pneumatic.solenoid-valve",
      [
        ComponentRecipeSupport.choice("solenoids", ["single", "double"], "single"),
        ComponentRecipeSupport.choice("normalOutlet", ["A", "B"], "B")
      ],
      v -> new SolenoidValve(v.token("solenoids") == "double", v.token("normalOutlet") == "A")
    ).numbered(v -> 'VALVE-ASSUMED-5/2-${v.token("solenoids").toUpperCase()}-N${v.token("normalOutlet")}')
      .procured(_ -> Buy(null, null, null)).requiring(v -> [
        machinekit.component.Procurement.ProcurementCodec.choice("configuration", "5/2"),
        machinekit.component.Procurement.ProcurementCodec.choice("solenoids", v.token("solenoids")),
        machinekit.component.Procurement.ProcurementCodec.choice("normalOutlet", v.token("normalOutlet")),
        machinekit.component.Procurement.ProcurementCodec.requirement("tubeOutsideDiameter", "mm", null, null, TUBE_DIAMETER)
      ]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setToken(
    "solenoids",
    doubleSolenoid ? "double" : "single"
  ).setToken(
    "normalOutlet",
    normallyToA ? "A" : "B"
  ).setToken(
    "material",
    materialSpec()
  );
}
