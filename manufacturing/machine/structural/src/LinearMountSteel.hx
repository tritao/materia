package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.casting.InsertHole;
import materia.casting.InsertMountHoleRequirement;
import materia.casting.InsertMountHoleRequirement.InsertMountHoleRequirements;
import std.thread.Once;

/** A fabricated C45 mounting member, not a cast-in insert. Shared rail/rack/
 * scale receiver and adjustment steel rebuilds from its source drilling.
 * Welded host pads remain separate parts; this member is bolted to them.
 */
class LinearMountSteel extends MachineComponent {
  static final recipe = Once<ComponentType>();
  public final width:Float;
  public final length:Float;
  public final thickness:Float;
  /** Optional integral foot on the -X edge; Z span, then X thickness. */
  public final flangeWidth:Float;
  public final flangeThickness:Float;
  final drilling:Array<InsertHole>;
  final lineage:Array<InsertMountHoleRequirement>;

  static function inputs():Array<ComponentParameter> return [
    P.text("partId", ""),
    P.length("width", 28),
    P.length("length", 500),
    P.choice("stock", ["C45", "weldable-mild-steel"], "C45"),
    P.length("thickness", 20),
    P.length("flangeWidth", 0),
    P.length("flangeThickness", 0),
    P.choice("role", ["receiver", "adjustment-bar", "carrier", "host-pad"], "receiver"),
    P.text("holes", InsertHoles.fromNeutral([])),
    P.text("mountingRequirements", "[]"),
    P.text("compliance", "null")
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.linear-mount-steel",
      inputs(),
      v -> LinearMountSteel(v),
      false, {materialEditable: false}).numbered(numberFor)
      .procured(v -> Make(v.token("stock") == "C45" ? "CNC machining" : "steel fabrication and machining")));
  }

  /**
   * `LM-<stock>-<role>-<width>x<length>x<thickness>` when those sizes print exactly and the number fits; otherwise a capped
   * identity of the exact sizes, so two parts that differ by less than the printed precision never share a number.
   */
  static function numberFor(v:ComponentValues):String {
    if (v.token("partId") != "") return 'LM-${v.token("partId").toUpperCase()}';
    final stock = v.token("stock") == "C45" ? "C45" : "MILD";
    final role = v.token("role").toUpperCase();
    final sizes = [v.number("width"), v.number("length"), v.number("thickness")];
    final readable = 'LM-$stock-$role-' + [for (size in sizes) Dimension.format(size)].join("x");
    var exact = true;
    for (size in sizes) {
      if (Float.parse(Dimension.format(size).trim()).unwrapOr(Float.NaN) != size) exact = false;
    }
    if (exact && readable.byteLength() <= materia.machine.component.PartNumberLint.MAX_LENGTH) return readable;
    return materia.machine.component.PartNumbers.geometry("LM-" + stock, role,
      materia.machine.component.PartNumbers.exactKey(sizes));
  }

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(inputs(), overrides, false);
    width = v.number("width");
    length = v.number("length");
    thickness = v.number("thickness");
    flangeWidth = v.number("flangeWidth");
    flangeThickness = v.number("flangeThickness");
    for (value in [flangeWidth,
      flangeThickness]) {
      if (!Math.isFinite(value) || value < 0) throw "Invalid mount flange stock";
    }
    if ((flangeWidth == 0) != (flangeThickness == 0) || (flangeWidth > 0 && flangeWidth
      <= thickness)) {
      throw "An integral mount foot needs both dimensions and must extend beyond the receiver";
    }
    for (value in [width,
      length, thickness]) {
      if (!Math.isFinite(value) || value <= 0) throw "Invalid linear-mount steel dimensions";
    }
    drilling = InsertHoles.records(v.token("holes"));
    if (v.token("stock") != "C45") {
      for (hole in drilling) {
        if (hole.thread
          != null) {
          throw "Weldable mild-steel pads cannot acquire a C45 tapped-hole policy";
        }
      }
    }
    lineage =
      InsertMountHoleRequirements.snapshot(materia.cad.parametric.DocumentCodec
      .parseJsonValue(v.token("mountingRequirements")));
    InsertMountHoleRequirements.references(lineage, drilling);
    final box = {x: -width / 2, y: -length / 2, z: 0.0, width: width, depth: length, height: thickness};
    for (hole in drilling) {
      var valid = false;
      try {
        materia.casting.InsertStages.validateServiceHole(hole, box);
        valid = true;
      } catch (_:Exception) {
        // Hole may sit on the integral mount foot; re-validated below against foot or box.
      }
      if (!valid && flangeWidth > 0) {
        final foot = {
          x: -width / 2 - flangeThickness,
          y: -length / 2,
          z: 0.0,
          width: flangeThickness,
          depth: length,
          height: flangeWidth
        };
        materia.casting.InsertStages.validateServiceHole(hole, foot);
        valid = true;
      }
      if (!valid) materia.casting.InsertStages.validateServiceHole(hole, box);
    }
    v.setToken("holes", InsertHoles.fromNeutral(drilling));
    v.setToken("mountingRequirements",
      materia.project.CanonicalJson.write(InsertMountHoleRequirements.records(lineage)));
    final material = v.token("stock") == "C45" ? "steel C45" : "mild steel sheet";
    super("LINEAR-MOUNT-STEEL", v.token("stock") + " linear-mount " + v.token("role"), material, false, v);
    addFacet(EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    lockManufacturingMaterial(material);
    addFacet(InsertHoles.facet(drilling, width, length, thickness));
    final compliance = LinearMountCompliance.decode(v.token("compliance"));
    if (compliance != null) addFacet(compliance);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, thickness));
    for (hole in drilling) {
      addConnector("hole-" + hole.id,
        Mount,
        AssemblyFrames.compose(hole.frame,
        AssemblyFrames.fromRotationMatrix(0, 0, 0, [1, 0, 0, 0, 0, 1, 0, -1, 0])));
    }
  }

  public static function receiver(width:Float,
      length:Float,
      thickness:Float,
      derived:MountHoleDerivation.DerivedMountHoles):LinearMountSteel return LinearMountSteel(ComponentValues()
    .setNumber("width",
    width).setNumber("length",
    length).setNumber("thickness",
    thickness).setToken("holes",
    InsertHoles.fromNeutral(derived.holes)).setToken("mountingRequirements",
    materia.project.CanonicalJson.write(InsertMountHoleRequirements.records(derived.requirements))));

  public function mountingRequirements():Array<InsertMountHoleRequirement> return InsertMountHoleRequirements.copy(lineage);

  override public function componentType():Null<ComponentType> return recipeType();
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    // Drilling is structural at every detail; no solid blind hole in Envelope.
    var body:materia.cad.parametric.Feature = b.label(b.boxBetween(-width / 2, width / 2, -length / 2, length / 2, 0,
      thickness), "Steel");
    if (flangeWidth > 0) {
      body = b.label(b.unionAll([
        body,
        b.label(b.boxBetween(-width / 2 - flangeThickness, -width / 2, -length / 2, length / 2,
          0, flangeWidth), "Flange")
      ]), "Steel and flange");
    }
    return InsertHoles.recordDrilled(b, body, drilling, width, length, thickness);
  }

}
