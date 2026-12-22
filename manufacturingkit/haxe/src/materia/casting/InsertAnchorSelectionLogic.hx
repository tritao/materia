package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertAnchorage.InsertAnchorCandidate;
import materia.casting.InsertAnchorage.InsertAnchorDemand;
import materia.casting.InsertAnchorage.InsertAnchorLock;
import materia.casting.InsertAnchorage.InsertAnchorPatternRule;
import materia.casting.InsertAnchorage.InsertAnchorRules;
import materia.casting.InsertAnchorage.InsertAnchorStockChoice;
import materia.casting.InsertAnchorage.InsertBackAnchorChoice;

/** Demand rule validation and back-face anchor pattern selection for `InsertAnchorSelection`. */
@:allow(materia.casting.InsertAnchorSelection)
class InsertAnchorSelectionLogic {
  static function sourceDemandRule(id:String):InsertAnchorPatternRule return {
    id: id,
    demandFactor: 1.5,
    maximumCount: 64,
    liftingLoadPaths: 2,
    gravityMps2: 9.80665,
    minimumCount: 2,
    maximumPitchInShortWidths: 4,
    embedmentDiameters: 2,
    coverDiameters: 1,
    spacingDiameters: 0.5,
    screwLengthsMm: [10, 12, 16, 20, 25, 30, 35, 40, 45, 50, 60, 70, 80],
    allowedNominalDiametersMm: [5, 6, 8, 10, 12, 14, 16]
  };

  static function liftingPositions(body:Box3,
      center:materia.assembly.AssemblyDefinition.AssemblyVector,
      count:Int):Array<materia.assembly.AssemblyDefinition.AssemblyVector> {
    if (count < 1) throw "Lifting pattern needs a positive count";
    var rx = Math.min(center.x - body.x, body.x + body.width - center.x) / 2;
    var ry = Math.min(center.y - body.y, body.y + body.depth - center.y) / 2;
    if (rx <= 0 || ry <= 0) return [];
    return [for (index in 0...count) {
      var angle = 2 * Math.PI * (index + 0.5) / count;
      {
        x:center.x + (count == 1 ? 0 : rx * Math.cos(angle)),
          y:center.y + (count == 1 ? 0 : ry * Math.sin(angle)), z:body.z + body.height
      };
    }];
  }

  static function validateRule(rule:InsertAnchorPatternRule):Void {
    if (rule == null || rule.minimumCount < 2 || rule.maximumCount < rule.minimumCount
      || rule.maximumCount > 256 || rule.id == null || rule.id.trim().length == 0 || rule.demandFactor < 1
      || rule.liftingLoadPaths < 1 || rule.gravityMps2 <= 0 || !Math.isFinite(rule.demandFactor + rule.gravityMps2)
      || rule.maximumPitchInShortWidths <= 0 || rule.embedmentDiameters <= 0
      || rule.coverDiameters <= 0 || rule.spacingDiameters <= 0 || !Math.isFinite(rule.maximumPitchInShortWidths
      + rule.embedmentDiameters + rule.coverDiameters + rule.spacingDiameters)
      || rule.screwLengthsMm == null || rule.screwLengthsMm.length == 0 || rule.allowedNominalDiametersMm == null
      || rule.allowedNominalDiametersMm.length == 0) throw "Invalid anchor pattern rule";
    var sizes:Array<Float> = [];
    for (diameter in rule.allowedNominalDiametersMm) {
      if (!Math.isFinite(diameter)
        || diameter <= 0 || sizes.indexOf(diameter) >= 0) throw "Invalid allowed anchor thread diameter";
      sizes.push(diameter);
    }
    for (length in rule.screwLengthsMm) if (!Math.isFinite(length)
      || length <= 0) throw "Invalid declared standard anchor screw length";
  }

  static function requiredHoleLigament(a:InsertHole,
      b:InsertHole):Float return Math.max(Math.max(a.limits.minWall, b.limits.minWall),
    Math.max(a.limits.minClearance, b.limits.minClearance));

  static function select(spec:InsertSpec,
      rule:InsertAnchorPatternRule,
      demand:InsertAnchorDemand,
      choices:Array<InsertAnchorStockChoice>,
      failures:Array<String>,
      admit:InsertAnchorCandidate->Bool):InsertAnchorCandidate {
    validateRule(rule);
    var steel = switch InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    var stock = InsertFinishing.box(steel);
    if (stock == null) throw "Back-face anchor rule requires rectangular steel";
    var total = demand.liftingShareN;
    for (load in demand.servicePreloads) total += load.preloadN;
    total *= demand.factor;
    var candidates:Array<InsertAnchorCandidate> = [];
    for (choice in choices) {
      var size = choice.size,
        diameter = choice.diameter,
        nominal = choice,
        hole = choice.hole,
        lengths = choice.lengths;
      var insertion = InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
      var holeThread = hole.thread;
      if (holeThread == null) throw "Missing resolved source anchor thread";
      var edge = Math.max(hole.limits.minWall + diameter / 2, nominal.flangeDiameter / 2);
      // A strip may end on an exposed casting face. Search both the steel
      // policy margin and the flange-plus-cover margin independently on each
      // axis; source resin beside the other edge need not be discarded.
      var coveredEdge = Math.max(edge, nominal.flangeDiameter / 2 + rule.coverDiameters * diameter);
      var edges = coveredEdge > edge ? [edge, coveredEdge] : [edge];
      for (edgeX in edges) for (edgeY in edges) {
        var sx = stock.width - 2 * edgeX, sy = stock.depth - 2 * edgeY;
        if (sx < 0 || sy < 0) {
          failures.push(size + ": policy edge wall does not fit the footprint");
          continue;
        }
        var spacing = rule.spacingDiameters * diameter, step = nominal.flangeDiameter + spacing;
        var nxMax = Math.min(rule.maximumCount, Math.floor(sx / step) + 1).toInt();
        var nyMax = Math.min(rule.maximumCount, Math.floor(sy / step) + 1).toInt();
        var pitch = rule.maximumPitchInShortWidths * Math.min(stock.width, stock.depth);
        var limit = choice.assemblyPreloadN;
        var rules:InsertAnchorRules = {
          demand: demand,
          minimumEmbedmentMm: rule.embedmentDiameters * diameter,
          minimumCoverMm: rule.coverDiameters * diameter,
          minimumSpacingMm: spacing,
          minimumBearingAreaMm2: Math.PI / 4 * (nominal.bearingOuterDiameter
            * nominal.bearingOuterDiameter - nominal.bearingInnerDiameter * nominal.bearingInnerDiameter)
        };
        for (nx in 1...nxMax + 1) for (ny in 1...nyMax + 1) {
          if (nx * ny > rule.maximumCount || nx * ny < rule.minimumCount || nx * ny * limit < total) continue;
          if (sx > pitch && nx < 2
            || sy > pitch && ny < 2 || nx > 1 && sx / (nx - 1) > pitch || ny > 1 && sy / (ny - 1) > pitch) continue;
          // Also pack the same grid at minimum flange spacing so an
          // off-centre service hole does not force sites beside it.
          var spansX = nx > 1 && (nx - 1) * step < sx ? [sx, (nx - 1) * step] : [nx == 1 ? 0.0 : sx];
          var spansY = ny > 1 && (ny - 1) * step < sy ? [sy, (ny - 1) * step] : [ny == 1 ? 0.0 : sy];
          for (spanX in spansX) for (spanY in spansY) {
            var offsetsX = spanX < sx ? [(sx - spanX) / 2, 0.0, sx - spanX] : [0.0];
            var offsetsY = spanY < sy ? [(sy - spanY) / 2, 0.0, sy - spanY] : [0.0];
            for (ox in offsetsX) for (oy in offsetsY) {
              var points:Array<InsertBackAnchorChoice> = [];
              for (ix in 0...nx) for (iy in 0...ny) {
                var x = stock.x + edgeX + ox + (nx == 1 ? 0.0 : ix * spanX / (nx - 1));
                var y = stock.y + edgeY + oy + (ny == 1 ? 0.0 : iy * spanY / (ny - 1));
                var clear = true;
                for (other in spec.holes) {
                  var axis = F.transformVector(other.frame, 0, 0, 1);
                  if (Math.abs(axis.x) + Math.abs(axis.y)
                    > 1e-8) throw "Mounting-hole direction needs an explicit back-pattern clearance construction: "
                    + other.id;
                  var radius = (other.thread == null ? other.diameter : other.thread.majorDiameter) / 2;
                  if (other.counterbore != null) radius = Math.max(radius, other.counterbore.diameter / 2);
                  if (other.relief != null) radius = Math.max(radius, other.relief.diameter / 2);
                  var dx = x - other.frame.x, dy = y - other.frame.y;
                  if (Math.sqrt(dx * dx + dy * dy) < radius + diameter / 2 + requiredHoleLigament(hole,
                    other)) clear = false;
                }
                if (clear) points.push({
                  id: "back-anchor-" + ix + "-" + iy,
                  xMm: x,
                  yMm: y,
                  lengthMm: lengths[0],
                  insertionMm: insertion,
                  locking: InsertAnchorLock.RetainingCompound(materia.casting
                    .CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
                });
              }
              // Removing sites beside mounting holes must not leave a long
              // unsupported interval that the unfiltered grid did not have.
              var supported = true;
              for (axis in 0...2) {
                var low = axis == 0 ? stock.x : stock.y, span = axis == 0 ? stock.width : stock.depth;
                if (span <= pitch || points.length == 0) continue;
                var positions = [for (point in points) axis == 0 ? point.xMm : point.yMm];
                std.Comparison.sort(positions);
                if (positions[0] - low > pitch
                  || low + span - positions[positions.length - 1] > pitch) supported = false;
                for (index in 1...positions.length) if (positions[index] - positions[index - 1]
                  > pitch) supported = false;
              }
              if (supported && points.length >= rule.minimumCount && points.length * limit >= total) {
                var margin = nominal.flangeDiameter / 2 + rules.minimumCoverMm, landX = 0.0, landY = 0.0;
                for (point in points) {
                  landX = Math.max(landX,
                    Math.max(stock.x + margin - point.xMm, point.xMm + margin - stock.x - stock.width));
                  landY = Math.max(landY,
                    Math.max(stock.y + margin - point.yMm, point.yMm + margin - stock.y - stock.depth));
                }
                for (length in lengths) candidates.push({
                  size: size,
                  diameter: diameter,
                  thread: holeThread,
                  rules: rules,
                  points: points,
                  lengthMm: length,
                  landMm: landX + landY
                });
              }
            }
          }
        }
      }
    }
    // Preserve demand/count, diameter, length, land and coordinate ordering.
    // Compare concrete numeric fields directly; Reflect boxes each comparison
    // in the large rail-seat candidate sets. The coordinate order (the JSON
    // text of the points) only breaks ties, so it is built for the tied
    // candidates of a group when the admission scan reaches that group: the
    // sorts are stable, so the scan sees the order of one (primary, text) sort.
    function primary(a:InsertAnchorCandidate, b:InsertAnchorCandidate):Int {
      if (a.points.length != b.points.length) return a.points.length < b.points.length ? -1 : 1;
      if (a.diameter != b.diameter) return a.diameter < b.diameter ? -1 : 1;
      if (a.lengthMm != b.lengthMm) return a.lengthMm < b.lengthMm ? -1 : 1;
      if (a.landMm != b.landMm) return a.landMm < b.landMm ? -1 : 1;
      return 0;
    }
    candidates.sort(primary);
    var start = 0;
    while (start < candidates.length) {
      var end = start + 1;
      while (end < candidates.length && primary(candidates[start], candidates[end]) == 0) end++;
      if (end - start == 1) {
        if (admit(candidates[start])) return candidates[start];
      } else {
        var tied = [for (index in start...end) {
          key: materia.project.CanonicalJson.write(candidates[index].points),
          candidate: candidates[index]
        }];
        tied.sort((a, b) -> a.key == b.key ? 0 : a.key < b.key ? -1 : 1);
        for (item in tied) if (admit(item.candidate)) return item.candidate;
      }
      start = end;
    }
    throw "No ISO 4162 pattern meets design demand " + total + " N, hole policy, footprint and casting cover; "
      + candidates.length + " demand-admissible patterns checked. " + failures.join("; ");
  }
}
