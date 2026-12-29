package materia.machine.milling;

typedef MillCapacityOptions = {
  /** Spindle the head carries; defaults to the belt-driven BT30. */
  ?spindle:MillSpindlePackage;
  /** Head block height; defaults to what the spindle package needs. */
  ?headHeight:Float;
  /** Fixture stack on the table, mm (100). */
  ?fixtureHeight:Float;
  /** Minimum gauge line to table, mm (150). */
  ?noseMin:Float;
  /** Z rail and screw kept above the working stroke for a tool change, mm (0). */
  ?toolChangeHeight:Float;
  /** Z screw drive; defaults to the Z layout's own (`MillScrewDrive.m80eBk15()`). */
  ?zDrive:MillZDrive;
  /** Y drive in a trough down the base (`MillGuidedYDrive`); the frame gets its trough. None by default. */
  ?yDrive:MillSupportedScrewDrive;
  /** Table riser over the X blocks, mm (60); an X drive under the deck may need more. */
  ?riserHeight:Float;
  /** Base rail kept clear in front of the saddle at its front stop, for the Y way cover, mm (60). */
  ?yFrontReserve:Float;
  /** Column kept above the Z carriage at its top stop, for the upper Z way cover, mm (none beyond the rails). */
  ?zTopGap:Float;
  /** Z counterbalance cylinders (bore, rod); none by default. */
  ?counterbalance:{bore:Float, rod:Float};
  /** The speed and acceleration the X, Y and Z controllers are set to (mm/s, mm/s²); the motors' own limits by default. */
  ?axisMotion:materia.machine.assembly.AxisBuilder.AxisMotion;
}

/** Packaging study derived from working travel, not a scaled production design.
 * Guide dimensions come from the pinned local HG25 catalog. Loads, drive sizing,
 * spindle power and structural performance remain separate engineering decisions.
 */
class MillCapacityLayout {
  public final clearance:Float = 10;
  public final overtravel:Float = 5;
  public final tableWidth:Float;
  public final tableDepth:Float;
  public final tableThickness:Float = 50;
  public final saddleWidth:Float;
  public final saddleDepth:Float;
  public final saddleHeight:Float = 100;
  public final riserHeight:Float;
  public final xBlockSpan:Float = 65;
  public final yBlockSpan:Float = 110;
  public final zBlockSpan:Float = 110;
  public final xRailSpacing:Float;
  public final xRailLength:Float;
  public final spindleReach:Float;
  public final spindleY:Float;
  public final saddleBottom:Float;
  public final xRailPlane:Float;
  public final tableBottom:Float;
  public final tableTop:Float;
  public final noseMin:Float;
  public final noseMax:Float;
  public final fixtureHeight:Float;
  public final toolChangeHeight:Float;
  public final spindle:MillSpindlePackage;
  public final zDrive:Null<MillZDrive>;
  public final counterbalance:Null<{bore:Float, rod:Float}>;
  public final axisMotion:Null<materia.machine.assembly.AxisBuilder.AxisMotion>;
  public final yDrive:Null<MillSupportedScrewDrive>;
  public final payloadTargetKg:Float = 150;
  public final gaugeZ:Float;
  public final headBottom:Float;
  public final headHeight:Float;
  public final headRearY:Float;
  public final headDepth:Float;
  public final headWidth:Float = 300;
  public final carriageWidth:Float = 400;
  public final carriageHeight:Float = 340;
  public final carriageThickness:Float = 30;
  public final carriageCentreZ:Float;
  public final frame:MillFrameLayout;

  public function new(public final xTravel:Float = 400, public final yTravel:Float = 300,
      public final zTravel:Float = 380, ?options:MillCapacityOptions) {
    for (v in [xTravel,
      yTravel, zTravel]) {
      if (!Math.isFinite(v) || v <= 0) throw "Capacity travel must be finite and positive";
    }
    if (options == null) options = {};
    spindle = options.spindle ?? MillBeltSpindle();
    headHeight = options.headHeight ?? spindle.headHeight();
    fixtureHeight = options.fixtureHeight ?? 100;
    noseMin = options.noseMin ?? 150;
    toolChangeHeight = options.toolChangeHeight ?? 0;
    zDrive = options.zDrive;
    counterbalance = options.counterbalance;
    axisMotion = options.axisMotion;
    riserHeight = options.riserHeight ?? 60;
    yDrive = options.yDrive;
    for (v in [headHeight, fixtureHeight,
      noseMin]) {
      if (!Math.isFinite(v) || v <= 0) throw "Capacity head, fixture and nose must be finite and positive";
    }
    if (!Math.isFinite(toolChangeHeight)
      || toolChangeHeight < 0) {
      throw "Tool-change height must be finite and not negative";
    }
    final guide = materia.machine.motion.LinearRailSystem.catalog().get("HGH25CA");
    final baseHeight = 280.0;
    final railPlane = baseHeight;
    tableWidth = xTravel + 300;
    tableDepth = yTravel + 100;
    xRailSpacing = tableDepth - 140;
    xRailLength = up(xTravel + 2 * (xBlockSpan + guide.blockLength / 2 + guide.railEndMargin + overtravel));
    saddleWidth = xRailLength + 40;
    saddleDepth = Math.max(360, xRailSpacing + guide.blockWidth + 40);
    spindleReach = up(yTravel / 2 + tableDepth / 2 + guide.railHeight + clearance + overtravel + 10);
    spindleY = -spindleReach;
    saddleBottom = railPlane + guide.blockHeight;
    xRailPlane = saddleBottom + saddleHeight;
    tableBottom = xRailPlane + guide.blockHeight + riserHeight;
    tableTop = tableBottom + tableThickness;
    noseMax = noseMin + zTravel;
    gaugeZ = tableTop + noseMin;
    headBottom = gaugeZ + spindle.seat();
    headRearY = -guide.blockHeight - carriageThickness;
    headDepth = headRearY - spindleY + 80;
    carriageCentreZ = headBottom + headHeight / 2;
    final zReach = zBlockSpan + guide.blockLength / 2 + guide.railEndMargin + overtravel;
    final zStart = Math.floor((carriageCentreZ - zReach) / 10) * 10;
    final zEnd = up(carriageCentreZ + zTravel + toolChangeHeight + zReach);
    final yReach = yBlockSpan + guide.blockLength / 2 + guide.railEndMargin + overtravel;
    // Keep base rail clear beyond the saddle's front stop: the Y way cover folds there (60 mm unless the machine says).
    final yStart = Math.floor(Math.min(spindleY - yTravel / 2 - yReach,
      spindleY - yTravel / 2 - saddleDepth / 2 - (options.yFrontReserve ?? 60)) / 10) * 10;
    final yEnd = up(spindleY + yTravel / 2 + yReach);
    final wall = 60.0;
    final frontExtension = 40.0;
    final drive = yDrive;
    final trough = drive == null ? null : MillGuidedYDrive.place(drive,
      carriage(),
      {
        railPlane: railPlane,
        baseTop: baseHeight,
        centreY: spindleY,
        halfTravel: yTravel / 2,
        overtravel: overtravel,
        frontY: yStart - wall - frontExtension
      }).trough;
    frame = MillFrameLayout({
      yRailSpacing: 360,
      yRailStart: yStart,
      yRailLength: yEnd - yStart,
      columnFront: 0,
      columnHeight: up(Math.max(zEnd - railPlane + 20,
        carriageCentreZ + zTravel + toolChangeHeight + carriageHeight / 2 + (options.zTopGap ?? 0) - railPlane)),
      zRailSpacing: 300,
      zRailStart: zStart - railPlane,
      zRailLength: zEnd - zStart
    },
      {
        baseWidth: Math.max(800, saddleWidth + 100),
        baseHeight: baseHeight,
        columnWidth: 460,
        columnDepth: 400,
        columnFootWidth: 680,
        wall: wall,
        roof: 80,
        frontExtension: frontExtension,
        footPockets: true,
        yDriveTrough: trough,
        yTravel: MillYTravel(yTravel, 50, saddleDepth, overtravel)
      });
    if (tableDepth / 2 - yTravel / 2 < 50 || xRailSpacing < guide.blockWidth + clearance
      || saddleDepth < 2 * yBlockSpan + guide.blockLength + clearance || carriageHeight < 2
      * zBlockSpan + guide.blockLength + clearance || carriageWidth < frame.zRailSpacing + guide.blockWidth + clearance
      || spindleY + yTravel / 2 + tableDepth / 2 + guide.railHeight + clearance > 0 || noseMin
      <= fixtureHeight + clearance) {
      throw "Capacity study cannot retain guide support, fixture or column clearance";
    }
  }

  public function guidedXY():MillGuidedXYStage.MillGuidedXYLayout return {
    centreY: spindleY,
    yRailSpacing: frame.yRailSpacing,
    yRailStart: frame.yRailStart,
    yRailPlane: frame.railPlane,
    yRail: rail(frame.yRailLength),
    xRail: rail(xRailLength),
    block: carriage(),
    xHalfTravel: xTravel / 2,
    yHalfTravel: yTravel / 2,
    xOvertravel: overtravel,
    yOvertravel: overtravel,
    xBlockSpan: xBlockSpan,
    yBlockSpan: yBlockSpan,
    xRailSpacing: xRailSpacing,
    saddleWidth: saddleWidth,
    saddleDepth: saddleDepth,
    saddleHeight: saddleHeight,
    tableWidth: tableWidth,
    tableDepth: tableDepth,
    tableThickness: tableThickness,
    riserHeight: riserHeight,
    driveInterfaces: false,
    axisMotion: axisMotion
  };

  /** Z zero is the top stop: the tool-change position when one is reserved, else the top of the working stroke. */
  public function zLayout():MillZAxisLayout return MillZAxisLayout(frame,
    headBottom + zTravel + toolChangeHeight,
    headHeight,
    spindleY,
    -(zTravel + toolChangeHeight),
    {
      profile: "HGH25CA",
      guideBlock: carriage(),
      spindle: spindle,
      drive: zDrive,
      counterbalance: counterbalance,
      axisMotion: axisMotion,
      blockSpan: zBlockSpan,
      carriageWidth: carriageWidth,
      carriageHeight: carriageHeight,
      carriageThickness: carriageThickness,
      rail: rail(frame.zRailLength),
      headBoltLength: 25,
      overtravelLimit: overtravel,
      head: materia.machine.component.ComponentValues().setNumber("width",
        headWidth).setNumber("noseWidth", 180).setNumber("reach",
        headDepth).setNumber("plate",
        20).setNumber("wall",
        16).setNumber("rearPlate",
        20).setNumber("boltZ",
        Math.min(80, headHeight / 2 - 20))
    });

  static function rail(length:Float):materia.machine.motion.LinearRail return materia.machine.motion.LinearRail
    .metric("HGH25CA",
    length,
    materia.machine.motion.LinearRail.MEASURED);
  /** The HGH25CA carriage every axis of a capacity mill rides on. */
  public static function carriage():materia.machine.motion.LinearRailBlock return materia.machine.motion.LinearRailBlock
    .metric("HGH25CA",
    materia.machine.motion.LinearRailBlock.SUPPLIER);

  static function up(v:Float):Float return Math.ceil(v / 10) * 10;
}
