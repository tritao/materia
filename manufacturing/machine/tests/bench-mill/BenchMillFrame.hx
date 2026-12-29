import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;
import materia.casting.InsertSpec.InsertRole;
import materia.machine.assembly.MachineAssembly;
import materia.machine.component.ComponentValues;
import materia.machine.milling.MillFrame;
import materia.machine.milling.MillFrameLayout;
import materia.machine.milling.MillRailPlacement;
import materia.machine.milling.MillXYStageLayout;
import materia.machine.milling.MillZAxisLayout;
import materia.machine.structural.CastInsert;
import materia.machine.structural.CastingFeaturePatterns;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

/** Example-owned casting recipe and source construction. The library frame
 * consumes the authored foundations and keeps their machine-facing datums. */
class BenchMillFrame extends MillFrame {

  public static function create(layout:MillFrameLayout,
      ?zAxis:MillZAxisLayout,
      ?xyAxis:MillXYStageLayout,
      ?casting:MillCastingDetails):BenchMillFrame {
    final chosen = casting ?? MillCastingDetails();
    final sizing = MillCastingSizing.fitted(layout, chosen, zAxis, xyAxis);
    final source = MillCastingSource(layout, chosen, sizing, zAxis, xyAxis);
    return BenchMillFrame(layout, source, chosen, zAxis, xyAxis);
  }

  function new(layout:MillFrameLayout,
      source:MillCastingSource,
      public final casting:MillCastingDetails,
      zAxis:Null<MillZAxisLayout>,
      xyAxis:Null<MillXYStageLayout>) {
    super(layout, source.base, source.column, source, zAxis, xyAxis);
  }
}

/** Realizes the declared footprints, holes and pockets returned by sizing. */
private class MillCastingSource extends MachineAssembly {
  public final base:MineralFoundation;
  public final column:MineralFoundation;

  public function new(l:MillFrameLayout,
      details:MillCastingDetails,
      sizing:MillCastingSizing,
      ?zAxis:MillZAxisLayout,
      ?xyAxis:MillXYStageLayout) {
    super();
    final baseInserts = sizing.baseInserts;
    final columnInserts = sizing.columnInserts;
    final stripCentre = sizing.stripCentre;
    base = MineralFoundation(sizing.baseValues, baseInserts, null, null, liftingPoints(baseInserts));
    column = MineralFoundation(sizing.columnValues,
      columnInserts,
      "footLeftFront",
      sizing.columnPostCure,
      liftingPoints(columnInserts));
    group("Bed and column");
    if (l.footPockets) {
      for (sx in [-1, 1]) {
        for (sy in [-1, 1]) {
          final id = corner(sx, sy);
          base.withGroup(MineralFoundation.purposeGroup(InsertRole.LevelingSeat), () -> {
            base.addComponent('foot$id',
              materia.machine.structural.LevelingFoot.of(Plate(details.footPlateSide,
              details.footPlateSide,
              details.footPlateThickness,
              details.levelingClearanceDiameter)),
              F.translation(sx * (l.baseWidth / 2 - l.wall),
              (sy < 0 ? l.front + details.footEndSetback : l.rear - details.footEndSetback) - l.baseCentreY,
              details.footRoof - details.footPlateThickness));
          });
        }
      }
    }
    include("base", base, F.translation(0, l.baseCentreY, 0));
    if (l.footPockets) {
      for (sx in [-1, 1]) {
        for (sy in [-1, 1]) {
          final id = corner(sx, sy);
          addComponent('levelingFoot$id', materia.machine.structural.LevelingFoot.of(details.levelingFoot));
          addMate('leveling-foot-$id', "fixed", 'base/foot$id', "mount", 'levelingFoot$id', "mount");
          final thread = details.levelingThread;
          addComponent('footSupportNut$id',
            materia.machine.structural.LevelingFoot.of(Nut(Hexagon(details.footNutAcrossFlats),
            details.footSupportNutHeight,
            thread)));
          addMate('foot-support-$id', "fixed", 'base/foot$id', "mount", 'footSupportNut$id', "top");
          addComponent('footLockNut$id',
            materia.machine.structural.LevelingFoot.of(Nut(Hexagon(details.footNutAcrossFlats),
            details.footLockNutHeight,
            thread)));
          addMate('foot-lock-$id', "fixed", 'footSupportNut$id', "mount", 'footLockNut$id', "top");
        }
      }
    }

    for (side in ["Left", "Right"]) {
      final id = 'railZ$side';
      final top = F.axial(0, 0, l.insertThickness);
      column.addMemberConnector(id,
        "railSeat",
        F.compose(F.translation(0, l.zRailStart + l.zRailLength / 2 - stripCentre, 0), top));
      if (zAxis != null) {
        for (end in ["Lower", "Upper"]) {
          final centre = end
            == "Lower" ? details.zBearingAnchorOffset : l.zRailStart + l.zRailLength + details.zBearingAnchorOffset;
          final region = F.translation(0, centre - stripCentre, 0);
          column.addMemberConnector(id, 'bearing$end', region);
          column.addMemberConnector(id, 'bearing${end}Face', F.compose(region, top));
        }
      }
    }
    include("column", column, F.translation(0, l.columnCentreY, l.columnMountPlane));
    // Mating frames coincide; the physical finished faces oppose each other.
    final first = columnInserts.filter(row -> row.id == "footLeftFront")[0];
    final firstFixing = sourceHolePoint(first, "fixing");
    addMemberConnector("column/footLeftFront",
      "baseSeat",
      F.compose(F.inverse(first.pose), F.axial(firstFixing.x, firstFixing.y, -l.columnJointGapMm)));
    addMate("column-on-base", "fixed", "base/columnLeftFront", "top", "column/footLeftFront", "baseSeat");
    for (sx in [-1, 1]) {
      for (sy in [-1, 1]) {
        final id = corner(sx, sy);
        final anchor = columnInserts.filter(row -> row.id == 'foot$id')[0];
        final bolt = 'columnBolt$id';
        final fixing = sourceHolePoint(anchor, "fixing", true);
        addComponent(bolt,
          materia.machine.standard.SocketHeadCapScrew.metric(details.columnAnchorThread.thread.designation,
          details.columnBoltLengthIncrement
          * Math.ceil((l.insertThickness + l.columnJointGapMm
          + materia.machine.design.ThreadedHolePolicy.resolve(details.columnAnchorThread.thread,
          C45Bright).minEngagement) / details.columnBoltLengthIncrement),
          materia.machine.standard.PropertyClass.Steel88));
        addMemberConnector('column/foot$id',
          "boltSeat",
          F.compose(F.inverse(anchor.pose), F.translation(fixing.x, fixing.y, fixing.z)));
        addMemberConnector(bolt, "seat", F.identity());
        addMate('column-clamp-$id', "fixed", 'column/foot$id', "boltSeat", bolt, "seat");
      }
    }
    if (l.columnJointGapMm > 0) {
      final joint:materia.casting.FoundationJoint = {
        id: "base-column",
        lowerBody: "base/casting",
        upperBody: "column/casting",
        route: Grouted,
        gapMm: l.columnJointGapMm,
        gapToleranceMm: 0.1,
        seats: [],
        jacks: [],
        anchors: [],
        cureBeforeTorque: true
      };
      for (sx in [-1, 1]) {
        for (sy in [-1, 1]) {
          final id = corner(sx, sy);
          final lower = "base/column" + id;
          final upper = "column/foot" + id;
          joint.seats.push({
            id: id,
            lower: {member: lower, feature: "joint-seat"},
            upper: {member: upper, feature: "joint-seat"}
          });
          joint.anchors.push({
            id: id,
            screw: "columnBolt" + id,
            target: {member: lower, feature: "fixing"},
            through: [{member: upper, feature: "fixing"}]
          });
          if (sx > 0 && sy > 0) continue;
          final row = columnInserts.filter(row -> row.id == "foot" + id)[0];
          final hole = row.part.insertSpec().holes.filter(hole -> hole.id == "jack")[0];
          final point = F.transformPoint(row.pose, hole.frame.x, hole.frame.y, hole.frame.z);
          final length = details.columnBoltLengthIncrement
            * Math.ceil((l.insertThickness + l.columnJointGapMm) / details.columnBoltLengthIncrement);
          final screw = "columnJack" + id;
          addComponent(screw,
            materia.machine.standard.SocketSetScrew.forThread(details.jointJackThread.thread.mating(), length),
            F.translation(point.x, l.columnCentreY + point.y, l.railPlane + length));
          addMemberConnector(upper,
            "jackSeat",
            F.compose(F.inverse(row.pose), F.translation(point.x, point.y, length - l.columnJointGapMm)));
          addMemberConnector(screw, "nominalSeat", F.identity());
          addMate("column-jack-" + id, "fixed", upper, "jackSeat", screw, "nominalSeat");
          joint.jacks.push({
            id: id,
            screw: screw,
            receiver: {member: upper, feature: "jack"},
            bearing: {member: lower, feature: "joint-seat"}
          });
        }
      }
      addDesignRequirement(materia.machine.design.DesignRequirement.FoundationConnection("base-column-joint", joint));
    }
    exposeConnector("mount", "base/casting", "mount");
    for (id in ["railYLeft", "railYRight"]) exposeConnector(id, 'base/$id', "top");
    for (id in ["railZLeft", "railZRight"]) exposeConnector(id, 'column/$id', "railSeat");
    for (sx in [-1, 1]) {
      for (sy in [-1, 1]) {
        exposeConnector('foot${corner(sx, sy)}',
          'base/foot${corner(sx, sy)}',
          "top");
      }
    }
  }

  public static function liftingPoints(rows:Array<CastInsertPlacement>):Array<materia.casting.CastingLiftingPoint> return [for (row in rows)
    if (row.part.parameterToken("role") == InsertRole.LiftingMount) {
      id: row.id, insertId: row.id, holeId: "fixing"
    }];

  static function sourceHolePoint(insert:CastInsertPlacement, id:String, exit:Bool = false):{
    x:Float,
    y:Float,
    z:Float
  } {
    final holes = insert.part.insertSpec().holes.filter(hole -> hole.id == id);
    if (holes.length != 1) throw "Expected one source hole: " + insert.id + "/" + id;
    final hole = holes[0];
    if (exit && hole.extent != materia.casting.InsertHole.HoleExtent.Through) {
      throw "Clamping head requires a through-hole exit: " + insert.id + "/" + id;
    }
    return F.transformPoint(F.compose(insert.pose, hole.frame), 0, 0, exit ? hole.depth : 0);
  }

  static function corner(x:Int, y:Int):String return (x < 0 ? "Left" : "Right") + (y < 0 ? "Front" : "Rear");
}

private typedef CastInsertSpec = {
  var id:String;
  var width:Float;
  var depth:Float;
  var thickness:Float;
  var role:InsertRole;
  var label:String;
  var openings:Array<CastingOpening>;
  var pose:materia.assembly.AssemblyRecord.AssemblyFrame;
  var ?finishingStock:Float;
}

/** One structural sizing pass, before constructing the source foundations.
 * Searches resolve design dimensions here; workshop evidence is never assumed. */
private class MillCastingSizing {
  public final baseValues:ComponentValues;
  public final baseInserts:Array<CastInsertPlacement>;
  public final columnValues:ComponentValues;
  public final columnInserts:Array<CastInsertPlacement>;
  public final stripCentre:Float;
  public final columnPostCure:Array<materia.machine.structural.MineralFoundation.PostCureInsertPlacement>;

  /** The sizing for the smallest of the anchor rule's thread diameters that fits the source. */
  public static function fitted(layout:MillFrameLayout,
      details:MillCastingDetails,
      ?zAxis:MillZAxisLayout,
      ?xyAxis:MillXYStageLayout):MillCastingSizing {
    final sizes = details.anchorRule.allowedNominalDiametersMm.copy();
    final failures:Array<String> = [];
    std.Comparison.sort(sizes);
    for (size in sizes) {
      try {
        return MillCastingSizing(layout, details, zAxis, xyAxis, size);
      } catch (error:Exception) {
        if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
        failures.push('$size' + " mm: " + '$error');
      }
    }
    throw "No declared common mill anchor thread fits the source: " + failures.join("; ");
  }

  public function new(layout:MillFrameLayout,
      details:MillCastingDetails,
      ?zAxis:MillZAxisLayout,
      ?xyAxis:MillXYStageLayout,
      sharedDiameter:Float) {
    final baseRule = materia.machine.structural.FoundationSizing.singleThreadRule(details.anchorRule, sharedDiameter);
    final anchorRule:materia.casting.InsertAnchorage.InsertAnchorPatternRule = {
      id: baseRule.id,
      demandFactor: baseRule.demandFactor,
      maximumCount: baseRule.maximumCount,
      liftingLoadPaths: baseRule.liftingLoadPaths,
      gravityMps2: baseRule.gravityMps2,
      minimumCount: baseRule.minimumCount,
      maximumPitchInShortWidths: baseRule.maximumPitchInShortWidths,
      embedmentDiameters: baseRule.embedmentDiameters,
      coverDiameters: Math.max(baseRule.coverDiameters,
        CastingShopRecipe.minimumSteelCoverMm() / sharedDiameter),
      spacingDiameters: baseRule.spacingDiameters,
      screwLengthsMm: baseRule.screwLengthsMm,
      allowedNominalDiametersMm: baseRule.allowedNominalDiametersMm
    };
    if (layout == null) throw "Mill frame needs a layout";
    if (zAxis != null && zAxis.frame != layout) throw "Frame and Z datums must share one layout";
    if (xyAxis != null && xyAxis.frame != layout) throw "Frame and XY datums must share one layout";
    final l = layout;
    final baseVoids:Array<CastingFeature> = [];
    var baseInserts:Array<CastInsertPlacement> = [];
    final pocketFront = l.front + (l.footPockets ? details.undersidePocketSetback : l.wall);
    final pocketRear = l.columnFront - l.wall;
    final pocketLength = (pocketRear - pocketFront - l.wall) / 2;
    // Six authored pockets leave the two full-height rail beams in place.
    // Their walls are explicit source stations, not subtraction fragments.
    final pockets = [
      {name: "left", low: -l.baseWidth / 2 + l.wall, high: -(l.yRailSpacing + l.seatWidth) / 2},
      {name: "centre", low: -(l.yRailSpacing - l.seatWidth) / 2, high: (l.yRailSpacing - l.seatWidth) / 2},
      {name: "right", low: (l.yRailSpacing + l.seatWidth) / 2, high: l.baseWidth / 2 - l.wall}
    ];
    final trough = l.yDriveTrough;
    for (row in 0...2) {
      for (pocket in pockets) {
        if (trough != null && pocket.name == "centre") continue;
        baseVoids.push(CastingFeaturePatterns.underside('underside-row-$row-${pocket.name}',
          pocket.high - pocket.low,
          pocketLength,
          l.baseHeight - l.roof,
          (pocket.low + pocket.high) / 2,
          pocketFront + pocketLength / 2 + row * (pocketLength + l.wall) - l.baseCentreY));
      }
    }
    if (trough != null) {
      baseVoids.push(CastingFeaturePatterns.box("y-drive-trough",
        ServiceOpening,
        [CastingPatterns.face("body.y-min"), CastingPatterns.face("body.z-max")],
        {
          width: trough.width,
          depth: trough.rearY - l.front,
          height: trough.depth,
          x: 0,
          y: (l.front + trough.rearY) / 2 - l.baseCentreY,
          z: l.baseHeight - trough.depth
        }));
    }
    if (xyAxis != null) {
      for (side in [-1, 1]) {
        final shoulderOuter = (l.yRailSpacing + l.seatWidth) / 2 + details.shoulderClearance;
        final width = l.baseWidth / 2 - shoulderOuter;
        baseVoids.push(CastingFeaturePatterns.box('guide-shoulder-outside-$side',
          InterfaceRecess,
          [CastingPatterns.face(side < 0 ? "body.x-min" : "body.x-max"), CastingPatterns.face("body.z-max")],
          {
            width: width,
            depth: l.yRailLength,
            height: details.shoulderDepth,
            x: side * (shoulderOuter + width / 2),
            y: l.yRailStart + l.yRailLength / 2 - l.baseCentreY,
            z: l.baseHeight - details.shoulderDepth
          }));
      }
    }
    if (xyAxis != null) {
      final start = xyAxis.yFloatingY + xyAxis.yFloatingDepth / 2 + xyAxis.clearance;
      final end = l.yRailStart + l.yRailLength;
      baseVoids.push(CastingFeaturePatterns.box("between-y-shoulders",
        InterfaceRecess,
        [CastingPatterns.face("body.z-max"), CastingPatterns.feature("front-y-bearing-seat")],
        {
          width: l.yRailSpacing - l.seatWidth - 2 * details.shoulderClearance,
          depth: end - start,
          height: details.shoulderDepth,
          x: 0,
          y: (start + end) / 2 - l.baseCentreY,
          z: l.baseHeight - details.shoulderDepth
        }));
    }
    for (side in [-1, 1]) {
      baseInserts.push(insert({
        id: side < 0 ? "railYLeft" : "railYRight",
        width: l.seatWidth,
        depth: l.yRailLength,
        thickness: l.insertThickness,
        role: GuideSeat,
        label: "Y guide seat",
        openings: [CastingPatterns.face("body.z-max")],
        pose: F.translation(side * l.yRailSpacing / 2,
          l.yRailStart + l.yRailLength / 2 - l.baseCentreY,
          l.railPlane - l.insertThickness),
        finishingStock: details.precisionFinishingStockMm
      }));
    }
    if (xyAxis != null) {
      for (end in ["Fixed", "Floating"]) {
        final fixed = end == "Fixed";
        final y = fixed ? xyAxis.yFixedY : xyAxis.yFloatingY;
        // The floating seat meets the existing recess end faces. Its finished
        // plane and every mounting/fixture hole keep their source frame.
        final seatDepth = fixed ? xyAxis.yFixedDepth : xyAxis.yFloatingDepth + 2 * xyAxis.clearance;
        baseInserts.push(insert({
          id: 'driveY$end',
          width: details.driveBearingSeatWidth,
          depth: seatDepth,
          thickness: l.insertThickness,
          role: BearingSeat,
          label: "Y drive bearing seat",
          openings: [CastingPatterns.feature(fixed ? "rear-y-drive-seat" : "front-y-bearing-seat")],
          pose: F.translation(0, y - l.baseCentreY, xyAxis.yMountPlane - l.insertThickness),
          finishingStock: details.precisionFinishingStockMm
        }));
      }
    }
    if (xyAxis != null) {
      final a = xyAxis;
      final bayFront = a.yFixedY - a.yFixedDepth / 2 - a.clearance;
      // Only shallow bearing/motor-foot recesses remain in the base.
      // The recess runs out to the base's rear edge: the Y motor withdraws along it, and its round body would otherwise meet the
      // 220 mm apron behind the column by 2 mm (the service sweep's y-servo finding).
      baseVoids.push(CastingFeaturePatterns.box("rear-y-drive-seat",
        InterfaceRecess,
        [CastingPatterns.face("body.z-max"), CastingPatterns.face("body.y-max")],
        {
          width: a.yBayWidth,
          depth: l.rear - bayFront,
          height: l.baseHeight - a.yMountPlane,
          x: 0,
          y: (bayFront + l.rear) / 2 - l.baseCentreY,
          z: a.yMountPlane
        }));
      baseVoids.push(CastingFeaturePatterns.box("front-y-bearing-seat",
        InterfaceRecess,
        [CastingPatterns.face("body.z-max"), CastingPatterns.feature("between-y-shoulders")],
        {
          width: details.frontBearingSeatWidth,
          depth: a.yFloatingDepth + 2 * a.clearance,
          height: l.baseHeight - a.yMountPlane,
          x: 0,
          y: a.yFloatingY - l.baseCentreY,
          z: a.yMountPlane
        }));
    }

    // Four independent steel pairs provide a broad column mounting interface.
    var clampX = l.columnWidth / 2 - l.wall;
    if (l.columnFootWidth > l.columnWidth) clampX = (l.columnWidth + l.columnFootWidth) / 4;
    var footWidth = Math.max(l.wall,
      details.minimumClearancePadSide(details.columnAnchorThread.clearanceDiameter, details.columnAnchorThickness));
    final rearJointY = l.columnCentreY + l.columnDepth / 2 - l.roof - l.baseCentreY;
    // Keep a rear lifting blank beyond the joint steel, with full edge cover
    // and separate-steel spacing, without moving a clamp or jacking datum.
    final footDepth = 2 * (l.baseDepth / 2 - CastingShopRecipe.minimumSteelCoverMm()
      - details.liftingPlateWidthMm - CastingShopRecipe.minimumSteelSpacingMm() - rearJointY);
    if (footDepth <= 0) throw "No rear lifting land remains beside the column joint";
    final padPrototype =
      CastInsert(CastInsert.precastHoles(CastInsert.boxValues(footWidth, footDepth, details.columnAnchorThickness),
      InsertHoles.tappedBlind(details.columnAnchorThread, details.columnAnchorThickness)).setToken("role",
      InsertRole.ColumnMount).setToken("label",
      "column mounting anchor"));
    final maximumPadWidth = l.columnFootWidth - 2 * clampX;
    footWidth = materia.machine.structural.FoundationSizing.anchorPadWidth("column-joint-pad",
      padPrototype,
      {
        minimum: footWidth,
        maximum: maximumPadWidth,
        increment: details.columnBoltLengthIncrement,
        depth: footDepth,
        height: details.columnAnchorThickness
      },
      anchorRule);
    for (sx in [-1, 1]) {
      for (sy in [-1, 1]) {
        final id = corner(sx, sy);
        final x = sx * clampX;
        final y = l.columnCentreY + sy * (l.columnDepth / 2 - l.roof);
        baseInserts.push({
          id: 'column$id',
          purpose: InsertRole.ColumnMount,
          openings: [CastingPatterns.face("body.z-max")],
          part: jointSeat(CastInsert(CastInsert.precastHoles(CastInsert.boxValues(footWidth, footDepth,
            details.columnAnchorThickness),
            InsertHoles.tappedBlind(details.columnAnchorThread, details.columnAnchorThickness)).setToken("role",
            InsertRole.ColumnMount).setToken("label",
            "column mounting anchor").setToken("partId", "MILL-column" + id)),
            details.columnAnchorThickness),
          pose: F.translation(x, y - l.baseCentreY, l.railPlane - details.columnAnchorThickness)
        });
        if (l.footPockets) {
          final fx = sx * (l.baseWidth / 2 - l.wall);
          final fy = (sy < 0 ? l.front + details.footEndSetback : l.rear - details.footEndSetback) - l.baseCentreY;
          final foot = CastingFeaturePatterns.foot({access: 'foot-access-$id', stem: 'foot-stem-$id'},
            {
              x: fx,
              y: fy,
              edge: sx * l.baseWidth / 2,
              alongX: true,
              accessWidth: 2 * l.wall,
              accessDepth: details.footAccessDepth,
              floor: details.footAccessFloor,
              roof: details.footRoof,
              stemSize: details.footStemSize
            },
            {
              access: [CastingPatterns.face(sx < 0 ? "body.x-min" : "body.x-max")],
              stem: [CastingPatterns.face("body.z-min")]
            });
          for (feature in foot) baseVoids.push(feature);
        } else {
          baseInserts.push(insert({
            id: 'foot$id',
            width: l.wall,
            depth: l.wall,
            thickness: l.insertThickness,
            role: LevelingSeat,
            label: "foundation foot seat",
            openings: [
              CastingPatterns.face("body.z-min"),
              CastingPatterns.face(sx < 0 ? "body.x-min" : "body.x-max"),
              CastingPatterns.face(sy < 0 ? "body.y-min" : "body.y-max")
            ],
            pose: down(sx * (l.baseWidth / 2 - l.wall / 2),
              (sy < 0 ? l.front + l.wall / 2 : l.rear - l.wall / 2) - l.baseCentreY,
              l.insertThickness)
          }));
        }
      }
    }
    if (xyAxis != null) {
      baseInserts = mountRails(baseInserts,
        MillRailPlacement.y(xyAxis.guided()),
        F.translation(0, l.baseCentreY, 0),
        "xyStage",
        details);
    }
    baseInserts = baseInserts.concat(MillLiftingPattern.placements(body(l.baseWidth, l.baseDepth, l.baseHeight,
      baseVoids, "bench-mill-base"),
      baseInserts,
      details,
      {width: l.baseWidth, depth: l.baseDepth},
      anchorRule,
      "MILL-BASE"));
    baseInserts = materia.machine.structural.FoundationSizing.anchors(baseInserts,
      anchorRule,
      body(l.baseWidth, l.baseDepth, l.baseHeight, baseVoids, "bench-mill-base"),
      false,
      MillCastingSource.liftingPoints(baseInserts));
    this.baseValues = body(l.baseWidth, l.baseDepth, l.baseHeight, baseVoids, "bench-mill-base");
    this.baseInserts = baseInserts;

    final columnVoids:Array<CastingFeature> = [];
    var columnInserts:Array<CastInsertPlacement> = [];
    final frontWeb = zAxis == null ? l.roof : Math.max(l.roof,
      zAxis.channelBack + l.wall - (l.columnCentreY - l.columnDepth / 2));
    if (zAxis != null) {
      final channelFront = l.columnCentreY - l.columnDepth / 2;
      columnVoids.push(CastingFeaturePatterns.box("z-drive-channel",
        ServiceOpening,
        [CastingPatterns.face("body.y-min"), CastingPatterns.face("body.z-max"),
        CastingPatterns.face("body.z-min")].concat(xyAxis == null ? [] : [CastingPatterns.feature("rear-y-motor-bay")]),
        {
          width: zAxis.channelWidth,
          depth: zAxis.channelBack - channelFront,
          height: l.columnHeight,
          x: 0,
          y: (channelFront + zAxis.channelBack) / 2 - l.columnCentreY,
          z: 0
        }));
    }
    if (xyAxis != null) {
      final a = xyAxis;
      var bayFront = a.yFixedY - a.yFixedDepth / 2 - a.clearance;
      if (zAxis != null) bayFront = Math.min(bayFront, zAxis.channelBack);
      if (a.supplierY && zAxis == null) {
        // The shorter selected motor moves the bracket rearward. Keep a real
        // shaft passage through the web separating the Z channel and rear bay.
        final tunnelFront = l.columnFront;
        final tunnelBack = bayFront;
        final shaftOpenings = [CastingPatterns.face("body.y-min"), CastingPatterns.feature("rear-y-motor-bay")];
        columnVoids.push(CastingFeaturePatterns.box("selected-y-shaft-passage",
          ServiceOpening,
          shaftOpenings,
          {
            width: details.selectedShaftClearance,
            depth: tunnelBack - tunnelFront,
            height: details.selectedShaftClearance,
            x: 0,
            y: (tunnelFront + tunnelBack) / 2 - l.columnCentreY,
            z: a.yScrewZ - l.columnMountPlane - details.selectedShaftClearance / 2
          }));
      }
      var rearBay = CastingFeaturePatterns.box("rear-y-motor-bay",
        ServiceOpening,
        [CastingPatterns.face("body.y-max"),
        CastingPatterns.face("body.z-min")].concat(zAxis == null ? [] : [CastingPatterns.feature("z-drive-channel")]),
        {
          width: a.yBayWidth,
          depth: a.yServiceRear + details.rearBayDesignClearance - bayFront,
          height: a.yBayTop - l.columnMountPlane,
          x: 0,
          y: (bayFront + a.yServiceRear + details.rearBayDesignClearance) / 2 - l.columnCentreY,
          z: 0
        });
      if (zAxis != null && zAxis.channelBack > bayFront) {
        // Directly author the rear span and two cheeks beside the channel.
        // Their disjoint union is the original motor bay minus the channel.
        final half = a.yBayWidth / 2;
        final notch = zAxis.channelWidth / 2;
        final front = bayFront - l.columnCentreY;
        final back = a.yServiceRear + details.rearBayDesignClearance - l.columnCentreY;
        final notchBack = zAxis.channelBack - l.columnCentreY;
        if (notch >= half || notchBack >= back) throw "Z channel must leave the declared rear motor bay connected";
        rearBay = CastingFeaturePatterns.box("rear-y-motor-bay",
          ServiceOpening,
          [CastingPatterns.face("body.y-max"), CastingPatterns.face("body.z-min")],
          {
            width: a.yBayWidth,
            depth: back - notchBack,
            height: a.yBayTop - l.columnMountPlane,
            x: 0,
            y: (notchBack + back) / 2,
            z: 0
          });
        for (side in [-1, 1]) {
          columnVoids.push(CastingFeaturePatterns.box("rear-y-motor-cheek-" + (side < 0 ? "left" : "right"),
            ServiceOpening,
            [
              CastingPatterns.face("body.z-min"),
              CastingPatterns.feature("rear-y-motor-bay"),
              CastingPatterns.feature("z-drive-channel")
            ],
            {
              width: half - notch,
              depth: notchBack - front,
              height: a.yBayTop - l.columnMountPlane,
              x: side * (half + notch) / 2,
              y: (front + notchBack) / 2,
              z: 0
            }));
        }
      }
      columnVoids.push(rearBay);

    }
    final chamberHeight = (l.columnHeight - 2 * l.roof - l.wall) / 2;
    // Rear-open chambers leave a thick front web, side walls, sole, top and
    // cross rib. This avoids prescribing inaccessible sealed internal cores.
    for (row in 0...2) {
      var start = l.roof + row * (chamberHeight + l.wall);
      final top = start + chamberHeight;
      if (row == 0) {
        start = Math.max(start, MillFrameLayout.COLUMN_ACCESS_TOP + l.roof);
        if (xyAxis != null) start = Math.max(start, xyAxis.yBayTop - l.columnMountPlane + l.roof);
      }
      if (top <= start || frontWeb >= l.columnDepth) throw "Column backing consumes rear chamber: rear-chamber-" + row;
      final chamberOpenings = [CastingPatterns.face("body.y-max")];
      columnVoids.push(CastingFeaturePatterns.box('rear-chamber-$row',
        Lightening,
        chamberOpenings,
        {
          width: l.columnWidth - 2 * l.wall,
          depth: l.columnDepth - frontWeb,
          height: top - start,
          x: 0,
          y: frontWeb / 2,
          z: start
        }));
    }

    // One physical strip per side carries the guide and both bearing-plate anchors.
    final stripStart = zAxis == null ? l.zRailStart : 0.0;
    final stripEnd = l.zRailStart + l.zRailLength + (zAxis == null ? 0 : details.zStripBearingExtension);
    final stripCentre = (stripStart + stripEnd) / 2;
    for (side in [-1, 1]) {
      columnInserts.push(insert({
        id: side < 0 ? "railZLeft" : "railZRight",
        width: l.seatWidth,
        depth: stripEnd - stripStart,
        thickness: l.insertThickness,
        role: GuideSeat,
        label: zAxis == null ? "Z guide seat" : "continuous Z guide and bearing mounting strip",
        openings: [CastingPatterns.face("body.y-min")].concat(stripEnd >= l.columnHeight
          ? [CastingPatterns.face("body.z-max")] : []).concat(stripStart == 0
          ? [CastingPatterns.face("body.z-min")] : []),
        pose: F.fromRotationMatrix(side * l.zRailSpacing / 2,
          -l.columnDepth / 2 + l.insertThickness,
          stripCentre,
          [1, 0, 0, 0, 0, -1, 0, 1, 0]),
        finishingStock: details.precisionFinishingStockMm
      }));
    }
    for (sx in [-1, 1]) {
      for (sy in [-1, 1]) {
        final id = "foot" + corner(sx, sy);
        var servicePose = down(sx * clampX, sy * (l.columnDepth / 2 - l.roof), l.insertThickness);
        var pose = down(sx * (l.columnFootWidth / 2 - details.columnSolePadWidthMm / 2),
          sy * (l.columnDepth / 2 - details.columnSolePadDepthMm / 2),
          l.insertThickness);
        if (sy > 0) {
          final turn = F.fromRotationMatrix(0, 0, 0, [-1, 0, 0, 0, -1, 0, 0, 0, 1]);
          pose = F.compose(pose, turn);
          servicePose = F.compose(servicePose, turn);
        }
        final offset = F.transformPoint(F.inverse(pose), servicePose.x, servicePose.y, servicePose.z);
        final part = solePad(id,
          details.columnSolePadWidthMm,
          details.columnSolePadDepthMm,
          l.insertThickness,
          details,
          offset.x,
          offset.y);
        columnInserts.push({
          id: id,
          purpose: InsertRole.ColumnMount,
          part: part,
          pose: pose,
          openings: [
            CastingPatterns.face("body.z-min"),
            CastingPatterns.face(sx < 0 ? "body.x-min" : "body.x-max"),
            CastingPatterns.face(sy < 0 ? "body.y-min" : "body.y-max")
          ]
        });
        final inner = clampX - details.columnBoltAccessHalfWidth;
        final outer = l.columnFootWidth / 2;
        columnVoids.push(CastingFeaturePatterns.box("bolt-access-" + id,
          ServiceOpening,
          [CastingPatterns.face(sx < 0 ? "body.x-min" : "body.x-max")],
          {
            width: outer - inner,
            depth: details.columnBoltAccessDepth,
            height: MillFrameLayout.COLUMN_ACCESS_TOP - l.insertThickness,
            x: sx * (inner + outer) / 2,
            y: servicePose.y,
            z: l.insertThickness
          }));
      }
    }

    // A wide source blank and two explicit side clearances form the step.
    // Extending the rounded cuts across their declared open faces leaves
    // only the two re-entrant radii on the finished casting.
    if (l.columnFootWidth > l.columnWidth) {
      for (side in [-1, 1]) {
        final radius = details.columnFootCornerRadiusMm;
        final width = (l.columnFootWidth - l.columnWidth) / 2 + radius;
        final height = l.columnHeight - MillFrameLayout.COLUMN_FOOT_HEIGHT + radius;
        final featureBase = CastingFeaturePatterns.box("column-step-clearance-" + (side < 0 ? "left" : "right"),
          Clearance,
          [
            CastingPatterns.face(side < 0 ? "body.x-min" : "body.x-max"),
            CastingPatterns.face("body.y-min"),
            CastingPatterns.face("body.y-max"),
            CastingPatterns.face("body.z-max")
          ],
          {width: width, depth: height, height: l.columnDepth});
        final feature:CastingFeature = {
          id: featureBase.id,
          kind: featureBase.kind,
          geometry: {
            solid: featureBase.geometry.solid,
            pose: F.fromRotationMatrix(side * (l.columnWidth + l.columnFootWidth + 2 * radius) / 4,
              l.columnDepth / 2,
              (MillFrameLayout.COLUMN_FOOT_HEIGHT + l.columnHeight + radius) / 2,
              [1, 0, 0, 0, 0, -1, 0, 1, 0])
          },
          openings: featureBase.openings,
          draft: featureBase.draft,
          cornerRadius: radius,
          owner: featureBase.owner,
          adjustable: featureBase.adjustable
        };
        columnVoids.push(feature);
      }
    }
    final columnValues = body(l.columnFootWidth, l.columnDepth, l.columnHeight, columnVoids, "bench-mill-column");
    final postCure:Array<materia.machine.structural.MineralFoundation.PostCureInsertPlacement> = [];
    final bonds:Array<materia.casting.PostCureBond> = [];
    if (xyAxis != null) {
      for (side in [-1, 1]) {
        for (upper in [false, true]) {
          final z = (upper ? xyAxis.yHatchUpperZ : xyAxis.yHatchLowerZ) - l.columnMountPlane;
          final id = "hatchRear" + (side < 0 ? "Left" : "Right") + (upper ? "Upper" : "Lower");
          final face = xyAxis.yServiceRear + details.hatchAnchorServiceFaceOffset - l.columnCentreY;
          final part = CastInsert(CastInsert.precastHoles(CastInsert.manufacturedValues(C45Bright).setToken("body",
            materia.casting.InsertSpec.InsertBodyCodec.encode(Primitive(Cylinder(details.hatchInsertDiameter,
            details.hatchAnchorThickness)))),
            InsertHoles.tappedBlind(details.hatchAnchorThread, details.hatchAnchorThickness)).setToken("role",
            InsertRole.HatchMount).setToken("label",
            "post-cure bonded hatch insert").setToken("finish",
            materia.casting.InsertSpec.InsertFinish.AsSupplied));
          final pose = F.fromRotationMatrix(side * details.hatchAnchorSideOffset,
            face - details.hatchAnchorThickness,
            z,
            [1, 0, 0, 0, 0, 1, 0, -1, 0]);
          postCure.push({id: id, purpose: InsertRole.HatchMount, part: part, pose: pose});
          final receiverBase = InsertHoles.records(InsertHoles.through(details.hatchReceiverDiameter,
            details.hatchReceiverDepth))[0];
          final receiver:materia.casting.InsertHole = {
            id: id + "-receiver",
            frame: F.fromRotationMatrix(side * details.hatchAnchorSideOffset,
              l.columnDepth / 2,
              z,
              [1, 0, 0, 0, 0, -1, 0, 1, 0]),
            diameter: receiverBase.diameter,
            depth: receiverBase.depth,
            extent: materia.casting.InsertHole.HoleExtent.Blind,
            thread: receiverBase.thread,
            tapDrill: receiverBase.tapDrill,
            threadDepth: receiverBase.threadDepth,
            clearanceDiameter: receiverBase.clearanceDiameter,
            counterbore: receiverBase.counterbore,
            relief: receiverBase.relief,
            limits: {
              policyId: "mill-hatch-bonded-receiver-v1",
              threaded: null,
              minWall: details.hatchReceiverDiameter * details.hatchReceiverWallDiameters,
              minBack: details.hatchReceiverDiameter * details.hatchReceiverBackDiameters,
              minClearance: details.hatchReceiverDiameter * details.hatchReceiverWallDiameters,
              overrides: []
            }
          };
          bonds.push({
            insertId: id,
            receiver: receiver,
            adhesive: materia.casting.CastingInput.CastingTextInput.Unresolved("Post-cure steel-to-compound bonding adhesive and coupon")
          });
        }
      }
    }
    columnValues.setToken("postCureBonds",
      materia.project.CanonicalJson.write(materia.casting.PostCureBond.PostCureBonds.records(bonds)));
    this.columnPostCure = postCure;
    if (zAxis != null) {
      columnInserts = mountRails(columnInserts,
        MillRailPlacement.z(zAxis),
        F.translation(0, l.columnCentreY, l.columnMountPlane),
        "zAxis",
        details);
    }
    columnInserts = columnInserts.concat(MillLiftingPattern.placements(columnValues,
      columnInserts,
      details,
      {width: l.columnWidth, depth: l.columnDepth},
      anchorRule,
      "MILL-COL"));
    columnInserts = materia.machine.structural.FoundationSizing.anchors(columnInserts,
      anchorRule,
      columnValues,
      false,
      MillCastingSource.liftingPoints(columnInserts));
    this.columnValues = columnValues;
    this.columnInserts = columnInserts;
    this.stripCentre = stripCentre;
  }

  static function corner(x:Int, y:Int):String return (x < 0 ? "Left" : "Right") + (y < 0 ? "Front" : "Rear");

  static function mountRails(rows:Array<CastInsertPlacement>,
      rails:Array<MillRailPlacement.MillPlacedRail>,
      bodyPose:materia.assembly.AssemblyRecord.AssemblyFrame,
      namespace:String,
      details:MillCastingDetails):Array<CastInsertPlacement> {
    final result = rows.copy();
    for (placed in rails) {
      final matches = [for (index in 0...result.length) if (result[index].id == placed.insertId) index];
      if (matches.length != 1) throw "Placed rail needs one source seat: " + placed.insertId;
      final index = matches[0];
      final row = result[index];
      final hole = placed.rail.mountingHole();
      final fingerprint = MillRailPlacement.fingerprint(placed.rail, placed.memberId);
      final toInsert = F.compose(F.inverse(F.compose(bodyPose, row.pose)), placed.pose);
      final part = materia.machine.structural.InsertMountPattern.derive(row.part,
        {
          component: placed.rail,
          path: namespace + "/" + placed.memberId,
          fingerprint: fingerprint,
          placement: toInsert,
          connectors: [for (connector in placed.rail.mountingConnectors()) connector.name]
        },
        {
          thread: placed.rail.mountingThread(),
          clearanceDiameter: hole?.diameter,
          clearanceReference: hole?.reference,
          permitted: details.permittedRailHoleRoutes,
          allocation: details.railHoleBudget
        });
      result[index] = {id: row.id, purpose: row.purpose, pose: row.pose, openings: row.openings, part: part};
    }
    return result;
  }

  static function down(x:Float,
      y:Float, z:Float):materia.assembly.AssemblyRecord.AssemblyFrame return F.fromRotationMatrix(x,
    y,
    z,
    [1, 0, 0, 0, -1, 0, 0, 0, -1]);

  static function solePad(id:String,
      width:Float,
      depth:Float,
      thickness:Float,
      details:MillCastingDetails,
      offsetX:Float = 0,
      offsetY:Float = 0):CastInsert {
    var holes = InsertHoles.records(InsertHoles.through(details.columnAnchorThread.clearanceDiameter, thickness));
    final fixtureBase = InsertHoles.records(InsertHoles.tappedBlind(details.jointFixtureThread, thickness))[0];
    final fixture:materia.casting.InsertHole = {
      id: "fixture",
      frame: F.withTranslation(fixtureBase.frame, fixtureBase.frame.x, -details.jointHolePitchMm, fixtureBase.frame.z),
      diameter: fixtureBase.diameter,
      depth: fixtureBase.depth,
      extent: fixtureBase.extent,
      thread: fixtureBase.thread,
      tapDrill: fixtureBase.tapDrill,
      threadDepth: fixtureBase.threadDepth,
      clearanceDiameter: fixtureBase.clearanceDiameter,
      counterbore: fixtureBase.counterbore,
      relief: fixtureBase.relief,
      limits: fixtureBase.limits
    };
    holes.push(fixture);
    final jackBase = InsertHoles.records(InsertHoles.tappedThrough(details.jointJackThread, thickness))[0];
    final jack:materia.casting.InsertHole = {
      id: "jack",
      frame: F.translation(0, details.jointHolePitchMm, 0),
      diameter: jackBase.diameter,
      depth: jackBase.depth,
      extent: jackBase.extent,
      thread: jackBase.thread,
      tapDrill: jackBase.tapDrill,
      threadDepth: jackBase.threadDepth,
      clearanceDiameter: jackBase.clearanceDiameter,
      counterbore: jackBase.counterbore,
      relief: jackBase.relief,
      limits: jackBase.limits
    };
    holes.push(jack);
    holes = [for (hole in holes) {
      id: hole.id,
      frame: F.compose(F.translation(offsetX, offsetY, 0), hole.frame),
      diameter: hole.diameter,
      depth: hole.depth,
      extent: hole.extent,
      thread: hole.thread,
      tapDrill: hole.tapDrill,
      threadDepth: hole.threadDepth,
      clearanceDiameter: hole.clearanceDiameter,
      counterbore: hole.counterbore,
      relief: hole.relief,
      limits: hole.limits
    }];
    return jointSeat(CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, depth, thickness),
      InsertHoles.fromNeutral(holes)).setToken("role",
      InsertRole.ColumnMount).setToken("label",
      "column sole clamping pad").setToken("partId", "MILL-" + id)),
      thickness,
      offsetX,
      offsetY);
  }

  static function jointSeat(part:CastInsert, height:Float, offsetX:Float = 0, offsetY:Float = 0):CastInsert {
    final requirement:materia.casting.InterfaceRequirement = {
      id: "joint-seat",
      geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(offsetX, offsetY, height)),
      route: materia.casting.InterfaceRequirement.InterfaceRoute.AsSupplied,
      allowanceMm: 0,
      finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("RM0 joint seat and metrology allocation"),
      permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.AsSupplied],
      positionToleranceMm: part.parameterNumber("positionTolerance"),
      datumReference: "primary",
      relationshipIds: []
    };
    return CastInsert(part.values().copy().setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied).setToken("interfaces",
      materia.project.CanonicalJson
      .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([requirement]))));
  }

  static function insert(spec:CastInsertSpec):CastInsertPlacement {
    final finishingStock = spec.finishingStock ?? 0.0;
    var part = CastInsert(CastInsert.boxValues(spec.width,
      spec.depth, spec.thickness + finishingStock).setToken("role", spec.role).setToken("label",
      spec.label).setToken("partId", "MILL-" + spec.id));
    if (finishingStock > 0) {
      final requirement:materia.casting.InterfaceRequirement = {
        id: "finished-seat",
        geometry: materia.casting.InterfaceRequirement.PrecisionGeometry.Plane(F.translation(0, 0, spec.thickness)),
        route: materia.casting.InterfaceRequirement.InterfaceRoute.Ground,
        allowanceMm: finishingStock,
        finishingProcessErrorMm: materia.casting.CastingInput.Unresolved("RM0 finishing-process error allocation"),
        permittedFinishes: [materia.casting.InterfaceRequirement.InterfaceFinish.Ground],
        positionToleranceMm: part.parameterNumber("positionTolerance"),
        datumReference: "primary",
        relationshipIds: []
      };
      part = CastInsert(part.values().copy().setToken("interfaces",
        materia.project.CanonicalJson
        .write(materia.casting.InterfaceRequirement.InterfaceRequirements.records([requirement]))));
    }
    return {id: spec.id, purpose: spec.role, part: part, pose: spec.pose, openings: spec.openings};
  }

  static function body(width:Float,
      depth:Float, height:Float, voids:Array<CastingFeature>, foundationId:String):ComponentValues {
    final scheme:materia.casting.FoundationDatumScheme = {
      id: foundationId + "-datums",
      foundationId: foundationId,
      primary: {id: "primary", reference: BodyFace("body.z-max"), frame: F.translation(0, 0, height)},
      secondary: {
        id: "secondary",
        reference: BodyFace("body.x-min"),
        frame: F.fromRotationMatrix(-width / 2, 0, 0, [0, 0, -1, 1, 0, 0, 0, -1, 0])
      },
      tertiary: {
        id: "tertiary",
        reference: BodyFace("body.y-min"),
        frame: F.fromRotationMatrix(0, -depth / 2, 0, [1, 0, 0, 0, 0, -1, 0, 1, 0])
      }
    };
    return ComponentValues().setNumber("width",
      width).setNumber("depth", depth).setNumber("height", height).setToken("features",
      CastingPatterns.encode(voids)).setToken("datumScheme",
      materia.project.CanonicalJson.write(materia.casting.FoundationDatumScheme.FoundationDatums.record(scheme)));
  }
}
