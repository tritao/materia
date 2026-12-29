package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.cad.InertiaTensor;
import materia.cad.Shape;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ComponentView;
import materia.machine.component.ConnectorRole;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LinearRailProfile.LinearRailProfileSpec;
import std.thread.Once;

/**
 * A catalogue carriage block. Its drawing is chosen explicitly and saved with it: `nominal`, the catalogue outline
 * with end caps and tapped holes (`ProfileRailShapes`), or `supplier`, the pinned HIWIN CAD of HG carriages, loaded
 * on demand from the prepared reference directory. The drawing changes neither its part number nor its datasheet
 * mass. The four mounting holes and the rail axis are interface data from the catalogue. CAD frame: centred on
 * z=0, rail top at y=0, mounting face at blockHeight - railHeight.
 */
class LinearRailBlock extends MachineComponent {
  public static inline final NOMINAL = "nominal";
  public static inline final SUPPLIER = "supplier";

  /** `NOMINAL` or `SUPPLIER`. */
  public final drawing:String;

  public static function metric(profile:String,
      drawing:String = NOMINAL):LinearRailBlock return LinearRailBlock(LinearRailSystem.catalog().get(profile),
    drawing);

  public static function custom(spec:LinearRailProfileSpec):LinearRailBlock return LinearRailBlock(spec,
    NOMINAL,
    true);

  public static function hasSupplierCad(spec:LinearRailProfileSpec):Bool return HgReferenceData.blocks()
    .contains(spec.designation);

  function new(public final spec:LinearRailProfileSpec, drawing:String, codeOnly:Bool = false) {
    if (spec.ratings.length == 0) throw 'Linear rail profile "${spec.designation}" needs a published load rating';
    for (rating in spec.ratings) {
      if (!(rating.staticLoad > 0)
        || !(rating.dynamicLoad > 0) || !Math.isFinite(rating.staticLoad) || !Math.isFinite(rating.dynamicLoad)) {
        throw 'Linear rail profile "${spec.designation}" has an invalid ${rating.source} rating';
      }
    }
    if (!(spec.blockWidth > 0) || !(spec.blockHeight > 0)
      || !(spec.blockLength > 0) || !(spec.blockHoleSpacingAlong > 0) || spec.blockHoleSpacingAlong > spec.blockLength
      || !(spec.blockHoleSpacingAcross > 0) || spec.blockHoleSpacingAcross > spec.blockWidth || spec.blockHeight
      <= spec.railHeight) {
      throw 'Linear rail profile "${spec.designation}" has invalid block dimensions';
    }
    if (drawing != NOMINAL && drawing != SUPPLIER) throw 'Unknown carriage drawing "$drawing"';
    if (drawing == SUPPLIER && !hasSupplierCad(spec)) throw 'No pinned supplier CAD for carriage ${spec.designation}';
    super(codeOnly ? MachineComponent.customDesignation("RAIL-BLOCK",
      spec) : '${spec.family}-${spec.designation}',
      '${spec.family} ${spec.designation} carriage block',
      "steel",
      codeOnly);
    this.drawing = drawing;
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    if (spec.ratings[0].source != null && spec.ratings[0].source.trim() != "") {
      addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
        .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", spec.ratings[0].source)));
    }
    addConnector("rail", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    // The face a carriage bolts to: +Y (a connector's axis) up out of the block, +Z along the rail.
    final top = spec.blockHeight - spec.railHeight;
    addConnector("top", Mount, AssemblyFrames.translation(0, top, 0));
    var index = 1;
    for (x in [-spec.blockHoleSpacingAcross / 2, spec.blockHoleSpacingAcross / 2]) {
      for (z in [
        -spec.blockHoleSpacingAlong / 2,
        spec.blockHoleSpacingAlong / 2
      ]) {
        addConnector('mount${index++}',
          Mount,
          AssemblyFrames.alongY(x, top, z, 0, 1, 0));
      }
    }
    // Datasheet mass, centred on the outline above the rail top.
    final kg = spec.blockMassKg;
    final w = spec.blockWidth;
    final l = spec.blockLength;
    declareMass(kg,
      Vector(0, top / 2, 0),
      InertiaTensor(kg * (top * top + l * l) / 12,
      0,
      0,
      kg * (w * w + l * l) / 12,
      0,
      kg * (w * w + top * top) / 12));
  }

  /** Riding on its rail: mounting face (+Y) up and the travel (Z) running across the view. */
  override public function presentationView():Null<ComponentView> return ComponentView.lengthAlongZ();

  /** Full depth of the tapped mounting holes where the table gives it; HGW tables give only the thread. */
  public function mountThreadDepth():Null<Float> return spec.blockMountThreadDepth;

  /**
   * The carriage's top, the face a machine bolts to: the catalogue blocks are tapped from the top only, so the screws come
   * from the carriage side through clearance holes. A receiving face with the four holes already tapped, `mountThreadDepth`
   * deep (none where the table gives only the thread).
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    final depth = spec.blockMountThreadDepth;
    if (depth == null) return [];
    final top = spec.blockHeight - spec.railHeight;
    // Into the block (-Y of the block's frame), across along X; the face's y axis is the rail's +Z.
    return [materia.machine.component.BoltedFace.tapped("top",
      materia.machine.component.BoltedFace.frameOf({x: 0, y: top, z: 0}, {x: 0, y: -1, z: 0}, {x: 1, y: 0, z: 0}),
      [for (x in [-spec.blockHoleSpacingAcross / 2, spec.blockHoleSpacingAcross / 2]) for (z in [
        -spec.blockHoleSpacingAlong / 2,
        spec.blockHoleSpacingAlong / 2
      ]) {
        x: x,
        y: z
      }],
      spec.blockMountThread,
      depth,
      top)];
  }

  override public function hasGeometry():Bool return true;

  /** The nominal drawing, or the pinned HIWIN model; each envelope is its drawing's bounding box. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (drawing == NOMINAL) {
      return detail == Envelope ? ProfileRailShapes.envelope(b, {
        width: spec.blockWidth,
        bottom: 0,
        height: spec.blockHeight - spec.railHeight,
        z0: -spec.blockLength / 2,
        z1: spec.blockLength / 2,
        bottomName: "base",
        topName: "top"
      }) : ProfileRailShapes.block(b, spec);
    }
    final lo = HgReferenceData.low(spec.designation);
    final hi = HgReferenceData.high(spec.designation);
    if (detail == Envelope) return b.label(b.boxBetween(lo[0], hi[0], lo[1], hi[1], lo[2], hi[2]), "Envelope");
    return b.label(b.pinnedAsset("hg", HgReferenceData.hash(spec.designation)), "HIWIN " + spec.designation);
  }

  /** Pinned HG model `model` (carriage or rail), checked against its review digest and frame. The caller owns it. */
  public static function supplierCad(model:String):Shape {
    final assets = materia.machine.catalog.SupplierLibraries.assetStore();
    defer assets.close();
    final shape = switch assets.loadShape("hg", HgReferenceData.hash(model), "step") {
      case Ok(s): s;
      case Err(reason): throw reason;
    };
    final bounds = shape.bounds();
    final lo = HgReferenceData.low(model);
    final hi = HgReferenceData.high(model);
    final min = bounds.get_min();
    final max = bounds.get_max();
    for (pair in [
      [min.get_x(), lo[0]],
      [min.get_y(), lo[1]],
      [min.get_z(), lo[2]],
      [max.get_x(), hi[0]],
      [max.get_y(), hi[1]],
      [max.get_z(), hi[2]]
    ]) {
      if (Math.abs(pair[0] - pair[1]) > 0.02) {
        shape.close();
        throw 'Pinned $model CAD frame differs from its reviewed interface';
      }
    }
    return shape;
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.linear-rail-block",
      [
        ComponentRecipeSupport.catalog("profile", LinearRailSystem.catalog(), "MGN12C"),
        ComponentRecipeSupport.choice("geometry", [NOMINAL, SUPPLIER], NOMINAL)
      ],
      v -> LinearRailBlock(LinearRailSystem.catalog().get(v.token("profile")), v.token("geometry")),
      true, {bomExcludedInputs: ["geometry"]}).numbered(v -> v.token("profile")).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().setToken("profile", this.spec.designation).setToken("geometry",
      drawing).setToken("material",
      materialSpec());
  }

}
