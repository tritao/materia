package machinekit.motion;

import cadkit.InertiaTensor;
import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import machinekit.catalog.SupplierLibraries;
import machinekit.component.SupplierCadComponent;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValues;
import machinekit.component.MachineComponent;
import machinekit.component.Solids;
import machinekit.motion.ScrewSupportCatalog.ScrewSupportRow;
import machinekit.motion.ScrewSupportCatalog.ScrewSupportSource;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.assembly.AssemblyFrames;

/**
 * A ball-screw end support with its bearing and hardware: fixed (BK, FK, a preloaded angular-contact pair) or
 * floating (BF, EF, FF). One recipe for every designation in `ScrewSupportCatalog`, whose rows list the makers that
 * publish it (Vallder, HZMotion). It is drawn `nominal` (from the row) or from one maker's pinned CAD (`vallder`,
 * `hzmotion`); the drawing changes neither the part number nor the mass, which is the first published weight. Frame:
 * the shaft runs along +Z through the origin; foot supports stand on their base at y = -shaftHeight, centred on
 * z = 0; flange supports have their mounting flange from z = 0 to its thickness.
 */
class ScrewSupportUnit extends MachineComponent {
  public static inline var NOMINAL = "nominal";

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

  public static function model(model:String, drawing:String = NOMINAL):ScrewSupportUnit return new ScrewSupportUnit(
    model,
    drawing
  );

  public static function bk12():ScrewSupportUnit return model("BK12");
  public static function bf12():ScrewSupportUnit return model("BF12");

  /**
	 * The foot-mounted support sized for a ball screw of nominal `screwDiameter`, by the usual pairing of screw and
	 * journal (Vallder's standard ends): SFU12 on BK10/BF10, SFU16 on BK12/BF12, SFU20 on BK15/BF15, SFU25 on BK17/BF17,
	 * SFU32 on BK25/BF25.
	 */
  public static function forScrew(screwDiameter:Float, fixed:Bool, drawing:String = NOMINAL):ScrewSupportUnit {
    var size = switch Math.round(screwDiameter) {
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
  public static function drawings(model:String):Array<String
    > return [NOMINAL].concat([for (source in ScrewSupportCatalog.get(model).sources) if (source.cadSha256
    != null) source.maker.toLowerCase()]);

  function new(model:String, drawing:String) {
    var s = ScrewSupportCatalog.get(model);
    if (drawings(model).indexOf(drawing) < 0) throw 'No "$drawing" drawing of screw support $model';
    fixed = StringTools.startsWith(model, "BK") || StringTools.startsWith(model, "FK");
    super(
      model,
      '${fixed ? "Fixed" : "Floating"} screw support $model, ${machinekit.component.Dimension.format(s.bore)} mm journal, ${s.bearing}',
      "steel"
    );
    if (s.sources.length > 0) addFacet(new machinekit.component.EngineeringMetadata(new ComponentValues()
      .setToken("ratingsBasis", "Catalog").setToken("errorsBasis", "Assumed")
      .setToken("source", s.sources[0].reference)));
    spec = s;
    this.drawing = drawing;
    boreDiameter = s.bore;
    support = fixed ? Fixed : Simple;
    width = s.width;
    height = s.height;
    length = s.length;
    bearing = s.bearing;
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("shaft", Axis, AssemblyFrames.axial(0, 0, 0));
    var vallder = sourceOf("Vallder");
    if (vallder != null) for (datum in Vallder15SupportSeats.datums(model, vallder.cadSha256)) addConnector(
      datum.name,
      Axis,
      AssemblyFrames.axial(0, 0, datum.z)
    );
    if (s.base) {
      addConnector("base", Mount, AssemblyFrames.translation(0, -s.shaftHeight, 0));
      // The face it bolts down by: +Y (a connector's axis) down out of the foot.
      addConnector("mount", Mount, AssemblyFrames.alongY(0, -s.shaftHeight, 0, 0, -1, 0));
    } else {
      addConnector("flangeBack", Mount, AssemblyFrames.axial(0, 0, 0));
      addConnector("flangeFront", Mount, AssemblyFrames.axial(0, 0, s.height));
    }
    var index = 1;
    for (p in mountingPositions()) addConnector(
      'mount${index++}',
      Mount,
      s.base ? AssemblyFrames.alongY(p.x, -s.shaftHeight, p.z, 0, 1, 0) : AssemblyFrames.axial(p.x, p.y, s.height)
    );
    var weighed = [for (source in s.sources) if (source.massKg != null) source];
    if (weighed.length > 0) {
      var box = envelopeBox(), kg:Float = weighed[0].massKg ?? 0;
      var dx = box.max.x - box.min.x, dy = box.max.y - box.min.y, dz = box.max.z - box.min.z;
      declareMass(
        kg,
        new Vector((box.min.x + box.max.x) / 2, (box.min.y + box.max.y) / 2, (box.min.z + box.max.z) / 2),
        new InertiaTensor(
          kg * (dy * dy + dz * dz) / 12,
          0,
          0,
          kg * (dx * dx + dz * dz) / 12,
          0,
          kg * (dx * dx + dy * dy) / 12
        )
      );
    }
  }

  /** No maker publishes a weight: its nominal drawing in steel stands in. */
  override public function massGeometry():Null<Part> {
    if (drawing == NOMINAL) return null;
    return machinekit.component.PartRecordings.solid(cadkit.parametric.recording.DocumentBuilder.build(b -> b.output(spec.base ? footDrawing(b)
      : flangeDrawing(b))));
  }

  public function sourceOf(maker:String):Null<ScrewSupportSource> {
    for (source in spec.sources) if (source.maker == maker) return source;
    return null;
  }

  /** The source this instance is drawn from, or the purchase source for the nominal drawing. */
  function drawingSource():ScrewSupportSource {
    for (source in spec.sources) if (source.maker.toLowerCase() == drawing) return source;
    return spec.sources[0];
  }

  /**
	 * The support frame's pose in the foot frame some drawings use (base at y = 0, front face at z = 0): compose a
	 * foot-frame placement with it to place this part.
	 */
  public function supportInFootFrame():AssemblyFrame return spec.base ? AssemblyFrames.translation(
    0,
    spec.shaftHeight,
    spec.length / 2
  ) : AssemblyFrames.identity();

  /** Bolt axes in the foot frame (base at y = 0, front face at z = 0). */
  public function footHoles():Array<{x:Float, z:Float, diameter:Float}> return [for (p in mountingPositions()) {
    x:p.x, z:p.z + spec.length / 2, diameter:drawingSource().holeDiameter
  }
  ];

  /** Height of the bolt counterbore seats above the base: measured on the drawn maker's CAD where reviewed. */
  public function boltSeatY():Float {
    var drawn = drawingSource();
    if (drawn.boltSeat != null) return drawn.boltSeat;
    for (source in spec.sources) if (source.boltSeat != null) return source.boltSeat;
    return spec.shaftHeight * 0.55 * 0.55;
  }

  /** Where a DIN 471 retaining ring holds the bearing on the journal (support frame z), where reviewed. */
  public function ringSeatZ():Null<Float> {
    var drawn = drawingSource();
    if (drawn.ringSeatZ != null) return drawn.ringSeatZ;
    for (source in spec.sources) if (source.ringSeatZ != null) return source.ringSeatZ;
    return null;
  }

  /** Bolt axes: on the foot (x across, z along) or round the flange's pitch circle. */
  public function mountingPositions():Array<Vector> {
    var s = spec;
    if (s.base) return [for (x in [-s.pitch / 2, s.pitch / 2]) for (z in (s.longitudinalPitch == 0 ? [0.0] : [
      -s.longitudinalPitch / 2,
      s.longitudinalPitch / 2
    ])) new Vector(
      x,
      0,
      z
    )];
    var offset = s.pitch / Math.sqrt(8);
    return [for (x in [-offset, offset]) for (y in [-offset, offset]) new Vector(x, y, 0)];
  }

  /** Assumed catalogue-typical axial rigidity of the preloaded fixed pair, N/mm; floating supports carry no axial load. */
  public function axialStiffness():Null<Float> return fixed ? LeadScrew.SUPPORT_BEARING_STIFFNESS : null;

  /** The seat a footed support's bolts tap into: its base plane, a shaft height below the support's axis. */
  override public function mountingFace():Null<machinekit.component.MountingFace> return spec.base ? machinekit.component.MountingFace
    .tappedFoot([for (p in mountingPositions()) {x: p.x, z: p.z, diameter: screwSize == null ? drawingSource().holeDiameter : machinekit.standard.SocketHeadCapScrew.catalog().get(screwSize).clearanceMedium}], -spec.shaftHeight) : null;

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
  override public function fasteningFaces():Array<machinekit.component.BoltedFace> {
    if (!spec.base || !footBolted) return [];
    var hole = drawingSource().holeDiameter;
    var screw = screwSize == null ? machinekit.standard.SocketHeadCapScrew.takenByHole(hole) : machinekit.standard.SocketHeadCapScrew.catalog().get(screwSize);
    if (screw == null) throw 'No catalogue screw passes the ${hole} mm foot holes of $designation';
    return [machinekit.component.BoltedFace.clamped(
      "foot",
      machinekit.component.BoltedFace.frameOf({x: 0, y: -spec.shaftHeight-footSpacer, z: 0}, {x: 0, y: 1, z: 0}, {x: 1, y: 0, z: 0}),
      // The face's y axis runs along -Z of the support.
      [for (p in mountingPositions()) {x: p.x, y: -p.z}],
      hole,
      boltSeatY()+footSpacer,
      screw.size,
      {diameter: spec.counterbore, depth: screw.headHeight}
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
  override public function pinnedFaces():Array<machinekit.component.BoltedFace.PinnedFace> {
    if (!spec.base || !footBolted || !footPinned) return [];
    var holes = [for (p in SupportedScrewDrive.dowelPoints([for (p in mountingPositions()) {x: p.x, y: 0.0, z: p.z}],SupportedScrewDrive.footDowelInset(drawingSource().holeDiameter,footSpacer))) {x: p.x, y: -p.z}];
    if (holes.length == 0) return [];
    return [new machinekit.component.BoltedFace.PinnedFace("foot-pins", machinekit.component.BoltedFace.frameOf({x: 0, y: -spec.shaftHeight-footSpacer, z: 0},
      {x: 0, y: 1, z: 0}, {x: 1, y: 0, z: 0}), holes, SupportedScrewDrive.DOWEL_DIAMETER, (footSpacer>0?6:boltSeatY())+footSpacer, false, true)];
  }

  override public function carriesJournal():Bool return true;

  override public function hasGeometry():Bool return true;

  /** The drawn maker's pinned CAD when one is chosen; otherwise the recorded nominal drawing. */
  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (drawing == NOMINAL) return super.geometry(detail);
    var exterior = supplierCad();
    if (detail != Envelope) return exterior;
    var b = exterior.shape.bounds(), lo = b.get_min(), hi = b.get_max();
    exterior.close();
    return box(lo.get_x(), hi.get_x(), lo.get_y(), hi.get_y(), lo.get_z(), hi.get_z());
  }

  /** The nominal drawing: a foot support or a flange support; the envelope is the table's box. A maker's CAD does not record. */
  override public function record(b:cadkit.parametric.recording.DocumentBuilder, detail:ComponentDetail):Null<cadkit.parametric.Feature> {
    if (drawing != NOMINAL) return null;
    machinekit.component.PartRecordings.recipeInputs(this, b);
    var e = envelopeBox();
    if (detail == Envelope) return b.label(b.boxBetween(e.min.x, e.max.x, e.min.y, e.max.y, e.min.z, e.max.z), "Envelope");
    return spec.base ? footDrawing(b) : flangeDrawing(b);
  }

  /** The table's envelope: the foot block, or the square flange and the boss behind it. */
  function envelopeBox(): {min: Vector, max: Vector} {
    var s = spec;
    return s.base ? {
      min:new Vector(-s.width / 2, -s.shaftHeight, -s.length / 2), max:new Vector(
        s.width / 2,
        s.height - s.shaftHeight,
        s.length / 2
      )
    }
    : {min: new Vector(-s.width / 2, -s.width / 2, 0), max: new Vector(s.width / 2, s.width / 2, s.length)};
  }

  /**
   * A foot support: one section along the screw, a full-width foot up to the shaft and a narrower chamfered housing above it;
   * the bore, and counterbored bolts down through the foot.
   */
  function footDrawing(b:cadkit.parametric.recording.DocumentBuilder):cadkit.parametric.Feature {
    var s = spec, foot = -s.shaftHeight + s.shaftHeight * 0.55, upper = s.width * 0.58 / 2, top = s.height - s.shaftHeight, c = upper * 0.24;
    var half = s.width / 2;
    var body = b.label(new cadkit.parametric.recording.Outline(-half, -s.shaftHeight).to("base", half, -s.shaftHeight)
      .to("foot-right", half, foot).to("ledge-right", upper, foot).to("housing-right", upper, top - c).to("chamfer-right", upper - c, top)
      .to("top", -upper + c, top).to("chamfer-left", -upper, top - c).to("housing-left", -upper, foot).to("ledge-left", -half, foot)
      .close("foot-left").extruded(b, new cadkit.modeling.Plane(new Vector(0, 0, -s.length / 2), Vector.X(), Vector.Z()), s.length), "Foot and housing");
    var tools:Array<cadkit.parametric.Feature> = [b.cylinderAlong(new Vector(0, 0, 0), Vector.Z(), s.bore / 2, -s.length / 2 - 0.1, s.length / 2 + 0.1)];
    var labels = ["bore"];
    for (k => p in mountingPositions()) {
      var at = new Vector(p.x, 0, p.z);
      tools.push(b.cylinderAlong(at, Vector.Y(), s.sources[0].holeDiameter / 2, -s.shaftHeight - 0.1, foot + 0.1));
      labels.push('bolt ${k + 1}');
      tools.push(b.cylinderAlong(at, Vector.Y(), Math.min(s.counterbore, s.length * 0.45) / 2, -s.shaftHeight + s.shaftHeight * 0.55 * 0.55, foot + 0.1));
      labels.push('counterbore ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Bore and bolts");
  }

  /** A flange support: the square flange with chamfered corners and its bolt holes, a round boss behind, the bore. */
  function flangeDrawing(b:cadkit.parametric.recording.DocumentBuilder):cadkit.parametric.Feature {
    var s = spec, half = s.width / 2, c = half * 0.25, boss = Math.min(s.width * 0.8, s.pitch - s.sources[0].holeDiameter) / 2;
    var flange = b.label(new cadkit.parametric.recording.Outline(-half + c, -half).to("south", half - c, -half).to("south-east", half, -half + c)
      .to("east", half, half - c).to("north-east", half - c, half).to("north", -half + c, half).to("north-west", -half, half - c)
      .to("west", -half, -half + c).close("south-west").extruded(b, new cadkit.modeling.Plane(new Vector(0, 0, 0), Vector.X(), Vector.Z()), s.height),
      "Flange");
    var up = Vector.Z(), axis = new Vector(0, 0, 0);
    var body = b.label(b.unionAll([flange, b.label(b.cylinderAlong(axis, up, boss, 0, s.length), "Boss")]), "Flange and boss");
    var tools:Array<cadkit.parametric.Feature> = [b.cylinderAlong(axis, up, s.bore / 2, -0.1, s.length + 0.1)];
    var labels = ["bore"];
    for (k => p in mountingPositions()) {
      tools.push(b.cylinderAlong(new Vector(p.x, p.y, 0), up, s.sources[0].holeDiameter / 2, -0.1, s.height + 0.1));
      labels.push('bolt ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Bore and bolts");
  }

  /** The drawn maker's pinned CAD, checked against its digest and placed in the support frame. The caller owns it. */
  function supplierCad():Part {
    var source = drawingSource(),
      library = source.cadLibrary == "hzmotion" ? SupplierLibraries.hzmotion() : SupplierLibraries.vallder();
    var imported = new SupplierCadComponent(
      SupplierLibraries.asset(library, source.cadSha256),
      source.cadSha256,
      designation,
      description
    );
    try {
      var raw = imported.geometry();
      imported.close();
      var unitSolids:Int = source.unitSolids ?? 0;
      if (unitSolids > 0) {
        var whole = raw;
        try {
          if (whole.solidCount() != unitSolids + 1) throw 'Pinned ${spec.model} CAD solid layout changed';
          raw = Solids.union([for (i in 0...unitSolids) new Part(whole.shape.subshape(CadKit.ShapeKind.Solid, i))]);
          whole.close();
        } catch (e:Dynamic) {
          whole.close();
          throw e;
        }
      }
      var placed = machinekit.assembly.PosedParts.moved(raw, source.cadPose);
      raw.close();
      return placed;
    } catch (e:Dynamic) {
      imported.close();
      throw e;
    }
  }

  static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):Part return Part.prism(
    [new Vector(x0, y0), new Vector(x1, y0), new Vector(x1, y1), new Vector(x0, y1)],
    z0,
    z1
  );

  static final supportRecipe = new machinekit.cache.Once<ComponentType>();

  public static function recipeType():ComponentType {
    return supportRecipe.get(() -> new ComponentType(
      "machinekit.motion.screw-support-unit",
      [
        ComponentRecipeSupport.choice("model", ScrewSupportCatalog.models(), "BK12"),
        ComponentRecipeSupport.choice("geometry", [NOMINAL, "vallder", "hzmotion"], NOMINAL),
        ComponentRecipeSupport.flag("footPinned",false),
        ComponentRecipeSupport.length("footSpacer",0),
        ComponentRecipeSupport.flag("footBolted",true),
        ComponentRecipeSupport.text("screwSize","auto")
      ],
      v -> {
        var support=new ScrewSupportUnit(v.token("model"),v.token("geometry"));
        support.footPinned=v.boolean("footPinned");support.footSpacer=v.number("footSpacer");support.footBolted=v.boolean("footBolted");
        var size=v.token("screwSize");support.screwSize=size=="auto"?null:size;return support;
      },
      true,
      false,
      ["geometry","footSpacer"]
    ).numbered(v -> v.token("model")).procured(_ -> Buy(null, null, null)));
  }

  override public function componentType():Null<ComponentType> return recipeType();

  override public function values():ComponentValues return new ComponentValues().setToken("model", spec.model).setToken(
    "geometry",
    drawing
  ).setToken(
    "material",
    materialSpec()
  ).setBoolean("footPinned",footPinned).setNumber("footSpacer",footSpacer).setBoolean("footBolted",footBolted).setToken("screwSize",screwSize==null?"auto":screwSize);
}
