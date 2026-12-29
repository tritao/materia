package materia.machine.structural;

import materia.casting.InsertSpec.InsertRole;
import materia.machine.component.ComponentValues;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

typedef AnchorPadWidthSpec = {
  minimum:Float,
  maximum:Float,
  increment:Float,
  depth:Float,
  height:Float
}

/** Structural sizing before source realization. The result contains declared
 * insert footprints, holes and anchors; no workshop capacity is assumed. */
class FoundationSizing {
  /** Native nominal mass in the pour state: transferred holes and finishing
   * removal do not yet exist. Embedded anchor hardware remains real components. */
  public static function asCastMass(foundation:MineralFoundation):materia.machine
    .assembly.MachineAssembly.MachineAssemblyMassProperties {
    final raw = materia.machine.assembly.MachineAssembly();
    final poses = foundation.solvedPoses();
    final members = foundation.castingMemberIds();
    for (member in foundation.components()) {
      if (!members.contains(member.id)) continue;
      var part = member.component;
      if ((part is MineralCasting)) {
        part = MineralCasting(part.values().copy().setToken("buildStage",
          materia.casting.InsertStages.InsertStage.BeforeCasting));
      } else if ((part is CastInsert)) {
        part = CastInsert(part.values().copy().setToken("buildStage",
          materia.casting.InsertStages.InsertStage.BeforeCasting));
      }
      raw.addComponent(member.id, part, poses.get(member.id));
    }
    return raw.massProperties();
  }

  public static function singleThreadRule(rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule,
      size:Float):materia.casting.InsertAnchorage.InsertAnchorPatternRule return {
        id: rule.id,
        demandFactor: rule.demandFactor,
        maximumCount: rule.maximumCount,
        liftingLoadPaths: rule.liftingLoadPaths,
        gravityMps2: rule.gravityMps2,
        minimumCount: rule.minimumCount,
        maximumPitchInShortWidths: rule.maximumPitchInShortWidths,
        embedmentDiameters: rule.embedmentDiameters,
        coverDiameters: rule.coverDiameters,
        spacingDiameters: rule.spacingDiameters,
        screwLengthsMm: rule.screwLengthsMm.copy(),
        allowedNominalDiametersMm: [size]
      };

  /** Minimum declared stock width admitted by the same demand/steel selector.
   * The final placement still needs casting cover and whole-body confirmation. */
  public static function anchorPadWidth(id:String,
      prototype:CastInsert,
      sizing:AnchorPadWidthSpec,
      rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule):Float {
    if (sizing.increment <= 0 || sizing.maximum < sizing.minimum)
      throw "No source pad width remains inside the casting: " + id;
    final count = Math.floor((sizing.maximum - sizing.minimum) / sizing.increment);
    var last = "";
    for (index in 0...count + 1) {
      final width = sizing.minimum + index * sizing.increment;
      final part = CastInsert(prototype.values().copy().setToken("body",
        materia.casting.InsertSpec.InsertBodyCodec.encode(Primitive(Box(width, sizing.depth, sizing.height)))));
      try {
        InsertAnchorGeometry.derive(id, part, rule, FootprintOnly, 0);
        return width;
      } catch (error:Exception) {
        if ((error is InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
        last = '$error';
      }
    }
    throw "No demand-sized source pad fits " + id + ": " + last;
  }

  public static function anchors(rows:Array<CastInsertPlacement>,
      rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule,
      castingValues:ComponentValues,
      commonSize:Bool = false,
      ?liftingPoints:Array<materia.casting.CastingLiftingPoint>):Array<CastInsertPlacement> {
    if (commonSize) {
      final sizes = rule.allowedNominalDiametersMm.copy();
      final failures:Array<String> = [];
      std.Comparison.sort(sizes);
      for (size in sizes) {
        final single = singleThreadRule(rule, size);
        try return anchors(rows, single, castingValues, false, liftingPoints) catch (error:Exception) {
          if ((error is InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
          failures.push('$size' + " mm: " + '$error');
        }
      }
      throw "No shared declared anchor thread fits the casting: " + failures.join("; ");
    }
    final casting = materia.machine.structural.MineralCasting(castingValues);
    final body = casting.geometry();
    final bodyKey = casting.geometryKey();
    try {
      final lifting = rows.filter(row -> row.part.parameterToken("role")
        == materia.casting.InsertSpec.InsertRole.LiftingMount);
      final points = materia.casting.CastingLiftingPoint.CastingLiftingPoints
        .snapshot(materia.project.CanonicalJson
        .toJsonValue(materia.casting.CastingLiftingPoint.CastingLiftingPoints.records(liftingPoints ?? [])));
      materia.casting.CastingLiftingPoint.CastingLiftingPoints.validate(points, [for (row in rows) {
        id: row.id, role: materia.casting.InsertSpec.InsertRoles.read(row.part.parameterToken("role")),
        spec: row.part.insertSpec()
      }]);
      for (row in lifting) {
        if (!points.any(point -> point.insertId
          == row.id)) {
          throw "Lifting anchor demand requires declared source threads: " + row.id;
        }
      }
      final loadPaths = Math.min(rule.liftingLoadPaths, points.length);
      // Several active points may load one plate; cap its share at the
      // complete casting weight instead of assuming one thread per insert.
      function shareCount(id:String):Float return Math.min(loadPaths,
        points.count(point -> point.insertId == id));
      function share(placed:Array<CastInsertPlacement>):Float {
        if (lifting.length == 0) return 0;
        final mass = asCastMass(MineralFoundation(castingValues.copy().setToken("postCureBonds", "[]"), placed));
        if (mass.unaccounted.length > 0 || !Math.isFinite(mass.mass)
          || mass.mass <= 0) {
          throw "Anchor lifting demand requires the actual source casting mass";
        }
        return mass.mass * rule.gravityMps2 / loadPaths;
      }
      var liftingShare = share(rows);
      // Only lifting demand depends on the resolved casting mass. Other
      // patterns and their exact containment are unchanged across this loop.
      // Each insert's pattern depends on its own record and pose in the one casting: derived side by side.
      final fixed:Map<String, CastInsert> = [];
      final fixedRows = rows.filter(row -> row.part.parameterToken("role") != InsertRole.LiftingMount);
      final fixedParts =
        materia.machine.cache.Parallel.all([for (row in fixedRows)() -> switch row.part.insertSpec().origin {
          // Published retention stays unchanged, while its real mass and
          // displacement remain in the complete lifting-demand assembly.
          case Catalogue(_):
            row.part;
          case Fabricated(_):
            InsertAnchorGeometry.derive(row.id, row.part, rule, Casting(body, row.pose, bodyKey), 0);
        }]);
      for (index in 0...fixedRows.length) fixed.set(fixedRows[index].id, fixedParts[index]);
      // Hardware changes the casting mass. Resolve that known design coupling
      // without borrowing workshop strength values or dropping hardware mass.
      for (_ in 0...8) {
        final demand = liftingShare;
        final parts = materia.machine.cache.Parallel.all([for (row in rows)() -> fixed.exists(row.id)
          ? fixed.get(row.id) : InsertAnchorGeometry.derive(row.id, row.part, rule,
          Casting(body, row.pose, bodyKey), demand * shareCount(row.id))]);
        final result:Array<CastInsertPlacement> = [for (index in 0...rows.length) {
          id: rows[index].id, purpose: rows[index].purpose, pose: rows[index].pose, openings: rows[index].openings,
          part: parts[index]
        }];
        final resolved = share(result);
        if (Math.abs(resolved - liftingShare) < 1e-6) {
          body.close();
          return result;
        }
        liftingShare = resolved;
      }
      throw "Anchor/lifting mass sizing did not converge for " + [for (row in lifting) row.id].join(", ");
    } catch (error:Exception) {
      body.close();
      throw error;
    }
  }

}
