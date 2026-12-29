package materia.machine.testing;

import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.cad.parametric.recording.Outline;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.Sense.SenseTools;
import materia.machine.assembly.Transmission;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrew;
import materia.machine.motion.LeadScrewNut;
import materia.machine.motion.LeadScrewThread;
import materia.machine.motion.LeadScrewThread.LeadScrewThreadFamily;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.NemaStepper;
import materia.machine.motion.PowerSupply;
import materia.machine.motion.ScrewSupport;
import materia.machine.motion.ShaftCoupling;
import materia.machine.standard.ClearanceFit;
import materia.machine.standard.DeepGrooveBearing;
import materia.machine.structural.TSlotExtrusion;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingBeltProfile;
import materia.machine.motion.transmission.TimingPulley;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.toolpath.tool.CutterProfile;
import materia.toolpath.tool.Tool;

private typedef FoldedZDriveSpec = {
  axis:RouterAxisSpec,
  thread:LeadScrewThread,
  xc:Float,
  screwY:Float,
  xPlateBottom:Float,
  bracketPose:AssemblyFrame,
  bracketTop:Float,
  shaft:Float
}

/** A cut length of T-slot extrusion, running along local +Z from z=0 with its section centred. */
private class CncRouterExtrusionMember extends MachineComponent {

  public function new(public final profile:TSlotExtrusion, public final length:Float) {
    if (!(length > 0)) throw "Extrusion member needs a positive length";
    super('${profile.designation}-L${Dimension.format(length)}',
      '${profile.description}, ${Dimension.format(length)} mm long',
      "aluminium 6061",
      true);
    final terms = [
      materia.machine.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, profile.size),
      materia.machine.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, profile.height),
      materia.machine.component.Procurement.ProcurementCodec.requirement("slotWidth", "mm", null, null,
        profile.slotWidth),
      materia.machine.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length)
    ];
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), terms));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", profile.family == null ? "Assumed" : "Stated")
      .setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> {
    if (profile.sectionVariantId != null) return null;
    final number = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [
      profile.designation,
      materialSpec(),
      number(length),
      number(profile.size),
      number(profile.height),
      number(profile.slotWidth),
      number(profile.slotDepth),
      number(profile.throatDepth),
      number(profile.tWidth),
      number(profile.headDepth),
      number(profile.boreDiameter)
    ];
    for (face in 0...4) {
      inputs.push("face" + face);
      for (slot in profile.slotPositions(face)) inputs.push(number(slot));
    }
    inputs.push("bores");
    for (bore in profile.boreCentres()) {
      inputs.push(number(bore.x));
      inputs.push(number(bore.y));
    }
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail != Envelope) return profile.record(b, length);
    final x = profile.size / 2;
    final y = profile.height / 2;
    return b.label(b.boxBetween(-x, x, -y, y, 0, length), "Envelope");
  }
}

/** Optional motor-mount cutout and workpiece flag for `RouterPlate`. */
typedef RouterPlateOptions = {
  ?motor:NemaStepper,
  ?motorFace:AssemblyFrame,
  ?workpiece:Bool
}

/** A rectangular plate or block standing on its base (z=0), centred on its origin. */
class RouterPlate extends MachineComponent {
  /** The motor this plate mounts, or null: its pilot and bolt holes go through the plate. */
  public final motor:Null<NemaStepper>;
  /** The motor's face in the plate's frame, its shaft pointing into the plate. */
  public final motorFace:Null<AssemblyFrame>;

  public function new(drawing:Null<String>,
      public final width:Float,
      public final depth:Float,
      public final height:Float,
      material:String,
      name:String,
      ?options:RouterPlateOptions) {
    final motor = options?.motor;
    final motorFace = options?.motorFace;
    final workpiece = options?.workpiece ?? false;
    if (!(width > 0) || !(depth > 0) || !(height > 0)) throw "Plate needs positive dimensions";
    if ((motor == null) != (motorFace == null)) throw "A motor mount needs both the motor and where its face sits";
    super('${name.toUpperCase()}-${Dimension.format(width)}x${Dimension.format(depth)}x${Dimension.format(height)}'
      + (motor
      == null ? "" : '-NEMA${motor.spec.frame}'),
      name,
      material,
      true);
    this.motor = motor;
    this.motorFace = motorFace;
    if (drawing != null) declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(workpiece ? NotSupplied : Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override function get_bom():materia.machine.component.BomItem {
    final item = super.get_bom();
    if (drawingNumber != null) return item;
    return {
      partNumber: "STOCK-" + description.toUpperCase().replace(" ", "-")
        + "-" + Dimension.format(width) + "x" + Dimension.format(depth) + "x" + Dimension.format(height),
      description: item.description,
      quantity: item.quantity,
      material: item.material,
      familyId: item.familyId,
      manufacturingVariant: item.manufacturingVariant,
      manufacturingProcess: item.manufacturingProcess,
      typeId: item.typeId,
      valuesKey: item.valuesKey,
      fingerprint: item.fingerprint,
      procurement: item.procurement,
      maturity: item.maturity,
      requirements: item.requirements,
      properties: item.properties,
      measure: item.measure,
      cuts: item.cuts
    };
  }

  override public function revisionFingerprint():Null<String> {
    final key = materia.machine.component.ComponentNumberKey.encode;
    final inputs = [
      drawingNumber ?? "RouterStock",
      materialSpec(),
      key(width),
      key(depth),
      key(height)
    ];
    if (motor != null && motorFace != null) {
      final motorRevision = motor.bom.fingerprint;
      if (motorRevision == null) return null;
      inputs.push(motorRevision);
      inputs.push(materia.machine.gantry.GantryParts.GantryPlate.frameKey(motorFace));
    }
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final plate = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate");
    final mounted = motor;
    final face = motorFace;
    if (mounted == null || face == null || detail == Envelope) return plate;
    final holes = materia.machine.component.MountingHoles.placed(mounted.mountingHoles(width + depth + height), face);
    return b.label(b.holes(plate, holes), "Motor mounting");
  }
}

/** Bearing seat at the top of the Z carriage, bored for the screw's 6000 bearing. */
class FoldedZBearingPlate extends MachineComponent {
  public function new(drawing:String, public final holeY:Float) {
    super("FOLDED-Z-BEARING-PLATE", "Folded Z screw bearing plate", "aluminium 6061", true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    final inputs = [drawingNumber, materialSpec(), materia.machine.component.ComponentNumberKey.encode(holeY)];
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(b.boxBetween(-35, 35, -24.5, 24.5, 0, 8), "Plate");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [b.cylinderZ(13, -1, 10, 0, holeY)], ["Bearing bore"]), "Bored plate");
  }
}

/** Two short webs lead from the screw bearing to a motor pad forward and to its right. */
class FoldedZMotorPlate extends MachineComponent {
  /** Total X adjustment; its projection onto the screw-to-motor line tensions the loop. */
  public static inline final TENSION_TRAVEL:Float = 5.0;
  public function new(drawing:String, public final motor:NemaStepper, public final x:Float, public final y:Float) {
    super("FOLDED-Z-MOTOR-PLATE", "Folded Z motor plate", "aluminium 6061", true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    final inputs = [
      drawingNumber,
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(x),
      materia.machine.component.ComponentNumberKey.encode(y)
    ];
    final motorRevision = motor.bom.fingerprint;
    if (motorRevision == null) return null;
    inputs.push(motorRevision);
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(b.unionAll([
      b.label(b.boxBetween(-6, x + 6, 12, 28, 0, 8), "Bearing web"),
      b.label(b.boxBetween(x - 8, x + 8, y - 6, 26, 0, 8),
        "Motor web"),
      b.label(b.boxBetween(x - 35, x + 35, y - 35, y + 35, 0, 8), "Motor pad")
    ]), "Plate");
    if (detail == Envelope) return body;
    final slots = [slot(b, x, y, (motor.spec.pilotDiameter + 0.2) / 2)];
    final labels = ["Pilot slot"];
    for (k => bolt in motor.boltPattern()) {
      slots.push(slot(b, x + bolt.x, y + bolt.y, motor.mountScrew(10).clearanceDiameter(ClearanceFit.Medium) / 2));
      labels.push('Bolt slot ${k + 1}');
    }
    return b.label(b.cutAll(body, slots, labels), "Slotted plate");
  }
  /** A slot `TENSION_TRAVEL` long along X about (`x`, `y`): two end circles and the box between them. */
  static function slot(b:DocumentBuilder, x:Float, y:Float, radius:Float):Feature return b.unionAll([
    b.cylinderZ(radius, -1, 10, x - TENSION_TRAVEL / 2, y),
    b.cylinderZ(radius, -1, 10, x + TENSION_TRAVEL / 2, y),
    b.boxBetween(x - TENSION_TRAVEL / 2, x + TENSION_TRAVEL / 2, y - radius, y + radius, -1, 10)
  ]);
}

/**
 * L-shaped bracket that hangs from a gantry upright, outside the frame, and carries the Y lead
 * nut. Origin: below the upright's centre on the floor; `side` is +1 for the right (+X) side and
 * -1 for the left. The screw passes along Y through the bore at x = side·35, z = 30.
 */
class YNutBracket extends MachineComponent {

  public function new(drawing:String, public final side:Int) {
    if (side != 1 && side != -1) throw "Nut bracket side must be 1 or -1";
    super('YNUT-BRACKET-${side > 0 ? "R" : "L"}',
      'Y lead-nut bracket, ${side > 0 ? "right" : "left"}',
      "aluminium 6061",
      true);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    declareDrawingNumber(drawing);
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    '$side'
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final tab = b.label(b.boxBetween(side * 33 - 27, side * 33 + 27, -20, 20, 53, 63), "Tab");
    final leg = b.label(b.boxBetween(side * 41 - 19, side * 41 + 19, -20, 20, 15, 63), "Leg");
    final body = b.label(b.unionAll([tab, leg]), "Bracket");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body,
      [b.cylinderAlong(Vector(side * 35, 0, CncRouterFixture.Y_SCREW_Z), Vector.Y(),
      CncRouterFixture.SCREW_CLEARANCE, -25, 25)],
      ["Screw clearance"]), "Bored bracket");
  }
}

/** Block on the back of the X carriage plate that carries the X lead nut between the gantry beams. */
class XNutBracket extends MachineComponent {
  public function new(drawing:String) {
    super("XNUT-BRACKET", "X lead-nut bracket", "aluminium 6061", true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec()
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // From the carriage plate's back face (y = -33) to past the screw (y = 0), inside the beam gap.
    final body = b.label(b.boxBetween(-20, 20, -33, 12, CncRouterFixture.X_SCREW_Z - 10,
      CncRouterFixture.X_SCREW_Z + 10),
      "Block");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body,
      [b.cylinderAlong(Vector(-25, 0, CncRouterFixture.X_SCREW_Z), Vector.X(), CncRouterFixture.SCREW_CLEARANCE, 0,
      50)],
      ["Screw clearance"]), "Bored block");
  }
}

/**
 * Block on the back of the X carriage plate that clamps the lower strand of the X belt between the
 * gantry beams. The strand runs through it at height `strandZ`; it ends `far` behind the gantry's
 * centre plane, past the belt's far edge. The upper strand passes above it.
 */
class XBeltBracket extends MachineComponent {

  public function new(drawing:String, public final far:Float, public final strandZ:Float) {
    super('XBELT-BRACKET-F${Dimension.format(far)}-Z${Dimension.format(strandZ)}',
      "X belt clamp bracket",
      "aluminium 6061",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(far),
    materia.machine.component.ComponentNumberKey.encode(strandZ)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder,
      detail:ComponentDetail):Null<Feature> // From the carriage plate's back face (y = -33) to past the belt, 13 mm tall about the strand.
    return b.label(b.boxBetween(-20, 20, -33, far, strandZ - 6, strandZ + 7), "Block");
}

/**
 * Bracket on a gantry upright like `YNutBracket`, but clamping the lower strand of the Y belt on its
 * side: the strand runs through the leg, and a slot lets the upper strand, at height `upperZ`,
 * pass. The belt runs along Y at x = side·35 from the upright.
 */
class YBeltBracket extends MachineComponent {

  public function new(drawing:String, public final side:Int, public final upperZ:Float) {
    if (side != 1 && side != -1) throw "Belt bracket side must be 1 or -1";
    super('YBELT-BRACKET-${side > 0 ? "R" : "L"}-Z${Dimension.format(upperZ)}',
      'Y belt bracket, ${side > 0 ? "right" : "left"}',
      "aluminium 6061",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    '$side',
    materia.machine.component.ComponentNumberKey.encode(upperZ)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final tab = b.label(b.boxBetween(side * 33 - 27, side * 33 + 27, -20, 20, 53, 63), "Tab");
    final leg = b.label(b.boxBetween(side * 41 - 19, side * 41 + 19, -20, 20, 15, 63), "Leg");
    final body = b.label(b.unionAll([tab, leg]), "Bracket");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [b.boxBetween(side * 35 - 5, side * 35 + 5, -30, 30, upperZ - 2.5, upperZ + 2.5)],
      ["Strand slot"]),
      "Slotted bracket");
  }
}

/** Pin an idler pulley turns on. Origin: its base, with the pin along +Z. */
class BeltAxle extends MachineComponent {

  public function new(drawing:String, public final diameter:Float, public final length:Float) {
    if (!(diameter > 0) || !(length > 0)) throw "Belt axle needs a positive diameter and length";
    super('AXLE-D${Dimension.format(diameter)}-L${Dimension.format(length)}',
      'Idler axle, ${Dimension.format(diameter)} mm',
      "steel",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("turning")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> {
    final inputs = [
      drawingNumber,
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(diameter),
      materia.machine.component.ComponentNumberKey.encode(length)
    ];
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(diameter / 2, 0, length), "Axle");
}

/** Block clamping the spindle to the front of the Z plate. Origin on the spindle axis at the clamp's base. */
class SpindleClamp extends MachineComponent {
  /** Distance from the spindle axis back to the Z plate's front face. */
  public final reach:Float;

  public function new(drawing:String, public final spindleDiameter:Float, reach:Float) {
    super('SPINDLE-CLAMP-D${Dimension.format(spindleDiameter)}',
      'Spindle clamp for a ${Dimension.format(spindleDiameter)} mm spindle',
      "aluminium 6061",
      true);
    this.reach = reach;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(spindleDiameter),
    materia.machine.component.ComponentNumberKey.encode(reach)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final wall = 10.0;
    final front = spindleDiameter / 2 + wall;
    final half = spindleDiameter / 2 + wall + 4;
    final body = b.label(b.boxBetween(-half, half, -front, reach, 0, 50), "Block");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [b.cylinderZ(spindleDiameter / 2, -1, 51)], ["Spindle bore"]), "Clamp");
  }
}

/**
 * Air-cooled router spindle with an ER11 collet nut. Origin at the bottom of the collet nut on the
 * spindle axis, which runs along +Z; the `nose` connector is there and points down the tool.
 */
class RouterSpindle extends MachineComponent {
  public static inline final DIAMETER:Float = 52;
  public static inline final NUT_LENGTH:Float = 20;
  public static inline final BODY_LENGTH:Float = 120;

  public function new() {
    super("SPINDLE-D52-ER11", "Router spindle, 52 mm, ER11 collet", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null), [
      materia.machine.component.Procurement.ProcurementCodec.requirement("diameter", "mm", null, null, 52),
      materia.machine.component.Procurement.ProcurementCodec.choice("collet", "ER11")
    ]));
    addFacet(materia.machine.component.EngineeringMetadata.assumed(""));
    addConnector("nose", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    "RouterSpindle",
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(DIAMETER),
    materia.machine.component.ComponentNumberKey.encode(NUT_LENGTH),
    materia.machine.component.ComponentNumberKey.encode(BODY_LENGTH),
    "ER11"
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  /** `cutter` in this spindle: the collet nut above the nose rides with the tool, in metres. */
  public function holding(cutter:CutterProfile):CutterProfile return cutter.withHolder(0.018, 0.008).withHolder(0.024,
    (NUT_LENGTH - 8) / 1000);

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(b.cylinderZ(DIAMETER / 2, NUT_LENGTH, NUT_LENGTH + BODY_LENGTH), "Body");
    if (detail == Envelope) return body;
    return b.label(b.unionAll([
      b.label(b.cylinderZ(9, 0, 8), "Collet tip"),
      b.label(b.cylinderZ(12, 8, NUT_LENGTH), "Collet nut"),
      body,
      b.label(b.cylinderZ(DIAMETER / 2 - 6, NUT_LENGTH + BODY_LENGTH, NUT_LENGTH + BODY_LENGTH + 10), "Rear cap")
    ]), "Spindle");
  }
}

/** Flat end mill. Origin at the tip on the tool axis, which runs up along +Z; `tip` is there. */
class EndMill extends MachineComponent {
  /** Length out of the collet. */
  public final stickout:Float;
  /** Cutting edges around the mill. */
  public final flutes:Int;

  public function new(public final diameter:Float, public final fluteLength:Float, stickout:Float, flutes:Int) {
    if (!(diameter > 0) || !(fluteLength > 0) || !(stickout >= fluteLength)
      || flutes < 1) {
      throw "End mill needs a positive diameter, flutes within its stickout and at least one flute";
    }
    super('ENDMILL-D${Dimension.format(diameter)}-F${Dimension.format(fluteLength)}-L${Dimension.format(stickout)}-Z$flutes',
      'Flat end mill, ${Dimension.format(diameter)} mm, $flutes flutes',
      "steel",
      true);
    this.stickout = stickout;
    this.flutes = flutes;
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    addConnector("tip", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  /** The cutter as the stock simulation sees it, in metres: flutes, then the relieved shank. */
  public function cutter():CutterProfile return CutterProfile.flat(diameter / 1000,
    fluteLength / 1000).withShank((diameter - 0.4) / 1000,
    (stickout - fluteLength) / 1000);

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint([
      "EndMill",
      materialSpec(),
      number(diameter),
      number(fluteLength),
      number(stickout)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    // The shank continues into the collet; only the visible part is modelled.
    if (detail == Envelope) return b.label(b.cylinderZ(diameter / 2, 0, stickout), "Envelope");
    return b.label(b.unionAll([
      b.label(b.cylinderZ(diameter / 2, 0, fluteLength), "Flutes"),
      b.label(b.cylinderZ(diameter / 2 - 0.2, fluteLength, stickout), "Shank")
    ]), "End mill");
  }
}

/** Twist drill with a 118° point. Origin at the point on the tool axis, which runs up along +Z. */
class TwistDrill extends MachineComponent {
  public static inline final POINT_ANGLE:Float = 118;
  /** Length out of the collet. */
  public final stickout:Float;

  public function new(public final diameter:Float, public final fluteLength:Float, stickout:Float) {
    if (!(diameter > 0) || !(fluteLength > pointHeight(diameter)) || !(stickout
      >= fluteLength)) {
      throw "Twist drill needs a positive diameter and flutes past its point, within its stickout";
    }
    super('DRILL-D${Dimension.format(diameter)}-F${Dimension.format(fluteLength)}-L${Dimension.format(stickout)}',
      'Twist drill, ${Dimension.format(diameter)} mm',
      "steel",
      true);
    this.stickout = stickout;
    addFacet(materia.machine.component.ProcurementIntent(Buy(null, null, null)));
    addConnector("tip", Mount, AssemblyFrames.axial(0, 0, 0));
  }

  /** Height of the conical point. */
  public static function pointHeight(diameter:Float):Float return diameter
    / 2 / Math.tan(POINT_ANGLE / 2 * Math.PI / 180);

  /** The cutter as the stock simulation sees it, in metres: point and flutes, then the shank. */
  public function cutter():CutterProfile return CutterProfile.vee(diameter / 1000,
    POINT_ANGLE * Math.PI / 180,
    fluteLength / 1000).withShank(diameter / 1000,
    (stickout - fluteLength) / 1000);

  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    if (detail == Envelope) return b.label(b.cylinderZ(diameter / 2, 0, stickout), "Envelope");
    final r = diameter / 2;
    return b.label(Outline(0, 0).line(r, pointHeight(diameter)).line(r, stickout).line(0, stickout).close()
      .turned(b), "Twist drill");
  }
}

/** Round spacer standing a motor off its mount, bored for the screw that holds it. Origin: one end, along +Z. */
class Standoff extends MachineComponent {

  public function new(drawing:String, public final diameter:Float, public final length:Float, public final bore:Float) {
    if (!(bore > 0)
      || !(diameter > bore) || !(length > 0)) {
      throw "Standoff needs a bore inside a positive diameter and length";
    }
    super('STANDOFF-D${Dimension.format(diameter)}-L${Dimension.format(length)}',
      'Standoff ${Dimension.format(diameter)} x ${Dimension.format(length)} mm',
      "aluminium 6061",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("turning")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(diameter),
    materia.machine.component.ComponentNumberKey.encode(length),
    materia.machine.component.ComponentNumberKey.encode(bore)
  ].join("|"), 1);
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final body = b.label(b.cylinderZ(diameter / 2, 0, length), "Standoff");
    if (detail == Envelope) return body;
    return b.label(b.cutAll(body, [b.cylinderZ(bore / 2, -0.1, length + 0.1)], ["Bore"]), "Bored standoff");
  }
}

/**
 * Step clamp holding the stock's edge to the spoilboard. Origin on the spoilboard under the stock
 * edge; the clamp reaches 8 mm over the stock along -X and stands on a riser outboard along +X.
 */
class ToeClamp extends MachineComponent {

  public function new(public final stockHeight:Float) {
    super('TOE-CLAMP-H${Dimension.format(stockHeight)}', "Step clamp", "steel", true);
    addFacet(materia.machine.component.ProcurementIntent(NotSupplied));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }

  override public function revisionFingerprint():Null<String> {
    final number = materia.machine.component.ComponentNumberKey.encode;
    return materia.machine.component.BomRevision.fingerprint(["ToeClamp", materialSpec(),
      number(stockHeight)].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;

  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final bar = b.label(b.boxBetween(-8, 42, -12.5, 12.5, stockHeight, stockHeight + 10), "Bar");
    final riser = b.label(b.boxBetween(30, 42, -12.5, 12.5, 0, stockHeight), "Riser");
    if (detail == Envelope) return b.label(b.unionAll([bar, riser]), "Envelope");
    return b.label(b.unionAll([
      bar,
      riser,
      b.label(b.cylinderZ(4, 0, stockHeight + 18, 17, 0), "Stud"),
      b.label(b.cylinderZ(7, stockHeight + 10, stockHeight + 16, 17, 0), "Nut")
    ]), "Toe clamp");
  }
}

/**
 * Travel of one linear axis, in millimetres. Its speed and acceleration are its motors' and
 * screws', worked out from the parts.
 */
typedef RouterAxisSpec = materia.machine.assembly.AxisBuilder.AxisSpec;

/**
 * Desktop three-axis gantry router: a 4040 T-slot frame with a plywood spoilboard, a gantry on
 * MGN12 rails along Y, an X carriage along the gantry beams and a Z slide carrying a 52 mm
 * spindle with a 6 mm end mill. A block of aluminium stock is clamped in the middle of the bed.
 *
 * Joints `x`, `y` and `z` are prismatic and read in machine coordinates, in millimetres: the
 * machine origin is the front-left corner of travel with Z at the top, so the spindle nose sits at
 * `noseAt(x, y, z)` in the assembly frame (floor at z = 0, bed centred on the origin).
 * Each motor turns its lead screw through a shaft coupling, on a continuous joint coupled to its
 * axis by the screw's lead: Y has two, one on each side of the gantry. The motors are the screw
 * joints' actuators, so each axis is as fast as its motors turn its screws, and accelerates as
 * hard as their torque, through the screws' efficiency, moves its mass and turns its screws.
 *
 * With `belts`, X and Y run on GT2 belts instead: a 20-tooth pulley on each motor and an idler of the
 * same size at the far end, Y with one belt per side, each clamped on one strand to the carriage.
 * The pulleys turn on continuous joints coupled to their axes by their pitch radius, so the same
 * motors give the speed and acceleration a belt does. Z keeps its screw.
 */
class CncRouterFixture extends AxisBuilder {
  public static inline final PROFILE:String = "HFS5-4040";
  public static inline final RAIL:String = "MGN12C";
  /** Frame: side members along Y at x = ±SIDE_X, cross members along X; 40 mm tall, on the floor. */
  public static inline final SIDE_X:Float = 260;
  public static inline final FRAME_LENGTH:Float = 640;
  public static inline final SPOILBOARD_TOP:Float = 58;
  /** Stock block, centred on the bed. */
  public static inline final STOCK_WIDTH:Float = 120;
  public static inline final STOCK_DEPTH:Float = 90;
  public static inline final STOCK_HEIGHT:Float = 20;
  public static final STOCK_TOP:Float = SPOILBOARD_TOP + STOCK_HEIGHT;
  /**
   * The spindle nose at machine zero, in the assembly frame. Machine coordinates name where the
   * nose (the gauge line) is; each tool hangs its own length below it, applied by G43.
   */
  public static inline final MACHINE_ZERO_X:Float = -150;
  public static inline final MACHINE_ZERO_Y:Float = -150;
  public static inline final MACHINE_ZERO_Z:Float = 162;
  /** Offset of the tool axis in front of the gantry's centre plane. */
  public static inline final TOOL_OFFSET_Y:Float = 116;
  public static inline final SCREW_CLEARANCE:Float = 5.5;
  public static inline final Y_SCREW_Z:Float = 30;
  public static inline final X_SCREW_Z:Float = 198;
  /** Belt drive: teeth on every pulley, belt width, and motor plate thickness. */
  public static inline final BELT_TEETH:Int = 20;
  public static inline final BELT_WIDTH:Float = 6;
  static inline final BELT_PLATE:Float = 8;
  /** Y belts run in the vertical plane x = ±Y_BELT_X, pulley centres ±Y_BELT_END from the middle in y. */
  public static inline final Y_BELT_X:Float = 295;
  public static inline final Y_BELT_END:Float = 320;
  /** The X belt runs in the gantry's gap, pulley centres ±X_BELT_END from the middle in x. */
  public static inline final X_BELT_END:Float = 222;

  public final motorY:NemaStepper;
  /** True when X and Y run on belts instead of lead screws. */
  public final belts:Bool;
  /** A 2:1 shaft-belt Z drive with its motor below the gantry. */
  public final foldedZ:Bool;
  public final spindle = RouterSpindle();
  /** The tool in the spindle, tool 1. */
  public final tool = EndMill(6, 22, 30, 2);
  /** Tool 2, loaded by hand when a program calls for it. */
  public final drill = TwistDrill(5.5, 28, 40);
  public final specs:Array<RouterAxisSpec> = [
    {id: "x", lower: 0, upper: 300, initial: 150},
    {id: "y", lower: 0, upper: 300, initial: 150, rackingTolerance: 0.5},
    {id: "z", lower: -80, upper: 0, initial: 0}
  ];
  /** The stepper drivers' supply, as on most desktop routers. */
  public static inline final SUPPLY_VOLTS:Float = 24;
  /**
   * Nominal wiring of the stepper drivers: 16 microsteps per full step, the usual setting of
   * desktop drivers, on a controller generating 40 kHz step edges (the RKD6 board's software step
   * tick, `robot/runtime/DEVICE_PROTOCOL.md`). Together they cap each axis: a NEMA 23 at 16
   * microsteps is 3200 steps a turn, so 40 kHz turns it 78.5 rad/s, 12.5 turns a second.
   */
  public static inline final MICROSTEPS:Int = 16;
  public static inline final STEP_TICK_HZ:Int = 40000;

  public function new(belts:Bool = false, foldedZ:Bool = false) {
    super();
    this.belts = belts;
    this.foldedZ = foldedZ;
    motorY = NemaStepper.frame(23);
    group("Frame");
    final shaft = motorY.variant.shaftLength;
    final profile = TSlotExtrusion.forProfile(PROFILE);
    final railSpec = LinearRailBlock.metric(RAIL).spec;
    final railTop = 40 + railSpec.railHeight;
    final thread = LeadScrewThread(MetricTrapezoidal, 10, 2);

    // Fixed frame and bed.
    final up = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final alongY = [0.0, 1, 0];
    final halfFrame = FRAME_LENGTH / 2;
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      group("Frame");
      place('side$name',
        CncRouterExtrusionMember(profile, FRAME_LENGTH),
        AxisBuilder.orient(side * SIDE_X, -halfFrame, 20, up, alongY));
      group("Y axis");
      place('railY$name',
        LinearRail.metric(RAIL, FRAME_LENGTH - 40),
        AxisBuilder.orient(side * SIDE_X, -halfFrame + 20, railTop, up, alongY));
      if (belts) {
        mountBeltY(side, name, shaft);
        continue;
      }
      // The motor stands behind its plate with the shaft pointing forward through it.
      final motorPose = AxisBuilder.orient(side * 295, halfFrame + 8, Y_SCREW_Z, up, [0, -1, 0]);
      final platePose = AssemblyFrames.translation(side * 295, halfFrame + 4, 0);
      place('motorPlateY$name',
        RouterPlate("CNC-MOTOR-PLATE-Y-" + name.toUpperCase(),
        66,
        8,
        62,
        "aluminium 6061",
        "Motor plate",
        {motor: motorY, motorFace: AssemblyFrames.compose(AssemblyFrames.inverse(platePose), motorPose)}),
        platePose);
      place('motorY$name', side < 0 ? motorY : NemaStepper.frame(23), motorPose);
    }
    group("Frame");
    final inner = 2 * (SIDE_X - 20);
    for (entry in [
      {id: "crossFront", y: -halfFrame + 20},
      {id: "crossMiddle", y: 0.0},
      {id: "crossBack", y: halfFrame - 20}
    ]) {
      place(entry.id,
        CncRouterExtrusionMember(profile, inner),
        AxisBuilder.orient(-inner / 2, entry.y, 20, up, alongX));
    }
    group("Workholding");
    place("spoilboard",
      RouterPlate("CNC-SPOILBOARD", inner - 10, FRAME_LENGTH - 40, SPOILBOARD_TOP - 40, "birch plywood",
      "Spoilboard"),
      AssemblyFrames.translation(0, 0, 40));
    place("stock",
      RouterPlate(null, STOCK_WIDTH, STOCK_DEPTH, STOCK_HEIGHT, "aluminium 6061", "Stock", {workpiece: true}),
      AssemblyFrames.translation(0, 0, SPOILBOARD_TOP));
    final clamp = ToeClamp(STOCK_HEIGHT);
    place("clampRight", clamp, AssemblyFrames.translation(STOCK_WIDTH / 2, 0, SPOILBOARD_TOP));
    place("clampLeft", clamp, AssemblyFrame(-STOCK_WIDTH / 2, 0, SPOILBOARD_TOP, 0, 0, 1, 0));

    // Gantry, riding the Y rails. yb is the gantry's centre plane at y = 0.
    group("Y axis");
    final yb = MACHINE_ZERO_Y + TOOL_OFFSET_Y;
    final ySpec = specs[1];
    slide(ySpec,
      "railYLeft",
      "blockYLeft",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(-SIDE_X, yb, railTop, up, alongY),
      {x: 0, y: 1, z: 0});
    // The screws' sense follows from the slide's direction, so they are driven once it exists.
    if (!belts) {
      for (side in [-1, 1]) {
        final name = side < 0 ? "Left" : "Right";
        driveRouterScrew(specs[1],
          'screwY$name',
          'motorY$name',
          LeadScrew(thread, FRAME_LENGTH + 8 - shaft - 10),
          AxisBuilder.orient(side * 295, halfFrame + 8 - shaft, Y_SCREW_Z, up, [0, -1, 0]),
          [0, -1, 0]);
      }
    }
    final uprightTop = railTop + railSpec.blockHeight - railSpec.railHeight;
    final upright = RouterPlate("CNC-UPRIGHT-LEFT", 12, 100, 200, "aluminium 6061", "Gantry upright");
    attach("uprightLeft", upright, AssemblyFrames.translation(-SIDE_X, yb, uprightTop), "blockYLeft");
    final beamLength = 2 * (SIDE_X - 6);
    final beamZ = [233.0, 163];
    attach("beamUpper",
      CncRouterExtrusionMember(profile, beamLength),
      AxisBuilder.orient(-beamLength / 2, yb, beamZ[0], up, alongX),
      "uprightLeft");
    attach("beamLower",
      CncRouterExtrusionMember(profile, beamLength),
      AxisBuilder.orient(-beamLength / 2, yb, beamZ[1], up, alongX),
      "uprightLeft");
    // The right upright carries the X motor, so it has the motor's pilot and bolt holes.
    final outside = SIDE_X + 6;
    final uprightRightPose = AssemblyFrames.translation(SIDE_X, yb, uprightTop);
    final motorXPose = AxisBuilder.orient(outside, yb, X_SCREW_Z, up, [-1, 0, 0]);
    attach("uprightRight",
      belts ? RouterPlate("CNC-UPRIGHT-RIGHT", 12, 100, 200, "aluminium 6061",
      "Gantry upright") : RouterPlate("CNC-UPRIGHT-RIGHT",
      12,
      100,
      200,
      "aluminium 6061",
      "Gantry upright",
      {motor: motorY, motorFace: AssemblyFrames.compose(AssemblyFrames.inverse(uprightRightPose), motorXPose)}),
      uprightRightPose,
      "beamUpper");
    attach("blockYRight",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(SIDE_X, yb, railTop, up, alongY),
      "uprightRight");
    if (belts) {
      for (side in [-1, 1]) {
        attach('beltBracketY${side < 0 ? "Left" : "Right"}',
          YBeltBracket((side < 0 ? "CNC-Y-BELT-BRACKET-LEFT" : "CNC-Y-BELT-BRACKET-RIGHT"), side,
          Y_SCREW_Z + beltRadius()),
          AssemblyFrames.translation(side * SIDE_X, yb, 0),
          side < 0 ? "uprightLeft" : "uprightRight");
      }
    } else {
      attach("nutBracketYLeft", YNutBracket("CNC-Y-NUT-BRACKET-LEFT", -1),
        AssemblyFrames.translation(-SIDE_X, yb, 0), "uprightLeft");
      attach("nutBracketYRight", YNutBracket("CNC-Y-NUT-BRACKET-RIGHT", 1),
        AssemblyFrames.translation(SIDE_X, yb, 0), "uprightRight");
    }
    final front = [0.0, -1, 0];
    final railX = 2 * (SIDE_X - 20);
    final railXFace = yb - 20 - railSpec.railHeight;
    group("X axis");
    attach("railXUpper",
      LinearRail.metric(RAIL, railX),
      AxisBuilder.orient(-railX / 2, railXFace, beamZ[0], front, alongX),
      "beamUpper");
    attach("railXLower",
      LinearRail.metric(RAIL, railX),
      AxisBuilder.orient(-railX / 2, railXFace, beamZ[1], front, alongX),
      "beamLower");
    if (belts) {
      mountBeltX(yb, shaft);
    }
    else {
      attach("motorX", NemaStepper.frame(23), motorXPose, "uprightRight");
    }

    // X carriage, riding the X rails on the beams' front faces.
    final xc = MACHINE_ZERO_X;
    final blockFace = railXFace - (railSpec.blockHeight - railSpec.railHeight);
    slide(specs[0],
      "railXUpper",
      "blockXUpper",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(xc, railXFace, beamZ[0], front, alongX),
      {x: 1, y: 0, z: 0});
    if (!belts) {
      driveRouterScrew(specs[0],
        "screwX",
        "motorX",
        LeadScrew(thread, outside - shaft + beamLength / 2 - 4),
        AxisBuilder.orient(outside - shaft, yb, X_SCREW_Z, up, [-1, 0, 0]),
        [-1, 0, 0]);
    }
    final plateThickness = 12.0;
    final xPlateBottom = 128.0;
    final xPlateHeight = 140.0;
    attach("xPlate",
      RouterPlate("CNC-X-CARRIAGE", 120, plateThickness, xPlateHeight, "aluminium 6061", "X carriage plate"),
      AssemblyFrames.translation(xc, blockFace - plateThickness / 2, xPlateBottom),
      "blockXUpper");
    attach("blockXLower",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(xc, railXFace, beamZ[1], front, alongX),
      "xPlate");
    if (belts) {
      attach("beltBracketX",
        XBeltBracket("CNC-X-BELT-BRACKET", BELT_FAR_X(shaft), X_SCREW_Z - beltRadius()),
        AssemblyFrames.translation(xc, yb, 0),
        "xPlate");
    }
    else {
      attach("nutBracketX", XNutBracket("CNC-X-NUT-BRACKET"), AssemblyFrames.translation(xc, yb, 0), "xPlate");
    }
    final xPlateFront = blockFace - plateThickness;
    final railZFace = xPlateFront - railSpec.railHeight;
    final railZ = xPlateHeight;
    group("Z axis");
    final vertical = [0.0, 0, 1];
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      attach('railZ$name',
        LinearRail.metric(RAIL, railZ),
        AxisBuilder.orient(xc + side * 40, railZFace, xPlateBottom, front, vertical),
        "xPlate");
    }
    final xPlateTop = xPlateBottom + xPlateHeight;
    final screwZY = railZFace + 1;
    // The conventional Z motor stands over its screw. The folded variant puts the same motor
    // below the gantry, on a second plate forward and to the right of the screw bearing.
    final bracketPose = AssemblyFrames.translation(xc, blockFace - 24.5, xPlateTop);
    final bracketTop = xPlateTop + 8;
    final coupling = ShaftCoupling(motorY.variant.shaftDiameter, thread.screwDiameter);
    final zFace = bracketTop + 1 + coupling.length / 2 + shaft;
    if (!foldedZ) {
      final motorZPose = AxisBuilder.orient(xc, screwZY, zFace, [0, 1, 0], [0, 0, -1]);
      attach("motorBracketZ",
        RouterPlate("CNC-Z-MOTOR-BRACKET",
        70,
        49,
        8,
        "aluminium 6061",
        "Z motor bracket",
        {motor: motorY, motorFace: AssemblyFrames.compose(AssemblyFrames.inverse(bracketPose), motorZPose)}),
        bracketPose,
        "xPlate");
      final standoff = Standoff("CNC-Z-MOTOR-STANDOFF", 8, zFace - bracketTop,
        motorY.mountScrew(10).clearanceDiameter(ClearanceFit.Medium));
      var corner = 1;
      for (bolt in motorY.boltPattern()) {
        final at = AssemblyFrames.transformPoint(motorZPose, bolt.x, bolt.y, 0);
        attach('standoffZ${corner++}', standoff, AssemblyFrames.translation(at.x, at.y, bracketTop), "motorBracketZ");
      }
      attach("motorZ", NemaStepper.frame(23), motorZPose, "motorBracketZ");
    }
    // Z slide and spindle. The Z blocks sit at the top of their rails at z = 0.
    final zBlock = xPlateTop - railSpec.railEndMargin - railSpec.blockLength / 2 - 0.5;
    final zBlockFace = railZFace - (railSpec.blockHeight - railSpec.railHeight);
    slide(specs[2],
      "railZLeft",
      "blockZLeft",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(xc - 40, railZFace, zBlock, front, vertical),
      {x: 0, y: 0, z: 1});
    if (foldedZ) {
      foldedZDrive({
        axis: specs[2],
        thread: thread,
        xc: xc,
        screwY: screwZY,
        xPlateBottom: xPlateBottom,
        bracketPose: bracketPose,
        bracketTop: bracketTop,
        shaft: shaft
      });
    } else {
      driveRouterScrew(specs[2],
        "screwZ",
        "motorZ",
        LeadScrew(thread, zFace - shaft - (xPlateBottom + 2)),
        AxisBuilder.orient(xc, screwZY, zFace - shaft, [0, 1, 0], [0, 0, -1]),
        [0, 0, -1]);
    }
    final zPlateBottom = zBlock - 50;
    attach("zPlate",
      RouterPlate("CNC-Z-PLATE", 120, plateThickness, 75, "aluminium 6061", "Z plate"),
      AssemblyFrames.translation(xc, zBlockFace - plateThickness / 2, zPlateBottom),
      "blockZLeft");
    attach("blockZRight",
      LinearRailBlock.metric(RAIL),
      AxisBuilder.orient(xc + 40, railZFace, zBlock, front, vertical),
      "zPlate");
    final toolY = yb - TOOL_OFFSET_Y;
    final reach = (zBlockFace - plateThickness) - toolY;
    attach("spindleClamp",
      SpindleClamp("CNC-SPINDLE-CLAMP", RouterSpindle.DIAMETER, reach),
      AssemblyFrames.translation(xc, toolY, zPlateBottom + 5),
      "zPlate");
    group("Spindle and tool");
    attach("spindle", spindle, AssemblyFrames.translation(xc, toolY, MACHINE_ZERO_Z), "spindleClamp");
    attach("tool", tool, AssemblyFrames.translation(xc, toolY, MACHINE_ZERO_Z - tool.stickout), "spindle");
    if (!belts) {
      mountNut("screwYLeft", "nutBracketYLeft", AxisBuilder.orient(-295, yb + 20, Y_SCREW_Z, up, [0, -1, 0]));
      mountNut("screwYRight", "nutBracketYRight", AxisBuilder.orient(295, yb + 20, Y_SCREW_Z, up, [0, -1, 0]));
      mountNut("screwX", "nutBracketX", AxisBuilder.orient(xc + 20, yb, X_SCREW_Z, up, [-1, 0, 0]));
    }
    mountNut("screwZ", "zPlate", AxisBuilder.orient(xc, screwZY, zPlateBottom + 30, [0, 1, 0], [0, 0, 1]));
    if (belts) {
      attachBeltPath("beltX", "beltBracketX", "pulleyX", "idlerX");
      for (name in ["Left", "Right"]) {
        attachBeltPath("beltY" + name,
          "beltBracketY" + name,
          "pulleyY" + name,
          "idlerY" + name);
      }
    }
    // Independent Y contacts support squaring; Z homes upward before lateral travel.
    addHomeSwitch({
      drawingNamespace: "CNC",
      axis: specs[1],
      suffix: "YLeft",
      fixed: "sideLeft",
      moving: "uprightLeft",
      point: [-SIDE_X - 18.0, yb, 70.0],
      size: [40.0, 6.0, 6.0],
      direction: [0.0, 1, 0],
      side: -1,
      transverse: [1.0, 0, 0],
      inductive: true,
      shaft: (belts ? "pulley" : "screw") + "YLeft-turn"
    });
    addHomeSwitch({
      drawingNamespace: "CNC",
      axis: specs[1],
      suffix: "YRight",
      fixed: "sideRight",
      moving: "uprightRight",
      point: [SIDE_X + 18.0, yb, 70.0],
      size: [40.0, 6.0, 6.0],
      direction: [0.0, 1, 0],
      side: -1,
      transverse: [1.0, 0, 0],
      inductive: true,
      shaft: (belts ? "pulley" : "screw") + "YRight-turn",
      seed: 2
    });
    // Put the X contact in the gap behind its plate and ahead of the beam.
    // A contact in front of X lies inside the independent Z plate's sweep.
    addHomeSwitch({
      drawingNamespace: "CNC",
      axis: specs[0],
      suffix: "X",
      fixed: "beamUpper",
      moving: "xPlate",
      point: [xc, blockFace + 6.0, 250.0],
      size: [6.0, 12.0, 6.0],
      direction: [1.0, 0, 0],
      side: -1,
      transverse: [0.0, 1, 0],
      inductive: true,
      shaft: (belts ? "pulleyX-turn" : "screwX-turn")
    });
    addHomeSwitch({
      drawingNamespace: "CNC",
      axis: specs[2],
      suffix: "Z",
      fixed: "xPlate",
      moving: "zPlate",
      point: [xc + 75.0, zBlockFace, zPlateBottom + 35.0],
      size: [40.0, 6.0, 6.0],
      direction: [0.0, 0, 1],
      side: 1,
      transverse: [1.0, 0, 0],
      inductive: true,
      shaft: foldedZ ? "motorZ-turn" : "screwZ-turn"
    });
    homeAfter("x", ["z"]);
    homeAfter("y", ["z"]);
    exposeConnector("nose", "spindle", "nose");
    exposeConnector("toolTip", "tool", "tip");
  }

  /** The Z screw and motor are two distinct shafts joined by one pretensioned belt loop. */
  function foldedZDrive(spec:FoldedZDriveSpec):Void {
    final axis = spec.axis;
    final thread = spec.thread;
    final xc = spec.xc;
    final screwY = spec.screwY;
    final xPlateBottom = spec.xPlateBottom;
    final bracketPose = spec.bracketPose;
    final bracketTop = spec.bracketTop;
    final shaft = spec.shaft;
    final motor = NemaStepper.frame(23);
    final driverTeeth = 40;
    final motorTeeth = 20;
    final first = TimingBelt.twoPulley(GT2, driverTeeth, motorTeeth, Math.sqrt(70 * 70 + 70 * 70), BELT_WIDTH);
    final target = first.toothLength();
    var low = 96.0;
    var high = 102.0;
    for (_ in 0...40) {
      final middle = (low + high) / 2;
      if (TimingBelt.twoPulley(GT2, driverTeeth, motorTeeth, middle, BELT_WIDTH).length < target) low = middle;
      else high = middle;
    }
    final centre = (low + high) / 2;
    final offsetX = 70.0;
    final offsetY = -Math.sqrt(centre * centre - offsetX * offsetX);
    final loop = TimingBelt.twoPulley(GT2, driverTeeth, motorTeeth, centre, BELT_WIDTH);
    final bearing = DeepGrooveBearing.metric("6000");
    attach("motorBracketZ", FoldedZBearingPlate("CNC-FOLDED-Z-BEARING", screwY - bracketPose.y), bracketPose,
      "xPlate");
    attach("bearingZ", bearing, AssemblyFrames.translation(xc, screwY, bracketPose.z), "motorBracketZ");
    attach("foldedMotorPlateZ",
      FoldedZMotorPlate("CNC-FOLDED-Z-MOTOR", motor, offsetX, offsetY),
      AssemblyFrames.translation(xc, screwY, bracketTop),
      "motorBracketZ");
    final screwInput = bracketTop + shaft + 8;
    final beltHeight = screwInput - 11;
    final motorPose = AxisBuilder.orient(xc + offsetX, screwY + offsetY, bracketTop, [0, 1, 0], [0, 0, 1]);
    attach("motorZ", motor, motorPose, "foldedMotorPlateZ");
    final screwPose = AxisBuilder.orient(xc, screwY, screwInput, [0, 1, 0], [0, 0, -1]);
    final screw = LeadScrew(thread, screwInput - (xPlateBottom + 2));
    addComponent("screwZ", screw);
    zeroPoses.set("screwZ", screwPose);
    connect("motorBracketZ", "screwZ");
    addComponent("screwZNut", LeadScrewNut(thread, 4, false));
    final lead = addTransmission("screwZ-lead",
      axis.id,
      "screwZ-turn",
      Transmission.LeadScrew("screwZ", "screwZNut"),
      screwSense(axis.id, [0.0, 0, -1]));
    addMateOnAxis("screwZ-turn",
      "continuous",
      "motorBracketZ",
      "to-screwZ",
      "screwZ",
      "attach-screwZ",
      {axis: AssemblyVector(0, 0, -1), value: lead * axis.initial});
    supportScrew("screwZ-lead", Fixed, Free);
    final screwPulleyPose = AxisBuilder.orient(xc, screwY, beltHeight + 3, [0, 1, 0], [0, 0, -1]);
    attach("pulleyScrewZ",
      TimingPulley(GT2, driverTeeth, thread.screwDiameter, BELT_WIDTH),
      screwPulleyPose,
      "screwZ");
    final motorPulleyPose = AxisBuilder.orient(xc + offsetX, screwY + offsetY, beltHeight - 3, [0, 1, 0], [0, 0, 1]);
    addComponent("pulleyMotorZ", TimingPulley(GT2, motorTeeth, motor.variant.shaftDiameter, BELT_WIDTH));
    zeroPoses.set("pulleyMotorZ", motorPulleyPose);
    connect("motorZ", "pulleyMotorZ");
    addMateOnAxis("motorZ-turn",
      "continuous",
      "motorZ",
      "to-pulleyMotorZ",
      "pulleyMotorZ",
      "attach-pulleyMotorZ",
      {axis: AssemblyVector(0, 0, 1)});
    final cosine = offsetX / centre;
    final sine = offsetY / centre;
    final beltPose = AssemblyFrames.fromRotationMatrix(xc,
      screwY,
      beltHeight,
      [cosine, -sine, 0, sine, cosine, 0, 0, 0, 1]);
    attach("beltZ", loop, beltPose, "motorBracketZ");
    addBeltPath({
      belt: "beltZ",
      wraps: [{instanceId: "pulleyScrewZ", connectorName: "axis"}, {instanceId: "pulleyMotorZ", connectorName: "axis"}]
    });
    addTransmission("screwZ-belt",
      "screwZ-turn",
      "motorZ-turn",
      Transmission.BeltReduction("beltZ", "pulleyScrewZ", "pulleyMotorZ"),
      SenseTools.fromAlignment(1));
    addMotor("motorZ", "motorZ-turn", "motorZ", addDriver("motorZ"));
  }

  /** Assembly-frame position of the spindle nose at machine coordinates (x, y, z), in millimetres. */
  public static function noseAt(x:Float, y:Float, z:Float):{x:Float, y:Float, z:Float} return {
    x: MACHINE_ZERO_X + x,
    y: MACHINE_ZERO_Y + y,
    z: MACHINE_ZERO_Z + z
  };

  /**
   * The tool table, numbered as programs call the tools: each tool's length below the nose and
   * shape in the spindle, in metres.
   */
  public function tools():Array<Tool> return [
    Tool.shaped(1, tool.stickout / 1000, spindle.holding(tool.cutter()), tool.flutes),
    Tool.shaped(2, drill.stickout / 1000, spindle.holding(drill.cutter()))
  ];

  /** Work zero (G54) in machine coordinates, in millimetres: the stock's front-left top corner. */
  public static function workOffset():Array<Float> return [
    -STOCK_WIDTH / 2 - MACHINE_ZERO_X,
    -STOCK_DEPTH / 2 - MACHINE_ZERO_Y,
    STOCK_TOP - MACHINE_ZERO_Z
  ];

  var driverIndex:Int = 0;
  var supplyAdded:Bool = false;
  /** Drivers live on the fixed frame, so their envelopes do not add carriage mass. */
  function addDriver(motor:String):String {
    final id = motor + "Driver";
    if (!supplyAdded) {
      withGroup("Electrical", () -> attach("powerSupply",
        PowerSupply(materia.machine.control.power.DcVoltage(SUPPLY_VOLTS), materia.machine.control.power.DcCurrent(20),
        4),
        AssemblyFrames.translation(0, -320, 0),
        "sideLeft"));
      supplyAdded = true;
    }
    withGroup("Electrical", () -> attach(id,
      MotorDriver("GENERIC-DM542", materia.machine.control.power.PhaseRmsCurrent(2.8), MICROSTEPS),
      AssemblyFrames.translation(-180 + 125 * driverIndex++, -200, 0),
      "sideLeft"));
    connectPorts('$id-power', "powerSupply", 'power$driverIndex', id, "power");
    return id;
  }

  /** Router nut shape and frame-mounted electrical driver. */
  function driveRouterScrew(axis:RouterAxisSpec,
      id:String,
      motor:String,
      screw:LeadScrew,
      pose:AssemblyFrame,
      along:Array<Float>):Void withGroup(axis.id.toUpperCase() + " axis/Drive", () -> driveScrew({
        axis: axis,
        id: id,
        motor: motor,
        screw: screw,
        pose: pose,
        along: along,
        flangedNut: axis.id != "z",
        driverForMotor: addDriver
      }));

  /** Pitch radius of the 20-tooth GT2 belt pulleys, in millimetres. */
  static function beltRadius():Float return TimingPulley.profileDimensions(GT2).pitch * BELT_TEETH / (2 * Math.PI);

  /** Where the X belt's far edge lies behind the gantry's centre plane, with a millimetre of margin. */
  static function BELT_FAR_X(shaft:Float):Float return BELT_PLATE + 20 - shaft + BELT_WIDTH + 1;

  /** A GT2 pulley of the router's size, bored for the motor shaft. */
  function beltPulley():TimingPulley return TimingPulley(GT2, BELT_TEETH, motorY.variant.shaftDiameter, BELT_WIDTH);

  /**
   * Pulley member `id`, already added at `pose` with its origin on its axis, turns on a continuous
   * joint `id-turn` about world direction `about` (the belt plane's normal, so the belt's own
   * rotation sign applies), coupled to `axis` through its belt. `rotation` is +1 when it turns
   * counter-clockwise about `about` as the carriage moves positively.
   */
  function attachBeltPath(beltId:String, clampId:String, driver:String, idler:String):Void {
    final belt = cast(component(beltId), TimingBelt);
    final run = belt.strands()[0];
    final beltPose = zeroPoses.get(beltId);
    final clampPose = zeroPoses.get(clampId);
    if (beltPose == null || clampPose == null) throw 'Missing zero pose for $beltId or $clampId';
    final world = AssemblyFrames.transformPoint(beltPose,
      (run.startX + run.endX) / 2,
      (run.startY + run.endY) / 2,
      0);
    final wx = beltId == "beltX" ? world.x - specs[0].initial : world.x;
    final wy = beltId == "beltX" ? world.y : world.y - specs[1].initial;
    addMemberConnector(clampId,
      "beltClamp",
      AssemblyFrames.compose(AssemblyFrames.inverse(clampPose),
      AssemblyFrames.translation(wx, wy, world.z)));
    addBeltPath({
      belt: beltId,
      clamp: {instanceId: clampId, connectorName: "beltClamp"},
      wraps: [
        {instanceId: driver, connectorName: "attach-" + driver},
        {instanceId: idler, connectorName: "attach-" + idler}
      ]
    });
  }

  /** Mount the router's X motor and idler plates; the builder supplies the belt drive. */
  function mountBeltX(yb:Float, shaft:Float):Void {
    final up = [0.0, 0, 1];
    final xm = X_BELT_END;
    final tip = yb + BELT_PLATE + 20 - shaft;
    final plateY = yb + 20 + BELT_PLATE / 2;
    final plateZ = X_SCREW_Z - 32;
    final motorPose = AxisBuilder.orient(xm, yb + 20 + BELT_PLATE, X_SCREW_Z, up, [0, -1, 0]);
    final platePose = AssemblyFrames.translation(xm, plateY, plateZ);
    attach("motorPlateX",
      RouterPlate("CNC-MOTOR-PLATE-X",
      60,
      BELT_PLATE,
      64,
      "aluminium 6061",
      "Motor plate",
      {motor: motorY, motorFace: AssemblyFrames.compose(AssemblyFrames.inverse(platePose), motorPose)}),
      platePose,
      "beamUpper");
    attach("motorX", NemaStepper.frame(23), motorPose, "motorPlateX");
    final belt = TimingBelt.twoPulley(GT2, BELT_TEETH, BELT_TEETH, 2 * xm, BELT_WIDTH);
    final plane = AxisBuilder.orient(xm, tip, X_SCREW_Z, up, [0, 1, 0]);
    twoPulleyAxis({axis: specs[0],
      beltId: "beltX", belt: belt, beltPose: plane, beltParent: "beamUpper", motorId: "motorX",
      pulleyId: "pulleyX", pulley: beltPulley(), idlerId: "idlerX", idler: beltPulley(), idlerPose: AxisBuilder.orient(
      -xm,
      tip,
      X_SCREW_Z,
      up,
      [0, 1, 0]), about: [
        0.0,
        1,
        0
      ], strand: 0,
      travelX: -1.0, travelY: 0.0, driverForMotor: addDriver, mountIdler: () -> {
        final plate = AssemblyFrames.translation(
          -xm,
          plateY,
          plateZ);
        attach("idlerPlateX", RouterPlate("CNC-IDLER-PLATE-X", 60, BELT_PLATE, 64, "aluminium 6061", "Idler plate"),
          plate, "beamUpper");
        attach("axleX",
          BeltAxle("CNC-BELT-AXLE", motorY.variant.shaftDiameter, shaft - BELT_PLATE),
          AxisBuilder.orient(-xm, yb + 20, X_SCREW_Z, up, [0, -1, 0]),
          "idlerPlateX");
        return "axleX";
      }
    });
  }

  /** Mount one side's router Y motor and idler plates. */
  function mountBeltY(side:Int, name:String, shaft:Float):Void {
    final up = [0.0, 0, 1];
    final sign:Float = side;
    final inner = Y_BELT_X - BELT_WIDTH / 2;
    final faceX = sign * (inner + shaft);
    final plateX = sign * (inner + shaft - BELT_PLATE / 2);
    final end = Y_BELT_END;
    final motorPose = AxisBuilder.orient(faceX, end, Y_SCREW_Z, up, [-sign, 0, 0]);
    final platePose = AssemblyFrames.translation(plateX, end, 0);
    place('motorPlateY$name',
      RouterPlate("CNC-BELT-MOTOR-PLATE-Y-" + name.toUpperCase(),
      BELT_PLATE,
      60,
      60,
      "aluminium 6061",
      "Motor plate",
      {motor: motorY, motorFace: AssemblyFrames.compose(AssemblyFrames.inverse(platePose), motorPose)}),
      platePose);
    place('motorY$name', side < 0 ? motorY : NemaStepper.frame(23), motorPose);
    final belt = TimingBelt.twoPulley(GT2, BELT_TEETH, BELT_TEETH, 2 * end, BELT_WIDTH);
    final plane = AxisBuilder.orient(sign * Y_BELT_X + BELT_WIDTH / 2, end, Y_SCREW_Z, up, [-1, 0, 0]);
    twoPulleyAxis({axis: specs[1], beltId: 'beltY$name',
      belt: belt, beltPose: plane, beltParent: null, motorId: 'motorY$name', pulleyId: 'pulleyY$name',
      pulley: beltPulley(), idlerId: 'idlerY$name', idler: beltPulley(),
      idlerPose: AxisBuilder.orient(sign * Y_BELT_X + BELT_WIDTH / 2,
      -end,
      Y_SCREW_Z,
      up,
      [-1, 0, 0]), about: [
        -1.0,
        0,
        0
      ], strand: 0,
      travelX: -1.0, travelY: 0.0, driverForMotor: addDriver, mountIdler: () -> {
        final plate = AssemblyFrames.translation(plateX,
          -end,
          0);
        place('idlerPlateY$name',
          RouterPlate("CNC-IDLER-PLATE-Y", BELT_PLATE, 60, 60, "aluminium 6061", "Idler plate"), plate);
        attach('axleY$name',
          BeltAxle("CNC-BELT-AXLE", motorY.variant.shaftDiameter, shaft - BELT_PLATE),
          AxisBuilder.orient(sign * (inner + shaft - BELT_PLATE), -end, Y_SCREW_Z, up, [-sign, 0, 0]),
          'idlerPlateY$name');
        return 'axleY$name';
      }
    });
  }

}
