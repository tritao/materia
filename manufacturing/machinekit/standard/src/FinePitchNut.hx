package machinekit.standard;

import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.threads.ThreadSpec;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.EngineeringMetadata;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyFrames;

/** Explicit fine-pitch hex retaining nut. Dimensions are design inputs, not ISO4032 conformance.
 * The SFU20 example uses BK15's SW22 wrench size and an assumed 6 mm height.
 * Anti-loosening treatment and preload are installation specifications, not inferred geometry.
 */
class FinePitchNut extends MachineComponent {
  override public function fastensByForm():Bool return true;
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final recipe = machinekit.cache.Once<ComponentType>();
  public function new(public final diameter:Float = 15, public final pitch:Float = 1,
      public final acrossFlats:Float = 22, public final height:Float = 6) {
    if (!Math.isFinite(diameter + pitch + acrossFlats + height) || diameter <= 0
      || pitch <= 0 || acrossFlats <= diameter || height <= 0) {
      throw "Invalid fine-pitch nut dimensions";
    }
    super('FINE-NUT-M${Dimension.format(diameter)}x${Dimension.format(pitch)}-AF${Dimension.format(acrossFlats)}-H${Dimension.format(height)}',
      "Fine-pitch retaining nut (explicit dimensions)",
      "steel 8");
    addFacet(EngineeringMetadata.assumed(""));
    addConnector("front", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("back", Face, AssemblyFrames.axial(0, 0, height));
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final thread = ThreadSpec('M${Dimension.format(diameter)}x${Dimension.format(pitch)}',
      diameter,
      pitch,
      {internal: true});
    return HexNut.custom({size: thread.designation, diameter: diameter, acrossFlats: acrossFlats, height: height},
      thread).record(b, detail);
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.standard.fine-pitch-nut",
      [P.length("diameter", 15), P.length("pitch", 1), P.length("acrossFlats", 22), P.length("height", 6)],
      v -> FinePitchNut(v.number("diameter"), v.number("pitch"), v.number("acrossFlats"), v.number("height")),
      true).procured(_ -> Buy(null, null, null)).requiring(v -> {
        final terms = [for (name in ["diameter", "pitch", "acrossFlats", "height"])
          machinekit.component.Procurement.ProcurementCodec.requirement(name, "mm", null, null, v.number(name))];
        terms.push(machinekit.component.Procurement.ProcurementCodec.choice("propertyClass", "8"));
        return terms;
      }));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setNumber("diameter",
    diameter).setNumber("pitch",
    pitch).setNumber("acrossFlats",
    acrossFlats).setNumber("height",
    height).setToken("material",
    materialSpec());
}
