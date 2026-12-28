package machinekit.motion;

import cadkit.parametric.HoleSpec.HoleKind;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;

import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.Bom;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.MachineComponent;
import machinekit.motion.PillowBlockSpec.PillowBlockSpec;
import machinekit.standard.DeepGrooveBearing;
import machinekit.standard.SocketHeadCapScrew;
import materia.assembly.AssemblyFrames;

/** Base-mounted UCP-style pillow block unit. The housing is a cast base with two mounting
 * holes along the housing length and an insert-bearing envelope above the base. CAD frame: the
 * shaft runs along +Z, its centre is at `shaftHeight`, the base bottom is y=0, length runs along
 * X, and base width runs along Z. Connectors:
 * `axis` at the shaft centre, `input`/`output` at the housing ends, `base` on the mounting face,
 * and `bolt1`/`bolt2` at the two mounting-hole centres. */
class PillowBlock extends MachineComponent {
  @:processWide("lazy thread-safe process-wide cache via Once")
  static final table = machinekit.cache.Once<Catalog<PillowBlockSpec>>();

  public final bearing:DeepGrooveBearing;
  public final boreDiameter:Float;
  public final baseWidth:Float;
  public final length:Float;
  public final shaftHeight:Float;
  public final baseHeight:Float;
  public final overallHeight:Float;
  public final boltSpacing:Float;
  public final mountHoleDiameter:Float;
  public final mountScrew:String;

  static function rows():Array<PillowBlockSpec> return [
    {
      designation: "UCP204",
      family: "KOYO UCP",
      bearingDesignation: "6204",
      boreDiameter: 20,
      baseWidth: 38,
      length: 127,
      shaftHeight: 33.3,
      baseHeight: 16,
      overallHeight: 64.5,
      boltSpacing: 95,
      mountHoleDiameter: 13,
      mountScrew: "M10"
    },
    {
      designation: "UCP205",
      family: "KOYO UCP",
      bearingDesignation: "6205",
      boreDiameter: 25,
      baseWidth: 38,
      length: 140,
      shaftHeight: 36.5,
      baseHeight: 16,
      overallHeight: 70,
      boltSpacing: 105,
      mountHoleDiameter: 13,
      mountScrew: "M10"
    },
    {
      designation: "UCP206",
      family: "KOYO UCP",
      bearingDesignation: "6206",
      boreDiameter: 30,
      baseWidth: 48,
      length: 165,
      shaftHeight: 42.9,
      baseHeight: 17,
      overallHeight: 84,
      boltSpacing: 121,
      mountHoleDiameter: 17,
      mountScrew: "M14"
    },
    {
      designation: "UCP207",
      family: "KOYO UCP",
      bearingDesignation: "6207",
      boreDiameter: 35,
      baseWidth: 48,
      length: 167,
      shaftHeight: 47.6,
      baseHeight: 18,
      overallHeight: 95,
      boltSpacing: 127,
      mountHoleDiameter: 17,
      mountScrew: "M14"
    },
    {
      designation: "UCP208",
      family: "KOYO UCP",
      bearingDesignation: "6208",
      boreDiameter: 40,
      baseWidth: 54,
      length: 184,
      shaftHeight: 49.2,
      baseHeight: 18,
      overallHeight: 98,
      boltSpacing: 137,
      mountHoleDiameter: 17,
      mountScrew: "M14"
    },
    {
      designation: "UCP209",
      family: "KOYO UCP",
      bearingDesignation: "6209",
      boreDiameter: 45,
      baseWidth: 54,
      length: 190,
      shaftHeight: 54,
      baseHeight: 20,
      overallHeight: 106,
      boltSpacing: 146,
      mountHoleDiameter: 17,
      mountScrew: "M14"
    },
    {
      designation: "UCP210",
      family: "KOYO UCP",
      bearingDesignation: "6210",
      boreDiameter: 50,
      baseWidth: 60,
      length: 206,
      shaftHeight: 57.2,
      baseHeight: 21,
      overallHeight: 113,
      boltSpacing: 159,
      mountHoleDiameter: 20,
      mountScrew: "M16"
    },
    {
      designation: "UCP211",
      family: "KOYO UCP",
      bearingDesignation: "6211",
      boreDiameter: 55,
      baseWidth: 60,
      length: 219,
      shaftHeight: 63.5,
      baseHeight: 23,
      overallHeight: 125,
      boltSpacing: 171,
      mountHoleDiameter: 20,
      mountScrew: "M16"
    },
    {
      designation: "UCP212",
      family: "KOYO UCP",
      bearingDesignation: "6212",
      boreDiameter: 60,
      baseWidth: 70,
      length: 241,
      shaftHeight: 69.8,
      baseHeight: 25,
      overallHeight: 138,
      boltSpacing: 184,
      mountHoleDiameter: 20,
      mountScrew: "M16"
    },
    {
      designation: "UCP213",
      family: "KOYO UCP",
      bearingDesignation: "6213",
      boreDiameter: 65,
      baseWidth: 70,
      length: 265,
      shaftHeight: 76.2,
      baseHeight: 27,
      overallHeight: 150,
      boltSpacing: 203,
      mountHoleDiameter: 25,
      mountScrew: "M20"
    }
  ];

  /** Koyo/JTEKT UCP204–UCP213 product dimensions, with the generated solids treated as nominal envelopes. */
  public static function catalog():Catalog<PillowBlockSpec> {
    return table.get(() -> Catalog("pillow block unit",
      spec -> spec.designation,
      rows(),
      spec -> ({
        source: 'https://koyo.jtekt.co.jp/en/products/detail/print.php?pno=${spec.designation}',
        standard: "JIS",
        standardEdition: null,
        dimensionKind: Nominal,
        conformance: NominalEnvelope,
        verifiedFields: [
          "boreDiameter",
          "baseWidth",
          "length",
          "shaftHeight",
          "baseHeight",
          "overallHeight",
          "boltSpacing",
          "mountHoleDiameter",
          "mountScrew"
        ]
      })));
  }

  public static function metric(designation:String):PillowBlock return PillowBlock(catalog().get(designation));

  public static function custom(spec:PillowBlockSpec):PillowBlock return PillowBlock(spec, true);

  private function new(public final spec:PillowBlockSpec, codeOnly:Bool = false) {
    if (!(spec.boreDiameter > 0) || !(spec.baseWidth > 0)
      || !(spec.length > 0) || !(spec.shaftHeight > spec.baseHeight) || !(spec.overallHeight > spec.shaftHeight)
      || !(spec.boltSpacing > 0) || spec.boltSpacing >= spec.length || !(spec.mountHoleDiameter > 0)
      || spec.mountScrew == null) {
      throw 'Pillow block profile "${spec.designation}" has invalid dimensions';
    }
    bearing = DeepGrooveBearing.metric(spec.bearingDesignation);
    if (Math.abs(bearing.bore - spec.boreDiameter)
      > 1e-9) {
      throw 'Pillow block bearing "${spec.bearingDesignation}" bore does not match ${spec.boreDiameter} mm';
    }
    super(codeOnly ? MachineComponent.customDesignation("PILLOW-BLOCK", spec) : spec.designation,
      '${spec.family} base-mounted pillow block unit',
      "cast iron",
      codeOnly);
    boreDiameter = spec.boreDiameter;
    baseWidth = spec.baseWidth;
    length = spec.length;
    shaftHeight = spec.shaftHeight;
    baseHeight = spec.baseHeight;
    overallHeight = spec.overallHeight;
    boltSpacing = spec.boltSpacing;
    mountHoleDiameter = spec.mountHoleDiameter;
    mountScrew = spec.mountScrew;
    addConnector("axis", Axis, AssemblyFrames.axial(0, shaftHeight, 0));
    addConnector("input", Shaft, AssemblyFrames.axial(0, shaftHeight, -baseWidth / 2));
    addConnector("output", Shaft, AssemblyFrames.axial(0, shaftHeight, baseWidth / 2));
    addConnector("base", Mount, AssemblyFrames.alongY(0, 0, 0, 0, 1, 0));
    addConnector("bolt1", Mount, AssemblyFrames.alongY(-boltSpacing / 2, 0, 0, 0, 1, 0));
    addConnector("bolt2", Mount, AssemblyFrames.alongY(boltSpacing / 2, 0, 0, 0, 1, 0));
  }

  override public function hasGeometry():Bool return true;

  /** The base and the barrel round the shaft axis, bored for the bearing; the preview drills the two base bolts. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final w = baseWidth / 2;
    final body = b.label(b.unionAll([
      b.boxBetween(-length / 2, length / 2, 0, baseHeight, -w, w),
      b.cylinderZ(overallHeight - shaftHeight, -w, w, 0, shaftHeight)
    ]), "Base and barrel");
    final holes:Array<cadkit.parametric.HoleSpec> = [{
      frame: AssemblyFrames.translation(0, shaftHeight, -w),
      x: 0,
      y: 0,
      diameter: bearing.outside,
      depth: baseWidth,
      through: true,
      kind: Bore,
      name: "bore"
    }];
    // The base bolts, drilled up from the base's underside (+Y).
    if (detail != Envelope) {
      for (k => x in [-boltSpacing / 2, boltSpacing / 2]) {
        holes.push({
          frame: AssemblyFrames.fromRotationMatrix(x, 0, 0,
            [1, 0, 0, 0, 0, 1, 0, -1, 0]),
          x: 0,
          y: 0,
          diameter: mountHoleDiameter,
          depth: baseHeight,
          through: true,
          kind: Clearance({}),
          name: 'bolt${k + 1}'
        });
      }
    }
    return b.label(b.holes(body, holes), "Bearing bore and bolts");
  }

  /** Socket-head mounting screw sized for this unit's base holes. */
  public function mountScrewPart(length:Float):SocketHeadCapScrew return SocketHeadCapScrew.metric(mountScrew, length);

  /** Returns this unit's BOM, optionally including its two mounting screws. */
  public function billOfMaterials(includeMountingScrews:Bool = false, screwLength:Float = 40):Bom {
    final result = Bom();
    result.addComponent(this);
    if (includeMountingScrews) result.addComponent(mountScrewPart(screwLength), 2);
    return result;
  }

  @:processWide("lazy thread-safe process-wide cache via Once")
  private static final recipeTypeCache = machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.motion.pillow-block",
      [ComponentRecipeSupport.catalog("designation", PillowBlock.catalog(), "UCP204")],
      v -> PillowBlock.metric(v.token("designation")),
      true));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().setToken("designation", this.spec.designation).setToken("material", materialSpec());
  }

}
