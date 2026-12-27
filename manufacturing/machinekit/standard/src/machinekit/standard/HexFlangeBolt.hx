package machinekit.standard;

import cadkit.modeling.Plane;
import cadkit.modeling.Polygon;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import cadkit.threads.ThreadSpec;
import machinekit.catalog.Catalog;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport as P;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.standard.PropertyClass.PropertyClasses;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** ISO 4162 Type F, non-serrated, full-form (non-indented) hex flange bolt. The nominal CAD uses a
 * continuous flange and external hex, with no washer bore, socket or Type U
 * undercut. Small edge radii/chamfers are omitted, as on the other standard
 * fastener models. The minimum flat bearing annulus remains a separate fact.
 * Frame: bearing plane z=0, head +Z, shank -Z, matching ScrewFastener.
 */
class HexFlangeBolt extends MachineComponent implements ScrewFastener {
  /** ISO 4162 Figure 1 note 2: incomplete thread u < 2P. Exclude that
   * upper runout from the full-thread interval used by the hole policy. */
  public static inline final THREAD_RUNOUT_PITCHES = 2.0;
  public static inline final DIMENSION_SOURCE =
    "https://www.victoryfasteners.com/hexagon-head/hexagon-head-flange-bolt-iso-4162/";
  /** BIS IS 15582:2005, identical adoption of ISO 4162:1990, Table 1:
   * c_min, da(Type F)_max, dw_min, b and the M14/M16 rows. The manufacturer's
   * current ISO 4162 table confirms the M5..M12 head/flange dimensions. */
  public static inline final STANDARD_SOURCE = "https://law.resource.org/pub/in/bis/S01/is.15582.2005.pdf";
  static final table = machinekit.cache.Once<Catalog<HexFlangeBoltSpec>>();
  static final recipe = machinekit.cache.Once<ComponentType>();
  public final thread:ThreadSpec;

  public static function catalog():Catalog<HexFlangeBoltSpec> {
    return table.get(() -> Catalog("ISO 4162 flange bolt",
      row -> row.size,
      [
        {
          size: "M5",
          diameter: 5,
          pitch: 0.8,
          acrossFlats: 7,
          headHeight: 5.6,
          flangeDiameter: 11.4,
          flangeThickness: 1,
          bearingInnerDiameter: 5.7,
          bearingOuterDiameter: 9.4,
          threadLength: 16
        },
        {
          size: "M6",
          diameter: 6,
          pitch: 1,
          acrossFlats: 8,
          headHeight: 6.8,
          flangeDiameter: 13.6,
          flangeThickness: 1.1,
          bearingInnerDiameter: 6.8,
          bearingOuterDiameter: 11.6,
          threadLength: 18
        },
        {
          size: "M8",
          diameter: 8,
          pitch: 1.25,
          acrossFlats: 10,
          headHeight: 8.5,
          flangeDiameter: 17,
          flangeThickness: 1.2,
          bearingInnerDiameter: 9.2,
          bearingOuterDiameter: 14.9,
          threadLength: 22
        },
        {
          size: "M10",
          diameter: 10,
          pitch: 1.5,
          acrossFlats: 13,
          headHeight: 9.7,
          flangeDiameter: 20.8,
          flangeThickness: 1.5,
          bearingInnerDiameter: 11.2,
          bearingOuterDiameter: 18.7,
          threadLength: 26
        },
        {
          size: "M12",
          diameter: 12,
          pitch: 1.75,
          acrossFlats: 15,
          headHeight: 11.9,
          flangeDiameter: 24.7,
          flangeThickness: 1.8,
          bearingInnerDiameter: 13.7,
          bearingOuterDiameter: 22.5,
          threadLength: 30
        },
        {
          size: "M14",
          diameter: 14,
          pitch: 2,
          acrossFlats: 18,
          headHeight: 12.9,
          flangeDiameter: 28.6,
          flangeThickness: 2.1,
          bearingInnerDiameter: 15.7,
          bearingOuterDiameter: 26.4,
          threadLength: 34
        },
        {
          size: "M16",
          diameter: 16,
          pitch: 2,
          acrossFlats: 21,
          headHeight: 15.1,
          flangeDiameter: 32.8,
          flangeThickness: 2.4,
          bearingInnerDiameter: 17.7,
          bearingOuterDiameter: 30.6,
          threadLength: 38
        }
      ],
      s -> ({
        source: DIMENSION_SOURCE,
        sources: [STANDARD_SOURCE],
        standard: "ISO 4162",
        standardEdition: "2012",
        dimensionKind: machinekit.catalog.CatalogMetadata.DimensionKind.Nominal,
        conformance: machinekit.catalog.CatalogMetadata.Conformance.NominalEnvelope,
        verifiedFields: [
          "diameter",
          "pitch",
          "acrossFlats",
          "headHeight",
          "flangeDiameter",
          "flangeThickness",
          "bearingInnerDiameter",
          "bearingOuterDiameter",
          "threadLength"
        ]
      })));
  }
  public static function metric(size:String,
      length:Float, propertyClass:PropertyClass = Steel88):HexFlangeBolt return HexFlangeBolt(catalog().get(size),
    length,
    propertyClass);

  function new(public final spec:HexFlangeBoltSpec, public final length:Float,
      public final propertyClass:PropertyClass) {
    if (!Math.isFinite(length) || length <= THREAD_RUNOUT_PITCHES * spec.pitch
      || length > 125) {
      throw "ISO 4162 component currently requires a positive length up to 125 mm";
    }
    if (propertyClass != Steel88
      && propertyClass != Steel109) {
      throw "ISO 4162 component requires property class 8.8 or 10.9";
    }
    super("ISO4162-F-FULL-HEAD-" + spec.size + "x" + Dimension.format(length) + "-"
      + PropertyClasses.token(propertyClass),
      "Full-form hex flange bolt " + spec.size + "x" + Dimension.format(length),
      PropertyClasses.material(propertyClass),
      false);
    thread = FastenerThreads.metric(spec.diameter, spec.pitch);
    addFacet(machinekit.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed").setToken("source", "ISO 4162")));
    addConnector("head", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, -length));
    addFacet(machinekit.component.CollisionHullFacet([
      machinekit.component.CollisionHullFacet.cylinder(spec.diameter / 2, -length, 0),
      machinekit.component.CollisionHullFacet.cylinder(spec.flangeDiameter / 2, 0, spec.flangeThickness),
      machinekit.component.CollisionHullFacet.prism(Polygon.regular(6, spec.acrossFlats),
        spec.flangeThickness,
        spec.headHeight)
    ]));
  }
  override public function hasGeometry():Bool return true;
  override public function geometryFidelity():machinekit.component.GeometryFidelity return machinekit.component.GeometryFidelity.Datasheet;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final shank = b.label(b.cylinderZ(spec.diameter / 2, -length, 0), "Shank");
    final hex = b.extrude(b.polygon(Polygon.regular(6, spec.acrossFlats), Plane.XY().offset(spec.flangeThickness)),
      spec.headHeight - spec.flangeThickness);
    return b.label(b.unionAll([
      b.label(b.thread(shank, "cyl.side", thread, AxisMaximum, threadedLength(), length - threadedLength()),
        "Threaded shank"),
      b.label(b.cylinderZ(spec.flangeDiameter / 2, 0, spec.flangeThickness), "Flange"),
      b.label(hex, "Hex head")
    ]), "Bolt");
  }
  public function bearingFrame():AssemblyFrame return AssemblyFrame(0, 0, 0, 1, 0,
    0, 0);
  public function headClearanceRadius():Float return spec.flangeDiameter / 2;
  public function headBearingRadius():Float return spec.bearingOuterDiameter / 2;
  public function screwDrive():machinekit.standard.ScrewDrive return HexHead(spec.acrossFlats);
  public function threadSpec():ThreadSpec return thread;
  public function fastenerClass():PropertyClass return propertyClass;
  public function shankLength():Float return length;
  public function threadedLength():Float return Math.min(length,
    spec.threadLength) - THREAD_RUNOUT_PITCHES * spec.pitch;
  public function tightening():FastenerTightening.TighteningTableRow return FastenerTightening.forThread(thread,
    propertyClass);
  public function driveFrame():AssemblyFrame return AssemblyFrame(0, 0,
    spec.headHeight, 1, 0, 0, 0);
  override public function setMaterial(material:String):Void {
    if (material != PropertyClasses.material(propertyClass)) throw "Flange bolt material follows its property class";
    super.setMaterial(material);
  }
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.standard.hex-flange-bolt",
      [P.catalog("size", catalog(), "M6"), P.length("length", 20), P.choice("propertyClass", ["8.8", "10.9"], "8.8")],
      v -> metric(v.token("size"), v.number("length"), PropertyClasses.parse(v.token("propertyClass"))),
      true, {materialInDesignation: true, materialEditable: false}).procured(_ -> Buy(null, null, "ISO 4162")));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  override public function values():ComponentValues return ComponentValues().setToken("size",
    spec.size).setNumber("length",
    length).setToken("propertyClass",
    PropertyClasses.token(propertyClass));
}
