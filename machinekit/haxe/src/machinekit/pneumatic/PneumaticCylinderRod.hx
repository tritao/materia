package machinekit.pneumatic;

import materia.assembly.AssemblyFrames;
import cadkit.modeling.Part;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.MachineComponent;

/** Assumed cylinder rod envelope. Mount at the tip, with the rod extending along -Z. */
class PneumaticCylinderRod extends MachineComponent {
  public final diameter:Float;
  public final length:Float;
  /** The cylinder purchase this rod comes in (its part number), or "" for a rod bought on its own. */
  public final purchasedWith:String;
  static final recipe = new machinekit.cache.Once<ComponentType>();
  public function new(diameter:Float, length:Float, purchasedWith:String = "") {
    if (!(diameter > 0) || !(length > 0) || !Math.isFinite(diameter + length)) throw "Invalid cylinder rod dimensions";
    super('CYLINDER-ROD-${diameter}x$length', "Reference pneumatic cylinder rod", "steel");
    addFacet(machinekit.component.EngineeringMetadata.assumed(""));
    this.diameter = diameter;
    this.length = length;
    this.purchasedWith = purchasedWith;
    if (purchasedWith != "") includedInPurchase(purchasedWith);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
  }
  override public function hasGeometry():Bool return true;
  /** Chamfered rod with its threaded tip (`PneumaticBodies.rod`). The envelope box is also the mass model. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    machinekit.component.PartRecordings.recipeInputs(this, b);
    return detail == Envelope ? b.label(b.cylinderZ(diameter / 2, -length, 0), "Envelope") : machinekit.pneumatic.PneumaticBodies.rod(b, diameter, length);
  }

  override public function massGeometry():Null<Part> return geometry(Envelope);
  public static function recipeType():ComponentType {
    return recipe.get(() -> new ComponentType(
      "machinekit.pneumatic.cylinder-rod",
      [ComponentRecipeSupport.length("diameter", 10), ComponentRecipeSupport.length("length", 115),
        ComponentRecipeSupport.text("purchasedWith", "")],
      v -> new PneumaticCylinderRod(v.number("diameter"), v.number("length"), v.token("purchasedWith"))
    ).numbered(v -> 'PNEUMATIC-ROD-${machinekit.component.Dimension.format(v.number("diameter"))}x${machinekit.component.Dimension.format(v.number("length"))}')
      .procured(_ -> Buy(null, null, null)).requiringInputs(["diameter", "length"]));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return new ComponentValues().setNumber("diameter",
    diameter).setNumber(
      "length",
      length
    ).setToken("purchasedWith", purchasedWith).setToken(
      "material",
      materialSpec()
    );
}
