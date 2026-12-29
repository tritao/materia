package materia.machine.fluid;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.component.PortKind;
import std.thread.Once;

/** Cylinder rod mounted at its tip, extending along local -Z. */
class FluidCylinderRod extends MachineComponent {
  /** The cylinder purchase this rod comes in (its part number), or "" for a rod bought on its own. */
  public final purchasedWith:String;
  static final recipe = Once<ComponentType>();

  public function new(public final kind:PortKind, public final diameter:Float, public final length:Float,
      purchasedWith:String = "") {
    FluidManifold.requireKind(kind);
    if (!(diameter > 0 && length > 0) || !Math.isFinite(diameter + length))
      throw "Cylinder rod needs positive finite dimensions";
    super('CYLINDER-ROD-$kind-${Dimension.format(diameter)}x${Dimension.format(length)}',
      'Reference $kind cylinder rod',
      "steel",
      true);
    this.purchasedWith = purchasedWith;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    if (purchasedWith != "") includedInPurchase(purchasedWith);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function hasGeometry():Bool return true;

  /** Chamfered rod with its threaded tip (`FluidBodies.rod`). Envelope detail is the bar, which also sets the mass. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? b.label(b.cylinderZ(diameter / 2, -length, 0),
      "Envelope") : FluidBodies.rod(b, diameter, length);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.fluid.cylinder-rod",
      [
        ComponentRecipeSupport.choice("kind", ["Pneumatic", "Hydraulic"], "Pneumatic"),
        ComponentRecipeSupport.length("diameter", 10),
        ComponentRecipeSupport.length("length", 115),
        ComponentRecipeSupport.text("purchasedWith", "")
      ],
      v -> FluidCylinderRod(FluidManifold.parseKind(v.token("kind")),
      v.number("diameter"),
      v.number("length"),
      v.token("purchasedWith")))
      .numbered(v -> '${v.token("kind").toUpperCase()}-ROD-${Dimension.format(v.number("diameter"))}x${Dimension.format(v.number("length"))}')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["diameter", "length"]));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setToken("kind",
    '$kind').setNumber("diameter",
    diameter).setNumber("length",
    length).setToken("purchasedWith", purchasedWith).setToken("material",
    materialSpec());
}
