package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;

import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Plain sleeve bushing, sized by bore (shaft) diameter; outer diameter and length are derived
 * proportionally unless given explicitly.
 * CAD frame: axis along +Z, front face at z=0, back face at z=length, matching
 * `DeepGrooveBearing`. Connectors: `front`, `back` (faces) and `axis` (mid-length), all with +Y
 * along +Z.
 */
class Bushing extends MachineComponent {
  public final outerDiameter:Float;
  public final length:Float;

  public function new(public final boreDiameter:Float, ?outerDiameter:Float, ?length:Float) {
    if (!(boreDiameter > 0)) throw "Bushing needs a positive bore diameter";
    final wall = Math.max(1.5, boreDiameter * 0.15);
    final od = outerDiameter ?? boreDiameter + 2 * wall;
    final len = length ?? boreDiameter * 1.5;
    if (!(od > boreDiameter)) throw "Bushing outer diameter must be larger than the bore";
    if (!(len > 0)) throw "Bushing needs a positive length";
    final size = '${Dimension.format(boreDiameter)}x${Dimension.format(od)}x${Dimension.format(len)}';
    super('BUSHING-$size', 'Plain bushing $size', "bronze");
    this.outerDiameter = od;
    this.length = len;
    addFacet(EngineeringMetadata(ComponentValues().setToken("errorsBasis", "Assumed").setToken("source",
      "").setToken("ratingsBasis", "Stated")));
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, this.length / 2));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, this.length));
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature>
    return b.label(b.cutAll(b.label(b.cylinderZ(outerDiameter / 2, 0, length), "Body"),
      [b.cylinderZ(boreDiameter / 2, -0.1, length + 0.1)], ["Bore"]),
      "Bushing");

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.bushing",
      [
        ComponentRecipeSupport.length("boreDiameter", 8),
        ComponentRecipeSupport.length("outerDiameter", 12),
        ComponentRecipeSupport.length("length", 10)
      ],
      v -> Bushing(v.number("boreDiameter"), v.number("outerDiameter"), v.number("length")))
      .numbered(v -> 'BUSHING-${Dimension.format(v.number("boreDiameter"))}x${Dimension.format(v.number("outerDiameter"))}x${Dimension.format(v.number("length"))}')
      .procured(_ -> Make("turning")));
  }

  override public function componentType():Null<ComponentType> return isExactly(Bushing) ? recipeType() : null;

  override public function values():ComponentValues {
    return ComponentValues().set("boreDiameter", Number(this.boreDiameter)).set("outerDiameter",
      Number(this.outerDiameter)).set("length",
      Number(this.length)).setToken("material",
      materialSpec());
  }

}
