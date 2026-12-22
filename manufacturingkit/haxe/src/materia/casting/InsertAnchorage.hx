package materia.casting;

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

  public static function snapshot(raw:Dynamic):InsertAnchorage {
    return switch CastingRecordCodec.string(raw, "kind") {
      case "undeclared":
        CastingFeatureCodec.fields(raw, ["kind"]);
        Undeclared;
      case "catalogue-retention":
        CastingFeatureCodec.fields(raw, ["kind"]);
        CatalogueRetention;
      case "bolted":
        CastingFeatureCodec.fields(raw, ["kind", "rules", "anchors"]);
        var r = CastingRecordCodec.field(raw, "rules");
        CastingFeatureCodec.fields(r,
          ["demand", "minimumEmbedmentMm", "minimumBearingAreaMm2", "minimumSpacingMm", "minimumCoverMm"]);
        var d = CastingRecordCodec.field(r, "demand");
        CastingFeatureCodec.fields(d,
          ["ruleId", "factor", "servicePreloads", "servicePreloadReference", "liftingShareN"]);
        var loads:Array<{holeId:String, preloadN:Float}> = [], loadIds:Map<String, Bool> = [];
        for (load in CastingRecordCodec.array(d, "servicePreloads")) {
          CastingFeatureCodec.fields(load, ["holeId", "preloadN"]);
          var holeId = CastingRecordCodec.string(load, "holeId");
          CastingFeatureCodec.identifier(holeId);
          if (loadIds.exists(holeId)) throw "Duplicate anchor service preload: " + holeId;
          loadIds.set(holeId, true);
          loads.push({holeId: holeId, preloadN: positive(load, "preloadN")});
        }
        loads.sort((a, b) -> std.Comparison.compare(a.holeId, b.holeId));
        var lifting = CastingRecordCodec.number(d, "liftingShareN"), factor = positive(d, "factor");
        if (lifting < 0 || factor < 1) throw "Invalid anchor design demand";
        var demand:InsertAnchorDemand = {
          ruleId: text(d, "ruleId"),
          factor: factor,
          servicePreloads: loads,
          servicePreloadReference: text(d, "servicePreloadReference"),
          liftingShareN: lifting
        };
        var rules:InsertAnchorRules = {
          demand: demand,
          minimumEmbedmentMm: positive(r, "minimumEmbedmentMm"),
          minimumBearingAreaMm2: positive(r, "minimumBearingAreaMm2"),
          minimumSpacingMm: positive(r, "minimumSpacingMm"),
          minimumCoverMm: positive(r, "minimumCoverMm")
        };
        var anchors:Array<InsertBoltAnchor> = [], ids:Map<String, Bool> = [], holes:Map<String, Bool> = [];
        for (a in CastingRecordCodec.array(raw, "anchors")) {
          CastingFeatureCodec.fields(a, ["id", "holeId", "insertionMm", "screw", "locking"]);
          var id = CastingRecordCodec.string(a, "id"), holeId = CastingRecordCodec.string(a, "holeId");
          CastingFeatureCodec.identifier(id);
          CastingFeatureCodec.identifier(holeId);
          if (ids.exists(id) || holes.exists(holeId)) throw "Duplicate anchor ID or source hole: " + id;
          ids.set(id, true);
          holes.set(holeId, true);
          var s = CastingRecordCodec.field(a, "screw");
          CastingFeatureCodec.fields(s,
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
          var thread = InsertThreadCodec.snapshot(CastingRecordCodec.field(s, "thread"));
          if (thread.internal || thread.profile
            != InsertThreadProfile.Metric) throw "Anchor requires an external metric ISO 4162 class 8.8 bolt: " + id;
          var screw:InsertAnchorScrew = {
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
            < screw.headAcrossFlatsMm / Math.cos(Math.PI / 6)) throw "Inconsistent anchor hardware: " + id;
          var locking = readLock(CastingRecordCodec.field(a, "locking"));
          var insertion = positive(a, "insertionMm");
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

  public static function record(value:InsertAnchorage):Dynamic return switch value {
    case Undeclared:
      {kind: "undeclared"};
    case CatalogueRetention:
      {kind: "catalogue-retention"};
    case Bolted(rules, anchors):
      {
        kind: "bolted",
        rules: rules,
        anchors: [for (anchor in anchors) {
          id: anchor.id, holeId: anchor.holeId,
          insertionMm: anchor.insertionMm, screw: anchor.screw, locking: lockingRecord(anchor.locking)
        }]
      };
  };

  public static function lockingRecord(value:InsertAnchorLock):Dynamic return switch value {
    case Shoulder:
      {kind: "shoulder"};
    case RetainingCompound(reference):
      {kind: "retaining-compound", reference: CastingInput.CastingInputs.textRecord(reference)};
  };
  static function readLock(raw:Dynamic):InsertAnchorLock return switch CastingRecordCodec.string(raw, "kind") {
    case "shoulder":
      CastingFeatureCodec.fields(raw, ["kind"]);
      Shoulder;
    case "retaining-compound":
      CastingFeatureCodec.fields(raw, ["kind", "reference"]);
      RetainingCompound(CastingInput.CastingInputs.text(CastingRecordCodec.field(raw, "reference")));
    default:
      throw "Unknown anchor locking method";
  };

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
        var back:Null<Float> = null, stock:Null<Box3> = null;
        switch InsertFinishing.assess(body, interfaces) {
          case Resolved(steel):
            back = steel.pose.z;
            stock = InsertFinishing.box(steel);
          case Invalid(_), Unsupported(_):
        }
        for (anchor in anchors) {
          var matches = holes.filter(hole -> hole.id == anchor.holeId);
          if (matches.length != 1) throw "Unknown anchor source hole: " + anchor.holeId;
          var hole = matches[0], normal = F.transformVector(hole.frame, 0, 0, 1);
          if (hole.extent != HoleExtent.Blind
            || hole.thread == null) throw "Anchor requires a blind source tap: " + anchor.id;
          if ((back != null && Math.abs(hole.frame.z - back) > 1e-8) || Math.abs(normal.x) > 1e-10 || Math.abs(normal.y)
            > 1e-10 || normal.z < 1 - 1e-10) throw "Anchor source hole must enter the insert back face: " + anchor.id;
          if (stock != null) try InsertStages.validateServiceHole(hole,
            stock) catch (error:Exception) throw "Anchor " + anchor.id + ": " + '$error';
          var internal = hole.thread;
          if (internal == null) throw "Missing anchor thread";
          var external = anchor.screw.thread;
          if (internal.majorDiameter != external.majorDiameter
            || internal.pitch != external.pitch || internal.starts != external.starts || internal.hand != external.hand
            || internal.profile != external.profile) throw "Anchor screw differs from its source thread: " + anchor.id;
          switch origin {
            case Fabricated(manufacturing):
              if (manufacturing.holeRoutes.filter(route -> route.holeId == hole.id
                && route.route == InsertManufacturing.InsertHoleRoute.BeforeCasting).length
                != 1) throw "Anchor source hole must be drilled before casting: " + anchor.id;
            case Catalogue(_):
          }
        }
        var occupied = [for (anchor in anchors) anchor.holeId];
        for (load in rules.demand.servicePreloads) {
          var service = holes.filter(h -> h.id == load.holeId && h.thread != null);
          if (service.length != 1
            || occupied.indexOf(load.holeId) >= 0) throw "Unknown anchor service preload hole: " + load.holeId;
        }
        for (hole in holes) if (hole.thread != null
          && occupied.indexOf(hole.id) < 0 && rules.demand.servicePreloads.filter(load -> load.holeId
          == hole.id).length != 1) throw "Missing anchor service preload: " + hole.id;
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

  static function positive(raw:Dynamic, name:String):Float {
    var n = CastingRecordCodec.number(raw, name);
    if (n <= 0) throw "Invalid anchor dimension: " + name;
    return n;
  }
  static function text(raw:Dynamic, name:String):String {
    var s = CastingRecordCodec.string(raw, name);
    if (s.trim().length == 0
      || materia.assembly.AssemblyCodec.containsNul(s)) throw "Invalid anchor reference: " + name;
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
      var p = materia.assembly.AssemblyFrames.transformPoint(frame, 0, 0, z);
      volume += v;
      mx += v * p.x;
      my += v * p.y;
      mz += v * p.z;
    }
    switch spec.anchorage {
      case Undeclared, CatalogueRetention:
      case Bolted(_, anchors):
        for (anchor in anchors) {
          var hole = spec.holes.filter(h -> h.id == anchor.holeId)[0];
          var frame = InsertAnchorage.InsertAnchorageCodec.bearingFrame(hole, anchor);
          var screw = anchor.screw;
          var shankLength = exposedOnly ? -frame.z : screw.lengthMm;
          if (shankLength < 0 || shankLength > screw.lengthMm) throw "Invalid anchor exposure: " + anchor.id;
          add(Math.PI * Math.pow(screw.thread.majorDiameter / 2, 2) * shankLength, frame, shankLength / 2);
          add(Math.PI * Math.pow(screw.flangeDiameterMm / 2, 2) * screw.flangeThicknessMm,
            frame,
            -screw.flangeThicknessMm / 2);
          var hexHeight = screw.headHeightMm - screw.flangeThicknessMm;
          add(Math.sqrt(3) / 2 * screw.headAcrossFlatsMm * screw.headAcrossFlatsMm * hexHeight,
            frame,
            -screw.flangeThicknessMm - hexHeight / 2);
          if (!exposedOnly) {
            var raw = InsertStages.holes(spec, InsertStages.InsertStage.BeforeCasting).filter(h -> h.id == hole.id)[0];
            var end = hole.frame.z + anchor.insertionMm;
            var events = [0.0, end];
            if (raw.counterbore != null && raw.counterbore.depth < end) events.push(raw.counterbore.depth);
            if (raw.relief != null && raw.relief.start < end) events.push(raw.relief.start);
            std.Comparison.sort(events);
            for (index in 0...events.length - 1) {
              var low = events[index], high = events[index + 1], mid = (low + high) / 2;
              var diameter = raw.diameter;
              if (raw.counterbore != null && mid < raw.counterbore.depth) diameter = Math.max(diameter,
                raw.counterbore.diameter);
              if (raw.relief != null && mid >= raw.relief.start) diameter = Math.max(diameter, raw.relief.diameter);
              var overlap = Math.PI / 4 * Math.max(0,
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

  public static function snapshot(raw:Dynamic):Array<EmbeddedInsertAnchors> {
    var rows = CastingRecordCodec.asList(raw);
    if (rows == null) throw "Invalid embedded anchor list";
    var result:Array<EmbeddedInsertAnchors> = [], seen:Map<String, Bool> = [];
    if (rows.length > 512) throw "Too many embedded anchor owners";
    for (row in rows) {
      CastingFeatureCodec.fields(row, ["owner", "pose", "spec"]);
      var owner = CastingRecordCodec.string(row, "owner");
      CastingFeatureCodec.identifier(owner);
      if (seen.exists(owner)) throw "Duplicate embedded anchor owner: " + owner;
      seen.set(owner, true);
      var spec = InsertSpec.InsertSpecCodec.snapshot(CastingRecordCodec.field(row, "spec"));
      switch spec.anchorage {
        case Bolted(_, _):
        default:
          throw "Embedded hardware requires bolted source anchorage: " + owner;
      }
      result.push({owner: owner, pose: CastingRecordCodec.frame(CastingRecordCodec.field(row, "pose")), spec: spec});
    }
    result.sort((a, b) -> std.Comparison.compare(a.owner, b.owner));
    return result;
  }
  public static function records(rows:Array<EmbeddedInsertAnchors>):Array<Dynamic> {
    var raw:Array<Dynamic> = [for (row in rows) {
      owner: row.owner, pose: row.pose, spec: InsertSpec.InsertSpecCodec.record(row.spec)
    }];
    return [for (row in snapshot(raw)) {
      owner: row.owner, pose: row.pose, spec: InsertSpec.InsertSpecCodec.record(row.spec)
    }];
  }
}

/** Source geometry/rules are independent of pull-out capacity and process evidence. */
class InsertAnchorageChecks {
  public static inline var BEARING_MODEL = "projected-bearing-area-times-allowable-stress-v1";
  public static inline var CONE_MODEL = "45-degree-projected-cone-area-times-tensile-strength-v1";

  /** Elementary force = stress x area. The 45-degree cone and equal load
	 * sharing are explicit in-house screening assumptions, not EN 1992-4 or a
	 * concrete-anchor certification. Exact circle union removes double-counted
	 * overlap; no empirical edge/group factor is introduced. */
  public static function materialChecks(insert:CastingToolingInput.CastingToolingInsert,
      facts:Array<{anchorId:String, bearingAreaMm2:Float, embedmentMm:Float}>,
      bearingStrengthMPa:CastingInput,
      tensileStrengthMPa:CastingInput):Array<ToolingValidation>
    return InsertAnchorageCheckLogic.materialChecks(insert, facts, bearingStrengthMPa, tensileStrengthMPa);

  /** Exact projected circle-union area from exposed circular arcs (Green's
	 * theorem). This handles multiple/triple overlaps without pairwise area
	 * subtraction, sampling or an interaction coefficient. */
  public static function projectedConeUnionArea(input:Array<{x:Float, y:Float, radius:Float}>):Float
    return InsertAnchorageCheckLogic.projectedConeUnionArea(input);

  public static function check(insert:CastingToolingInput.CastingToolingInsert):Array<ToolingValidation>
    return InsertAnchorageCheckLogic.check(insert);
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
  public static function sourceDemandRule(id:String):InsertAnchorPatternRule
    return InsertAnchorSelectionLogic.sourceDemandRule(id);

  /** The same CoM-based source locations used by the castability proposals.
	 * They propose attachment positions, not rigging or compound capacity.
	 */
  public static function liftingPositions(body:Box3,
      center:materia.assembly.AssemblyDefinition.AssemblyVector,
      count:Int):Array<materia.assembly.AssemblyDefinition.AssemblyVector>
    return InsertAnchorSelectionLogic.liftingPositions(body, center, count);

  public static function validateRule(rule:InsertAnchorPatternRule):Void
    InsertAnchorSelectionLogic.validateRule(rule);

  public static function requiredHoleLigament(a:InsertHole, b:InsertHole):Float
    return InsertAnchorSelectionLogic.requiredHoleLigament(a, b);

  public static function select(spec:InsertSpec,
      rule:InsertAnchorPatternRule,
      demand:InsertAnchorDemand,
      choices:Array<InsertAnchorStockChoice>,
      failures:Array<String>,
      admit:InsertAnchorCandidate->Bool):InsertAnchorCandidate
    return InsertAnchorSelectionLogic.select(spec, rule, demand, choices, failures, admit);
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
  public static function inside(p:AnchorPoint, faces:Array<AnchorFace>):Bool
    return InsertAnchorScreenLogic.inside(p, faces);

  public static function axialDepth(p:AnchorPoint, axis:AnchorPoint, faces:Array<AnchorFace>):Float
    return InsertAnchorScreenLogic.axialDepth(p, axis, faces);

  public static function cylinderFace(origin:AnchorPoint, axis:AnchorPoint, r:Float, h:Float, face:AnchorFace):Float
    return InsertAnchorScreenLogic.cylinderFace(origin, axis, r, h, face);

  public static function hexFace(frame:AssemblyFrame, acrossFlats:Float, z0:Float, z1:Float, target:AnchorFace):Float
    return InsertAnchorScreenLogic.hexFace(frame, acrossFlats, z0, z1, target);

  public static function accepts(point:InsertBackAnchorChoice,
      screw:InsertAnchorScrew,
      stockZ:Float,
      pose:AssemblyFrame,
      faces:Array<AnchorFace>,
      cover:Float,
      minimumEmbedment:Float):Bool
    return InsertAnchorScreenLogic.accepts(point, screw, stockZ, pose, faces, cover, minimumEmbedment);
}
