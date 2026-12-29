package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.PrecisionMountFacet;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Rotary table housing. Reference row is Assumed; dimensions are simplified envelopes. */
class TableHousing extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 180, "mm"),
    P.quantity("bore", 80, "mm"),
    P.quantity("height", 80, "mm"),
    P.quantity("bearingSeat", 120, "mm"),
    P.quantity("bearingWidth", 16, "mm")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.table-housing",
      parameters(),
      v -> TableHousing(v)).numbered(_ -> "HOBBER-TABLE-HOUSING").procured(_ -> Make("casting and machining")));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Rotary table housing",
    "TABLE-HOUSING-180",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("TABLE-HOUSING-180", "Rotary table housing (reference envelope)", "cast iron", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, []));
    addFacet(PrecisionMountFacet());

  }
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final tools:Array<materia.cad.parametric.Feature> = [
      b.cylinderZ(75, -0.1, 45),
      b.cylinderZ(parameterNumber("bearingSeat") / 2, 45, 45 + parameterNumber("bearingWidth"))
    ];
    final labels = ["Recess", "Bearing seat"];
    if (parameterNumber("bearingSeat") > 120) {
      tools.push(b.cylinderZ(parameterNumber("bearingSeat") / 2, 45 + parameterNumber("bearingWidth"),
        parameterNumber("height") + 0.1));
      labels.push("Upper seat");
    }
    return b.label(b.cutAll(ComponentEnvelopes.recordAnnular(b, values()), tools, labels), "Seats");
  }
  override public function componentType():Null<ComponentType> return recipeType();

}
