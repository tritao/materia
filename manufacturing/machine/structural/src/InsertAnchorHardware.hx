package materia.machine.structural;

import materia.assembly.AssemblyFrames as F;
import materia.cad.modeling.Part;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;
import materia.machine.assembly.PosedParts;
import materia.machine.standard.HexFlangeBolt;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorComponent;
import materia.machine.structural.InsertAnchorGeometry.InsertAnchorComponentKind;

private class HoleClearanceFailure extends Exception {
  public function new(message:String) super(message);
}

/** Source back-pattern authoring, screw selection, hole-ligament checks, and embedded anchor solids. */
class InsertAnchorHardware {
  @:processWide("bounded thread-safe process-wide memo cache")
  static final holeClearance = materia.machine.cache.Memo<Null<String>>("anchor-hole-clearance", 512);

  internal static function backPattern(source:CastInsert,
      thread:materia.cad.threads.ThreadSpec,
      rules:InsertAnchorRules,
      points:Array<InsertBackAnchorChoice>):CastInsert {
    final spec = source.insertSpec();
    switch spec.anchorage {
      case Undeclared:
      default:
        throw "Source anchorage is already declared";
    }
    final manufacturing = switch spec.origin {
      case Fabricated(plan):
        plan;
      case Catalogue(_):
        throw "A catalogue insert cannot acquire fabricated back holes";
    };
    final steel = switch materia.casting.InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw "Resolve source anchor stock before authoring back holes: " + reason;
    };
    final stock = materia.casting.InsertFinishing.box(steel);
    if (stock == null) throw "Unsupported non-box source back-hole pattern";
    final choice = InsertHoles.metricThread(thread);
    final anchors:Array<InsertAnchorChoice> = [];
    for (point in points) {
      materia.casting.CastingFeatureCodec.identifier(point.id);
      if (!Math.isFinite(point.xMm + point.yMm)) throw "Anchor coordinates must be finite: " + point.id;
      if (spec.holes.any(hole -> hole.id == point.id)) throw "Duplicate source anchor hole: " + point.id;
      final baseHole = InsertHoles.records(InsertHoles.tappedBlind(choice, stock.height,
        source.insertMaterial().grade))[0];
      final hole:materia.casting.InsertHole = {
        id: point.id,
        frame: F.translation(point.xMm, point.yMm, stock.z),
        diameter: baseHole.diameter,
        depth: baseHole.depth,
        extent: baseHole.extent,
        thread: baseHole.thread,
        tapDrill: baseHole.tapDrill,
        threadDepth: baseHole.threadDepth,
        clearanceDiameter: baseHole.clearanceDiameter,
        counterbore: baseHole.counterbore,
        relief: baseHole.relief,
        limits: baseHole.limits
      };
      materia.casting.InsertStages.validateServiceHole(hole, stock);
      spec.holes.push(hole);
      manufacturing.holeRoutes.push({
        holeId: hole.id,
        route: materia.casting.InsertManufacturing.InsertHoleRoute.BeforeCasting
      });
      anchors.push({
        id: point.id,
        holeId: hole.id,
        lengthMm: point.lengthMm,
        insertionMm: point.insertionMm,
        locking: point.locking
      });
    }
    final selected = choose(spec, rules, anchors);
    final values = source.values().copy();
    values.setToken("holes", InsertHoles.fromNeutral(spec.holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin)))
      .setToken("anchorage",
      materia.project.CanonicalJson.write(C.record(selected)));
    return CastInsert(values);
  }

  internal static function demand(spec:InsertSpec,
      ruleId:String,
      factor:Float,
      liftingShareN:Float,
      anchorHoleIds:Array<String>):InsertAnchorDemand {
    final occupied = C.occupiedHoleIds(spec.anchorage).concat(anchorHoleIds);
    final loads:Array<{holeId:String, preloadN:Float}> = [];
    for (hole in spec.holes) {
      final thread = hole.thread;
      if (thread != null && !occupied.contains(hole.id)) {
        loads.push({
          holeId: hole.id,
          preloadN: materia.machine.design.ThreadedHolePolicy.assemblyPreloadN(InsertHoles.threadSpec(thread))
        });
      }
    }
    loads.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
    return {
      ruleId: ruleId,
      factor: factor,
      servicePreloads: loads,
      liftingShareN: liftingShareN,
      servicePreloadReference: materia.machine.design.ThreadedHolePolicy.ASSEMBLY_PRELOAD_REFERENCE
    };
  }

  internal static function choose(spec:InsertSpec,
      rules:InsertAnchorRules, choices:Array<InsertAnchorChoice>):InsertAnchorage {
    final anchors:Array<InsertBoltAnchor> = [];
    for (choice in choices) {
      final holes = spec.holes.filter(hole -> hole.id == choice.holeId);
      if (holes.length != 1
        || holes[0].thread == null) {
        throw "Anchor choice requires a declared source tap: " + choice.id;
      }
      final thread = holes[0].thread;
      if (thread == null) throw "Missing source anchor thread";
      final screw = HexFlangeBolt.metric(thread.designation, choice.lengthMm, Steel88);
      anchors.push({
        id: choice.id,
        holeId: choice.holeId,
        insertionMm: choice.insertionMm,
        screw: screwRecord(screw),
        locking: choice.locking
      });
    }
    final result = C.copy(Bolted(rules, anchors));
    C.references(result, spec.body, spec.holes, spec.origin, spec.interfaces);
    return result;
  }

  internal static function components(spec:InsertSpec):Array<InsertAnchorComponent> {
    final record = InsertSpecCodec.record(spec);
    final source = InsertSpecCodec.snapshot(record);
    final result:Array<InsertAnchorComponent> = [];
    checkedHoleClearance(materia.project.CanonicalJson.write(record), source);
    final holes = materia.casting.InsertStages.holes(source, materia.casting.InsertStages.InsertStage.BeforeCasting);
    if (source.anchorage is Bolted(_, anchors)) {
      for (anchor in anchors) {
        final matches = holes.filter(hole -> hole.id == anchor.holeId);
        if (matches.length != 1) throw "Missing physical pre-cast anchor hole: " + anchor.id;
        final hole = matches[0];
        final service = source.holes.filter(h -> h.id == anchor.holeId)[0];
        final bearing = C.bearingFrame(service,
          anchor);
        final screw = HexFlangeBolt.metric(anchor.screw.thread.designation, anchor.screw.lengthMm, Steel88);
        if (!sameScrew(screwRecord(screw),
          anchor.screw)) {
          throw "Anchor hardware differs from selected standard components: " + anchor.id;
        }
        final headInRaw = F.compose(F.inverse(hole.frame), bearing);
        if (headInRaw.z > 1e-8) throw "Anchor flange intersects pre-cast steel: " + anchor.id;
        final failures = materia.casting.ThreadedFastenerFit.checkIntervals(service,
          service.frame,
          {shankLength: anchor.screw.lengthMm, threadedLength: anchor.screw.threadedLengthMm, bearingFrame: bearing},
          anchor.id).concat(materia.casting.ThreadedFastenerFit.checkIntervals(hole,
          hole.frame,
          {shankLength: anchor.screw.lengthMm, threadedLength: anchor.screw.threadedLengthMm, bearingFrame: bearing},
          anchor.id)).filter(finding -> !finding.passed);
        if (failures.length > 0) {
          throw "Anchor source thread fit fails: "
            + anchor.id + ": " + [for (f in failures) f.message].join("; ");
        }
        result.push({
          role: "bolt" + (result.length + 1),
          anchorId: anchor.id,
          kind: InsertAnchorComponentKind.Bolt,
          part: screw,
          pose: F.compose(bearing, F.inverse(screw.bearingFrame()))
        });
      }
    }
    return result;
  }

  internal static function requiredHoleLigament(a:materia.casting.InsertHole,
      b:materia.casting.InsertHole):Float return InsertAnchorSelection.requiredHoleLigament(a, b);

  static function checkedHoleClearance(key:String, spec:InsertSpec):Void {
    final reason = holeClearance.get(key, () -> {
      try {
        checkHoleClearance(spec);
        return null;
      } catch (error:HoleClearanceFailure) {
        return error.message;
      }
    });
    if (reason != null) throw reason;
  }

  static function checkHoleClearance(spec:InsertSpec):Void {
    final occupied = C.occupiedHoleIds(spec.anchorage);
    if (occupied.length == 0) return;
    final shapes:Map<String, Part> = [];
    @:borrowed function envelope(hole:materia.casting.InsertHole):Part {
      final cached = shapes.get(hole.id);
      if (cached != null) return cached;
      final shape = materia.machine.component.PartRecordings.evaluate(b -> {
        final features:Array<materia.cad.parametric.Feature> = [];
        function add(radius:Float, from:Float, to:Float):Void
          features.push(b.placeFrame(b.cylinderZ(radius, from, to), hole.frame));
        add((hole.thread?.majorDiameter ?? hole.diameter) / 2, 0, hole.depth);
        if (hole.counterbore != null) add(hole.counterbore.diameter / 2, 0, hole.counterbore.depth);
        if (hole.relief != null) add(hole.relief.diameter / 2, hole.relief.start, hole.depth);
        return b.unionAll(features);
      });
      shapes.set(hole.id, shape);
      return shape;
    }
    defer {
      for (shape in shapes) shape.close();
    }
    for (id in occupied) {
      final hole = spec.holes.filter(candidate -> candidate.id == id)[0];
      for (other in spec.holes) {
        if (other.id != id) {
          final minimum = requiredHoleLigament(hole, other);
          final first = envelope(hole);
          final second = envelope(other);
          final firstBounds = first.shape.bounds();
          final secondBounds = second.shape.bounds();
          final a = firstBounds.get_min();
          final b = firstBounds.get_max();
          final c = secondBounds.get_min();
          final d = secondBounds.get_max();
          final dx = Math.max(0, Math.max(a.get_x() - d.get_x(), c.get_x() - b.get_x()));
          final dy = Math.max(0, Math.max(a.get_y() - d.get_y(), c.get_y() - b.get_y()));
          final dz = Math.max(0, Math.max(a.get_z() - d.get_z(), c.get_z() - b.get_z()));
          // Box distance is a lower bound: only definitely separated holes
          // bypass the exact solid distance, including rotated bore spans.
          if (Math.sqrt(dx * dx + dy * dy + dz * dz) >= minimum) continue;
          final measured = first.distance(second);
          if (measured + 1e-7 < minimum) {
            throw HoleClearanceFailure("Anchor "
              + id + ": source hole " + other.id + " clearance " + measured + " mm; requires " + minimum + " mm");
          }
        }
      }
    }
  }

  static function sameScrew(a:InsertAnchorScrew, b:InsertAnchorScrew):Bool {
    final x = a.thread;
    final y = b.thread;
    return a.partNumber == b.partNumber && a.lengthMm == b.lengthMm && a.threadedLengthMm == b.threadedLengthMm
      && a.headHeightMm == b.headHeightMm && a.headAcrossFlatsMm == b.headAcrossFlatsMm
      && a.flangeDiameterMm == b.flangeDiameterMm && a.flangeThicknessMm == b.flangeThicknessMm
      && a.bearingInnerDiameterMm == b.bearingInnerDiameterMm && a.bearingOuterDiameterMm == b.bearingOuterDiameterMm
      && a.assemblyPreloadN == b.assemblyPreloadN && a.preloadReference == b.preloadReference && x.designation
      == y.designation && x.majorDiameter == y.majorDiameter && x.pitch == y.pitch && x.starts == y.starts
      && x.internal == y.internal && x.toleranceClass == y.toleranceClass && x.hand == y.hand && x.profile == y.profile;
  }

  internal static function screwRecord(part:HexFlangeBolt):InsertAnchorScrew return {
    partNumber: part.bom.partNumber,
    thread: InsertHoles.threadRecord(part.threadSpec()),
    lengthMm: part.shankLength(),
    threadedLengthMm: part.threadedLength(),
    headHeightMm: part.spec.headHeight,
    headAcrossFlatsMm: part.spec.acrossFlats,
    flangeDiameterMm: part.spec.flangeDiameter,
    flangeThicknessMm: part.spec.flangeThickness,
    bearingInnerDiameterMm: part.spec.bearingInnerDiameter,
    bearingOuterDiameterMm: part.spec.bearingOuterDiameter,
    assemblyPreloadN: materia.machine.design.ThreadedHolePolicy.assemblyPreloadN(part.threadSpec()),
    preloadReference: materia.machine.design.ThreadedHolePolicy.ASSEMBLY_PRELOAD_REFERENCE
  };

  internal static function minimumClearancePadSide(diameter:Float,
      thickness:Float,
      material:materia.casting.InsertMaterial):Float {
    final central = materia.machine.design.ThreadedHolePolicy.clearance(diameter);
    for (size in availableSizes()) {
      var hole:materia.casting.InsertHole;
      try hole = holeForStock(size, thickness, material) catch (_:Exception) continue;
      final nominal = HexFlangeBolt.catalog().get(size);
      final edge = Math.max(hole.limits.minWall + nominal.diameter / 2, nominal.flangeDiameter / 2);
      final separation = diameter / 2 + nominal.diameter / 2 + Math.max(central.minWall, hole.limits.minWall);
      return Math.max(diameter + 2 * central.minWall, 2 * (edge + separation / Math.sqrt(2)));
    }
    throw "No standard blind anchor thread fits the clearance-pad thickness";
  }

  internal static function minimumOuterLand(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      liftingShareN:Float):{
        x:Float,
        y:Float
      } {
    final sized = InsertAnchorPatternSolver.derive(id, source, rule, FootprintOnly, liftingShareN).insertSpec();
    final raw = switch materia.casting.InsertFinishing.assess(sized.body, sized.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    final stock = materia.casting.InsertFinishing.box(raw);
    if (stock == null) throw "Anchor outer land requires rectangular source steel: " + id;
    var landX = 0.0, landY = 0.0;
    switch sized.anchorage {
      case Bolted(rules, anchors):
        for (anchor in anchors) {
          final hole = sized.holes.filter(h -> h.id == anchor.holeId)[0];
          final margin = anchor.screw.flangeDiameterMm / 2 + rules.minimumCoverMm;
          landX = Math.max(landX,
            Math.max(stock.x - hole.frame.x + margin, hole.frame.x + margin - stock.x - stock.width));
          landY = Math.max(landY,
            Math.max(stock.y - hole.frame.y + margin, hole.frame.y + margin - stock.y - stock.depth));
        }
      default:
        throw "Missing demand-sized anchor pattern: " + id;
    }
    return {x: landX, y: landY};
  }

  internal static function availableSizes():Array<String> {
    final catalog = HexFlangeBolt.catalog();
    final sizes = catalog.designations().copy();
    sizes.sort((a, b) -> std.Comparison.compare(catalog.get(a).diameter, catalog.get(b).diameter));
    return sizes;
  }

  internal static function holeForStock(size:String,
      thickness:Float, material:materia.casting.InsertMaterial):materia.casting.InsertHole {
    final nominal = HexFlangeBolt.catalog().get(size);
    final thread = materia.machine.standard.FastenerThreads.coarse(nominal.diameter).mating();
    return InsertHoles.records(InsertHoles.tappedBlind(InsertHoles.metricThread(thread), thickness, material))[0];
  }

  internal static function embeddedSolids(rows:Array<EmbeddedInsertAnchors>,
      screws:PosedParts):Array<materia.machine.structural.BoxMaterialVolume.KeyedSolid> {
    final result:Array<materia.machine.structural.BoxMaterialVolume.KeyedSolid> = [];
    for (row in rows) {
      var components:Array<InsertAnchorComponent>;
      try components = InsertAnchorHardware.components(row.spec) catch (error:Exception) throw "Insert "
        + row.owner + ": " + '$error';
      for (hardware in components) {
        final pose = F.compose(row.pose, hardware.pose);
        final screw = hardware.part;
        result.push({key: "anchor|" + screw.geometryKey() + "|" + materia.project.CanonicalJson.write(pose),
          build: () -> {
            final occupancy = screws.posed(screw, pose);
            occupancy.shape.setThreadedFaces([]);
            return occupancy;
          }
        });
      }
    }
    return result;
  }

  internal static function embeddedParts(rows:Array<EmbeddedInsertAnchors>):Array<Part> {
    final result:Array<Part> = [];
    final cache = PosedParts();
    try {
      for (row in rows) {
        var components:Array<InsertAnchorComponent>;
        try components = InsertAnchorHardware.components(row.spec) catch (error:Exception) throw "Insert "
          + row.owner + ": " + '$error';
        for (hardware in components) {
          // Named by the insert and its role, so every anchor's faces are told apart on the casting.
          final posed = cache.posed(hardware.part, F.compose(row.pose, hardware.pose));
          var occupancy:Part;
          {
            defer posed.close();
            occupancy = posed.named(row.owner + "." + hardware.role);
          }
          result.push(occupancy);
          // This owned copy represents excluded resin volume, not an external
          // screw machining interface on the resulting casting. Keep the exact
          // B-rep; semantic threads remain on the real component in the BOM.
          occupancy.shape.setThreadedFaces([]);
        }
      }
    } catch (error:Exception) {
      for (part in result) part.close();
      cache.close();
      throw error;
    }
    cache.close();
    return result;
  }
}
