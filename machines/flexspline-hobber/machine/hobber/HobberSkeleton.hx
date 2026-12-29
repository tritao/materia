package hobber;

import materia.machine.enclosure.cover.WayCoverMount.MountStock;
import materia.machine.enclosure.cover.WayCoverCatalog;
import materia.machine.enclosure.cover.WayCoverMount;
import materia.machine.enclosure.cover.WayCoverPlan;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.modeling.Vector;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns as C;
import materia.casting.InsertSpec;
import materia.machine.assembly.AxisBuilder;
import materia.machine.assembly.PosedParts;
import materia.machine.component.BoltedFace;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRecipeSupport;
import materia.machine.component.ComponentValue;
import materia.machine.component.ComponentValues;
import materia.machine.component.PartRecordings;
import materia.machine.motion.BallNut;
import materia.machine.motion.BallScrew;
import materia.machine.motion.ErobActuatorData as E;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailSystem;
import materia.machine.motion.NutBlock;
import materia.machine.motion.ScrewLinearModuleSpec;
import materia.machine.motion.ScrewSupportUnit;
import materia.machine.motion.ServoMotor;
import materia.machine.motion.SupportedScrewDrive;
import materia.machine.structural.CastInsert;
import materia.machine.structural.CastingFeaturePatterns as Patterns;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;
import std.thread.Once;

private typedef BoxInsertSpec = {
  final id:String;
  final role:InsertRole;
  final label:String;
  final width:Float;
  final depth:Float;
  final height:Float;
  final pose:AssemblyFrame;
  final openings:Array<String>;
  final holes:String;
  @:optional final scope:String;
}

typedef InsertLocation = {
  var id:String;
  var purpose:InsertRole;
  var part:CastInsert;
  var pose:AssemblyFrame;
  var openings:Array<CastingOpening>;
  @:optional var clampHeight:Float;
}

typedef ColumnSolePad = {
  var id:String;
  var side:Int;
  var front:Bool;
  var x0:Float;
  var x1:Float;
  var y0:Float;
  var y1:Float;
  var boltXs:Array<Float>;
  var boltY:Float;
}

typedef ZOffsetResult = {
  /** Signed screw position across the machine (work y). */
  var y:Float;
  /** The least |y| that keeps every running gap and hole margin (before rounding up to `zOffsetStep`). */
  var minimum:Float;
  /** The largest |y| the drive seat's casting cover allows. */
  var maximum:Float;
  /** The obstacle that set `minimum`. */
  var governing:String;
  /** Gap at `y` to each obstacle (name, mm). */
  var gaps:Array<{name:String, gap:Float}>;
  /** Half the drive seat insert needs around the screw line: the seat holes' reach plus the casting cover. */
  var insertHalfWidth:Float;
}

typedef HobberPlacedRail = {
  var memberId:String;
  var insertId:String;
  var rail:LinearRail;
  var pose:AssemblyFrame;
  var contact:AssemblyFrame;
}

typedef HobberXDimensions = {
  railStart:Float,
  railLength:Float,
  screwStart:Float,
  screwLength:Float,
  /** Nut-part origin station from the screw start; X nut points motorward. */
  nutStation:Float,
  motorFace:Float,
  motorRear:Float,
  floatingCentre:Float,
  deckStart:Float,
  bedRear:Float,
  bedLength:Float,
  bedCentre:Float,
  footRear:Float,
  footSpan:Float
};

typedef HobberHeightStack = {
  floorZ:Float, bedBottomZ:Float, bedTopZ:Float, xRailPlaneZ:Float, xGuideOriginZ:Float,
  xCarriageBottomZ:Float, xCarriageTopZ:Float, columnSoleTopZ:Float,
  zRailStartZ:Float, zRailEndZ:Float, zRailSeatY:Float, zGuideOriginY:Float, zBlockFaceY:Float,
  hobCentreZ:Float, tableFaceZ:Float, tableSeatZ:Float,
  foundationBed:AssemblyFrame, foundationColumn:AssemblyFrame,
  swivel:AssemblyFrame, yModule:AssemblyFrame, spindle:AssemblyFrame
};

/**
 * The hobber's skeleton: the layout inputs every unit and part is placed from, the values derived from them (the height
 * stack, rail and pad positions) and the frames parts mount at. `FlexsplineHobber` takes one and hands it to each unit;
 * a part made from its recipe alone uses the reference machine's (`reference()`). Parts still reading `reference()`
 * themselves take the skeleton explicitly when they are recorded in their own frames.
 */
class HobberSkeleton {

  @:processWide("the reference machine's skeleton, whose derived rails are parts that are only read once made")
  static final referenceCache = Once<HobberSkeleton>();
  final heightsCache = Once<HobberHeightStack>();
  /** The reference machine's skeleton. */
  public static function reference():HobberSkeleton return referenceCache.get(() -> HobberSkeleton(ComponentValues()));

  /**
   * The layout inputs a project may override (the X carriage's recipe carries them, see `HobberXCarriage.carriageType`),
   * each with the range the machine is checked over. Every other input is fixed by this class.
   */
  public static function layoutInputs():Array<ComponentParameter> return [
    ComponentParameter("xCarriageThickness", ComponentParameterType.Length, ComponentValue.Number(20.0), "mm",
      15, 30),
    ComponentParameter("bedRailCentre", ComponentParameterType.Length, ComponentValue.Number(220.0), "mm", 190,
      250),
    ComponentParameter("columnRailCentre", ComponentParameterType.Length, ComponentValue.Number(145.0), "mm",
      130, 165),
    ComponentParameter("xRetract", ComponentParameterType.Length, ComponentValue.Number(110.0), "mm", 80, 150),
    ComponentParameter("overtravel", ComponentParameterType.Length, ComponentValue.Number(5.0), "mm", 2, 10)
  ];

  /** The skeleton with `values` for its layout inputs (omitted ones at their defaults): the reference one when none differ. */
  public static function withInputs(values:ComponentValues):HobberSkeleton {
    final resolved = ComponentRecipeSupport.resolve(layoutInputs(), values, false);
    return keyOf(resolved) == "reference" ? reference() : HobberSkeleton(resolved);
  }

  static function keyOf(values:ComponentValues):String {
    final changed:Array<String> = [];
    for (input in layoutInputs()) {
      final value = values.number(input.name);
      if (value != defaultOf(input)) changed.push(input.name + "=" + value);
    }
    return changed.length == 0 ? "reference" : "layout:" + changed.join(",");
  }

  static function defaultOf(input:ComponentParameter):Float return switch input.defaultValue {
    case ComponentValue.Number(value): value;
    case _: throw 'Layout input ${input.name} is not a number';
  };

  /** This skeleton's layout inputs, every one given. */
  public function inputs():ComponentValues return ComponentValues().setNumber("xCarriageThickness",
    xCarriageThickness)
    .setNumber("bedRailCentre", bedRailCentre).setNumber("columnRailCentre", columnRailCentre).setNumber("xRetract",
    xRetract)
    .setNumber("overtravel", overtravel);

  final inputKey:String;
  /** Names this skeleton's inputs for caches of what is built from it: "reference" for the reference machine. */
  public function key():String return inputKey;

  function new(overrides:ComponentValues) {
    final layout = ComponentRecipeSupport.resolve(layoutInputs(), overrides, false);
    inputKey = keyOf(layout);
    xCarriageThickness = layout.number("xCarriageThickness");
    workDatumZ = 637.0;
    nativeTableFace = 228.0;
    xNutBlockHeight = 80.0;
    nativeXScaleHoleY = 180.0;
    nativeZScaleHoleX = 200.0;
    xScaleHeadStation = 262.0;
    zScaleHeadOffset = 50.0;
    nativeTableSeat = nativeTableFace - 210.0;
    bedRailCentre = layout.number("bedRailCentre");
    columnRailCentre = layout.number("columnRailCentre");
    xMin = 25.0;
    xRetract = layout.number("xRetract");
    topRetract = 145.0;
    overtravel = layout.number("overtravel");
    endAllowance = 10.0;
    xBlockFront = 102.0;
    xBlockRear = 300.0;
    nutBlockFront = 232.5;
    columnRear = 386.0;
    xDeckFront = 60.0;
    bedFront = -300.0;
    footFront = -180.0;
    frontLift = 35.0;
    frontApproach = 250.0;
    zTravelMin = -10.0;
    zTravelMax = 190.0;
    zBlockSpacing = 110.0;
    nativeHobCentreZ = 363.0;
    zRailLength = 480.0;
    zScrewNativeX = 176.0;
    zNutOffsetZ = 55.0;
    zShaftTop = 730.0;
    zShaftLength = 420.0;
    zNutStation = zShaftTop - (nativeHobCentreZ + zNutOffsetZ);
    zFixedBearingZ = zShaftTop - materia.machine.motion.HzMotionDrawingScrew.BK12_SUPPORT_CENTRE;
    zFloatingBearingZ = zShaftTop - zShaftLength + materia.machine.motion.HzMotionDrawingScrew.BF12_SUPPORT_CENTRE;
    zCouplingLength = 40.0;
    zSeatFaceNativeX = 241.0;
    zSeatColumnNativeY = 25.0;
    zSpineFrontColumnY = 45.0;
    zScaleNativeY = 70.0;
    swivelNativeX = 124.0;
    swivelRange = Math.PI / 12;
    swivelRotation = [0.0, 0, -1, 1, 0, 0, 0, -1, 0];
    spindleRotation = [-1.0, 0, 0, 0, 0, -1, 0, -1, 0];
    spindleNativeY = 240.0;
    zRunningGap = 2.0;
    zScrewSide = 1.0;
    zOffsetStep = 1.0;
    zHoleMargin = 1.0;
    zMaxInsertWidth = 100.0;
    zPointMargin = 1e-3;
  }

  /** ALIGNMENT A1–A9: one derived stack in the machine frame. Part-native
   * dimensions are read from the made parts and bought guide catalogue. */
  public function heights():HobberHeightStack return heightsCache.get(() -> {
    final guide = LinearRailSystem.catalog().get("HGH25CA");
    if (guide == null) throw "Missing X guide";
    final rail = workDatumZ + bedRailSeatTop();
    final bottom = rail + guide.blockHeight;
    final top = bottom + xCarriageThickness;
    final zGuide = LinearRailSystem.catalog().get("HGH15CA");
    if (zGuide == null) throw "Missing Z guide";
    final zSeat = zSeatFaceNativeX + zSpineFrontColumnY - MineralCastColumn.RAIL_NATIVE_Y
      - MineralCastColumn.RAIL_INSERT_THICKNESS;
    final zRailStart = top + MineralCastColumn.COLUMN_SOLE_THICKNESS / 2 + MineralCastColumn.RAIL_CENTRE_Z
      - zRailLength / 2;
    return {
      floorZ: floorZ, bedBottomZ: workDatumZ + nativeTableSeat - MineralCastBed.TABLE_SEAT_HEIGHT,
      bedTopZ: workDatumZ + nativeTableSeat - MineralCastBed.TABLE_SEAT_HEIGHT + MineralCastBed.PLINTH_HEIGHT,
      xRailPlaneZ: rail, xGuideOriginZ: rail + guide.railHeight,
      xCarriageBottomZ: bottom, xCarriageTopZ: top,
      columnSoleTopZ: top + MineralCastColumn.COLUMN_SOLE_THICKNESS,
      zRailStartZ: zRailStart, zRailEndZ: zRailStart + zRailLength,
      zRailSeatY: zSeat, zGuideOriginY: zSeat - zGuide.railHeight, zBlockFaceY: zSeat - zGuide.blockHeight,
      hobCentreZ: workDatumZ + nativeHobCentreZ,
      tableFaceZ: workDatumZ + nativeTableFace,
      tableSeatZ: workDatumZ + nativeTableSeat,
      foundationBed: inMachine(foundationDatum("bed")),
      foundationColumn: inMachine(F.fromRotationMatrix(zSeatFaceNativeX + zSpineFrontColumnY, 0,
        top - workDatumZ + MineralCastColumn.COLUMN_SOLE_THICKNESS / 2,
        [0.0, -1, 0, 1, 0, 0, 0, 0, 1])),
      swivel: inMachine(swivelDatum()),
      yModule: inMachine(modulePose()),
      spindle: inMachine(spindleDatum())
    };
  });

  /**
   * Height above the floor of the work frame's origin: the datum the steel parts and castings are authored from (and the
   * `native*` inputs measured from).
   */
  public final workDatumZ:Float;

  /**
   * A machine frame at machine (`x`, `y`, `z`) with the work frame's axes, turned by `rotation` (a row-major matrix in the
   * work frame) if given. The work frame runs its radial travel along the machine's +Y and the spindle along +X; the floor is
   * machine z = 0.
   */
  public function alignedAt(x:Float, y:Float, z:Float, ?rotation:Array<Float>):AssemblyFrame {
    final basis = F.fromRotationMatrix(0, 0, 0, [0.0, -1, 0, 1, 0, 0, 0, 0, 1]);
    final pose = rotation == null ? basis : F.compose(basis, F.fromRotationMatrix(0, 0, 0, rotation));
    return AssemblyFrame(x, y, z, pose.qx, pose.qy, pose.qz, pose.qw);
  }

  /** The work frame in the machine frame: what the skeleton's work-frame poses are composed with to place parts. */
  public function workFrame():AssemblyFrame return alignedAt(0, 0, workDatumZ);

  /** A pose given in the work frame (a part's datum, a fixture), in the machine frame: `workFrame` composed with it. */
  public function inMachine(pose:AssemblyFrame):AssemblyFrame {
    final at = F.compose(alignedAt(0, 0, 0), pose);
    return AssemblyFrame(-pose.y, pose.x, workDatumZ + pose.z, at.qx, at.qy, at.qz, at.qw);
  }

  /** Thickness of the X carriage's ground plate: the column's sole pads stand on it. */
  public final xCarriageThickness:Float;
  public final nativeTableFace:Float;
  public final xNutBlockHeight:Float;
  public final nativeXScaleHoleY:Float;
  public final nativeZScaleHoleX:Float;
  public final xScaleHeadStation:Float;
  public final zScaleHeadOffset:Float;
  final xAxisCache = Once<materia.machine.motion.SupportedScrewDrive.ScrewDriveAxis>();

  public function xDriveAxis():materia.machine.motion.SupportedScrewDrive.ScrewDriveAxis return xAxisCache.get(() -> {
    final source = xNominal();
    return {
      start: [source.screwStart, 0.0, heights().xCarriageBottomZ - workDatumZ - xNutBlockHeight],
      direction: [-1.0, 0, 0],
      normal: [0.0, 0, 1]
    };
  });

  public final nativeTableSeat:Float;

  public final bedRailCentre:Float;

  public function bedRailSeatTop():Float return nativeTableSeat - MineralCastBed.TABLE_SEAT_HEIGHT
    + MineralCastBed.RAIL_SEAT_HEIGHT + MineralCastBed.BED_RAIL_INSERT_THICKNESS;

  public function columnSoleTop():Float return HobberXCarriage.xCarriageTop(this)
    + MineralCastColumn.COLUMN_SOLE_THICKNESS;

  public final columnRailCentre:Float;

  /** Keep four ground rectangles on resin-backed corner lands; the front pair
   * clear the same source recess that clears the actuator. Dimensions are
   * derived from the casting, rail centres, M8 edge/pitch, the resin cover to
   * the recess and the running gap. */
  public function columnSolePads():Array<ColumnSolePad> {
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get("M8");
    if (screw == null) throw "Column sole screw unavailable";
    final outer = (foundationDimensions("column")[0] - MineralCastColumn.COLUMN_SOLE_THICKNESS) / 2;
    final depth = foundationDimensions("column")[1] - MineralCastColumn.COLUMN_SOLE_THICKNESS;
    final pitch = materia.machine.assembly.JointFasteners.SPACING_DIAMETERS * screw.diameter;
    final edge = materia.machine.assembly.JointFasteners.EDGE_DIAMETERS * screw.diameter + 0.5;
    // Leave two screw diameters beyond the service-hole edge allowance
    // for the separately demand-sized cast-anchor pattern (layout allowance,
    // not a supplier limit). Exact source selection verifies its capacity.
    final anchorLand = 2 * screw.diameter;
    final length = Math.ceil((2 * (edge + anchorLand) + pitch) / 10) * 10;
    final centreX = zSeatFaceNativeX + zSpineFrontColumnY;
    final out:Array<ColumnSolePad> = [];
    for (front in [true, false]) {
      for (side in [-1, 1]) {
        final inner = front ? Math.ceil((columnRecessOuter(side) + MineralCastBed.SOURCE_STEEL_COVER_MM) / 5) * 5
          : 2 * columnRailCentre - outer;
        final cx = centreX + (front ? -1 : 1) * (depth - length) / 2;
        final y0 = side < 0 ? -outer : inner;
        final y1 = side < 0 ? -inner : outer;
        // Rear right row lies between the scale rib and the outboard
        // source anchor. Keep its underside driver corridor outside the rib.
        final rearRight = Math.fceil((outer - 2 * edge + HobberScales.RUNNING_CLEARANCE) * 2) / 2;
        final boltY = if (side < 0) -150.0 else if (front) 175.0 else rearRight;
        if (inner >= outer || boltY < y0 + screw.diameter || boltY > y1 - screw.diameter)
          throw "Column corner land cannot carry its derived bolt pattern";
        out.push({
          id: "sole" + (front ? "Front" : "Rear") + (side < 0 ? "Left" : "Right"),
          side: side,
          front: front,
          x0: cx - length / 2,
          x1: cx + length / 2,
          y0: y0,
          y1: y1,
          boltXs: [cx - pitch / 2, cx + pitch / 2],
          boltY: boltY
        });
      }
    }
    return out;
  }

  function columnRecessOuter(side:Int):Float {
    final driveSide = zAxisY() < 0 ? -1 : 1;
    final drive = HobberDrives.z(this);
    final barWidth = Math.max(HobberDrives.barWidth(drive, "fixed"), HobberDrives.barWidth(drive, "floating"));
    final driveOuter = Math.abs(zAxisY()) + barWidth / 2 + MineralCastColumn.DRIVE_RECESS_CLEARANCE;
    return side == driveSide ? Math.max(driveOuter,
      MineralCastColumn.COLUMN_HEAD_WIDTH / 2) : MineralCastColumn.COLUMN_HEAD_WIDTH / 2;
  }

  function faces(names:Array<String>):Array<CastingOpening> return [for (name in names) C.face(name)];

  function boxInsert(spec:BoxInsertSpec):InsertLocation {
    final scope = spec.scope ?? "bed";
    var stock = CastInsert.boxValues(spec.width, spec.depth, spec.height);
    if (scope == "column" && spec.role == ColumnMount) {
      stock = CastInsert.manufacturedValues(materia.casting.InsertMaterial.C45Ground).setToken("body",
        stock.token("body"));
    }
    return {
      id: spec.id,
      purpose: spec.role,
      part: CastInsert(CastInsert.precastHoles(stock.setToken("role", spec.role).setToken("label",
        spec.label).setToken("partId", "HOBBER-" + scope + "-" + spec.id).setToken("finish",
        scope == "column" && spec.role == ColumnMount ? AsSupplied : GroundAfterCasting),
        spec.holes)),
      pose: spec.pose,
      openings: faces(spec.openings)
    };
  }

  /** Source-declared M6 fixture drilling, using the same C45/8.8 hole policy
   * as service threads. Offset only when a source service bore owns the centre.
   * Tooling consumes these records; it does not create the steel thread. */
  public function fixtureHoles(thickness:Float, ?existing:String, offsetX:Float = 0):String {
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads
      .coarse(MineralCastBed.FIXTURE_THREAD_MM).mating());
    final holes = existing == null ? [] : InsertHoles.records(existing);
    final f = InsertHoles.records(InsertHoles.tappedBlind(choice, thickness))[0];
    holes.push({
      id: "fixture",
      frame: AssemblyFrame(offsetX, f.frame.y, f.frame.z, f.frame.qx, f.frame.qy, f.frame.qz, f.frame.qw),
      diameter: f.diameter,
      depth: f.depth,
      extent: f.extent,
      thread: f.thread,
      tapDrill: f.tapDrill,
      threadDepth: f.threadDepth,
      clearanceDiameter: f.clearanceDiameter,
      counterbore: f.counterbore,
      relief: f.relief,
      limits: f.limits
    });
    return InsertHoles.fromNeutral(holes);
  }

  public function enclosureSeats():Array<InsertLocation> {
    final out:Array<InsertLocation> = [];
    for (x in [-1, 1]) {
      for (y in [-1, 1]) {
        out.push(boxInsert({
          id: 'enclosureSeat${x+1}${y+1}',
          role: EnclosureMount,
          label: "enclosure frame dry-side mounting pad",
          width: 80,
          depth: 80,
          height: 20,
          pose: F.fromRotationMatrix(x * (xNominal().bedLength / 2 - 100),
            y * 380,
            720,
            [1.0, 0, 0, 0, 0, y, 0, -y, 0]),
          openings: [y < 0 ? "body.y-min" : "body.y-max"],
          holes: fixtureHoles(20)
        }));
      }
    }
    return out;
  }

  public function trayLedges(depth:Float = materia.machine.enclosure.TraySeat.DEPTH):Array<CastingFeature> {
    final d = foundationDimensions("bed");
    final w = d[0];
    final l = d[1];
    final a = materia.machine.enclosure.TraySeat.WIDTH;
    return [
      Patterns.box("tray-front-ledge",
        InterfaceRecess,
        faces(["body.x-min", "body.y-min", "body.y-max", "body.z-max"]),
        {width: a, depth: l, height: depth, x: -w / 2 + a / 2, y: 0, z: d[2] - depth},
        {owner: "tray"}),
      // The X drive channel opens through the rear end: the two rear ledges stop at its walls
      // rather than claiming the channel's cavity a second time.
      Patterns.box("tray-rear-ledge-left",
        InterfaceRecess,
        faces(["body.x-max", "body.y-min", "body.z-max"]),
        {
          width: a,
          depth: (l - MineralCastBed.DRIVE_CHANNEL_WIDTH) / 2,
          height: depth,
          x: w / 2 - a / 2,
          y: -(l + MineralCastBed.DRIVE_CHANNEL_WIDTH) / 4,
          z: d[2] - depth
        },
        {owner: "tray"}),
      Patterns.box("tray-rear-ledge-right",
        InterfaceRecess,
        faces(["body.x-max", "body.y-max", "body.z-max"]),
        {
          width: a,
          depth: (l - MineralCastBed.DRIVE_CHANNEL_WIDTH) / 2,
          height: depth,
          x: w / 2 - a / 2,
          y: (l + MineralCastBed.DRIVE_CHANNEL_WIDTH) / 4,
          z: d[2] - depth
        },
        {owner: "tray"}),
      Patterns.box("tray-left-ledge",
        InterfaceRecess,
        faces(["body.y-min", "body.z-max"]),
        {width: w - 2 * a, depth: a, height: depth, x: 0, y: -l / 2 + a / 2, z: d[2] - depth},
        {owner: "tray"}),
      Patterns.box("tray-right-ledge",
        InterfaceRecess,
        faces(["body.y-max", "body.z-max"]),
        {width: w - 2 * a, depth: a, height: depth, x: 0, y: l / 2 - a / 2, z: d[2] - depth},
        {owner: "tray"})
    ];
  }

  public function traySocket():CastInsert return materia.machine.structural.FixingSockets.pfeiferStudy({
    outsideDiameter: MineralCastBed.TRAY_SOCKET_OUTSIDE_DIAMETER,
    reliefDiameter: MineralCastBed.TRAY_SOCKET_RELIEF_DIAMETER,
    tailWidth: MineralCastBed.TRAY_SOCKET_TAIL_WIDTH,
    tailThickness: MineralCastBed.TRAY_SOCKET_TAIL_THICKNESS,
    tailWave: MineralCastBed.TRAY_SOCKET_TAIL_WAVE,
    tailBlend: MineralCastBed.TRAY_SOCKET_TAIL_BLEND
  },
    MineralCastBed.TRAY_SOCKET_POSITION_TOLERANCE);

  public function trayClampSeats():Array<InsertLocation> {
    final out:Array<InsertLocation> = [];
    final d = foundationDimensions("bed");
    function add(x:Float, y:Float, height:Float = 11):Void out.push({
      id: "trayClampSeat" + out.length,
      purpose: InsertRole.TrayClampMount,
      part: traySocket(),
      openings: faces(["body.z-max"]),
      pose: F.translation(x, y, d[2] - materia.machine.structural.FixingSockets.LENGTH),
      clampHeight: height
    });
    for (side in [-1, 1]) {
      for (x in [-1, 0, 1]) {
        add(x * (d[0] / 2 - 100),
          side * (d[1] / 2 - MineralCastBed.TRAY_SOCKET_EDGE_INSET));
      }
    }
    for (side in [-1, 1]) {
      for (sign in [-1, 1]) {
        add(side * (d[0] / 2 - MineralCastBed.TRAY_SOCKET_END_INSET),
          sign * (HobberChipCover.OUTER_HALF_WIDTH + materia.machine.enclosure.TrayClamp.WIDTH / 2 + 70));
      }
    }
    return out;
  }

  public function feet():Array<{x:Float, y:Float}> return [for (i in 0...3) {
    x: (if (i < 2) -1 else 1) * (xNominal().bedLength / 2 - 120), y: if (i == 0) -330.0 else if (i == 1) 330.0 else 0.0
  }];

  /** Assembly construction frame shared with bought-part mounting sources. */
  public function foundationDatum(kind:String):AssemblyFrame return switch kind {
    case "bed":
      F.translation(xNominal().bedCentre, 0, nativeTableSeat - MineralCastBed.TABLE_SEAT_HEIGHT);
    case "column":
      F.fromRotationMatrix(zSeatFaceNativeX + zSpineFrontColumnY,
        0,
        columnSoleTop() - MineralCastColumn.COLUMN_SOLE_THICKNESS / 2,
        [0.0, -1, 0, 1, 0, 0, 0, 0, 1]);
    default:
      throw "Unknown hobber foundation frame: " + kind;
  };

  public function foundationDimensions(kind:String):Array<Float> return switch kind {
    case "bed":
      [xNominal().bedLength, 800, MineralCastBed.PLINTH_HEIGHT];
    case "column":
      [400.0, 200, 500];
    default:
      throw "Unknown hobber foundation kind";
  };

  public function foundationBodyValues(kind:String):ComponentValues {
    final d = foundationDimensions(kind);
    var cores:Array<CastingFeature> = kind == "bed" ? HobberCastingPockets.plinth(this, d[0], d[1], d[2]) : [];
    if (kind == "bed") {
      final layout = xNominal();
      final centre = layout.bedCentre;
      final footCentres = feet();
      for (i in 0...footCentres.length) {
        final p = footCentres[i];
        final alongX = i == 2;
        final opening = if (alongX) "body.x-max" else if (p.y < 0) "body.y-min" else "body.y-max";
        final edge = if (alongX) d[0] / 2 else if (p.y < 0) -d[1] / 2 else d[1] / 2;
        cores = cores.concat(Patterns.foot({access: 'foot$i-access', stem: 'foot$i-stem'}, {
          x: p.x,
          y: p.y,
          edge: edge,
          alongX: alongX,
          accessWidth: MineralCastBed.FOOT_ACCESS_WIDTH,
          accessDepth: MineralCastBed.FOOT_ACCESS_WIDTH,
          floor: MineralCastBed.FOOT_FLOOR,
          roof: MineralCastBed.FOOT_ROOF,
          stemSize: MineralCastBed.FOOT_STEM_CLEARANCE
        }, {
          access: faces([opening]),
          stem: faces(["body.z-min"])
        }));
      }
      cores.push(Patterns.box("work-well",
        ServiceOpening,
        faces(["body.z-max"]), {
          width: MineralCastBed.WORK_WELL_WIDTH,
          depth: MineralCastBed.WORK_WELL_DEPTH,
          height: MineralCastBed.WORK_WELL_TOP - MineralCastBed.TABLE_WELL_FLOOR_HEIGHT,
          x: MineralCastBed.WORK_WELL_CENTRE_X - centre,
          y: 0,
          z: MineralCastBed.TABLE_WELL_FLOOR_HEIGHT
        }));
      // This drain starts at the front chamber: the part of the former
      // rectangular cut already inside that chamber is not another feature.
      final drainFront = -MineralCastBed.TABLE_INSERT_WIDTH / 2 - MineralCastBed.SOURCE_STEEL_COVER_MM - centre;
      final drainRear = 90.0 - centre;
      cores.push(Patterns.box("chip-drain",
        ServiceOpening,
        [C.feature("work-well"), C.feature("pocket-frontSocketEnd-leftRailInside-floor")], {
          width: drainRear - drainFront,
          depth: MineralCastBed.CHIP_DRAIN_WIDTH,
          height: MineralCastBed.CHIP_DRAIN_DEPTH,
          x: (drainRear + drainFront) / 2,
          y: 0,
          z: MineralCastBed.TABLE_WELL_FLOOR_HEIGHT - MineralCastBed.CHIP_DRAIN_DEPTH
        }));
      final channelFront = layout.deckStart - MineralCastBed.DRIVE_CHANNEL_FRONT_CLEARANCE;
      cores.push(Patterns.box("X-drive-channel",
        ServiceOpening,
        faces(["body.x-max", "body.z-max"]), {
          width: layout.bedRear - channelFront,
          depth: MineralCastBed.DRIVE_CHANNEL_WIDTH,
          height: 90,
          x: (layout.bedRear + channelFront) / 2 - centre,
          y: 0,
          z: MineralCastBed.DRIVE_CHANNEL_FLOOR
        }));
      // The coolant reservoir and downcomer occupy the front chamber;
      // only the wall opening removes additional casting material.
      final accessFront = -305.0 - centre;
      final accessRear = -d[0] / 2 + 25;
      cores.push(Patterns.box("coolant-front-access",
        ServiceOpening,
        faces(["body.x-min"]).concat([C.feature("pocket-frontWall-leftWebOutside-floor")]), {
          width: accessRear - accessFront,
          depth: 240,
          height: 320,
          x: (accessFront + accessRear) / 2,
          y: 0,
          z: 140
        }));
      cores.push(Patterns.box("rotary-union-access",
        Clearance,
        faces(["body.z-min"]).concat([C.feature("chip-drain")]), {
          width: 40,
          depth: 40,
          height: MineralCastBed.TABLE_WELL_FLOOR_HEIGHT - MineralCastBed.CHIP_DRAIN_DEPTH,
          x: -centre,
          y: 0,
          z: 0
        }));
      cores = cores.concat(trayLedges());
      // Preserve the reviewed cable centreline. The filled outer band now
      // needs a real longitudinal duct opening at both body end faces.
      final rawCable = Patterns.box("cable-route",
        ServiceOpening,
        faces(["body.x-min", "body.x-max"]), {
          width: d[0],
          depth: MineralCastBed.CABLE_DUCT_WIDTH,
          height: MineralCastBed.CABLE_DUCT_HEIGHT,
          x: 0,
          y: MineralCastBed.CABLE_DUCT_CENTRE_Y,
          z: MineralCastBed.CABLE_DUCT_FLOOR
        });
      final cable:CastingFeature = {
        id: rawCable.id,
        kind: rawCable.kind,
        geometry: rawCable.geometry,
        openings: rawCable.openings,
        draft: {degrees: rawCable.draft.degrees, axis: {x: 1, y: 0, z: 0}},
        cornerRadius: rawCable.cornerRadius,
        owner: rawCable.owner,
        adjustable: rawCable.adjustable
      };
      cores.push(cable);
      // The hob spindle's servo passes close to the side beam's top at the Z lower limit: the relief is derived from its swept envelope.
      cores = cores.concat(HobberSpindleRelief.features(this));
    } else {
      // The spine continues into the head opening. Three direct spans
      // describe its U-shaped recess without cutting it and retaining a boss.
      final headRear = MineralCastColumn.COLUMN_HEAD_CENTRE_Y + MineralCastColumn.COLUMN_HEAD_DEPTH / 2;
      // The Z screw stands off the A axis housing on one side (the derived Z offset), its pads against the spine's front: the recess on that
      // side stops at the spine's front face, like the centre one, and opens at least `MineralCastColumn.DRIVE_RECESS_CLEARANCE` past the ground bars' outer edge.
      final driveSide = zAxisY() < 0 ? -1 : 1;
      for (side in [-1, 1]) {
        final drive = side == driveSide;
        final outer = columnRecessOuter(side);
        final width = outer - MineralCastColumn.COLUMN_SPINE_HALF_WIDTH;
        cores.push(Patterns.box("head-recess-" + (side < 0 ? "left" : "right"),
          ServiceOpening,
          faces(["body.y-max", "body.z-min", "body.z-max"]), {
            width: width,
            depth: drive ? headRear - zSpineFrontColumnY : MineralCastColumn.COLUMN_HEAD_DEPTH,
            height: d[2],
            x: side * (outer + MineralCastColumn.COLUMN_SPINE_HALF_WIDTH) / 2,
            y: drive ? (headRear + zSpineFrontColumnY) / 2 : MineralCastColumn.COLUMN_HEAD_CENTRE_Y,
            z: 0
          }));
      }
      cores.push(Patterns.box("head-recess-centre",
        ServiceOpening,
        faces(["body.y-max", "body.z-min", "body.z-max"]), {
          width: 2 * MineralCastColumn.COLUMN_SPINE_HALF_WIDTH,
          depth: headRear - zSpineFrontColumnY,
          height: d[2],
          x: 0,
          y: (headRear + zSpineFrontColumnY) / 2,
          z: 0
        }));
    }
    return ComponentValues().setNumber("width", d[0]).setNumber("depth", d[1]).setNumber("height",
      d[2]).setToken("features",
      C.encode(cores));
  }

  public function foundationPlacements(kind:String):Array<CastInsertPlacement> return [for (row in foundationInserts(kind))
    {
      id: row.id, purpose: row.purpose, part: row.part, pose: row.pose, openings: row.openings
    }];

  public function foundationInserts(kind:String):Array<InsertLocation> {
    foundationDimensions(kind);
    var out:Array<InsertLocation> = [];
    final none = InsertHoles.fromNeutral([]);
    if (kind == "bed") {
      final layout = xNominal();
      final centre = layout.bedCentre;
      out = enclosureSeats().concat(trayClampSeats());
      out.push(boxInsert({
        id: "tablePlate",
        role: TableMount,
        label: "table seat",
        width: MineralCastBed.TABLE_INSERT_WIDTH,
        depth: MineralCastBed.TABLE_INSERT_WIDTH,
        height: MineralCastBed.TABLE_INSERT_THICKNESS,
        pose: F.translation(-centre, 0, MineralCastBed.TABLE_SEAT_HEIGHT - MineralCastBed.TABLE_INSERT_THICKNESS),
        openings: [],
        holes: fixtureHoles(MineralCastBed.TABLE_INSERT_THICKNESS,
          InsertHoles.through(MineralCastBed.TABLE_INSERT_BORE, MineralCastBed.TABLE_INSERT_THICKNESS),
          (MineralCastBed.TABLE_INSERT_WIDTH + MineralCastBed.TABLE_INSERT_BORE) / 4),
        scope: kind
      }));
      for (side in [-1, 1]) {
        out.push(boxInsert({
          id: side < 0 ? "railLeft" : "railRight",
          role: GuideSeat,
          label: "preloaded column guide seat",
          width: MineralCastBed.BED_RAIL_SEAT_WIDTH,
          depth: layout.railLength,
          height: MineralCastBed.BED_RAIL_INSERT_THICKNESS,
          pose: F.fromRotationMatrix(layout.railStart + layout.railLength / 2 - centre,
            side * bedRailCentre,
            MineralCastBed.RAIL_SEAT_HEIGHT,
            [0.0, 1, 0, -1, 0, 0, 0, 0, 1]),
          openings: ["body.z-max"],
          holes: none
        }));
      }
      out.push(boxInsert({
        id: "driveSeat",
        role: DriveMount,
        label: "central X screw channel seat",
        width: 100,
        depth: layout.motorFace - layout.deckStart,
        height: 20,
        pose: F.fromRotationMatrix((layout.motorFace + layout.deckStart) / 2 - centre,
          0,
          MineralCastBed.DRIVE_SEAT_HEIGHT,
          [0.0, 1, 0, -1, 0, 0, 0, 0, 1]),
        openings: [],
        holes: fixtureHoles(20)
      }));
      for (side in [-1, 1]) {
        out.push(boxInsert({
          id: side < 0 ? "liftLeft" : "liftRight",
          role: LiftingMount,
          label: "lifting point",
          width: 30,
          depth: 30,
          height: 30,
          pose: F.translation(-150 - centre, side * MineralCastBed.LIFT_CENTRE_Y, MineralCastBed.LIFT_SEAT_HEIGHT),
          openings: ["body.z-max"],
          holes: none,
          scope: kind
        }));
      }
    } else {
      for (pad in columnSolePads()) {
        out.push(boxInsert({
          id: pad.id,
          role: ColumnMount,
          label: "column corner sole " + pad.id,
          width: pad.y1 - pad.y0,
          depth: pad.x1 - pad.x0,
          height: MineralCastColumn.COLUMN_SOLE_THICKNESS,
          pose: F.fromRotationMatrix((pad.y0 + pad.y1) / 2,
            zSeatFaceNativeX + zSpineFrontColumnY - (pad.x0 + pad.x1) / 2,
            MineralCastColumn.COLUMN_SOLE_THICKNESS / 2, [1.0, 0, 0, 0, -1, 0, 0, 0, -1]),
          openings: ["body.z-min"],
          holes: fixtureHoles(MineralCastColumn.COLUMN_SOLE_THICKNESS),
          scope: "column"
        }));
      }
      for (side in [-1, 1]) {
        out.push(boxInsert({
          id: side < 0 ? "railLeft" : "railRight",
          role: GuideSeat,
          label: "Z rail seat",
          width: MineralCastColumn.RAIL_SEAT_WIDTH,
          depth: MineralCastColumn.RAIL_SEAT_LENGTH,
          height: MineralCastColumn.RAIL_INSERT_THICKNESS,
          pose: F.fromRotationMatrix(side * columnRailCentre, MineralCastColumn.RAIL_NATIVE_Y,
            MineralCastColumn.RAIL_CENTRE_Z, [
              1.0,
              0,
              0,
              0,
              0,
              1,
              0,
              -1,
              0
            ]),
          openings: ["body.y-max"],
          holes: none,
          scope: "column"
        }));
      }
      out.push(boxInsert({
        id: "driveSeat",
        role: DriveMount,
        label: "Z drive back seat",
        width: zDriveInsertWidth(),
        depth: 460,
        height: 20,
        pose: F.fromRotationMatrix(zAxisY(), zSeatColumnNativeY, 250, [-1.0, 0, 0, 0, 0, 1, 0, 1, 0]),
        openings: [],
        holes: fixtureHoles(20),
        scope: "column"
      }));
      for (side in [-1, 1]) {
        out.push(boxInsert({
          id: side < 0 ? "liftLeft" : "liftRight",
          role: LiftingMount,
          label: "lifting point",
          width: 25,
          depth: 25,
          height: 20,
          pose: F.translation(side * 160, -40, 490),
          openings: ["body.z-max"],
          holes: none,
          scope: kind
        }));
      }
    }
    return out;
  }

  public final xMin:Float;

  public final xRetract:Float;
  // required 108.54, round up to 5 mm
  public final topRetract:Float;
  // required 142.33, evaluated alternative
  public final overtravel:Float;

  public final endAllowance:Float;

  public final xBlockFront:Float;

  public final xBlockRear:Float;

  /** Front face of the X nut block at joint zero; carriage interface datum. */
  public final nutBlockFront:Float;

  public final columnRear:Float;
  /** Front edge of the X carriage deck (part datum x), mm; the deck runs from here to `columnRear`. */
  public final xDeckFront:Float;

  /**
   * Where the X carriage's own frame sits in the part datum frame: on the deck's underside (the guide-block lands), centred
   * between the X rails and along the deck, axes as the datum frame (+X along X travel, +Z up).
   */
  public function xCarriageSeat():AssemblyFrame
    return F.translation((xDeckFront + columnRear) / 2, 0, heights().xCarriageBottomZ - workDatumZ);

  public final bedFront:Float;

  public final footFront:Float;

  public final frontLift:Float;
  // max 20 mm band + 8 mm sleeve + 2 mm cap + 5 mm clearance
  public final frontApproach:Float;
  // robot transfer distance, not X-axis stroke
  final xCache = Once<HobberXDimensions>();

  public function xNominal():HobberXDimensions {
    return xCache.get(() -> xDimensions(xRetract));
  }

  function up10(v:Float):Float return Math.ceil(v / 10) * 10;

  public function xDimensions(retract:Float):HobberXDimensions {
    final guide = LinearRailSystem.catalog().get("HGH25CA");
    final nut = BallNut();
    final motor = ServoMotor.model("GENERIC-HV-SERVO-400W").rating;
    final railStart = xMin + xBlockFront - guide.blockLength / 2 - guide.railEndMargin - overtravel;
    final railLength =
      up10(retract + xBlockRear + guide.blockLength / 2 + guide.railEndMargin + overtravel - railStart);
    final start = up10(nutBlockFront
      + retract + nut.bodyLength + BallScrew.INPUT_JOURNAL_LENGTH + overtravel + endAllowance);
    final raceEnd = nutBlockFront
      + xMin - nut.flangeThickness - overtravel - endAllowance - BallScrew.JOURNAL_LENGTH;
    final carrierFront = nutBlockFront + xMin - overtravel - nut.flangeThickness - 20;
    final supportEnd = carrierFront - 12.5 - ScrewSupportUnit.bf12().length / 2 - endAllowance;
    final length = up10(start - Math.min(raceEnd, supportEnd));
    // The bought mount puts the motor face 34 mm from the screw start; the bed keeps the length it was cast for.
    final face = start + SupportedScrewDrive.m60dBk12().faceToStart();
    final rear = start + motor.shaftLength + motor.bodyLength;
    final floating = start - length + materia.machine.motion.HzMotionDrawingScrew.BF12_SUPPORT_CENTRE;
    final bedRear = up10(Math.max(retract + columnRear + overtravel + 35,
      Math.max(railStart + railLength + 25, rear + 20)));
    return {
      railStart: railStart,
      railLength: railLength,
      screwStart: start,
      screwLength: length,
      nutStation: start - (nutBlockFront + materia.machine.structural.GroundStock.atLeast("flat bar",
        NutBlock.MIN_THICKNESS) - nut.bodyLength),
      motorFace: face,
      motorRear: rear,
      floatingCentre: floating,
      deckStart: floating - 10,
      bedRear: bedRear,
      bedLength: bedRear - bedFront,
      bedCentre: (bedRear + bedFront) / 2,
      footRear: bedRear - 120,
      footSpan: bedRear - 120 - footFront
    };
  }

  public final zTravelMin:Float;

  public final zTravelMax:Float;

  public final zBlockSpacing:Float;

  /** Height of the work seat above the work frame's zero (z), mm: the hob axis, the mandrel's seat and the origin of the Z, Y and swivel parts. */
  public final nativeHobCentreZ:Float;
  public final zRailLength:Float;

  /** Screw axis, 25 mm (the BK12 and BF12 shaft height) in front of the 40 mm ground bar pads on the column's drive seat at 241. */
  public final zScrewNativeX:Float;

  public final zNutOffsetZ:Float;

  public final zShaftTop:Float;

  public final zShaftLength:Float;

  public final zNutStation:Float;

  /** BK12 centre, from the top of the standard 51 mm screw end. */
  public final zFixedBearingZ:Float;

  /** BF12 centre, from the screw tip on the standard 11 mm floating end. */
  public final zFloatingBearingZ:Float;

  /** Clamp coupling length: its screw half stays clear of the BK12 housing on the 51 mm screw end. */
  public final zCouplingLength:Float;

  public final zSeatFaceNativeX:Float;

  public final zSeatColumnNativeY:Float;

  public final zSpineFrontColumnY:Float;

  public final zScaleNativeY:Float;

  public static inline final Y_JOINT = "Ymodule/travel";

  // A short plain plate carries the refitted spindle seat and existing outboard arm.
  final yModuleSpecCache = Once<ScrewLinearModuleSpec>();
  public function moduleSpec():ScrewLinearModuleSpec return yModuleSpecCache.get(() -> ScrewLinearModuleSpec("HGH15CA",
    30, 140, 64, 5, 140, 290));

  public function moduleLift():Float return 145;

  public function modulePose():AssemblyFrame {
    final s = moduleSpec();
    final back = HobberSpindleSeat.headFaceX() + s.carriageThickness + s.carriageBottom();
    return materia.assembly.AssemblyFrames.fromRotationMatrix(back, s.carriageCentre + 60,
      nativeHobCentreZ + moduleLift(), [
        0.0,
        0,
        -1,
        -1,
        0,
        0,
        0,
        1,
        0
      ]);
  }

  public function headInModule():AssemblyFrame return materia.assembly.AssemblyFrames
    .compose(materia.assembly.AssemblyFrames.inverse(modulePose()),
    materia.assembly.AssemblyFrames.translation(0, 0, nativeHobCentreZ));

  /** The Y module's clearance above the X rails at the swivel range, mm (the inclined plane the head must stay above). */
  public function railClearance():Float {
    final rail = LinearRailSystem.catalog().get("HGH25CA");
    if (rail == null) throw "Missing X guide";
    final stroke = HobberScales.stroke(this, "Y");
    final half = (stroke.upper - stroke.lower) / 2 + overtravel;
    return bedRailSeatTop() + rail.railHeight + ScrewLinearModuleSpec.GAP
      + half * Math.sin(swivelRange) - nativeHobCentreZ - zTravelMin + overtravel;
  }

  /** Conservative floor above either X rail through Y/Z overtravel and A.
   * This removes free lower corners, never changes an operating limit. */
  public function headClearance():Part {
    final a = swivelRange;
    final c = railClearance();
    final sn = Math.sin(a);
    final cs = Math.cos(a);
    return PartRecordings.evaluate(b -> b.placeFrame(b.extrude(b.polygon([
      Vector(-1000, (c + 1000 * sn) / cs),
      Vector(0, c / cs),
      Vector(1000, (c + 1000 * sn) / cs),
      Vector(1000, 1000),
      Vector(-1000, 1000)
    ], materia.cad.modeling.Plane.XY().offset(-1000)), 2000),
      materia.assembly.AssemblyFrames.fromRotationMatrix(0, 0, 0, [
        0.0,
        0,
        1,
        1,
        0,
        0,
        0,
        1,
        0
      ])));
  }

  /** Output flange face, x. */
  public final swivelNativeX:Float;

  /** Swing either side of the middle position. */
  public final swivelRange:Float;

  /** Rotation that takes the actuator's CAD +Z to the work frame's -x (the old swivel head used the same). */
  public final swivelRotation:Array<Float>;

  /** Rotation of the spindle cartridge and the hob's line in the work frame (the arbor, outboard support and hob use the same). */
  public final spindleRotation:Array<Float>;

  /** Where the cartridge's housing datum stands across the machine (work y), at X = 0 and the swivel's middle position. */
  public final spindleNativeY:Float;

  /** The spindle cartridge's housing frame in the work frame at X = 0, Y = 0, Z = 0 and the swivel's middle position. */
  public function spindleDatum():AssemblyFrame return F.fromRotationMatrix(0, spindleNativeY, nativeHobCentreZ,
    spindleRotation);

  /** The actuator's CAD frame in the work frame. */
  public function swivelDatum():AssemblyFrame return F.fromRotationMatrix(swivelNativeX, 0, nativeHobCentreZ,
    swivelRotation);

  public function outboardDatum():AssemblyFrame return F.fromRotationMatrix(0, -85, 0, spindleRotation);

  /** The running gap the housing keeps from every fixed or moving part of the drive, mm. */
  public final zRunningGap:Float;

  /** The side of the housing the screw stands on: +1 is +y. */
  public final zScrewSide:Float;

  /** The offset is rounded up to a whole millimetre. */
  public final zOffsetStep:Float;

  /** Clearance of the floating pad's seat holes from its relief, mm. */
  public final zHoleMargin:Float;

  /** Widest drive seat insert the casting wants (the width of the old central one), mm. */
  public final zMaxInsertWidth:Float;

  /** What a surface point's closed-form distance to the envelope may be off by (tolerance and rounding), mm. */
  final zPointMargin:Float;

  final zOffsetCache = Once<ZOffsetResult>();

  public function zAxisY():Float return zOffset().y;

  public function zOffset():ZOffsetResult return zOffsetCache.get(() -> deriveZOffset());

  /** Width of the drive seat insert at the derived offset: the widest the casting allows, up to `zMaxInsertWidth`. */
  public function zDriveInsertWidth():Float {
    final r = zOffset();
    return Math.min(zMaxInsertWidth, 2 * (MineralCastColumn.COLUMN_HEAD_WIDTH / 2 - Math.abs(r.y)));
  }

  /** The housing envelope (body, rear boss, connectors) swept over the Z joint range `lo`..`hi`, grown by `grow`, in the work frame. */
  public function envelope(lo:Float, hi:Float, grow:Float):Part {
    final segments = envelopeSegments(grow);
    final zLow = nativeHobCentreZ + lo;
    final zHigh = nativeHobCentreZ + hi;
    return PartRecordings.evaluate(b -> {
      final pieces:Array<materia.cad.parametric.Feature> = [];
      for (s in segments) {
        for (z in (hi > lo ? [zLow, zHigh] : [zLow]))
          pieces.push(b.cylinderAlong(Vector(0, 0, z), Vector.X(), s.r, s.x0, s.x1));
        if (hi > lo) pieces.push(b.boxBetween(s.x0, s.x1, -s.r, s.r, zLow, zHigh));
      }
      b.unionAll(pieces);
    });
  }

  /**
   * The distance from a point to `envelope(lo, hi, grow)`, in closed form: each segment is the set within its radius, across
   * y and z, of the line z = nativeHobCentreZ + lo .. nativeHobCentreZ + hi at y = 0, over its x span (a cylinder along x when lo = hi), so the
   * distance to it is the x overshoot combined with the radial overshoot beyond the radius.
   */
  public function envelopeDistance(lo:Float, hi:Float, grow:Float, x:Float, y:Float, z:Float):Float {
    final zLow = nativeHobCentreZ + lo;
    final zHigh = nativeHobCentreZ + Math.max(lo, hi);
    var best = Math.POSITIVE_INFINITY;
    for (s in envelopeSegments(grow)) {
      final dx = Math.max(0, Math.max(s.x0 - x, x - s.x1));
      final dz = z - Math.max(zLow, Math.min(zHigh, z));
      final radial = Math.max(0, Math.sqrt(y * y + dz * dz) - s.r);
      best = Math.min(best, Math.sqrt(dx * dx + radial * radial));
    }
    return best;
  }

  /** The swivel head's moving envelope as segments along work x: a radius over an x span, swept from z lo to hi. */
  public function envelopeSegments(grow:Float):Array<{x0:Float, x1:Float, r:Float}> {
    final front = swivelNativeX + E.PILOT_HEIGHT;
    // Segments along work x: the Ø110 body from the front face, the Ø85 rear boss, the connectors (the boss's envelope to the overall length).
    final bodyEnd = swivelNativeX + E.BODY_LENGTH - E.REAR_SPIGOT_HEIGHT;
    final bossEnd = swivelNativeX + E.BODY_LENGTH;
    final connectorEnd = swivelNativeX + E.OVERALL_LENGTH;
    return [
      {x0: front - grow, x1: bodyEnd + grow, r: E.BODY_DIAMETER / 2 + grow},
      {x0: bodyEnd, x1: bossEnd + grow, r: E.REAR_SPIGOT_DIAMETER / 2 + grow},
      {x0: bossEnd, x1: connectorEnd + grow, r: E.REAR_SPIGOT_DIAMETER / 2 + grow}
    ];
  }

  /** The relief the floating pad needs: the housing's envelope over the Z travel grown by the running gap. */
  public function relief():Part {
    final s = HobberScales.stroke(this, "Z");
    return envelope(s.lower, s.upper, zRunningGap);
  }

  function deriveZOffset():ZOffsetResult {
    final s = HobberScales.stroke(this, "Z");
    final drive = HobberDrives.zAt(this, 0.0);
    final nut = BallNut();
    final poses = HobberDrives.poses(drive);
    final mountPose = poses.get("mount");
    final floatingPose = poses.get("floating");
    final nutPose = poses.get("nut");
    if (mountPose == null || floatingPose == null || nutPose == null) throw "Missing Z drive pose";
    final swept = envelope(s.lower, s.upper, 0);
    final here = envelope(0, 0, 0);
    final grown = relief();
    final posed = PosedParts();
    defer posed.close();
    final fixedMount = posed.posed(drive.drive.fixed, mountPose);
    final floatingSupport = posed.posed(drive.drive.floating, floatingPose);
    final nutPart = posed.posed(nut, nutPose);
    final block = HobberDrives.nutBlock(drive, nut);
    final blockPart = posed.posed(block, HobberDrives.nutBlockPose(drive, nut));
    final tools:Array<Part> = [];
    final holes = HobberDrives.seatHoles(drive, "floating");
    var reach = 0.0;
    for (support in ["fixed", "floating"]) {
      for (h in HobberDrives.seatHoles(drive, support)) {
        reach = Math.max(reach,
          Math.abs(h.position[1]) + h.diameter / 2);
      }
    }
    for (h in holes) {
      final up = Math.abs(h.direction[2]) < 0.9 ? [0.0, 0, 1] : [1.0, 0, 0];
      tools.push(PartRecordings.evaluate(b -> b.placeFrame(b.cylinderZ(h.diameter / 2, -1, h.depth),
        AxisBuilder.orient(h.position[0], h.position[1], h.position[2], up, h.direction))));
    }
    // Obstacles: name, part at y = 0, the housing it is measured against.
    final obstacles = [
      {name: "BK12 mount (fixed)", part: fixedMount, against: swept, lo: s.lower, hi: s.upper},
      {name: "BF12 support (floating)", part: floatingSupport, against: swept, lo: s.lower, hi: s.upper},
      {name: "ball nut", part: nutPart, against: here, lo: 0.0, hi: 0.0},
      {name: "nut block", part: blockPart, against: here, lo: 0.0, hi: 0.0}
    ];
    function obstacleGap(o:{name:String, part:Part, against:Part, lo:Float, hi:Float}, a:Float):Float {
      final moved = o.part.translated(Vector(0, zScrewSide * a, 0));
      final d = moved.distance(o.against);
      moved.close();
      return d;
    }
    function holesGap(a:Float):Float {
      var worst = 1e9;
      for (t in tools) {
        final moved = t.translated(Vector(0, zScrewSide * a, 0));
        final d = moved.distance(grown);
        moved.close();
        worst = Math.min(worst, d);
      }
      return worst;
    }
    function gapsAt(a:Float):Array<{name:String, gap:Float}> {
      final out = [for (o in obstacles) {name: o.name, gap: obstacleGap(o, a)}];
      out.push({name: "floating pad seat holes to relief", gap: holesGap(a)});
      return out;
    }
    // A point of an obstacle bounds its gap from above by the point's distance to the housing's envelope (closed form), so a
    // step where some point is short of the need fails without the exact query, by at least that shortfall. The points are
    // the nodes of a coarse tessellation, which lie on the obstacle's surface, taken the first time an obstacle needs them.
    // `zPointMargin` keeps the nodes' tolerance and the closed form's rounding from deciding a step.
    final points:Array<Null<Array<Float>>> = [for (_ in obstacles) null];
    function pointGap(index:Int, a:Float):Float {
      final o = obstacles[index];
      var nodes = points[index];
      if (nodes == null) {
        final mesh = o.part.shape.tessellate(1.0, 0.5);
        nodes = [for (i in 0...mesh.vertexCount * 3) mesh.vertices.getDouble(i * 8)];
        points[index] = nodes;
      }
      var best = Math.POSITIVE_INFINITY;
      final shift = zScrewSide * a;
      for (i in 0...(nodes.length / 3).toInt()) {
        best = Math.min(best,
          envelopeDistance(o.lo, o.hi, 0, nodes[3 * i], nodes[3 * i + 1] + shift, nodes[3 * i + 2]));
      }
      return best + zPointMargin;
    }
    // Boxes bound each part, so their separation bounds the distance from below. A step an obstacle's boxes clear by a
    // millimetre beyond its need passes that obstacle without the exact query (the gap of a failing one is still exact).
    final boxes = [for (o in obstacles) {part: PosedParts.boxOf(o.part), against: PosedParts.boxOf(o.against)}];
    function boxGap(index:Int, a:Float):Float {
      final p = boxes[index].part;
      final q = boxes[index].against;
      final shift = zScrewSide * a;
      final dx = Math.max(0, Math.max(p.minX - q.maxX, q.minX - p.maxX));
      final dy = Math.max(0, Math.max(p.minY + shift - q.maxY, q.minY - p.maxY - shift));
      final dz = Math.max(0, Math.max(p.minZ - q.maxZ, q.minZ - p.maxZ));
      return Math.sqrt(dx * dx + dy * dy + dz * dz);
    }
    /** How far the first failing gap at `a` falls short of its need (beyond the 1e-6 acceptance), or 0 when all pass. */
    function shortfall(a:Float):Float {
      for (index in 0...obstacles.length) {
        if (boxGap(index, a) >= zRunningGap + 1) continue;
        final bound = pointGap(index, a);
        if (bound < zRunningGap - 1e-6) return zRunningGap - 1e-6 - bound;
        final gap = obstacleGap(obstacles[index], a);
        if (gap < zRunningGap - 1e-6) return zRunningGap - 1e-6 - gap;
      }
      final gap = holesGap(a);
      return gap < zHoleMargin - 1e-6 ? zHoleMargin - 1e-6 - gap : 0;
    }
    // The gaps that can govern at `a`: an obstacle whose boxes already clear it by more than the least margin measured
    // cannot be the least, so its exact gap is not needed to name the governing one.
    function governingGaps(a:Float):Array<{name:String, gap:Float}> {
      final gapToHoles = holesGap(a);
      var best = gapToHoles - zHoleMargin;
      final exact:Array<Null<Float>> = [for (_ in obstacles) null];
      final order = [for (index in 0...obstacles.length) index];
      order.sort((i, j) -> std.Comparison.compare(boxGap(i, a), boxGap(j, a)));
      for (index in order) {
        if (boxGap(index, a) - zRunningGap > best) continue;
        final gap = obstacleGap(obstacles[index], a);
        exact[index] = gap;
        best = Math.min(best, gap - zRunningGap);
      }
      final out = [];
      for (index in 0...obstacles.length) {
        final gap = exact[index];
        if (gap != null) out.push({name: obstacles[index].name, gap: gap});
      }
      out.push({name: "floating pad seat holes to relief", gap: gapToHoles});
      return out;
    }
    function governing(g:Array<{name:String, gap:Float}>):String {
      var name = "";
      var worst = 1e9;
      for (item in g) {
        final need = item.name.contains("holes") ? zHoleMargin : zRunningGap;
        if (item.gap - need < worst) {
          worst = item.gap - need;
          name = item.name;
        }
      }
      return name;
    }
    // The first passing step of the 1 mm scan. Moving a part by d changes its distance to another by at most d, so a
    // gap short of its need by more than k mm still fails k steps on: those steps are skipped, not assumed. A step
    // stops at its first failing gap; the reported gaps are measured in full below.
    var found:Null<Float> = null;
    var a = 0.0;
    while (a <= 130) {
      final deficit = shortfall(a);
      if (deficit <= 0) {
        found = a;
        break;
      }
      a += Math.max(1.0, Math.ceil(deficit - 1e-6));
    }
    final maximum = MineralCastColumn.COLUMN_HEAD_WIDTH / 2 - (reach + MineralCastBed.SOURCE_STEEL_COVER_MM);
    final below = found == null ? [] : governingGaps(Math.max(0.0, found - 1.0));
    final g = found == null ? [] : gapsAt(found);
    for (o in obstacles) o.part.close();
    for (t in tools) t.close();
    swept.close();
    here.close();
    grown.close();
    if (found == null) {
      throw "Z screw offset: no |y| up to 130 mm keeps " + zRunningGap
        + " mm from the A axis housing";
    }
    final y = zScrewSide * found;
    // The step is 1 mm and the scan runs in steps of 1 mm, so `found` is already rounded up.
    if (found > maximum + 1e-9) {
      throw "Z screw offset: the housing needs |y| >= " + found + " mm (" + governing(below) + " at "
        + (found - 1) + " mm), the drive seat's casting cover allows at most "
        + maximum + " mm (seat holes reach " + reach + " mm from the screw line, cover "
        + MineralCastBed.SOURCE_STEEL_COVER_MM + " mm, head half-width "
        + MineralCastColumn.COLUMN_HEAD_WIDTH / 2 + " mm)";
    }
    return {
      y: y,
      minimum: found,
      maximum: maximum,
      governing: governing(below),
      gaps: g,
      insertHalfWidth: reach + MineralCastBed.SOURCE_STEEL_COVER_MM
    };
  }

  public function rails(kind:String, rows:Array<CastInsertPlacement>):Array<HobberPlacedRail> {
    final rail = switch kind {
      case "bed":
        LinearRail.metric("HGH25CA", xNominal().railLength, LinearRail.MEASURED);
      case "column":
        LinearRail.metric("HGH15CA", zRailLength);
      default:
        throw "Unknown hobber foundation rail family: " + kind;
    };
    final frame = foundationDatum(kind);
    final alongSign = kind == "bed" ? 1.0 : -1.0;
    return [for (side in [-1, 1]) {
      final suffix = side < 0 ? "Left" : "Right";
      final id = "rail" + suffix;
      final matches = rows.filter(row -> row.id == id);
      if (matches.length != 1) throw "Bought rail needs one declared source seat: " + kind + "/" + id;
      final row = matches[0];
      final size = row.part.boxDimensions(id);
      final face = F.compose(F.compose(frame, row.pose), F.translation(0, 0, size.height));
      final start = F.transformPoint(face, 0, -alongSign * rail.length / 2, 0);
      final normal = F.transformVector(face, 0, 0, 1);
      final along = F.transformVector(face, 0, alongSign, 0);
      {
        memberId: (kind == "bed" ? "railX" : "railZ") + suffix, insertId: id, rail: rail,
        pose: AxisBuilder.orient(start.x + normal.x * rail.spec.railHeight,
          start.y + normal.y * rail.spec.railHeight,
          start.z + normal.z * rail.spec.railHeight,
          [normal.x, normal.y, normal.z],
          [along.x, along.y, along.z]), contact: F.alongY(start.x,
          start.y,
          start.z,
          normal.x,
          normal.y,
          normal.z)
      };
    }];
  }

  public function railFingerprint(placed:HobberPlacedRail):String {
    final rail = placed.rail;
    return materia.tooling.ToolingCodec.digest({
      definition: materia.machine.assembly.MachineAssembly.definitionKey(placed.memberId, rail),
      specification: rail.spec,
      length: rail.length,
      mountingHole: rail.mountingHole(),
      connectors: rail.mountingConnectors()
    });
  }

  public final zBellowsRow = "BELLOWS-PU-LOW-8x10";
  function zBellowsGuide():materia.machine.motion.LinearRailProfile.LinearRailProfileSpec {
    final g = LinearRailSystem.catalog().get("HGH15CA");
    if (g == null) throw "Missing Z zBellowsGuide";
    return g;
  }
  final zBellowsRailCache = Once<HobberSkeleton.HobberPlacedRail>();
  function zBellowsRail():HobberSkeleton.HobberPlacedRail return zBellowsRailCache.get(() -> rails("column",
    foundationPlacements("column"))[0]);
  public function zBellowsSurfaceX():Float return zBellowsRail().contact.x;
  public function zBellowsLowerLimit():Float return zTravelMin - overtravel;
  public function zBellowsUpperLimit():Float return zTravelMax + overtravel;
  final zBellowsPlanCache = Once<WayCoverPlan>();
  public function zBellowsPlan():WayCoverPlan return zBellowsPlanCache.get(() -> deriveZBellowsPlan());
  function deriveZBellowsPlan():WayCoverPlan {
    final row = WayCoverCatalog.get(zBellowsRow);
    final g = zBellowsGuide();
    final width = Math.ceil((g.blockWidth + 2 * ScrewLinearModuleSpec.GAP) / 10) * 10;
    final height = g.railHeight + ScrewLinearModuleSpec.GAP + 0.2;
    final space = Math.ceil((row.foldCompressed * Math.ceil((zBellowsUpperLimit() - zBellowsLowerLimit())
      / (row.ratio - 1) / row.foldCompressed) + 2 * row.flangeThickness) / 10) * 10;
    return WayCoverPlan(row, width, height, zBellowsUpperLimit() - zBellowsLowerLimit(), space,
      WayCoverPlan.boxCover(0,
      zBellowsSurfaceX() - HobberZSaddle.SWIVEL_PLATE_BACK - 2 * ScrewLinearModuleSpec.GAP, 100000, true));
  }
  public function zBellowsMovingZ(upper:Bool):Float return upper
    ? nativeHobCentreZ + zBlockSpacing + zBellowsGuide().blockLength / 2 + ScrewLinearModuleSpec.GAP
    + zBellowsPlan().row.flangeThickness
    : HobberXCarriage.xCarriageTop(this) + zBellowsPlan().space - zBellowsLowerLimit();
  public function zBellowsFixedZ(upper:Bool):Float return upper
    ? zBellowsMovingZ(true) + zBellowsUpperLimit() + zBellowsPlan().space : HobberXCarriage.xCarriageTop(this);
  public function zBellowsPose(side:Int, upper:Bool,
      fixed:Bool):AssemblyFrame return AxisBuilder.orient(zBellowsSurfaceX(), side * columnRailCentre,
    fixed ? zBellowsFixedZ(upper) : zBellowsMovingZ(upper), [
      -1.0,
      0,
      0
    ], [
      0.0,
      0,
      (upper ? 1.0 : -1.0) * (fixed ? -1 : 1)
    ]);
  public function zBellowsMovingMount():WayCoverMount {
    final p = zBellowsPlan();
    final half = p.fullPlateHalf();
    final offset = zBellowsSurfaceX() - HobberZSaddle.SWIVEL_PLATE_BACK;
    final leg = 24.0;
    final stock:Array<MountStock>= [{x0: -half, x1: half, y0: offset - 4, y1: offset, z0: 0.0, z1: 8.0}];
    for (side in [-1, 1]) {
      stock.push({
        x0: side < 0 ? -half : p.width / 2,
        x1: side < 0 ? -p.width / 2 : half,
        y0: offset - 4,
        y1: offset,
        z0: -leg,
        z1: 0.0
      });
    }
    final cuts:Array<WayCoverMount.MountCut>= [{x0: -p.width / 2, x1: p.width / 2, y0: -1.0,
      y1: p.shape.hostMax + 1}];
    zBellowsTrimEnds(cuts, half, p.shape.hostMax);
    return WayCoverMount("HOBBER-Z-BELLOWS-MOVING-MOUNT", half, p.shape.hostMax, 8, {
      cuts: cuts,
      attachment: {
        stock: stock,
        bolted: [BoltedFace.clamped("saddle", BoltedFace.frameOf({
          x: 0.0,
          y: offset,
          z: -leg / 2 - ScrewLinearModuleSpec.GAP
        }, {
          x: 0.0,
          y: -1,
          z: 0
        }, {
          x: 1.0,
          y: 0,
          z: 0
        }),
          [{x: -26.0, y: 0.0}, {x: 26.0, y: 0.0}], 4.5, 4, {size: "M4", drawn: false, washer: true})],
        pinned: []
      }
    });
  }
  public function zBellowsFixedUpperMount():WayCoverMount {
    final p = zBellowsPlan();
    final half = p.fullPlateHalf();
    final railHalf = zBellowsGuide().railWidth / 2;
    final stock:Array<MountStock>= [];
    for (side in [-1, 1]) {
      stock.push({
        x0: side < 0 ? -17.0 : railHalf,
        x1: side < 0 ? -railHalf : 17.0,
        y0: 0.0,
        y1: 8.0,
        z0: -28.0,
        z1: 0.0
      });
      // Continue the inner feet down inside the protected opening, clear of
      // the nested skins. Their two rail-seat contact strips exceed625 mm2.
      stock.push({
        x0: side < 0 ? -p.width / 2 + 3 : railHalf,
        x1: side < 0 ? -railHalf : p.width / 2 - 3,
        y0: 0.0,
        y1: 8.0,
        z0: -1.0,
        z1: 20.0
      });
    }
    final screw = materia.machine.standard.SocketHeadCapScrew.catalog().get("M3");
    final x = railHalf + 1.5 * screw.diameter;
    final cuts:Array<WayCoverMount.MountCut>= [{
      x0: -railHalf - ScrewLinearModuleSpec.GAP,
      x1: railHalf + ScrewLinearModuleSpec.GAP,
      y0: -1.0,
      y1: p.height
    }];
    zBellowsTrimEnds(cuts, half, p.shape.hostMax);
    return WayCoverMount("HOBBER-Z-BELLOWS-UPPER-MOUNT", half, p.shape.hostMax, 8, {
      cuts: cuts,
      attachment: {
        stock: stock,
        bolted: [BoltedFace.clamped("column", BoltedFace.frameOf({x: 0.0, y: 0.0, z: -18.0}, {
          x: 0.0,
          y: 1,
          z: 0
        }, {
          x: 1.0,
          y: 0,
          z: 0
        }),
          [for (xx in [-x, x]) for (zz in [-4.0, 4.0]) {x: xx, y: zz}], 3.4, 8,
          {size: "M3", drawn: false, washer: true})],
        pinned: []
      }
    });
  }
  /** Only the end plate is relieved. The M4 legs behind it retain their
   * full width and edge distances. The side cuts end at their shoulder. */
  function zBellowsTrimEnds(cuts:Array<WayCoverMount.MountCut>, half:Float, height:Float):Void {
    final d = materia.machine.standard.SocketHeadCapScrew.catalog().get("M3").diameter;
    for (side in [-1, 1]) {
      cuts.push({
        x0: side < 0 ? -half - 1 : half - ScrewLinearModuleSpec.GAP,
        x1: side < 0 ? -half + ScrewLinearModuleSpec.GAP : half + 1,
        y0: -1.0,
        y1: height
      });
      cuts.push({
        x0: side < 0 ? -half - 1 : half - 1.5 * d,
        x1: side < 0 ? -half + 1.5 * d : half + 1,
        y0: -1.0,
        y1: d + 0.2
      });
    }
  }
  public function zBellowsSaddleReceivers():Array<BoltedFace> {
    final mount = zBellowsMovingMount();
    final face = mount.fasteningFaces().filter(f -> f.id == "saddle")[0];
    final out = [];
    for (side in [-1, 1]) {
      for (upper in [false, true]) {
        var at = F.compose(zBellowsPose(side, upper, false), face.frame);
        at = F.compose(F.translation(0, 0, -nativeHobCentreZ), at);
        out.push(BoltedFace.drilledToSuit("bellows-" + side + "-" + upper,
          F.compose(at, F.fromRotationMatrix(0, 0, 0, [
            1.0,
            0,
            0,
            0,
            -1,
            0,
            0,
            0,
            -1
          ])), 2 * mount.halfWidth, 24, 12, 13, {
            material: BoltedFace.ThreadMaterial.Steel,
            size: "M4"
          }));
      }
    }
    return out;
  }
  public function zBellowsDeckReceivers():Array<BoltedFace> {
    final p = zBellowsPlan();
    final out = [];
    for (side in [-1, 1]) {
      final frame = F.compose(F.compose(zBellowsPose(side, false, true), F.translation(0, p.shape.hostMax / 2, 0)),
        F.fromRotationMatrix(0, 0, 0, [
          1.0,
          0,
          0,
          0,
          -1,
          0,
          0,
          0,
          -1
        ]));
      out.push(BoltedFace.drilledToSuit("z-bellows-" + side, frame, 2 * p.fullPlateHalf(), p.shape.hostMax, 8,
        xCarriageThickness, {material: BoltedFace.ThreadMaterial.Steel, size: "M3"}));
    }
    return out;
  }

  public final floorZ:Float = 0.0;
  public final electricalPanelX:Float = -650.0;
  public final electricalPanelY:Float = 100.0;

  /**
   * The rack stands free on the floor with no mate, so this pose is used as given: in the machine frame, whose floor (the feet's
   * soles) is z 0. Mated members are solved from the bed instead, which is why the work-frame floor height does not apply here.
   */
  public function electricalPanelPose():AssemblyFrame return F.translation(electricalPanelX, electricalPanelY,
    floorZ);

  public function electricalDevicePose(offsetX:Float, heightFromFloor:Float):AssemblyFrame {
    final panel = electricalPanelPose();
    // Device local +Z points out of the plate, towards work -Y; local +Y points up.
    return F.fromRotationMatrix(panel.x + offsetX,
      panel.y - 10,
      panel.z + heightFromFloor,
      [1, 0, 0, 0, 0, -1, 0, 1, 0]);
  }
}
