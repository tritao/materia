package materia.machine.standard;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.threads.ThreadSpec;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.ToolSpec;
import materia.machine.standard.FastenerTightening.TighteningTableRow;
import materia.machine.standard.PropertyClass.PropertyClasses;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Polygon;
import materia.cad.threads.ThreadedFace.ThreadStart;
import materia.cad.threads.Threads;
import materia.machine.catalog.Catalog;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import std.thread.Once;

/** ISO 4017 hex bolt, threaded to the head. Threads are semantic (diameter, pitch, length), not modelled.
 * CAD frame: head bearing face at z=0, head toward +Z, shank toward -Z, matching
 * `SocketHeadCapScrew`. Connectors: `head` at the bearing face and `tip` at z=-length, both
 * with +Y along +Z. Envelope approximates the head as its across-corners cylinder.
 */
class HexBolt extends MachineComponent implements ScrewFastener {
  static final table = Once<Catalog<HexBoltSpec>>();

  public final drive:ScrewDrive;
  public final thread:ThreadSpec;
  public var diameter:Float {
    get return spec.diameter;
  }
  public var pitch:Float {
    get return spec.pitch;
  }
  /** Threaded length measured from the tip; ISO 4017 bolts are threaded over their full length. */
  public var threadLength:Float {
    get return length;
  }
  /** Distance across the head's corners, for clearance around the hex flats. */
  public var acrossCorners:Float {
    get return spec.acrossFlats / Math.cos(Math.PI / 6);
  }

  public static function catalog():Catalog<HexBoltSpec> {
    return table.get(() -> Catalog("hex bolt size",
      spec -> spec.size,
      [for (row in FastenerCatalog.builtIn().hexBolt) FastenerCatalog.hexBolt(row)],
      spec -> spec.size == "M5" ? ({
        source: "https://catalogue.wurth.com.au/frontend/catalogs/803200/10/pdf/save/bk_1563.pdf",
        standard: "ISO 4017",
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: NominalEnvelope,
        sources: ["https://norelem.co.uk/medias/Technische-Hinweise-Schrauben-Muttern-EN.pdf"],
        verifiedFields: ["acrossFlats", "headHeight", "tapDrill", "clearanceFine", "clearanceMedium"]
      }) : ({
        source: "MachineKit embedded nominal table; source verification pending",
        standard: "ISO 4017",
        standardEdition: null,
        dimensionKind: Unverified,
        conformance: NominalEnvelope
      })));
  }

  public static function metric(size:String,
      length:Float, propertyClass:PropertyClass = Steel88):HexBolt return HexBolt(catalog().get(size),
    length,
    propertyClass);

  public static function custom(spec:HexBoltSpec,
      length:Float, propertyClass:PropertyClass = Steel88):HexBolt return HexBolt(spec,
    length,
    propertyClass,
    true);

  private function new(public final spec:HexBoltSpec, public final length:Float,
      public final propertyClass:PropertyClass = Steel88, codeOnly:Bool = false) {
    if (!(length > 0) || !Math.isFinite(length)) throw 'Bolt ${spec.size} needs a positive length';
    if (propertyClass == null) throw 'Bolt ${spec.size} needs a property class';
    if (!(spec.diameter > 0) || !(spec.acrossFlats > spec.diameter) || !(spec.headHeight > 0) || !(spec.tapDrill
      < spec.diameter) || !(spec.clearanceFine > spec.diameter)) {
      throw 'Bolt ${spec.size} has inconsistent dimensions';
    }
    final name = '${spec.size}x${Dimension.format(length)}';
    final classSuffix = propertyClass == Steel88 ? "" : '-' + PropertyClasses.token(propertyClass);
    final designation = 'ISO4017-$name$classSuffix';
    super(codeOnly ? MachineComponent.customDesignation("HEX-BOLT-" + spec.size, {
      spec: spec,
      length: length,
      propertyClass: PropertyClasses.token(propertyClass)
    }) : designation,
      'Hex bolt $name$classSuffix',
      PropertyClasses.material(propertyClass),
      codeOnly);
    drive = HexHead(spec.acrossFlats);
    thread = FastenerThreads.metric(spec.diameter, spec.pitch);
    if (codeOnly) addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 4017")));
    addConnector("head", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, -length));
    addFacet(materia.machine.component.CollisionHullFacet([
      materia.machine.component.CollisionHullFacet.cylinder(diameter / 2, -length, 0),
      materia.machine.component.CollisionHullFacet.prism(Polygon.regular(6, spec.acrossFlats),
        0,
        spec.headHeight)
    ]));
  }

  override public function hasGeometry():Bool return true;

  public function bearingFrame():AssemblyFrame return AssemblyFrame(0, 0, 0, 1, 0,
    0, 0);
  public function headClearanceRadius():Float return acrossCorners / 2;
  public function headBearingRadius():Float return spec.acrossFlats / 2;
  public function screwDrive():ScrewDrive return drive;
  public function driveFrame():AssemblyFrame return AssemblyFrame(0, 0,
    spec.headHeight, 1, 0, 0, 0);
  public function threadSpec():ThreadSpec return thread;
  public function fastenerClass():PropertyClass return propertyClass;
  public function shankLength():Float return length;
  public function threadedLength():Float return threadLength;
  public function tightening():TighteningTableRow return FastenerTightening.forThread(thread, propertyClass);

  override public function setMaterial(spec:String):Void {
    if (spec != PropertyClasses.material(propertyClass))
      throw 'Fastener $designation material is determined by property class ${PropertyClasses.token(propertyClass)}';
    super.setMaterial(spec);
  }

  /** Dimensioned from the standard and datasheets cited above. */
  override public function geometryFidelity():materia.machine.component.GeometryFidelity return materia.machine
    .component.GeometryFidelity.Datasheet;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final shank = b.label(b.cylinderZ(diameter / 2, -length, 0), "Shank");
    var head:Feature;
    if (detail == Envelope) head = b.cylinderZ(acrossCorners / 2, 0, spec.headHeight);
    else head = b.extrude(b.polygon(Polygon.regular(6, spec.acrossFlats)), spec.headHeight);
    return b.label(b.unionAll([
      b.label(head, "Head"),
      b.label(b.thread(shank, "cyl.side", thread, AxisMaximum, threadLength), "Threaded shank")
    ]), "Bolt");
  }

  public function clearanceDiameter(fit:ClearanceFit = Medium):Float {
    return switch (fit) {
      case Fine:
        spec.clearanceFine;
      case Medium:
        spec.clearanceMedium;
      case Coarse:
        spec.clearanceCoarse;
    }
  }

  /** Through-hole tool from z=0 down to z=-depth. */
  public function clearanceHole(depth:Float, fit:ClearanceFit = Medium):Part
    return materia.machine.component.PartRecordings.evaluate(b -> b.cylinderZ(clearanceDiameter(fit) / 2, -depth, 0));

  /** Tap-drill tool from z=0 down to z=-depth; the named bore carries its internal thread. */
  public function tapHole(depth:Float):Part return Threads.tappedBore(thread.mating(), spec.tapDrill, depth);

  /** Counterbored through-hole tool, sized with a 0.5 mm diametral clearance around the hex
   * head's corners and 0.5 mm axial clearance above it. The bolt's `head` sits at z=-headHeight-0.5.
   */
  public function counterboreHole(depth:Float, fit:ClearanceFit = Medium):Part {
    final seatDepth = spec.headHeight + 0.5;
    if (!(depth > seatDepth)) throw 'Counterbore for ${spec.size} needs depth over $seatDepth';
    return materia.machine.component.PartRecordings.evaluate(b -> b.unionAll([
      b.cylinderZ(clearanceDiameter(fit) / 2, -depth, 0),
      b.cylinderZ((acrossCorners + 0.5) / 2, -seatDepth, 0),
    ]));
  }

  override public function toolSpecs():Array<ToolSpec> return [
    ToolSpec("clearanceHole",
      [
        ComponentRecipeSupport.toolDepth(length),
        ComponentRecipeSupport.choice("fit", ["Fine", "Medium", "Coarse"], "Medium")
      ]),
    ToolSpec("tapHole", [ComponentRecipeSupport.toolDepth(length)]),
    ToolSpec("counterboreHole",
      [
        ComponentRecipeSupport.toolDepth(Math.max(length, spec.headHeight + 1)),
        ComponentRecipeSupport.choice("fit", ["Fine", "Medium", "Coarse"], "Medium")
      ])
  ];

  override function buildTool(name:String, values:ComponentValues):Part {
    final depth = values.number("depth");
    return switch name {
      case "clearanceHole":
        clearanceHole(depth, ClearanceFit.ClearanceFitTools.fromToken(values.token("fit")));
      case "tapHole":
        tapHole(depth);
      case "counterboreHole":
        counterboreHole(depth, ClearanceFit.ClearanceFitTools.fromToken(values.token("fit")));
      default:
        super.buildTool(name, values);
    };
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.hex-bolt",
      [
        ComponentRecipeSupport.catalog("size", HexBolt.catalog(), "M5"),
        ComponentRecipeSupport.length("length", 20),
        ComponentRecipeSupport.choice("propertyClass", PropertyClasses.tokens(), "8.8")
      ],
      v -> HexBolt.metric(v.token("size"), v.number("length"), PropertyClasses.parse(v.token("propertyClass"))),
      true, {materialInDesignation: true, materialEditable: false}).procured(_ -> Buy(null, null, "ISO 4017")));
  }

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("size", Token(this.spec.size)).set("length",
      Number(this.length)).setToken("propertyClass",
      PropertyClasses.token(propertyClass));
  }

}
