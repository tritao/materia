package materia.machine.motion;

import materia.cad.parametric.HoleSpec.HoleKind;
import materia.cad.modeling.Part;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.HoleSpec;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.PrecisionErrors;
import materia.machine.motion.SealedScaleData.SealedScaleMounting;
import materia.machine.motion.SealedScaleData.SealedScaleSeries;
import materia.assembly.AssemblyDefinition.AssemblyEncoder;
import materia.assembly.AssemblyFrames;
import materia.machine.motion.PrecisionErrors.PrecisionError;
import std.thread.Once;

/**
 * One side of a sealed absolute glass scale (`SealedScaleData`): the `housing`, fixed to the machine frame, or the
 * reading `head`, fixed to the moving carriage, with a running gap between them and no contact. Unlike the exposed
 * tape (`LinearScale`) the glass sits inside the housing, so the pair is a bought, closed measuring system with
 * BiSS-C feedback; both sides implement `EncoderPart`, so wiring an encoder on a joint is unchanged.
 *
 * CAD frame (both parts share it): travel along +Z, Y from the free face (0) to the mounting face (the thickness) and X across the travel with 0 on the
 * housing's fixing-hole axis. The JFT-40's fixing holes and the head's mounting slots run through the thickness (STEP): the housing is bolted by its side
 * to a seat wall (a bar) and the head, level with it, stands beside it on the reading face's side (+X; `headSide` "-x" mirrors the pair, which is the same
 * hardware on the other side of the seat). The head is carried from the free side (-Y), its screws entering from the seat side beyond the bar's edge.
 * Housing: z=0 at its start end; connector `mount` (Face, +Y out of the mounting face), `axis` on the measuring line at the measuring start, `end1` and
 * `end2` the fixing holes, `air` the M5 purge port on `airPort`'s end. Head: z=0 at the reading finger's centre (the reading datum, ASSUMED: the maker gives
 * none); `mount` the carrier face (-Y out), `hole1` and `hole2` the slots, `axis` on the measuring line, `cable` the cable's end (leaves along -Z).
 * `airPort` ("start", "end", "none") draws the housing's purge fitting and its tube run, `cableBend` ("+x", "-x", "+y", "-y", "none", in the part frame)
 * the head's cable after its straight stub: the minimum bend radius (`SealedScaleData.CABLE_BEND_RADIUS`) and a straight run beyond it. Both are
 * installation choices and so do not change the part number.
 */
class SealedScalePart extends MachineComponent implements EncoderPart {
  public static inline final HOUSING = "housing";
  public static inline final HEAD = "head";

  public final variant:String;
  public final series:SealedScaleSeries;
  public final measuringLength:Float;
  public final mountingPlate:Bool;
  public final accuracy:Float;
  public final resolutionNm:Float;
  /** +1 when the head stands at +X of the housing, -1 mirrored. */
  public final side:Float;
  public final airPort:String;
  public final cableBend:String;
  /** Housing packing included in the bolt grip, not in the bought part geometry. */
  public final mountSpacer:Float;

  public static function parameters():Array<ComponentParameter> return [
    P.choice("variant", [HOUSING, HEAD], HOUSING),
    P.choice("series", ["JFT-40", "JFT-10"], "JFT-40"),
    P.length("measuringLength", 120),
    P.flag("mountingPlate", false),
    P.choice("accuracy", ["3", "5"], "3"),
    P.choice("resolution", ["2.5", "5", "10"], "5"),
    P.choice("interface", ["BiSS-C"], "BiSS-C"),
    P.choice("headSide", ["+x", "-x"], "+x"),
    P.choice("airPort", ["none", "start", "end"], "none"),
    P.choice("cableBend", ["none", "+x", "-x", "+y", "-y"], "none"),
    P.length("mountSpacer", 0)
  ];

  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    variant = v.token("variant");
    series = SealedScaleData.series(v.token("series"));
    measuringLength = v.number("measuringLength");
    mountingPlate = v.boolean("mountingPlate");
    accuracy = Float.parse(v.token("accuracy").trim()).unwrapOr(Float.NaN);
    resolutionNm = Float.parse(v.token("resolution").trim()).unwrapOr(Float.NaN);
    side = v.token("headSide") == "-x" ? -1.0 : 1.0;
    airPort = v.token("airPort");
    cableBend = v.token("cableBend");
    mountSpacer = v.number("mountSpacer");
    if (airPort != "none" && series.airThread == null) throw '${series.series} has no air port';
    var ok = false;
    for (ml in series.lengths) {
      if (Math.abs(ml - measuringLength) < 1e-9) ok = true;
    }
    if (!ok) throw '${series.series} has no ${measuringLength} mm measuring length; use SealedScaleData.standardLength';
    if (mountingPlate && series.overhangWithPlate == null) throw '${series.series} has no mounting plate';
    final from = series.plateRequiredFrom;
    if (!mountingPlate && from != null
      && measuringLength >= from) {
      throw '${series.series} needs the mounting plate from ML $from';
    }
    if (accuracy == 3
      && measuringLength > series.maxMlFor3um) {
      throw '${series.series} is +-3 um only up to ML ${series.maxMlFor3um}';
    }
    final tag =
      '${series.series}-ML${Dimension.format(measuringLength)}${mountingPlate ? "P" : ""}-A${Dimension.format(accuracy)}-R${Dimension.format(resolutionNm)}-BISSC';
    super(variant == HOUSING ? tag : tag + "-HEAD",
      if (variant == HOUSING)
      'Sealed absolute linear scale ${series.series}, ML ${Dimension.format(measuringLength)} mm, +-${Dimension.format(accuracy)} um, ${Dimension.format(resolutionNm)} nm, BiSS-C, housing'
      + (if (mountingPlate) " with mounting plate" else "")
      else 'Reading head of sealed scale ${series.series}, ML ${Dimension.format(measuringLength)} mm',
      "aluminium 6061",
      false,
      v);
    addFacet(EngineeringMetadata(ComponentValues().setToken("ratingsBasis", "Catalog")
      .setToken("errorsBasis", "Catalog").setToken("source", SealedScaleData.SOURCE)));
    addFacet(PrecisionErrors([
      PrecisionError("scaleAccuracy", accuracy, "um", Catalog),
      PrecisionError("thermalExpansion", thermalExpansion() * 1e6, "um/m/K", Catalog)
    ]));
    final t = series.housingThickness;
    if (variant == HOUSING) {
      final len = overallLength();
      declareMass(housingMass(),
        Vector(side * (readingFace() - series.housingWidth / 2), t / 2, len / 2));
      addConnector("mount", Face,
        AssemblyFrames.alongY(side * (readingFace() - series.housingWidth / 2), t, len / 2, 0, 1, 0));
      addConnector("axis", Axis,
        AssemblyFrames.axial(side * (readingFace() - series.readingDepth), t / 2, startOffset()));
      if (series.holeDiameter != null) {
        addConnector("end1", Mount, AssemblyFrames.alongY(0, t, endHole(), 0, 1, 0));
        addConnector("end2", Mount, AssemblyFrames.alongY(0, t, len - endHole(), 0, 1, 0));
      }
      if (airPort != "none") {
        final out = airPort == "start" ? -1.0 : 1.0;
        addConnector("air", Mount, AssemblyFrames.alongY(airX(), t / 2, airPort == "start" ? 0 : len, 0, 0, out));
      }
      addPort({name: "air", kind: Pneumatic, role: Consumer, iface: Unspecified, required: false});
    } else {
      declareMass(series.headMass, Vector(side * headCentreX(), t / 2, -series.headFingerOffset));
      addConnector("mount", Face, AssemblyFrames.alongY(side * headCentreX(), 0, 0, 0, -1, 0));
      addConnector("axis", Axis, AssemblyFrames.axial(side * (readingFace() - series.readingDepth), t / 2, 0));
      var hx = side * (headCentreX() - series.headWidth / 2 + series.headHoleHeight);
      if (series.headHoleDiameter == null) hx = side * headCentreX();
      addConnector("hole1", Mount, AssemblyFrames.alongY(hx, 0, holeZ(-1), 0, -1, 0));
      addConnector("hole2", Mount, AssemblyFrames.alongY(hx, 0, holeZ(1), 0, -1, 0));
      if (series.cableDiameter > 0) {
        addConnector("cable", Mount,
          AssemblyFrames.alongY(side * headCentreX(), t / 2, cableEnd(), 0, 0, -1));
      }
      addPort({name: "biss", kind: Signal, role: Supply, iface: Unspecified, required: true});
    }
  }

  /**
   * The housing and head for `travel` mm of carriage travel: the smallest standard measuring length that covers it,
   * with the mounting plate where the series requires it or `plate` asks for it. `options` may set `headSide`, `airPort` and `cableBend`.
   */
  public static function pair(series:String,
      travel:Float,
      accuracy:String = "3",
      resolution:String = "5",
      plate:Bool = false,
      ?options:ComponentValues):{
        housing:SealedScalePart,
        head:SealedScalePart
      } {
    final ml = SealedScaleData.standardLength(series, travel), from = SealedScaleData.series(series).plateRequiredFrom;
    final values = ComponentValues().setToken("series", series).setNumber("measuringLength", ml)
      .setToken("accuracy", accuracy).setToken("resolution", resolution)
      .setBoolean("mountingPlate", plate || (from != null && ml >= from));
    // Installation choices: which side the head stands (`headSide`), the housing's air port and the head's cable bend; the head takes only the first and the last.
    if (options != null) {
      for (name in ["headSide", "airPort", "cableBend"]) {
        if (options.get(name) != null)
          values.setToken(name, options.token(name));
      }
    }
    return {
      housing: SealedScalePart(values.copy().setToken("variant", HOUSING).setNumber("mountSpacer",
        options == null || options.get("mountSpacer") == null ? 0 : options.number("mountSpacer"))),
      head: SealedScalePart(values.copy().setToken("variant", HEAD))
    };
  }

  // Dimensions ---------------------------------------------------------------------------------------------

  /** Housing length: ML plus the series overhang. */
  public function overallLength():Float {
    final o = mountingPlate ? series.overhangWithPlate : series.overhang;
    if (o == null) throw "no overhang";
    return measuringLength + o;
  }

  /** Where the measuring length starts, from the housing's start end. */
  public function startOffset():Float {
    final o = mountingPlate ? series.startOffsetWithPlate : series.startOffset;
    if (o == null) throw "no start offset";
    return o;
  }

  /** Housing-end fixing hole position from its end (JFT-40: 11.5 on the plate-less housing). */
  function endHole():Float return 11.5;

  /** The housing's body and the head's (without strain relief and cable) as boxes of the part frame, mirrored for `headSide`: {x0, x1, y0, y1, z0, z1}. */
  public function bodyBox():Array<Float> {
    final t = series.housingThickness;
    if (variant == HOUSING) {
      return [
        Math.min(side * bottomFace(), side * readingFace()),
        Math.max(side * bottomFace(), side * readingFace()),
        0,
        t,
        0,
        overallLength()
      ];
    }
    final x0 = side * gapFace();
    final x1 = side * (gapFace() + series.headWidth);
    return [Math.min(x0, x1), Math.max(x0, x1), 0, t, bodyStart(), bodyStart() + series.headLength];
  }

  /** The strain relief's box (head only): the same section as `bodyBox` of the head narrowed to the boot, from the body's cable end. */
  public function bootBox():Array<Float> {
    final t = series.housingThickness;
    final half = series.bootSize / 2;
    final xc = side * headCentreX();
    return [xc - half, xc + half, t / 2 - half, t / 2 + half, bootEnd(), bodyStart()];
  }

  /** Where the cable leaves the boot straight, in the part frame: {x, y, z} of the stub's end, pointing along -Z. */
  public function cableStubEnd():Array<Float> return [side * headCentreX(), series.housingThickness / 2, cableEnd()];

  /** The head's slot axis across the travel (mirrored, as drawn). */
  public function headHoleX():Float return side * (gapFace() + series.headHoleHeight);
  public function headHoleAlong(k:Int):Float return holeZ(k);

  /** Across the travel, in the unmirrored frame (X > 0 toward the head): the housing's reading face, and the lowest face. */
  function readingFace():Float return series.housingWidth - (series.holeOffset ?? series.housingWidth / 2);
  function bottomFace():Float return -(series.holeOffset ?? series.housingWidth / 2);
  /** The head body's gap face and its centre line across the travel, unmirrored. */
  function gapFace():Float return readingFace() + gap();
  function headCentreX():Float return gapFace() + series.headWidth / 2;
  /** The head body's centre along the travel from the reading finger's centre (the head frame's origin). */
  function bodyCentre():Float return -series.headFingerOffset;
  function bodyStart():Float return bodyCentre() - series.headLength / 2;
  /** The head's mounting slot `k` (-1 or +1), along the travel from the finger's centre: the pair centre sits `headHoleOffset` away from the cable. */
  function holeZ(k:Int):Float return series.headHoleOffset + k * series.headHolePitch / 2;
  /** The strain relief's end, and the cable stub's end (the straight run before any bend). */
  function bootEnd():Float return bodyStart() - series.bootLength;
  function cableEnd():Float return bootEnd() - series.cableStraight;
  /** The purge port's position across the travel (unmirrored): below the reading face. */
  function airX():Float return side * (readingFace() - series.airFromReadingFace);

  public function housingMass():Float return series.housingBaseMass + series.massPerMetre * measuringLength / 1000;
  /** Whole scale (housing and head), as the datasheet's `base + per-metre` weight. */
  public function totalMass():Float return housingMass() + series.headMass;
  public function thermalExpansion():Float {
    final t = mountingPlate ? series.thermalExpansionWithPlate : series.thermalExpansion;
    if (t == null) throw "no thermal expansion";
    return t;
  }
  public function mounting():SealedScaleMounting return series.mounting;
  public function gap():Float return series.mounting.gap;
  /** Counts per millimetre of travel at this resolution. */
  public function countsPerMillimetre():Float return 1e6 / resolutionNm;
  public function interfaceName():String return "BiSS-C";

  public function encoder(id:String, joint:String):AssemblyEncoder return {
    id: id,
    joint: joint,
    kind: "absolute",
    counts: countsPerMillimetre()
  };

  // Geometry -----------------------------------------------------------------------------------------------

  /**
   * The housing is clamped to its seat by two M8 through the end holes, which run through the thickness; the head of each sits in the counterbore from the
   * free face (face frame: origin on the mounting face on the hole axis, +Z into the housing, x along the travel); the seat-side counterbore is a relief.
   * The reading head's two M4 pass its slots from the seat side (counterbore Ø7.6 there) into the carrier on the free side (face frame: origin on the carrier
   * face on the slot axis, +Z into the head); the carrier is tapped to suit.
   */
  override public function fasteningFaces():Array<materia.machine.component.BoltedFace> {
    final t = series.housingThickness;
    if (variant == HOUSING) {
      final hole = series.holeDiameter;
      final bore = series.holeCounterbore;
      final boreDepth = series.holeCounterboreDepth;
      if (hole == null || bore == null || boreDepth == null) return [];
      return [materia.machine.component.BoltedFace.clamped("mount",
        materia.machine.component.BoltedFace.frameOf({x: 0, y: t + mountSpacer, z: 0}, {x: 0, y: -1, z: 0}, {
          x: 0,
          y: 0,
          z: 1
        }),
        [{x: endHole(), y: 0.0}, {x: overallLength() - endHole(), y: 0.0}],
        hole,
        t - boreDepth + mountSpacer, {size: "M8", recess: {diameter: bore, depth: boreDepth}}).lowHeaded()];
    }
    final d = series.headHoleDiameter;
    final cb = series.headCounterbore;
    final cbDepth = series.headCounterboreDepth;
    if (d == null || cb == null || cbDepth == null) return [];
    return [materia.machine.component.BoltedFace.clamped("mount",
      materia.machine.component.BoltedFace.frameOf({x: side * (gapFace() + series.headHoleHeight), y: 0, z: 0}, {
        x: 0,
        y: 1,
        z: 0
      }, {
        x: 0,
        y: 0,
        z: 1
      }),
      [{x: holeZ(-1), y: 0.0}, {x: holeZ(1), y: 0.0}],
      d,
      t - cbDepth, {size: series.headThread, recess: {diameter: cb, depth: cbDepth}})];
  }

  override public function hasGeometry():Bool return true;

  /**
   * The housing: its body, the end holes through the thickness counterbored from the free face (and relieved on the seat side),
   * and the purge fitting with its tube run. The head (`recordHead`) is a separate drawing.
   */
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (variant == HEAD) return recordHead(b, detail);
    final t = series.housingThickness;
    final len = overallLength();
    final x0 = side * bottomFace();
    final x1 = side * readingFace();
    var body:Feature = b.label(b.boxBetween(Math.min(x0, x1), Math.max(x0, x1), 0, t, 0, len), "Housing");
    final hole = series.holeDiameter;
    final bore = series.holeCounterbore;
    final boreDepth = series.holeCounterboreDepth;
    if (detail != Envelope && hole != null && bore != null && boreDepth != null) {
      // From the mounting face (y = t) into the housing, x along the travel.
      final face = AssemblyFrames.fromRotationMatrix(0, t, 0, [0, -1, 0, 0, 0, -1, 1, 0, 0]);
      final holes:Array<HoleSpec> = [];
      for (k => z in [endHole(), len - endHole()]) {
        holes.push({
          frame: face,
          x: z,
          y: 0,
          diameter: hole,
          depth: t,
          through: true,
          kind: Clearance({}),
          name: 'end${k + 1}',
          recess: {diameter: bore, depth: boreDepth}
        });
        holes.push({
          frame: face,
          x: z,
          y: 0,
          diameter: bore,
          depth: boreDepth,
          through: false,
          kind: Bore,
          name: 'relief${k + 1}'
        });
      }
      body = b.label(b.holes(body, holes), "End holes");
    }
    if (airPort == "none") return body;
    // The purge fitting stands out of the port on the end face, then the tube runs straight on.
    final out = airPort == "start" ? -1.0 : 1.0;
    final z0 = airPort == "start" ? 0.0 : len;
    final fit = SealedScaleData.AIR_FITTING_LENGTH;
    final dir = Vector(0, 0, out);
    final at = Vector(airX(), t / 2, z0);
    return b.label(b.unionAll([
      body,
      b.cylinderAlong(at, dir, SealedScaleData.AIR_FITTING_DIAMETER / 2, 0, fit),
      b.cylinderAlong(at, dir, SealedScaleData.AIR_TUBE_DIAMETER / 2, fit - 0.1,
        fit + SealedScaleData.AIR_TUBE_STRAIGHT)
    ]), "Air fitting and tube");
  }

  /** The head: body with its two slots, the strain relief and the cable stub (the STEP's), and the cable's bend when `cableBend` is set. */
  function recordHead(b:DocumentBuilder, detail:ComponentDetail):Feature {
    final t = series.housingThickness;
    final s = side;
    final x0 = gapFace();
    final xc = headCentreX();
    final z0 = bodyStart();
    final ends = [s * x0, s * (x0 + series.headWidth)];
    var body:Feature = b.label(b.boxBetween(Math.min(ends[0], ends[1]), Math.max(ends[0], ends[1]), 0, t, z0,
      z0 + series.headLength), "Head");
    final d = series.headHoleDiameter;
    final cb = series.headCounterbore;
    final cbDepth = series.headCounterboreDepth;
    if (detail != Envelope && d != null && cb != null && cbDepth != null) {
      // Each slot runs along the travel through the thickness, counterbored from both faces.
      function slot(width:Float, z:Float, y0:Float, y1:Float):Feature {
        final plane = Plane(Vector(s * (x0 + series.headHoleHeight), y0, z), Vector.Z(), Vector.Y());
        return b.extrude(b.slot(series.headHoleSlot + width, width, plane), y1 - y0);
      }
      body = b.label(b.cutAll(body, [for (k in 0...2) for (cut in [
        slot(d, holeZ(k * 2 - 1), -0.1, t + 0.1),
        slot(cb, holeZ(k * 2 - 1), -0.1, cbDepth),
        slot(cb, holeZ(k * 2 - 1), t - cbDepth, t + 0.1)
      ]) cut]), "Slots");
    }
    if (series.cableDiameter <= 0) return body;
    final half = series.bootSize / 2;
    final rc = series.cableDiameter / 2;
    final bx = [s * (xc - half), s * (xc + half)];
    final pieces = [
      body,
      b.boxBetween(Math.min(bx[0], bx[1]), Math.max(bx[0], bx[1]), t / 2 - half, t / 2 + half, bootEnd(), z0 + 0.1),
      b.cylinderAlong(Vector(s * xc, t / 2, bootEnd() + 0.1), Vector(0, 0, -1), rc, 0,
        series.cableStraight + 0.1)
    ];
    if (cableBend != "none" && detail != Envelope) {
      for (piece in cableBendPieces(b,
        Vector(s * xc, t / 2, cableEnd()), rc)) {
        pieces.push(piece);
      }
    }
    return b.label(b.unionAll(pieces), "Strain relief and cable");
  }

  /** The cable after its stub: a quarter bend of the minimum radius toward `cableBend`, then a straight run as long as the stub. */
  function cableBendPieces(b:DocumentBuilder, end:Vector, rc:Float):Array<Feature> {
    final r = SealedScaleData.CABLE_BEND_RADIUS;
    final d = Vector(0, 0, -1);
    final toward = switch cableBend {
      case "+x": Vector(1, 0, 0);
      case "-x": Vector(-1, 0, 0);
      case "+y": Vector(0, 1, 0);
      default: Vector(0, -1, 0);
    };
    // The cable's section at the stub's end, swept a quarter turn about the bend's centre from the stub's direction toward the bend.
    final centre = end.add(toward.scale(r));
    final section = b.circle(rc, Plane(end, toward, d));
    final bend = b.revolve(section, centre, d.cross(toward), Math.PI / 2);
    return [bend, b.cylinderAlong(centre.add(d.scale(r)), toward, rc, -0.1, series.cableStraight)];
  }

  override public function massGeometry():Null<Part> return null;

  // Recipe -------------------------------------------------------------------------------------------------

  static final recipe = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.motion.sealed-scale-part", parameters(),
      v -> SealedScalePart(v), true, {bomExcludedInputs: ["mountSpacer"]})
      .procured(_ -> Buy(SealedScaleData.MAKER, null, null)).requiring(v -> {
        final req = materia.machine.component.Procurement.ProcurementCodec.requirement;
        final choice = materia.machine.component.Procurement.ProcurementCodec.choice;
        return [
          choice("series", v.token("series")),
          req("measuringLength", "mm", null, null, v.number("measuringLength")),
          req("accuracy", "um", null, Float.parse(v.token("accuracy").trim()).unwrapOr(Float.NaN)),
          req("resolution", "nm", null, Float.parse(v.token("resolution").trim()).unwrapOr(Float.NaN)),
          choice("interface", v.token("interface")),
          choice("mountingPlate", v.boolean("mountingPlate") ? "true" : "false")
        ];
      }));
  }

  override public function componentType():Null<ComponentType> return recipeType();
}
