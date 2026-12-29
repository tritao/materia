import materia.machine.testing.CncRouterFixture.EndMill;
import materia.machine.testing.CncRouterFixture.RouterPlate;
import materia.machine.testing.CncRouterFixture.ToeClamp;
import materia.cad.modeling.Vector;
import materia.machine.assembly.MachineAssembly;
import materia.machine.assembly.Transmission;
import materia.machine.component.BoltedFace;
import materia.machine.component.BoltedFace.BoltHole;
import materia.machine.component.BoltedFace.PinnedFace;
import materia.machine.component.BomItem.BomCut;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentValues;
import materia.machine.component.MachineComponent;
import materia.machine.component.Procurement.ProcurementCodec;
import materia.machine.enclosure.cover.WayCover;
import materia.machine.enclosure.cover.WayCoverCatalog;
import materia.machine.enclosure.cover.WayCoverMount;
import materia.machine.enclosure.cover.WayCoverMount.MountAttachment;
import materia.machine.enclosure.cover.WayCoverMount.MountBore;
import materia.machine.enclosure.cover.WayCoverMount.MountCut;
import materia.machine.enclosure.cover.WayCoverMount.MountStock;
import materia.machine.enclosure.cover.WayCoverPlan;
import materia.machine.enclosure.cover.WayCoverSection;
import materia.machine.enclosure.cover.WayWiperCatalog;
import materia.machine.design.DesignRequirement;
import materia.machine.milling.MillCasting;
import materia.machine.milling.MillCasting.ColumnBoss;
import materia.machine.milling.MillCasting.MillBase;
import materia.machine.milling.MillCasting.MillColumn;
import materia.machine.milling.MillCasting.MillHead;
import materia.machine.milling.MillCasting.MillSaddle;
import materia.machine.milling.MillCasting.MillTable;
import materia.machine.milling.SpindleCartridge;
import materia.machine.milling.SpindleCartridge.Er20Holder;
import materia.machine.milling.SpindleMotor;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.CableChain;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.motion.MotorDriver;
import materia.machine.motion.MotorFlange;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.ShaftBrakePart;
import materia.machine.motion.ShaftCoupling;
import materia.machine.motion.ShaftEncoder;
import materia.machine.control.power.ThreePhaseRectifier;
import materia.machine.motion.transmission.TimingBelt;
import materia.machine.motion.transmission.TimingPulley;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.collections.ReadonlyArray;
import materia.toolpath.setup.Fixture;
import materia.toolpath.tool.Tool;

/** Machine coordinates, mm. */
typedef MillAxisSpec = {
  var id:String;
  var lower:Float;
  var upper:Float;
  var initial:Float;
}

/** Installed parts of one axis; references are shared with the mechanical assembly. */
typedef MillAxisDrive = {
  var spec:MillAxisSpec;
  var screw:BallScrew;
  var motor:ServoMotor;
  var coupling:ShaftCoupling;
  var brake:Null<ShaftBrakePart>;
}

private typedef MillCoverSpec = {
  var id:String;
  var row:String;
  var wallParent:String;
  var movingParent:String;
  var leader:MillAxisSpec;
  var origin:Array<Float>;
  var moving0:Array<Float>;
  var along:Array<Float>;
  var up:Array<Float>;
  var width:Float;
  var height:Float;
  var shape:WayCoverPlan.CoverShape;
  var wallBores:Array<MountBore>;
  var wallCuts:Array<MountCut>;
  var wallBelow:Float;
  var ?carrierBores:Array<MountBore>;
}

private typedef MillScrewDrive = {
  var spec:MillAxisSpec;
  var parent:String;
  var carriage:String;
  var start:Array<Float>;
  var along:Array<Float>;
  var up:Array<Float>;
  var length:Float;
  var nutCenter:Array<Float>;
}

private typedef MillSlideSpec = {
  var spec:MillAxisSpec;
  var parent:String;
  var guide:LinearRail;
  var id:String;
  var block:LinearRailBlock;
  var pose:AssemblyFrame;
  var axis:Array<Float>;
  var blockPoses:Array<AssemblyFrame>;
}

/** Table X and saddle Y move opposite the tool's work coordinates; the head moves along Z.
 * All mates are solved from the zero poses, as on the router. The rails, screw supports and
 * current motor parts decide room, speed and acceleration every time the machine is compiled.
 */
class BenchMill extends MachineAssembly implements materia.machine.enclosure.cover.WayCover.CoverMembers {
  public static inline final RAIL:String = "HGH15CA";
  public static inline final STOCK_WIDTH:Float = 60;
  public static inline final STOCK_DEPTH:Float = 60;
  public static inline final STOCK_HEIGHT:Float = 20;
  /** The blank's material specification. */
  public static inline final STOCK_MATERIAL = "aluminium 6061";
  public static inline final STEP_TICK_HZ:Int = 40000;
  /** Assumed assembly gap between carriage blocks, in mm. */
  public static inline final BLOCK_GAP:Float = 4;
  public final vise:Null<materia.machine.milling.PneumaticVise>;
  public final base:MillBase;
  public final column:MillColumn;
  public final saddle:MillSaddle;
  public final table:MillTable;
  public final head = MillHead();
  public final spindle = SpindleCartridge();
  public final holder = Er20Holder();
  /** A two-flute mill, the usual choice for aluminium's chip clearance. */
  public final tool = EndMill(Er20Holder.BORE_DIAMETER, 22, 35, 2);
  public final guideBlock:LinearRailBlock = LinearRailBlock.metric(RAIL);
  public final specs:Array<MillAxisSpec> = [
    {id: "x", lower: 0, upper: 250, initial: 125},
    {id: "y", lower: 0, upper: 150, initial: 75},
    {id: "z", lower: -250, upper: 0, initial: 0}
  ];
  public final axisDrives:Array<MillAxisDrive> = [];
  public final tableTop:Float;
  public final gaugeZero:AssemblyFrame;
  final zeroPoses = Map<String, AssemblyFrame>();
  final overtravel = Map<String, Float>();
  final axisDirections = Map<String, Array<Float>>();
  /** The six installed way covers, by id. */
  public final wayCovers = Map<String, WayCover>();
  final powerCableCuts:Array<BomCut> = [];
  final encoderCableCuts:Array<BomCut> = [];

  public function new(withVise:Bool = false, includeWorkpiece:Bool = true) {
    super();
    base = MillBase();
    column = MillColumn(zBosses());
    saddle = MillSaddle();
    table = MillTable();
    vise = withVise ? materia.machine.milling.PneumaticVise(STOCK_DEPTH, STOCK_WIDTH) : null;
    final railSpec = guideBlock.spec;
    final halfSpan = (railSpec.blockLength + BLOCK_GAP) / 2;
    // The saddle's two blocks on a Y rail stand under its two X rails. The saddle is bolted to them from its top face, through
    // pockets, and the blocks' four holes (26 mm apart) then fall either side of each X rail: the inner pockets between the
    // rails, the outer ones between the rail and the casting's edge, so a driver reaches every screw.
    final yHalfSpan = saddle.railSpacing / 2;
    final up = [0.0, 0, 1];
    final alongX = [1.0, 0, 0];
    final alongY = [0.0, 1, 0];
    final baseTop = base.height;
    final saddleBottom = baseTop + railSpec.blockHeight;
    final saddleTop = saddleBottom + saddle.height;
    final tableBottom = saddleTop + railSpec.blockHeight;
    tableTop = tableBottom + table.height;
    final columnSeat = base.connector("column").frame;
    final columnPose = AssemblyFrames.translation(columnSeat.x, columnSeat.y, columnSeat.z);
    final columnFront = columnPose.y - column.depth / 2;
    final headBack = columnFront - railSpec.blockHeight;
    final headY = headBack - head.depth / 2;
    final spindleY = headY + head.connector("spindle").frame.y;
    gaugeZero = AssemblyFrames.translation(0, spindleY, tableTop + tool.stickout - specs[2].lower);
    final saddleY = spindleY + specs[1].upper / 2;
    final tableX = specs[0].upper / 2;
    group("Bed and column");
    place("base", base, AssemblyFrames.translation(0, 0, 0));
    attach("column", column, columnPose, "base");
    group("Y axis");
    final yRailStart = -base.depth / 2 + 5;
    final yRailLength = columnFront - 5 - yRailStart;
    final yRails:Array<LinearRail> = [];
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final guide = LinearRail.metric(RAIL, yRailLength);
      yRails.push(guide);
      attach('railY$name',
        guide,
        orient(side * base.railSpacing / 2, yRailStart, baseTop + railSpec.railHeight, up, alongY),
        "base");
    }
    final yBlocks = [for (side in [-1, 1]) for (span in [-yHalfSpan, yHalfSpan]) orient(side * base.railSpacing / 2,
      saddleY + span,
      baseTop + railSpec.railHeight,
      up,
      alongY)];
    slide({
      spec: specs[1],
      parent: "railYLeft",
      guide: yRails[0],
      id: "blockYLeft",
      block: guideBlock,
      pose: yBlocks[0],
      axis: [0.0, -1, 0],
      blockPoses: yBlocks
    });
    attach("saddle", saddle, AssemblyFrames.translation(0, saddleY, saddleBottom), "blockYLeft");
    attach("blockYLeftRear", guideBlock, yBlocks[1], "saddle");
    attach("blockYRight", guideBlock, yBlocks[2], "saddle");
    attach("blockYRightRear", guideBlock, yBlocks[3], "saddle");

    group("X axis");
    final xRailLength = saddle.width - 10;
    final xRails:Array<LinearRail> = [];
    for (side in [-1, 1]) {
      final name = side < 0 ? "Front" : "Back";
      final guide = LinearRail.metric(RAIL, xRailLength);
      xRails.push(guide);
      attach('railX$name',
        guide,
        orient(-xRailLength / 2, saddleY + side * saddle.railSpacing / 2, saddleTop + railSpec.railHeight, up, alongX),
        "saddle");
    }
    final xBlocks = [for (side in [-1, 1]) for (span in [-halfSpan, halfSpan]) orient(tableX + span,
      saddleY + side * saddle.railSpacing / 2,
      saddleTop + railSpec.railHeight,
      up,
      alongX)];
    slide({
      spec: specs[0],
      parent: "railXFront",
      guide: xRails[0],
      id: "blockXFront",
      block: guideBlock,
      pose: xBlocks[0],
      axis: [-1.0, 0, 0],
      blockPoses: xBlocks
    });
    attach("table", table, AssemblyFrames.translation(tableX, saddleY, tableBottom), "blockXFront");
    attach("blockXFrontRear", guideBlock, xBlocks[1], "table");
    attach("blockXBack", guideBlock, xBlocks[2], "table");
    attach("blockXBackRear", guideBlock, xBlocks[3], "table");

    group("Z axis");
    final headZ = gaugeZero.z + spindle.connector("mount").frame.z;
    final zRailStart = columnPose.z + railSpec.railEndMargin;
    final zRailLength = column.height - 2 * railSpec.railEndMargin;
    final zBlock = headZ + head.height / 2;
    final zRails:Array<LinearRail> = [];
    for (side in [-1, 1]) {
      final name = side < 0 ? "Left" : "Right";
      final guide = LinearRail.metric(RAIL, zRailLength);
      zRails.push(guide);
      attach('railZ$name',
        guide,
        orient(side * column.railSpacing / 2, columnFront - railSpec.railHeight, zRailStart, [0.0, -1, 0], [0.0, 0, 1]),
        "column");
    }
    final zBlocks = [for (side in [-1, 1]) for (span in [-halfSpan, halfSpan]) orient(side * column.railSpacing / 2,
      columnFront - railSpec.railHeight,
      zBlock + span,
      [0.0, -1, 0],
      [0.0, 0, 1])];
    slide({
      spec: specs[2],
      parent: "railZLeft",
      guide: zRails[0],
      id: "blockZLeft",
      block: guideBlock,
      pose: zBlocks[0],
      axis: [0.0, 0, 1],
      blockPoses: zBlocks
    });
    attach("head", head, AssemblyFrames.translation(0, headY, headZ), "blockZLeft");
    attach("blockZLeftTop", guideBlock, zBlocks[1], "head");
    attach("blockZRight", guideBlock, zBlocks[2], "head");
    attach("blockZRightTop", guideBlock, zBlocks[3], "head");
    // The at-speed switch returns real feedback to the CNC program.
    group("Spindle");
    addComponent("spindle", spindle);
    zeroPoses.set("spindle", gaugeZero);
    connect("head", "spindle");
    addMateOnAxis("spindle-turn",
      "continuous",
      "head",
      "to-spindle",
      "spindle",
      "attach-spindle",
      {
        axis: AssemblyVector(0, 0, 1),
        value: 0,
        limits: {lower: null, upper: null, velocity: SpindleCartridge.MAX_RPM * 2 * Math.PI / 60, effort: null}
      });
    addAtSpeed("spindle-at-speed", "spindle-turn");
    attach("holder", holder, gaugeZero, "spindle");
    attach("tool", tool, AssemblyFrames.translation(0, spindleY, gaugeZero.z - tool.stickout), "spindle");
    group("Workholding");
    final installedVise = vise;
    if (installedVise == null) {
      if (includeWorkpiece) {
        attach("stock",
          RouterPlate(null, STOCK_WIDTH, STOCK_DEPTH, STOCK_HEIGHT, STOCK_MATERIAL, "Bearing block blank",
          {workpiece: true}),
          AssemblyFrames.translation(tableX, saddleY, tableTop),
          "table");
        // Both clamps hold the back corners, clear of the bearing seat and fastening recesses.
        for (side in [-1, 1]) {
          attach(side < 0 ? "clampLeft" : "clampRight",
            ToeClamp(STOCK_HEIGHT),
            AssemblyFrames.fromRotationMatrix(tableX + side * (STOCK_WIDTH / 2 - 8),
            saddleY + STOCK_DEPTH / 2,
            tableTop,
            [0.0, -1, 0, 1.0, 0, 0, 0.0, 0, 1]),
            "table");
        }
      }
    } else {
      // Mount off centre only as far as needed to bring the entire vise beside
      // the retracted head at the X stop. Keep the complete blank machinable.
      final halfTravel = (specs[0].upper - specs[0].lower) / 2;
      final loadingRadius = head.width
        / 2 + installedVise.body.width / 2 + materia.robot.collision.CollisionClearance.MARGIN * 1000;
      final fixtureOffset = Math.max(0.0, loadingRadius - halfTravel);
      if (fixtureOffset + STOCK_WIDTH / 2 > halfTravel || fixtureOffset + installedVise.body.width / 2
        > table.width / 2) {
        throw "The vise cannot load beside the head while retaining full blank travel";
      }
      final visePose = AssemblyFrames.translation(tableX + fixtureOffset, saddleY, tableTop);
      include("vise", installedVise, visePose);
      zeroPoses.set("vise/body", visePose);
      connect("table", "vise/body");
      addMate("vise-mount", "fixed", "table", "to-vise/body", "vise/body", "attach-vise/body");
      if (includeWorkpiece) {
        attach("stock",
          RouterPlate(null, STOCK_WIDTH, STOCK_DEPTH, STOCK_HEIGHT, STOCK_MATERIAL, "Bearing block blank",
          {workpiece: true}),
          AssemblyFrames.compose(zeroPose("vise/body"), installedVise.seat),
          "vise/body");
      }
    }

    exposeConnector("gaugeLine", "spindle", "gaugeLine");
    exposeConnector("toolTip", "tool", "tip");
    group("Electrical");
    attach("powerSupply",
      ThreePhaseRectifier(materia.machine.control.power.AcMains(ThreePhase,
      materia.machine.control.power.AcRmsVoltage(400), 50),
      materia.machine.control.power.DcCurrent(20),
      4,
      240,
      120,
      100,
      8000),
      AssemblyFrames.translation(-190, columnPose.y, 0),
      "base");
    exposePort("mains", "powerSupply", "mains");
    final xScrewLength = table.width
      + specs[0].upper - specs[0].lower + 2 * (BallScrew.INPUT_JOURNAL_LENGTH + ScrewSupportUnit.bk12().length);
    driveScrew({
      spec: specs[0],
      parent: "saddle",
      carriage: "table",
      start: [-xScrewLength / 2, saddleY, tableBottom - railSpec.blockHeight / 2],
      along: [1.0, 0, 0],
      up: [0.0, 0, 1],
      length: xScrewLength,
      nutCenter: [tableX, saddleY, tableBottom - railSpec.blockHeight / 2]
    });
    final yNut = BallNut();
    final yNutFace = yNut.bodyLength / 2 + yNut.flangeThickness;
    driveScrew({
      spec: specs[1],
      parent: "base",
      carriage: "saddle",
      start: [0.0, yRailStart, saddleBottom + saddle.screwHeight],
      along: [0.0, 1, 0],
      up: [0.0, 0, 1],
      length: yRailLength + Y_SCREW_EXTENSION,
      nutCenter: [0.0, saddleY + saddle.depth / 2 - yNutFace, saddleBottom + saddle.screwHeight]
    });
    final zScrewTop = columnPose.z + column.height + railSpec.railEndMargin;
    final zScrewX = column.width / 2 + BallNut().flangeDiameter / 2 + 2;
    driveScrew({
      spec: specs[2],
      parent: "column",
      carriage: "head",
      start: [zScrewX, (headBack + columnFront) / 2, zScrewTop],
      along: [0.0, 0, -1],
      up: [1.0, 0, 0],
      length: column.height - Z_SCREW_SHORTENING,
      nutCenter: [zScrewX, (headBack + columnFront) / 2, headZ + head.height / 2]
    });
    group("Spindle/Belt drive");
    final pulley = TimingPulley(HTD5M, 20, 20, 15);
    final motorPulley = TimingPulley(HTD5M, 20, 20, 15);
    final belt = TimingBelt.twoPulley(HTD5M,
      20, 20, 150, 15, 5000); // Assumed glass-cord EA per mm width, pending vendor data.
    final beltZ = gaugeZero.z + spindle.connector("pulley").frame.z;
    attach("spindlePulley", pulley, AssemblyFrames.translation(0, spindleY, beltZ), "spindle");
    final spindleDrive = SpindleMotor(true);
    final motorFaceZ = beltZ + motorPulley.thickness;
    attach("spindleMotor", spindleDrive, orient(150, spindleY, motorFaceZ, [0.0, 1, 0], [0.0, 0, -1]), "head");
    final shelfBottom = motorFaceZ - 8;
    attach("spindleMotorShelf",
      MillMotorPlate("MILL-SPINDLE-MOTOR-SHELF", spindleDrive.rating.bodyDiameter + 20, 8,
      motorPulley.outsideDiameter + 2),
      AssemblyFrames.translation(150, spindleY, shelfBottom),
      "head");
    attach("spindleMotorRiser",
      MillDriveBox("MILL-SPINDLE-MOTOR-RISER", 20, 100, shelfBottom - headZ - head.height),
      AssemblyFrames.translation(head.width / 2, spindleY + 5, headZ + head.height),
      "head");
    addComponent("spindleMotorPulley", motorPulley);
    zeroPoses.set("spindleMotorPulley", AssemblyFrames.translation(150, spindleY, beltZ));
    connect("spindleMotor", "spindleMotorPulley");
    addMateOnAxis("spindle-motor-turn",
      "continuous",
      "spindleMotor",
      "to-spindleMotorPulley",
      "spindleMotorPulley",
      "attach-spindleMotorPulley",
      {axis: AssemblyVector(0, 0, 1)});
    attach("spindleMotorShaft",
      spindleDrive.shaft(),
      orient(150, spindleY, motorFaceZ, [0.0, 1, 0], [0.0, 0, -1]),
      "spindleMotorPulley");
    attach("spindleBelt", belt, AssemblyFrames.translation(0, spindleY, beltZ + pulley.thickness / 2), "head");
    addBeltPath({
      belt: "spindleBelt",
      wraps: [
        {instanceId: "spindlePulley", connectorName: "axis"},
        {instanceId: "spindleMotorPulley", connectorName: "axis"}
      ]
    });
    final motorRatio = addTransmission("spindle-belt",
      "spindle-turn",
      "spindle-motor-turn",
      Transmission.BeltReduction("spindleBelt", "spindlePulley", "spindleMotorPulley"),
      materia.machine.assembly.Sense.Same);
    group("Electrical");
    final spindleDriver = "spindleMotorDriver";
    attach(spindleDriver,
      MotorDriver("GENERIC-400V-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(20)),
      AssemblyFrames.translation(-190, base.depth / 2 - 30, 0),
      "base");
    connectPorts("spindle-power", "powerSupply", "power4", spindleDriver, "power");
    powerCableCuts.push(cableCut(zeroPose("spindleMotor"), zeroPose(spindleDriver), 0));
    declareServices();
    installCovers();
    // The rail and motor screws follow from the bolted faces the parts declare, not from a list here.
    deriveFasteners();
    addMotor("spindleMotor",
      "spindle-motor-turn",
      "spindleMotor",
      spindleDriver,
      0.5,
      {
        processVelocity: {
          speedChannel: "spindle.speed",
          directionChannel: "spindle.direction",
          radiansPerSpeedUnit: motorRatio * 2 * Math.PI / 60
        }
      });
  }

  /** How far the Y screw's rear bearing moves back into the column's bay to leave the rear cover its stack, mm. */
  public static inline final Y_SCREW_EXTENSION:Float = 12.5;
  /**
   * How much shorter the Z screw is to clear the Y rear cover, mm. Its lower 180 mm lay below the head's travel and carried nothing but the
   * floating bearing, which stood at the corner of the base where the Y rear cover's stack goes, and its cover wall would have stood at the
   * table's height.
   */
  public static inline final Z_SCREW_SHORTENING:Float = MillCasting.COVER_Z_SHORTENING;
  /** Clearance a cover's opening keeps round what it protects, mm. */
  public static inline final COVER_CLEARANCE:Float = 3;
  /** How far a cover end wall or carrier stands out beyond the flange plate it holds, so the screws keep their edge distance, mm. */
  public static inline final COVER_MARGIN:Float = 4;
  /** Thickness of the cover end walls and carriers, mm. */
  public static inline final COVER_PLATE:Float = 14;
  /** The cover row the mill buys (every end has less than 100 mm to fold into). */
  public static inline final COVER_ROW:String = "BELLOWS-LAMELLA-8x8";

  /** The installed way cover `id`. */
  public function coverOf(id:String):WayCover {
    final cover = wayCovers.get(id);
    if (cover == null) throw 'Bench mill has no way cover "$id"';
    return cover;
  }

  /** The cover skins, flanges and their mounting plates, all fitted after the enclosed hardware. */
  public function coverMembers():Array<String> return [for (entry in components())
    if ((entry.component is WayCoverMount) || (entry.component is WayCoverSection)) entry.id];

  /** A rail is unbolted with its cover off; a cover's own host remains present for its fastener checks. */
  public function coverInstallationOrder():Array<materia.machine.assembly.AssemblyIntegrity.FastenerFitOrder> {
    final members = coverMembers();
    final ground = [for (entry in components()) if (!members.contains(entry.id)) entry.id];
    final derived = derivedFasteners();
    if (derived == null) throw "The mill derived no fasteners";
    return [for (id in members) {
      final hosts = [for (joint in derived.joints) if (joint.clampedMember == id) joint.receivingMember];
      {
        member: id, fastened: [for (other in ground) if (!hosts.contains(other)) other]
      };
    }];
  }

  function dot(a:ReadonlyArray<Float>, b:Array<Float>):Float return a[0] * b[0] + a[1] * b[1] + a[2] * b[2];

  /**
   * One way cover and its mounting plates: an end wall for the fixed flange (and a carrier for the moving one where the moving member
   * has no face of its own), the cover from `WayCover.installOn`, all at the zero pose. `origin` is the fixed flange's mounting plane on
   * the surface the box cover stands on, `along` runs from it to the moving flange, whose plane at joint value 0 is `moving0`. The
   * fixed and moving ends' space is measured at the end stop where they are closest.
   */
  function coverFrom(spec:MillCoverSpec):WayCover {
    final leader = spec.leader;
    final origin = spec.origin;
    final moving0 = spec.moving0;
    final along = spec.along;
    final up = spec.up;
    group(leader.id.toUpperCase() + " axis/Protection");
    final axis = axisDirection(leader.id);
    final folded = dot(axis, along) > 0 ? leader.lower : leader.upper;
    final closest = [for (k in 0...3) moving0[k] + axis[k] * folded];
    final space = dot([for (k in 0...3) closest[k] - origin[k]], along);
    final plan = WayCoverPlan(WayCoverCatalog.get(spec.row), spec.width, spec.height, leader.upper - leader.lower,
      space, spec.shape);
    final suffix = spec.id.removePrefix("cover");
    final wall = "wall" + suffix;
    attach(wall, WayCoverMount("MILL-COVER-WALL-" + suffix.toUpperCase(), plan.fullPlateHalf() + COVER_MARGIN,
      plan.plateHigh() + COVER_MARGIN, COVER_PLATE, {
        bores: spec.wallBores,
        cuts: spec.wallCuts,
        below: spec.wallBelow,
        attachment: MillCoverFeet.of(wall)
      }), orient(origin[0], origin[1], origin[2], up, along), spec.wallParent);
    var host = spec.movingParent;
    final carrierBores = spec.carrierBores;
    if (carrierBores != null) {
      host = "carrier" + suffix;
      attach(host,
        WayCoverMount("MILL-COVER-CARRIER-" + suffix.toUpperCase(), plan.plateHalf() + COVER_MARGIN,
        plan.plateHigh() + COVER_MARGIN, COVER_PLATE, {
          bores: carrierBores,
          below: spec.wallBelow,
          attachment: MillCoverFeet.of(host)
        }),
        orient(moving0[0], moving0[1], moving0[2], up, [-along[0], -along[1], -along[2]]), spec.movingParent);
    }
    final cover = WayCover.installOn(this, this, {
      id: spec.id, row: spec.row, fixedParent: wall, movingParent: host, leader: {
        id: leader.id,
        lower: leader.lower,
        upper: leader.upper,
        initial: leader.initial
      }, origin: origin, along: along, up: up, width: spec.width, height: spec.height,
      space: space, shape: spec.shape
    });
    wayCovers.set(spec.id, cover);
    return cover;
  }

  /**
   * Chip protection, built into the mill: a box cover on each end of each axis, all of one lamella bellows (`COVER_ROW`).
   * Y has a cover either side of the saddle from an end wall behind the bearing to the saddle's face; X either side of the table from an end
   * wall on the saddle's bridge to the table's end face; Z above and below the nut, from a wall at the bearing to a carrier on the head.
   * The cover walls are the surfaces they stand on: the base top for Y, the saddle top for X, the column's side face for Z.
   */
  function installCovers():Void {
    final bk = ScrewSupportUnit.bk12();
    final bf = ScrewSupportUnit.bf12();
    final up = [0.0, 0, 1];
    final baseTop = base.height;
    final rail = guideBlock.spec;
    final xSpec = specs[0];
    final ySpec = specs[1];
    final zSpec = specs[2];
    final saddlePose = zeroPose("saddle");
    final tablePose = zeroPose("table");
    final nut = BallNut();
    // The rails stand through a wall as it stands on the base: a slot clears each, a little wider than the rail.
    final railSlots:Array<MountCut> = [for (side in [-1, 1]) {
      x0: side * base.railSpacing / 2 - rail.railWidth / 2 - 3.5,
      x1: side * base.railSpacing / 2 + rail.railWidth / 2 + 3.5,
      y0: -1.0,
      y1: rail.railHeight + 4
    }];
    final screwYUp = zeroPose("screwY").z - baseTop;
    final yWidth = 2 * (base.railSpacing / 2 + rail.blockWidth / 2 + COVER_CLEARANCE);
    // The faces on the saddle the moving flanges are bolted to span the saddle's height.
    final saddleHost = WayCoverPlan.boxCover(saddlePose.z - baseTop, saddlePose.z + saddle.height - baseTop,
      saddle.width / 2);
    // Y front: the wall stands in front of the front bearing's stand and the coupling passes through it; the cover encloses the bearing.
    final frontWall = zeroPose("screwYFixed").y - Math.max(bk.length, standLength(bk)) / 2 - 7;
    final yCoupling = axisDrives[1].coupling.outerDiameter + 6;
    coverFrom({
      id: "coverYFront",
      row: COVER_ROW,
      wallParent: "base",
      movingParent: "saddle",
      leader: ySpec,
      origin: [0.0, frontWall, baseTop],
      moving0: [0.0, saddlePose.y - saddle.depth / 2, baseTop],
      along: [0.0, 1, 0],
      up: up,
      width: yWidth,
      height: screwYUp + 22,
      shape: saddleHost,
      wallBores: [{x: 0.0, y: screwYUp, d: yCoupling}],
      wallCuts: railSlots,
      wallBelow: 0
    });
    // Y rear: the wall stands in front of the rear bearing, which has moved back into the column's bay; the screw passes through it.
    final rearWall = zeroPose("screwYFloating").y - Math.max(bf.length, standLength(bf)) / 2 - 2 - COVER_PLATE;
    final bracketTop = screwYUp + nut.flangeDiameter / 2 + 11;
    coverFrom({
      id: "coverYRear",
      row: COVER_ROW,
      wallParent: "base",
      movingParent: "saddle",
      leader: ySpec,
      origin: [0.0, rearWall, baseTop],
      moving0: [0.0, saddlePose.y + saddle.depth / 2, baseTop],
      along: [0.0, -1, 0],
      up: up,
      width: yWidth,
      height: bracketTop + COVER_CLEARANCE,
      shape: saddleHost,
      wallBores: [{x: 0.0, y: screwYUp, d: 24.0}],
      wallCuts: railSlots,
      wallBelow: 0
    });
    // X: the covers stand on the saddle's top, between the rails' outer edges and the saddle's sides, and their walls on the bridges that
    // carry the screw's bearings; the nesting grows toward the wall so the skins at the table stay narrower than the table.
    final floor = saddlePose.z + saddle.height;
    final bridgeTop = zeroPose("screwXNearBridge").z + 10;
    final screwXUp = zeroPose("screwX").z - floor;
    final xWidth = 2 * (saddle.railSpacing / 2 + rail.railWidth / 2 + 4);
    final tableHost = WayCoverPlan.boxCover(tablePose.z - floor, tablePose.z + table.height - floor,
      table.depth / 2 - 3,
      true);
    final leftWall = zeroPose("screwXFixed").x - bk.length / 2 - 7;
    final xCoupling = axisDrives[0].coupling.outerDiameter + 6;
    coverFrom({
      id: "coverXLeft",
      row: COVER_ROW,
      wallParent: "screwXNearBridge",
      movingParent: "table",
      leader: xSpec,
      origin: [leftWall, saddlePose.y, floor],
      moving0: [tablePose.x - table.width / 2, saddlePose.y, floor],
      along: [1.0, 0, 0],
      up: up,
      width: xWidth,
      height: screwXUp + 19,
      shape: tableHost,
      wallBores: [{x: 0.0, y: screwXUp, d: xCoupling}],
      wallCuts: [],
      wallBelow: floor - bridgeTop
    });
    final rightWall = Math.max(zeroPose("screwXFloating").x + bf.length / 2,
      zeroPose("screwX").x + axisDrives[0].screw.totalLength) + 2;
    coverFrom({
      id: "coverXRight",
      row: COVER_ROW,
      wallParent: "screwXFarBridge",
      movingParent: "table",
      leader: xSpec,
      origin: [rightWall, saddlePose.y, floor],
      moving0: [tablePose.x + table.width / 2, saddlePose.y, floor],
      along: [-1.0, 0, 0],
      up: up,
      width: xWidth,
      height: screwXUp + 19,
      shape: tableHost,
      wallBores: [],
      wallCuts: [],
      wallBelow: floor - bridgeTop
    });
    // Z: the covers stand on the column's side face, open toward it, and run along the screw above and below the nut; the walls are on the
    // column, at the bearings, and the carriers on the head, above the nut and below its bracket.
    final side = column.width / 2 + 1;
    final screwZ = zeroPose("screwZ");
    final carrier = COVER_PLATE;
    final screwZUp = screwZ.x - side;
    final zWidth = Math.max(bk.width, bf.width) + 2 * COVER_CLEARANCE;
    final zHeight = Math.max(bk.height, bf.height) + COVER_CLEARANCE;
    final topWall = Math.max(zeroPose("screwZFixed").z + bk.length / 2,
      zeroPose("screwZStand0").z + standLength(bk) / 2) + 1;
    final zCoupling = axisDrives[2].coupling.outerDiameter + 6;
    final nutTop = zeroPose("screwZNut").z;
    final bracketBottom = zeroPose("screwZNutBracket").z - 8;
    final zeroUp = [1.0, 0, 0];
    coverFrom({
      id: "coverZTop",
      row: COVER_ROW,
      wallParent: "column",
      movingParent: "head",
      leader: zSpec,
      origin: [side, screwZ.y, topWall],
      moving0: [side, screwZ.y, nutTop + carrier],
      along: [0.0, 0, -1],
      up: zeroUp,
      width: zWidth,
      height: zHeight,
      shape: WayCoverPlan.boxCover(),
      wallBores: [{x: 0.0, y: screwZUp, d: zCoupling}],
      wallCuts: [],
      wallBelow: 1,
      carrierBores: [{x: 0.0, y: screwZUp, d: 24.0}]
    });
    final bottomWall = Math.min(zeroPose("screwZFloating").z - bf.length / 2,
      screwZ.z - axisDrives[2].screw.totalLength) - 4;
    // The carrier under the bracket clears the nut flange's bolts, whose nuts and washers stand on the bracket's far side.
    var boltReach = 0.0;
    for (point in nut.boltPattern()) boltReach = Math.max(boltReach, Math.sqrt(point.x * point.x + point.y * point.y));
    coverFrom({
      id: "coverZBottom",
      row: COVER_ROW,
      wallParent: "column",
      movingParent: "head",
      leader: zSpec,
      origin: [side, screwZ.y, bottomWall],
      moving0: [side, screwZ.y, bracketBottom - carrier],
      along: [0.0, 0, 1],
      up: zeroUp,
      width: zWidth,
      height: zHeight,
      shape: WayCoverPlan.boxCover(),
      wallBores: [],
      wallCuts: [],
      wallBelow: 1,
      carrierBores: [{x: 0.0, y: screwZUp, d: 2 * (boltReach + 8)}]
    });
    // The Y covers keep chips and coolant off the rails and the screw; what gets past their wipers runs along the base's gutters to the drain
    // holes at the front, which open into the hollow base over the chip tray.
    final gutterTop = base.height - MillCasting.BODY_PAD;
    final gutterFall = (MillCasting.GUTTER_REAR - MillCasting.GUTTER_FRONT) * MillCasting.GUTTER_FALL;
    final drains:Array<ChannelDrain> = [for (sign in [-1.0, 1.0]) {
      high: [sign * MillCasting.GUTTER_CENTRE, MillCasting.GUTTER_REAR, gutterTop],
      low: [sign * MillCasting.GUTTER_CENTRE, MillCasting.GUTTER_FRONT, gutterTop - gutterFall],
      drain: "base",
      diameter: MillCasting.DRAIN_DIAMETER,
      outletZ: base.height - 25
    }];
    final yMembers = coverOf("coverYFront").members().concat(coverOf("coverYRear").members());
    addDesignRequirement(GuardedChannel("yCoverGutters", "base", yMembers, drains));
    // Wipers on the twelve guide blocks, an end scraper at each end.
    addBomItem(WayWiperCatalog.bomItem("WIPER-HG15-SCRAPER", 24));
  }

  /** Where in the column the Z supports' bosses are cast: under the feet of the supports `driveScrew` places on the screw. */
  static function zBosses():Array<ColumnBoss> {
    final casting = MillColumn();
    final rail = LinearRailBlock.metric(RAIL).spec;
    final near = ScrewSupportUnit.bk12();
    final far = ScrewSupportUnit.bf12();
    // The screw runs from the column's top plus the rail's end margin down its height; the supports' feet look at the column from the
    // middle of the gap between its front and the head's back.
    final top = casting.height + rail.railEndMargin;
    final y = -casting.depth / 2 - rail.blockHeight / 2;
    return [for (end in 0...2) {
      final unit = end == 0 ? near : far;
      final offset = end == 0 ? BallScrew.INPUT_JOURNAL_LENGTH - near.length / 2 : casting.height - Z_SCREW_SHORTENING
        - BallScrew.JOURNAL_LENGTH / 2;
      {
        y: y, z: top - offset, width: standWidth(unit), length: standLength(unit), back: Z_BOSS_BACK
      };
    }];
  }

  /** The x of a boss's back face, mm: it is let 15 mm into the 20 mm wall and its face stands 1 mm proud. */
  static inline final Z_BOSS_BACK:Float = 75;

  /** A stand's footprint under a support: the foot's hole pattern with room for the screws' edge distance (`JointFasteners.EDGE_DIAMETERS`). */
  static function standWidth(unit:ScrewSupportUnit):Float return Math.max(unit.width, unit.spec.pitch + 2 * 8);
  static function standLength(unit:ScrewSupportUnit):Float return Math.max(unit.length,
    unit.spec.longitudinalPitch + 2 * 8);

  /** The workpiece, its clamps and the vise: the operator takes them off the table to reach the carriage screws. */
  public function workholdingMembers():Array<String> return [for (entry in components()) if (entry.id == "stock"
    || entry.id == "clampLeft"
    || entry.id == "clampRight" || entry.id.startsWith("vise/")) entry.id];

  /** Conservative routing allowance until the actual cable paths are designed. */
  function cableCut(motor:AssemblyFrame, driver:AssemblyFrame, extra:Float):BomCut {
    var travel = 0.0;
    for (axis in specs) travel += axis.upper - axis.lower;
    final distance = Math.abs(motor.x - driver.x) + Math.abs(motor.y - driver.y) + Math.abs(motor.z - driver.z);
    return {length: Math.fceil((distance + travel + extra + 500) / 100) / 10, count: 1};
  }

  function declareServices():Void {
    for (axis in specs) {
      final chain = CableChain(ComponentValues().setNumber("travel", axis.upper - axis.lower));
      final metres = Math.fceil(chain.developedLength()) / 1000;
      final item = chain.bom;
      addBomItem({
        partNumber: item.partNumber,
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
        measure: {value: metres, unit: "m"},
        cuts: [{length: metres, count: 1}]
      });
    }
    var powerLength = 0.0;
    var encoderLength = 0.0;
    for (cut in powerCableCuts) powerLength += cut.length * cut.count;
    for (cut in encoderCableCuts) encoderLength += cut.length * cut.count;
    addBomItem({
      partNumber: "MILL-POWER-CABLE-4C-400V-ASSUMED",
      description: "Assumed continuous-flex motor power cable",
      fingerprint: materia.machine.component.BomRevision.fingerprint("flex-power|400V|4-core|continuous-flex", 1),
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [
        ProcurementCodec.requirement("ratedVoltage", "V", 400),
        ProcurementCodec.requirement("cores", "1", null, null, 4),
        ProcurementCodec.choice("service", "continuous flex")
      ],
      measure: {value: powerLength, unit: "m"},
      cuts: powerCableCuts
    });
    addBomItem({
      partNumber: "MILL-ENCODER-CABLE-ASSUMED",
      description: "Assumed shielded continuous-flex encoder cable",
      fingerprint: materia.machine.component.BomRevision.fingerprint("encoder|shielded|continuous-flex", 1),
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [
        ProcurementCodec.choice("signal", "incremental encoder"),
        ProcurementCodec.choice("shield", "shielded"),
        ProcurementCodec.choice("service", "continuous flex")
      ],
      measure: {value: encoderLength, unit: "m"},
      cuts: encoderCableCuts
    });
    addBomItem({
      partNumber: "MILL-LUBE-15-OUT-ASSUMED",
      description: "Assumed manual way-oil pump and distribution set",
      fingerprint: materia.machine.component.BomRevision.fingerprint("manual-way-oil|15-outlets|ISO-VG-68", 1),
      quantity: 1,
      material: null,
      procurement: Buy(null, null, null),
      maturity: "Assumed",
      requirements: [
        ProcurementCodec.requirement("outlets", "1", 15),
        ProcurementCodec.choice("lubricant", "ISO VG 68 way oil"),
        ProcurementCodec.choice("operation", "manual")
      ]
    });
    addBomItem({
      partNumber: "MILL-WAY-OIL-ISO-VG68",
      description: "ISO VG 68 way oil, initial fill",
      fingerprint: materia.machine.component.BomRevision.fingerprint("ISO-3448|viscosity-grade-68", 1),
      quantity: 1,
      material: null,
      procurement: Buy(null, null, "ISO 3448"),
      maturity: "Assumed",
      requirements: [ProcurementCodec.requirement("viscosityGrade", "1", null, null, 68)],
      measure: {value: 1, unit: "l"}
    });
  }

  function driveScrew(drive:MillScrewDrive):Void {
    final spec = drive.spec;
    final parent = drive.parent;
    final carriage = drive.carriage;
    final start = drive.start;
    final along = drive.along;
    final up = drive.up;
    final length = drive.length;
    final nutCenter = drive.nutCenter;
    group(spec.id.toUpperCase() + " axis/Drive");
    final id = "screw" + spec.id.toUpperCase();
    final motorId = "motor" + spec.id.toUpperCase();
    final motor = ServoMotor.model(spec.id == "z" ? "GENERIC-HV-SERVO-750W" : "GENERIC-HV-SERVO-400W");
    final screw = BallScrew(length);
    final nut = BallNut();
    final brake = spec.id == "z" ? ShaftBrakePart(motor.rating.shaftDiameter, "shell") : null;
    final plateThickness = 8.0;
    final brakeEnd = brake == null ? 0.0 : plateThickness + brake.depth;
    final couplingLength = brake == null ? null : 2 * (motor.rating.shaftLength - brakeEnd - 1);
    final coupling = ShaftCoupling(motor.rating.shaftDiameter, BallScrew.JOURNAL_DIAMETER, null, couplingLength);
    if (coupling.length / 2 < Math.max(coupling.boreA,
      coupling.boreB) * 0.75) {
      throw "Shaft brake leaves insufficient coupling engagement";
    }
    axisDrives.push({spec: spec, screw: screw, motor: motor, coupling: coupling, brake: brake});
    final shaftLength = motor.rating.shaftLength;
    // The shaft seats through side A to the sleeve midpoint; side B seats on the screw.
    if (shaftLength < coupling.length / 2) throw "Motor shaft is too short for its coupling";
    final motorOffset = shaftLength;
    final motorPose = orient(start[0] - along[0] * motorOffset,
      start[1] - along[1] * motorOffset,
      start[2] - along[2] * motorOffset,
      up,
      along);
    final couplingPose = orient(start[0] - along[0] * coupling.length / 2,
      start[1] - along[1] * coupling.length / 2,
      start[2] - along[2] * coupling.length / 2,
      up,
      along);
    attach(motorId, motor, motorPose, parent);
    addComponent(id, screw);
    zeroPoses.set(id, orient(start[0], start[1], start[2], up, along));
    connect(motorId, id);

    attach(id + "Coupling", coupling, couplingPose, id);
    attach(motorId + "Shaft", motor.shaft(), motorPose, id);
    if (brake != null) {
      final brakePose = orient(motorPose.x + along[0] * plateThickness,
        motorPose.y + along[1] * plateThickness,
        motorPose.z + along[2] * plateThickness,
        up,
        along);
      for (role in ["front", "shell", "back"]) {
        for (sector in 0...ShaftBrakePart.sectorCount(brake.bore, role)) {
          final part = role == "shell" && sector == 0 ? brake : ShaftBrakePart(brake.bore, role, sector);
          attach(motorId + 'Brake-$role-$sector', part, brakePose, parent);
        }
      }
      for (role in ["hub",
        "disc"]) {
        attach(motorId + 'Brake-$role', ShaftBrakePart(brake.bore, role), brakePose, id);
      }
    }
    final faceDistance = nut.bodyLength / 2 + nut.flangeThickness;
    attach(id + "NutBracket",
      MillNutBracket(nut, spec.id, spec.id == "x" ? tableTop - table.height - nutCenter[2] : 0),
      orient(nutCenter[0] + along[0] * faceDistance,
      nutCenter[1] + along[1] * faceDistance,
      nutCenter[2] + along[2] * faceDistance,
      up,
      along),
      carriage);
    // The nut's flange bolts to its bracket; the bracket carries it.
    final nutOffset = nut.bodyLength / 2;
    attach(id + "Nut",
      nut,
      orient(nutCenter[0] - along[0] * nutOffset,
      nutCenter[1] - along[1] * nutOffset,
      nutCenter[2] - along[2] * nutOffset,
      up,
      along),
      id + "NutBracket");
    final near = ScrewSupportUnit.bk12();
    final far = ScrewSupportUnit.bf12();
    for (end in 0...2) {
      final support = end == 0 ? near : far;
      final offset = end == 0
        ? BallScrew.INPUT_JOURNAL_LENGTH - near.length / 2 : length - BallScrew.JOURNAL_LENGTH / 2;
      attach(id + (end == 0 ? "Fixed" : "Floating"),
        support,
        orient(start[0] + along[0] * offset, start[1] + along[1] * offset, start[2] + along[2] * offset, up, along),
        parent);
    }
    final couplingStart = shaftLength - coupling.length / 2;
    final flange = motor.mounting();
    if (flange == null || flange.holes.length != 4) throw "Axis motor needs its declared four-hole flange";
    // The plate's through bore passes the shaft, or the coupling when it starts inside the plate; the pilot locates in a recess.
    final plateBore = couplingStart < plateThickness ? coupling.outerDiameter : motor.rating.shaftDiameter;
    final motorPlate = MillMotorPlate("MILL-" + spec.id.toUpperCase() + "-MOTOR-PLATE",
      motor.rating.bodyDiameter + 20, plateThickness, plateBore, flange);
    if (spec.id == "y") {
      final footZ = start[2] + near.connector("mount").frame.y;
      for (end in 0...2) {
        final unit = end == 0 ? near : far;
        final offset = end
          == 0 ? BallScrew.INPUT_JOURNAL_LENGTH - near.length / 2 : length - BallScrew.JOURNAL_LENGTH / 2;
        attach(id + 'Stand$end',
          MillDriveBox(end == 0 ? "MILL-Y-STAND-FIXED" : "MILL-Y-STAND-FLOATING", standWidth(unit),
          standLength(unit), footZ - base.height, true),
          AssemblyFrames.translation(start[0], start[1] + offset, base.height),
          parent);
      }
      final plateBottom = start[2] - motorPlate.width / 2;
      final front = -base.depth / 2;
      attach(motorId + "Bridge",
        MillDriveBox("MILL-Y-MOTOR-BRIDGE", motorPlate.width, front - motorPose.y, plateBottom - base.height + 10),
        AssemblyFrames.translation(0, (front + motorPose.y) / 2, base.height - 10),
        parent);
    } else if (spec.id == "x") {
      final footZ = start[2] + near.connector("mount").frame.y;
      for (side in [-1, 1]) {
        // The bridge ends against the motor plate's inner face: nothing stands behind the plate, where the flange screws' heads
        // and their drivers are.
        final reach = Math.abs(motorPose.x) - motorPlate.thickness - saddle.width / 2;
        attach(id + (side < 0 ? "NearBridge" : "FarBridge"),
          MillDriveBox(side < 0 ? "MILL-X-BRIDGE-NEAR" : "MILL-X-BRIDGE-FAR", reach, 80, 10, true),
          AssemblyFrames.translation(side * (saddle.width / 2 + reach / 2), start[1], footZ - 10),
          parent);
      }
    } else {
      // Each Z support's foot is bolted to a steel boss cast into the column's side wall (`zBosses`): the boss fills a pocket in the
      // wall and stands 1 mm proud of it, which is where the support's foot plane is. Cast in, it needs no screws of its own.
      final columnPose = zeroPose(parent);
      for (end in 0...2) {
        final unit = end == 0 ? near : far;
        final offset = end
          == 0 ? BallScrew.INPUT_JOURNAL_LENGTH - near.length / 2 : length - BallScrew.JOURNAL_LENGTH / 2;
        final footX = start[0] + unit.connector("mount").frame.y;
        final boss = column.bosses[end];
        if (Math.abs(footX - (column.width / 2 + 1)) > 1e-6
          || Math.abs(start[2] - offset - (columnPose.z + boss.z)) > 1e-6
          || Math.abs(start[1] - (columnPose.y + boss.y)) > 1e-6) {
          throw "The column's Z support bosses are not under the supports' feet";
        }
        attach(id + 'Stand$end',
          MillDriveBox(end == 0 ? "MILL-Z-BOSS-FIXED" : "MILL-Z-BOSS-FLOATING", boss.width, boss.length,
          footX - boss.back, true),
          orient(boss.back, start[1], start[2] - offset, [0.0, 0, 1], [1.0, 0, 0]),
          parent);
      }
    }
    if (spec.id == "z") {
      final top = zeroPose(parent).z + column.height;
      attach(motorId + "Post",
        MillDriveBox("MILL-Z-MOTOR-POST", 20, 20, motorPose.z - motorPlate.thickness - top),
        AssemblyFrames.translation(column.width / 2 - 10, start[1] + motorPlate.width / 2 - 10, top),
        parent);
    }
    attach(motorId + "Plate", motorPlate, motorPose, parent);
    final ratio = addTransmission(id + "-lead", spec.id, id + "-turn", Transmission.LeadScrew(id, id + "Nut"),
      Opposite);
    // Motor zero agrees with the table/head's initial displacement.
    addMateOnAxis(id + "-turn",
      "continuous",
      motorId,
      'to-$id',
      id,
      'attach-$id',
      {axis: AssemblyVector(along[0], along[1], along[2]), value: ratio * spec.initial});
    if (spec.id == "z") {
      // Critical damping is an explicit simulation assumption for this drive;
      // leave stiffness to the position-dependent screw stretch law.
      setTransmissionOverrides(id + "-lead", Leave, Leave, Leave, State(1.0));
    }
    supportScrew(id + "-lead", near.support, far.support);
    final driver = motorId + "Driver";
    final index = if (spec.id == "x") 1 else if (spec.id == "y") 2 else 3;
    withGroup("Electrical", () -> attach(driver,
      MotorDriver("GENERIC-400V-SERVO-AMP", materia.machine.control.power.PhaseRmsCurrent(20)),
      AssemblyFrames.translation(-190 + index * 65, base.depth / 2 - 30, 0),
      "base"));
    powerCableCuts.push(cableCut(motorPose, zeroPose(driver), 0));
    encoderCableCuts.push(cableCut(motorPose, zeroPose(driver), motor.rating.bodyLength));
    connectPorts(driver + "-power", "powerSupply", 'power$index', driver, "power");
    // Assumed closed-loop position bandwidth, not the amplifier's 4 kHz sampling rate.
    // Critical damping and gains derived from the actual rotor + reflected rigid load.
    addMotor(motorId, id + "-turn", motorId, driver, 0.5, {servoBandwidthHz: 30.0, servoDampingRatio: 1.0});
    if (brake != null) bindMotorBrake(motorId, motorId + "Brake-shell-0", "zBrake.release", "zBrake.released", 250, 30);
    final encoderId = motorId + "Encoder";
    attach(encoderId,
      ShaftEncoder(motor.rating.encoderCounts, true),
      orient(motorPose.x - along[0] * motor.rating.bodyLength,
      motorPose.y - along[1] * motor.rating.bodyLength,
      motorPose.z - along[2] * motor.rating.bodyLength,
      up,
      [-along[0], -along[1], -along[2]]),
      motorId);
    addEncoder(encoderId, id + "-turn", encoderId, motorId);
  }

  /** Predicted loaded encoder datum: gravity stretches the vertical screw by F/K.
   * A real machine establishes this offset by touch-off under load. This changes
   * the encoder work origin, not the nominal pocket dimensions or stock allowance.
   */
  public function gravityDatumCorrectionMm():Float {
    final assembly = definition();
    final axes = [for (joint in assembly.joints) if (joint.id == "z") joint];
    if (axes.length != 1) throw "Loaded datum needs one vertical axis";
    final movingRoot = axes[0].child;
    final parents = mateParents();
    var mass = 0.0;
    for (entry in components()) {
      var at = entry.id;
      while (at != movingRoot) {
        final parent = parents.get(at);
        if (parent == null) break;
        at = parent;
      }
      if (at == movingRoot) mass += entry.component.massProperties().mass;
    }
    final relations = assembly.couplings;
    if (relations == null) throw "Loaded datum needs the vertical screw relation";
    final vertical = [for (coupling in relations) if (coupling.id == "screwZ-lead") coupling];
    if (vertical.length != 1) throw "Loaded datum needs one vertical screw relation";
    final stiffness = vertical[0].stiffness;
    if (stiffness == null || stiffness == 0) return 0; // An ideal rigid drive has no elastic correction.
    if (!(stiffness > 0) || !Math.isFinite(stiffness)) throw "Invalid vertical screw stiffness";
    return mass * materia.robot.model.DriveLoads.GRAVITY / stiffness;
  }

  public function workOffset():Array<Float> {
    final correction = gravityDatumCorrectionMm();
    final installedVise = vise;
    if (installedVise != null) {
      final datum = AssemblyFrames.compose(zeroPose("vise/body"), installedVise.datum);
      return [datum.x - gaugeZero.x, datum.y - gaugeZero.y, datum.z + STOCK_HEIGHT - gaugeZero.z + correction];
    }
    final stock = zeroPose("stock");
    return [
      stock.x - STOCK_WIDTH / 2 - gaugeZero.x,
      stock.y - STOCK_DEPTH / 2 - gaugeZero.y,
      stock.z + STOCK_HEIGHT - gaugeZero.z + correction
    ];
  }
  /** CAM forbidden boxes come from the installed clamps in stock work coordinates. */
  public function fixtures():Array<Fixture> {
    final stock = zeroPose("stock");
    final origin = AssemblyFrames.translation(stock.x - STOCK_WIDTH / 2,
      stock.y - STOCK_DEPTH / 2,
      stock.z + STOCK_HEIGHT);
    final inverse = AssemblyFrames.inverse(origin);
    final result:Array<Fixture> = [];
    final model = materia.cad.modeling.AssemblyModel("mm");
    addTo(model, "");
    final state = materia.cad.modeling.AssemblyState(model.definition("mill-fixtures"));
    for (spec in specs) state.setJoint(spec.id, 0);
    for (entry in components()) {
      if (entry.id == "clampLeft" || entry.id == "clampRight"
        || entry.id == "vise/fixedJaw" || entry.id == "vise/movingJaw" || entry.id == "vise/endStop") {
        final part = entry.component.geometry();
        final bounds = part.shape.bounds();
        final minimum = bounds.get_min();
        final maximum = bounds.get_max();
        final pose = AssemblyFrames.compose(inverse, state.worldPose(entry.id));
        final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
        final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
        for (x in [minimum.get_x(), maximum.get_x()]) {
          for (y in [minimum.get_y(), maximum.get_y()]) {
            for (z in [
              minimum.get_z(),
              maximum.get_z()
            ]) {
              final point = AssemblyFrames.transformPoint(pose, x, y, z);
              final values = [point.x, point.y, point.z];
              for (axis in 0...3) {
                low[axis] = Math.min(low[axis], values[axis]);
                high[axis] = Math.max(high[axis], values[axis]);
              }
            }
          }
        }
        part.close();
        result.push(Fixture(entry.id,
          low[0] / 1000,
          high[0] / 1000,
          low[1] / 1000,
          high[1] / 1000,
          low[2] / 1000,
          high[2] / 1000));
      }
    }
    return result;
  }

  public function tools():Array<Tool> return [Tool.shaped(1,
    tool.stickout / 1000,
    tool.cutter().withHolder(Er20Holder.DIAMETER / 1000, Er20Holder.LENGTH / 1000),
    tool.flutes)];
  public function axisOvertravel(id:String):Float {
    final room = overtravel.get(id);
    if (room == null) throw 'Bench mill has no axis "$id"';
    return room;
  }

  function slide(config:MillSlideSpec):Void {
    final spec = config.spec;
    final parent = config.parent;
    final guide = config.guide;
    final id = config.id;
    final block = config.block;
    final pose = config.pose;
    final axis = config.axis;
    final blockPoses = config.blockPoses;
    final inverse = AssemblyFrames.inverse(zeroPose(parent));
    final reach = guide.spec.railEndMargin + block.spec.blockLength / 2;
    var room = guide.length;
    for (support in blockPoses) {
      final first = AssemblyFrames.transformPoint(inverse,
        support.x + axis[0] * spec.lower,
        support.y + axis[1] * spec.lower,
        support.z + axis[2] * spec.lower).z;
      final last = AssemblyFrames.transformPoint(inverse,
        support.x + axis[0] * spec.upper,
        support.y + axis[1] * spec.upper,
        support.z + axis[2] * spec.upper).z;
      room = Math.min(room, Math.min(Math.min(first, last) - reach, guide.length - reach - Math.max(first, last)));
    }
    if (!(room > 0)) throw 'Bench mill ${spec.id} needs room beyond travel on its rail';
    overtravel.set(spec.id, room);
    axisDirections.set(spec.id, axis.copy());
    addComponent(id, block);
    zeroPoses.set(id, pose);
    connect(parent, id);
    addMateOnAxis(spec.id,
      "prismatic",
      parent,
      'to-$id',
      id,
      'attach-$id',
      {
        axis: AssemblyVector(axis[0], axis[1], axis[2]),
        value: spec.initial,
        limits: {lower: spec.lower, upper: spec.upper, velocity: null, effort: null, overtravel: room}
      });
  }

  /** Frame whose local +Y points along `up` and local +Z along `along`. */
  static function orient(x:Float, y:Float, z:Float, up:Array<Float>, along:Array<Float>):AssemblyFrame {
    final xx = up[1] * along[2] - up[2] * along[1];
    final xy = up[2] * along[0] - up[0] * along[2];
    final xz = up[0] * along[1] - up[1] * along[0];
    return AssemblyFrames.fromRotationMatrix(x, y, z, [xx, up[0], along[0], xy, up[1], along[1], xz, up[2], along[2]]);
  }

  /** A fixed root member at its world pose. */
  function place(id:String, component:MachineComponent, pose:AssemblyFrame):Void {
    addComponent(id, component, pose);
    zeroPoses.set(id, pose);
  }

  /** A member fixed to `parent`, at its world pose with every axis at zero. */
  public function attach(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, component);
    zeroPoses.set(id, pose);
    connect(parent, id);
    addMate('$id-mount', "fixed", parent, 'to-$id', id, 'attach-$id');
  }

  /** A member hung on `parent` at its world pose with every axis at zero, without a mate: the caller adds the joint (`WayCover.installOn`). */
  public function hang(id:String, component:MachineComponent, pose:AssemblyFrame, parent:String):Void {
    addComponent(id, component);
    zeroPoses.set(id, pose);
    connect(parent, id);
  }

  /** The world direction axis `id` moves its carriage as its coordinate grows, a unit vector. */
  public function axisDirection(id:String):ReadonlyArray<Float> {
    final direction = axisDirections.get(id);
    if (direction == null) throw 'Bench mill has no axis "$id"';
    return direction;
  }

  function component(id:String):MachineComponent {
    for (entry in components()) {
      if (entry.id == id) return entry.component;
    }
    throw 'Bench mill has no member "$id" yet';
  }

  /**
   * Connectors meeting at the child's origin with world-aligned axes, so joint axes are world
   * directions. Names carry the member ids, so members that share geometry can share one
   * definition holding all of their connectors.
   */
  function connect(parent:String, child:String):Void {
    final childPose = zeroPose(child);
    final meeting = AssemblyFrames.translation(childPose.x, childPose.y, childPose.z);
    addMemberConnector(parent, 'to-$child', AssemblyFrames.compose(AssemblyFrames.inverse(zeroPose(parent)), meeting));
    addMemberConnector(child, 'attach-$child', AssemblyFrames.compose(AssemblyFrames.inverse(childPose), meeting));
  }

  function zeroPose(id:String):AssemblyFrame {
    final pose = zeroPoses.get(id);
    if (pose == null) throw 'Bench mill has no member "$id" yet';
    return pose;
  }
}

/** Monolithic mounting feet, dimensioned in each wall/carrier's own frame. Only interfaces are listed; F1 selects all hardware. */
private class MillCoverFeet {
  static function box(x0:Float, x1:Float, y0:Float, y1:Float, z0:Float, z1:Float):MountStock
    return {x0: x0, x1: x1, y0: y0, y1: y1, z0: z0, z1: z1};
  static function frame(origin:{x:Float, y:Float, z:Float}, normal:{x:Float, y:Float, z:Float},
      ?axis:{x:Float, y:Float, z:Float}):AssemblyFrame
    return BoltedFace.frameOf(origin, normal, axis ?? {x: 1, y: 0, z: 0});
  static function pair(half:Float):Array<BoltHole> return [{x: -half, y: 0}, {x: half, y: 0}];
  static function foot(stock:Array<MountStock>, bolts:AssemblyFrame, pins:AssemblyFrame,
      half:Float):MountAttachment return {
        stock: stock,
        bolted: [BoltedFace.clamped("mount", bolts, pair(half), 5.5, 14, {size: "M5", drawn: false})],
        pinned: [PinnedFace("mount", pins, pair(half), 4, 7)]
      };
  public static function of(id:String):MountAttachment return switch id {
    case "wallYFront":
      foot([for (x in [-110.0, 110.0]) box(x - 12, x + 12, -4, 10, -35, 0)]
        .concat([for (x in [-110.0, 110.0]) box(x - 12, x + 12, -32, -4, -35, -21)]),
        frame({x: 0, y: -16, z: -21}, {x: 0, y: 0, z: -1}), frame({x: 0, y: -26, z: -21}, {x: 0, y: 0, z: -1}), 110);
    case "wallYRear":
      // The feet stop 3 mm before the power supply/column front at y = 155.
      foot([for (x in [-110.0, 110.0]) box(x - 12, x + 12, -4, 10, -28, 0)],
        frame({x: 0, y: -4, z: -20}, {x: 0, y: 1, z: 0}), frame({x: 0, y: -4, z: -8}, {x: 0, y: 1, z: 0}), 110);
    case "wallXLeft":
      foot([for (x in [-28.0, 28.0]) box(x - 10, x + 10, -11, 3, -36, 0)],
        frame({x: 0, y: -11, z: -24}, {x: 0, y: 1, z: 0}), frame({x: 0, y: -11, z: -8}, {x: 0, y: 1, z: 0}), 28);
    case "wallXRight":
      {
        stock: [box(-54, -40, -27, -11, -14, 0), box(40, 54, -27, -11, -14, 0)],
        bolted: [for (side in [-1, 1]) BoltedFace.clamped(side < 0 ? "mountLeft" : "mountRight",
          frame({x: side * 40, y: -19, z: -7}, {x: side, y: 0, z: 0}, {x: 0, y: 0, z: 1}), [{x: 0, y: 0}], 5.5, 14, {
            size: "M5",
            drawn: false
          })],
        pinned: [PinnedFace("mount", frame({x: 0, y: -11, z: -7}, {x: 0, y: 1, z: 0}), pair(18), 4, 7)]
      };
    case "wallZTop":
      // This sole lies outside the fixed cover flange; the root joins it to the end wall.
      foot([box(48, 117, -1, 13, -14, 0), box(66.9, 117, -1, 13, 0, 36)],
        frame({x: 91, y: -1, z: 8}, {x: 0, y: 1, z: 0}), frame({x: 91, y: -1, z: 24}, {x: 0, y: 1, z: 0}), 12);
    case "wallZBottom", "carrierZTop", "carrierZBottom":
      final sign = id == "carrierZTop" ? 1.0 : -1.0;
      foot([box(sign > 0 ? 48 : -96, sign > 0 ? 96 : -48, -1, 13, -36, 0)],
        frame({x: sign * 72, y: -1, z: -24}, {x: 0, y: 1, z: 0}), frame({x: sign * 72, y: -1, z: -8},
        {x: 0, y: 1, z: 0}), 12);
    case _: throw 'No mounting foot drawing for "$id"';
  };
}

/** Designed flat bracket bodies; source placement derives from the supported shaft and casting. */
class MillDriveBox extends MachineComponent {
  /** Whether a screw support stands on the top face (drilled and tapped to suit its foot). */
  final footed:Bool;
  /** A plate this thin is tapped through. */
  static inline final TAPPED_THROUGH:Float = 12;
  /** The deepest thread tapped in a stand, mm. */
  static inline final TAP_DEPTH:Float = 20;
  public function new(drawing:String, final width:Float, final depth:Float, final height:Float, footed:Bool = false) {
    super('MILL-BRACKET-$width-$depth-$height' + (footed ? "-footed" : ""), "Mill drive support bracket", "steel",
      true);
    this.footed = footed;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(materia.machine.component.Procurement.Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    materia.machine.component.ComponentNumberKey.encode(width),
    materia.machine.component.ComponentNumberKey.encode(depth),
    materia.machine.component.ComponentNumberKey.encode(height),
    footed ? "footed" : "plain"
  ].concat(drawingNumber == "MILL-X-BRIDGE-FAR" ? ["cover-mount-pad-1"] : []).join("|"), 1);
  /** The top face a screw support's foot is bolted to: drilled and tapped to suit the support, the whole top face. */
  override public function fasteningFaces():Array<BoltedFace> {
    final faces = footed ? [BoltedFace.drilledToSuit("foot",
      BoltedFace.frameOf({x: 0, y: 0, z: height}, {x: 0, y: 0, z: -1}, {x: 1, y: 0, z: 0}),
      width,
      depth,
      Math.min(height, TAP_DEPTH),
      height, {material: materia.machine.component.BoltedFace.ThreadMaterial.Steel, through: height <= TAPPED_THROUGH})]
      : [];
    if (drawingNumber == "MILL-X-BRIDGE-FAR") {
      for (side in [-1, 1]) {
        faces.push(BoltedFace.drilledToSuit(side < 0 ? "coverLeftMount" : "coverRightMount",
          BoltedFace.frameOf({x: width / 2 - 13, y: side * depth / 2, z: 2}, {x: 0, y: -side, z: 0},
          {x: 1, y: 0, z: 0}),
          26, 16, 12, depth, {material: materia.machine.component.BoltedFace.ThreadMaterial.Steel}));
      }
    }
    return faces;
  }
  override public function pinnedFaces():Array<PinnedFace> {
    if (drawingNumber != "MILL-X-BRIDGE-NEAR" && drawingNumber != "MILL-X-BRIDGE-FAR") return [];
    final near = drawingNumber == "MILL-X-BRIDGE-NEAR";
    final half = near ? 28.0 : 18.0;
    return [PinnedFace("coverMount",
      BoltedFace.frameOf({x: near ? -width / 2 + 32 : width / 2 - 13, y: 0, z: height},
      {x: 0, y: 0, z: -1}, {x: 0, y: 1, z: 0}), [
        {x: -half, y: 0},
        {x: half, y: 0}
      ], 4, 7)];
  }
  override public function machinable():Bool return footed;
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    var body:materia.cad.parametric.Feature = b.label(b.boxBetween(-width / 2, width / 2, -depth / 2, depth / 2, 0,
      height),
      "Bracket");
    if (drawingNumber == "MILL-X-BRIDGE-FAR") {
      body = b.label(b.unionAll([
        body,
        b.label(b.boxBetween(width / 2 - 28, width / 2, -depth / 2, depth / 2,
          -6, 1), "Cover mount pad")
      ]), "Bracket and pad");
    }
    return body;
  }
}

/**
 * A square plate a motor bolts to: a through bore of `bore` diameter, plus 1 mm clearance all round for what turns in it, and
 * with a `flange`, a recess the motor's pilot locates in and the flange's tapped holes. Without one, four corner clearance holes.
 */
class MillMotorPlate extends MachineComponent {
  /** Diametral clearance of the pilot recess over the pilot, and its depth over the pilot's height (mm). */
  static inline final PILOT_CLEARANCE = 0.1;
  static inline final PILOT_DEPTH_CLEARANCE = 0.5;
  public final flange:Null<MotorFlange>;
  public function new(drawing:String, public final width:Float, public final thickness:Float, final bore:Float,
      ?flange:MotorFlange) {
    super('MILL-MOTOR-PLATE-$width-$thickness-$bore',
      if (flange == null) "Mill motor mounting plate" else if (flange.holeDiameter == 5.5)
      "Mill motor mounting plate with M5 tapped holes" else "Mill motor mounting plate with M6 tapped holes", "steel",
      true);
    this.flange = flange;
    declareDrawingNumber(drawing);
    addFacet(materia.machine.component.ProcurementIntent(materia.machine.component.Procurement.Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> {
    final inputs = [
      drawingNumber,
      materialSpec(),
      materia.machine.component.ComponentNumberKey.encode(width),
      materia.machine.component.ComponentNumberKey.encode(thickness),
      materia.machine.component.ComponentNumberKey.encode(bore)
    ];
    if (flange != null) {
      inputs.push(materia.machine.component.ComponentNumberKey.encode(flange.holeDiameter));
      for (hole in flange.holes) {
        inputs.push(materia.machine.component.ComponentNumberKey.encode(hole.x) + ","
          + materia.machine.component.ComponentNumberKey.encode(hole.y));
      }
    }
    return materia.machine.component.BomRevision.fingerprint(inputs.join("|"), 1);
  }
  /** The tapped face the motor flange bolts to: its holes are the flange's, tapped through the plate. */
  override public function fasteningFaces():Array<BoltedFace> {
    if (flange == null) return [];
    final size = tapSize();
    return [BoltedFace.tapped("motor",
      BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: 1}, {x: 1, y: 0, z: 0}),
      flange.holes.copy(),
      size,
      thickness,
      thickness, {through: true})];
  }
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    final plate = b.label(b.block(width, width, thickness), "Stock · Plate");
    if (detail == Envelope) return plate;
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderAlong(Vector(0, 0, 0), Vector.Z(), bore / 2 + 1, -1,
      thickness + 1)];
    final labels = ["through bore"];
    if (flange == null) {
      for (x in [-1, 1]) {
        for (y in [-1, 1]) {
          tools.push(b.cylinderAlong(Vector(x * (width / 2 - 10), y * (width / 2 - 10), 0), Vector.Z(), 3.3, -1,
            thickness + 1));
          labels.push('corner hole ${x < 0 ? "left" : "right"} ${y < 0 ? "front" : "back"}');
        }
      }
      return b.label(b.cutAll(plate, tools, labels), "Bore and corner holes");
    }
    if (flange.pilotHeight + PILOT_DEPTH_CLEARANCE >= thickness) throw "Motor plate is too thin for its pilot recess";
    tools.push(b.cylinderAlong(Vector(0, 0, 0), Vector.Z(), (flange.pilotDiameter + PILOT_CLEARANCE) / 2, -1,
      flange.pilotHeight + PILOT_DEPTH_CLEARANCE));
    labels.push("pilot recess");
    final bored = b.label(b.cutAll(plate, tools, labels), "Bore and pilot recess");
    final size = tapSize();
    final bolt = materia.machine.standard.SocketHeadCapScrew.catalog().get(size);
    var n = 0;
    final tapped:Array<materia.cad.parametric.HoleSpec> = [for (point in flange.holes) {
      frame: BoltedFace.frameOf({x: point.x, y: point.y, z: 0},
        {x: 0, y: 0, z: 1}, {x: 1, y: 0, z: 0}),
      x: 0,
      y: 0,
      diameter: bolt.tapDrill,
      depth: thickness,
      through: true,
      kind: materia.machine.component.MountingHoles.tappedKind(size),
      name: 'motor.h${++n}'
    }];
    return b.label(b.holes(bored, tapped), "Motor flange tapped holes");
  }

  /** The thread the motor's flange bolts take, from its clearance holes. */
  function tapSize():String {
    final size = if (flange == null) null else if (flange.holeDiameter == 5.5) "M5" else if (flange.holeDiameter == 6.6)
      "M6" else null;
    if (size == null) throw "Axis motor flange has no reviewed tapped hole";
    return size;
  }
}

/** Nut flange adapter; each axis has a machined bearing face on its carriage. */
private class MillNutBracket extends MachineComponent {
  public function new(final nut:BallNut, final axis:String, final mountRise:Float) {
    super("MILL-NUT-BRACKET-" + axis.toUpperCase(), "Ball-nut flange adapter", "steel", true);
    declareDrawingNumber("MILL-NUT-BRACKET-" + axis.toUpperCase());
    addFacet(materia.machine.component.ProcurementIntent(materia.machine.component.Procurement.Make("CNC machining")));
    addFacet(materia.machine.component.EngineeringMetadata(ComponentValues()
      .setToken("ratingsBasis", "Stated").setToken("errorsBasis", "Assumed").setToken("source", "")));
  }
  override public function revisionFingerprint():Null<String> return materia.machine.component.BomRevision.fingerprint([
    drawingNumber,
    materialSpec(),
    axis,
    materia.machine.component.ComponentNumberKey.encode(mountRise),
    materia.machine.motion.LeadScrewNut.recipeType().key(nut.values())
  ].join("|"), 1);
  /**
   * The plate the nut flange's back face seats on: clearance holes for the flange bolts, which pass through it and are held by
   * a washer and nut on the far side.
   */
  override public function fasteningFaces():Array<BoltedFace> return [BoltedFace.through("nut",
    BoltedFace.frameOf({x: 0, y: 0, z: 0}, {x: 0, y: 0, z: 1}, {x: 1, y: 0, z: 0}),
    [for (p in nut.boltPattern()) {x: p.x, y: p.y}],
    5.5,
    8,
    nut.mountScrew)];
  override public function hasGeometry():Bool return true;
  override public function record(b:materia.cad.parametric.recording.DocumentBuilder,
      detail:ComponentDetail):Null<materia.cad.parametric.Feature> {
    function box(w:Float, d:Float, h:Float, x:Float, y:Float,
        z:Float):materia.cad.parametric.Feature return b.boxBetween(x - w / 2, x + w / 2, y - d / 2, y + d / 2, z,
      z + h);
    final radius = nut.flangeDiameter / 2 + (axis == "y" ? 11 : 1);
    final parts:Array<materia.cad.parametric.Feature> = [b.label(b.cylinderZ(radius, 0, 8), "Flange seat")];
    if (axis == "z") parts.push(b.label(box(10, 10, 8, -radius + 6, -radius + 4, 0), "Head seat"));
    if (axis == "x") {
      for (side in [-1, 1]) {
        parts.push(b.label(box(16, mountRise, 8, side * (radius + 4), mountRise / 2, 0),
          side < 0 ? "Table seat front" : "Table seat back"));
      }
    }
    final tools:Array<materia.cad.parametric.Feature> = [b.cylinderZ(nut.screwDiameter / 2 + 1, -1, 9)];
    final labels = ["Screw bore"];
    for (k => point in nut.boltPattern()) {
      tools.push(b.cylinderZ(2.75, -1, 9, point.x, point.y));
      labels.push('Nut bolt ${k + 1}');
    }
    if (axis == "y") {
      for (k => side in [-1, 1]) {
        tools.push(b.cylinderZ(3.3, -1, 9, side * (radius - 5), 0));
        labels.push('Mount bolt ${k + 1}');
      }
    }
    if (axis == "x") {
      for (k => side in [-1, 1]) {
        tools.push(b.cylinderAlong(Vector(side * (radius + 4), 0, 4), Vector.Y(), 3.3,
          -1, mountRise + 1));
        labels.push('Table bolt ${k + 1}');
      }
    }
    return b.label(b.cutAll(b.label(b.unionAll(parts), "Bracket"), tools, labels), "Drilled bracket");
  }
}
