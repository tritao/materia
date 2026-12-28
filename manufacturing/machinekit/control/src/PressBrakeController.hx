package machinekit.control;

import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import materia.project.CabinetKind;

/** Press cabinet with axis references, measured inputs and simulation valve outputs. */
class PressBrakeController extends ControllerCabinet {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();

  public function new(axes:Int = 3,
      inputs:Int = 16,
      outputs:Int = 16,
      valves:Int = 4,
      analogInputs:Int = 0,
      analogOutputs:Int = 0) super(CabinetKind.PressBrake, axes, inputs, outputs, valves, analogInputs, analogOutputs);

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.control.press-brake-controller", [
      ComponentRecipeSupport.count("axes", 3),
      ComponentRecipeSupport.count("inputs", 16),
      ComponentRecipeSupport.count("outputs", 16),
      ComponentRecipeSupport.count("valves", 4),
      ComponentRecipeSupport.count("analogInputs", 0),
      ComponentRecipeSupport.count("analogOutputs", 0)
    ], v -> PressBrakeController(v.integer("axes"),
      v.integer("inputs"),
      v.integer("outputs"),
      v.integer("valves"),
      v.integer("analogInputs"),
      v.integer("analogOutputs")))
      .numbered(v -> {
        final analog = v.integer("analogInputs") + v.integer("analogOutputs") > 0
          ? '-A${v.integer("analogInputs")}-${v.integer("analogOutputs")}' : "";
        return 'PRESS-CTRL-ASSUMED-${v.integer("axes")}A-${v.integer("inputs")}I-${v.integer("outputs")}O-${v.integer("valves")}V$analog';
      })
        .procured(_ -> Buy(null, null, null)).requiringInputs([], ["axes", "inputs", "outputs", "valves"]));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setInteger("axes",
    axes).setInteger("inputs",
    inputs).setInteger("outputs",
    outputs).setInteger("valves",
    valves).setInteger("analogInputs",
    analogInputs).setInteger("analogOutputs",
    analogOutputs).setToken("material",
    materialSpec());
}
