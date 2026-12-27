package machinekit.standard;

import cadkit.threads.ThreadSpec;
import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue.Number;
import machinekit.component.ComponentValue.Token;
import machinekit.component.ComponentValues;
import machinekit.component.Dimension;
import machinekit.component.ToolSpec;
import machinekit.standard.FastenerTightening.TighteningTableRow;
import machinekit.standard.PropertyClass.PropertyClasses;
import materia.assembly.AssemblyFrames;

import cadkit.modeling.Part;
import cadkit.threads.ThreadedFace.ThreadStart;
import cadkit.threads.Threads;
import machinekit.catalog.Catalog;
import machinekit.catalog.CatalogMetadata.Conformance;
import machinekit.catalog.CatalogMetadata.DimensionKind;
import machinekit.component.ComponentDetail;
import machinekit.component.ConnectorRole;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** ISO 4762 socket head cap screw. Threads are semantic (diameter, pitch, length), not modelled.
 * CAD frame: head bearing face at z=0, head toward +Z, shank toward -Z.
 * Connectors: `head` at the bearing face and `tip` at z=-length, both with +Y along +Z.
 * Hole tools share the convention: the seat surface is z=0 and material lies at z<0.
 */
class SocketHeadCapScrew extends MachineComponent implements ScrewFastener {
  static final table = machinekit.cache.Once<Catalog<MetricScrewSpec>>();

  // Private vertex data only. CollisionHullFacet copies every hull into the screw.
  static final socketRings = machinekit.cache.Memo<CollisionHullFacet>("socket-head-rings", 64);

  public final drive:ScrewDrive;
  public final thread:ThreadSpec;
  /** A code-only screw's defining values (size spec, length, class), from which its number and revision come; null for catalogue screws. */
  final customIdentity:Null<String>;
  public var diameter:Float {
    get return spec.diameter;
  }
  public var pitch:Float {
    get return spec.pitch;
  }
  /** Threaded length measured from the tip. */
  public var threadLength:Float {
    get return Math.min(length, spec.threadLength);
  }

  static function rows():Array<MetricScrewSpec> return [
    {
      size: "M3",
      diameter: 3,
      pitch: 0.5,
      headDiameter: 5.5,
      headHeight: 3,
      socketSize: 2.5,
      socketDepth: 1.3,
      threadLength: 18,
      tapDrill: 2.5,
      clearanceFine: 3.2,
      clearanceMedium: 3.4,
      clearanceCoarse: 3.6,
      counterboreDiameter: 6.5,
      counterboreDepth: 3.4
    },
    {
      size: "M4",
      diameter: 4,
      pitch: 0.7,
      headDiameter: 7,
      headHeight: 4,
      socketSize: 3,
      socketDepth: 2,
      threadLength: 20,
      tapDrill: 3.3,
      clearanceFine: 4.3,
      clearanceMedium: 4.5,
      clearanceCoarse: 4.8,
      counterboreDiameter: 8,
      counterboreDepth: 4.4
    },
    {
      size: "M5",
      diameter: 5,
      pitch: 0.8,
      headDiameter: 8.5,
      headHeight: 5,
      socketSize: 4,
      socketDepth: 2.5,
      threadLength: 22,
      tapDrill: 4.2,
      clearanceFine: 5.3,
      clearanceMedium: 5.5,
      clearanceCoarse: 5.8,
      counterboreDiameter: 10,
      counterboreDepth: 5.4
    },
    {
      size: "M6",
      diameter: 6,
      pitch: 1.0,
      headDiameter: 10,
      headHeight: 6,
      socketSize: 5,
      socketDepth: 3,
      threadLength: 24,
      tapDrill: 5.0,
      clearanceFine: 6.4,
      clearanceMedium: 6.6,
      clearanceCoarse: 7,
      counterboreDiameter: 11,
      counterboreDepth: 6.4
    },
    {
      size: "M8",
      diameter: 8,
      pitch: 1.25,
      headDiameter: 13,
      headHeight: 8,
      socketSize: 6,
      socketDepth: 4,
      threadLength: 28,
      tapDrill: 6.8,
      clearanceFine: 8.4,
      clearanceMedium: 9,
      clearanceCoarse: 10,
      counterboreDiameter: 15,
      counterboreDepth: 8.6
    },
    {
      size: "M10",
      diameter: 10,
      pitch: 1.5,
      headDiameter: 16,
      headHeight: 10,
      socketSize: 8,
      socketDepth: 5,
      threadLength: 32,
      tapDrill: 8.5,
      clearanceFine: 10.5,
      clearanceMedium: 11,
      clearanceCoarse: 12,
      counterboreDiameter: 18,
      counterboreDepth: 10.6
    },
    {
      size: "M12",
      diameter: 12,
      pitch: 1.75,
      headDiameter: 18,
      headHeight: 12,
      socketSize: 10,
      socketDepth: 6,
      threadLength: 36,
      tapDrill: 10.2,
      clearanceFine: 13,
      clearanceMedium: 13.5,
      clearanceCoarse: 14.5,
      counterboreDiameter: 20,
      counterboreDepth: 12.6
    },
    {
      size: "M14",
      diameter: 14,
      pitch: 2.0,
      headDiameter: 21,
      headHeight: 14,
      socketSize: 12,
      socketDepth: 7,
      threadLength: 40,
      tapDrill: 12.0,
      clearanceFine: 15,
      clearanceMedium: 15.5,
      clearanceCoarse: 16.5,
      counterboreDiameter: 24,
      counterboreDepth: 14.6
    },
    {
      size: "M16",
      diameter: 16,
      pitch: 2.0,
      headDiameter: 24,
      headHeight: 16,
      socketSize: 14,
      socketDepth: 8,
      threadLength: 44,
      tapDrill: 14.0,
      clearanceFine: 17,
      clearanceMedium: 17.5,
      clearanceCoarse: 18.5,
      counterboreDiameter: 26,
      counterboreDepth: 16.6
    },
    {
      size: "M20",
      diameter: 20,
      pitch: 2.5,
      headDiameter: 30,
      headHeight: 20,
      socketSize: 17,
      socketDepth: 10,
      threadLength: 52,
      tapDrill: 17.5,
      clearanceFine: 21,
      clearanceMedium: 22,
      clearanceCoarse: 24,
      counterboreDiameter: 33,
      counterboreDepth: 20.6
    }
  ];

  /**
   * The largest catalogue screw a round hole of `diameter` passes (its medium clearance hole is no wider), or null where none
   * fits: the screw a flange or foot with that hole is meant for when its maker names none.
   */
  public static function takenByHole(diameter:Float):Null<MetricScrewSpec> {
    final rows = catalog();
    var found:Null<MetricScrewSpec> = null;
    for (name in rows.designations()) {
      final candidate = rows.get(name);
      if (candidate.clearanceMedium <= diameter + 1e-6
        && (found == null || candidate.diameter > found.diameter)) {
        found = candidate;
      }
    }
    return found;
  }

  public static function catalog():Catalog<MetricScrewSpec> {
    return table.get(() -> Catalog("metric screw size", spec -> spec.size, rows(), spec -> switch (spec.size) {
      case "M5":
        ({
          source: "https://www.accu.co.uk/api/product-datasheet?id=652689",
          standard: "ISO 4762",
          standardEdition: null,
          dimensionKind: Unverified,
          conformance: NominalEnvelope,
          sources: ["https://norelem.co.uk/medias/Technische-Hinweise-Schrauben-Muttern-EN.pdf?context=bWFzdGVyfHJvb3R8MjAxMTYxfGFwcGxpY2F0aW9uL3BkZnxhR1UyTDJoaU1pODVNamc1TURNd05UTXpNVFV3TDFSbFkyaHVhWE5qYUdVdFNHbHVkMlZwYzJVdFUyTm9jbUYxWW1WdUxVMTFkSFJsY201ZlJVNHVjR1JtfDNkOGZmNzZiMzAyMDRjZGQzMzIzZWIzNGEzY2I5NjA0MzkxNjY2ZTdkMDNmZjU2NDg2YWY3N2YyODUxZmFlMTA"],
          verifiedFields: [
            "diameter",
            "pitch",
            "headDiameter",
            "headHeight",
            "socketSize",
            "socketDepth",
            "threadLength",
            "tapDrill",
            "clearanceFine",
            "clearanceMedium",
            "counterboreDiameter"
          ]
        });
      case "M14":
        ({
          source: "https://www.accu.co.uk/metric-cap-head-screws/3248-SSC-M14-65-A4",
          standard: "ISO 4762",
          standardEdition: null,
          dimensionKind: Unverified,
          conformance: NominalEnvelope,
          verifiedFields: [
            "diameter",
            "pitch",
            "headDiameter",
            "headHeight",
            "socketSize",
            "socketDepth",
            "threadLength",
            "clearanceCoarse",
            "counterboreDiameter",
            "counterboreDepth"
          ]
        });
      case "M16":
        ({
          source: "https://www.accu.co.uk/metric-cap-head-screws/3260-SSC-M16-65-A4",
          standard: "ISO 4762",
          standardEdition: null,
          dimensionKind: Unverified,
          conformance: NominalEnvelope,
          verifiedFields: [
            "diameter",
            "pitch",
            "headDiameter",
            "headHeight",
            "socketSize",
            "socketDepth",
            "threadLength",
            "clearanceCoarse",
            "counterboreDiameter",
            "counterboreDepth"
          ]
        });
      case "M20":
        ({
          source: "https://www.accu.co.uk/metric-cap-head-screws/15854-SSC-M20-75-A2",
          standard: "ISO 4762",
          standardEdition: null,
          dimensionKind: Unverified,
          conformance: NominalEnvelope,
          verifiedFields: [
            "diameter",
            "pitch",
            "headDiameter",
            "headHeight",
            "socketSize",
            "socketDepth",
            "threadLength",
            "clearanceCoarse",
            "counterboreDiameter",
            "counterboreDepth"
          ]
        });
      default:
        ({
          source: "MachineKit embedded nominal table; source verification pending",
          standard: "ISO 4762",
          standardEdition: null,
          dimensionKind: Unverified,
          conformance: NominalEnvelope
        })
    }));
  }

  /** ISO 4762 preferred nominal lengths, mm. */
  public static function standardLengths():Array<Float> return [
    6,
    8,
    10,
    12,
    16,
    20,
    25,
    30,
    35,
    40,
    45,
    50,
    55,
    60,
    65,
    70,
    80,
    90,
    100,
    110,
    120,
    130,
    140,
    150,
    160,
    180,
    200
  ];

  /** The shortest standard length of at least `minimum` mm, or null where the series ends before it. */
  public static function standardLengthAtLeast(minimum:Float):Null<Float> {
    for (length in standardLengths()) {
      if (length >= minimum - 1e-9) return length;
    }
    return null;
  }

  public static function metric(size:String,
      length:Float,
      propertyClass:PropertyClass = Steel129):SocketHeadCapScrew return SocketHeadCapScrew(catalog().get(size),
    length,
    propertyClass);

  /**
   * DIN 7984 low-head cap screw (ISO 4762's dimensions with a lower head: M8 is Ø13 x 5, hex 6): for a spot face too shallow for the full head, such as
   * the Yuheng JFT-40 housing's Ø15 x 5.75 end counterbores. Only M8 is tabulated, from the standard's nominal dimensions (unverified against a maker's sheet); it
   * is a code-only part until the catalogue carries the low-head series.
   */
  public static function lowHeadSpec(size:String):MetricScrewSpec {
    final base = catalog().get(size);
    if (size != "M8") throw 'No low-head cap screw is tabulated for $size (M8 only)';
    return {
      size: base.size, diameter: base.diameter, pitch: base.pitch, headDiameter: 13, headHeight: 5, socketSize: 6,
      socketDepth: 2.5, threadLength: base.threadLength,
      tapDrill: base.tapDrill, clearanceFine: base.clearanceFine, clearanceMedium: base.clearanceMedium,
      clearanceCoarse: base.clearanceCoarse,
      counterboreDiameter: 15, counterboreDepth: 5.4
    };
  }

  public static function lowHead(size:String, length:Float,
      propertyClass:PropertyClass = Steel129):SocketHeadCapScrew return custom(lowHeadSpec(size), length,
    propertyClass);

  public static function custom(spec:MetricScrewSpec,
      length:Float, propertyClass:PropertyClass = Steel129):SocketHeadCapScrew return SocketHeadCapScrew(spec,
    length,
    propertyClass,
    true);

  private function new(public final spec:MetricScrewSpec,
      public final length:Float,
      public final propertyClass:PropertyClass = Steel129,
      codeOnly:Bool = false) {
    if (!(length > 0) || !Math.isFinite(length)) throw 'Screw ${spec.size} needs a positive length';
    if (propertyClass == null) throw 'Screw ${spec.size} needs a property class';
    if (!(spec.diameter > 0) || !(spec.headDiameter > spec.diameter) || !(spec.headHeight > spec.socketDepth)
      || !(spec.socketSize > 0) || !(spec.socketDepth > 0) || !(spec.threadLength > 0) || !(spec.tapDrill
      < spec.diameter) || !(spec.clearanceFine > spec.diameter) || !(spec.counterboreDiameter > spec.headDiameter)
      || !(spec.counterboreDepth > spec.headHeight)) {
      throw 'Screw ${spec.size} has inconsistent dimensions';
    }
    final name = '${spec.size}x${Dimension.format(length)}';
    final material = PropertyClasses.material(propertyClass);
    final materialSuffix = propertyClass == Steel129 ? "" : '-' + PropertyClasses.token(propertyClass);
    final designation = 'ISO4762-$name$materialSuffix';
    super(codeOnly ? MachineComponent.customDesignation("SOCKET-SCREW-" + spec.size, {
      spec: spec,
      length: length,
      propertyClass: PropertyClasses.token(propertyClass)
    }) : designation,
      'Socket head cap screw $name$materialSuffix',
      material,
      codeOnly);
    customIdentity = codeOnly ? machinekit.component.PartNumbers.exactKey({
      spec: spec,
      length: length,
      propertyClass: PropertyClasses.token(propertyClass)
    }) : null;
    drive = HexSocket(spec.socketSize);
    thread = FastenerThreads.metric(spec.diameter, spec.pitch);
    if (codeOnly) addFacet(machinekit.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(machinekit.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 4762")));
    addConnector("head", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, -length));
    final floor = driveFrame().z;
    final plainStart = -length + threadLength;
    // Teeth are semantic, not collision geometry. Use the standard thread-root
    // envelope where a screw must enter its mating tap-drill bore.
    var pieces = [CollisionHullFacet.cylinder(thread.externalMinorDiameter() / 2,
      -length,
      plainStart)];
    if (plainStart < 0) pieces.push(CollisionHullFacet.cylinder(diameter / 2, plainStart, 0));
    pieces = pieces.concat([CollisionHullFacet.cylinder(spec.headDiameter / 2, 0, floor)]);
    // Length and thread affect the shank only. Custom heads can share a size
    // designation while differing in any of these four dimensions.
    final key = machinekit.component.PartNumbers.exactKey([
      spec.headDiameter,
      spec.headHeight,
      spec.socketSize,
      spec.socketDepth
    ]);
    final ring = socketRings.get(key, () -> {
      final part = machinekit.component.PartRecordings
        .evaluate(b -> b.cutAll(b.cylinderZ(spec.headDiameter / 2, 0, spec.headHeight), [socket(b)]));
      defer part.close();
      return CollisionHullFacet.fromExtrusion(part, floor, spec.headHeight);
    });
    addFacet(CollisionHullFacet(pieces.concat(ring.hulls)));
  }

  override public function hasGeometry():Bool return true;

  public function bearingFrame():AssemblyFrame return AssemblyFrame(0, 0, 0, 1, 0,
    0, 0);
  public function headClearanceRadius():Float return spec.headDiameter / 2;
  public function headBearingRadius():Float return spec.headDiameter / 2;
  public function screwDrive():ScrewDrive return drive;
  public function driveFrame():AssemblyFrame return AssemblyFrame(0, 0,
    spec.headHeight - spec.socketDepth, 1, 0, 0, 0);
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
  override public function geometryFidelity():machinekit.component.GeometryFidelity return machinekit.component.GeometryFidelity.Datasheet;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    final shank = b.thread(b.cylinderZ(diameter / 2, -length, 0), "cyl.side", thread, AxisMaximum, threadLength,
      length - threadLength);
    final body = b.unionAll([
      b.label(shank, "Threaded shank"),
      b.label(b.cylinderZ(spec.headDiameter / 2, 0, spec.headHeight), "Head")
    ]);
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [socket(b)]), "Hex socket");
  }

  /** The hex socket, from the drive floor up through the head's top. */
  function socket(b:cadkit.parametric.recording.DocumentBuilder):cadkit.parametric.Feature {
    final floor = driveFrame().z;
    return b.extrude(b.polygonSketch(cadkit.modeling.Polygon.regular(6, spec.socketSize),
      cadkit.modeling.Plane(cadkit.modeling.Vector(0, 0,
      floor), cadkit.modeling.Vector.X(), cadkit.modeling.Vector.Z())), spec.headHeight + 0.1 - floor);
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
    return machinekit.component.PartRecordings.evaluate(b -> b.cylinderZ(clearanceDiameter(fit) / 2, -depth, 0));

  /** Tap-drill tool from z=0 down to z=-depth; the named bore carries its internal thread. */
  public function tapHole(depth:Float):Part return Threads.tappedBore(thread.mating(), spec.tapDrill, depth);

  /** Counterbored through-hole tool. The screw's `head` sits at z=-counterboreDepth. */
  public function counterboreHole(depth:Float, fit:ClearanceFit = Medium):Part {
    if (!(depth
      > spec.counterboreDepth)) {
      throw 'Counterbore for ${spec.size} needs depth over ${spec.counterboreDepth}';
    }
    return machinekit.component.PartRecordings.evaluate(b -> b.unionAll([
      b.cylinderZ(clearanceDiameter(fit) / 2, -depth, 0),
      b.cylinderZ(spec.counterboreDiameter / 2, -spec.counterboreDepth, 0),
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
        ComponentRecipeSupport.toolDepth(Math.max(length, spec.counterboreDepth + 1)),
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

  private static final recipeTypeCache = machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.standard.socket-head-cap-screw",
      [
        ComponentRecipeSupport.catalog("size", SocketHeadCapScrew.catalog(), "M5"),
        ComponentRecipeSupport.length("length", 20),
        ComponentRecipeSupport.choice("propertyClass", PropertyClasses.tokens(), "12.9")
      ],
      v -> SocketHeadCapScrew.metric(v.token("size"),
      v.number("length"),
      PropertyClasses.parse(v.token("propertyClass"))),
      true, {materialInDesignation: true, materialEditable: false}).procured(_ -> Buy(null, null, "ISO 4762")));
  }

  /** A code-only screw has no recipe: its revision is the fingerprint of the values that define it. */
  override public function revisionFingerprint():Null<String>
    return customIdentity == null
      ? null : machinekit.component.BomRevision.fingerprint("socket-head-cap-screw|" + customIdentity, 1);

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return ComponentValues().set("size", Token(this.spec.size)).set("length",
      Number(this.length)).set("propertyClass",
      Token(PropertyClasses.token(propertyClass)));
  }

}
