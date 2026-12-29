package materia.machine.milling.routing;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.machine.component.AssumedCatalogComponent;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.PartRecordings;
import std.thread.Once;

/** Assumed catalogue-class bleeder spoilboard. Dimensions mm; SI ratings unless stated.
 * Geometry is a nominal layout envelope, not manufacturing or supplier geometry. */
class Spoilboard extends AssumedCatalogComponent {
  static final recipe = Once<ComponentType>();
  static function inputs():Array<ComponentParameter> return [
    P.length("width", 1600),
    P.length("length", 2600),
    P.length("thickness", 25),
    P.quantity("permeability", 0.000001, "mm2")
  ];
  public function new(?v:ComponentValues) {
    super("spoilboard", "bleeder spoilboard", "MDF", inputs(), v);
    positive(["width", "length", "thickness", "permeability"]);
    addConnector("bottom", Mount, F.translation(0, 0, 0));
    addConnector("top", Face, F.translation(0, 0, n("thickness")));
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.routing.spoilboard", inputs(), v -> Spoilboard(v))
      .numbered(_ -> "ROUTER-SPOILBOARD").procured(_ -> Buy(null, null, null)).requiring(v -> {
        final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
        return [
          req("width", "mm", null, null, v.number("width")),
          req("length", "mm", null, null, v.number("length")),
          req("thickness", "mm", null, null, v.number("thickness")),
          req("permeability", "um2", v.number("permeability") * 1000000)
        ];
      }));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** Convert the assumed permeability to SI for the later bleed-flow model. */
  public function permeabilityM2():Float return n("permeability") * 1e-6;
  override public function geometry(detail:ComponentDetail = Preview):Part {
    return PartRecordings.evaluate(b -> b.label(b.block(n("width"), n("length"), n("thickness")), "bleeder-board"));
  }

}
