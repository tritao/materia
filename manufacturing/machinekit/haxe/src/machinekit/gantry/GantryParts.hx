package machinekit.gantry;

import cadkit.modeling.Part;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.recording.DocumentBuilder;
import machinekit.component.ComponentDetail;
import machinekit.component.Dimension;
import machinekit.component.MachineComponent;
import machinekit.motion.LeadScrewNut;
import machinekit.standard.ClearanceFit;
import machinekit.structural.TSlotExtrusion;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;

/** Cut extrusion, centred in its cross-section and extending along local +Z. */
class GantryExtrusion extends MachineComponent {
  public final profile:TSlotExtrusion;
  public final length:Float;
  public function new(profile:TSlotExtrusion, length:Float) {
    if (!Math.isFinite(length) || length <= 0) throw "Gantry extrusion length must be positive";
    super(profile.designation + "-L" + Dimension.format(length),
      profile.description + ", cut length " + Dimension.format(length),
      "aluminium 6061",
      true);
    var terms = [
      machinekit.component.Procurement.ProcurementCodec.requirement("width", "mm", null, null, profile.size),
      machinekit.component.Procurement.ProcurementCodec.requirement("height", "mm", null, null, profile.height),
      machinekit.component.Procurement.ProcurementCodec.requirement("slotWidth", "mm", null, null, profile.slotWidth),
      machinekit.component.Procurement.ProcurementCodec.requirement("length", "mm", null, null, length)
    ];
    this.profile = profile;
    this.length = length;
    addFacet(new machinekit.component.ProcurementIntent(Buy(null, null, null), terms));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", profile.family == null ? "Assumed" : "Stated")
      .setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    if (profile.sectionVariantId != null) return null;
    var number = machinekit.component.ComponentNumberKey.encode;
    var inputs = [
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
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function geometry(detail:ComponentDetail = Preview):Part {
    if (detail == Envelope) return Part.box(profile.size, profile.height, length);
    return profile.geometry(length);
  }
}

/** Mounting plate, centred in X/Y with its bottom at Z=0. */
class GantryPlate extends MachineComponent {
  public final width:Float;
  public final depth:Float;
  public final height:Float;
  public final motor:Null<MachineComponent>;
  public final motorFace:Null<AssemblyFrame>;
  public function new(drawing:Null<String>,
      name:String,
      width:Float,
      depth:Float,
      height:Float,
      ?motor:MachineComponent,
      ?motorFace:AssemblyFrame) {
    for (value in [width,
      depth, height]) if (!Math.isFinite(value) || value <= 0) throw "Gantry plate dimensions must be positive";
    if ((motor == null) != (motorFace == null)) throw "A motor mounting plate needs its motor face";
    var dimensions = [width, depth, height];
    if (motorFace != null) for (value in [
      motorFace.x,
      motorFace.y,
      motorFace.z,
      motorFace.qx,
      motorFace.qy,
      motorFace.qz,
      motorFace.qw
    ]) dimensions.push(value);
    var identity:Array<Null<String>> = [
      dimensions.map(machinekit.component.ComponentNumberKey.encode).join(":"),
      motor == null ? "none" : motor.designation,
      motor == null ? "none" : motor.bom.fingerprint
    ];
    var key = materia.project.CanonicalJson.write(identity);
    super(drawing == null ? machinekit.component.PartNumbers.geometry("GANTRY", name, key) : drawing,
      "Gantry " + name,
      "aluminium 6061",
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.motor = motor;
    this.motorFace = motorFace;
    if (drawing != null) declareDrawingNumber(drawing);
    if ((cast GantryPlate:Class<GantryPlate>).isExactInstance(this)) {
      addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
      addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
  }
  public static function number(value:Float):String return machinekit.component.ComponentNumberKey.encode(value);
  public static function frameKey(frame:AssemblyFrame):String return [
    number(frame.x),
    number(frame.y),
    number(frame.z),
    number(frame.qx),
    number(frame.qy),
    number(frame.qz),
    number(frame.qw)
  ].join(",");
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    var values = [drawingNumber, materialSpec(), number(width), number(depth), number(height)];
    if (motor != null && motorFace != null) {
      var motorRevision = motor.bom.fingerprint;
      if (motorRevision == null) return null;
      values.push(motorRevision);
      values.push(frameKey(motorFace));
    }
    return machinekit.component.BomRevision.fingerprint(values.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var plate = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate");
    var mounted = motor, face = motorFace;
    if (mounted == null || face == null || detail == Envelope) return plate;
    var holes = machinekit.component.MountingHoles
      .placed(machinekit.motion.AxisMotor.of(mounted).mountingHoles(width + depth + height), face);
    return b.label(b.holes(plate, holes), "Motor mounting");
  }
}

/** Built-up Z plate with two closed side stiffeners; rail mounting face stays flat.
 * Weld/heat-treatment and final machining remain fabrication qualification inputs. */
class GantryStiffenedPlate extends GantryPlate {
  public final ribDepth:Float;
  public final ribWidth:Float;
  public final ribWall:Float;
  public function new(drawing:String, width:Float, depth:Float, height:Float, ribDepth:Float, ribWidth:Float,
      ribWall:Float) {
    super(drawing,
      "Z carriage side boxes "
      + Dimension.format(ribWidth) + "x" + Dimension.format(ribDepth) + "x" + Dimension.format(ribWall),
      width,
      depth,
      height);
    for (v in [ribDepth, ribWidth, ribWall]) if (!Math.isFinite(v) || v <= 0) throw "Invalid Z stiffener dimensions";
    if (2 * ribWall >= Math.min(ribDepth, ribWidth) || 2 * ribWidth >= width) throw "Z stiffener walls consume section";
    this.ribDepth = ribDepth;
    this.ribWidth = ribWidth;
    this.ribWall = ribWall;
    addFacet(new machinekit.component.ProcurementIntent(Make("welding and machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    var parent = super.revisionFingerprint();
    if (parent == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      parent,
      GantryPlate.number(ribDepth),
      GantryPlate.number(ribWidth),
      GantryPlate.number(ribWall)
    ].join("|"), 1);
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var parts:Array<cadkit.parametric.Feature> =
      [b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate")],
      hollows:Array<Feature> = [];
    for (sign in [-1, 1]) {
      var x = sign * (width - ribWidth) / 2, side = sign < 0 ? "Left" : "Right";
      parts.push(b.label(b.boxBetween(x - ribWidth / 2, x + ribWidth / 2, -depth / 2, depth / 2, height,
        height + ribDepth), '$side rib'));
      hollows.push(b.boxBetween(x - ribWidth / 2 + ribWall, x + ribWidth / 2 - ribWall, -depth / 2 - 1, depth / 2 + 1,
        height + ribWall,
        height + ribDepth - ribWall));
    }
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Plate and ribs"), hollows, [
      "Left rib hollow",
      "Right rib hollow"
    ]), "Hollow ribs");
  }
}

/** Stationary journal supporting a belt idler's bore. */
class GantryIdlerPin extends MachineComponent {
  public final diameter:Float;
  public final length:Float;
  public function new(drawing:String, diameter:Float, length:Float) {
    if (!Math.isFinite(diameter)
      || !Math.isFinite(length) || diameter <= 0 || length <= 0) throw "Idler pin dimensions must be positive";
    super("GANTRY-IDLER-PIN-D" + Dimension.format(diameter) + "-L" + Dimension.format(length),
      "Gantry idler pin",
      "steel",
      true);
    this.diameter = diameter;
    this.length = length;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("turning")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      GantryPlate.number(diameter),
      GantryPlate.number(length)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature>
    return b.label(b.cylinderZ(diameter / 2, -6, length), "Pin");
}

/** Belt jaw with a through slot around the belt's actual width and band thickness. */
class GantryBeltClamp extends MachineComponent {
  public final beltWidth:Float;
  public final bandThickness:Float;
  public function new(drawing:String, beltWidth:Float, bandThickness:Float) {
    for (value in [beltWidth,
      bandThickness]) if (!Math.isFinite(value) || value <= 0) throw "Belt clamp dimensions must be positive";
    super("GANTRY-BELT-CLAMP-W" + Dimension.format(beltWidth) + "-T" + Dimension.format(bandThickness),
      "Gantry belt clamp",
      "aluminium 6061",
      true);
    this.beltWidth = beltWidth;
    this.bandThickness = bandThickness;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    // The path is defined on the belt's lower face; the jaw is centred on its width.
    addConnector("belt", machinekit.component.ConnectorRole.Mount, AssemblyFrames.translation(0, 0, -beltWidth / 2));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      GantryPlate.number(beltWidth),
      GantryPlate.number(bandThickness)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var h = (beltWidth + 4) / 2, slot = (bandThickness + 0.4) / 2, slotHeight = (beltWidth + 0.4) / 2;
    var body = b.label(b.boxBetween(-10, 10, -6, 6, -h, h), "Jaw");
    return b.label(b.cutAll(body, [b.boxBetween(-11, 11, -slot, slot, -slotHeight, slotHeight)], ["Belt slot"]),
      "Slotted jaw");
  }
}

/** Mounting plate seated against the nut flange; bore and bolt holes come from the nut. */
class GantryNutMount extends MachineComponent {
  public final nut:LeadScrewNut;
  public final size:Float;
  public static inline var THICKNESS:Float = 6;
  public function new(drawing:String, nut:LeadScrewNut) {
    super(drawing, "Gantry screw nut mounting plate", "aluminium 6061", true);
    this.nut = nut;
    size = nut.flangeDiameter + 8;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null || nut.bom.fingerprint == null) return null;
    return machinekit.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      nut.bom.fingerprint,
      GantryPlate.number(size),
      GantryPlate.number(THICKNESS)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var plate = b.label(b.boxBetween(-size / 2, size / 2, -size / 2, size / 2, 0, THICKNESS), "Plate");
    var clearance = nut.mountScrewPart(10).clearanceDiameter(ClearanceFit.Medium);
    var holes = [machinekit.component.MountingHoles.bore("screw", nut.screwDiameter + 1, THICKNESS)]
      .concat(machinekit.component.MountingHoles.clearance([for (point in nut.boltPattern()) {x: point.x, y: point.y}],
      clearance, THICKNESS));
    return b.label(b.holes(plate, holes), "Screw and bolt holes");
  }
}

/** Connected bracket sections with a bored mounting interface. */
class GantryBoredBracket extends GantryPlate {
  public final boreFace:AssemblyFrame;
  public final clearanceDiameter:Float;
  public final sections:Array<Array<Float>>;
  public function new(drawing:Null<String>,
      name:String,
      width:Float,
      depth:Float,
      height:Float,
      boreFace:AssemblyFrame,
      clearanceDiameter:Float,
      ?sections:Array<Array<Float>>) {
    if (!Math.isFinite(clearanceDiameter) || clearanceDiameter <= 0) throw "Bracket needs a positive bore diameter";
    super(drawing, name + "-BORE" + Dimension.format(clearanceDiameter), width, depth, height);
    this.boreFace = boreFace;
    this.clearanceDiameter = clearanceDiameter;
    this.sections = sections == null ? [[-width / 2,
      -depth / 2, 0.0, width / 2, depth / 2, height]] : [for (section in sections) section.copy()];
    if ((cast GantryBoredBracket:Class<GantryBoredBracket>).isExactInstance(this)) {
      addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
      addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    if (this.sections.length == 0) throw "Bracket needs a solid section";
    addFacet(machinekit.component.CollisionHullFacet.fromBoxes(this.sections));
    for (section in this.sections) {
      if (section.length != 6) throw "Bracket section needs six bounds";
      for (value in section) if (!Math.isFinite(value)) throw "Bracket bounds must be finite";
      for (axis in 0...3) if (section[axis + 3] <= section[axis]) throw "Bracket section must have positive volume";
    }
  }
  override public function revisionFingerprint():Null<String> {
    var parent = super.revisionFingerprint();
    if (parent == null) return null;
    var inputs = [parent, GantryPlate.frameKey(boreFace), GantryPlate.number(clearanceDiameter)];
    for (section in sections) for (value in section) inputs.push(GantryPlate.number(value));
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var blocks:Array<cadkit.parametric.Feature> = [for (k => section in sections) b.label(b.boxBetween(section[0],
      section[3], section[1], section[4], section[2], section[5]),
      'Section ${k + 1}')];
    var body = blocks.length == 1 ? blocks[0] : b.label(b.unionAll(blocks), "Sections");
    var extent = width + depth + height, axis = AssemblyFrames.transformVector(boreFace, 0, 0, 1);
    var bore = b.cylinderAlong(new Vector(boreFace.x, boreFace.y, boreFace.z), new Vector(axis.x, axis.y, axis.z),
      clearanceDiameter / 2, -extent,
      extent);
    return b.label(b.cutAll(body, [bore], ["Bore"]), "Bored bracket");
  }
}

/** Frame/carriage bridge with clearance for the actual motor shaft or pinion. */
class GantryMotorSupport extends GantryBoredBracket {
  public final mountedMotor:MachineComponent;
  public final shaftFace:AssemblyFrame;
  public function new(drawing:Null<String>,
      name:String,
      width:Float,
      depth:Float,
      height:Float,
      motor:MachineComponent,
      shaftFace:AssemblyFrame,
      ?sections:Array<Array<Float>>,
      ?clearanceDiameter:Float) {
    var bore = clearanceDiameter
      == null ? machinekit.motion.AxisMotor.of(motor).shaftDiameter + 0.5 : clearanceDiameter;
    if (!Math.isFinite(bore) || bore
      < machinekit.motion.AxisMotor.of(motor).shaftDiameter + 0.5) throw "Motor support clearance must cover its shaft";
    super(drawing, name, width, depth, height, shaftFace, bore, sections);
    mountedMotor = motor;
    this.shaftFace = shaftFace;
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
}

/** Side tab and front bridge around a column wider than its Z carriage. */
class GantrySwitchTrigger extends MachineComponent {
  final width:Float;
  final depth:Float;
  final height:Float;
  final bridgeWidth:Float;
  final bridgeDepth:Float;
  final bridgeX:Float;
  final bridgeY:Float;
  public function new(drawing:String,
      width:Float,
      depth:Float,
      height:Float,
      bridgeWidth:Float,
      bridgeDepth:Float,
      bridgeX:Float,
      bridgeY:Float) {
    super(drawing,
      "Gantry stepped Z switch trigger",
      "steel",
      true);
    this.width = width;
    this.depth = depth;
    this.height = height;
    this.bridgeWidth = bridgeWidth;
    this.bridgeDepth = bridgeDepth;
    this.bridgeX = bridgeX;
    this.bridgeY = bridgeY;
    declareDrawingNumber(drawing);
    addFacet(new machinekit.component.ProcurementIntent(Make("CNC machining")));
    addFacet(new machinekit.component.EngineeringMetadata(new machinekit.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (value in [width, depth, height,
      bridgeWidth, bridgeDepth]) if (value <= 0 || !Math.isFinite(value)) throw "Invalid stepped switch trigger";
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    var inputs = [drawingNumber, materialSpec()];
    for (value in [width, depth, height, bridgeWidth, bridgeDepth, bridgeX, bridgeY])
      inputs.push(GantryPlate.number(value));
    return machinekit.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    var tab = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Tab");
    var bridge = b.label(b.boxBetween(bridgeX - bridgeWidth / 2, bridgeX + bridgeWidth / 2, bridgeY - bridgeDepth / 2,
      bridgeY + bridgeDepth / 2,
      0, height), "Bridge");
    return b.label(b.unionAll([tab, bridge]), "Trigger");
  }
}
