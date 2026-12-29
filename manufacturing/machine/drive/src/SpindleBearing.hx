package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.SpindleBearingData.SpindleBearingRow;
import std.thread.Once;

/** Catalogue angular-contact spindle bearing. Frame: front z0, rear z width.
 * The seal/race envelope and annular inertia distribution are approximations;
 * catalogue mass, boundary dimensions, ratings and preload class are retained.
 * Two GA bearings mounted DB form the outboard's preloaded pair. */
class SpindleBearing extends MachineComponent {
  public final row:SpindleBearingRow;
  static final recipe = Once<ComponentType>();
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.choice("model", SpindleBearingData.catalog().designations(), SpindleBearingData.SKF_MODEL),
    P.quantity("radialRunout", 0.0015, "mm"),
    P.quantity("axialRunout", 0.0015, "mm")
  ]);
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.spindle-bearing", parameters(),
      v -> SpindleBearing(v), false, {materialEditable: false})
      .numbered(v -> "SKF-" + v.token("model").split(" ").join("-").split("/").join("-"))
      .procured(v -> Buy("SKF", v.token("model"), "P4A; universally matchable GA")));
  }
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    v.setToken("ratingsBasis", "Catalog").setToken("source", SpindleBearingData.SKF_SOURCE);
    super("SKF-" + v.token("model"), "SKF universally matchable spindle bearing " + v.token("model"), "bearing steel",
      false, v);
    row = SpindleBearingData.catalog().get(v.token("model"));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v, [{name: "radialRunout", unit: "mm"}, {name: "axialRunout", unit: "mm"}]));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, row.width / 2));
    addConnector("rear", Mount, AssemblyFrames.axial(0, 0, row.width));
    final r2 = (row.outside * row.outside + row.bore * row.bore) / 4;
    final transverse = row.mass * (3 * r2 + row.width * row.width) / 12;
    declareMass(row.mass, Vector(0, 0, row.width / 2),
      InertiaTensor(transverse, 0, 0, transverse, 0, row.mass * r2 / 2));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function carriesJournal():Bool return true;
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    return detail == Envelope ? RingParts.annulus(b, row.outside, row.bore, row.width) : RingParts.bearing(b,
      row.outside, row.bore, row.width);
  }
}
