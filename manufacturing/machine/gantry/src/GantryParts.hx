package materia.machine.gantry;

import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.recording.DocumentBuilder;
import materia.machine.component.ComponentDetail;
import materia.machine.component.Dimension;
import materia.machine.component.MachineComponent;
import materia.machine.motion.LeadScrewNut;
import materia.machine.standard.ClearanceFit;
import materia.machine.structural.MachinedPlate;
import materia.machine.structural.TSlotExtrusion;

/** Cut extrusion, centred in its cross-section and extending along local +Z. */
class GantryExtrusion extends MachineComponent {
  public function new(public final profile:TSlotExtrusion, public final length:Float) {
    if (!Math.isFinite(length) || length <= 0) throw "Gantry extrusion length must be positive";
    super(profile.designation + "-L" + Dimension.format(length),
      profile.description + ", cut length " + Dimension.format(length),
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

/** Mounting plate, centred in X/Y with its bottom at Z=0 (canonical definition in `materia.machine.structural.MachinedPlate`). */
typedef GantryPlate = MachinedPlate;

/** Built-up Z plate with two closed side stiffeners; rail mounting face stays flat.
 * Weld/heat-treatment and final machining remain fabrication qualification inputs. */
class GantryStiffenedPlate extends MachinedPlate {
  public function new(drawing:String, width:Float, depth:Float, height:Float, public final ribDepth:Float,
      public final ribWidth:Float,
      public final ribWall:Float) {
    super(drawing,
      "Z carriage side boxes "
      + Dimension.format(ribWidth) + "x" + Dimension.format(ribDepth) + "x" + Dimension.format(ribWall),
      width,
      depth,
      height);
    for (v in [ribDepth, ribWidth, ribWall]) {
      if (!Math.isFinite(v) || v <= 0) throw "Invalid Z stiffener dimensions";
    }
    if (2 * ribWall >= Math.min(ribDepth, ribWidth) || 2 * ribWidth >= width) throw "Z stiffener walls consume section";
    addFacet(materia.machine.component.ProcurementIntent(Make("welding and machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    final parent = super.revisionFingerprint();
    if (parent == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      parent,
      GantryPlate.number(ribDepth),
      GantryPlate.number(ribWidth),
      GantryPlate.number(ribWall)
    ].join("|"), 1);
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final parts:Array<Feature> =
      [b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Plate")];
    final hollows:Array<Feature> = [];
    for (sign in [-1, 1]) {
      final x = sign * (width - ribWidth) / 2;
      final side = sign < 0 ? "Left" : "Right";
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
  public function new(drawing:String, public final diameter:Float, public final length:Float) {
    if (!Math.isFinite(diameter)
      || !Math.isFinite(length) || diameter <= 0 || length <= 0) {
      throw "Idler pin dimensions must be positive";
    }
    super("GANTRY-IDLER-PIN-D" + Dimension.format(diameter) + "-L" + Dimension.format(length),
      "Gantry idler pin",
      "steel",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("turning")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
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
  public function new(drawing:String, public final beltWidth:Float, public final bandThickness:Float) {
    for (value in [beltWidth,
      bandThickness]) {
      if (!Math.isFinite(value) || value <= 0) throw "Belt clamp dimensions must be positive";
    }
    super("GANTRY-BELT-CLAMP-W" + Dimension.format(beltWidth) + "-T" + Dimension.format(bandThickness),
      "Gantry belt clamp",
      "aluminium 6061",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    // The path is defined on the belt's lower face; the jaw is centred on its width.
    addConnector("belt", materia.machine.component.ConnectorRole.Mount,
      AssemblyFrames.translation(0, 0, -beltWidth / 2));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      GantryPlate.number(beltWidth),
      GantryPlate.number(bandThickness)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final h = (beltWidth + 4) / 2;
    final slot = (bandThickness + 0.4) / 2;
    final slotHeight = (beltWidth + 0.4) / 2;
    final body = b.label(b.boxBetween(-10, 10, -6, 6, -h, h), "Jaw");
    return b.label(b.cutAll(body, [b.boxBetween(-11, 11, -slot, slot, -slotHeight, slotHeight)], ["Belt slot"]),
      "Slotted jaw");
  }
}

/** Mounting plate seated against the nut flange; bore and bolt holes come from the nut. */
class GantryNutMount extends MachineComponent {
  public final size:Float;
  public static inline final THICKNESS:Float = 6;
  public function new(drawing:String, public final nut:LeadScrewNut) {
    super(drawing, "Gantry screw nut mounting plate", "aluminium 6061", true);
    size = nut.flangeDiameter + 8;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null || nut.bom.fingerprint == null) return null;
    return materia.machine.component.BomRevision.fingerprint([
      drawingNumber,
      materialSpec(),
      nut.bom.fingerprint,
      GantryPlate.number(size),
      GantryPlate.number(THICKNESS)
    ].join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final plate = b.label(b.boxBetween(-size / 2, size / 2, -size / 2, size / 2, 0, THICKNESS), "Plate");
    final clearance = nut.mountScrewPart(10).clearanceDiameter(ClearanceFit.Medium);
    final holes = [materia.machine.component.MountingHoles.bore("screw", nut.screwDiameter + 1, THICKNESS)]
      .concat(materia.machine.component.MountingHoles.clearance([for (point in nut.boltPattern()) {
        x: point.x,
        y: point.y
      }],
      clearance, THICKNESS));
    return b.label(b.holes(plate, holes), "Screw and bolt holes");
  }
}

/** Envelope dimensions (mm) of a machined gantry bracket or tab. */
typedef GantryBracketSize = {
  width:Float,
  depth:Float,
  height:Float
}

/** Mounting bore frame and clearance diameter (mm) for a bored bracket. */
typedef GantryBoreSpec = {
  face:AssemblyFrame,
  clearanceDiameter:Float
}

/** Optional multi-section geometry and shaft clearance override for a motor support bracket. */
typedef GantryMotorSupportOptions = {
  ?sections:Array<Array<Float>>,
  ?clearanceDiameter:Float
}

/** Bridge dimensions and offset (mm) for a stepped Z switch trigger. */
typedef GantrySwitchBridge = {
  width:Float,
  depth:Float,
  x:Float,
  y:Float
}

/** Connected bracket sections with a bored mounting interface. */
class GantryBoredBracket extends MachinedPlate {
  public final boreFace:AssemblyFrame;
  public final clearanceDiameter:Float;
  public final sections:Array<Array<Float>>;
  public function new(drawing:Null<String>,
      name:String,
      size:GantryBracketSize,
      bore:GantryBoreSpec,
      ?sections:Array<Array<Float>>) {
    boreFace = bore.face;
    clearanceDiameter = bore.clearanceDiameter;
    if (!Math.isFinite(clearanceDiameter) || clearanceDiameter <= 0) throw "Bracket needs a positive bore diameter";
    super(drawing, name + "-BORE" + Dimension.format(clearanceDiameter), size.width, size.depth, size.height);
    this.sections = sections == null ? [[-width / 2,
      -depth / 2, 0.0, width / 2, depth / 2, height]] : [for (section in sections) section.copy()];
    if (isExactly(GantryBoredBracket)) {
      addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
      addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
        .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    }
    if (this.sections.length == 0) throw "Bracket needs a solid section";
    addFacet(materia.machine.component.CollisionHullFacet.fromBoxes(this.sections));
    for (section in this.sections) {
      if (section.length != 6) throw "Bracket section needs six bounds";
      for (value in section) {
        if (!Math.isFinite(value)) throw "Bracket bounds must be finite";
      }
      for (axis in 0...3) {
        if (section[axis + 3] <= section[axis]) throw "Bracket section must have positive volume";
      }
    }
  }
  override public function revisionFingerprint():Null<String> {
    final parent = super.revisionFingerprint();
    if (parent == null) return null;
    final inputs = [parent, GantryPlate.frameKey(boreFace), GantryPlate.number(clearanceDiameter)];
    for (section in sections) {
      for (value in section) inputs.push(GantryPlate.number(value));
    }
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final blocks:Array<Feature> = [for (k => section in sections) b.label(b.boxBetween(section[0],
      section[3], section[1], section[4], section[2], section[5]),
      'Section ${k + 1}')];
    final body = blocks.length == 1 ? blocks[0] : b.label(b.unionAll(blocks), "Sections");
    final extent = width + depth + height;
    final axis = AssemblyFrames.transformVector(boreFace, 0, 0, 1);
    final bore = b.cylinderAlong(Vector(boreFace.x, boreFace.y, boreFace.z), Vector(axis.x, axis.y, axis.z),
      clearanceDiameter / 2, -extent,
      extent);
    return b.label(b.cutAll(body, [bore], ["Bore"]), "Bored bracket");
  }
}

/** Frame/carriage bridge with clearance for the actual motor shaft or pinion. */
class GantryMotorSupport extends GantryBoredBracket {
  public final mountedMotor:MachineComponent;
  public function new(drawing:Null<String>,
      name:String,
      size:GantryBracketSize,
      motor:MachineComponent,
      public final shaftFace:AssemblyFrame,
      ?options:GantryMotorSupportOptions) {
    final bore = options?.clearanceDiameter ?? materia.machine.motion.AxisMotor.of(motor).shaftDiameter + 0.5;
    if (!Math.isFinite(bore) || bore
      < materia.machine.motion.AxisMotor.of(motor).shaftDiameter + 0.5) {
      throw "Motor support clearance must cover its shaft";
    }
    super(drawing, name, size, {face: shaftFace, clearanceDiameter: bore}, options?.sections);
    mountedMotor = motor;
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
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
  public function new(drawing:String, tab:GantryBracketSize, bridge:GantrySwitchBridge) {
    width = tab.width;
    depth = tab.depth;
    height = tab.height;
    bridgeWidth = bridge.width;
    bridgeDepth = bridge.depth;
    bridgeX = bridge.x;
    bridgeY = bridge.y;
    super(drawing,
      "Gantry stepped Z switch trigger",
      "steel",
      true);
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(materia.machine.component.ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
    for (value in [width, depth, height,
      bridgeWidth, bridgeDepth]) {
      if (value <= 0 || !Math.isFinite(value)) throw "Invalid stepped switch trigger";
    }
  }
  override public function revisionFingerprint():Null<String> {
    if (drawingNumber == null) return null;
    final inputs = [drawingNumber, materialSpec()];
    for (value in [width, depth, height, bridgeWidth, bridgeDepth, bridgeX, bridgeY])
      inputs.push(GantryPlate.number(value));
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  override public function hasGeometry():Bool return true;
  override public function record(b:DocumentBuilder, detail:ComponentDetail):Null<Feature> {
    final tab = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0, height), "Tab");
    final bridge = b.label(b.boxBetween(bridgeX - bridgeWidth / 2, bridgeX + bridgeWidth / 2, bridgeY - bridgeDepth / 2,
      bridgeY + bridgeDepth / 2,
      0, height), "Bridge");
    return b.label(b.unionAll([tab, bridge]), "Trigger");
  }
}
