package materia.machine.hobbing;

import materia.assembly.AssemblyFrames;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.CollisionHullFacet;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentEnvelopes;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentType;
import materia.machine.component.ComponentValues;
import materia.machine.component.Dimension;
import materia.machine.component.EngineeringMetadata;
import materia.machine.component.MachineComponent;
import materia.machine.motion.PrecisionErrors;
import std.thread.Once;

/** Hydraulic expanding mandrel. Reference row is Assumed; dimensions are simplified envelopes.
    Pressure naming: `oilPressure`/`maxOilPressure` are the pressures of the oil inside the sleeve (MPa range, set
    by the air-to-oil booster). They are NOT the contact pressure on the cup bore, which is `contactPressureMin/Max`
    (0.5-1.5 MPa): the sleeve wall and the loading clearance absorb most of the oil pressure.
    Derivations and evidence: machines/flexspline-hobber/workholding/loads/README.md (sections 1-3) and
    workholding/fem/README.md (cases 1-2). */
class ExpandingMandrel extends MachineComponent {
  public static function parameters():Array<ComponentParameter> return EngineeringMetadata.parameters().concat([
    P.quantity("outside", 59, "mm"),
    P.quantity("bore", 12, "mm"),
    P.quantity("height", 50, "mm"),
    P.length("baseDiameter", 0),
    P.length("baseHeight", 0),
    P.length("baseBore", 0),
    P.length("baseBoreDepth", 0),
    P.length("basePilotDiameter", 0),
    P.length("basePilotDepth", 0),
    P.length("baseBoltPcd", 0),
    P.quantity("workSeat", 30, "mm"),
    P.quantity("stopDiameter", 0, "mm"),
    P.flag("separateSleeve", false),
    P.quantity("expansion", 0.05, "mm"),
    P.quantity("sleeveWall", 1.5, "mm"),
    P.quantity("sleeveLength", 16, "mm"),
    P.quantity("sleeveStart", 26, "mm"),
    P.quantity("sleeveYoungs", 210000, "N/mm²"),
    P.quantity("sleevePoisson", 0.3, ""),
    P.quantity("oilCavity", 0.5, "mm"),
    P.quantity("oilBulkModulus", 1500, "N/mm²"),
    P.quantity("contactStiffnessFactor", 1, ""),
    P.quantity("radialFitGap", 0.025, "mm"),
    // Oil pressure inside the sleeve (operating / proof). Not the contact pressure on the cup.
    P.quantity("oilPressure", 10000000, "Pa"),
    P.quantity("maxOilPressure", 15000000, "Pa"),
    // Contact pressure on the cup bore, over the whole loading-clearance range (loads/README 2).
    P.quantity("contactPressureMin", 500000, "Pa"),
    P.quantity("contactPressureMax", 1500000, "Pa"),
    // Torque the clamp must transmit at the bore: 2 x 1.49 N m bound (maxTableTorqueBound), mu 0.08 (loads/README 1).
    P.quantity("holdingTorque", 3.0, "N m"),
    // Pull-off holding force: 2 x 14 N assumed axial load (loads/README 1).
    P.quantity("holdingAxialForce", 28, "N"),
    // Pressure must start at the cup's open edge and run past the tooth band by this much (fem/README case 1:
    // about 3 shell lengths 1/beta = 3.3 mm keeps band taper under ~4% of the mean).
    P.quantity("pressedMargin", 8, "mm"),
    // Uniform radial cup expansion allowed at working pressure: a size offset, compensated by hob depth
    // (6.8 um/MPa of contact pressure x 1.5 MPa = 10 um; loads/README 2).
    P.quantity("uniformExpansionLimit", 0.010, "mm"),
    // Clamped-state error bounds. Eccentricity is the offset amplitude (runout TIR = 2x).
    P.quantity("eccentricity", 0.0015, "mm"),
    P.quantity("reclampRepeatability", 0.0015, "mm"),
    P.quantity("tilt", 0.002, "mm"),
    P.quantity("tiltLength", 8, "mm"),
    // Non-uniform (n >= 2) part of the clamped bore displacement, peak.
    P.quantity("lobedDistortion", 0.0015, "mm"),
    // Max-min of the circumferential-mean expansion over the 8 mm tooth band (flank-line error = 0.34 x this).
    P.quantity("bandExpansionVariation", 0.003, "mm"),
    // Roundness of the clamped sleeve OD; the cup copies it at about 0.95 um/um (fem/README case 2).
    P.quantity("clampedRoundness", 0.0015, "mm")
  ]);
  static final recipe = Once<ComponentType>();
  public static function recipeType():ComponentType {
    return recipe.get(() -> ComponentType("machinekit.hobbing.expanding-mandrel",
      parameters(),
      v -> ExpandingMandrel(v))
      .numbered(v -> 'MANDREL-ASSUMED-D${Dimension.format(v.number("outside"))}-E${Dimension.format(v.number("expansion"))}')
      .procured(_ -> NotSupplied).requiringInputs(["outside", "bore", "height", "workSeat", "expansion"], [
        "oilPressure",
        "maxOilPressure"
      ]));
  }
  public static function catalog():materia.machine
    .catalog.Catalog<ComponentValues> return EngineeringMetadata.assumedCatalog("Hydraulic expanding mandrel",
    "HYDRAULIC-MANDREL-59",
    parameters(),
    "machines/flexspline-hobber/docs/PLAN.md (assumed reference design)");
  public function new(?overrides:ComponentValues) {
    final v = P.resolve(parameters(), overrides);
    super("HYDRAULIC-MANDREL-59", "Hydraulic expanding mandrel (reference envelope)", "steel", false, v);
    if (v.get("material") != null) setMaterial(v.token("material"));
    ComponentEnvelopes.validateAnnular(v);
    addConnector("mount", Mount, AssemblyFrames.axial(0, 0, 0));
    addConnector("axis", Axis, AssemblyFrames.axial(0, 0, 0));
    addConnector("top", Mount, AssemblyFrames.axial(0, 0, parameterNumber("height")));
    addFacet(EngineeringMetadata(v));
    addFacet(PrecisionErrors.fromValues(v,
      [
        {name: "eccentricity", unit: "mm"},
        {name: "reclampRepeatability", unit: "mm"},
        {name: "tilt", unit: "mm"},
        {name: "lobedDistortion", unit: "mm"},
        {name: "bandExpansionVariation", unit: "mm"},
        {name: "clampedRoundness", unit: "mm"}
      ]));
    if (parameterNumber("oilPressure") <= 0 || parameterNumber("oilPressure") > parameterNumber("maxOilPressure")
      || parameterNumber("contactPressureMin") <= 0
      || parameterNumber("contactPressureMax") < parameterNumber("contactPressureMin")
      || parameterNumber("holdingTorque") <= 0 || parameterNumber("holdingAxialForce") <= 0
      || parameterNumber("pressedMargin") < 0 || parameterNumber("uniformExpansionLimit") <= 0
      || parameterNumber("tiltLength") <= 0
      || parameterNumber("workSeat") >= parameterNumber("height")
      || parameterNumber("expansion") <= 0) {
      throw "invalid mandrel ratings";
    }
    for (key in ["sleeveWall", "sleeveLength", "sleeveYoungs", "oilCavity",
      "oilBulkModulus", "contactStiffnessFactor"]) {
      if (parameterNumber(key) <= 0) throw 'invalid mandrel support $key';
    }
    if (parameterNumber("sleeveStart") + parameterNumber("sleeveLength") > parameterNumber("height")
      || parameterNumber("sleeveWall") >= parameterNumber("outside") / 2
      || parameterNumber("radialFitGap") < 0 || parameterNumber("sleevePoisson") <= 0
      || parameterNumber("sleevePoisson") >= 0.5) {
      throw "invalid sleeve/contact design";
    }
    addConnector("work", Mount, AssemblyFrames.axial(0, 0, parameterNumber("workSeat")));
    // Separate axial envelopes preserve real external shoulders. A single hull
    // bridges the large base to the sleeve cap and invents material at the cut.
    // Internal bores/oil cavities remain conservatively filled in collision only.
    final hulls:Array<Array<Float>> = [];
    final r = parameterNumber("outside") / 2;
    final baseHeight = parameterNumber("baseHeight");
    final height = parameterNumber("height");
    function section(radius:Float, lo:Float, hi:Float):Void {
      if (hi > lo) hulls.push(CollisionHullFacet.cylinder(radius, lo, hi));
    }
    if (baseHeight > 0) {
      if (parameterNumber("baseBoltPcd") > 0) {
        section(parameterNumber("baseDiameter") / 2 - 25, 0, baseHeight);
        for (i in 0...6) {
          final a = (i + 0.5) * Math.PI / 3;
          final d = parameterNumber("baseBoltPcd") / 2;
          final h = CollisionHullFacet.cylinder(15,
            0,
            baseHeight);
          for (j in 0...(h.length / 3).toInt()) {
            h[j * 3] += d * Math.cos(a);
            h[j * 3 + 1] += d * Math.sin(a);
          }
          hulls.push(h);
        }
      } else {
        section(parameterNumber("baseDiameter") / 2, 0, baseHeight);
      }
    }
    if (v.boolean("separateSleeve")) {
      final start = parameterNumber("sleeveStart");
      final end = start + parameterNumber("sleeveLength");
      section(r, baseHeight, start);
      section(r - parameterNumber("sleeveWall") - parameterNumber("oilCavity"), Math.max(baseHeight, start), end);
      section(r, Math.max(baseHeight, end), height);
    } else {
      section(r, baseHeight, height);
    }
    if (parameterNumber("stopDiameter") > 0) {
      section(parameterNumber("stopDiameter") / 2,
        parameterNumber("workSeat") - 2,
        parameterNumber("workSeat"));
    }
    addFacet(CollisionHullFacet(hulls));
  }
  override public function componentType():Null<ComponentType> return recipeType();
  /** Oil pressure inside the sleeve, Pa. */
  public var oilPressure:Float {
    get return parameterNumber("oilPressure");
  }
  public var eccentricity:Float {
    get return parameterNumber("eccentricity");
  }
  /** Pressure must start at or below the cup's open edge `rimStart` (work height) and cover the band plus `pressedMargin`. */
  public function pressesBand(rimStart:Float, band:Float):Bool {
    final start = parameterNumber("sleeveStart");
    return start <= rimStart + 1e-9
      && start + parameterNumber("sleeveLength") >= rimStart + band + parameterNumber("pressedMargin") - 1e-9;
  }

  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final bore = parameterNumber("bore") / 2;
    final outside = parameterNumber("outside") / 2;
    final seat = parameterNumber("workSeat");
    final baseHeight = parameterNumber("baseHeight");
    final pilotDepth = parameterNumber("basePilotDepth");
    var stem = ComponentEnvelopes.recordAnnular(b, values());
    if (parameterNumber("stopDiameter") > 0) {
      var stop:Feature = b.label(b.cylinderZ(parameterNumber("stopDiameter") / 2, seat - 2, seat), "Stop flange");
      if (bore > 0) {
        stop = b.label(b.cutAll(stop, [b.cylinderZ(bore, seat - 2.1, seat + 0.1)], ["Stop bore"]),
          "Bored stop");
      }
      stem = b.label(b.unionAll([stem, stop]), "Stem and stop");
    }
    if (values().boolean("separateSleeve")) {
      final start = parameterNumber("sleeveStart");
      final end = start + parameterNumber("sleeveLength");
      final core = outside - parameterNumber("sleeveWall") - parameterNumber("oilCavity");
      final pocket = b.cutAll(b.cylinderZ(outside + 0.1, start, end), [b.cylinderZ(core, start - 0.1, end + 0.1)],
        ["Sleeve core"]);
      stem = b.label(b.cutAll(stem, [pocket], ["Sleeve pocket"]), "Sleeve seat");
    }
    if (baseHeight == 0) return stem;
    final baseRadius = parameterNumber("baseDiameter") / 2;
    final boltRadius = parameterNumber("baseBoltPcd") / 2;
    if (baseRadius < outside || baseHeight >= seat) throw "invalid integral mandrel base";
    final bolts:Array<{x:Float, y:Float}> = [];
    if (boltRadius > 0) {
      for (i in 0...6) {
        final a = (i + 0.5) * Math.PI / 3;
        bolts.push({x: boltRadius * Math.cos(a), y: boltRadius * Math.sin(a)});
      }
    }
    final pieces:Array<Feature> = [
      b.label(b.cylinderZ(bolts.length > 0 ? baseRadius - 25 : baseRadius, 0, baseHeight), "Base")
    ];
    for (k => p in bolts) pieces.push(b.label(b.cylinderZ(15, 0, baseHeight, p.x, p.y), 'Bolt ear ${k + 1}'));
    var base = b.unionAll(pieces);
    if (bore > 0) {
      base = b.label(b.cutAll(base, [b.cylinderZ(bore, -0.1, baseHeight + 0.1)], ["Base bore"]),
        "Bored base");
    }
    final solids = [stem, base];
    if (parameterNumber("basePilotDiameter") > 0) {
      final pilotRadius = parameterNumber("basePilotDiameter") / 2;
      if (pilotDepth <= 0 || pilotRadius >= baseRadius) throw "invalid provisional fixture pilot";
      var pilot:Feature = b.label(b.cylinderZ(pilotRadius, -pilotDepth, 0.1), "Pilot");
      final opening = Math.max(parameterNumber("baseBore") / 2, bore);
      if (opening > 0) {
        pilot = b.label(b.cutAll(pilot, [b.cylinderZ(opening, -pilotDepth - 1, 1)], ["Pilot bore"]),
          "Bored pilot");
      }
      solids.push(pilot);
    }
    final complete = b.label(b.unionAll(solids), "Mandrel body");
    final cuts:Array<Feature> = [];
    if (parameterNumber("baseBore") > 0) {
      final recess = parameterNumber("baseBore") / 2;
      final depth = parameterNumber("baseBoreDepth");
      if (depth <= 0 || depth >= baseHeight || recess >= baseRadius) throw "invalid rotary union recess";
      cuts.push(b.label(b.cylinderZ(recess, -pilotDepth - 1, depth), "Rotary union recess"));
    }
    for (k => p in bolts) {
      if (boltRadius + 4.5 >= baseRadius) throw "provisional M8 face holes outside fixture flange";
      cuts.push(b.label(b.cylinderZ(4.5, -1, baseHeight + 1, p.x, p.y), 'M8 hole ${k + 1}'));
      cuts.push(b.label(b.cylinderZ(7, baseHeight - 9, baseHeight + 1, p.x, p.y), 'M8 counterbore ${k + 1}'));
    }
    return cuts.length == 0 ? complete : b.label(b.cutAll(complete, cuts), "Mounting holes");
  }
}
