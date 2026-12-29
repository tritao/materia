package materia.machine.structural;

import materia.assembly.AssemblyFrames;
import materia.cad.modeling.Part;
import materia.casting.CastingSolid;
import materia.casting.InsertOrigin;
import materia.casting.InsertSpec.InsertBody;
import materia.casting.InsertSpec.InsertBodyCodec;
import materia.casting.InsertSpec.InsertRole;
import materia.machine.component.BoltedFace;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** Cast-in steel design envelope; local +Z is the finished mounting-plane normal. */
class CastInsert extends MachineComponent {
  static final recipe = Once<ComponentType>();
  final sourceDesign:materia.machine.design.DesignInterfaces;

  public static function parameters():Array<ComponentParameter> return [
    P.choice("buildStage", materia.casting.InsertStages.tokens(), materia.casting.InsertStages.InsertStage.Service),
    P.choice("stockMaterial",
      materia.casting.InsertMaterial.InsertMaterials.tokens(),
      materia.casting.InsertMaterial.C45Bright),
    P.text("holes", InsertHoles.fromNeutral([])),
    P.text("interfaces", "[]"),
    P.text("anchorage",
      materia.project.CanonicalJson.write(materia.casting.InsertAnchorage.InsertAnchorageCodec.record(Undeclared))),
    P.text("body", InsertBodyCodec.encode(Primitive(Box(35, 400, 20)))),
    P.text("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec
      .record(Fabricated(materia.casting.InsertManufacturing.InsertManufacturingCodec
      .draft(materia.casting.InsertMaterial.InsertMaterials
      .specification(materia.casting.InsertMaterial.C45Bright)))))),
    P.length("positionTolerance", 0.01),
    P.requiredChoice("role", materia.casting.InsertSpec.InsertRoles.tokens()),
    P.text("label", "rail seat"),
    P.text("partId", ""),
    P.choice("finish",
      materia.casting.InsertSpec.InsertFinishes.tokens(),
      materia.casting.InsertSpec.InsertFinish.GroundAfterCasting)
  ];

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.structural.cast-in-steel-insert",
      parameters(),
      v -> CastInsert(v),
      false, {materialEditable: false,
      metadataInputs: ComponentValues().setToken("role", InsertRole.GenericMount)}).numbered(v -> {
        final id = v.token("partId");
        return 'CAST-INSERT-${(id == "" ? v.token("label") : id).toUpperCase().split(" ").join("-")}';
      }).procured(v -> {
      final body = InsertBodyCodec.decode(v.token("body"));
      final holes = InsertHoles.records(v.token("holes"));
      final origin = materia.casting.InsertOrigin.InsertOriginCodec
        .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("origin")), body,
        holes);
      return switch origin {
        case Fabricated(_): Make("machined steel");
        case Catalogue(product): Buy(product.manufacturer, product.reference, null);
      };
    }).requiring(v -> {
      final body = InsertBodyCodec.decode(v.token("body"));
      final terms = [
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null,
          InsertBodyCodec.height(body)),
        materia.machine.component.Procurement.ProcurementCodec.requirement("positionTolerance", "mm", null,
          v.number("positionTolerance")),
        materia.machine.component.Procurement.ProcurementCodec.choice("stockMaterial", v.token("stockMaterial"))
      ];
      switch InsertBodyCodec.mouth(body) {
        case Box(width, depth, _):
          terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null,
            width));
          terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("depth", "mm", null, null,
            depth));
        case Cylinder(diameter, _):
          terms.push(materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null,
            diameter));
      }
      return terms;
    }));
  }

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    final body = InsertBodyCodec.decode(v.token("body"));
    final holes = InsertHoles.records(v.token("holes"));
    v.setToken("body", InsertBodyCodec.encode(body));
    v.setToken("holes", InsertHoles.fromNeutral(holes));
    v.setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements
      .records(materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces"))))));
    final origin = materia.casting.InsertOrigin.InsertOriginCodec
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("origin")),
      body,
      holes);
    if (origin is Fabricated(manufacturing)) {
      if (manufacturing.material.grade
        != v.token("stockMaterial")) {
        throw "Insert manufacturing grade differs from source stock";
      }
      materia.casting.InsertManufacturing.InsertManufacturingCodec.references(manufacturing,
        holes,
        materia.casting.InterfaceRequirement.InterfaceRequirements
        .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces"))));
    }
    v.setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(origin)));
    final anchorage =
      materia.casting.InsertAnchorage.InsertAnchorageCodec
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("anchorage")));
    materia.casting.InsertAnchorage.InsertAnchorageCodec.references(anchorage,
      body,
      holes,
      origin,
      materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces"))));
    v.setToken("anchorage",
      materia.project.CanonicalJson.write(materia.casting.InsertAnchorage.InsertAnchorageCodec.record(anchorage)));
    if (v.number("positionTolerance") <= 0) throw "Insert tolerance must be positive";
    if (v.token("label").trim() == "") throw "Insert needs a label";
    final materialId = stockMaterialId(materia.casting.InsertMaterial.InsertMaterials.read(v.token("stockMaterial")));
    if (v.get("material") != null && materia.material.MaterialLibrary.fromSpec(v.token("material"))
      != materialId) {
      throw "Cast insert material differs from its declared stock grade";
    }
    super("CAST-IN-INSERT",
      "Cast-in steel " + v.token("label") + ", " + v.token("finish"),
      materia.material.MaterialLibrary.require(materialId).physical.spec,
      false,
      v);
    final basis = switch origin {
      case Fabricated(_): "Stated";
      case Catalogue(product): product.geometryBasis == NominalStudy ? "Assumed" : "Catalog";
    };
    final source = switch origin {
      case Fabricated(_): "";
      case Catalogue(product): product.document;
    };
    final stock = switch InsertBodyCodec.mouth(body) {
      case Box(width, depth, height):
        {width: width, depth: depth, height: height};
      case Cylinder(diameter, _):
        {width: diameter, depth: diameter, height: InsertBodyCodec.height(body)};
    };
    final interfaces =
      materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces")));
    final finished = switch materia.casting.InsertFinishing.assess(body, interfaces) {
      case Resolved(steel):
        steel;
      case Invalid(_), Unsupported(_):
        null;
    };
    final serviceStock = finished == null ? null : materia.casting.InsertFinishing.box(finished);
    if (serviceStock != null && finished != null
      && finished.removedSteel.length > 0) {
      for (hole in holes) {
        materia.casting.InsertStages.validateServiceHole(hole,
          serviceStock);
      }
    }
    final holeInterfaces = serviceStock == null ? InsertHoles.facet(holes,
      stock.width, stock.depth, stock.height) : InsertHoles.facet(holes,
      serviceStock.width,
      serviceStock.depth,
      serviceStock.height);
    sourceDesign = materia.machine.design.DesignInterfaces(holeInterfaces.holes,
      holeInterfaces.datums,
      holeInterfaces.material,
      materia.casting.InterfaceRequirement.InterfaceRequirements
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(v.token("interfaces"))));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", basis).setToken("errorsBasis", "Assumed").setToken("source", source)));
    if (buildStage() == materia.casting.InsertStages.InsertStage.Service) {
      addFacet(sourceDesign);
    }
    else {
      sourceDesign.check(this);
      final selected = materia.casting.InsertStages.holes({
        body: body,
        holes: holes,
        origin: origin,
        anchorage: anchorage,
        interfaces: sourceDesign.precisionRequirements()
      },
        buildStage());
      final physical = InsertHoles.facet(selected, stock.width, stock.depth, stock.height);
      addFacet(physical);
    }
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    if (buildStage() == materia.casting.InsertStages.InsertStage.Service && serviceStock != null) {
      addConnector("top",
        Mount,
        AssemblyFrames.axial(serviceStock.x + serviceStock.width / 2,
        serviceStock.y + serviceStock.depth / 2,
        serviceStock.z + serviceStock.height));
    }
    else {
      addConnector("top", Mount, AssemblyFrames.axial(0, 0, stock.height));
    }
  }

  public static function boxValues(width:Float, depth:Float,
      height:Float):ComponentValues return manufacturedValues(materia.casting.InsertMaterial.C45Bright).setToken("body",
    InsertBodyCodec.encode(Primitive(Box(width, depth, height))));

  /** Grade and the attached manufacturing choices are authored together, so a
   * recipe rebuild never depends on whether defaults were resolved beforehand.
   */
  public static function manufacturedValues(material:materia.casting.InsertMaterial):ComponentValues return ComponentValues()
    .setToken("stockMaterial",
    material).setToken("origin",
    materia.project.CanonicalJson
    .write(materia.casting.InsertOrigin.InsertOriginCodec
    .record(Fabricated(materia.casting.InsertManufacturing.InsertManufacturingCodec
    .draft(materia.casting.InsertMaterial.InsertMaterials.specification(material))))));

  /** Explicit source authoring for holes which must exist during the pour.
   * Bought-part mounting holes use their separate connector/clearance-budget route.
   */
  public static function precastHoles(values:ComponentValues, encodedHoles:String):ComponentValues {
    final result = values.copy();
    final holes = InsertHoles.records(encodedHoles);
    final origin = materia.casting.InsertOrigin.InsertOriginCodec
      .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(result.token("origin")),
      InsertBodyCodec.decode(result.token("body")),
      holes);
    final updatedOrigin = switch origin {
      case Fabricated(manufacturing):
        materia.casting.InsertOrigin.Fabricated({
          material: manufacturing.material,
          blank: manufacturing.blank,
          holeRoutes: [for (hole in holes) {
            holeId: hole.id, route: materia.casting.InsertManufacturing.InsertHoleRoute.BeforeCasting
          }],
          mountingRequirements: manufacturing.mountingRequirements,
          inspections: manufacturing.inspections,
          processReference: manufacturing.processReference
        });
      case Catalogue(_):
        throw "Catalogue holes are supplied by the product, not a made-insert hole route";
    };
    return result.setToken("holes", InsertHoles.fromNeutral(holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(updatedOrigin)));
  }

  public function bodySpec():InsertBody return InsertBodyCodec.decode(parameterToken("body"));

  public function boxDimensions(id:String):{width:Float, depth:Float,
    height:Float} return InsertBodyCodec.box(bodySpec(),
    id);

  public function insertMaterial():materia.casting.InsertMaterial.InsertMaterialSpec return materia.casting.InsertMaterial.InsertMaterials
    .specification(materia.casting.InsertMaterial.InsertMaterials.read(parameterToken("stockMaterial")));

  public function buildStage():materia.casting.InsertStages.InsertStage return materia.casting.InsertStages
    .read(parameterToken("buildStage"));

  /** Complete source design; the published physical facet follows buildStage. */
  public function insertSpec():materia.casting.InsertSpec {
    final body = bodySpec();
    final holes = InsertHoles.copy(sourceDesign);
    return {
      body: body,
      anchorage: materia.casting.InsertAnchorage.InsertAnchorageCodec
        .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(parameterToken("anchorage"))),
      holes: holes,
      origin: materia.casting.InsertOrigin.InsertOriginCodec
        .snapshot(materia.cad.parametric.DocumentCodec.parseJsonValue(parameterToken("origin")),
        body,
        holes),
      interfaces: sourceDesign.precisionRequirements()
    };
  }

  override function get_bom():BomItem {
    final item = super.get_bom();
    return switch insertSpec().origin {
      case Fabricated(_):
        {
          partNumber: item.partNumber,
          description: item.description,
          quantity: item.quantity,
          material: item.material,
          familyId: item.familyId,
          manufacturingVariant: item.manufacturingVariant,
          manufacturingProcess: materia.casting.InsertManufacturing.InsertMakeProcess.MachinedSteel,
          typeId: item.typeId,
          valuesKey: item.valuesKey,
          fingerprint: item.fingerprint,
          procurement: item.procurement,
          maturity: item.maturity,
          requirements: item.requirements,
          properties: item.properties,
          measure: item.measure,
          cuts: item.cuts
        };
      case Catalogue(_):
        item;
    };
  }

  static function stockMaterialId(material:materia.casting.InsertMaterial):String {
    return switch material {
      case C45Bright, C45Ground:
        "steel-c45";
      case Stainless14571:
        "stainless-sheet";
      default:
        throw "Unsupported insert stock grade";
    };
  }

  override public function componentType():Null<ComponentType> return recipeType();

  /**
   * The threaded holes the insert is finished with, as receiving faces: one per entry plane (the hole frame's origin plane and
   * +Z into the insert), listing the holes already tapped there, so a rail or pad bolted on the plane has its screws checked
   * against the insert's own pattern. Steel; the thread is the full-thread depth the hole records, through or blind as drilled.
   */
  override public function fasteningFaces():Array<BoltedFace> {
    final faces:Array<BoltedFace> = [];
    final groups:Array<{
      frame:materia.assembly.AssemblyRecord.AssemblyFrame,
      holes:Array<materia.casting.InsertHole>
    }> = [];
    for (hole in insertSpec().holes) {
      final thread = hole.thread;
      if (thread == null || Math.abs(thread.majorDiameter - Math.round(thread.majorDiameter)) > 1e-9) continue;
      var found = false;
      for (group in groups) {
        final local = AssemblyFrames.compose(AssemblyFrames.inverse(group.frame),
          hole.frame);
        final z = AssemblyFrames.transformVector(local, 0, 0, 1);
        if (Math.abs(local.z) < 1e-6 && z.z > 0.9999) {
          group.holes.push(hole);
          found = true;
          break;
        }
      }
      if (!found) groups.push({frame: hole.frame, holes: [hole]});
    }
    var index = 0;
    for (group in groups) {
      // One thread size and depth per face: holes of other sizes in the plane are another face.
      final sizes = Map<String, Array<materia.casting.InsertHole>>();
      for (hole in group.holes) {
        final thread = hole.thread;
        if (thread == null) continue;
        final size = "M" + Math.round(thread.majorDiameter);
        var list = sizes.get(size);
        if (list == null) {
          list = [];
          sizes.set(size, list);
        }
        list.push(hole);
      }
      final names = [for (name in sizes.keys()) name];
      std.Comparison.sort(names);
      for (size in names) {
        final holes = sizes.get(size);
        final first = holes[0];
        final points = [for (hole in holes) {
          final at = AssemblyFrames.transformPoint(AssemblyFrames.compose(AssemblyFrames.inverse(group.frame),
            hole.frame), 0, 0, 0);
          ({x: at.x, y: at.y}:materia.machine.component.BoltedFace.BoltHole);
        }];
        var depth = first.threadDepth ?? first.depth;
        for (hole in holes) depth = Math.min(depth, hole.threadDepth ?? hole.depth);
        faces.push(BoltedFace.tapped("seat" + (++index), group.frame, points, size, depth, first.depth,
          {through: first.extent == materia.casting.InsertHole.HoleExtent.Through}));
      }
    }
    return faces;
  }

  override public function hasGeometry():Bool return true;

  override public function geometry(detail:ComponentDetail = Preview):Part return InsertGeometry.part(insertSpec(),
    buildStage());

  override public function setMaterial(spec:String):Void {
    if (materia.material.MaterialLibrary.fromSpec(spec)
      != stockMaterialId(materia.casting.InsertMaterial.InsertMaterials
      .read(parameterToken("stockMaterial")))) {
      throw "Cast insert material differs from its declared stock grade";
    }
    super.setMaterial(spec);
  }
}
