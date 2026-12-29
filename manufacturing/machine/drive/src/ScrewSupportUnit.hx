package materia.machine.motion;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.InertiaTensor;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.motion.ScrewSupportCatalog.ScrewSupportRow;
import materia.machine.motion.ScrewSupportCatalog.ScrewSupportSource;
import std.thread.Once;

/**
 * A ball-screw end support with its bearing and hardware: fixed (BK, FK, a preloaded angular-contact pair) or
 * floating (BF, EF, FF). One recipe for every designation in `ScrewSupportCatalog`, whose rows list the makers that
 * publish it (Vallder, HZMotion). It is drawn `nominal` (from the row) or from one maker's pinned CAD (`vallder`,
 * `hzmotion`); the drawing changes neither the part number nor the mass, which is the first published weight. Frame:
 * the shaft runs along +Z through the origin; foot supports stand on their base at y = -shaftHeight, centred on
 * z = 0; flange supports have their mounting flange from z = 0 to its thickness.
 */
class ScrewSupportUnit extends MachineComponent {
  public static inline final NOMINAL = "nominal";

  public final spec:ScrewSupportRow;
  /** `NOMINAL` or a maker whose CAD draws it, lower case. */
  public final drawing:String;
  public final fixed:Bool;
  public final boreDiameter:Float;
  public final support:ScrewSupport;
  public final width:Float;
  public final height:Float;
  public final length:Float;
  public final bearing:String;

  public static function model(model:String,
      drawing:String = NOMINAL):ScrewSupportUnit return ScrewSupportUnit(model,
    drawing);

  public static function bk12():ScrewSupportUnit return model("BK12");
  public static function bf12():ScrewSupportUnit return model("BF12");

  /**
   * The foot-mounted support sized for a ball screw of nominal `screwDiameter`, by the usual pairing of screw and
   * journal (Vallder's standard ends): SFU12 on BK10/BF10, SFU16 on BK12/BF12, SFU20 on BK15/BF15, SFU25 on BK17/BF17,
   * SFU32 on BK25/BF25.
   */
  public static function forScrew(screwDiameter:Float, fixed:Bool, drawing:String = NOMINAL):ScrewSupportUnit {
    final size = switch Math.round(screwDiameter) {
      case 12:
        "10";
      case 16:
        "12";
      case 20:
        "15";
      case 25:
        "17";
      case 32:
        "25";
      case _:
        throw 'No BK/BF support pairs with a ${screwDiameter} mm screw';
    };
    return model((fixed ? "BK" : "BF") + size, drawing);
  }

  /** The drawings a row offers: nominal, and each maker with pinned CAD. */
  public static function drawings(model:String):Array<String> return [NOMINAL]
    .concat([for (source in ScrewSupportCatalog.get(model).sources) if (source.cadSha256
    != null) source.maker.toLowerCase()]);

  function new(model:String, drawing:String) {
    final s = ScrewSupportCatalog.get(model);
    if (!drawings(model).contains(drawing)) throw 'No "$drawing" drawing of screw support $model';
    fixed = model.startsWith("BK") || model.startsWith("FK");
    super(model,
      '${fixed ? "Fixed" : "Floating"} screw support $model, ${materia.machine.component.Dimension.format(s.bore)} mm journal, ${s.bearing}',
      "steel");
    spec = s;
    this.drawing = drawing;
    boreDiameter = s.bore;
    support = fixed ? Fixed : Simple;
    width = s.width;
    height = s.height;
    length = s.length;
    bearing = s.bearing;
    if (s.sources.length > 0) {
      addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
        .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
        .setToken("source", s.sources[0].reference)));
    }
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaft", Axis, AssemblyFrames.axial(0, 0, 0));
    final vallder = sourceOf("Vallder");
    if (vallder != null && vallder.cadSha256 != null) {
      for (datum in VallderSupportSeats.datums(model, vallder.cadSha256)) {
        addConnector(datum.name,
          Axis,
          AssemblyFrames.axial(0, 0, datum.z));
      }
    }
    if (s.base) {
      addConnector("base", Mount, AssemblyFrames.translation(0, -s.shaftHeight, 0));
      // The face it bolts down by: +Y (a connector's axis) down out of the foot.
      addConnector("mount", Mount, AssemblyFrames.alongY(0, -s.shaftHeight, 0, 0, -1, 0));
    } else {
      addConnector("flangeBack", Mount, AssemblyFrames.axial(0, 0, 0));
      addConnector("flangeFront", Mount, AssemblyFrames.axial(0, 0, s.height));
    }
    var index = 1;
    for (p in mountingPositions()) {
      addConnector('mount${index++}',
        Mount,
        s.base ? AssemblyFrames.alongY(p.x, -s.shaftHeight, p.z, 0, 1, 0) : AssemblyFrames.axial(p.x, p.y, s.height));
    }
    final weighed = [for (source in s.sources) if (source.massKg != null) source];
    if (weighed.length > 0) {
      final box = envelopeBox();
      final kg:Float = weighed[0].massKg ?? 0;
      final dx = box.max.x - box.min.x;
      final dy = box.max.y - box.min.y;
      final dz = box.max.z - box.min.z;
      declareMass(kg,
        Vector((box.min.x + box.max.x) / 2, (box.min.y + box.max.y) / 2, (box.min.z + box.max.z) / 2),
        InertiaTensor(kg * (dy * dy + dz * dz) / 12,
        0,
        0,
        kg * (dx * dx + dz * dz) / 12,
        0,
        kg * (dx * dx + dy * dy) / 12));
    }
  }

  /** No maker publishes a weight: its nominal drawing in steel stands in. */
  override public function massGeometry():Null<Part> {
    if (drawing == NOMINAL) return null;
    return materia.machine.component.PartRecordings
      .solid(materia.cad.parametric.recording.DocumentBuilder.build(b -> b.output(spec.base ? footDrawing(b)
      : flangeDrawing(b))));
  }

  public function sourceOf(maker:String):Null<ScrewSupportSource> {
    for (source in spec.sources) {
      if (source.maker == maker) return source;
    }
    return null;
  }

  /** The source this instance is drawn from, or the purchase source for the nominal drawing. */
  function drawingSource():ScrewSupportSource {
    for (source in spec.sources) {
      if (source.maker.toLowerCase() == drawing) return source;
    }
    return spec.sources[0];
  }

  /**
   * The support frame's pose in the foot frame some drawings use (base at y = 0, front face at z = 0): compose a
   * foot-frame placement with it to place this part.
   */
  public function supportInFootFrame():AssemblyFrame return spec.base ? AssemblyFrames.translation(0,
    spec.shaftHeight,
    spec.length / 2) : AssemblyFrames.identity();

  /** Bolt axes in the foot frame (base at y = 0, front face at z = 0). */
  public function footHoles():Array<{x:Float, z:Float, diameter:Float}> return [for (p in mountingPositions()) {
    x: p.x, z: p.z + spec.length / 2, diameter: drawingSource().holeDiameter
  }];

  /** Height of the bolt counterbore seats above the base: measured on the drawn maker's CAD where reviewed. */
  public function boltSeatY():Float {
    final drawn = drawingSource();
    if (drawn.boltSeat != null) return drawn.boltSeat;
    for (source in spec.sources) {
      if (source.boltSeat != null) return source.boltSeat;
    }
    return spec.shaftHeight * 0.55 * 0.55;
  }

  /** Where a DIN 471 retaining ring holds the bearing on the journal (support frame z), where reviewed. */
  public function ringSeatZ():Null<Float> {
    final drawn = drawingSource();
    if (drawn.ringSeatZ != null) return drawn.ringSeatZ;
    for (source in spec.sources) {
      if (source.ringSeatZ != null) return source.ringSeatZ;
    }
    return null;
  }

  /** Bolt axes: on the foot (x across, z along) or round the flange's pitch circle. */
  public function mountingPositions():Array<Vector> {
    final s = spec;
    if (s.base) {
      return [for (x in [-s.pitch / 2, s.pitch / 2]) for (z in (s.longitudinalPitch == 0 ? [0.0] : [
        -s.longitudinalPitch / 2,
        s.longitudinalPitch / 2
      ])) Vector(x,
        0,
        z)];
    }
    final offset = s.pitch / Math.sqrt(8);
    return [for (x in [-offset, offset]) for (y in [-offset, offset]) Vector(x, y, 0)];
  }

  /** Assumed catalogue-typical axial rigidity of the preloaded fixed pair, N/mm; floating supports carry no axial load. */
  public function axialStiffness():Null<Float> return fixed ? LeadScrew.SUPPORT_BEARING_STIFFNESS : null;

  /** The seat a footed support's bolts tap into: its base plane, a shaft height below the support's axis. */
  override public function mountingFace():Null<materia.machine.component.MountingFace> {
    if (!spec.base) return null;
    final size = screwSize;
    final diameter = size == null
      ? drawingSource().holeDiameter : materia.machine.standard.SocketHeadCapScrew.catalog().get(size).clearanceMedium;
    return materia.machine.component.MountingFace.tappedFoot([for (p in mountingPositions()) {
      x: p.x,
      z: p.z,
      diameter: diameter
    }], -spec.shaftHeight);
  }

  /**
   * Whether the foot is bolted down by derivation (`fasteningFaces`). A machine that stands a support on something it cannot tap
   * (a shim) sets it false for that instance, and the support's fasteners are then not derived.
   */
  public var footBolted = true;
  /** External packing included in the clamp grip; the bought support geometry is unchanged. */
  public var footSpacer:Float = 0;

  /**
   * The screw size a machine bolts the foot with when it chooses a smaller one than the largest the maker's hole passes
   * (`SocketHeadCapScrew.takenByHole`): a bracket too short for the edge distance of the larger screw takes the smaller.
   */
  public var screwSize:Null<String> = null;

  /**
   * The foot's bolted face: clearance holes of the maker's hole diameter, the screws bearing on the counterbore seat
   * `boltSeatY()` above the base (measured on the maker's CAD where reviewed, else assumed), in the row's counterbore. The
   * counterbore's depth is not published: it is assumed as deep as the screw's head, flush. The screw is the one the hole
   * passes (`SocketHeadCapScrew.takenByHole`). Frame: on the base plane, +Z up into the foot.
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    if (!spec.base || !footBolted) return [];
    final hole = drawingSource().holeDiameter;
    final size = screwSize;
    final screw = size == null ? materia.machine.standard.SocketHeadCapScrew.takenByHole(hole)
      : materia.machine.standard.SocketHeadCapScrew.catalog().get(size);
    if (screw == null) throw 'No catalogue screw passes the ${hole} mm foot holes of $designation';
    return [materia.machine.component.BoltedFace.clamped(
      "foot",
      materia.machine.component.BoltedFace.frameOf({x: 0, y: -spec.shaftHeight - footSpacer, z: 0}, {x: 0, y: 1, z: 0},
        {
          x: 1,
          y: 0,
          z: 0
        }),
      // The face's y axis runs along -Z of the support.
      [for (p in mountingPositions()) {x: p.x, y: -p.z}],
      hole,
      boltSeatY() + footSpacer,
      {size: screw.size, recess: {diameter: spec.counterbore, depth: screw.headHeight}}
    )];
  }

  /**
   * Whether the machine locates the foot with two dowels, reamed through the foot and the seat at assembly once the support is aligned
   * to the nut (`SupportedScrewDrive.seatHoles`). The foot is a maker's part: its bores are not modelled, only declared (`pinnedFaces`).
   */
  public var footPinned = false;

  /**
   * The two dowels of a pinned foot, on the line between its two farthest bolts, `SupportedScrewDrive.DOWEL_INBOARD` inboard of each (the
   * rule `SupportedScrewDrive.seatHoles` uses for the seat), in the foot face's frame; the bore runs to the bolt seat.
   */
  override public function pinnedFaces():Array<materia.machine.component.BoltedFace.PinnedFace> {
    if (!spec.base || !footBolted || !footPinned) return [];
    final holes = [for (p in SupportedScrewDrive.dowelPoints([for (p in mountingPositions()) {x: p.x, y: 0.0, z: p.z}],
      SupportedScrewDrive.footDowelInset(drawingSource().holeDiameter, footSpacer))) {
        x: p.x,
        y: -p.z
      }];
    if (holes.length == 0) return [];
    return [materia.machine.component.BoltedFace.PinnedFace("foot-pins", materia.machine.component.BoltedFace.frameOf({
      x: 0,
      y: -spec.shaftHeight - footSpacer,
      z: 0
    },
      {x: 0, y: 1, z: 0}, {x: 1, y: 0, z: 0}), holes, SupportedScrewDrive.DOWEL_DIAMETER,
      (footSpacer > 0 ? 6 : boltSeatY()) + footSpacer, {drawn: true})];
  }

  override public function carriesJournal():Bool return true;

  override public function hasGeometry():Bool return true;

  /**
   * The nominal drawing (a foot support or a flange support), or the drawn maker's pinned model placed in the support frame.
   * For nominal drawings the envelope is the table's box; for a maker's pinned model the envelope encloses the complete placed
   * supplier assembly (including locknuts and seals) as one conservative solid.
   */
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    if (detail == Envelope) {
      if (drawing == NOMINAL) {
        final e = envelopeBox();
        return b.label(b.boxBetween(e.min.x, e.max.x, e.min.y, e.max.y, e.min.z, e.max.z), "Envelope");
      }
      final preview = geometry(Preview);
      defer preview.close();
      final bounds = preview.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      final feature = b.label(b.boxBetween(lo.get_x(), hi.get_x(), lo.get_y(), hi.get_y(), lo.get_z(), hi.get_z()),
        "Envelope");
      return feature;
    }
    if (drawing == NOMINAL) return spec.base ? footDrawing(b) : flangeDrawing(b);
    final source = drawingSource();
    final pose = source.cadPose;
    final sha = source.cadSha256;
    if (pose == null || sha == null) throw '${spec.model} from ${source.maker} has no pinned model';
    final model = b.label(b.pinnedAsset(source.cadLibrary == "hzmotion" ? "hzmotion" : "vallder", sha,
      source.unitSolids ?? 0), "Maker's model");
    return b.label(b.placeFrame(model, pose), "In the support frame");
  }

  override public function geometryFidelity():materia.machine.component.GeometryFidelity
    return drawing == NOMINAL ? super.geometryFidelity() : materia.machine.component.GeometryFidelity.Supplier;

  /** The table's envelope: the foot block, or the square flange and the boss behind it. */
  function envelopeBox():{min:Vector, max:Vector} {
    final s = spec;
    return s.base ? {
      min: Vector(-s.width / 2, -s.shaftHeight, -s.length / 2), max: Vector(s.width / 2,
        s.height - s.shaftHeight,
        s.length / 2)
    }
      : {min: Vector(-s.width / 2, -s.width / 2, 0), max: Vector(s.width / 2, s.width / 2, s.length)};
  }

  /**
   * A foot support: one section along the screw, a full-width foot up to the shaft and a narrower chamfered housing above it;
   * the bore, and counterbored bolts down through the foot.
   */
  function footDrawing(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature {
    final s = spec;
    final foot = -s.shaftHeight + s.shaftHeight * 0.55;
    final upper = s.width * 0.58 / 2;
    final top = s.height - s.shaftHeight;
    final c = upper * 0.24;
    final half = s.width / 2;
    final body = b.label(materia.cad.parametric.recording.Outline(-half, -s.shaftHeight).to("base", half,
      -s.shaftHeight)
      .to("foot-right", half, foot).to("ledge-right", upper, foot).to("housing-right", upper,
      top - c).to("chamfer-right", upper - c, top)
      .to("top", -upper + c, top).to("chamfer-left", -upper, top - c).to("housing-left", -upper, foot).to("ledge-left",
      -half, foot)
      .close("foot-left").extruded(b, materia.cad.modeling.Plane(Vector(0, 0, -s.length / 2), Vector.X(),
      Vector.Z()), s.length), "Foot and housing");
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderAlong(Vector(0, 0, 0), Vector.Z(), s.bore / 2,
      -s.length / 2 - 0.1, s.length / 2 + 0.1)];
    final labels = ["bore"];
    for (k => p in mountingPositions()) {
      final at = Vector(p.x, 0, p.z);
      tools.push(b.cylinderAlong(at, Vector.Y(), s.sources[0].holeDiameter / 2, -s.shaftHeight - 0.1, foot + 0.1));
      labels.push('bolt ${k + 1}');
      tools.push(b.cylinderAlong(at, Vector.Y(), Math.min(s.counterbore, s.length * 0.45) / 2,
        -s.shaftHeight + s.shaftHeight * 0.55 * 0.55, foot + 0.1));
      labels.push('counterbore ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Bore and bolts");
  }

  /** A flange support: the square flange with chamfered corners and its bolt holes, a round boss behind, the bore. */
  function flangeDrawing(b:materia.cad.parametric.recording.DocumentBuilder):materia.cad.parametric.Feature {
    final s = spec;
    final half = s.width / 2;
    final c = half * 0.25;
    final boss = Math.min(s.width * 0.8, s.pitch - s.sources[0].holeDiameter) / 2;
    final flange = b.label(materia.cad.parametric.recording.Outline(-half + c, -half).to("south", half - c,
      -half).to("south-east", half, -half + c)
      .to("east", half, half - c).to("north-east", half - c, half).to("north", -half + c, half).to("north-west", -half,
      half - c)
      .to("west", -half, -half + c).close("south-west").extruded(b,
      materia.cad.modeling.Plane(Vector(0, 0, 0), Vector.X(), Vector.Z()), s.height),
      "Flange");
    final up = Vector.Z();
    final axis = Vector(0, 0, 0);
    final body = b.label(b.unionAll([flange, b.label(b.cylinderAlong(axis, up, boss, 0, s.length), "Boss")]),
      "Flange and boss");
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderAlong(axis, up, s.bore / 2, -0.1, s.length + 0.1)];
    final labels = ["bore"];
    for (k => p in mountingPositions()) {
      tools.push(b.cylinderAlong(Vector(p.x, p.y, 0), up, s.sources[0].holeDiameter / 2, -0.1, s.height + 0.1));
      labels.push('bolt ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Bore and bolts");
  }

  static final supportRecipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return supportRecipe.get(() -> ComponentType("machinekit.motion.screw-support-unit",
      [
        ComponentRecipeSupport.choice("model", ScrewSupportCatalog.models(), "BK12"),
        ComponentRecipeSupport.choice("geometry", [NOMINAL, "vallder", "hzmotion"], NOMINAL),
        ComponentRecipeSupport.flag("footPinned", false),
        ComponentRecipeSupport.length("footSpacer", 0),
        ComponentRecipeSupport.flag("footBolted", true),
        ComponentRecipeSupport.text("screwSize", "auto")
      ],
      v -> {
        final support = ScrewSupportUnit(v.token("model"), v.token("geometry")) {
          footPinned = v.boolean("footPinned"),
          footSpacer = v.number("footSpacer"),
          footBolted = v.boolean("footBolted")
        };
        final size = v.token("screwSize");
        support.screwSize = size == "auto" ? null : size;
        return support;
      },
        true, {bomExcludedInputs: ["geometry", "footSpacer"]}).numbered(v -> v.token("model")).procured(_ -> Buy(null,
        null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return ComponentValues().setToken("model",
    spec.model).setToken("geometry",
    drawing).setToken("material",
    materialSpec()).setBoolean("footPinned", footPinned).setNumber("footSpacer", footSpacer).setBoolean("footBolted",
    footBolted).setToken("screwSize", screwSize ?? "auto");
}
