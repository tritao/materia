package machinekit.tooling;

import cadkit.modeling.Part;
import machinekit.assembly.PosedParts;
import machinekit.standard.HexFlangeBolt;
import machinekit.structural.CastInsert;
import machinekit.structural.InsertHoles;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorComponent;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorComponentKind;
import machinekit.tooling.InsertAnchorGeometry.InsertAnchorContext;
import materia.assembly.AssemblyFrames as F;
import materia.casting.InsertAnchorage;
import materia.casting.InsertAnchorage.InsertAnchorageCodec as C;
import materia.casting.InsertSpec;

private class HoleClearanceFailure extends Exception {
  public function new(message:String) super(message);
}

/** Source back-pattern authoring, screw selection, hole-ligament checks, and embedded anchor solids. */
@:allow(machinekit.tooling.InsertAnchorGeometry)
@:allow(machinekit.tooling.InsertAnchorCadReview)
@:allow(machinekit.tooling.InsertAnchorPatternSolver)
class InsertAnchorHardware {
  static final holeClearance = new machinekit.cache.Memo<Null<String>>("anchor-hole-clearance", 512);

  static function backPattern(source:CastInsert,
      thread:cadkit.threads.ThreadSpec,
      rules:InsertAnchorRules,
      points:Array<InsertBackAnchorChoice>):CastInsert {
    var spec = source.insertSpec();
    switch spec.anchorage {
      case Undeclared:
      default:
        throw "Source anchorage is already declared";
    }
    var manufacturing = switch spec.origin {
      case Fabricated(plan):
        plan;
      case Catalogue(_):
        throw "A catalogue insert cannot acquire fabricated back holes";
    };
    var steel = switch materia.casting.InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw "Resolve source anchor stock before authoring back holes: " + reason;
    };
    var stock = materia.casting.InsertFinishing.box(steel);
    if (stock == null) throw "Unsupported non-box source back-hole pattern";
    var choice = InsertHoles.metricThread(thread), anchors:Array<InsertAnchorChoice> = [];
    for (point in points) {
      materia.casting.CastingFeatureCodec.identifier(point.id);
      if (!Math.isFinite(point.xMm + point.yMm)) throw "Anchor coordinates must be finite: " + point.id;
      if (spec.holes.filter(hole -> hole.id == point.id).length > 0) throw "Duplicate source anchor hole: " + point.id;
      var baseHole = InsertHoles.records(InsertHoles.tappedBlind(choice, stock.height,
        source.insertMaterial().grade))[0];
      var hole:materia.casting.InsertHole = {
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
    var selected = choose(spec, rules, anchors), values = source.values().copy();
    values.setToken("holes", InsertHoles.fromNeutral(spec.holes)).setToken("origin",
      materia.project.CanonicalJson.write(materia.casting.InsertOrigin.InsertOriginCodec.record(spec.origin)))
      .setToken("anchorage",
      materia.project.CanonicalJson.write(C.record(selected)));
    return new CastInsert(values);
  }

  static function demand(spec:InsertSpec,
      ruleId:String,
      factor:Float,
      liftingShareN:Float,
      anchorHoleIds:Array<String>):InsertAnchorDemand {
    var occupied = C.occupiedHoleIds(spec.anchorage).concat(anchorHoleIds);
    var loads:Array<{holeId:String, preloadN:Float}> = [];
    for (hole in spec.holes) {
      var thread = hole.thread;
      if (thread != null && occupied.indexOf(hole.id) < 0) loads.push({
        holeId: hole.id,
        preloadN: machinekit.design.ThreadedHolePolicy.assemblyPreloadN(InsertHoles.threadSpec(thread))
      });
    }
    loads.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
    return {
      ruleId: ruleId,
      factor: factor,
      servicePreloads: loads,
      liftingShareN: liftingShareN,
      servicePreloadReference: machinekit.design.ThreadedHolePolicy.ASSEMBLY_PRELOAD_REFERENCE
    };
  }

  static function choose(spec:InsertSpec,
      rules:InsertAnchorRules, choices:Array<InsertAnchorChoice>):InsertAnchorage {
    var anchors:Array<InsertBoltAnchor> = [];
    for (choice in choices) {
      var holes = spec.holes.filter(hole -> hole.id == choice.holeId);
      if (holes.length != 1
        || holes[0].thread == null) throw "Anchor choice requires a declared source tap: " + choice.id;
      var thread = holes[0].thread;
      if (thread == null) throw "Missing source anchor thread";
      var screw = HexFlangeBolt.metric(thread.designation, choice.lengthMm, Steel88);
      anchors.push({
        id: choice.id,
        holeId: choice.holeId,
        insertionMm: choice.insertionMm,
        screw: screwRecord(screw),
        locking: choice.locking
      });
    }
    var result = C.copy(Bolted(rules, anchors));
    C.references(result, spec.body, spec.holes, spec.origin, spec.interfaces);
    return result;
  }

  static function components(spec:InsertSpec):Array<InsertAnchorComponent> {
    var record = InsertSpecCodec.record(spec);
    var source = InsertSpecCodec.snapshot(record), result:Array<InsertAnchorComponent> = [];
    checkedHoleClearance(materia.project.CanonicalJson.write(record), source);
    var holes = materia.casting.InsertStages.holes(source, materia.casting.InsertStages.InsertStage.BeforeCasting);
    switch source.anchorage {
      case Undeclared, CatalogueRetention:
      case Bolted(_, anchors):
        for (anchor in anchors) {
          var matches = holes.filter(hole -> hole.id == anchor.holeId);
          if (matches.length != 1) throw "Missing physical pre-cast anchor hole: " + anchor.id;
          var hole = matches[0],
            service = source.holes.filter(h -> h.id == anchor.holeId)[0],
            bearing = C.bearingFrame(service,
              anchor);
          var screw = HexFlangeBolt.metric(anchor.screw.thread.designation, anchor.screw.lengthMm, Steel88);
          if (!sameScrew(screwRecord(screw),
            anchor.screw)) throw "Anchor hardware differs from selected standard components: " + anchor.id;
          var headInRaw = F.compose(F.inverse(hole.frame), bearing);
          if (headInRaw.z > 1e-8) throw "Anchor flange intersects pre-cast steel: " + anchor.id;
          var failures = materia.casting.ThreadedFastenerFit.checkIntervals(service,
            service.frame,
            {shankLength: anchor.screw.lengthMm, threadedLength: anchor.screw.threadedLengthMm, bearingFrame: bearing},
            anchor.id).concat(materia.casting.ThreadedFastenerFit.checkIntervals(hole,
            hole.frame,
            {shankLength: anchor.screw.lengthMm, threadedLength: anchor.screw.threadedLengthMm, bearingFrame: bearing},
            anchor.id)).filter(finding -> !finding.passed);
          if (failures.length > 0) throw "Anchor source thread fit fails: "
            + anchor.id + ": " + [for (f in failures) f.message].join("; ");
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

  static function requiredHoleLigament(a:materia.casting.InsertHole,
      b:materia.casting.InsertHole):Float return InsertAnchorSelection.requiredHoleLigament(a, b);

  static function checkedHoleClearance(key:String, spec:InsertSpec):Void {
    var reason = holeClearance.get(key, () -> {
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
    var occupied = C.occupiedHoleIds(spec.anchorage);
    if (occupied.length == 0) return;
    var shapes:Map<String, cadkit.modeling.Part> = [];
    function envelope(hole:materia.casting.InsertHole):cadkit.modeling.Part {
      var cached = shapes.get(hole.id);
      if (cached != null) return cached;
      var shape = machinekit.component.Solids.building([], owned -> {
        function add(radius:Float,
            from:Float, to:Float):Void owned.push(machinekit.design.DesignGeometry.envelope({
              id: hole.id,
              frame: hole.frame,
              volume: CylinderVolume(radius, from, to)
            }));
        add((hole.thread == null ? hole.diameter : hole.thread.majorDiameter) / 2, 0, hole.depth);
        if (hole.counterbore != null) add(hole.counterbore.diameter / 2, 0, hole.counterbore.depth);
        if (hole.relief != null) add(hole.relief.diameter / 2, hole.relief.start, hole.depth);
        return machinekit.component.Solids.union(owned);
      });
      shapes.set(hole.id, shape);
      return shape;
    }
    defer {
      for (shape in shapes) shape.close();
    }
    for (id in occupied) {
      var hole = spec.holes.filter(candidate -> candidate.id == id)[0];
      for (other in spec.holes) if (other.id != id) {
        var minimum = requiredHoleLigament(hole, other);
        @:borrowed var first = envelope(hole), second = envelope(other);
        var firstBounds = first.shape.bounds(), secondBounds = second.shape.bounds();
        var a = firstBounds.get_min(), b = firstBounds.get_max();
        var c = secondBounds.get_min(), d = secondBounds.get_max();
        var dx = Math.max(0, Math.max(a.get_x() - d.get_x(), c.get_x() - b.get_x()));
        var dy = Math.max(0, Math.max(a.get_y() - d.get_y(), c.get_y() - b.get_y()));
        var dz = Math.max(0, Math.max(a.get_z() - d.get_z(), c.get_z() - b.get_z()));
        // Box distance is a lower bound: only definitely separated holes
        // bypass the exact solid distance, including rotated bore spans.
        if (Math.sqrt(dx * dx + dy * dy + dz * dz) >= minimum) continue;
        var measured = first.distance(second);
        if (measured + 1e-7 < minimum) throw new HoleClearanceFailure("Anchor "
          + id + ": source hole " + other.id + " clearance " + measured + " mm; requires " + minimum + " mm");
      }
    }
  }

  static function sameScrew(a:InsertAnchorScrew, b:InsertAnchorScrew):Bool {
    var x = a.thread, y = b.thread;
    return a.partNumber == b.partNumber && a.lengthMm == b.lengthMm && a.threadedLengthMm == b.threadedLengthMm
      && a.headHeightMm == b.headHeightMm && a.headAcrossFlatsMm == b.headAcrossFlatsMm
      && a.flangeDiameterMm == b.flangeDiameterMm && a.flangeThicknessMm == b.flangeThicknessMm
      && a.bearingInnerDiameterMm == b.bearingInnerDiameterMm && a.bearingOuterDiameterMm == b.bearingOuterDiameterMm
      && a.assemblyPreloadN == b.assemblyPreloadN && a.preloadReference == b.preloadReference && x.designation
      == y.designation && x.majorDiameter == y.majorDiameter && x.pitch == y.pitch && x.starts == y.starts
      && x.internal == y.internal && x.toleranceClass == y.toleranceClass && x.hand == y.hand && x.profile == y.profile;
  }

  static function screwRecord(part:HexFlangeBolt):InsertAnchorScrew return {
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
    assemblyPreloadN: machinekit.design.ThreadedHolePolicy.assemblyPreloadN(part.threadSpec()),
    preloadReference: machinekit.design.ThreadedHolePolicy.ASSEMBLY_PRELOAD_REFERENCE
  };

  static function minimumClearancePadSide(diameter:Float,
      thickness:Float,
      material:materia.casting.InsertMaterial):Float {
    var central = machinekit.design.ThreadedHolePolicy.clearance(diameter);
    for (size in availableSizes()) {
      var hole:materia.casting.InsertHole;
      try hole = holeForStock(size, thickness, material) catch (_:Exception) continue;
      var nominal = HexFlangeBolt.catalog().get(size);
      var edge = Math.max(hole.limits.minWall + nominal.diameter / 2, nominal.flangeDiameter / 2);
      var separation = diameter / 2 + nominal.diameter / 2 + Math.max(central.minWall, hole.limits.minWall);
      return Math.max(diameter + 2 * central.minWall, 2 * (edge + separation / Math.sqrt(2)));
    }
    throw "No standard blind anchor thread fits the clearance-pad thickness";
  }

  static function minimumOuterLand(id:String,
      source:CastInsert,
      rule:InsertAnchorPatternRule,
      liftingShareN:Float):{
        x:Float,
        y:Float
      } {
    var sized = InsertAnchorPatternSolver.derive(id, source, rule, FootprintOnly, liftingShareN).insertSpec();
    var raw = switch materia.casting.InsertFinishing.assess(sized.body, sized.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    var stock = materia.casting.InsertFinishing.box(raw);
    if (stock == null) throw "Anchor outer land requires rectangular source steel: " + id;
    var landX = 0.0, landY = 0.0;
    switch sized.anchorage {
      case Bolted(rules, anchors):
        for (anchor in anchors) {
          var hole = sized.holes.filter(h -> h.id == anchor.holeId)[0];
          var margin = anchor.screw.flangeDiameterMm / 2 + rules.minimumCoverMm;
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

  static function availableSizes():Array<String> {
    var catalog = HexFlangeBolt.catalog();
    var sizes = catalog.designations();
    sizes.sort((a, b) -> std.Comparison.compare(catalog.get(a).diameter, catalog.get(b).diameter));
    return sizes;
  }

  static function holeForStock(size:String,
      thickness:Float, material:materia.casting.InsertMaterial):materia.casting.InsertHole {
    var nominal = HexFlangeBolt.catalog().get(size);
    var thread = machinekit.standard.FastenerThreads.coarse(nominal.diameter).mating();
    return InsertHoles.records(InsertHoles.tappedBlind(InsertHoles.metricThread(thread), thickness, material))[0];
  }

  static function embeddedSolids(rows:Array<EmbeddedInsertAnchors>,
      screws:PosedParts):Array<machinekit.structural.BoxMaterialVolume.KeyedSolid> {
    var result:Array<machinekit.structural.BoxMaterialVolume.KeyedSolid> = [];
    for (row in rows) {
      var components:Array<InsertAnchorComponent>;
      try components = InsertAnchorHardware.components(row.spec) catch (error:Exception) throw "Insert "
        + row.owner + ": " + '$error';
      for (hardware in components) {
        var pose = F.compose(row.pose, hardware.pose), screw = hardware.part;
        result.push({key: "anchor|" + screw.geometryKey() + "|" + materia.project.CanonicalJson.write(pose),
          build: () -> {
            var occupancy = screws.posed(screw, pose);
            occupancy.shape.setThreadedFaces([]);
            return occupancy;
          }
        });
      }
    }
    return result;
  }

  static function embeddedParts(rows:Array<EmbeddedInsertAnchors>):Array<Part> {
    var result:Array<Part> = [], cache = new PosedParts();
    try {
      for (row in rows) {
        var components:Array<InsertAnchorComponent>;
        try components = InsertAnchorHardware.components(row.spec) catch (error:Exception) throw "Insert "
          + row.owner + ": " + '$error';
        for (hardware in components) {
          // Named by the insert and its role, so every anchor's faces are told apart on the casting.
          var occupancy = machinekit.component.Solids.named(cache.posed(hardware.part,
            F.compose(row.pose, hardware.pose)), row.owner + "." + hardware.role);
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
