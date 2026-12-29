package materia.machine.structural;

import materia.machine.assembly.FlangeBearingAssembly;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.Sense;
import materia.machine.assembly.Transmission;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.AssemblyState;
import materia.machine.component.Bom;
import materia.machine.component.BomItem;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentType;
import materia.machine.component.ConnectorRole;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.LinearBearing;
import materia.machine.motion.LinearGuideSystem;
import materia.machine.motion.LinearRailSystem;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.SteppedShaft;
import materia.machine.standard.BearingFit.BearingHousingFit;
import materia.machine.standard.BearingFit.BearingShaftFit;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.structural.FrameAssembly;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.thread.Once;

private typedef CarriageIdentity = {
  var bore:Float;
  var width:Float;
  var length:Float;
  var guideSpacing:Float;
  var guideSeat:Float;
  var nut:LeadScrewNut;
  var fit:BearingHousingFit;
  var railY:Null<Float>;
}

typedef CarriageOptions = {
  ?guideSeatFit:BearingHousingFit,
  ?railMountY:Float
}

/** Block riding the lead screw. CAD frame: bore centred, spanning z=0..length. */
class Carriage extends MachineComponent {
  public final guideSeatFit:BearingHousingFit;
  /** Carriage-side mounting frame for a profile rail block, when this carriage uses one. */
  public final railMountY:Float;
  public final hasRailMount:Bool;

  public function new(public final boreDiameter:Float,
      public final width:Float,
      public final length:Float,
      public final guideSpacing:Float,
      public final guideSeatDiameter:Float,
      public final nut:LeadScrewNut,
      ?options:CarriageOptions) {
    final resolvedFit:BearingHousingFit = options?.guideSeatFit ?? BearingHousingFit.Slip;
    final resolvedRailY = options?.railMountY;
    final widthText = Dimension.format(width);
    final lengthText = Dimension.format(length);
    super(numberFor({
      bore: boreDiameter,
      width: width,
      length: length,
      guideSpacing: guideSpacing,
      guideSeat: guideSeatDiameter,
      nut: nut,
      fit: resolvedFit,
      railY: resolvedRailY
    }),
      'Lead-screw carriage ${widthText}x${widthText}x$lengthText',
      "aluminium 6061");
    this.guideSeatFit = resolvedFit;
    this.railMountY = resolvedRailY ?? 0;
    this.hasRailMount = resolvedRailY != null;
    if (isExactly(Carriage)) {
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    addConnector("bore", Axis, AssemblyFrames.axial(0, 0, length / 2));
    addConnector("nutMount", Face, AssemblyFrames.axial(0, 0, 0));
    addConnector("guideA", Axis, AssemblyFrames.axial(-guideSpacing, 0, length / 2));
    addConnector("guideB", Axis, AssemblyFrames.axial(guideSpacing, 0, length / 2));
    if (hasRailMount) addConnector("railMount", Mount, AssemblyFrames.axial(0, this.railMountY, length / 2));
  }

  static function numberFor(spec:CarriageIdentity):String {
    final railY = spec.railY;
    final key = materia.project.CanonicalJson.write([
      [
        spec.bore,
        spec.width,
        spec.length,
        spec.guideSpacing,
        spec.guideSeat,
        spec.nut.bodyDiameter,
        spec.nut.bodyLength,
        spec.nut.flangeDiameter,
        spec.nut.flangeThickness,
        spec.nut.flangeOffset,
        spec.nut.boltCircleDiameter
      ]
        .map(materia.machine.component.ComponentNumberKey.encode).join(":"),
      '${spec.nut.boltCount}', spec.nut.mountScrew, '${spec.fit}',
      railY == null ? "absent" : materia.machine.component.ComponentNumberKey.encode(railY)
    ]);
    return materia.machine.component.PartNumbers.geometry("CARRIAGE", "LEAD-SCREW", key);
  }

  static final recipeTypeCache = Once<ComponentType>();

  public static function recipeType():ComponentType {
    return recipeTypeCache.get(() -> ComponentType("machinekit.assembly.carriage",
      [
        ComponentRecipeSupport.length("boreDiameter", 8),
        ComponentRecipeSupport.length("width", 70),
        ComponentRecipeSupport.length("length", 50),
        ComponentRecipeSupport.length("guideSpacing", 25),
        ComponentRecipeSupport.length("guideSeatDiameter", 12),
        ComponentRecipeSupport.choice("guideSeatFit", ["Slip", "Transition", "Interference"], "Slip"),
        ComponentRecipeSupport.flag("hasRailMount", false),
        ComponentRecipeSupport.scalar("railMountY", 0),
        ComponentRecipeSupport.count("nutBoltCount", 4)
      ].concat(LeadScrewThread.recipeParameters()),
      fromRecipe,
      true).numbered(v -> fromRecipe(v).designation).procured(_ -> Make("CNC machining")));
  }

  static function fromRecipe(v:materia.machine.component.ComponentValues):Carriage {
    return Carriage(v.number("boreDiameter"),
      v.number("width"),
      v.number("length"),
      v.number("guideSpacing"),
      v.number("guideSeatDiameter"),
      LeadScrewNut(LeadScrewThread.fromValues(v), v.integer("nutBoltCount")),
      {
        guideSeatFit: materia.machine.standard.BearingFit.housingFromToken(v.token("guideSeatFit")),
        railMountY: v.boolean("hasRailMount") ? v.number("railMountY") : null
      });
  }

  /** Subclasses must declare their own recipe and saved values. */
  override public function componentType():Null<ComponentType> return isExactly(Carriage) ? recipeType() : null;

  override public function values():materia.machine.component.ComponentValues {
    final values = LeadScrewThread.toValues(nut.thread);
    values.setNumber("boreDiameter", boreDiameter).setNumber("width", width).setNumber("length",
      length).setNumber("guideSpacing",
      guideSpacing).setNumber("guideSeatDiameter",
      guideSeatDiameter).setToken("guideSeatFit",
      '$guideSeatFit').setBoolean("hasRailMount",
      hasRailMount).setNumber("railMountY",
      railMountY).setInteger("nutBoltCount",
      nut.boltCount);
    return values.setToken("material", materialSpec());
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final body = b.label(b.boxBetween(-width / 2, width / 2, -width / 2, width / 2, 0, length), "Body");
    if (detail == Envelope) return body;
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderZ(boreDiameter / 2, -0.1, length + 0.1)];
    var labels = ["Bore"];
    if (!hasRailMount) {
      tools.push(b.cylinderZ(guideSeatDiameter / 2, -0.1, length + 0.1, -guideSpacing));
      tools.push(b.cylinderZ(guideSeatDiameter / 2, -0.1, length + 0.1, guideSpacing));
      labels = labels.concat(["Left guide", "Right guide"]);
    }
    final mountHoleRadius = nut.mountScrewPart(10).clearanceDiameter(Medium) / 2;
    for (k => point in nut.boltPattern()) {
      tools.push(b.cylinderZ(mountHoleRadius, -0.1, length + 0.1, point.x, point.y));
      labels.push('Nut bolt ${k + 1}');
    }
    return b.label(b.cutAll(body, tools, labels), "Bored carriage");
  }
}

/** Parametric lead-screw axis. The screw rotates through a coupling; a separate prismatic
 * joint keeps the carriage oriented to the fixed frame. `setTravel` sets the carriage coordinate;
 * its transmission coupling turns the screw. The default uses two fixed round guide rods passing
 * through linear bearings carried by the carriage; `forRailProfile()` selects a catalog-backed profile rail
 * and block closure instead. The nut's flange mounts on the carriage's motor-facing side.
 *
 * Layout along the screw: coupling, flange bearing A, end margin, carriage travel, end margin,
 * then flange bearing B. The margin clears the nut protruding from the carriage. Flange bearing
 * housings, guide rods and the frame rail are fixed roots in the assembly. The `LinearGuideSystem`
 * keeps the guide bearing catalog row and shaft/seat fit intent with those parts. Their real
 * mounting structure and screw bearing closure remain outside this kinematic preview.
 */
class LinearAxis extends MachineAssembly {
  /** Axial gap between the coupling's end and flange bearing A's housing. */
  public static inline final COUPLING_GAP:Float = 2;
  /** Gap between the rail and the widest part around the screw. */
  public static inline final RAIL_GAP:Float = 5;

  public final motor:NemaStepper;
  public final coupling:ShaftCoupling;
  public final screw:LeadScrew;
  public final nut:LeadScrewNut;
  public final guideRodA:SteppedShaft;
  public final guideRodB:SteppedShaft;
  public final guideBearingA:LinearBearing;
  public final guideBearingB:LinearBearing;
  /** Round-rod guide retained for the default axis and for source compatibility. */
  public final guideSystem:LinearGuideSystem;
  /** Profile-rail guide selected by `forRailProfile`; null for the round-rod default. */
  public final railGuide:Null<LinearRailSystem>;
  /** World-z offset of the profile rail's axis connector from the screw input. */
  public final railGuideOffset:Float;
  public final guideSpacing:Float;
  public final bearing:DeepGrooveBearing;
  public final carriage:Carriage;
  public final flangeBearingA:FlangeBearingAssembly;
  public final flangeBearingB:FlangeBearingAssembly;
  public final rail:RectTube;
  public final frame:FrameAssembly;
  public final length:Float;
  /** World z of the screw's input end, with the motor at the identity pose. */
  public final screwStart:Float;
  /** Flange bearing centres, measured from the screw's input end. */
  public final bearingAPosition:Float;
  public final bearingBPosition:Float;
  /** Carriage joint limits: bore centre measured from the screw's input end. */
  public final travelMin:Float;
  public final travelMax:Float;

  /** `bearingDesignation` defaults to the first catalog deep groove bearing whose bore equals
   * `screwDiameter` (6000 for 10 mm); a given bearing must match the screw diameter. `margin` is
   * the clearance between the carriage at either travel limit and the adjacent flange bearing.
   * The default screw is right-hand Tr10 × 2, single-start. Other diameters require `thread`.
   */
  public function new(motorFrame:Int = 23,
      screwDiameter:Float = 10,
      public final stroke:Float = 200,
      ?bearingDesignation:String,
      public final margin:Float = 30,
      ?thread:LeadScrewThread,
      ?railProfile:String) {
    super();
    if (!(screwDiameter > 0)) throw "Linear axis needs a positive screw diameter";
    if (!(stroke > 0)) throw "Linear axis needs a positive stroke";
    if (!(margin > 0)) throw "Linear axis needs a positive end margin";
    motor = NemaStepper.frame(motorFrame);
    bearing = bearingDesignation
      == null ? matchingBearing(screwDiameter) : DeepGrooveBearing.metric(bearingDesignation);
    if (!(Math.abs(bearing.bore - screwDiameter)
      < 1e-9)) {
      throw 'Bearing "${bearing.spec.designation}" bore does not match the screw diameter';
    }
    flangeBearingA = FlangeBearingAssembly(bearing);
    flangeBearingB = FlangeBearingAssembly(bearing);
    coupling = ShaftCoupling(motor.variant.shaftDiameter, screwDiameter);
    if (thread == null
      && screwDiameter != 10) {
      throw "Linear axis needs an explicit thread for a nondefault screw diameter";
    }
    final threadSpec = thread ?? LeadScrewThread(MetricTrapezoidal, 10, 2);
    if (Math.abs(threadSpec.screwDiameter - screwDiameter)
      > 1e-9) {
      throw "Linear axis thread diameter must match the screw diameter";
    }
    nut = LeadScrewNut(threadSpec);
    final profileSpec = railProfile == null ? null : LinearRailSystem.catalog().get(railProfile);
    final guideBearingSpec = LinearBearing.metric("LM8UU");
    guideSpacing = Math.max(Math.max(25, screwDiameter * 2.5),
      flangeBearingA.housing.face / 2 + guideBearingSpec.boreDiameter / 2 + RAIL_GAP);
    final guideSeatFit = BearingHousingFit.Slip;
    final guideSeatDiameter = guideBearingSpec.housingSeatDiameter(guideSeatFit);
    var carriageWidth = 2 * (guideSpacing + guideSeatDiameter / 2 + 5);
    if (profileSpec != null) carriageWidth = Math.max(carriageWidth, profileSpec.blockWidth + 10);
    var carriageLength = Math.max(screwDiameter * 6, guideBearingSpec.length + 4);
    if (profileSpec != null) carriageLength = Math.max(carriageLength, profileSpec.blockLength + 4);
    carriage = Carriage(screwDiameter,
      carriageWidth,
      carriageLength,
      guideSpacing,
      guideSeatDiameter,
      nut,
      {
        guideSeatFit: guideSeatFit,
        railMountY: profileSpec == null ? null : -(carriageWidth / 2 + profileSpec.blockHeight)
      });
    if (!(margin > Math.max(flangeBearingA.screw.spec.headHeight, nut.bodyLength
      + nut.flangeThickness))) {
      throw "Linear axis end margin must clear the flange housing screw heads and lead nut";
    }
    final depth = flangeBearingA.housing.depth;
    bearingAPosition = coupling.length / 2 + COUPLING_GAP + depth / 2;
    travelMin = bearingAPosition + depth / 2 + margin + carriage.length / 2;
    travelMax = travelMin + stroke;
    bearingBPosition = travelMax + carriage.length / 2 + margin + depth / 2;
    length = bearingBPosition + depth / 2;
    screwStart = motor.connector("shaftTip").frame.z;
    screw = LeadScrew(threadSpec, length);
    if (profileSpec == null) {
      guideSystem = LinearGuideSystem("LM8UU", guideSpacing, length, BearingShaftFit.Slip, guideSeatFit);
      guideSystem.validateCarriage(carriage.width, carriage.length);
      guideRodA = guideSystem.rodA;
      guideRodB = guideSystem.rodB;
      guideBearingA = guideSystem.bearingA;
      guideBearingB = guideSystem.bearingB;
      railGuide = null;
      railGuideOffset = 0;
    } else {
      // Keep the existing round-guide fields populated for source compatibility. The selected
      // rail guide is the assembly/BOM path whenever `railGuide` is non-null.
      guideSystem = LinearGuideSystem("LM8UU", guideSpacing, length, BearingShaftFit.Slip, guideSeatFit);
      guideRodA = guideSystem.rodA;
      guideRodB = guideSystem.rodB;
      guideBearingA = guideSystem.bearingA;
      guideBearingB = guideSystem.bearingB;
      railGuide = LinearRailSystem.forProfile(profileSpec.designation,
        stroke + 2 * profileSpec.railEndMargin + profileSpec.blockLength);
      railGuideOffset = travelMin - railGuide.travelMin;
    }
    rail = RectTube(Math.max(20, screwDiameter * 2), Math.max(15, screwDiameter * 1.5), 2);
    final housing = flangeBearingA.housing;
    final screwHeadReach = housing.boltSpacing / 2 + flangeBearingA.screw.spec.headDiameter / 2;
    var reach = Math.max(Math.max(housing.face / 2, screwHeadReach),
      Math.max(carriage.width, coupling.outerDiameter) / 2);
    if (profileSpec != null) reach = Math.max(reach, -carriage.railMountY + profileSpec.railHeight);
    final railY = -(reach + RAIL_GAP + rail.height / 2);
    frame = FrameAssembly();
    frame.point("railStart", 0, railY, screwStart);
    frame.point("railEnd", 0, railY, screwStart + length);
    frame.member("rail", "railStart", "railEnd", rail);
    final sectionArea = rail.width * rail.height - (rail.width - 2 * rail.wall) * (rail.height - 2 * rail.wall);
    addBomItem(railBomItem(),
      1,
      materia.machine.assembly.MachineAssembly.AssemblyBomMass.Point(sectionArea * length * 1e-9 * 7850,
      materia.cad.modeling.Vector(0, railY, screwStart + length / 2)));
    configureAssembly();
  }

  /** Construct an axis whose carriage is supported by a catalog-backed profile rail. The
   * ordinary constructor keeps the LM8UU round-rod guide for compatibility. */
  public static function forRailProfile(designation:String,
      motorFrame:Int = 23,
      screwDiameter:Float = 10,
      stroke:Float = 200,
      ?bearingDesignation:String,
      margin:Float = 30,
      ?thread:LeadScrewThread):LinearAxis return LinearAxis(motorFrame,
    screwDiameter,
    stroke,
    bearingDesignation,
    margin,
    thread,
    designation);

  static function matchingBearing(bore:Float):DeepGrooveBearing {
    for (designation in DeepGrooveBearing.catalog().designations()) {
      if (Math.abs(DeepGrooveBearing.catalog()
        .get(designation).bore - bore) < 1e-9) {
        return DeepGrooveBearing.metric(designation);
      }
    }
    throw 'No catalog deep groove bearing has a ${Dimension.format(bore)} mm bore to match the screw';
  }

  /** Compatibility model using the unprefixed ids. */
  public function assembly():AssemblyModel {
    final model = AssemblyModel();
    addTo(model, "");
    return model;
  }

  function configureAssembly():Void {
    addComponent("motor", motor);
    addComponent("coupling", coupling);
    addComponent("screw", screw);
    addComponent("carriage", carriage);
    addComponent("leadNut", nut);
    addMate("coupling", "continuous", "motor", "shaftTip", "coupling", "axis");
    addMate("coupling-screw", "fixed", "coupling", "axis", "screw", "input");
    addMateOnAxis("carriage-slide",
      "prismatic",
      "motor",
      "shaftTip",
      "carriage",
      "bore",
      {
        axis: AssemblyVector(0, 1, 0),
        value: travelMin,
        // The carriage can pass either end of its stroke by the end margin before it meets a bearing housing.
        limits: {lower: travelMin, upper: travelMax, velocity: null, effort: null, overtravel: margin}
      });
    // The screw's thread sets the ratio: the carriage moves along the screw's turning axis.
    addTransmission("lead-screw",
      "carriage-slide",
      "coupling",
      Transmission.LeadScrew("screw", "leadNut"),
      Same,
      travelMin);
    addMate("nut-carriage", "fixed", "carriage", "nutMount", "leadNut", "mountFace");
    exposeConnector("motorShaft", "motor", "shaftTip");
    exposeConnector("carriageBore", "carriage", "bore");
    exposeConnector("screwOutput", "screw", "output");
    if (railGuide == null) {
      addComponent("guideBearingA", guideBearingA);
      addComponent("guideBearingB", guideBearingB);
      addMate("guide-bearing-a", "fixed", "carriage", "guideA", "guideBearingA", "axis");
      addMate("guide-bearing-b", "fixed", "carriage", "guideB", "guideBearingB", "axis");
      final poseGuideA:AssemblyFrame = AssemblyFrame(-guideSpacing, 0, screwStart, 0, 0, 0, 1);
      final poseGuideB:AssemblyFrame = AssemblyFrame(guideSpacing, 0, screwStart, 0, 0, 0, 1);
      addComponent("guideRodA", guideRodA, poseGuideA);
      addComponent("guideRodB", guideRodB, poseGuideB);
      exposeConnector("guideA", "guideRodA", "input");
      exposeConnector("guideB", "guideRodB", "input");
    } else {
      final profileRailPose:AssemblyFrame = AssemblyFrame(0, carriage.railMountY, screwStart + railGuideOffset, 0, 0,
        0, 1);
      addComponent("profileRail", railGuide.rail, profileRailPose);
      for (i in 0...railGuide.blocks.length) {
        final blockId = 'profileBlock${i + 1}';
        addComponent(blockId, railGuide.blocks[i]);
        addMate('profile-block-carriage-$i', "fixed", "carriage", "railMount", blockId, "rail");
        addConstraintOnAxis('profile-block-rail-$i',
          "prismatic",
          "profileRail",
          "axis",
          blockId,
          "rail",
          {axis: AssemblyVector(0, 1, 0)});
      }
    }
    final depth = flangeBearingA.housing.depth;
    // Housing A: mounting face (local z=0) toward the motor.
    final poseA:AssemblyFrame = AssemblyFrame(0, 0, screwStart + bearingAPosition - depth / 2, 0, 0, 0, 1);
    // Housing B: turned half a turn about X so its mounting face points at the far end.
    final poseB:AssemblyFrame = AssemblyFrame(0, 0, screwStart + bearingBPosition + depth / 2, 1, 0, 0, 0);
    addFlangeAssembly("flangeA", flangeBearingA, poseA);
    addFlangeAssembly("flangeB", flangeBearingB, poseB);
  }

  function addFlangeAssembly(prefix:String, flange:FlangeBearingAssembly, pose:AssemblyFrame):Void {
    final housingId = '$prefix-housing';
    final bearingId = '$prefix-bearing';
    addComponent(housingId, flange.housing, pose);
    addComponent(bearingId, flange.bearing);
    addMate('$prefix-bearing-seat', "fixed", housingId, "bore", bearingId, "axis");
    exposeConnector('$prefix-bearingAxis', bearingId, "axis");
    for (i in 1...5) {
      final bolt = flange.housing.connector('bolt$i').frame;
      addMemberConnector(housingId,
        'bolt${i}Head',
        AssemblyFrame(bolt.x, bolt.y, bolt.z + flange.housing.depth, bolt.qx, bolt.qy, bolt.qz, bolt.qw));
      final screwId = '$prefix-screw$i';
      addComponent(screwId, flange.screw);
      addMate('$screwId-seat', "fixed", housingId, 'bolt${i}Head', screwId, "head");
    }
  }

  /** Set travel from the carriage's lower limit; AssemblyState propagates the screw coupling. */
  public function setTravel(state:AssemblyState, travel:Float, prefix:String = ""):Void {
    if (!Math.isFinite(travel) || travel < 0 || travel > stroke) throw "Linear axis travel is outside its stroke";
    state.setJoint(MachineAssembly.join(prefix, "carriage-slide"), travelMin + travel);
    state.forwardKinematics();
  }

  /** The rail as a BOM line: its profile cut to the screw length. */
  public function railBomItem():BomItem {
    final lengthText = Dimension.format(length);
    return {
      partNumber: '${rail.designation}-L$lengthText',
      fingerprint: materia.machine.component.BomRevision.fingerprint([
        "linear-axis-rail",
        "steel",
        materia.machine.component.ComponentNumberKey.encode(rail.width),
        materia.machine.component.ComponentNumberKey.encode(rail.height),
        materia.machine.component.ComponentNumberKey.encode(rail.wall),
        materia.machine.component.ComponentNumberKey.encode(length)
      ].join("|"), 1),
      description: '${rail.description}, $lengthText mm long',
      quantity: 1,
      material: "steel",
      procurement: Buy(null, null, null),
      maturity: "Stated",
      requirements: [
        materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, rail.width),
        materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, rail.height),
        materia.machine.component.Procurement.ProcurementCodec.requirement("wall", "mm", null, null, rail.wall),
        materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length),
        materia.machine.component.Procurement.ProcurementCodec.choice("material", "steel")
      ]
    };
  }

  public function bom():Bom return billOfMaterials();

  /** Instance id to component, for geometry generation by a preview or exporter. Excludes the
   * frame rail, which is generated through `frame.geometry("rail")` instead.
   */
}
