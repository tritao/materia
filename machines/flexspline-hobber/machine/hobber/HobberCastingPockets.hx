package hobber;

import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;
import materia.machine.structural.CastingFeaturePatterns;

private typedef PocketSpan = {
  final x0:Float;
  final x1:Float;
  final y0:Float;
  final y1:Float;
  final z0:Float;
  final z1:Float;
}

/** Positive pocket spans between the source ribs and rail beams. Outer bands
 * and drive-web slots are solid; the drive chamber opens directly to the sole.
 * There is no source grid, retained-box subtraction or hashed ID.
 */
class HobberCastingPockets {
  /** Wall and roof thickness the cores leave, which every cut near a core must keep, mm. */
  public static inline final WALL = 25.0;
  static inline final DRIVE_CAP_TOP = 720.0;
  static inline final SOCKET_BOSS_DEPTH = 60.0;
  static inline final DECK_RIB_WIDTH = 50.0;

  public static function plinth(skeleton:HobberSkeleton, width:Float, _depth:Float,
      height:Float):Array<CastingFeature> {
    final layout = skeleton.xNominal();
    final wall = WALL;
    final footInset = 120.0;
    final footBossHalf = MineralCastBed.FOOT_BOSS_WIDTH / 2;
    final tableHalf = MineralCastBed.TABLE_INSERT_WIDTH / 2 + MineralCastBed.SOURCE_STEEL_COVER_MM;
    final ribHalf = MineralCastBed.PLINTH_CORE_WEB / 2;
    final driveRibHalf = MineralCastBed.DRIVE_RIB_HALF_WIDTH;
    final railCentre = skeleton.bedRailCentre;
    final railBeamHalf = MineralCastBed.BED_RAIL_BEAM_WIDTH / 2;
    final webCentre = 112.5;
    final frontDeckRibX = 100.0;
    final middleDeckRibX = 160.0;
    final rearDeckRibX = 220.0;
    final deckRibY = 80.0;
    final deckRibHalf = DECK_RIB_WIDTH / 2;
    final xFrontWall = -width / 2 + wall;
    final xTableFront = -tableHalf - layout.bedCentre;
    final xTableRear = tableHalf - layout.bedCentre;
    final xCentreWebRight = ribHalf;
    final xDriveRibRear = layout.floatingCentre - layout.bedCentre + driveRibHalf;
    final xFrontDeckRibLeft = frontDeckRibX - deckRibHalf;
    final xFrontDeckRibRight = frontDeckRibX + deckRibHalf;
    final xMiddleDeckRibLeft = middleDeckRibX - deckRibHalf;
    final xMiddleDeckRibRight = middleDeckRibX + deckRibHalf;
    final xRearDeckRibLeft = rearDeckRibX - deckRibHalf;
    final xRearDeckRibRight = rearDeckRibX + deckRibHalf;
    final xRearFootFront = width / 2 - footInset - footBossHalf;
    final xMotorRibFront = layout.screwStart - layout.bedCentre - driveRibHalf;
    // The pocket stops a full cover land before the actual relocated socket tail.
    final socketHalf = Math.max(MineralCastBed.TRAY_SOCKET_OUTSIDE_DIAMETER,
      MineralCastBed.TRAY_SOCKET_TAIL_WIDTH) / 2;
    final xRearSocketStart = width
      / 2 - MineralCastBed.TRAY_SOCKET_END_INSET - socketHalf - MineralCastBed.SOURCE_STEEL_COVER_MM;
    final xRearWall = width / 2 - wall;
    final xWellFront = MineralCastBed.WORK_WELL_CENTRE_X - layout.bedCentre - MineralCastBed.WORK_WELL_WIDTH / 2;
    final xFrontSocketEnd = xWellFront;
    final yLeftRailInside = -railCentre + railBeamHalf;
    final yLeftTable = -tableHalf;
    final yLeftWebOutside = -webCentre - ribHalf;
    final yLeftDeckRibOutside = -deckRibY - deckRibHalf;
    final yLeftWebInside = -webCentre + ribHalf;
    final yLeftDeckRibInside = -deckRibY + deckRibHalf;
    final yRightDeckRibInside = deckRibY - deckRibHalf;
    final yRightWebInside = webCentre - ribHalf;
    final yRightDeckRibOutside = deckRibY + deckRibHalf;
    final yRightWebOutside = webCentre + ribHalf;
    final yRightTable = tableHalf;
    final yRightRailInside = railCentre - railBeamHalf;
    final zFloor = MineralCastBed.PLINTH_CORE_FLOOR;
    final zFootRoof = MineralCastBed.FOOT_SUPPORT_TOP;
    final zCapSole = MineralCastBed.DRIVE_CAP_UNDERSIDE;
    final zCapTop = DRIVE_CAP_TOP;
    final zSocketSole = height - SOCKET_BOSS_DEPTH;
    // Retain the full wall below the recessed tray seats, not only below the top.
    final zRoof = height - wall - materia.machine.enclosure.TraySeat.DEPTH;
    final zWellFloor = MineralCastBed.TABLE_WELL_FLOOR_HEIGHT;
    return [
      pocket("pocket-centreWebRight-leftCap-capTop", {
        x0: xCentreWebRight,
        x1: xFrontDeckRibLeft,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-frontDeckRibLeft-leftCap-capTop"
      ]),
      pocket("pocket-centreWebRight-rightDeckRibInside-capTop", {
        x0: xCentreWebRight,
        x1: xFrontDeckRibLeft,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-frontDeckRibLeft-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-driveRibRear-leftWebInside-floor", {
        x0: xDriveRibRear,
        x1: xRearFootFront,
        y0: yLeftWebInside,
        y1: yRightWebInside,
        z0: 0.0,
        z1: zCapSole
      }, ["pocket-rearFootFront-leftWebInside-footRoof"], true),
      pocket("pocket-frontSocketEnd-leftRailInside-floor", {
        x0: xFrontSocketEnd,
        x1: xTableFront,
        y0: yLeftRailInside,
        y1: yRightRailInside,
        z0: zFloor,
        z1: zWellFloor
      }, [
        "pocket-frontWall-leftRailInside-floor",
        "pocket-frontWall-leftWebOutside-floor",
        "pocket-frontWall-rightWebOutside-floor",
        "chip-drain",
        "pocket-tableFront-leftRailInside-floor",
        "pocket-tableFront-rightTable-floor",
        "work-well"
      ]),
      pocket("pocket-frontDeckRibLeft-leftCap-capTop", {
        x0: xFrontDeckRibLeft,
        x1: xFrontDeckRibRight,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "pocket-centreWebRight-leftCap-capTop",
        "pocket-frontDeckRibRight-leftCap-capTop"
      ]),
      pocket("pocket-frontDeckRibLeft-rightDeckRibInside-capTop", {
        x0: xFrontDeckRibLeft,
        x1: xFrontDeckRibRight,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-centreWebRight-rightDeckRibInside-capTop",
        "pocket-frontDeckRibRight-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-frontDeckRibRight-leftCap-capTop", {
        x0: xFrontDeckRibRight,
        x1: xMiddleDeckRibLeft,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-frontDeckRibLeft-leftCap-capTop",
        "pocket-middleDeckRibLeft-leftCap-capTop"
      ]),
      pocket("pocket-frontDeckRibRight-rightDeckRibInside-capTop", {
        x0: xFrontDeckRibRight,
        x1: xMiddleDeckRibLeft,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-frontDeckRibLeft-rightDeckRibInside-capTop",
        "pocket-middleDeckRibLeft-rightDeckRibOutside-capTop"
      ]),
      pocket("pocket-frontWall-leftRailInside-floor", {
        x0: xFrontWall,
        x1: xWellFront,
        y0: yLeftRailInside,
        y1: yLeftWebOutside,
        z0: zFloor,
        z1: zSocketSole
      }, [
        "pocket-frontSocketEnd-leftRailInside-floor",
        "pocket-frontWall-leftWebOutside-floor",
        "work-well"
      ]),
      pocket("pocket-frontWall-leftWebOutside-floor", {
        x0: xFrontWall,
        x1: xWellFront,
        y0: yLeftWebOutside,
        y1: yRightWebOutside,
        z0: zFloor,
        z1: zRoof
      }, [
        "pocket-frontSocketEnd-leftRailInside-floor",
        "coolant-front-access",
        "pocket-frontWall-leftRailInside-floor",
        "pocket-frontWall-rightWebOutside-floor",
        "work-well"
      ]),
      pocket("pocket-frontWall-rightWebOutside-floor", {
        x0: xFrontWall,
        x1: xWellFront,
        y0: yRightWebOutside,
        y1: yRightRailInside,
        z0: zFloor,
        z1: zSocketSole
      }, [
        "pocket-frontSocketEnd-leftRailInside-floor",
        "pocket-frontWall-leftWebOutside-floor",
        "work-well"
      ]),
      pocket("pocket-middleDeckRibLeft-leftCap-capTop", {
        x0: xMiddleDeckRibLeft,
        x1: xMiddleDeckRibRight,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-frontDeckRibRight-leftCap-capTop",
        "pocket-middleDeckRibRight-leftCap-capTop"
      ]),
      pocket("pocket-middleDeckRibLeft-rightDeckRibOutside-capTop", {
        x0: xMiddleDeckRibLeft,
        x1: xMiddleDeckRibRight,
        y0: yRightDeckRibOutside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "pocket-frontDeckRibRight-rightDeckRibInside-capTop",
        "pocket-middleDeckRibRight-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-middleDeckRibRight-leftCap-capTop", {
        x0: xMiddleDeckRibRight,
        x1: xRearDeckRibLeft,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-middleDeckRibLeft-leftCap-capTop",
        "pocket-rearDeckRibLeft-leftCap-capTop"
      ]),
      pocket("pocket-middleDeckRibRight-rightDeckRibInside-capTop", {
        x0: xMiddleDeckRibRight,
        x1: xRearDeckRibLeft,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-middleDeckRibLeft-rightDeckRibOutside-capTop",
        "pocket-rearDeckRibLeft-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-rearFootFront-leftWebInside-footRoof", {
        x0: xRearFootFront,
        x1: xMotorRibFront,
        y0: yLeftWebInside,
        y1: yRightWebInside,
        z0: zFootRoof,
        z1: zCapSole
      }, ["pocket-driveRibRear-leftWebInside-floor"]),
      pocket("pocket-rearSocketStart-leftWebInside-capTop", {
        x0: xRearSocketStart,
        x1: xRearWall,
        y0: yLeftWebInside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zSocketSole
      }, [
        "X-drive-channel",
        "pocket-rearSocketStart-leftWebOutside-capTop",
        "pocket-rearDeckRibRight-leftCap-capTop"
      ]),
      pocket("pocket-rearSocketStart-leftWebOutside-capTop", {
        x0: xRearSocketStart,
        x1: xRearWall,
        y0: yLeftWebOutside,
        y1: yLeftWebInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "pocket-rearSocketStart-leftWebInside-capTop",
        "pocket-rearDeckRibRight-leftCap-capTop"
      ]),
      pocket("pocket-rearSocketStart-rightDeckRibInside-capTop", {
        x0: xRearSocketStart,
        x1: xRearWall,
        y0: yRightDeckRibInside,
        y1: yRightWebInside,
        z0: zCapTop,
        z1: zSocketSole
      }, [
        "X-drive-channel",
        "pocket-rearSocketStart-rightWebInside-capTop",
        "pocket-rearDeckRibRight-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-rearSocketStart-rightWebInside-capTop", {
        x0: xRearSocketStart,
        x1: xRearWall,
        y0: yRightWebInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "pocket-rearSocketStart-rightDeckRibInside-capTop",
        "pocket-rearDeckRibRight-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-rearDeckRibLeft-leftCap-capTop", {
        x0: xRearDeckRibLeft,
        x1: xRearDeckRibRight,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "pocket-middleDeckRibRight-leftCap-capTop",
        "pocket-rearDeckRibRight-leftCap-capTop"
      ]),
      pocket("pocket-rearDeckRibLeft-rightDeckRibInside-capTop", {
        x0: xRearDeckRibLeft,
        x1: xRearDeckRibRight,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-middleDeckRibRight-rightDeckRibInside-capTop",
        "pocket-rearDeckRibRight-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-rearDeckRibRight-leftCap-capTop", {
        x0: xRearDeckRibRight,
        x1: xRearSocketStart,
        y0: yLeftWebOutside,
        y1: yLeftDeckRibInside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-rearSocketStart-leftWebInside-capTop",
        "pocket-rearSocketStart-leftWebOutside-capTop",
        "pocket-rearDeckRibLeft-leftCap-capTop"
      ]),
      pocket("pocket-rearDeckRibRight-rightDeckRibInside-capTop", {
        x0: xRearDeckRibRight,
        x1: xRearSocketStart,
        y0: yRightDeckRibInside,
        y1: yRightWebOutside,
        z0: zCapTop,
        z1: zRoof
      }, [
        "X-drive-channel",
        "pocket-rearSocketStart-rightDeckRibInside-capTop",
        "pocket-rearSocketStart-rightWebInside-capTop",
        "pocket-rearDeckRibLeft-rightDeckRibInside-capTop"
      ]),
      pocket("pocket-tableFront-leftRailInside-floor", {
        x0: xTableFront,
        x1: xTableRear,
        y0: yLeftRailInside,
        y1: yLeftTable,
        z0: zFloor,
        z1: zWellFloor
      }, [
        "pocket-frontSocketEnd-leftRailInside-floor",
        "work-well"
      ]),
      pocket("pocket-tableFront-rightTable-floor", {
        x0: xTableFront,
        x1: xTableRear,
        y0: yRightTable,
        y1: yRightRailInside,
        z0: zFloor,
        z1: zWellFloor
      }, [
        "pocket-frontSocketEnd-leftRailInside-floor",
        "work-well"
      ])
    ];
  }

  static function pocket(id:String,
      span:PocketSpan,
      connections:Array<String>,
      soleOpening:Bool = false):CastingFeature return CastingFeaturePatterns.box(id,
    Lightening,
    [for (connection in connections) CastingPatterns.feature(connection)].concat(soleOpening
    ? [CastingPatterns.face("body.z-min")] : []),
    {
      width: span.x1 - span.x0,
      depth: span.y1 - span.y0,
      height: span.z1 - span.z0,
      x: (span.x0 + span.x1) / 2,
      y: (span.y0 + span.y1) / 2,
      z: span.z0
    });
}
