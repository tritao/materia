import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingPatterns;
import materia.machine.component.ComponentValues;
import materia.machine.structural.CastInsert;
import materia.machine.structural.InsertAnchorGeometry;
import materia.machine.structural.InsertHoles;
import materia.machine.structural.MineralFoundation;
import materia.machine.structural.MineralFoundation.CastInsertPlacement;

private typedef LiftingDimensions = {
  var width:Float;
  var depth:Float;
}

private typedef LiftingSeed = {
  var x:Float;
  var y:Float;
  var turn:Int;
}

private typedef LiftingPlacementRequest = {
  var id:String;
  var body:ComponentValues;
  var details:MillCastingDetails;
  var footprint:LiftingDimensions;
  var sx:Int;
  var sy:Int;
  var seed:LiftingSeed;
  var topFace:LiftingDimensions;
  var ?scope:String;
}

/** Four source connections enclose the foundation's nominal centre of mass.
 * The attachment footprint is a design declaration, never a capacity approval. */
class MillLiftingPattern {

  public static function placements(body:ComponentValues,
      existing:Array<CastInsertPlacement>,
      details:MillCastingDetails,
      topFace:{width:Float, depth:Float},
      rule:materia.casting.InsertAnchorage.InsertAnchorPatternRule,
      scope:String = "MILL"):Array<CastInsertPlacement> {
    final fixed = materia.machine.structural.FoundationSizing.anchors(existing, rule, body);
    final foundation = MineralFoundation(body.copy().setToken("postCureBonds",
      "[]"), existing),
      mass = materia.machine.structural.FoundationSizing.asCastMass(foundation);
    if (mass.mass <= 0 || !Math.isFinite(mass.mass)
      || mass.unaccounted.length > 0) {
      throw "Lifting layout needs the source foundation mass and centre of mass";
    }
    final servicePolicy = materia.machine.design.ThreadedHolePolicy.resolve(details.liftingThread.thread, C45Bright);
    final minimumWidth = Math.ceil(details.liftingThread.thread.majorDiameter + 2 * servicePolicy.minWall);
    var footprints = [for (width in minimumWidth...Math.floor(details.liftingPlateWidthMm) + 1) {
      width: (width: Float), depth: details.liftingPlateDepthMm
    }];
    if (footprints.length == 0) throw "Lifting stock cannot retain the policy thread wall";
    for (footprint in footprints) {
      if (!Math.isFinite(footprint.width + footprint.depth)
        || footprint.width <= 0 || footprint.depth <= 0) {
        throw "Invalid source lifting plate footprint";
      }
    }
    footprints.sort((a, b) -> {
      final area = std.Comparison.compare(a.width * a.depth, b.width * b.depth);
      return area != 0 ? area : std.Comparison.compare(a.width, b.width);
    });
    final share = mass.mass * rule.gravityMps2 / Math.min(rule.liftingLoadPaths, 4);
    if (details.liftingLandStepMm <= 0
      || details.liftingMaximumLandMm < details.liftingLandStepMm) {
      throw "Invalid lifting land search rule";
    }
    final seeds:Array<{x:Float, y:Float, turn:Int}> = [];
    final count = Math.floor(details.liftingMaximumLandMm / details.liftingLandStepMm);
    for (ix in 1...count + 1) {
      for (iy in 1...count + 1) {
        for (turn in [0,
          1]) {
          if (ix * details.liftingLandStepMm >= CastingShopRecipe.minimumSteelCoverMm()
            && iy * details.liftingLandStepMm >= CastingShopRecipe.minimumSteelCoverMm()) {
            seeds.push({
              x: ix * details.liftingLandStepMm,
              y: iy * details.liftingLandStepMm,
              turn: turn
            });
          }
        }
      }
    }
    seeds.sort((a, b) -> {
      final sum = std.Comparison.compare(a.x + a.y, b.x + b.y);
      if (sum != 0) return sum;
      final x = std.Comparison.compare(a.x, b.x);
      return x != 0 ? x : std.Comparison.compare(a.turn, b.turn);
    });
    // The centred service drilling is identical at every site. Reject a
    // thread/blank that cannot carry demand before searching placements.
    final admissible:Array<{width:Float, depth:Float}> = [];
    for (footprint in footprints) {
      final trial = placement({
        id: "lifting-blank",
        body: body,
        details: details,
        footprint: footprint,
        sx: 1,
        sy: 1,
        seed: seeds[0],
        topFace: topFace
      });
      try {
        InsertAnchorGeometry.derive(trial.id, trial.part, rule, FootprintOnly, share);
        admissible.push(footprint);
      } catch (error:Exception) {
        if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
      }
    }
    footprints = admissible;
    if (footprints.length == 0) throw "No declared lifting blank meets source anchor demand";
    final resin = foundation.body.geometry(),
      resinKey = foundation.body.geometryKey(),
      result:Array<CastInsertPlacement> = [];
    var neighbours:Null<materia.machine.structural.SourceSteel> = null;
    try {
      neighbours = materia.machine.structural.SourceSteel(fixed);
      for (sx in [-1, 1]) {
        for (sy in [-1, 1]) {
          final id = "lift" + (sx < 0 ? "Left" : "Right") + (sy < 0 ? "Front" : "Rear");
          var failures:Array<String> = [], chosen:Null<CastInsertPlacement> = null;
          for (footprint in footprints) {
            for (seed in seeds) {
              try {
                final candidate = placement({
                  id: id,
                  body: body,
                  details: details,
                  footprint: footprint,
                  sx: sx,
                  sy: sy,
                  seed: seed,
                  topFace: topFace,
                  scope: scope
                });
                InsertAnchorGeometry.checkSourceClearance(candidate,
                  neighbours,
                  resin,
                  [body.number("width"), body.number("depth"), body.number("height")],
                  CastingShopRecipe.minimumSteelSpacingMm());
                // Use the source contract to reject a new side breakout as
                // well as volume outside the resin. Only the top is open.
                MineralFoundation(body.copy().setToken("postCureBonds",
                  "[]"), existing.concat([candidate])).body.finishedCavities();
                final placed = materia.machine.structural.CastingRegionCad.part(Placed({
                  solid: Insert(candidate.part.insertSpec().body),
                  pose: candidate.pose
                }));
                var outside:Null<materia.cad.modeling.Part> = null;
                var missing = 0.0;
                try {
                  outside = placed.subtract(resin);
                  missing = outside.volume();
                } catch (error:Exception) {
                  outside?.close();
                  placed.close();
                  throw error;
                }
                outside.close();
                placed.close();
                if (missing
                  > 1e-6) {
                  throw "blank intersects an existing cavity or leaves the casting: " + missing + " mm3";
                }
                final steel = materia.machine.assembly.MachineAssembly();
                steel.group("Lifting hardware");
                steel.addComponent(id, candidate.part, F.identity());
                final checked = materia.machine.structural.AssemblyDesignChecks.check(steel);
                if (checked.hasErrors()) throw checked.items.map(item -> item.message).join("; ");
                final anchored = InsertAnchorGeometry.derive(id,
                  candidate.part,
                  rule,
                  Casting(resin, candidate.pose, resinKey),
                  share);
                neighbours.add({
                  id: candidate.id,
                  purpose: candidate.purpose,
                  part: anchored,
                  pose: candidate.pose,
                  openings: candidate.openings
                });
                chosen = candidate;
                break;
              } catch (error:Exception) {
                if ((error is materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect)) throw error;
                failures.push(footprint.width
                  + "x" + footprint.depth + " @ " + seed.x + "," + seed.y + ": " + '$error');
              }
            }
            if (chosen != null) break;
          }
          if (chosen == null) throw "No source lifting footprint fits " + id + ": " + failures.join("; ");
          final com = mass.centreOfMass;
          if (Math.abs(com.x) >= Math.abs(chosen.pose.x) || Math.abs(com.y)
            >= Math.abs(chosen.pose.y)) {
            throw "Source lifting footprint cannot enclose the foundation centre of mass";
          }
          result.push(chosen);
        }
      }
    } catch (error:Exception) {
      neighbours?.close();
      resin.close();
      throw error;
    }
    neighbours.close();
    resin.close();
    return result;
  }

  static function placement(request:LiftingPlacementRequest):CastInsertPlacement {
    final id = request.id;
    final body = request.body;
    final details = request.details;
    final width = request.footprint.width;
    final depth = request.footprint.depth;
    final sx = request.sx;
    final sy = request.sy;
    final seed = request.seed;
    final topFace = request.topFace;
    final scope = request.scope ?? "MILL";
    final height = details.liftingPlateThicknessMm;
    if (!Math.isFinite(height) || height <= 0) throw "Invalid source lifting plate thickness";
    final land = seed;
    final holeBase = InsertHoles.records(InsertHoles.tappedBlind(details.liftingThread, height, C45Bright))[0];
    final holes:Array<materia.casting.InsertHole> = [{
      id: holeBase.id,
      frame: materia.assembly.AssemblyFrames.withTranslation(holeBase.frame, 0, 0, holeBase.frame.z),
      diameter: holeBase.diameter,
      depth: holeBase.depth,
      extent: holeBase.extent,
      thread: holeBase.thread,
      tapDrill: holeBase.tapDrill,
      threadDepth: holeBase.threadDepth,
      clearanceDiameter: holeBase.clearanceDiameter,
      counterbore: holeBase.counterbore,
      relief: holeBase.relief,
      limits: holeBase.limits
    }];
    final wall = details.liftingThread.thread.majorDiameter / 2 + holes[0].limits.minWall;
    if (Math.abs(holes[0].frame.x) + wall > width / 2 + 1e-7 || Math.abs(holes[0].frame.y) + wall
      > depth / 2 + 1e-7) {
      throw "Lifting source blank cannot retain the service thread's policy wall";
    }
    final part = CastInsert(CastInsert.precastHoles(CastInsert.boxValues(width, depth, height),
      InsertHoles.fromNeutral(holes)).setToken("role",
      materia.casting.InsertSpec.InsertRole.LiftingMount).setToken("label",
      "foundation lifting connection").setToken("partId",
      scope + "-" + id).setToken("finish",
      materia.casting.InsertSpec.InsertFinish.AsSupplied));
    final footprintWidth = seed.turn == 0 ? width : depth;
    final footprintDepth = seed.turn == 0 ? depth : width;
    final x = topFace.width / 2 - footprintWidth / 2 - land.x;
    final y = topFace.depth / 2 - footprintDepth / 2 - land.y;
    final z = body.number("height") - height;
    if (x <= 0 || y <= 0 || z < 0) throw "Source lifting blank exceeds the foundation envelope";
    return {
      id: id,
      purpose: materia.casting.InsertSpec.InsertRole.LiftingMount,
      part: part,
      pose: seed.turn == 0 ? F.translation(sx * x, sy * y, z) : F.fromRotationMatrix(sx * x,
        sy * y,
        z,
        [0, -1, 0, 1, 0, 0, 0, 0, 1]),
      openings: [CastingPatterns.face("body.z-max")]
    };
  }
}
