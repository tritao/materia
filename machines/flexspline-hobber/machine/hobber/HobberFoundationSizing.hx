package hobber;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertAnchorage.InsertAnchorSelection;
import materia.casting.InsertSpec.InsertRole;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.machine.structural.FoundationSizing;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

typedef HobberSizedFoundation = {
  var body:ComponentValues;
  var placements:Array<CastInsertPlacement>;
  var liftingPoints:Array<materia.casting.CastingLiftingPoint>;
}

/** Resolve source dimensions before realizing the final foundation. Hole limits
 * and demand are design rules; compound capacity remains a workshop input. */
class HobberFoundationSizing {
  static inline final LIFT_THREAD_MM = 12;
  static inline final LIFT_MAXIMUM_WIDTH_MM = 40;
  static inline final LIFT_DEPTH_MM = 100;
  static inline final LIFT_THICKNESS_MM = 30;
  static inline final LIFT_POINT_COUNT = 4;
  static inline final COLUMN_LIFT_PROPOSED_Y_MM = 60;

  @:processWide("bounded thread-safe process-wide memo cache")
  static final resolvedCache = materia.machine.cache.Memo<HobberSizedFoundation>("hobber-foundation-sizing", 16,
    value -> {
      body: value.body.copy(),
      placements: value.placements.copy(),
      liftingPoints: value.liftingPoints.copy()
    });

  public static function resolve(skeleton:HobberSkeleton, kind:String):HobberSizedFoundation {
    return resolvedCache.get(skeleton.key() + "|" + kind, () -> resolveUncached(skeleton, kind));
  }

  static function resolveUncached(skeleton:HobberSkeleton, kind:String):HobberSizedFoundation {
    final body = skeleton.foundationBodyValues(kind);
    final rows = HobberMountingHoles.derive(skeleton, kind, skeleton.foundationPlacements(kind));
    final rule = InsertAnchorSelection.sourceDemandRule("hobber-" + kind + "-source-anchors");
    final failures:Array<String> = [];
    for (size in rule.allowedNominalDiametersMm) {
      final base = FoundationSizing.singleThreadRule(rule, size);
      final single:materia.casting.InsertAnchorage.InsertAnchorPatternRule = {
        id: base.id,
        demandFactor: base.demandFactor,
        maximumCount: base.maximumCount,
        liftingLoadPaths: base.liftingLoadPaths,
        gravityMps2: base.gravityMps2,
        minimumCount: base.minimumCount,
        maximumPitchInShortWidths: base.maximumPitchInShortWidths,
        embedmentDiameters: base.embedmentDiameters,
        coverDiameters: Math.max(base.coverDiameters, MineralCastBed.SOURCE_STEEL_COVER_MM / size),
        spacingDiameters: base.spacingDiameters,
        screwLengthsMm: base.screwLengthsMm,
        allowedNominalDiametersMm: base.allowedNominalDiametersMm
      };
      try {
        final placed = kind == "column" ? columnLifting(skeleton, body, rows, single) : plinthLifting(skeleton,
          body, rows, single);
        // Catalogue sockets retain their retention while their real mass
        // remains in the complete lifting-demand assembly.
        final points:Array<materia.casting.CastingLiftingPoint> = kind == "column" ? [
          {id: "liftLeft", insertId: "liftLeft", holeId: "lifting-primary"},
          {id: "liftRight", insertId: "liftRight", holeId: "lifting-primary"},
          {id: "liftAdditional1", insertId: "liftRight", holeId: "lifting-secondary"},
          {id: "liftAdditional2", insertId: "liftLeft", holeId: "lifting-secondary"}
        ] : [for (id in [
          "liftLeft",
          "liftRight",
          "liftAdditional1",
          "liftAdditional2"
        ]) {
          id: id, insertId: id, holeId: "fixing"
        }];
        return {
          body: body,
          placements: FoundationSizing.anchors(placed, single, body, false, points),
          liftingPoints: points
        };
      } catch (error:Exception) {
        if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
        failures.push(size + " mm: " + '$error');
      }
    }
    throw "No common source anchor thread fits " + kind + ": " + failures.join("; ");
  }

  static function blank(width:Float, depth:Float):CastInsert {
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(LIFT_THREAD_MM).mating());
    return CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, depth, LIFT_THICKNESS_MM),
      InsertHoles.tappedBlind(choice, LIFT_THICKNESS_MM)).setToken("role",
      LiftingMount).setToken("label",
      "foundation lifting connection").setToken("partId",
      "HOBBER-LIFT-ONE").setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied));
  }

  /** A continuous plate occupies each clear side land. Its two service threads
   * are declared separately; a fixture or rear anchor is never a lift point. */
  static function columnLifting(skeleton:HobberSkeleton,
      body:ComponentValues,
      rows:Array<CastInsertPlacement>,
      rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule):Array<CastInsertPlacement> {
    final d = skeleton.foundationDimensions("column");
    final cover = MineralCastBed.SOURCE_STEEL_COVER_MM;
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(LIFT_THREAD_MM).mating());
    final policy = materia.machine.design.ThreadedHolePolicy.resolve(choice.thread, C45Bright);
    final x0 = MineralCastColumn.COLUMN_HEAD_WIDTH / 2 + cover;
    final x1 = d[0] / 2 - cover;
    final fixed = FoundationSizing.anchors(rows.filter(row -> row.part.parameterToken("role") != LiftingMount),
      rule,
      body);
    final rails = fixed.filter(row -> row.part.parameterToken("role") == GuideSeat);
    if (rails.length != 2) throw "Column lifting lands require both declared rail seats";
    var topY = Math.POSITIVE_INFINITY;
    for (rail in rails) {
      final box = materia.casting.CastingRegionBounds.box(Placed({
        solid: Insert(rail.part.bodySpec()),
        pose: rail.pose
      }));
      if (box == null) throw "Column rail seat requires exact box geometry: " + rail.id;
      topY = Math.min(topY, box.y - cover);
      // The adjacent rail's rear flange heads also bound the land. Use
      // their placed solids, only where they overlap the lifting plate height.
      final posed = materia.machine.assembly.PosedParts();
      defer posed.close();
      for (hardware in materia.machine.structural.InsertAnchorGeometry.components(rail.part.insertSpec())) {
        final solid = posed.posed(hardware.part, F.compose(rail.pose, hardware.pose));
        final b = materia.machine.assembly.PosedParts.boxOf(solid);
        solid.close();
        if (b.maxZ > d[2] - LIFT_THICKNESS_MM && b.minZ < d[2]) topY = Math.min(topY, b.minY - cover);
      }
    }
    final bottomY = -d[1] / 2 + cover;
    final centreY = (topY + bottomY) / 2;
    final width = x1 - x0;
    final depth = topY - bottomY;
    final secondaryY = Math.min(COLUMN_LIFT_PROPOSED_Y_MM, topY - policy.minWall - choice.thread.majorDiameter / 2);
    final result = rows.filter(row -> row.part.parameterToken("role") != LiftingMount);
    for (original in rows.filter(row -> row.part.parameterToken("role") == LiftingMount)) {
      final sx = original.pose.x < 0 ? -1 : 1;
      final x = sx * (x0 + x1) / 2;
      if (Math.abs(x - original.pose.x) > 1e-7) {
        throw "Merged lifting land would move the original X: "
          + original.id;
      }
      final holes = [];
      for (site in [{id: "lifting-primary", y: original.pose.y}, {id: "lifting-secondary", y: secondaryY}]) {
        final h = InsertHoles.records(InsertHoles.tappedBlind(choice, LIFT_THICKNESS_MM))[0];
        holes.push({
          id: site.id,
          frame: AssemblyFrame(h.frame.x, site.y - centreY, h.frame.z, h.frame.qx, h.frame.qy, h.frame.qz,
            h.frame.qw),
          diameter: h.diameter,
          depth: h.depth,
          extent: h.extent,
          thread: h.thread,
          tapDrill: h.tapDrill,
          threadDepth: h.threadDepth,
          clearanceDiameter: h.clearanceDiameter,
          counterbore: h.counterbore,
          relief: h.relief,
          limits: h.limits
        });
      }
      final part = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, depth, LIFT_THICKNESS_MM),
        InsertHoles.fromNeutral(holes)).setToken("role",
        LiftingMount).setToken("label",
        "two-point column lifting plate").setToken("partId",
        "HOBBER-COLUMN-LIFT-TWO").setToken("finish",
        materia.casting.InsertSpec.InsertFinish.AsSupplied));
      result.push({
        id: original.id,
        purpose: original.purpose,
        part: part,
        pose: F.translation(x, centreY, d[2] - LIFT_THICKNESS_MM),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      });
    }
    final resin = materia.machine.structural.MineralCasting(body).geometry();
    var steel:Null<materia.machine.structural.SourceSteel> = null;
    defer {
      steel?.close();
      resin.close();
    }
    steel = materia.machine.structural.SourceSteel(fixed);
    for (candidate in result.filter(row -> row.part.parameterToken("role")
      == LiftingMount)) {
      materia.machine.structural.InsertAnchorGeometry.checkSourceClearance(candidate,
        steel,
        resin,
        d,
        cover);
    }
    return result;
  }

  static function plinthLifting(skeleton:HobberSkeleton,
      body:ComponentValues,
      rows:Array<CastInsertPlacement>,
      rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule):Array<CastInsertPlacement> {
    final choice = InsertHoles.metricThread(materia.machine.standard.FastenerThreads.coarse(LIFT_THREAD_MM).mating());
    final policy = materia.machine.design.ThreadedHolePolicy.resolve(choice.thread, C45Bright);
    final minimumWidth = Math.ceil(choice.thread.majorDiameter + 2 * policy.minWall);
    final existing = rows.filter(row -> row.part.parameterToken("role") == LiftingMount);
    final result = rows.filter(row -> row.part.parameterToken("role") != LiftingMount);
    final sites:Array<CastInsertPlacement> = [for (row in existing) {
      id: row.id, purpose: row.purpose, part: blank(LIFT_MAXIMUM_WIDTH_MM, LIFT_DEPTH_MM), openings: row.openings,
      pose: F.compose(row.pose,
        F.translation(0, 0, row.part.boxDimensions(row.id).height - LIFT_THICKNESS_MM))
    }];
    final mass = FoundationSizing.asCastMass(MineralFoundation(body, result.concat(sites)));
    if (mass.mass <= 0 || !Math.isFinite(mass.mass)
      || mass.unaccounted.length > 0) {
      throw "Hobber lifting layout requires known source mass: plinth";
    }
    final d = skeleton.foundationDimensions("bed");
    final proposed = InsertAnchorSelection.liftingPositions({
      x: -d[0] / 2,
      y: -d[1] / 2,
      z: 0,
      width: d[0],
      depth: d[1],
      height: d[2]
    },
      {x: mass.centreOfMass.x, y: mass.centreOfMass.y, z: mass.centreOfMass.z},
      LIFT_POINT_COUNT);
    var centreX = 0.0;
    var centreY = 0.0;
    for (site in sites) {
      centreX += site.pose.x;
      centreY += site.pose.y;
    }
    centreX /= sites.length;
    centreY /= sites.length;
    proposed.sort((a, b) -> {
      final da = (a.x - centreX) * (a.x - centreX) + (a.y - centreY) * (a.y - centreY);
      final db = (b.x - centreX) * (b.x - centreX) + (b.y - centreY) * (b.y - centreY);
      final distance = std.Comparison.compare(db, da);
      return distance == 0 ? std.Comparison.compare(a.y, b.y) : distance;
    });
    final missing = LIFT_POINT_COUNT - sites.length;
    if (missing < 0 || proposed.length < missing) throw "Unexpected source lifting count: plinth";
    for (index in 0...missing) {
      final rawPoint = proposed[index];
      final point = {
        x: rawPoint.x,
        y: (rawPoint.y < 0 ? -1 : 1) * MineralCastBed.LIFT_CENTRE_Y,
        z: rawPoint.z
      };
      println("Hobber source lifting proposal bed: " + point.x + ", " + point.y + ", " + point.z);
      sites.push({
        id: "liftAdditional" + (index + 1),
        purpose: InsertRole.LiftingMount,
        part: blank(LIFT_MAXIMUM_WIDTH_MM, LIFT_DEPTH_MM),
        pose: F.translation(point.x, point.y, point.z - LIFT_THICKNESS_MM),
        openings: [materia.casting.CastingPatterns.face("body.z-max")]
      });
    }
    // Every site carries the same share of the casting's weight. A footprint whose pattern cannot meet it alone (no casting,
    // no neighbours) cannot meet it in the casting either, so a site no footprint can carry fails this thread before the
    // neighbours' anchors and the casting are built, and the scan below skips those footprints.
    final liftingShareN = mass.mass * rule.gravityMps2 / Math.min(rule.liftingLoadPaths, LIFT_POINT_COUNT);
    function carries(id:String, part:CastInsert):Bool {
      try {
        materia.machine.structural.InsertAnchorGeometry.derive(id, part, rule, FootprintOnly, liftingShareN);
        return true;
      } catch (error:Exception) {
        if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
        return false;
      }
    }
    for (site in sites) {
      final stock = site.part.boxDimensions(site.id);
      var any = false;
      for (width in minimumWidth...stock.width.toInt() + 1) {
        if (carries(site.id, blank(width, stock.depth))) {
          any = true;
          break;
        }
      }
      if (!any) {
        throw "No source lifting footprint fits plinth/" + site.id + ": no pattern of " + minimumWidth
          + ".."
          + stock.width + " x " + stock.depth + " mm carries " + liftingShareN + " N";
      }
    }
    final casting = materia.machine.structural.MineralCasting(body);
    final resin = casting.geometry();
    final resinKey = casting.geometryKey();
    var neighbours:Null<materia.machine.structural.SourceSteel> = null;
    defer {
      neighbours?.close();
      resin.close();
    }
    neighbours = materia.machine.structural.SourceSteel(FoundationSizing.anchors(result, rule, body));
    for (site in sites) {
      var chosen:Null<CastInsertPlacement> = null;
      var chosenHardware:Null<CastInsertPlacement> = null;
      final failures:Array<String> = [];
      final stock = site.part.boxDimensions(site.id);
      for (width in minimumWidth...stock.width.toInt() + 1) {
        for (turn in [0, 1]) {
          final pose = turn == 0 ? site.pose : F.compose(site.pose,
            F.fromRotationMatrix(0, 0, 0, [0.0, -1, 0, 1, 0, 0, 0, 0, 1]));
          final candidate:CastInsertPlacement = {
            id: site.id,
            purpose: site.purpose,
            part: blank(width, stock.depth),
            pose: pose,
            openings: site.openings
          };
          if (!carries(site.id, candidate.part)) {
            failures.push(width + " x " + stock.depth + " mm, turn " + turn + ": no pattern carries "
              + liftingShareN + " N");
            continue;
          }
          try {
            materia.machine.structural.InsertAnchorGeometry.checkSourceClearance(candidate,
              neighbours,
              resin,
              d,
              MineralCastBed.SOURCE_STEEL_COVER_MM);
            final anchored = materia.machine.structural.InsertAnchorGeometry.derive(candidate.id,
              candidate.part,
              rule,
              Casting(resin, pose, resinKey),
              liftingShareN);
            chosen = candidate;
            chosenHardware = {
              id: site.id,
              purpose: site.purpose,
              part: anchored,
              pose: pose,
              openings: site.openings
            };
            break;
          } catch (error:Exception) {
            if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect))
              throw error;
            failures.push(width + " x " + stock.depth + " mm, turn " + turn + ": " + '$error');
          }
        }
        if (chosen != null) break;
      }
      if (chosen == null || chosenHardware == null) {
        throw "No source lifting footprint fits plinth/" + site.id + ": "
          + failures.join("; ");
      }
      result.push(chosen);
      neighbours.add(chosenHardware);
    }
    return result;
  }
}
