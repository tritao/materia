package machinekit.tooling;

import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;
import machinekit.standard.HexFlangeBolt;
import machinekit.structural.CastInsert;
import machinekit.structural.InsertBodies;
import machinekit.structural.InsertHoles;
import machinekit.tooling.InsertAnchorGeometry.AnchorWindow;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorContext;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorDerivation;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorScreenDefect;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;

/** Memoized anchor pattern derivation, window cropping, and native containment confirmation. */
@:allow(machinekit.tooling.InsertAnchorGeometry)
@:allow(machinekit.tooling.InsertAnchorHardware)
class InsertAnchorPatternSolver {
  static final derived:machinekit.cache.Memo<InsertAnchorDerivation> =
    new machinekit.cache.Memo<InsertAnchorDerivation>("anchor-derivations", 512);
  static final windows = machinekit.cache.Memos.parts("anchor-windows", 128);
  static final confirmations = new machinekit.cache.Memo<Bool>("anchor-confirmations", 512);

  static function derive(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):CastInsert {
    var known = derived.get(derivationKey(source, rule, context, liftingShareN), () -> {
      try return Built(build(source, rule, context, liftingShareN).values().copy()) catch (error:Exception) {
        if ((error is InsertAnchorScreenDefect)) throw error;
        return Failed('$error');
      }
    });
    return switch known {
      case Built(values): new CastInsert(values.copy());
      case Failed(reason): throw "Insert " + id + ": anchor pattern: " + reason;
    };
  }

  static function derivationKey(source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):Null<String> {
    var where = switch context {
      case FootprintOnly: "footprint";
      case Casting(_, pose, bodyKey): bodyKey == null
        ? null : bodyKey + "|" + materia.project.CanonicalJson.write(pose);
    };
    return where == null ? null : source.geometryKey() + "|" + materia.project.CanonicalJson.write(rule)
      + "|" + where + "|" + '$liftingShareN';
  }

  static function build(source:CastInsert,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      liftingShareN:Float):CastInsert {
    InsertAnchorSelection.validateRule(rule);
    if (!Math.isFinite(liftingShareN) || liftingShareN < 0) throw "Invalid source lifting demand";
    var spec = source.insertSpec();
    switch spec.anchorage {
      case Undeclared:
      default:
        throw "Anchor pattern requires unanchored source steel";
    }
    var steel = switch materia.casting.InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    var stock = materia.casting.InsertFinishing.box(steel);
    if (stock == null) throw "Back-face anchor rule requires rectangular steel";
    var choices:Array<InsertAnchorStockChoice> = [], failures:Array<String> = [];
    for (size in InsertAnchorHardware.availableSizes()) {
      if (rule.allowedNominalDiametersMm.indexOf(HexFlangeBolt.catalog().get(size).diameter) < 0) continue;
      var nominal = HexFlangeBolt.catalog().get(size), hole:materia.casting.InsertHole;
      try hole = InsertAnchorHardware.holeForStock(size, stock.height, source.insertMaterial().grade)
      catch (error:Exception) {
        failures.push(size + ": " + '$error');
        continue;
      }
      var insertion = materia.casting.InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
      var lengths = rule.screwLengthsMm.filter(length -> length > insertion && HexFlangeBolt.metric(size,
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
        assemblyPreloadN: machinekit.design.ThreadedHolePolicy.assemblyPreloadN(InsertHoles.threadSpec(hole.thread))
      });
    }
    var window = switch context {
      case FootprintOnly:
        null;
      case Casting(body, pose, bodyKey):
        anchorWindow(body, bodyKey, pose, stock, choices, rule);
    };
    defer {
      if (window != null) window.region.close();
    }
    return selectPattern(source, spec, rule, context, stock, choices, failures, liftingShareN, window);
  }

  static function selectPattern(source:CastInsert,
      spec:InsertSpec,
      rule:InsertAnchorPatternRule,
      context:InsertAnchorContext,
      stock:materia.casting.Box3,
      choices:Array<InsertAnchorStockChoice>,
      failures:Array<String>,
      liftingShareN:Float,
      window:Null<AnchorWindow>):CastInsert {
    var boundary = window == null ? [] : InsertAnchorCadReview.planarBoundary(window.region);
    var tested = new Map<String, Bool>(), screws = new Map<String, InsertAnchorScrew>();
    var candidate = InsertAnchorSelection.select(spec, rule, InsertAnchorHardware.demand(spec,
      rule.id, rule.demandFactor, liftingShareN, []), choices, failures, item -> {
        for (point in item.points) {
          var selected = {
            id: point.id,
            xMm: point.xMm,
            yMm: point.yMm,
            lengthMm: item.lengthMm,
            insertionMm: point.insertionMm,
            locking: point.locking
          };
          var key = item.size + ":" + point.xMm + ":" + point.yMm + ":" + item.lengthMm;
          if (!tested.exists(key)) {
            var screwKey = item.size + ":" + item.lengthMm;
            if (!screws.exists(screwKey)) screws.set(screwKey,
              InsertAnchorHardware.screwRecord(HexFlangeBolt.metric(item.size, item.lengthMm, Steel88)));
            var accepted = switch context {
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
    var selected = [for (point in candidate.points) {
      id: point.id,
      xMm: point.xMm, yMm: point.yMm, lengthMm: candidate.lengthMm, insertionMm: point.insertionMm,
      locking: point.locking
    }];
    var result = InsertAnchorHardware.backPattern(source,
      InsertHoles.threadSpec(candidate.thread), candidate.rules, selected);
    if (!confirmed(result, context, candidate.rules.minimumCoverMm, candidate.rules
      .minimumEmbedmentMm, window))
      throw new InsertAnchorScreenDefect("Analytic anchor screen disagrees with native confirmation; candidate must not fall back");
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
    var radius = 0.0, cover = 0.0, embedment = 0.0, length = 0.0, head = 0.0;
    for (choice in choices) {
      radius = Math.max(radius, choice.flangeDiameter / 2);
      cover = Math.max(cover, rule.coverDiameters * choice.diameter);
      embedment = Math.max(embedment, rule.embedmentDiameters * choice.diameter);
      head = Math.max(head, HexFlangeBolt.catalog().get(choice.size).headHeight);
      for (value in choice.lengths) length = Math.max(length, value);
    }
    var margin = radius + cover;
    var low = stock.z - length - head - margin;
    var high = stock.z + stock.height + embedment + margin;
    var min = {x: stock.x - margin, y: stock.y - margin, z: low};
    var max = {x: stock.x + stock.width + margin, y: stock.y + stock.depth + margin, z: high};
    // The region depends on the keyed casting, the pose and the window alone: each lifting pass and each candidate
    // pattern of one insert crops the same one.
    var key = bodyKey == null ? null : bodyKey + "|" + materia.project.CanonicalJson.write(pose) + "|"
      + materia.project.CanonicalJson.write(min) + "|"
      + materia.project.CanonicalJson.write(max);
    var region = windows.get(key, () -> {
      var scope = new cadkit.modeling.Scope();
      defer scope.close();
      var local = scope.own(Part.box(stock.width + 2 * margin, stock.depth + 2 * margin, high - low));
      var window = scope.own(PosedParts.moved(local,
        F.compose(pose, F.translation(stock.x + stock.width / 2, stock.y + stock.depth / 2, low))));
      var cropped = body.intersect(window);
      return cropped;
    });
    return {region: region, min: min, max: max};
  }

  static function confirmed(source:CastInsert,
      context:InsertAnchorContext,
      cover:Float,
      minimumEmbedment:Float,
      window:Null<AnchorWindow>):Bool {
    var key:Null<String> = null;
    switch context {
      case FootprintOnly:
      case Casting(_, pose, bodyKey):
        var region = window == null ? "body" : materia.project.CanonicalJson.write(window.min) + "|"
          + materia.project.CanonicalJson.write(window.max);
        if (bodyKey != null) key = bodyKey + "|" + materia.project.CanonicalJson.write(pose) + "|"
          + source.geometryKey() + "|" + cover
          + "|" + minimumEmbedment + "|" + region;
    }
    return confirmations.get(key, () -> contained(source, context, cover, minimumEmbedment, window));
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
        var owned:Array<Part> = [], accepted = true, bolts = new PosedParts();
        function keep(part:Part):Part {
          owned.push(part);
          return part;
        }
        try {
          var spec = source.insertSpec();
          var anchors = switch spec.anchorage {
            case Bolted(_, anchors):
              anchors;
            default:
              throw "Missing anchor candidate";
          };
          var exterior = keep(machinekit.assembly.PosedParts.moved(keep(InsertBodies.part(spec.body)), pose));
          var hardware:Array<Part> = [];
          // A pattern's anchors are one screw: build its solid once.
          for (component in InsertAnchorHardware.components(spec)) {
            var shape = keep(bolts.posed(component.part, F.compose(pose, component.pose)));
            shape.shape.setThreadedFaces([]);
            hardware.push(shape);
          }
          var bulk = window != null && insideWindow(window, spec, anchors, pose, hardware, cover,
            minimumEmbedment) ? window.region : body;
          for (anchor in anchors) {
            var hole = spec.holes.filter(value -> value.id == anchor.holeId)[0];
            var bearing = F.compose(pose, C.bearingFrame(hole, anchor));
            if (InsertAnchorCadReview.axialEmbedment(F.transformPoint(bearing,
              0, 0, 0), F.transformVector(bearing, 0, 0, 1), bulk) + 1e-7 < minimumEmbedment) {
              for (part in owned) part.close();
              bolts.close();
              return false;
            }
          }
          // Only the volume, bounds and distance of these results are read, never their operation history: the cached boolean serves them.
          @:borrowed var exposed = keep(keep(Part.fuseAll(hardware)).combineKept(exterior,
            cadkit.modeling.Mode.Subtract));
          if (keep(exposed.combineKept(bulk, cadkit.modeling.Mode.Subtract)).volume() > 1e-6) {
            accepted = false;
          }
          var bounds = exposed.shape.bounds(), lo = bounds.get_min(), hi = bounds.get_max();
          if (accepted) for (index in 0...bulk.shape.subshapeCount(CadKit.ShapeKind.Face)) {
            var face = bulk.shape.subshape(CadKit.ShapeKind.Face, index);
            {
              defer face.close();
              var other = face.bounds(), a = other.get_min(), b = other.get_max();
              var dx = Math.max(0, Math.max(lo.get_x() - b.get_x(), a.get_x() - hi.get_x()));
              var dy = Math.max(0, Math.max(lo.get_y() - b.get_y(), a.get_y() - hi.get_y()));
              var dz = Math.max(0, Math.max(lo.get_z() - b.get_z(), a.get_z() - hi.get_z()));
              // Enclosing bounds supply a conservative distance lower bound;
              // only near faces need the actual surface-distance solve.
              if (dx * dx + dy * dy + dz * dz < cover * cover && exposed.shape.distance(face) + 1e-7 < cover) {
                accepted = false;
              }
            }
            if (!accepted) break;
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
    var slack = 1e-3;
    function inside(x:Float, y:Float, z:Float, grow:Float):Bool return x - grow >= window.min.x + slack
      && y - grow >= window.min.y + slack && z - grow >= window.min.z + slack && x + grow <= window.max.x - slack
      && y + grow <= window.max.y - slack && z + grow <= window.max.z - slack;
    for (anchor in anchors) {
      var hole = spec.holes.filter(value -> value.id == anchor.holeId)[0];
      var bearing = C.bearingFrame(hole, anchor);
      var start = F.transformPoint(bearing, 0, 0, 0), end = F.transformPoint(bearing, 0, 0, minimumEmbedment);
      if (!inside(start.x, start.y, start.z, 0) || !inside(end.x, end.y, end.z, 0)) return false;
    }
    var back = F.inverse(pose);
    for (part in hardware) {
      var bounds = part.shape.bounds(), lo = bounds.get_min(), hi = bounds.get_max();
      for (x in [lo.get_x(), hi.get_x()]) for (y in [lo.get_y(), hi.get_y()]) for (z in [lo.get_z(), hi.get_z()]) {
        var corner = F.transformPoint(back, x, y, z);
        if (!inside(corner.x, corner.y, corner.z, cover)) return false;
      }
    }
    return true;
  }
}
