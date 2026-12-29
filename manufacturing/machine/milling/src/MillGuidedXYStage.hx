package materia.machine.milling;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.machine.assembly.AxisBuilder;
import materia.machine.component.ComponentValues;
import materia.machine.motion.LinearRail;
import materia.machine.motion.LinearRailBlock;
import materia.machine.standard.SocketHeadCapScrew;

typedef MillGuidedXYLayout = {
  var centreY:Float;
  var yRailSpacing:Float;
  var yRailStart:Float;
  var yRailPlane:Float;
  var yRail:LinearRail;
  var xRail:LinearRail;
  var block:LinearRailBlock;
  var xHalfTravel:Float;
  var yHalfTravel:Float;
  var xOvertravel:Float;
  var yOvertravel:Float;
  var xBlockSpan:Float;
  var yBlockSpan:Float;
  var xRailSpacing:Float;
  var saddleWidth:Float;
  var saddleDepth:Float;
  var saddleHeight:Float;
  var tableWidth:Float;
  var tableDepth:Float;
  var tableThickness:Float;
  var riserHeight:Float;
  var driveInterfaces:Bool;
  /** The speed and acceleration the X and Y controllers are set to; the motors' own limits when absent. */
  @:optional var axisMotion:Null<materia.machine.assembly.AxisBuilder.AxisMotion>;
}

/** Shared guided cross slide. Drive assemblies attach separately; absent drives
 * never acquire catalog ratings or implied qualification from the guide model.
 */
class MillGuidedXYStage extends AxisBuilder {
  public final saddle:MillCrossSaddle;
  public final table:MillCrossTable;
  public final guidedLayout:MillGuidedXYLayout;
  public function new(l:MillGuidedXYLayout) {
    super();
    guidedLayout = l;
    for (v in [
      l.saddleWidth,
      l.saddleDepth,
      l.saddleHeight,
      l.tableWidth,
      l.tableDepth,
      l.tableThickness,
      l.riserHeight,
      l.xHalfTravel,
      l.yHalfTravel,
      l.xRailSpacing,
      l.yRailSpacing,
      l.xBlockSpan,
      l.yBlockSpan
    ]) {
      if (!Math.isFinite(v) || v <= 0) throw "Cross slide dimensions must be finite and positive";
    }
    final g = l.block.spec;
    final xReach = l.xBlockSpan + g.blockLength / 2 + g.railEndMargin + l.xOvertravel;
    final yReach = l.yBlockSpan + g.blockLength / 2 + g.railEndMargin + l.yOvertravel;
    if (!Math.isFinite(l.xOvertravel) || !Math.isFinite(l.yOvertravel)
      || l.xOvertravel < 0 || l.yOvertravel < 0 || l.xRail.length / 2 < l.xHalfTravel + xReach - 1e-6
      || l.centreY - l.yHalfTravel - yReach < l.yRailStart - 1e-6 || l.centreY + l.yHalfTravel + yReach
      > l.yRailStart + l.yRail.length + 1e-6) {
      throw "Cross-slide rails cannot retain guide support through overtravel";
    }
    for (rail in [l.xRail, l.yRail]) {
      if (rail.spec.railWidth != g.railWidth
        || rail.spec.railHeight != g.railHeight) {
        throw "Cross-slide guide blocks must match both rails";
      }
    }
    final saddleBottom = l.yRailPlane + g.blockHeight;
    final xRailPlane = saddleBottom + l.saddleHeight;
    final tableBottom = xRailPlane + g.blockHeight + l.riserHeight;
    function horizontal(x:Float, y:Float, z:Float, alongX:Bool):AssemblyFrame return alongX
      ? AxisBuilder.orient(x,
      y,
      z,
      [0, 0, 1],
      [1, 0, 0]) : AxisBuilder.orient(x,
      y,
      z,
      [0, 0, 1],
      [0, 1, 0]);
    final mountingSize = g.blockMountThread;
    final screw = SocketHeadCapScrew.metric(mountingSize, 16);
    final clearance = screw.clearanceDiameter();
    saddle = MillCrossSaddle(ComponentValues().setNumber("width", l.saddleWidth).setNumber("depth",
      l.saddleDepth).setNumber("height",
      l.saddleHeight).setNumber("bore",
      l.driveInterfaces ? 58 : 0).setNumber("boreZ",
      0).setBoolean("ribbed",
      true).setBoolean("blockAccess",
      true).setBoolean("motorPocket",
      l.driveInterfaces).setBoolean("nutBoss",
      l.driveInterfaces).setBoolean("nutServiceAccess",
      l.driveInterfaces).setNumber("crossRailSpacing",
      l.xRailSpacing).setNumber("crossRailLength",
      l.xRail.length).setNumber("crossRailWidth",
      g.railWidth).setNumber("guideSpacing",
      l.yRailSpacing).setNumber("blockSpan",
      l.yBlockSpan).setNumber("blockHolePitchB",
      g.blockHoleSpacingAlong).setNumber("blockHolePitchC",
      g.blockHoleSpacingAcross).setNumber("blockClearance",
      clearance));
    table = MillCrossTable(l.tableDepth,
      l.xRailSpacing,
      l.tableWidth,
      l.tableThickness,
      l.riserHeight,
      l.driveInterfaces ? 34 : Math.max(34, g.blockHoleSpacingAcross + 24),
      l.driveInterfaces);
    group("Y axis");
    final yp:Array<AssemblyFrame> = [];
    final xp:Array<AssemblyFrame> = [];
    for (placed in MillRailPlacement.y(l)) {
      if (placed.memberId == "railYLeft") place(placed.memberId, placed.rail, placed.pose);
      else attach(placed.memberId, placed.rail, placed.pose, "railYLeft");
    }
    for (side in [-1, 1]) {
      for (span in [-l.yBlockSpan, l.yBlockSpan]) {
        yp.push(horizontal(side * l.yRailSpacing / 2,
          l.centreY + span,
          l.yRailPlane + g.railHeight,
          false));
      }
    }
    slide({id: "y", lower: -l.yHalfTravel, upper: l.yHalfTravel, initial: 0, motion: l.axisMotion},
      "railYLeft",
      "blockY0",
      l.block,
      yp[0],
      {x: 0, y: -1, z: 0},
      {additionalBlockPoses: yp.slice(1), overtravelLimit: l.yOvertravel});
    attach("saddle", saddle, F.translation(0, l.centreY, saddleBottom), "blockY0");
    for (i in 1...4) attach('blockY$i', l.block, yp[i], "saddle");
    // 12 mm retained sole, with one nominal diameter of thread engagement.
    final boltLength = MillCrossSaddle.BLOCK_SEAT + screw.diameter;
    for (i in 0...4) {
      for (hole in 1...5) {
        final p = F.compose(yp[i], l.block.connector('mount$hole').frame);
        attach('blockYBolt$i-$hole',
          SocketHeadCapScrew.metric(mountingSize, boltLength),
          F.translation(p.x, p.y, saddleBottom + MillCrossSaddle.BLOCK_SEAT),
          "saddle");
      }
    }
    group("X axis");
    for (side in [-1, 1]) {
      attach(side < 0 ? "railXFront" : "railXRear",
        l.xRail,
        horizontal(-l.xRail.length / 2, l.centreY + side * l.xRailSpacing / 2, xRailPlane + g.railHeight, true),
        "saddle");
      for (span in [-l.xBlockSpan, l.xBlockSpan]) {
        xp.push(horizontal(span,
          l.centreY + side * l.xRailSpacing / 2,
          xRailPlane + g.railHeight,
          true));
      }
    }
    slide({id: "x", lower: -l.xHalfTravel, upper: l.xHalfTravel, initial: 0, motion: l.axisMotion},
      "railXFront",
      "blockX0",
      l.block,
      xp[0],
      {x: -1, y: 0, z: 0},
      {additionalBlockPoses: xp.slice(1), overtravelLimit: l.xOvertravel});
    attach("table", table, F.translation(0, l.centreY, tableBottom), "blockX0");
    for (i in 1...4) attach('blockX$i', l.block, xp[i], "table");
    exposeConnector("table", "table", "top");
  }
}
