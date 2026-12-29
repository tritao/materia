package materia.machine.robotics;

import materia.cad.parametric.HoleSpec.HoleKind;
import materia.machine.catalog.CatalogMetadata.Conformance;
import materia.machine.catalog.CatalogMetadata.DimensionKind;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.ToolSpec;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.machine.catalog.Catalog;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.SocketHeadCapScrew;
import std.thread.Once;

/** ISO 9409-1 mechanical interface size: pitch circle d1, bolt count and thread, centring
 * diameter d2, and locating pin diameter d7, in millimetres.
 */
typedef RobotFlangeSpec = {
  final pitchCircle:Float;
  final boltCount:Int;
  final screw:String;
  final pilotDiameter:Float;
  final pinDiameter:Float;
}

/** Robot tool flange using the ISO 9409-1 bolt pattern: a round plate with a centring pilot, a bolt circle, and a
 * locating pin hole. The flange is sized by its pitch circle (`new RobotFlange(50)` is
 * based on the ISO 9409-1-50-4-M6 pattern): pitch circle, bolt count and thread, pilot and pin diameters come from the
 * standard's table; the outer diameter (pitch circle plus two screw-head diameters), plate
 * thickness (1.5 screw diameters), and pilot height (half a screw diameter) are proportional. The
 * pilot is modelled as a raised boss that engages a recess in the mating part (ISO specifies the
 * robot side's d2/d3 centring feature as a recess; this preview intentionally uses a raised pilot
 * for a simpler mate, so its designation says ISO style rather than exact ISO interface.
 * Passing a `boltCount` that differs from the table gives a non-standard pattern whose
 * designation drops the ISO pattern prefix.
 *
 * CAD frame: mounting face at z=0, flange plate behind it (z=-thickness..0), pilot boss toward +Z
 * (z=0..pilotHeight). Connectors: `face` (the mounting face), `bolt1`..`boltN` and `pin`, all at
 * z=0 with +Y along +Z, pointing out of the face into the mated part. The `face` connector's
 * +X points toward the locating pin. A mated part's `Mount`
 * connector follows the same rule, so `mate(flange.face, part.mount)` stacks the part in front of
 * the face; `mountingCutout` is the matching tool in that part's frame.
 */
class RobotFlange extends MachineComponent {
  static final table = Once<Catalog<RobotFlangeSpec>>();
  static inline final MIN_WEB:Float = 1.0;

  public final spec:RobotFlangeSpec;
  public final flangeDiameter:Float;
  public final thickness:Float;
  public final pilotDiameter:Float;
  public final pilotHeight:Float;
  public final boltCircleDiameter:Float;
  public final boltCount:Int;
  public final mountScrew:String;
  public final pinDiameter:Float;

  static function rows():Array<RobotFlangeSpec> return [
    row(31.5, 4, "M5", 20, 5),
    row(40, 4, "M6", 25, 6),
    row(50, 4, "M6", 31.5, 6),
    row(63, 4, "M6", 40, 6),
    row(80, 6, "M8", 50, 8),
    row(100, 6, "M8", 63, 8),
    row(125, 6, "M10", 80, 10),
    row(160, 6, "M10", 100, 10),
  ];

  /** ISO 9409-1 sizes keyed by pitch circle diameter text ("31.5", "50", ...). */
  public static function catalog():Catalog<RobotFlangeSpec> {
    return table.get(() -> Catalog("ISO 9409-1 flange size",
      spec -> Dimension.format(spec.pitchCircle),
      rows(),
      _ -> ({
        source: "https://www.iso.org/standard/36578.html",
        standard: "ISO 9409-1",
        standardEdition: "2004",
        dimensionKind: Nominal,
        conformance: GenericApproximation,
        verifiedFields: ["pitchCircle", "boltCount", "screw", "pilotDiameter", "pinDiameter"]
      })));
  }

  /** `pitchCircleDiameter` selects the ISO 9409-1 size; `boltCount` overrides its bolt count. */
  public function new(pitchCircleDiameter:Float, ?boltCount:Int) {
    if (!(pitchCircleDiameter > 0)) throw "Robot flange needs a positive diameter";
    final spec = catalog().get(Dimension.format(pitchCircleDiameter));
    final count:Int = boltCount ?? spec.boltCount;
    if (count < 3) throw "Robot flange needs at least 3 bolts";
    final screw = SocketHeadCapScrew.metric(spec.screw, 10);
    final radius = spec.pitchCircle / 2;
    // The pin sits half a bolt spacing from its neighbours: its hole must clear theirs, and
    // adjacent screw heads must clear each other.
    final pinToBolt = 2 * radius * Math.sin(Math.PI / (2 * count));
    final boltToBolt = 2 * radius * Math.sin(Math.PI / count);
    if (!(pinToBolt >= (screw.clearanceDiameter(Medium) + spec.pinDiameter) / 2 + MIN_WEB)
      || !(boltToBolt >= screw.spec.headDiameter
      + MIN_WEB)) {
      throw 'Robot flange ${Dimension.format(spec.pitchCircle)} has too many bolts for its pitch circle';
    }
    final size = '${Dimension.format(spec.pitchCircle)}-$count-${spec.screw}';
    final standardPattern = count == spec.boltCount;
    super(standardPattern ? 'ISO9409-STYLE-$size' : 'FLANGE-$size',
      standardPattern ? 'Robot flange with ISO 9409-1-$size bolt pattern and raised pilot'
      : 'Robot flange $size (non-standard ISO 9409-1 bolt count)',
      "steel");
    this.spec = spec;
    this.boltCount = count;
    mountScrew = spec.screw;
    boltCircleDiameter = spec.pitchCircle;
    pilotDiameter = spec.pilotDiameter;
    pinDiameter = spec.pinDiameter;
    flangeDiameter = spec.pitchCircle + 2 * screw.spec.headDiameter;
    thickness = 1.5 * screw.diameter;
    pilotHeight = 0.5 * screw.diameter;
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("face", Face, pinAlignedFrame(0));
    addFacet(materia.machine.component.RobotFlangeFacet("face"));
    var i = 1;
    for (point in boltPattern()) addConnector('bolt${i++}', Mount, AssemblyFrames.axial(point.x, point.y, 0));
    final pin = pinPoint();
    addConnector("pin", Mount, AssemblyFrames.axial(pin.x, pin.y, 0));
  }

  /** Bolt centres on the mounting face, counter-clockwise from angle 0. */
  public function boltPattern():Array<{x:Float, y:Float}> {
    final r = boltCircleDiameter / 2;
    return [for (i in 0...boltCount) {
      final angle = 2 * Math.PI * i / boltCount;
      {
        x: r * Math.cos(angle), y: r * Math.sin(angle)
      };
    }];
  }

  /** Locating pin position on the pitch circle, half a bolt spacing from the first bolt. */
  public function pinPoint():{x:Float, y:Float} {
    final r = boltCircleDiameter / 2, angle = Math.PI / boltCount;
    return {x: r * Math.cos(angle), y: r * Math.sin(angle)};
  }

  /** Connector +X points from the flange centre toward its locating pin. */
  public function pinAlignedFrame(z:Float):AssemblyFrame return AssemblyFrames.compose(AssemblyFrames.axial(0, 0, z),
    AssemblyFrames.turnY(Math.PI / boltCount));

  override public function hasGeometry():Bool return true;

  /** The flange disc behind its face and the pilot boss ahead of it; the preview drills the pin and the bolt clearances. */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.label(b.unionAll([
      b.label(b.cylinderZ(flangeDiameter / 2, -thickness, 0), "Flange"),
      b.label(b.cylinderZ(pilotDiameter / 2, 0,
        pilotHeight), "Pilot")
    ]), "Flange and pilot");
    if (detail == Envelope) return body;
    final pin = pinPoint();
    final back = AssemblyFrames.translation(0, 0, -thickness);
    final holes:Array<materia.cad.parametric.HoleSpec> = [{
      frame: back,
      x: pin.x,
      y: pin.y,
      diameter: pinDiameter,
      depth: thickness,
      through: true,
      kind: Dowel,
      name: "pin"
    }];
    for (hole in materia.machine.component.MountingHoles.clearance(boltPattern(),
      mountScrewPart(10).clearanceDiameter(Medium), thickness)) {
      holes.push({
        frame: back,
        x: hole.x,
        y: hole.y,
        diameter: hole.diameter,
        depth: hole.depth,
        through: hole.through,
        kind: hole.kind,
        fit: hole.fit,
        name: hole.name,
        nominal: hole.nominal,
        recess: hole.recess
      });
    }
    return b.label(b.holes(body, holes), "Pin and bolts");
  }

  /** Screw that fits the flange's bolt circle. */
  public function mountScrewPart(length:Float):SocketHeadCapScrew return SocketHeadCapScrew.metric(mountScrew, length);

  /** Depth of the pilot recess `mountingCutout` cuts: the pilot height plus `pilotClearance`. */
  public function pilotRecessDepth(pilotClearance:Float = 0.2):Float return pilotHeight + pilotClearance;

  /* Cutting tool for a part mated to `face`, in that part's frame (mating face at z=0, material
	 * toward +Z, `depth` deep): a blind pilot recess `pilotRecessDepth` deep and `pilotClearance`
	 * over the pilot diameter, plus bolt and pin clearance holes through `depth`. Every tool
	 * overshoots the mating face by 0.1, and the holes overshoot `depth` by 0.1, so no cut face is
	 * coplanar with the part's faces.
	 */
  /**
   * The holes of a part mated on the flange face (face at z = 0, material toward +Z) `depth` thick: the pilot's recess, the
   * pin's hole and the bolt clearances.
   */
  public function hostHoles(depth:Float, pilotClearance:Float = 0.2,
      fit:ClearanceFit = Medium):Array<materia.cad.parametric.HoleSpec> {
    if (!(depth > pilotRecessDepth(pilotClearance)))
      throw "Robot flange mounting cutout must be deeper than the pilot recess";
    final pin = pinPoint();
    final holes:Array<materia.cad.parametric.HoleSpec> = [
      materia.machine.component.MountingHoles.bore("pilot", pilotDiameter + pilotClearance,
        pilotRecessDepth(pilotClearance),
        false),
      {
        frame: AssemblyFrames.identity(),
        x: pin.x,
        y: pin.y,
        diameter: pinDiameter + pilotClearance,
        depth: depth,
        through: true,
        kind: Dowel,
        name: "pin"
      }
    ];
    return holes.concat(materia.machine.component.MountingHoles.clearance(boltPattern(),
      mountScrewPart(10).clearanceDiameter(fit), depth));
  }

  /** The host holes' tools as one owned solid; the caller closes it. */
  public function mountingCutout(depth:Float, pilotClearance:Float = 0.2, fit:ClearanceFit = Medium):Part
    return materia.machine.component.MountingHoles.tool(hostHoles(depth, pilotClearance, fit));

  static function row(pitchCircle:Float,
      boltCount:Int, screw:String, pilotDiameter:Float, pinDiameter:Float):RobotFlangeSpec return {
        pitchCircle: pitchCircle,
        boltCount: boltCount,
        screw: screw,
        pilotDiameter: pilotDiameter,
        pinDiameter: pinDiameter
      };

  override public function toolSpecs():Array<ToolSpec> return [ToolSpec("mountingCutout",
    [
      ComponentRecipeSupport.toolDepth(pilotRecessDepth() + 1),
      ComponentRecipeSupport.length("pilotClearance", 0.2),
      ComponentRecipeSupport.choice("fit", ["Fine", "Medium", "Coarse"], "Medium")
    ])];

  override function buildTool(name:String, values:ComponentValues):Part {
    if (name == "mountingCutout") {
      return mountingCutout(values.number("depth"),
        values.number("pilotClearance"),
        materia.machine.standard.ClearanceFit.ClearanceFitTools.fromToken(values.token("fit")));
    }
    return super.buildTool(name, values);
  }

  private static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.robotics.robot-flange",
      [ComponentRecipeSupport.length("pitchCircleDiameter", 40), ComponentRecipeSupport.count("boltCount", 4)],
      v -> RobotFlange(v.number("pitchCircleDiameter"), v.integer("boltCount"))).numbered(v -> {
        final spec = catalog().get(Dimension.format(v.number("pitchCircleDiameter")));
        final count = v.integer("boltCount");
        final size = '${Dimension.format(spec.pitchCircle)}-$count-${spec.screw}';
        return count == spec.boltCount ? 'ISO9409-STYLE-$size' : 'FLANGE-$size';
      }).procured(_ -> Make("CNC machining")).requiring(v -> {
      final spec = catalog().get(Dimension.format(v.number("pitchCircleDiameter")));
      return [
        materia.machine.component.Procurement.ProcurementCodec.requirement("pitchCircleDiameter", "mm", null, null,
          spec.pitchCircle),
        materia.machine.component.Procurement.ProcurementCodec.requirement("boltCount", "1", null, null,
          v.integer("boltCount")),
        materia.machine.component.Procurement.ProcurementCodec.requirement("pilotDiameter", "mm", null, null,
          spec.pilotDiameter),
        materia.machine.component.Procurement.ProcurementCodec.requirement("pinDiameter", "mm", null, null,
          spec.pinDiameter),
        materia.machine.component.Procurement.ProcurementCodec.choice("mountScrew", spec.screw)
      ];
    }));
  }

  override public function componentType():Null<ComponentType> return isExactly(RobotFlange) ? recipeType() : null;

  override public function values():ComponentValues {
    return ComponentValues().setNumber("pitchCircleDiameter", this.spec.pitchCircle).setInteger("boltCount",
      this.boltCount).setToken("material",
      materialSpec());
  }

}
