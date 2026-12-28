package machinekit.control;

import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** A field switch, presence head, air pressure switch or safety area scanner with one digital output terminal. */
class DigitalSensor extends MachineComponent {
  public static inline final BODY_WIDTH:Float = 12;
  public static inline final BODY_DEPTH:Float = 8;
  public static inline final BODY_HEIGHT:Float = 20;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(public final kind:String = "reed") {
    if (kind != "reed" && kind != "presence" && kind != "scanner"
      && kind != "pressure") {
      throw 'Unknown digital sensor kind "$kind"';
    }
    super('DIGITAL-SENSOR-${kind.toUpperCase()}', '$kind digital sensor', "plastic", true);
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    addFacet(machinekit.component.DigitalSensorFacet(kind));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addPort({name: "signal", kind: Signal, role: Supply, iface: Unspecified, required: true});
  }

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.digital-sensor",
      [ComponentRecipeSupport.choice("kind", ["reed", "presence", "scanner", "pressure"], "reed")],
      v -> DigitalSensor(v.token("kind"))).numbered(v -> 'SENSOR-ASSUMED-${v.token("kind").toUpperCase()}')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["kind"]));
  }

  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("kind",
    kind).setToken("material",
    materialSpec());
  override public function hasGeometry():Bool return true;
  /** A chamfered head on its mounting plate, its connector terminals at one end (`DeviceHousing.panelModule`). */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    return detail == Envelope ? machinekit.power.DeviceHousing.envelope(b, BODY_WIDTH, BODY_DEPTH,
      BODY_HEIGHT) : machinekit.power.DeviceHousing.panelModule(b, BODY_WIDTH, BODY_DEPTH, BODY_HEIGHT, {terminals: 3});
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);

}
