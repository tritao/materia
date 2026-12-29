package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;
import materia.machine.assembly.PosedParts;
import materia.machine.standard.HexFlangeBolt;
import materia.machine.structural.InsertAnchorGeometry.AnchorWindow;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorContext;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorDerivation;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorScreenDefect;

private typedef PatternSelectionContext = {
  stock:materia.casting.Box3,
  choices:Array<InsertAnchorStockChoice>,
  failures:Array<String>,
  window:Null<AnchorWindow>
}

/** Memoized anchor pattern derivation, window cropping, and native containment confirmation. */
class InsertAnchorPatternSolver {
  @:processWide("bounded thread-safe process-wide memo caches")
  static final memos = AnchorSolverMemos();

  internal static function derive(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):CastInsert {
    final known = memos.derived.get(derivationKey(source, rule, context, liftingShareN), () -> {
      try return Built(build(source, rule, context, liftingShareN).values().copy()) catch (error:Exception) {
        if ((error is InsertAnchorScreenDefect)) throw error;
        return Failed('$error');
      }
    });
    return switch known {
      case Built(values): CastInsert(values.copy());
      case Failed(reason): throw "Insert " + id + ": anchor pattern: " + reason;
    };
  }

  static function derivationKey(source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):Null<String> {
    final where = switch context {
      case FootprintOnly: "footprint";
      case Casting(_, pose, bodyKey): bodyKey == null
        ? null : bodyKey + "|" + materia.project.CanonicalJson.write(pose);
    };
    return where == null ? null : source.geometryCacheKey() + "|" + materia.project.CanonicalJson.write(rule)
      + "|" + where + "|" + '$liftingShareN';
  }

  internal static function build(source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):CastInsert {
    InsertAnchorSelection.validateRule(rule);
    if (!Math.isFinite(liftingShareN) || liftingShareN < 0) throw "Invalid source lifting demand";
    final spec = source.insertSpec();
    switch spec.anchorage {
      case Undeclared:
      default:
        throw "Anchor pattern requires unanchored source steel";
    }
    final steel = switch materia.casting.InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    final stock = materia.casting.InsertFinishing.box(steel);
    if (stock == null) throw "Back-face anchor rule requires rectangular steel";
    final choices:Array<InsertAnchorStockChoice> = [];
    final failures:Array<String> = [];
    for (size in InsertAnchorHardware.availableSizes()) {
      if (!rule.allowedNominalDiametersMm.contains(HexFlangeBolt.catalog().get(size).diameter)) continue;
      final nominal = HexFlangeBolt.catalog().get(size);
      var hole:materia.casting.InsertHole;
      try hole = InsertAnchorHardware.holeForStock(size, stock.height, source.insertMaterial().grade)
      catch (error:Exception) {
        failures.push(size + ": " + '$error');
        continue;
      }
      final insertion = materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
      final lengths = rule.screwLengthsMm.filter(length -> length > insertion && HexFlangeBolt.metric(size,
        length,
        Steel88).threadedLength() >= insertion);
      std.Comparison.sort(lengths);
      if (lengths.length == 0) {
        failures.push(size + ": no declared screw length leaves the flange outside the insert");
        continue;
      }
      if (hole.thread == null) throw "Missing resolved source anchor thread";
      choices.push({
        size: size,
        diameter: nominal.diameter,
        flangeDiameter: nominal.flangeDiameter,
        bearingInnerDiameter: nominal.bearingInnerDiameter,
        bearingOuterDiameter: nominal.bearingOuterDiameter,
        hole: hole,
        lengths: lengths,
        assemblyPreloadN: materia.machine.design.ThreadedHolePolicy
          .assemblyPreloadN(InsertHoles.threadSpec(hole.thread))
      });
    }
    final window = switch context {
      case FootprintOnly:
        null;
      case Casting(body, pose, bodyKey):
        anchorWindow(body, bodyKey, pose, stock, choices, rule);
    };
    defer {
      window?.region?.close();
    }
    return selectPattern(source, spec, rule, context, liftingShareN, {
      stock: stock,
      choices: choices,
      failures: failures,
      window: window
    });
  }

  static function selectPattern(source:CastInsert,
      spec:InsertSpec,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float,
      selection:PatternSelectionContext):CastInsert {
    final stock = selection.stock;
    final window = selection.window;
    final boundary = window == null ? [] : InsertAnchorCadReview.planarBoundary(window.region);
    final tested = Map<String, Bool>();
    final screws = Map<String, InsertAnchorScrew>();
    final candidate = InsertAnchorSelection.select(spec, rule, InsertAnchorHardware.demand(spec,
      rule.id, rule.demandFactor, liftingShareN, []), selection.choices, selection.failures, item -> {
        for (point in item.points) {
          final selected = {
            id: point.id,
            xMm: point.xMm,
            yMm: point.yMm,
            lengthMm: item.lengthMm,
            insertionMm: point.insertionMm,
            locking: point.locking
          };
          final key = item.size + ":" + point.xMm + ":" + point.yMm + ":" + item.lengthMm;
          if (!tested.exists(key)) {
            final screwKey = item.size + ":" + item.lengthMm;
            if (!screws.exists(screwKey)) {
              screws.set(screwKey,
                InsertAnchorHardware.screwRecord(HexFlangeBolt.metric(item.size, item.lengthMm, Steel88)));
            }
            final accepted = switch context {
              case FootprintOnly:
                true;
              case Casting(_, pose, _):
                InsertAnchorScreen.accepts(selected,
                  screws.get(screwKey),
                  stock.z,
                  pose,
                  boundary,
                  item.rules.minimumCoverMm,
                  item.rules.minimumEmbedmentMm);
            };
            tested.set(key, accepted);
          }
          if (tested.get(key) != true) return false;
        }
        return true;
      });
    final selected = [for (point in candidate.points) {
      id: point.id,
      xMm: point.xMm, yMm: point.yMm, lengthMm: candidate.lengthMm, insertionMm: point.insertionMm,
      locking: point.locking
    }];
    final result = InsertAnchorHardware.backPattern(source,
      InsertHoles.threadSpec(candidate.thread), candidate.rules, selected);
    if (!confirmed(result, context, candidate.rules.minimumCoverMm, candidate.rules
      .minimumEmbedmentMm, window)) {
      throw InsertAnchorScreenDefect("Analytic anchor screen disagrees with native confirmation; candidate must not fall back");
    }
    InsertAnchorHardware.components(result.insertSpec());
    return result;
  }

  static function anchorWindow(body:Part,
      bodyKey:Null<String>,
      pose:AssemblyFrame,
      stock:materia.casting.Box3,
      choices:Array<InsertAnchorStockChoice>,
      rule:InsertAnchorPatternRule):Null<AnchorWindow> {
    if (choices.length == 0) return null;
    var radius = 0.0;
    var cover = 0.0;
    var embedment = 0.0;
    var length = 0.0;
    var head = 0.0;
    for (choice in choices) {
      radius = Math.max(radius, choice.flangeDiameter / 2);
      cover = Math.max(cover, rule.coverDiameters * choice.diameter);
      embedment = Math.max(embedment, rule.embedmentDiameters * choice.diameter);
      head = Math.max(head, HexFlangeBolt.catalog().get(choice.size).headHeight);
      for (value in choice.lengths) length = Math.max(length, value);
    }
    final margin = radius + cover;
    final low = stock.z - length - head - margin;
    final high = stock.z + stock.height + embedment + margin;
    final min = {x: stock.x - margin, y: stock.y - margin, z: low};
    final max = {x: stock.x + stock.width + margin, y: stock.y + stock.depth + margin, z: high};
    // The region depends on the keyed casting, the pose and the window alone: each lifting pass and each candidate
    // pattern of one insert crops the same one.
    final key = bodyKey == null ? null : bodyKey + "|" + materia.project.CanonicalJson.write(pose) + "|"
      + materia.project.CanonicalJson.write(min) + "|"
      + materia.project.CanonicalJson.write(max);
    final region = memos.windows.get(key, () -> {
      final window = materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(b.boxBetween(stock.x - margin,
        stock.x + stock.width + margin, stock.y - margin, stock.y + stock.depth + margin, low, high), pose));
      defer window.close();
      return body.intersect(window);
    });
    return {region: region, min: min, max: max};
  }

  static function confirmed(source:CastInsert,
      context:InsertAnchorContext,
      cover:Float,
      minimumEmbedment:Float,
      window:Null<AnchorWindow>):Bool {
    var key:Null<String> = null;
    if (context is Casting(_, pose, bodyKey)) {
      final region = window == null ? "body" : materia.project.CanonicalJson.write(window.min) + "|"
        + materia.project.CanonicalJson.write(window.max);
      if (bodyKey != null) {
        key = bodyKey + "|" + materia.project.CanonicalJson.write(pose) + "|"
          + source.geometryCacheKey() + "|" + cover
          + "|" + minimumEmbedment + "|" + region;
      }
    }
    return memos.confirmations.get(key, () -> contained(source, context, cover, minimumEmbedment, window));
  }

  static function contained(source:CastInsert,
      context:InsertAnchorContext,
      cover:Float,
      minimumEmbedment:Float,
      window:Null<AnchorWindow>):Bool {
    return switch context {
      case FootprintOnly:
        true;
      case Casting(body, pose, _):
        final owned:Array<Part> = [];
        var accepted = true;
        final bolts = PosedParts();
        @:borrowed function keep(part:Part):Part {
          owned.push(part);
          return part;
        }
        try {
          final spec = source.insertSpec();
          final anchors = switch spec.anchorage {
            case Bolted(_, anchors):
              anchors;
            default:
              throw "Missing anchor candidate";
          };
          final exterior =
            keep(materia.machine.component.PartRecordings.evaluate(b -> b.placeFrame(InsertBodies.record(b,
            spec.body), pose)));
          final hardware:Array<Part> = [];
          // A pattern's anchors are one screw: build its solid once.
          for (component in InsertAnchorHardware.components(spec)) {
            final shape = keep(bolts.posed(component.part, F.compose(pose, component.pose)));
            shape.shape.setThreadedFaces([]);
            hardware.push(shape);
          }
          final bulk = (window != null && insideWindow(window, spec, anchors, pose, hardware, cover,
            minimumEmbedment)) ? window.region : body;
          for (anchor in anchors) {
            final hole = spec.holes.filter(value -> value.id == anchor.holeId)[0];
            final bearing = F.compose(pose, C.bearingFrame(hole, anchor));
            if (InsertAnchorCadReview.axialEmbedment(F.transformPoint(bearing,
              0, 0, 0), F.transformVector(bearing, 0, 0, 1), bulk) + 1e-7 < minimumEmbedment) {
              for (part in owned) part.close();
              bolts.close();
              return false;
            }
          }
          // Only the volume, bounds and distance of these results are read, never their operation history: the cached boolean serves them.
          final exposed = keep(keep(Part.fuseAll(hardware)).combineKept(exterior, materia.cad.modeling.Mode.Subtract));
          if (keep(exposed.combineKept(bulk, materia.cad.modeling.Mode.Subtract)).volume() > 1e-6) {
            accepted = false;
          }
          final bounds = exposed.shape.bounds();
          final lo = bounds.get_min();
          final hi = bounds.get_max();
          if (accepted) {
            for (index in 0...bulk.shape.subshapeCount(CadKit.ShapeKind.Face)) {
              final face = bulk.shape.subshape(CadKit.ShapeKind.Face, index);
              {
                defer face.close();
                final other = face.bounds();
                final a = other.get_min();
                final b = other.get_max();
                final dx = Math.max(0, Math.max(lo.get_x() - b.get_x(), a.get_x() - hi.get_x()));
                final dy = Math.max(0, Math.max(lo.get_y() - b.get_y(), a.get_y() - hi.get_y()));
                final dz = Math.max(0, Math.max(lo.get_z() - b.get_z(), a.get_z() - hi.get_z()));
                // Enclosing bounds supply a conservative distance lower bound;
                // only near faces need the actual surface-distance solve.
                if (dx * dx + dy * dy + dz * dz < cover * cover && exposed.shape.distance(face) + 1e-7 < cover) {
                  accepted = false;
                }
              }
              if (!accepted) break;
            }
          }
        } catch (error:Exception) {
          for (part in owned) part.close();
          bolts.close();
          throw error;
        }
        for (part in owned) part.close();
        bolts.close();
        accepted;
    };
  }

  static function insideWindow(window:AnchorWindow,
      spec:InsertSpec,
      anchors:Array<materia.casting.InsertAnchorage.InsertBoltAnchor>,
      pose:AssemblyFrame,
      hardware:Array<Part>,
      cover:Float,
      minimumEmbedment:Float):Bool {
    final slack = 1e-3;
    function inside(x:Float, y:Float, z:Float, grow:Float):Bool return x - grow >= window.min.x + slack
      && y - grow >= window.min.y + slack && z - grow >= window.min.z + slack && x + grow <= window.max.x - slack
      && y + grow <= window.max.y - slack && z + grow <= window.max.z - slack;
    for (anchor in anchors) {
      final hole = spec.holes.filter(value -> value.id == anchor.holeId)[0];
      final bearing = C.bearingFrame(hole, anchor);
      final start = F.transformPoint(bearing, 0, 0, 0);
      final end = F.transformPoint(bearing, 0, 0, minimumEmbedment);
      if (!inside(start.x, start.y, start.z, 0) || !inside(end.x, end.y, end.z, 0)) return false;
    }
    final back = F.inverse(pose);
    for (part in hardware) {
      final bounds = part.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      for (x in [lo.get_x(), hi.get_x()]) {
        for (y in [lo.get_y(), hi.get_y()]) {
          for (z in [lo.get_z(), hi.get_z()]) {
            final corner = F.transformPoint(back, x, y, z);
            if (!inside(corner.x, corner.y, corner.z, cover)) return false;
          }
        }
      }
    }
    return true;
  }
}

/** What the solver keeps between calls. */
private class AnchorSolverMemos {
  public final derived:materia.machine.cache.Memo<InsertAnchorDerivation> =
    materia.machine.cache.Memo<InsertAnchorDerivation>("anchor-derivations", 512);
  public final windows = materia.machine.cache.Memos.parts("anchor-windows", 128);
  public final confirmations = materia.machine.cache.Memo<Bool>("anchor-confirmations", 512);

  public function new() {}
}
