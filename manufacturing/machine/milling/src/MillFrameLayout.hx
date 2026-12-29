package materia.machine.milling;

/** Functional datums supplied by the machine using the frame, in millimetres.
 * Y rails run toward +Y; column rails run toward +Z on a face normal to -Y.
 */
typedef MillFrameInterfaces = {
  final yRailSpacing:Float;
  final yRailStart:Float;
  final yRailLength:Float;
  final columnFront:Float;
  final columnHeight:Float;
  final zRailSpacing:Float;
  final zRailStart:Float;
  final zRailLength:Float;
}

typedef MillFrameOptions = {
  ?yTravel:MillYTravel;
  ?baseWidth:Float;
  ?frontExtension:Float;
  ?footPockets:Bool;
  ?baseHeight:Float;
  ?columnWidth:Float;
  ?columnDepth:Float;
  ?columnFootWidth:Float;
  ?wall:Float;
  ?roof:Float;
  ?seatWidth:Float;
  ?insertThickness:Float;
  ?columnJointGapMm:Float;
  /** A Y screw trough down the base's centre, open at its front face, ending at `rearY`; no trough when absent. */
  ?yDriveTrough:{width:Float, depth:Float, rearY:Float};
}

/** Mill-specific layout, independent of a particular example and of enclosure size.
 * Dimensions are a design concept, not material/process or stiffness qualification.
 */
class MillFrameLayout {
  public static inline final COLUMN_FOOT_HEIGHT:Float = 150;
  public static inline final COLUMN_ACCESS_TOP:Float = 80;
  public final yTravel:MillYTravel;
  public final yRailSpacing:Float;
  public final yRailStart:Float;
  public final yRailLength:Float;
  public final columnFront:Float;
  public final columnHeight:Float;
  public final zRailSpacing:Float;
  public final zRailStart:Float;
  public final zRailLength:Float;
  public final baseWidth:Float;
  public final frontExtension:Float;
  public final footPockets:Bool;
  public final baseHeight:Float;
  public final columnWidth:Float;
  public final columnDepth:Float;
  public final columnFootWidth:Float;
  public final wall:Float;
  public final roof:Float;
  public final seatWidth:Float;
  public final insertThickness:Float;
  public final columnJointGapMm:Float;
  public final columnMountPlane:Float;
  public final front:Float;
  public final rear:Float;
  public final baseDepth:Float;
  public final baseCentreY:Float;
  public final columnCentreY:Float;
  public final railPlane:Float;
  public final yDriveTrough:Null<{width:Float, depth:Float, rearY:Float}>;

  public function new(interfaces:MillFrameInterfaces, ?options:MillFrameOptions) {
    if (interfaces == null) throw "Mill frame needs axis interfaces";
    if (options == null) options = {};
    yTravel = options.yTravel ?? MillYTravel();
    yRailSpacing = interfaces.yRailSpacing;
    yRailStart = interfaces.yRailStart;
    yRailLength = interfaces.yRailLength;
    columnFront = interfaces.columnFront;
    columnHeight = interfaces.columnHeight;
    zRailSpacing = interfaces.zRailSpacing;
    zRailStart = interfaces.zRailStart;
    zRailLength = interfaces.zRailLength;
    frontExtension = options.frontExtension ?? 0;
    footPockets = options.footPockets ?? false;
    baseWidth = options.baseWidth ?? 520;
    baseHeight = options.baseHeight ?? 220;
    columnWidth = options.columnWidth ?? 320;
    columnDepth = options.columnDepth ?? 260;
    columnFootWidth = options.columnFootWidth ?? columnWidth;
    wall = options.wall ?? 40;
    roof = options.roof ?? 60;
    seatWidth = options.seatWidth ?? 40;
    insertThickness = options.insertThickness ?? 20;
    columnJointGapMm = options.columnJointGapMm ?? 0;
    if (!Math.isFinite(columnFootWidth) || columnFootWidth < columnWidth
      || columnFootWidth > baseWidth - 2 * wall || (columnFootWidth > columnWidth && columnFootWidth
      < columnWidth + 3 * wall)) {
      throw "Column foot must retain material around its steel clamping stations";
    }
    for (value in [
      frontExtension,
      yRailSpacing,
      yRailStart,
      yRailLength,
      columnFront,
      columnHeight,
      zRailSpacing,
      zRailStart,
      zRailLength,
      baseWidth,
      baseHeight,
      columnWidth,
      columnDepth,
      wall,
      roof,
      seatWidth,
      insertThickness,
      columnJointGapMm
    ]) {
      if (!Math.isFinite(value)) throw "Mill frame dimensions must be finite";
    }
    for (value in [
      yRailSpacing,
      yRailLength,
      columnHeight,
      zRailSpacing,
      zRailLength,
      baseWidth,
      baseHeight,
      columnWidth,
      columnDepth,
      wall,
      roof,
      seatWidth,
      insertThickness
    ]) {
      if (value <= 0) throw "Mill frame dimensions must be positive";
    }
    if (frontExtension < 0 || (footPockets && (baseHeight < 180
      || wall < 40 || insertThickness >= 40)) || columnJointGapMm < 0 || columnJointGapMm >= insertThickness
      || insertThickness >= roof || roof >= baseHeight || 3 * wall >= columnWidth || 2 * roof + wall >= columnHeight
      || columnDepth <= 3 * roof || columnWidth > baseWidth - 2 * wall || yRailSpacing <= seatWidth
      || yRailSpacing + seatWidth + 2 * wall >= baseWidth || zRailSpacing + seatWidth >= columnWidth || zRailStart < 0
      || zRailStart + zRailLength > columnHeight || yRailStart + yRailLength > columnFront || columnFront - yRailStart
      <= 3 * wall) {
      throw "Mill frame interfaces leave no continuous walls, webs or insert support";
    }
    front = yRailStart - wall - frontExtension;
    // Finished rail seats share the casting top/face; stock belongs to the source inserts.
    rear = columnFront + columnDepth + wall;
    baseDepth = rear - front;
    baseCentreY = (front + rear) / 2;
    columnCentreY = columnFront + columnDepth / 2;
    railPlane = baseHeight;
    columnMountPlane = railPlane + columnJointGapMm;
    yDriveTrough = options.yDriveTrough;
    final trough = yDriveTrough;
    if (trough != null && (!(trough.width > 0) || !(trough.depth > 0) || trough.depth >= baseHeight - roof
      || trough.rearY <= front + wall || trough.rearY >= columnFront
      || trough.width + 2 * wall >= yRailSpacing - seatWidth)) {
      throw "Y drive trough must leave the base's floor, rail beams and column web";
    }
  }
}
