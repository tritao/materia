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
import materia.machine.component.ManufacturingRoute;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Made BT30 hob arbor. MAS BT30 shank dimensions are catalogued; hob seat,
 * face key, lock-nut thread and outboard journal are project design inputs. */
class HobArbor extends MachineComponent {

  public static inline final HEIGHT = 180.0;
  public static inline final SUPPORT_LENGTH = 29.0;

  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 16, "mm"),
    P.quantity("bore", 0, "mm"),
    P.quantity("height", HobArbor.HEIGHT, "mm"),
    P.quantity("hobSeatLength", 40, "mm"),
    P.quantity("hobCentreOffset", 60, "mm"),
    P.quantity("supportDiameter", 15, "mm"),
    P.quantity("supportLength", HobArbor.SUPPORT_LENGTH, "mm"),
    P.quantity("radialRunout", 0.002, "mm"),
    P.quantity("axialRunout", 0.002, "mm")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.hob-arbor", parameters(), v -> HobArbor(v))
      .numbered(_ -> "HOB-ARBOR-BT30").procured(_ -> Make("turning and grinding")).requiringInputs([
        "outside",
        "bore",
        "height",
        "hobSeatLength",
        "supportDiameter"
      ]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("BT30 hob arbor",
    "HOB-ARBOR-BT30",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("HOB-ARBOR-BT30", "BT30 hob arbor (reference envelope)", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(ManufacturingRoute.turned(2, "tight", [
      {name: "BT30 taper, AT3; gauge diameter 31.75, 7/24 (grind)", tolerance: 0.002, roughnessRa: 0.2},
      {
        name: "hob seat and D15 journal; D20 shoulder, fillet <=0.2; M15x1 at rear (grind)",
        tolerance: 0.002,
        roughnessRa: 0.2
      },
      {name: "hob shoulder perpendicular to taper; M16x1 nut thread beyond seat", tolerance: 0.002, roughnessRa: 0.4},
      {name: "integral face key 5 wide x 3 radial x 2 axial (mill at second setup)", tolerance: 0.02, roughnessRa: 1.6}
    ]));
    addFacet(PrecisionErrors.fromValues(v, [{name: "radialRunout", unit: "mm"}, {name: "axialRunout", unit: "mm"}]));
    if (parameterNumber("supportLength") > 0 && (parameterNumber("bore") >= parameterNumber("supportDiameter")
      || parameterNumber("supportDiameter") > parameterNumber("outside"))) {
      throw "invalid support nose section";
    }
    if (parameterNumber("supportDiameter") <= 0 || parameterNumber("supportLength")
      > parameterNumber("height") - parameterNumber("hobSeatLength")) {
      throw "invalid arbor nose seat";
    }
    if (parameterNumber("hobSeatLength") <= 0
      || parameterNumber("hobSeatLength") >= parameterNumber("height")) {
      throw "hob seat exceeds arbor";
    }
    addConnector("gaugeLine", Mount, AssemblyFrames.axial(0, 0, 0));
    final centre = parameterNumber("hobCentreOffset")
      == 0 ? parameterNumber("height") / 2 : parameterNumber("hobCentreOffset");
    if (centre < parameterNumber("hobSeatLength") / 2 || centre + parameterNumber("hobSeatLength") / 2
      > parameterNumber("height") - parameterNumber("supportLength")) {
      throw "hob seat exceeds usable arbor span";
    }
    addConnector("hobCentre", Axis, AssemblyFrames.axial(0, 0, centre));
    if (hobStart() <= Bt30SpindleData.HOLDER_GAP + Bt30SpindleData.HOLDER_LENGTH
      || hobEnd() + 8 > parameterNumber("height") - parameterNumber("supportLength")) {
      throw "BT30 arbor shoulder or retaining nut leaves no usable span";
    }
    addConnector("support", Axis, AssemblyFrames.axial(0, 0, parameterNumber("height")));
  }
  public function interfaceName():String return "BT30";
  override public function fastensByForm():Bool return true;
  public function hobStart():Float return connector("hobCentre").frame.z - parameterNumber("hobSeatLength") / 2;
  public function hobEnd():Float return hobStart() + parameterNumber("hobSeatLength");
  override public function componentType():Null<ComponentType> return recipeType();

  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final length = parameterNumber("supportLength");
    final height = parameterNumber("height");
    final start = hobStart();
    final holderEnd = Bt30SpindleData.HOLDER_GAP + Bt30SpindleData.HOLDER_LENGTH;
    final sections:Array<materia.cad.parametric.Feature> = [
      b.label(Bt30SpindleData.recordTaper(b, 0), "Taper"),
      b.label(b.cylinderZ(19, 0, holderEnd), "Holder shank"),
      b.label(b.cylinderZ(Bt30SpindleData.HOLDER_FLANGE / 2, Bt30SpindleData.HOLDER_GAP, holderEnd), "Holder flange"),
      b.label(b.cylinderZ(12, holderEnd, start), "Neck"),
      b.label(b.cylinderZ(parameterNumber("outside") / 2, start, height - length), "Arbor"),
      // Integral face key: 5 wide, 3 radial engagement, 2 axial engagement,
      // ASSUMED DIN-138-style end slot. The bore remains plain for centring.
      b.label(b.boxBetween(7.5, 11, -2.5, 2.5, start, start + 2), "Face key")
    ];
    if (length > 0) {
      sections.push(b.label(b.cylinderZ(10, height - length - 5, height - length), "Support neck"));
      sections.push(b.label(b.cylinderZ(parameterNumber("supportDiameter") / 2, height - length, height), "Support"));
    }
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderZ(6, -Bt30SpindleData.TAPER_LENGTH - 0.1,
      -Bt30SpindleData.TAPER_LENGTH + 20)];
    final labels = ["Stud bore"];
    // MAS drive-key slots: 16.1 wide, floor 16.3 from axis. Axial
    // engagement depth is an assumed envelope matched to the bought dogs.
    for (k => side in [-1, 1]) {
      final x = side * (Bt30SpindleData.DRIVE_SLOT_FLOOR + 6);
      final w = Bt30SpindleData.DRIVE_SLOT_WIDTH / 2;
      tools.push(b.boxBetween(x - 6, x + 6, -w, w, -0.1, Bt30SpindleData.DRIVE_DOG_LENGTH + 0.1));
      labels.push('Drive slot ${k + 1}');
    }
    // M12 pull-stud thread (major bore shown); selected 45-degree stud stays with
    // the arbor. Supplier-specific head geometry must be matched at purchase.
    if (parameterNumber("bore") > 0) {
      tools.push(b.cylinderZ(parameterNumber("bore") / 2, -49, height + 1));
      labels.push("Bore");
    }
    return b.label(b.cutAll(b.label(b.unionAll(sections), "Arbor body"), tools, labels), "Arbor");
  }

}
