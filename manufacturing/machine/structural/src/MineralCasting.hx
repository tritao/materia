package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.casting.BoxAlgebra;
import materia.casting.CastingCavities;
import materia.casting.CastingEnvelope;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;
import materia.casting.CastingPrism;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.structural.CastingCollisionQualification.CastingCollisionStatus;
import std.thread.Once;

/** Source design cuts and openings; finished cavities have one neutral derivation. */
class MineralCasting extends MachineComponent {
  public private(set) var collisionHullQualification:CastingCollisionQualification =
    CastingCollisionQualification(CastingCollisionStatus.Unsupported, "");
  final features:Array<CastingFeature>;
  final envelope:Array<CastingPrism>;
  static final recipe = Once<ComponentType>();

  public static function parameters():Array<ComponentParameter> return [
    P.length("width", 650),
    P.length("depth", 550),
    P.length("height", 120),
    P.length("cornerChamfer", 0),
    P.text("features", CastingPatterns.encode([])),
    P.choice("buildStage", materia.casting.InsertStages.tokens(), materia.casting.InsertStages.InsertStage.Service),
    P.text("postCureBonds", "[]"),
    P.text("embeddedAnchors", "[]"),
    P.text("datumScheme", "null"),
    P.text("interfaces", "[]")
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.mineral-casting",
      parameters(),
      v -> MineralCasting(v),
      false, {materialEditable: false})
      .numbered(v -> 'MINERAL-${Dimension.format(v.number("width"))}x${Dimension.format(v.number("depth"))}x${Dimension.format(v.number("height"))}')
      .procured(_ -> Make("mineral casting")));
  }

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final cuts = CastingPatterns.decode(v.token("features"));
    v.setToken("features", CastingPatterns.encode(cuts));
    v.setToken("postCureBonds",
      materia.project.CanonicalJson.write(materia.casting.PostCureBond.PostCureBonds
      .records(materia.casting.PostCureBond.PostCureBonds
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("postCureBonds"))))));
    v.setToken("embeddedAnchors",
      materia.project.CanonicalJson.write(materia.casting.InsertAnchorage.EmbeddedAnchors
      .records(materia.casting.InsertAnchorage.EmbeddedAnchors
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("embeddedAnchors"))))));
    var datumRaw = materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("datumScheme"));
    if (datumRaw != std.json.JsonValue.Null) {
      datumRaw = materia.casting.FoundationDatumScheme.FoundationDatums
        .record(materia.casting.FoundationDatumScheme.FoundationDatums.snapshot(datumRaw));
    }
    v.setToken("datumScheme", materia.project.CanonicalJson.writeJson(datumRaw));
    final interfaces =
      materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces")));
    v.setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records(interfaces)));
    for (name in ["width", "depth", "height"]) {
      if (v.number(name) <= 0) throw "Casting dimensions must be positive";
    }
    if (v.get("material") != null && v.token("material") != "mineral cast") throw "Casting requires mineral cast";
    if (v.number("cornerChamfer") < 0 || 2 * v.number("cornerChamfer") >= Math.min(v.number("width"),
      v.number("depth"))) {
      throw "Casting chamfer consumes body";
    }
    super("MINERAL-CASTING", "Mineral casting (purchase by casting mass, kg)", "mineral cast", false, v);
    features = cuts;
    envelope = CastingEnvelope.build(v.number("width"),
      v.number("depth"),
      v.number("height"),
      v.number("cornerChamfer"));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    final cavities = finishedCavities();
    final unsupported = cavities.filter(cavity -> !CastingCavities.supportsBoxes(cavity));
    if ((postCureBonds().length == 0
      || parameterToken("buildStage") == materia.casting.InsertStages.InsertStage.BeforeCasting)
      && parameterNumber("cornerChamfer") == 0 && unsupported.length == 0 && embeddedAnchors().length == 0) {
      final material = materialBoxes();
      collisionHullQualification = CastingCollisionQualification(CastingCollisionStatus.Supported,
        "Exact disjoint-box material hulls");
      addFacet(CollisionHullFacet.fromBoxes([for (box in BoxAlgebra.compact(material)) BoxAlgebra.limits(box)]));
    } else {
      collisionHullQualification = CastingCollisionQualification(CastingCollisionStatus.Unsupported,
        if (postCureBonds().length > 0) "Post-cure receiver bores require non-box collision decomposition: "
        + [for (bond in postCureBonds()) bond.insertId].join(", ") else if (embeddedAnchors().length
        > 0) "Non-box anchor occupancy for inserts: " + [for (row in embeddedAnchors()) row.owner].join(", ")
        else if (unsupported.length == 0) "Chamfered envelopes require non-box collision decomposition"
        else "Unsupported collision geometry for features: "
        + [for (cavity in unsupported) cavity.featureId].join(", "));
    }
    addFacet(collisionHullQualification);
    if (interfaces.length > 0) addFacet(materia.machine.design.DesignInterfaces([], [], [], interfaces));
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, v.number("height")));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function setMaterial(spec:String):Void {
    if (spec != "mineral cast") throw "Casting requires mineral cast";
    super.setMaterial(spec);
  }

  /**
   * The casting as recorded steps: its envelope, one cavity per casting feature (named and labelled by it), the embedded anchor
   * hardware and, in service, the post-cure receivers, all cut in one step. Each is evaluated by the casting kit's own geometry
   * (`CastingFeatureTypes`), so a casting's history lists its features.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    CastingFeatureTypes.register();
    final body = b.label(b.addFeature(CastingFeatureTypes.CastingBodyFeature(castingEnvelope(), features)),
      "Envelope");
    final tools:Array<materia.cad.parametric.Feature> = [];
    final labels:Array<String> = [];
    for (f in features) {
      tools.push(b.addFeature(CastingFeatureTypes.CastingCavityFeature(body, f.id)));
      labels.push((f.kind:String) + ": " + f.id);
    }
    final anchors = embeddedAnchors();
    if (anchors.length > 0) {
      tools.push(b.addFeature(CastingFeatureTypes.CastingAnchorsFeature(anchors)));
      labels.push("embedded anchors");
    }
    final bonds = postCureBonds();
    if (parameterToken("buildStage") == materia.casting.InsertStages.InsertStage.Service && bonds.length > 0) {
      tools.push(b.addFeature(CastingFeatureTypes.CastingReceiversFeature(bonds)));
      labels.push("post-cure receivers");
    }
    return tools.length == 0 ? body : b.label(b.cutAll(body, tools, labels), "Cavities");
  }

  /**
   * The box cavities taken from the envelope's disjoint material boxes in closed form, less the solids box algebra
   * cannot hold: the non-box cavities (realized and validated as `geometry` realizes them), the embedded anchor
   * hardware and, in service, the post-cure receivers (`BoxMaterialVolume`). Null for a chamfered envelope or when
   * those solids overlap one another, and the solid is integrated instead.
   */
  override public function analyticVolume():Null<materia.machine.component.VolumeProperties> {
    final envelope = castingEnvelope();
    for (prism in envelope) {
      if (!CastingCavities.supportsBoxes({
        featureId: prism.id,
        geometry: CastingCavities.FinishedCavityGeometry.Prisms([prism])
      })) {
        return null;
      }
    }
    final cavities = finishedCavities();
    final boxes = materialLess(envelope, cavities.filter(cavity -> CastingCavities.supportsBoxes(cavity)));
    // Each solid is named by its inputs and built only when the integral has not met it before.
    final tools:Array<BoxMaterialVolume.KeyedSolid> = [];
    for (cavity in cavities) {
      if (!CastingCavities.supportsBoxes(cavity)) {
        tools.push({
          key: CastingCavityCad.key(cavity),
          build: () -> CastingCavityCad.part(cavity)
        });
      }
    }
    final screws = materia.machine.assembly.PosedParts();
    defer screws.close();
    for (solid in InsertAnchorGeometry.embeddedSolids(embeddedAnchors(), screws)) tools.push(solid);
    if (parameterToken("buildStage") == materia.casting.InsertStages.InsertStage.Service) {
      for (bond in postCureBonds()) {
        tools.push({
          key: "receiver|" + materia.project.CanonicalJson.write(bond.receiver),
          build: () -> CastingCavityCad.receiver(bond.receiver)
        });
      }
    }
    final result = BoxMaterialVolume.ofKeyed(boxes, tools);
    return result;
  }

  public function asCastGeometry():Part return MineralCasting(values().copy().setToken("buildStage",
    materia.casting.InsertStages.InsertStage.BeforeCasting)).geometry();

  public function postCureBonds():Array<materia.casting.PostCureBond> return materia.casting.PostCureBond.PostCureBonds
    .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(parameterToken("postCureBonds")));

  public function embeddedAnchors():Array<materia.casting.InsertAnchorage.EmbeddedInsertAnchors> return materia.casting.InsertAnchorage.EmbeddedAnchors
    .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(parameterToken("embeddedAnchors")));

  public function foundationDatumScheme():Null<materia.casting.FoundationDatumScheme> {
    final raw = materia.cad.parametric.DocumentCodec.parseJsonValue(parameterToken("datumScheme"));
    return switch raw {
      case Null: null;
      case _: materia.casting.FoundationDatumScheme.FoundationDatums.snapshot(raw);
    };
  }

  public function precisionRequirements():Array<materia.casting.InterfaceRequirement> {
    final interfaces = materia.machine.design.DesignInterfaces.of(this);
    return interfaces?.precisionRequirements() ?? [];
  }

  public function castingFeatures():Array<CastingFeature> return materia.casting.CastingFeatureCodec.copy(features);

  public function castingEnvelope():Array<CastingPrism> return [for (prism in envelope) {
    id: prism.id, profile: [for (point in prism.profile) {
      x: point.x, y: point.y
    }], height: prism.height, pose: materia.casting.CastingRecordCodec.frame(prism.pose)
  }];

  public function finishedCavities():Array<CastingCavities.FinishedCastingCavity> return CastingCavities.derive(castingEnvelope(),
    features);

  public function materialBoxes():Array<materia.casting.Box3> {
    if (postCureBonds().length > 0 && parameterToken("buildStage")
      == materia.casting.InsertStages.InsertStage.Service) {
      throw "Unsupported non-box post-cure receivers: "
        + [for (bond in postCureBonds()) bond.insertId].join(", ");
    }
    final embedded = embeddedAnchors();
    if (embedded.length
      > 0) {
      throw "Unsupported non-box anchor material for inserts: " + [for (row in embedded) row.owner].join(", ");
    }
    return materialLess(castingEnvelope(), finishedCavities());
  }

  /**
   * `BoxAlgebra.materialLess`, by its inputs: sizing integrates many layouts of one envelope whose box cavities repeat. The
   * key is the envelope and the cavities' boxes (whose validation `materialLess` repeats on a miss).
   */
  static function materialLess(envelope:Array<CastingPrism>,
      cavities:Array<CastingCavities.FinishedCastingCavity>):Array<materia.casting.Box3> {
    final cuts = [for (c in cavities) for (b in CastingCavities.boxes(c)) b];
    return materials.get(materia.project.CanonicalJson.write(envelope) + "|"
      + materia.project.CanonicalJson.write(cuts),
      () -> BoxAlgebra.materialLess(envelope,
      cavities));
  }

  @:processWide("bounded thread-safe process-wide memo cache")
  static final materials = materia.machine.cache.Memo<Array<materia.casting.Box3>>("casting-material-boxes", 512,
    copyBoxes);

  static function copyBoxes(boxes:Array<materia.casting.Box3>):Array<materia.casting.Box3> {
    final copies:Array<materia.casting.Box3> = [];
    for (box in boxes) {
      copies.push({
        x: box.x,
        y: box.y,
        z: box.z,
        width: box.width,
        depth: box.depth,
        height: box.height
      });
    }
    return copies;
  }

  public function minimumSectionIy(x0:Float, x1:Float):Float return BoxAlgebra.minimumIy(materialBoxes(), x0, x1);

  public function castingByWeight():{material:String, kg:Float} return {
    material: materialSpec(),
    kg: MineralCasting(values().copy().setToken("buildStage",
      materia.casting.InsertStages.InsertStage.BeforeCasting)).massProperties().mass
  };
}
