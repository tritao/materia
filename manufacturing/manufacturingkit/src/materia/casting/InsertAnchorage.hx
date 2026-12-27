package materia.casting;

import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames as F;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.casting.InsertHole;
import materia.casting.InsertHole.HoleExtent;
import materia.casting.InsertHole.InsertThread;
import materia.casting.InsertHole.InsertThreadProfile;
import materia.tooling.ToolingDiagnostic.ToolingCheckStatus;
import materia.tooling.ToolingDiagnostic.ToolingSeverity;
import materia.tooling.ToolingValidation;
import materia.tooling.casting.CastingToolingInput;

/** ISO 4162 Type F class 8.8 hardware facts copied from the standard component.
 * The assembly preload is a steel-side sizing limit, never mix capacity. */
typedef InsertAnchorScrew = {
  var partNumber:String;
  var thread:InsertThread;
  var lengthMm:Float;
  var threadedLengthMm:Float;
  var headHeightMm:Float;
  var headAcrossFlatsMm:Float;
  var flangeDiameterMm:Float;
  var flangeThicknessMm:Float;
  var bearingInnerDiameterMm:Float;
  var bearingOuterDiameterMm:Float;
  var assemblyPreloadN:Float;
  var preloadReference:String;
}

typedef InsertAnchorDemand = {
  var ruleId:String;
  var factor:Float;
  var servicePreloads:Array<{holeId:String, preloadN:Float}>;
  var servicePreloadReference:String;
  var liftingShareN:Float;
}

enum InsertAnchorLock {
  Shoulder;
  RetainingCompound(reference:CastingInput.CastingTextInput);
}

/** Limits are source design rules, not unverified evidence or implicit defaults.
 * Embedment and cover refer to the surrounding casting's exposed boundary and
 * must be qualified with that geometry, not estimated from the insert thickness.
 */
typedef InsertAnchorRules = {
  var demand:InsertAnchorDemand;
  var minimumEmbedmentMm:Float;
  var minimumBearingAreaMm2:Float;
  var minimumSpacingMm:Float;
  var minimumCoverMm:Float;
}

typedef InsertBoltAnchor = {
  var id:String;
  var holeId:String;
  /** Tip insertion measured from the source finished-steel hole entry.
   * Finishing stock never counts toward permanent thread engagement. */
  var insertionMm:Float;
  var screw:InsertAnchorScrew;
  var locking:InsertAnchorLock;
}

enum InsertAnchorage {
  Undeclared;
  Bolted(rules:InsertAnchorRules, anchors:Array<InsertBoltAnchor>);
  CatalogueRetention;
}

class InsertAnchorageCodec {
  public static function copy(body:InsertAnchorage):InsertAnchorage return snapshot(record(body));

  public static function snapshot(raw:std.json.JsonValue):InsertAnchorage {
    final obj = CastingRecordCodec.requireObject(raw, "insert anchorage");
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "undeclared":
        CastingRecordCodec.jsonFields(obj, ["kind"]);
        Undeclared;
      case "catalogue-retention":
        CastingRecordCodec.jsonFields(obj, ["kind"]);
        CatalogueRetention;
      case "bolted":
        CastingRecordCodec.jsonFields(obj, ["kind", "rules", "anchors"]);
        final r = CastingRecordCodec.requireFieldObject(obj, "rules", "anchor rules");
        CastingRecordCodec.jsonFields(r,
          ["demand", "minimumEmbedmentMm", "minimumBearingAreaMm2", "minimumSpacingMm", "minimumCoverMm"]);
        final d = CastingRecordCodec.requireFieldObject(r, "demand", "anchor demand");
        CastingRecordCodec.jsonFields(d,
          ["ruleId", "factor", "servicePreloads", "servicePreloadReference", "liftingShareN"]);
        final loads:Array<{holeId:String, preloadN:Float}> = [];
        final loadIds:Map<String, Bool> = [];
        for (loadValue in CastingRecordCodec.jsonArray(d, "servicePreloads")) {
          final load = CastingRecordCodec.requireObject(loadValue, "anchor service preload");
          CastingRecordCodec.jsonFields(load, ["holeId", "preloadN"]);
          final holeId = CastingRecordCodec.jsonString(load, "holeId");
          CastingFeatureCodec.identifier(holeId);
          if (loadIds.exists(holeId)) throw "Duplicate anchor service preload: " + holeId;
          loadIds.set(holeId, true);
          loads.push({holeId: holeId, preloadN: positive(load, "preloadN")});
        }
        loads.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
        final lifting = CastingRecordCodec.jsonNumber(d, "liftingShareN");
        final factor = positive(d, "factor");
        if (lifting < 0 || factor < 1) throw "Invalid anchor design demand";
        final demand:InsertAnchorDemand = {
          ruleId: text(d, "ruleId"),
          factor: factor,
          servicePreloads: loads,
          servicePreloadReference: text(d, "servicePreloadReference"),
          liftingShareN: lifting
        };
        final rules:InsertAnchorRules = {
          demand: demand,
          minimumEmbedmentMm: positive(r, "minimumEmbedmentMm"),
          minimumBearingAreaMm2: positive(r, "minimumBearingAreaMm2"),
          minimumSpacingMm: positive(r, "minimumSpacingMm"),
          minimumCoverMm: positive(r, "minimumCoverMm")
        };
        final anchors:Array<InsertBoltAnchor> = [];
        final ids:Map<String, Bool> = [];
        final holes:Map<String, Bool> = [];
        for (aValue in CastingRecordCodec.jsonArray(obj, "anchors")) {
          final a = CastingRecordCodec.requireObject(aValue, "insert bolt anchor");
          CastingRecordCodec.jsonFields(a, ["id", "holeId", "insertionMm", "screw", "locking"]);
          final id = CastingRecordCodec.jsonString(a, "id");
          final holeId = CastingRecordCodec.jsonString(a, "holeId");
          CastingFeatureCodec.identifier(id);
          CastingFeatureCodec.identifier(holeId);
          if (ids.exists(id) || holes.exists(holeId)) throw "Duplicate anchor ID or source hole: " + id;
          ids.set(id, true);
          holes.set(holeId, true);
          final s = CastingRecordCodec.requireFieldObject(a, "screw", "anchor screw");
          CastingRecordCodec.jsonFields(s,
            [
              "partNumber",
              "thread",
              "lengthMm",
              "threadedLengthMm",
              "headHeightMm",
              "headAcrossFlatsMm",
              "flangeDiameterMm",
              "flangeThicknessMm",
              "bearingInnerDiameterMm",
              "bearingOuterDiameterMm",
              "assemblyPreloadN",
              "preloadReference"
            ]);
          final threadRaw = CastingRecordCodec.jsonField(s, "thread");
          final thread = InsertThreadCodec.snapshot(threadRaw ?? std.json.JsonValue.Null);
          if (thread.internal || thread.profile
            != InsertThreadProfile.Metric) {
            throw "Anchor requires an external metric ISO 4162 class 8.8 bolt: " + id;
          }
          final screw:InsertAnchorScrew = {
            partNumber: text(s, "partNumber"),
            thread: thread,
            lengthMm: positive(s, "lengthMm"),
            threadedLengthMm: positive(s, "threadedLengthMm"),
            headHeightMm: positive(s, "headHeightMm"),
            headAcrossFlatsMm: positive(s, "headAcrossFlatsMm"),
            flangeDiameterMm: positive(s, "flangeDiameterMm"),
            flangeThicknessMm: positive(s, "flangeThicknessMm"),
            bearingInnerDiameterMm: positive(s, "bearingInnerDiameterMm"),
            bearingOuterDiameterMm: positive(s, "bearingOuterDiameterMm"),
            assemblyPreloadN: positive(s, "assemblyPreloadN"),
            preloadReference: text(s, "preloadReference")
          };
          if (screw.flangeThicknessMm >= screw.headHeightMm || screw.headAcrossFlatsMm <= thread.majorDiameter
            || screw.threadedLengthMm > screw.lengthMm || screw.bearingInnerDiameterMm < thread.majorDiameter
            || screw.bearingOuterDiameterMm <= screw.bearingInnerDiameterMm
            || screw.flangeDiameterMm < screw.bearingOuterDiameterMm || screw.flangeDiameterMm
            < screw.headAcrossFlatsMm / Math.cos(Math.PI / 6)) {
            throw "Inconsistent anchor hardware: " + id;
          }
          final lockRaw = CastingRecordCodec.jsonField(a, "locking");
          final locking = readLock(lockRaw ?? std.json.JsonValue.Null);
          final insertion = positive(a, "insertionMm");
          if (insertion >= screw.lengthMm) throw "Anchor flange must remain outside the insert entry: " + id;
          anchors.push({id: id, holeId: holeId, insertionMm: insertion, screw: screw, locking: locking});
        }
        if (anchors.length == 0 || anchors.length > 256) throw "Bolted anchorage requires 1..256 anchors";
        anchors.sort((a, b) -> std.Comparison.compare(a.id, b.id));
        Bolted(rules, anchors);
      default:
        throw "Unknown insert anchorage kind";
    };
  }

  public static function record(value:InsertAnchorage):std.json.JsonValue return switch value {
    case Undeclared:
      materia.project.CanonicalJson.toJsonValue({kind: "undeclared"});
    case CatalogueRetention:
      materia.project.CanonicalJson.toJsonValue({kind: "catalogue-retention"});
    case Bolted(rules, anchors):
      materia.project.CanonicalJson.toJsonValue({
        kind: "bolted",
        rules: rules,
        anchors: [for (anchor in anchors) {
          id: anchor.id, holeId: anchor.holeId,
          insertionMm: anchor.insertionMm, screw: anchor.screw, locking: lockingRecord(anchor.locking)
        }]
      });
  };

  public static function lockingRecord(value:InsertAnchorLock):std.json.JsonValue return switch value {
    case Shoulder:
      materia.project.CanonicalJson.toJsonValue({kind: "shoulder"});
    case RetainingCompound(reference):
      materia.project.CanonicalJson.toJsonValue({
        kind: "retaining-compound",
        reference: CastingInput.CastingInputs.textRecord(reference)
      });
  };
  static function readLock(raw:std.json.JsonValue):InsertAnchorLock {
    final obj = raw.asObject();
    if (obj == null) throw "Invalid casting text: kind";
    return switch CastingRecordCodec.jsonString(obj, "kind") {
      case "shoulder":
        CastingRecordCodec.jsonFields(obj, ["kind"]);
        Shoulder;
      case "retaining-compound":
        CastingRecordCodec.jsonFields(obj, ["kind", "reference"]);
        final refRaw = CastingRecordCodec.jsonField(obj, "reference");
        RetainingCompound(CastingInput.CastingInputs.text(refRaw ?? std.json.JsonValue.Null));
      default:
        throw "Unknown anchor locking method";
    };
  }

  public static function references(value:InsertAnchorage,
      body:InsertSpec.InsertBody,
      holes:Array<InsertHole>,
      origin:InsertOrigin,
      interfaces:Array<InterfaceRequirement>):Void {
    switch value {
      case Undeclared:
      case CatalogueRetention:
        switch origin {
          case Catalogue(_):
          default:
            throw "Catalogue retention requires a catalogue insert";
        }
        switch body {
          case CrimpedSocket(_, _):
          default:
            throw "Catalogue retention requires declared product retention geometry";
        }
      case Bolted(rules, anchors):
        var back:Null<Float> = null;
        var stock:Null<Box3> = null;
        if (InsertFinishing.assess(body, interfaces) is Resolved(steel)) {
          back = steel.pose.z;
          stock = InsertFinishing.box(steel);
        }
        for (anchor in anchors) {
          final matches = holes.filter(hole -> hole.id == anchor.holeId);
          if (matches.length != 1) throw "Unknown anchor source hole: " + anchor.holeId;
          final hole = matches[0];
          final normal = F.transformVector(hole.frame, 0, 0, 1);
          if (hole.extent != HoleExtent.Blind
            || hole.thread == null) {
            throw "Anchor requires a blind source tap: " + anchor.id;
          }
          if ((back != null && Math.abs(hole.frame.z - back) > 1e-8) || Math.abs(normal.x) > 1e-10 || Math.abs(normal.y)
            > 1e-10 || normal.z < 1 - 1e-10) {
            throw "Anchor source hole must enter the insert back face: " + anchor.id;
          }
          if (stock != null) {
            try InsertStages.validateServiceHole(hole,
              stock) catch (error:Exception) throw "Anchor " + anchor.id + ": " + '$error';
          }
          final internal = hole.thread;
          if (internal == null) throw "Missing anchor thread";
          final external = anchor.screw.thread;
          if (internal.majorDiameter != external.majorDiameter
            || internal.pitch != external.pitch || internal.starts != external.starts || internal.hand != external.hand
            || internal.profile != external.profile) {
            throw "Anchor screw differs from its source thread: " + anchor.id;
          }
          if (origin is Fabricated(manufacturing)) {
            if (manufacturing.holeRoutes.count(route -> route.holeId == hole.id
              && route.route == InsertManufacturing.InsertHoleRoute.BeforeCasting)
              != 1) {
              throw "Anchor source hole must be drilled before casting: " + anchor.id;
            }
          }
        }
        final occupied = [for (anchor in anchors) anchor.holeId];
        for (load in rules.demand.servicePreloads) {
          final service = holes.filter(h -> h.id == load.holeId && h.thread != null);
          if (service.length != 1
            || occupied.contains(load.holeId)) {
            throw "Unknown anchor service preload hole: " + load.holeId;
          }
        }
        for (hole in holes) {
          if (hole.thread != null
            && !occupied.contains(hole.id) && rules.demand.servicePreloads.count(load -> load.holeId
            == hole.id) != 1) {
            throw "Missing anchor service preload: " + hole.id;
          }
        }
    }
  }

  public static function occupiedHoleIds(value:InsertAnchorage):Array<String> return switch value {
    case Bolted(_, anchors):
      [for (anchor in anchors) anchor.holeId];
    case Undeclared, CatalogueRetention:
      [];
  };

  public static function bearingFrame(hole:InsertHole,
      anchor:InsertBoltAnchor):AssemblyFrame return F.compose(hole.frame,
    F.translation(0, 0, anchor.insertionMm - anchor.screw.lengthMm));

  public static function demandN(rules:InsertAnchorRules):Float {
    var result = rules.demand.liftingShareN;
    for (load in rules.demand.servicePreloads) result += load.preloadN;
    return result * rules.demand.factor;
  }
  public static function bearingArea(screw:InsertAnchorScrew):Float return Math.PI / 4 * (screw.bearingOuterDiameterMm
    * screw.bearingOuterDiameterMm - screw.bearingInnerDiameterMm * screw.bearingInnerDiameterMm);

  static function positive(obj:std.json.JsonObject, name:String):Float {
    final n = CastingRecordCodec.jsonNumber(obj, name);
    if (n <= 0) throw "Invalid anchor dimension: " + name;
    return n;
  }
  static function text(obj:std.json.JsonObject, name:String):String {
    final s = CastingRecordCodec.jsonString(obj, name);
    if (s.trim() == ""
      || materia.assembly.AssemblyCodec.containsNul(s)) {
      throw "Invalid anchor reference: " + name;
    }
    return s;
  }
}

typedef InsertAnchorPatternRule = {
  var id:String;
  var demandFactor:Float;
  var maximumCount:Int;
  var liftingLoadPaths:Int;
  var gravityMps2:Float;
  var minimumCount:Int;
  var maximumPitchInShortWidths:Float;
  var embedmentDiameters:Float;
  var coverDiameters:Float;
  var spacingDiameters:Float;
  var screwLengthsMm:Array<Float>;
  var allowedNominalDiametersMm:Array<Float>;
}

typedef InsertAnchorChoice = {
  var id:String;
  var holeId:String;
  var lengthMm:Float;
  var insertionMm:Float;
  var locking:InsertAnchorLock;
}

typedef InsertBackAnchorChoice = {
  var id:String;
  var xMm:Float;
  var yMm:Float;
  var lengthMm:Float;
  var insertionMm:Float;
  var locking:InsertAnchorLock;
}

typedef EmbeddedInsertAnchors = {
  var owner:String;
  var pose:AssemblyFrame;
  var spec:InsertSpec;
}

/** Derived source occupancy, copied from the owning inserts when a foundation
 * is built. It is never a second independent anchor layout or a box substitute. */
class EmbeddedAnchors {
  /** Exact nominal cylinder/external-hex moments of the declared hardware.
   * exposedOnly removes the shank portion inside the rectangular steel blank;
   * otherwise returns the metal added to the steel union (thread-envelope
   * overlap is counted once). Callers qualify containment with source CAD. */
  public static function moments(spec:InsertSpec, exposedOnly:Bool):{
    volume:Float,
    center:{x:Float, y:Float, z:Float}
  } {
    var volume = 0.0, mx = 0.0, my = 0.0, mz = 0.0;
    function add(v:Float, frame:AssemblyFrame, z:Float):Void {
      final p = materia.assembly.AssemblyFrames.transformPoint(frame, 0, 0, z);
      volume += v;
      mx += v * p.x;
      my += v * p.y;
      mz += v * p.z;
    }
    if (spec.anchorage is Bolted(_, anchors)) {
      for (anchor in anchors) {
        final hole = spec.holes.filter(h -> h.id == anchor.holeId)[0];
        final frame = InsertAnchorage.InsertAnchorageCodec.bearingFrame(hole, anchor);
        final screw = anchor.screw;
        final shankLength = exposedOnly ? -frame.z : screw.lengthMm;
        if (shankLength < 0 || shankLength > screw.lengthMm) throw "Invalid anchor exposure: " + anchor.id;
        add(Math.PI * Math.pow(screw.thread.majorDiameter / 2, 2) * shankLength, frame, shankLength / 2);
        add(Math.PI * Math.pow(screw.flangeDiameterMm / 2, 2) * screw.flangeThicknessMm,
          frame,
          -screw.flangeThicknessMm / 2);
        final hexHeight = screw.headHeightMm - screw.flangeThicknessMm;
        add(Math.sqrt(3) / 2 * screw.headAcrossFlatsMm * screw.headAcrossFlatsMm * hexHeight,
          frame,
          -screw.flangeThicknessMm - hexHeight / 2);
        if (!exposedOnly) {
          final raw = InsertStages.holes(spec, InsertStages.InsertStage.BeforeCasting).filter(h -> h.id == hole.id)[0];
          final end = hole.frame.z + anchor.insertionMm;
          final events = [0.0, end];
          if (raw.counterbore != null && raw.counterbore.depth < end) events.push(raw.counterbore.depth);
          if (raw.relief != null && raw.relief.start < end) events.push(raw.relief.start);
          std.Comparison.sort(events);
          for (index in 0...events.length - 1) {
            final low = events[index], high = events[index + 1], mid = (low + high) / 2;
            var diameter = raw.diameter;
            if (raw.counterbore != null && mid < raw.counterbore.depth) {
              diameter = Math.max(diameter,
                raw.counterbore.diameter);
            }
            if (raw.relief != null && mid >= raw.relief.start) diameter = Math.max(diameter, raw.relief.diameter);
            final overlap = Math.PI / 4 * Math.max(0,
              screw.thread.majorDiameter * screw.thread.majorDiameter - diameter * diameter) * (high - low);
            add(-overlap, raw.frame, mid);
          }
        }
      }
    }
    return {
      volume: volume,
      center: volume == 0 ? {
        x: 0.0, y: 0.0, z: 0.0
      }
        : {x: mx / volume, y: my / volume, z: mz / volume}
    };
  }

  public static function snapshot(raw:std.json.JsonValue):Array<EmbeddedInsertAnchors> {
    final rows = raw.asList();
    if (rows == null) throw "Invalid embedded anchor list";
    final result:Array<EmbeddedInsertAnchors> = [];
    final seen:Map<String, Bool> = [];
    if (rows.length > 512) throw "Too many embedded anchor owners";
    for (rowValue in rows) {
      final row = CastingRecordCodec.requireObject(rowValue, "embedded anchor owner");
      CastingRecordCodec.jsonFields(row, ["owner", "pose", "spec"]);
      final owner = CastingRecordCodec.jsonString(row, "owner");
      CastingFeatureCodec.identifier(owner);
      if (seen.exists(owner)) throw "Duplicate embedded anchor owner: " + owner;
      seen.set(owner, true);
      final specRaw = CastingRecordCodec.jsonField(row, "spec");
      final spec = InsertSpec.InsertSpecCodec.snapshot(specRaw ?? std.json.JsonValue.Null);
      switch spec.anchorage {
        case Bolted(_, _):
        default:
          throw "Embedded hardware requires bolted source anchorage: " + owner;
      }
      result.push({
        owner: owner,
        pose: CastingRecordCodec.jsonFrame(CastingRecordCodec.jsonField(row, "pose")),
        spec: spec
      });
    }
    result.sort((a, b) -> std.Comparison.compare(a.owner, b.owner));
    return result;
  }
  public static function records(rows:Array<EmbeddedInsertAnchors>):Array<std.json.JsonValue> {
    final raw = std.json.JsonValue.List([for (row in rows) materia.project.CanonicalJson.toJsonValue({
      owner: row.owner, pose: materia.assembly.AssemblyFrames.record(row.pose),
      spec: InsertSpec.InsertSpecCodec.record(row.spec)
    })]);
    return [for (row in snapshot(raw)) materia.project.CanonicalJson.toJsonValue({
      owner: row.owner, pose: materia.assembly.AssemblyFrames.record(row.pose),
      spec: InsertSpec.InsertSpecCodec.record(row.spec)
    })];
  }
}

/** Source geometry/rules are independent of pull-out capacity and process evidence. */
class InsertAnchorageChecks {
  public static inline final BEARING_MODEL = "projected-bearing-area-times-allowable-stress-v1";
  public static inline final CONE_MODEL = "45-degree-projected-cone-area-times-tensile-strength-v1";

  /** Elementary force = stress x area. The 45-degree cone and equal load
   * sharing are explicit in-house screening assumptions, not EN 1992-4 or a
   * concrete-anchor certification. Exact circle union removes double-counted
   * overlap; no empirical edge/group factor is introduced. */
  public static function materialChecks(insert:CastingToolingInput.CastingToolingInsert,
      facts:Array<{anchorId:String, bearingAreaMm2:Float, embedmentMm:Float}>,
      bearingStrengthMPa:CastingInput,
      tensileStrengthMPa:CastingInput):Array<ToolingValidation> {
    for (value in [bearingStrengthMPa, tensileStrengthMPa]) {
      switch value {
        case Known(strength):
          if (!Math.isFinite(strength) || strength <= 0) throw "Mix anchor strengths must be positive";
        case Unresolved(reason):
          if (reason.trim() == "") throw "Missing unresolved mix strength reason";
      }
    }
    final result:Array<ToolingValidation> = [];
    if (insert.anchorage is Bolted(rules, anchors)) {
      if (facts.length != anchors.length) throw "Anchor capacity geometry differs from source: " + insert.id;
      final circles:Array<{x:Float, y:Float, radius:Float}> = [];
      for (anchor in anchors) {
        final matches = facts.filter(fact -> fact.anchorId == anchor.id);
        if (matches.length != 1) throw "Missing/duplicate anchor capacity geometry: " + insert.id + "/" + anchor.id;
        final fact = matches[0];
        if (!Math.isFinite(fact.bearingAreaMm2 + fact.embedmentMm) || fact.bearingAreaMm2 < 0
          || fact.embedmentMm < 0) {
          throw "Invalid anchor capacity geometry: " + insert.id + "/" + anchor.id;
        }
        final hole = insert.holes.filter(h -> h.id == anchor.holeId)[0];
        circles.push({x: hole.frame.x, y: hole.frame.y, radius: fact.embedmentMm});
      }
      final projected = projectedConeUnionArea(circles), load = InsertAnchorageCodec.demandN(rules) / anchors.length;
      for (index in 0...anchors.length) {
        final anchor = anchors[index], fact = facts.filter(value -> value.anchorId == anchor.id)[0];
        final bearing = Math.min(InsertAnchorageCodec.bearingArea(anchor.screw), fact.bearingAreaMm2);
        // Each anchor receives no more than its own cone, nor more than an
        // equal share of the union. Summed credit cannot exceed the union.
        final cone = Math.min(Math.PI * fact.embedmentMm * fact.embedmentMm, projected / anchors.length);
        final prefix = "tooling.insert.anchorage." + insert.id + "." + anchor.id + ".capacity.";
        for (item in [
          {name: "bearing", area: bearing, strength: bearingStrengthMPa, model: BEARING_MODEL},
          {name: "cone", area: cone, strength: tensileStrengthMPa, model: CONE_MODEL}
        ]) {
          final status = item.area <= 0 ? ToolingCheckStatus.Fail : switch item.strength {
            case Unresolved(_):
              ToolingCheckStatus.Pending;
            case Known(strength):
              item.area * strength >= load ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail;
          };
          final strengthText = switch item.strength {
            case Unresolved(reason):
              "unresolved cured-mix strength (" + reason + ")";
            case Known(strength):
              strength + " MPa";
          };
          final message = item.model + ": " + item.area
            + " mm2 x " + strengthText + "; demand " + load + " N per anchor; required strength " + (item.area
            > 0 ? '${load / item.area}' : "undefined") + " MPa.";
          final finding = status == ToolingCheckStatus.Pending ? ToolingReadiness.pending(prefix + item.name,
            [insert.id],
            message) : record(prefix + item.name,
            insert.id,
            status,
            message);
          finding.affectedIds.push(anchor.id);
          result.push(finding);
        }
      }
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }

  /** Exact projected circle-union area from exposed circular arcs (Green's
   * theorem). This handles multiple/triple overlaps without pairwise area
   * subtraction, sampling or an interaction coefficient. */
  public static function projectedConeUnionArea(input:Array<{x:Float, y:Float, radius:Float}>):Float {
    if (input.length == 0) return 0;
    final circles = input.copy();
    circles.sort((a,
      b) -> if (a.x != b.x) std.Comparison.compare(a.x, b.x) else if (a.y != b.y) std.Comparison.compare(a.y,
      b.y) else std.Comparison.compare(a.radius,
      b.radius));
    var originX = circles[0].x, originY = circles[0].y, area = 0.0, tau = 2 * Math.PI;
    for (index in 0...circles.length) {
      var c = circles[index], intervals:Array<{a:Float, b:Float}> = [], covered = false;
      if (!Math.isFinite(c.x + c.y + c.radius) || c.radius < 0) throw "Invalid projected anchor cone";
      if (c.radius == 0) continue;
      for (other in 0...circles.length) {
        if (index != other) {
          final q = circles[other], dx = q.x - c.x, dy = q.y - c.y, d = Math.sqrt(dx * dx + dy * dy);
          if (d + c.radius <= q.radius && (c.radius != q.radius || d != 0 || other < index)) {
            covered = true;
            break;
          }
          if (d == 0 || d >= c.radius + q.radius || d + q.radius <= c.radius) continue;
          final half = Math.acos(Math.max(
            -1,
            Math.min(1, (c.radius * c.radius + d * d - q.radius * q.radius) / (2 * c.radius * d))));
          var middle = Math.atan2(dy, dx), start = middle - half, finish = middle + half;
          while (start < 0) {
            start += tau;
            finish += tau;
          }
          while (start >= tau) {
            start -= tau;
            finish -= tau;
          }
          intervals.push({a: start, b: Math.min(tau, finish)});
          if (finish > tau) intervals.push({a: 0, b: finish - tau});
        }
      }
      if (covered) continue;
      intervals.sort((a, b) -> std.Comparison.compare(a.a, b.a));
      function integral(from:Float, to:Float):Float return 0.5 * (c.radius * c.radius * (to - from) + c.radius * (c.x
        - originX) * (Math.sin(to) - Math.sin(from)) - c.radius * (c.y - originY) * (Math.cos(to) - Math.cos(from)));
      var end = 0.0;
      for (interval in intervals) {
        if (interval.a > end) area += integral(end, interval.a);
        end = Math.max(end, interval.b);
      }
      if (end < tau) area += integral(end, tau);
    }
    return Math.max(0, area);
  }

  public static function check(insert:CastingToolingInput.CastingToolingInsert):Array<ToolingValidation> {
    final result:Array<ToolingValidation> = [];
    final prefix = "tooling.insert.anchorage." + insert.id;
    final holes = insert.holes;
    switch insert.anchorage {
      case Undeclared:
        result.push(ToolingReadiness.pending(prefix + ".source",
          [insert.id],
          "Declare source anchorage: normally blind back-face taps with bolted bearing anchors."));
      case CatalogueRetention:
        result.push(ToolingReadiness.pending(prefix + ".capacity",
          [insert.id],
          "Product retention geometry is declared; compound-specific pull-out/shear evidence is required."));
      case Bolted(rules, anchors):
        var admitted = 0.0;
        for (anchor in anchors) admitted += anchor.screw.assemblyPreloadN;
        final demand = InsertAnchorageCodec.demandN(rules);
        result.push(record(prefix + ".demand",
          insert.id,
          admitted >= demand ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
          "Design demand " + demand + " N; aggregate class-8.8 assembly-preload admission "
          + admitted + " N. This steel/hole-policy screen does not establish mix bearing or breakout capacity."));
        for (anchor in anchors) {
          final source = holes.filter(hole -> hole.id == anchor.holeId);
          if (source.length != 1) throw "Missing pre-cast anchor source hole: " + anchor.id;
          final hole = source[0];
          final bearing = InsertAnchorageCodec.bearingFrame(hole, anchor);
          final key = prefix + "." + anchor.id;
          for (finding in materia.casting.ThreadedFastenerFit.checkIntervals(hole,
            hole.frame,
            {shankLength: anchor.screw.lengthMm, threadedLength: anchor.screw.threadedLengthMm, bearingFrame: bearing},
            anchor.id)) {
            result.push(record(key + "." + finding.code,
              insert.id,
              finding.passed ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
              finding.message));
          }
          final area = InsertAnchorageCodec.bearingArea(anchor.screw);
          result.push(record(key + ".bearing-area",
            insert.id,
            area >= rules.minimumBearingAreaMm2 ? ToolingCheckStatus.Unsupported : ToolingCheckStatus.Fail,
            "Guaranteed Type F flange bearing annulus " + area + " mm2; source minimum " + rules.minimumBearingAreaMm2
            + " mm2. Certify the actual face bearing on resin, excluding steel/tooling contact, before this rule can pass."));
          if (switch anchor.locking {
            case Shoulder: true;
            default: false;
          }) {
            result.push(record(key + ".locking",
              insert.id,
              ToolingCheckStatus.Unsupported,
              "Declare and realize the actual shoulder/stop geometry; no flange-to-insert contact or thread-runout stop is inferred."));
          }
          else {
            final detail = switch anchor.locking {
              case RetainingCompound(reference):
                switch reference {
                  case Known(value):
                    "Process reference: " + value;
                  case Unresolved(reason):
                    reason;
                };
              case Shoulder:
                throw "Unexpected shoulder route";
            };
            result.push(ToolingReadiness.pending(key + ".locking",
              [insert.id],
              detail
              + ". Qualify the retaining process against the actual source anchor; a reference alone is not cure/torque evidence."));
          }
        }
        for (a in 0...anchors.length) {
          for (b in a + 1...anchors.length) {
            final first = anchors[a];
            final second = anchors[b];
            final p = holes.filter(h -> h.id == first.holeId)[0].frame;
            final q = holes.filter(h -> h.id == second.holeId)[0].frame;
            final dx = p.x - q.x;
            final dy = p.y - q.y;
            final gap = Math.sqrt(dx * dx + dy * dy)
              - (first.screw.flangeDiameterMm + second.screw.flangeDiameterMm) / 2;
            result.push(record(prefix + ".spacing." + first.id + "." + second.id,
              insert.id,
              gap >= rules.minimumSpacingMm - 1e-7 ? ToolingCheckStatus.Pass : ToolingCheckStatus.Fail,
              "Clear flange-envelope spacing " + gap + " mm; source minimum " + rules.minimumSpacingMm + " mm."));
          }
        }
        result.push(record(prefix + ".casting-geometry",
          insert.id,
          ToolingCheckStatus.Unsupported,
          "Native anchor occupancy is realized; qualify casting embedment/cover, tooling interference and exact non-box fill before fabrication. No box approximation is credited."));
        result.push(ToolingReadiness.pending(prefix + ".capacity",
          [insert.id],
          "Bolted anchor geometry never establishes compound-specific pull-out/shear capacity; record physical coupon evidence."));
    }
    result.sort((a, b) -> std.Comparison.compare(a.rule, b.rule));
    return result;
  }
  static function record(rule:String, id:String, status:ToolingCheckStatus, message:String):ToolingValidation return {
    rule: rule,
    affectedIds: [id],
    status: status,
    severity: status == ToolingCheckStatus.Pass ? ToolingSeverity.Info : ToolingSeverity.Error,
    message: message,
    evidence: []
  };
}

/** Resolved catalogue facts enter from the native source adapter. Selection and
 * candidate order depend only on these neutral records and the declared rules. */
typedef InsertAnchorStockChoice = {
  var size:String;
  var diameter:Float;
  var flangeDiameter:Float;
  var bearingInnerDiameter:Float;
  var bearingOuterDiameter:Float;
  var hole:InsertHole;
  var assemblyPreloadN:Float;
  var lengths:Array<Float>;
}

typedef InsertAnchorCandidate = {
  var size:String;
  var diameter:Float;
  var thread:InsertThread;
  var rules:InsertAnchorRules;
  var points:Array<InsertBackAnchorChoice>;
  var lengthMm:Float;
  var landMm:Float;
}

class InsertAnchorSelection {
  /** Named source rule shared by the mill and hobber. This is a demand-side
   * design choice; compound capacity still requires the declared material data.
   * Return fresh records so one source cannot mutate another's recipe.
   */
  public static function sourceDemandRule(id:String):InsertAnchorPatternRule return {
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

  /** The same CoM-based source locations used by the castability proposals.
   * They propose attachment positions, not rigging or compound capacity.
   */
  public static function liftingPositions(body:Box3,
      center:{x:Float, y:Float, z:Float},
      count:Int):Array<AssemblyVector> {
    if (count < 1) throw "Lifting pattern needs a positive count";
    final rx = Math.min(center.x - body.x, body.x + body.width - center.x) / 2;
    final ry = Math.min(center.y - body.y, body.y + body.depth - center.y) / 2;
    if (rx <= 0 || ry <= 0) return [];
    return [for (index in 0...count) {
      final angle = 2 * Math.PI * (index + 0.5) / count;
      AssemblyVector(center.x + (count == 1 ? 0 : rx * Math.cos(angle)),
        center.y + (count == 1 ? 0 : ry * Math.sin(angle)), body.z + body.height);
    }];
  }

  public static function validateRule(rule:InsertAnchorPatternRule):Void {
    if (rule == null || rule.minimumCount < 2 || rule.maximumCount < rule.minimumCount
      || rule.maximumCount > 256 || rule.id == null || rule.id.trim() == "" || rule.demandFactor < 1
      || rule.liftingLoadPaths < 1 || rule.gravityMps2 <= 0 || !Math.isFinite(rule.demandFactor + rule.gravityMps2)
      || rule.maximumPitchInShortWidths <= 0 || rule.embedmentDiameters <= 0
      || rule.coverDiameters <= 0 || rule.spacingDiameters <= 0 || !Math.isFinite(rule.maximumPitchInShortWidths
      + rule.embedmentDiameters + rule.coverDiameters + rule.spacingDiameters)
      || rule.screwLengthsMm == null || rule.screwLengthsMm.length == 0 || rule.allowedNominalDiametersMm == null
      || rule.allowedNominalDiametersMm.length == 0) {
      throw "Invalid anchor pattern rule";
    }
    final sizes:Array<Float> = [];
    for (diameter in rule.allowedNominalDiametersMm) {
      if (!Math.isFinite(diameter)
        || diameter <= 0 || sizes.contains(diameter)) {
        throw "Invalid allowed anchor thread diameter";
      }
      sizes.push(diameter);
    }
    for (length in rule.screwLengthsMm) {
      if (!Math.isFinite(length)
        || length <= 0) {
        throw "Invalid declared standard anchor screw length";
      }
    }
  }

  public static function requiredHoleLigament(a:InsertHole,
      b:InsertHole):Float return Math.max(Math.max(a.limits.minWall, b.limits.minWall),
    Math.max(a.limits.minClearance, b.limits.minClearance));

  public static function select(spec:InsertSpec,
      rule:InsertAnchorPatternRule,
      demand:InsertAnchorDemand,
      choices:Array<InsertAnchorStockChoice>,
      failures:Array<String>,
      admit:(InsertAnchorCandidate) -> Bool):InsertAnchorCandidate {
    validateRule(rule);
    final steel = switch InsertFinishing.assess(spec.body, spec.interfaces) {
      case Resolved(result):
        result;
      case Invalid(reason), Unsupported(reason):
        throw [for (issue in reason) issue.message].join("; ");
    };
    final stock = InsertFinishing.box(steel);
    if (stock == null) throw "Back-face anchor rule requires rectangular steel";
    var total = demand.liftingShareN;
    for (load in demand.servicePreloads) total += load.preloadN;
    total *= demand.factor;
    final candidates:Array<InsertAnchorCandidate> = [];
    for (choice in choices) {
      final size = choice.size;
      final diameter = choice.diameter;
      final nominal = choice;
      final hole = choice.hole;
      final lengths = choice.lengths;
      final insertion = InsertHole.InsertHoleCodec.threadLimits(hole).minEngagement;
      final holeThread = hole.thread;
      if (holeThread == null) throw "Missing resolved source anchor thread";
      final edge = Math.max(hole.limits.minWall + diameter / 2, nominal.flangeDiameter / 2);
      // A strip may end on an exposed casting face. Search both the steel
      // policy margin and the flange-plus-cover margin independently on each
      // axis; source resin beside the other edge need not be discarded.
      final coveredEdge = Math.max(edge, nominal.flangeDiameter / 2 + rule.coverDiameters * diameter);
      final edges = coveredEdge > edge ? [edge, coveredEdge] : [edge];
      for (edgeX in edges) {
        for (edgeY in edges) {
          final sx = stock.width - 2 * edgeX;
          final sy = stock.depth - 2 * edgeY;
          if (sx < 0 || sy < 0) {
            failures.push(size + ": policy edge wall does not fit the footprint");
            continue;
          }
          final spacing = rule.spacingDiameters * diameter;
          final step = nominal.flangeDiameter + spacing;
          final nxMax = Math.min(rule.maximumCount, Math.floor(sx / step) + 1).toInt();
          final nyMax = Math.min(rule.maximumCount, Math.floor(sy / step) + 1).toInt();
          final pitch = rule.maximumPitchInShortWidths * Math.min(stock.width, stock.depth);
          final limit = choice.assemblyPreloadN;
          final rules:InsertAnchorRules = {
            demand: demand,
            minimumEmbedmentMm: rule.embedmentDiameters * diameter,
            minimumCoverMm: rule.coverDiameters * diameter,
            minimumSpacingMm: spacing,
            minimumBearingAreaMm2: Math.PI / 4 * (nominal.bearingOuterDiameter
              * nominal.bearingOuterDiameter - nominal.bearingInnerDiameter * nominal.bearingInnerDiameter)
          };
          for (nx in 1...nxMax + 1) {
            for (ny in 1...nyMax + 1) {
              if (nx * ny > rule.maximumCount || nx * ny < rule.minimumCount || nx * ny * limit < total) continue;
              if ((sx > pitch && nx < 2)
                || (sy > pitch && ny < 2) || (nx > 1 && sx / (nx - 1) > pitch) || (ny > 1 && sy / (ny - 1) > pitch)) {
                continue;
              }
              // Also pack the same grid at minimum flange spacing so an
              // off-centre service hole does not force sites beside it.
              final spansX = nx > 1 && (nx - 1) * step < sx ? [sx, (nx - 1) * step] : [nx == 1 ? 0.0 : sx];
              final spansY = ny > 1 && (ny - 1) * step < sy ? [sy, (ny - 1) * step] : [ny == 1 ? 0.0 : sy];
              for (spanX in spansX) {
                for (spanY in spansY) {
                  final offsetsX = spanX < sx ? [(sx - spanX) / 2, 0.0, sx - spanX] : [0.0];
                  final offsetsY = spanY < sy ? [(sy - spanY) / 2, 0.0, sy - spanY] : [0.0];
                  for (ox in offsetsX) {
                    for (oy in offsetsY) {
                      final points:Array<InsertBackAnchorChoice> = [];
                      for (ix in 0...nx) {
                        for (iy in 0...ny) {
                          final x = stock.x + edgeX + ox + (nx == 1 ? 0.0 : ix * spanX / (nx - 1));
                          final y = stock.y + edgeY + oy + (ny == 1 ? 0.0 : iy * spanY / (ny - 1));
                          var clear = true;
                          for (other in spec.holes) {
                            final axis = F.transformVector(other.frame, 0, 0, 1);
                            if (Math.abs(axis.x) + Math.abs(axis.y)
                              > 1e-8) {
                              throw "Mounting-hole direction needs an explicit back-pattern clearance construction: "
                                + other.id;
                            }
                            var radius = (other.thread?.majorDiameter ?? other.diameter) / 2;
                            if (other.counterbore != null) radius = Math.max(radius, other.counterbore.diameter / 2);
                            if (other.relief != null) radius = Math.max(radius, other.relief.diameter / 2);
                            final dx = x - other.frame.x;
                            final dy = y - other.frame.y;
                            if (Math.sqrt(dx * dx + dy * dy) < radius + diameter / 2 + requiredHoleLigament(hole,
                              other)) {
                              clear = false;
                            }
                          }
                          if (clear) {
                            points.push({
                              id: "back-anchor-" + ix + "-" + iy,
                              xMm: x,
                              yMm: y,
                              lengthMm: lengths[0],
                              insertionMm: insertion,
                              locking: InsertAnchorLock.RetainingCompound(materia.casting.CastingInput.CastingTextInput.Unresolved("Anchor retaining compound and cure/torque evidence"))
                            });
                          }
                        }
                      }
                      // Removing sites beside mounting holes must not leave a long
                      // unsupported interval that the unfiltered grid did not have.
                      var supported = true;
                      for (axis in 0...2) {
                        final low = axis == 0 ? stock.x : stock.y;
                        final span = axis == 0 ? stock.width : stock.depth;
                        if (span <= pitch || points.length == 0) continue;
                        final positions = [for (point in points) axis == 0 ? point.xMm : point.yMm];
                        std.Comparison.sort(positions);
                        if (positions[0] - low > pitch
                          || low + span - positions[positions.length - 1] > pitch) {
                          supported = false;
                        }
                        for (index in 1...positions.length) {
                          if (positions[index] - positions[index - 1]
                            > pitch) {
                            supported = false;
                          }
                        }
                      }
                      if (supported && points.length >= rule.minimumCount && points.length * limit >= total) {
                        final margin = nominal.flangeDiameter / 2 + rules.minimumCoverMm;
                        var landX = 0.0;
                        var landY = 0.0;
                        for (point in points) {
                          landX = Math.max(landX,
                            Math.max(stock.x + margin - point.xMm, point.xMm + margin - stock.x - stock.width));
                          landY = Math.max(landY,
                            Math.max(stock.y + margin - point.yMm, point.yMm + margin - stock.y - stock.depth));
                        }
                        for (length in lengths) {
                          candidates.push({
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
        final tied = [for (index in start...end) {
          key: materia.project.CanonicalJson.write(candidates[index].points),
          candidate: candidates[index]
        }];
        tied.sort((a, b) -> if (a.key == b.key) 0 else if (a.key < b.key) -1 else 1);
        for (item in tied) {
          if (admit(item.candidate)) return item.candidate;
        }
      }
      start = end;
    }
    throw "No ISO 4162 pattern meets design demand " + total + " N, hole policy, footprint and casting cover; "
      + candidates.length + " demand-admissible patterns checked. " + failures.join("; ");
  }
}

typedef AnchorPoint = {
  var x:Float;
  var y:Float;
  var z:Float;
}
typedef AnchorEdge = {
  var a:AnchorPoint;
  var b:AnchorPoint;
}
typedef AnchorFace = {
  var normal:AnchorPoint;
  var edges:Array<AnchorEdge>;
}

/** Exact primitive screen against finite planar boundary faces. Edges are the
 * actual trimmed face edges, including inner loops. No mesh or pose sampling.
 * Native CAD confirms the one selected complete pattern. */
class InsertAnchorScreen {
  static inline final EPS = 1e-8;
  static function add(a:AnchorPoint, b:AnchorPoint):AnchorPoint return {x: a.x + b.x, y: a.y + b.y, z: a.z + b.z};
  static function sub(a:AnchorPoint, b:AnchorPoint):AnchorPoint return {x: a.x - b.x, y: a.y - b.y, z: a.z - b.z};
  static function scale(a:AnchorPoint, s:Float):AnchorPoint return {x: a.x * s, y: a.y * s, z: a.z * s};
  static function dot(a:AnchorPoint, b:AnchorPoint):Float return a.x * b.x + a.y * b.y + a.z * b.z;
  static function norm(a:AnchorPoint):Float return Math.sqrt(dot(a, a));
  static function clamp(t:Float, lo:Float, hi:Float):Float return Math.max(lo, Math.min(hi, t));
  static function vertex(frame:AssemblyFrame, x:Float, y:Float, z:Float):AnchorPoint return F.transformPoint(frame,
    x,
    y,
    z);

  static function pointSegment(p:AnchorPoint, a:AnchorPoint, b:AnchorPoint):Float {
    final v = sub(b, a);
    final q = dot(v, v);
    final t = q == 0 ? 0 : clamp(dot(sub(p, a), v) / q, 0, 1);
    return norm(sub(p, add(a, scale(v, t))));
  }

  /** Even/odd planar containment handles non-convex trims and inner loops. */
  static function inFace(p:AnchorPoint, face:AnchorFace):Bool {
    final n = face.normal;
    var drop = Math.abs(n.x) > Math.abs(n.y) ? 0 : 1;
    if (Math.abs(n.z) > (drop == 0 ? Math.abs(n.x) : Math.abs(n.y))) drop = 2;
    function u(q:AnchorPoint):Float return drop == 0 ? q.y : q.x;
    function v(q:AnchorPoint):Float return drop == 2 ? q.y : q.z;
    var inside = false;
    final px = u(p);
    final py = v(p);
    for (edge in face.edges) {
      if (pointSegment(p, edge.a, edge.b) <= EPS) return true;
      final ax = u(edge.a);
      final ay = v(edge.a);
      final bx = u(edge.b);
      final by = v(edge.b);
      if ((ay > py) != (by > py) && px < (bx - ax) * (py - ay) / (by - ay) + ax) inside = !inside;
    }
    return inside;
  }

  static function pointFace(p:AnchorPoint, face:AnchorFace):Float {
    final n = face.normal;
    final d = dot(sub(p, face.edges[0].a), n);
    final projected = sub(p, scale(n, d));
    if (inFace(projected, face)) return Math.abs(d);
    var best = Math.POSITIVE_INFINITY;
    for (edge in face.edges) best = Math.min(best, pointSegment(p, edge.a, edge.b));
    return best;
  }

  public static function inside(p:AnchorPoint, faces:Array<AnchorFace>):Bool {
    final direction:AnchorPoint = {x: 1, y: 0.3713906763541037, z: 0.198912367379658};
    final hits:Array<Float> = [];
    for (face in faces) {
      final distance = dot(sub(face.edges[0].a, p), face.normal);
      final denominator = dot(direction, face.normal);
      if (Math.abs(distance) <= EPS && inFace(p, face)) return true;
      if (Math.abs(denominator) <= 1e-12) continue;
      final t = distance / denominator;
      if (t > EPS && inFace(add(p, scale(direction, t)), face)) hits.push(t);
    }
    std.Comparison.sort(hits);
    var count = 0;
    var last = Math.NEGATIVE_INFINITY;
    for (hit in hits) {
      if (hit - last > EPS) {
        count++;
        last = hit;
      }
    }
    return count % 2 == 1;
  }

  public static function axialDepth(p:AnchorPoint, axis:AnchorPoint, faces:Array<AnchorFace>):Float {
    var best = Math.POSITIVE_INFINITY;
    for (face in faces) {
      final denominator = dot(axis, face.normal);
      if (Math.abs(denominator) <= 1e-12) continue;
      final t = dot(sub(face.edges[0].a, p), face.normal) / denominator;
      if (t > EPS && t < best && inFace(add(p, scale(axis, t)), face)) best = t;
    }
    return best;
  }

  static function cylinderPoint(p:AnchorPoint, origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float):Float {
    final q = sub(p, origin);
    final z = dot(q, axis);
    final radial = norm(sub(q, scale(axis, z)));
    final dz = z - clamp(z, 0, h);
    final dr = Math.max(0, radial - r);
    return Math.sqrt(dz * dz + dr * dr);
  }

  /** Squared distance to a capped cylinder is convex along a line. Solve its
   * monotone analytic derivative; this is root finding, not sampled geometry. */
  static function cylinderEdge(edge:AnchorEdge, origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float):Float {
    final v = sub(edge.b, edge.a);
    final vz = dot(v, axis);
    final vr = sub(v, scale(axis, vz));
    function derivative(t:Float):Float {
      final q = sub(add(edge.a,
        scale(v, t)), origin);
      final z = dot(q, axis);
      final radial = sub(q, scale(axis, z));
      final rho = norm(radial);
      return (z - clamp(z, 0, h)) * vz + (rho > r && rho > 0 ? (rho - r) * dot(radial, vr) / rho : 0);
    }
    var t = 0.0;
    if (derivative(0) >= 0) t = 0;
    else if (derivative(1) <= 0) {
      t = 1;
    }
    else {
      var lo = 0.0;
      var hi = 1.0;
      for (_ in 0...64) {
        final middle = (lo + hi) / 2;
        if (derivative(middle) > 0) hi = middle;
        else lo = middle;
      }
      t = (lo + hi) / 2;
    }
    return cylinderPoint(add(edge.a, scale(v, t)), origin, axis, r, h);
  }

  static function cylinderSupport(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, n:AnchorPoint):AnchorPoint {
    final along = dot(n, axis);
    final radial = sub(n, scale(axis, along));
    final length = norm(radial);
    return add(add(origin, scale(axis, if (along > EPS) h else if (along < -EPS) 0 else h / 2)),
      length > EPS ? scale(radial, r / length) : {x: 0, y: 0, z: 0});
  }

  public static function cylinderFace(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, face:AnchorFace):Float {
    final n = face.normal;
    final d = dot(n, face.edges[0].a);
    final low = cylinderSupport(origin, axis, r, h, scale(n, -1));
    final high = cylinderSupport(origin,
      axis,
      r,
      h,
      n);
    final a = dot(n,
      low) - d;
    final b = dot(n,
      high) - d;
    var best = Math.POSITIVE_INFINITY;
    if (a <= 0 && b >= 0) {
      final witness = Math.abs(b - a) > 1e-14 ? add(low, scale(sub(high, low), -a / (b - a))) : low;
      if (inFace(witness, face)) return 0;
    } else {
      final support = a > 0 ? low : high;
      final signed = a > 0 ? a : b;
      if (inFace(sub(support, scale(n, signed)), face)) return Math.abs(signed);
    }
    for (edge in face.edges) {
      best = Math.min(best, cylinderEdge(edge, origin, axis, r, h));
      if (best <= EPS) return 0;
    }
    return best;
  }

  static function segmentSegment(first:AnchorEdge, second:AnchorEdge):Float {
    final u = sub(first.b,
      first.a);
    final v = sub(second.b, second.a);
    final w = sub(first.a, second.a);
    final a = dot(u, u);
    final b = dot(u, v);
    final c = dot(v,
      v);
    final d = dot(u,
      w);
    final e = dot(v,
      w);
    final denominator = a * c - b * b;
    var best = Math.min(Math.min(pointSegment(first.a, second.a, second.b), pointSegment(first.b, second.a, second.b)),
      Math.min(pointSegment(second.a, first.a, first.b), pointSegment(second.b, first.a, first.b)));
    if (denominator > 1e-20) {
      final s = (b * e - c * d) / denominator;
      final t = (a * e - b * d) / denominator;
      if (s >= 0 && s <= 1 && t >= 0 && t <= 1) {
        best = Math.min(best,
          norm(sub(add(first.a, scale(u, s)), add(second.a, scale(v, t)))));
      }
    }
    return best;
  }

  static function segmentHitsFace(edge:AnchorEdge, face:AnchorFace):Bool {
    final direction = sub(edge.b, edge.a);
    final denominator = dot(direction, face.normal);
    if (Math.abs(denominator) < 1e-14) return false;
    final t = dot(sub(face.edges[0].a, edge.a), face.normal) / denominator;
    return t >= 0 && t <= 1 && inFace(add(edge.a, scale(direction, t)), face);
  }

  static function hexPoints(frame:AssemblyFrame, acrossFlats:Float, z:Float):Array<AnchorPoint> {
    final radius = acrossFlats / (2 * Math.cos(Math.PI / 6));
    return [for (i in 0...6) vertex(frame,
      radius * Math.cos(Math.PI / 6 + 2 * Math.PI * i / 6),
      radius * Math.sin(Math.PI / 6 + 2 * Math.PI * i / 6),
      z)];
  }

  static function hexFaces(frame:AssemblyFrame, acrossFlats:Float, z0:Float, z1:Float):Array<AnchorFace> {
    final low = hexPoints(frame, acrossFlats, z0);
    final high = hexPoints(frame, acrossFlats, z1);
    function face(points:Array<AnchorPoint>,
        normal:AnchorPoint):AnchorFace return {
          normal: normal,
          edges: [for (i in 0...points.length) {
            a: points[i], b: points[(i + 1) % points.length]
          }]
        };
    final result = [face(low, F.transformVector(frame, 0, 0, -1)), face(high, F.transformVector(frame, 0, 0, 1))];
    for (i in 0...6) {
      final j = (i + 1) % 6;
      final angle = 2 * Math.PI * (i + 1) / 6;
      result.push(face([low[i], low[j], high[j], high[i]],
        F.transformVector(frame, Math.cos(angle), Math.sin(angle), 0)));
    }
    return result;
  }

  public static function hexFace(frame:AssemblyFrame, acrossFlats:Float, z0:Float, z1:Float, target:AnchorFace):Float {
    final hull = hexFaces(frame, acrossFlats, z0, z1);
    var best = Math.POSITIVE_INFINITY;
    for (face in hull) {
      for (edge in face.edges) {
        if (segmentHitsFace(edge, target)) return 0;
        best = Math.min(best, pointFace(edge.a, target));
        for (other in target.edges) best = Math.min(best, segmentSegment(edge, other));
      }
    }
    for (edge in target.edges) {
      final p = edge.a;
      if (!hull.any(face -> dot(sub(p, face.edges[0].a), face.normal) > EPS)) return 0;
      for (face in hull) {
        if (segmentHitsFace(edge, face)) return 0;
        best = Math.min(best, pointFace(p, face));
      }
    }
    return best;
  }

  static function near(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, face:AnchorFace, cover:Float):Bool {
    final end = add(origin, scale(axis, h));
    final low = {
      x: Math.min(origin.x, end.x) - r,
      y: Math.min(origin.y, end.y) - r,
      z: Math.min(origin.z, end.z) - r
    };
    final high = {
      x: Math.max(origin.x, end.x) + r,
      y: Math.max(origin.y, end.y) + r,
      z: Math.max(origin.z, end.z) + r
    };
    var minX = Math.POSITIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (edge in face.edges) {
      for (p in [edge.a, edge.b]) {
        minX = Math.min(minX, p.x);
        minY = Math.min(minY, p.y);
        minZ = Math.min(minZ, p.z);
        maxX = Math.max(maxX, p.x);
        maxY = Math.max(maxY, p.y);
        maxZ = Math.max(maxZ, p.z);
      }
    }
    final dx = Math.max(0, Math.max(minX - high.x, low.x - maxX));
    final dy = Math.max(0,
      Math.max(minY - high.y, low.y - maxY));
    final dz = Math.max(0,
      Math.max(minZ - high.z, low.z - maxZ));
    return dx * dx + dy * dy + dz * dz < cover * cover;
  }

  public static function accepts(point:InsertBackAnchorChoice,
      screw:InsertAnchorScrew,
      stockZ:Float,
      pose:AssemblyFrame,
      faces:Array<AnchorFace>,
      cover:Float,
      minimumEmbedment:Float):Bool {
    final bearing = F.compose(pose,
      F.translation(point.xMm, point.yMm, stockZ + point.insertionMm - point.lengthMm));
    final origin = vertex(bearing,
      0,
      0,
      0);
    final axis = F.transformVector(bearing,
      0,
      0,
      1);
    if (axialDepth(origin, axis, faces) + 1e-7 < minimumEmbedment) return false;
    // The source insert exterior is a box beginning at local Z=0. Its steel
    // occupancy removes the engaged part of the shank from exposed hardware.
    final shankHeight = point.lengthMm - point.insertionMm - stockZ;
    if (shankHeight < 0) throw "Anchor screen has an inverted exposed shank";
    final flangeOrigin = vertex(bearing, 0, 0, -screw.flangeThicknessMm);
    final hexOrigin = vertex(bearing,
      0,
      0,
      -screw.headHeightMm);
    for (cylinder in [
      {origin: origin, r: screw.thread.majorDiameter / 2, h: shankHeight},
      {origin: flangeOrigin, r: screw.flangeDiameterMm / 2, h: screw.flangeThicknessMm}
    ]) {
      if (!inside(add(cylinder.origin, scale(axis, cylinder.h / 2)), faces)) return false;
      for (face in faces) {
        if (near(cylinder.origin, axis, cylinder.r, cylinder.h, face, cover)
          && cylinderFace(cylinder.origin,
          axis,
          cylinder.r,
          cylinder.h,
          face) + 1e-7 < cover) {
          return false;
        }
      }
    }
    final hexHeight = screw.headHeightMm - screw.flangeThicknessMm;
    if (!inside(add(hexOrigin, scale(axis, hexHeight / 2)), faces)) return false;
    for (face in faces) {
      if (near(hexOrigin,
        axis, screw.headAcrossFlatsMm / Math.sqrt(3), hexHeight, face, cover) && hexFace(bearing,
        screw.headAcrossFlatsMm,
        -screw.headHeightMm,
        -screw.flangeThicknessMm,
        face) + 1e-7 < cover) {
        return false;
      }
    }
    return true;
  }
}
