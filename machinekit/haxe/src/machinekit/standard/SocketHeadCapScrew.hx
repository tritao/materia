package machinekit.standard;

import cadkit.threads.ThreadSpec;
import machinekit.component.CollisionHullFacet;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue.*;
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
import machinekit.component.Solids;

/** ISO 4762 socket head cap screw. Threads are semantic (diameter, pitch, length), not modelled.
 * CAD frame: head bearing face at z=0, head toward +Z, shank toward -Z.
 * Connectors: `head` at the bearing face and `tip` at z=-length, both with +Y along +Z.
 * Hole tools share the convention: the seat surface is z=0 and material lies at z<0.
 */
class SocketHeadCapScrew extends MachineComponent implements ScrewFastener {
  static final table = new machinekit.cache.Once<Catalog<MetricScrewSpec>>();

  // Private vertex data only. CollisionHullFacet copies every hull into the screw.
  static final socketRings = new machinekit.cache.Memo<CollisionHullFacet>("socket-head-rings", 64);

  public final spec:MetricScrewSpec;
  public final length:Float;
  public final propertyClass:PropertyClass;
  public final drive:ScrewDrive;
  public final thread:ThreadSpec;
  /** A code-only screw's defining values (size spec, length, class), from which its number and revision come; null for catalogue screws. */
  final customIdentity:Null<String>;
  public var diameter(get, never):Float;
  public var pitch(get, never):Float;
  /** Threaded length measured from the tip. */
  public var threadLength(get, never):Float;

  static function rows():Array<MetricScrewSpec> return [
    row("M3", 3, 0.5, 5.5, 3, 2.5, 1.3, 18, 2.5, 3.2, 3.4, 3.6, 6.5, 3.4),
    row("M4", 4, 0.7, 7, 4, 3, 2, 20, 3.3, 4.3, 4.5, 4.8, 8, 4.4),
    row("M5", 5, 0.8, 8.5, 5, 4, 2.5, 22, 4.2, 5.3, 5.5, 5.8, 10, 5.4),
    row("M6", 6, 1.0, 10, 6, 5, 3, 24, 5.0, 6.4, 6.6, 7, 11, 6.4),
    row("M8", 8, 1.25, 13, 8, 6, 4, 28, 6.8, 8.4, 9, 10, 15, 8.6),
    row("M10", 10, 1.5, 16, 10, 8, 5, 32, 8.5, 10.5, 11, 12, 18, 10.6),
    row("M12", 12, 1.75, 18, 12, 10, 6, 36, 10.2, 13, 13.5, 14.5, 20, 12.6),
    row("M14", 14, 2.0, 21, 14, 12, 7, 40, 12.0, 15, 15.5, 16.5, 24, 14.6),
    row("M16", 16, 2.0, 24, 16, 14, 8, 44, 14.0, 17, 17.5, 18.5, 26, 16.6),
    row("M20", 20, 2.5, 30, 20, 17, 10, 52, 17.5, 21, 22, 24, 33, 20.6),
  ];

  /**
	 * The largest catalogue screw a round hole of `diameter` passes (its medium clearance hole is no wider), or null where none
	 * fits: the screw a flange or foot with that hole is meant for when its maker names none.
	 */
  public static function takenByHole(diameter:Float):Null<MetricScrewSpec> {
    var rows = catalog(), found:Null<MetricScrewSpec> = null;
    for (name in rows.designations()) {
      var candidate = rows.get(name);
      if (candidate.clearanceMedium <= diameter + 1e-6
        && (found == null || candidate.diameter > found.diameter)) found = candidate;
    }
    return found;
  }

  public static function catalog():Catalog<MetricScrewSpec> {
    return table.get(() -> new Catalog("metric screw size", spec -> spec.size, rows(), spec -> switch (spec.size) {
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
    for (length in standardLengths()) if (length >= minimum - 1e-9) return length;
    return null;
  }

  public static function metric(size:String,
      length:Float,
      propertyClass:PropertyClass = Steel129):SocketHeadCapScrew return new SocketHeadCapScrew(catalog().get(size),
    length,
    propertyClass);

  /**
   * DIN 7984 low-head cap screw (ISO 4762's dimensions with a lower head: M8 is Ø13 x 5, hex 6): for a spot face too shallow for the full head, such as
   * the Yuheng JFT-40 housing's Ø15 x 5.75 end counterbores. Only M8 is tabulated, from the standard's nominal dimensions (unverified against a maker's sheet); it
   * is a code-only part until the catalogue carries the low-head series.
   */
  public static function lowHeadSpec(size:String):MetricScrewSpec {
    var base = catalog().get(size);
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
      length:Float, propertyClass:PropertyClass = Steel129):SocketHeadCapScrew return new SocketHeadCapScrew(spec,
    length,
    propertyClass,
    true);

  private function new(spec:MetricScrewSpec,
      length:Float,
      propertyClass:PropertyClass = Steel129,
      codeOnly:Bool = false) {
    if (!(length > 0) || !Math.isFinite(length)) throw 'Screw ${spec.size} needs a positive length';
    if (propertyClass == null) throw 'Screw ${spec.size} needs a property class';
    if (!(spec.diameter > 0) || !(spec.headDiameter > spec.diameter) || !(spec.headHeight > spec.socketDepth)
      || !(spec.socketSize > 0) || !(spec.socketDepth > 0) || !(spec.threadLength > 0) || !(spec.tapDrill
      < spec.diameter) || !(spec.clearanceFine > spec.diameter) || !(spec.counterboreDiameter > spec.headDiameter)
      || !(spec.counterboreDepth > spec.headHeight)) throw 'Screw ${spec.size} has inconsistent dimensions';
    var name = '${spec.size}x${Dimension.format(length)}';
    var material = PropertyClasses.material(propertyClass);
    var materialSuffix = propertyClass == Steel129 ? "" : '-' + PropertyClasses.token(propertyClass);
    var designation = 'ISO4762-$name$materialSuffix';
    super(codeOnly ? machinekit.component.MachineComponent.customDesignation("SOCKET-SCREW-" + spec.size, {
      spec: spec,
      length: length,
      propertyClass: PropertyClasses.token(propertyClass)
    }) : designation,
      'Socket head cap screw $name$materialSuffix',
      material,
      codeOnly);
    this.spec = spec;
    this.length = length;
    this.propertyClass = propertyClass;
    customIdentity = codeOnly ? machinekit.component.PartNumbers.exactKey({
      spec: spec,
      length: length,
      propertyClass: PropertyClasses.token(propertyClass)
    }) : null;
    drive = HexSocket(spec.socketSize);
    thread = FastenerThreads.metric(spec.diameter, spec.pitch);
    if (codeOnly) addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null)));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", codeOnly ? "Stated" : "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", codeOnly ? "" : "ISO 4762")));
    addConnector("head", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("tip", Face, AssemblyFrames.axial(0, 0, -length));
    var floor = driveFrame().z;
    var plainStart = -length + threadLength;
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
    addFacet(new CollisionHullFacet(pieces.concat(ring.hulls)));
  }

  override public function hasGeometry():Bool return true;

  public function bearingFrame():materia.assembly.AssemblyRecord.AssemblyFrame return {
    x: 0,
    y: 0,
    z: 0,
    qx: 1,
    qy: 0,
    qz: 0,
    qw: 0
  };
  public function headClearanceRadius():Float return spec.headDiameter / 2;
  public function headBearingRadius():Float return spec.headDiameter / 2;
  public function screwDrive():ScrewDrive return drive;
  public function driveFrame():materia.assembly.AssemblyRecord.AssemblyFrame return {
    x: 0,
    y: 0,
    z: spec.headHeight - spec.socketDepth,
    qx: 1,
    qy: 0,
    qz: 0,
    qw: 0
  };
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
  override public function geometryFidelity():machinekit.component.GeometryFidelity return machinekit.component
    .GeometryFidelity.Datasheet;

  override public function record(b:cadkit.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    var shank = b.thread(b.cylinderZ(diameter / 2, -length, 0), "cyl.side", thread, AxisMaximum, threadLength,
      length - threadLength);
    var body = b.unionAll([
      b.label(shank, "Threaded shank"),
      b.label(b.cylinderZ(spec.headDiameter / 2, 0, spec.headHeight), "Head")
    ]);
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [socket(b)]), "Hex socket");
  }

  /** The hex socket, from the drive floor up through the head's top. */
  function socket(b:cadkit.parametric.recording.DocumentBuilder):cadkit.parametric.Feature {
    var floor = driveFrame().z;
    return b.extrude(b.polygonSketch(cadkit.modeling.Polygon.regular(6, spec.socketSize),
      new cadkit.modeling.Plane(new cadkit.modeling.Vector(0, 0,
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
  public function clearanceHole(depth:Float,
      fit:ClearanceFit = Medium):Part return Part.cylinderSpan(clearanceDiameter(fit) / 2,
    -depth,
    0);

  /** Tap-drill tool from z=0 down to z=-depth; the named bore carries its internal thread. */
  public function tapHole(depth:Float):Part return Threads.tappedBore(thread.mating(), spec.tapDrill, depth);

  /** Counterbored through-hole tool. The screw's `head` sits at z=-counterboreDepth. */
  public function counterboreHole(depth:Float, fit:ClearanceFit = Medium):Part {
    if (!(depth
      > spec.counterboreDepth)) throw 'Counterbore for ${spec.size} needs depth over ${spec.counterboreDepth}';
    return Solids.union([
      Part.cylinderSpan(clearanceDiameter(fit) / 2, -depth, 0),
      Part.cylinderSpan(spec.counterboreDiameter / 2, -spec.counterboreDepth, 0),
    ]);
  }

  function get_diameter():Float return spec.diameter;
  function get_pitch():Float return spec.pitch;
  function get_threadLength():Float return Math.min(length, spec.threadLength);

  override public function toolSpecs():Array<ToolSpec> return [
    new ToolSpec("clearanceHole",
      [
        ComponentRecipeSupport.toolDepth(length),
        ComponentRecipeSupport.choice("fit", ["Fine", "Medium", "Coarse"], "Medium")
      ]),
    new ToolSpec("tapHole", [ComponentRecipeSupport.toolDepth(length)]),
    new ToolSpec("counterboreHole",
      [
        ComponentRecipeSupport.toolDepth(Math.max(length, spec.counterboreDepth + 1)),
        ComponentRecipeSupport.choice("fit", ["Fine", "Medium", "Coarse"], "Medium")
      ])
  ];

  override function buildTool(name:String, values:ComponentValues):Part {
    var depth = values.number("depth");
    return switch name {
      case "clearanceHole":
        clearanceHole(depth, ComponentRecipeSupport.clearanceFit(values.token("fit")));
      case "tapHole":
        tapHole(depth);
      case "counterboreHole":
        counterboreHole(depth, ComponentRecipeSupport.clearanceFit(values.token("fit")));
      default:
        super.buildTool(name, values);
    };
  }

  static function row(size:String,
      diameter:Float,
      pitch:Float,
      headDiameter:Float,
      headHeight:Float,
      socketSize:Float,
      socketDepth:Float,
      threadLength:Float,
      tapDrill:Float,
      fine:Float,
      medium:Float,
      coarse:Float,
      counterboreDiameter:Float,
      counterboreDepth:Float):MetricScrewSpec {
    return {
      size: size,
      diameter: diameter,
      pitch: pitch,
      headDiameter: headDiameter,
      headHeight: headHeight,
      socketSize: socketSize,
      socketDepth: socketDepth,
      threadLength: threadLength,
      tapDrill: tapDrill,
      clearanceFine: fine,
      clearanceMedium: medium,
      clearanceCoarse: coarse,
      counterboreDiameter: counterboreDiameter,
      counterboreDepth: counterboreDepth
    };
  }

  private static final recipeTypeCache = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> new ComponentType("machinekit.standard.socket-head-cap-screw",
      [
        ComponentRecipeSupport.catalog("size", SocketHeadCapScrew.catalog(), "M5"),
        ComponentRecipeSupport.length("length", 20),
        ComponentRecipeSupport.choice("propertyClass", PropertyClasses.tokens(), "12.9")
      ],
      v -> SocketHeadCapScrew.metric(v.token("size"),
      v.number("length"),
      PropertyClasses.parse(v.token("propertyClass"))),
      true,
      true,
      null,
      false).procured(_ -> Buy(null, null, "ISO 4762")));
  }

  /** A code-only screw has no recipe: its revision is the fingerprint of the values that define it. */
  override public function revisionFingerprint():Null<String>
    return customIdentity == null
      ? null : machinekit.component.BomRevision.fingerprint("socket-head-cap-screw|" + customIdentity, 1);

  override public function componentType():Null<ComponentType> return codeOnly ? null : recipeType();

  override public function values():ComponentValues {
    return new ComponentValues().set("size", Token(this.spec.size)).set("length",
      Number(this.length)).set("propertyClass",
      Token(PropertyClasses.token(propertyClass)));
  }

}
