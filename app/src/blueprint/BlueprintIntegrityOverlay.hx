package app.blueprint;

import app.project.SceneCollision.SceneCollisionPair;
import cadkit.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import cadkit.parametric.BlueprintIntegrity.BlueprintMateContact;
import cadkit.scene.CadSceneGeometry;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;

/** Category of a 3D physical integrity issue highlighted on an occurrence. */
enum IntegrityIssueKind {
  Clash;
  FloatingMate;
}

/** Severity level of detected physical overlap interference. */
enum ClashSeverity {
  None;
  Warning;
  Severe;
}

/** Structured 3D descriptor for one overlapping occurrence pair. */
typedef ClashPairHighlight = {
  final a:String;
  final b:String;
  final sceneIdA:String;
  final sceneIdB:String;
  final volumeMm3:Float;
  final allowedVolumeMm3:Float;
  final severity:ClashSeverity;
  final pointA:Array<Float>;
  final pointB:Array<Float>;
}

/** Structured 3D descriptor for one floating (non-touching) mate endpoint pair. */
typedef FloatingMateLink = {
  final mateId:String;
  final kind:String;
  final fromOccurrence:String;
  final toOccurrence:String;
  final sceneIdFrom:String;
  final sceneIdTo:String;
  final fromPoint:Array<Float>;
  final toPoint:Array<Float>;
  final gapMm:Float;
}

/** Visual tint and outline state applied to one `BlueprintScene` occurrence. */
typedef OccurrenceHighlightState = {
  final occurrenceId:String;
  final sceneId:String;
  final kind:IntegrityIssueKind;
  final severity:ClashSeverity;
  final tintRgb:Array<Float>;
  final outlined:Bool;
}

/**
 * Live 3D clash & floating-mate highlight state derived from `BlueprintAssemblySession.runIntegrityCheck()`.
 *
 * Maps overlapping occurrence pairs (red) and floating fixed-mate endpoint gaps (amber) into
 * structured 3D descriptors and `BlueprintScene` / `EditorScene` diagnostic highlight states,
 * and clears all highlights cleanly when integrity passes, on user clear, or on document switch.
 */
class BlueprintIntegrityOverlay {
  public static inline final SEVERE_OVERLAP_MM3:Float = 100.0;
  public static final CLASH_TINT_RGB:Array<Float> = [0.92, 0.22, 0.20];
  public static final FLOATING_TINT_RGB:Array<Float> = [0.95, 0.65, 0.16];

  public private(set) var enabled:Bool = true;
  public private(set) var active:Bool = false;
  public private(set) var clashingOccurrenceIds:Array<String> = [];
  public private(set) var floatingOccurrenceIds:Array<String> = [];
  public private(set) var clashPairs:Array<ClashPairHighlight> = [];
  public private(set) var floatingMateLinks:Array<FloatingMateLink> = [];
  public private(set) var clashSeverity:ClashSeverity = None;
  public private(set) var occurrenceSeverity:Map<String, ClashSeverity> = new Map();
  public private(set) var occurrenceHighlights:Map<String, OccurrenceHighlightState> = new Map();
  public private(set) var revision:Int = 0;

  public function new() {}

  /** Whether the latest integrity check reported at least one clash or floating mate. */
  public function hasIssues():Bool return clashingOccurrenceIds.length > 0 || floatingMateLinks.length > 0;

  /** Rebuild 3D highlight descriptors from `report` against `session`'s evaluated assembly and compiled solids. */
  public function updateFromReport(session:BlueprintAssemblySession, report:BlueprintIntegrityReport,
      includeFloatingMates:Bool = true):Void {
    final assembly = session.evaluated();
    if (session.closed || assembly == null) {
      clear();
      return;
    }

    final nextClashing = new Map<String, Bool>();
    final nextFloating = new Map<String, Bool>();
    final nextSeverity = new Map<String, ClashSeverity>();
    final nextClashPairs:Array<ClashPairHighlight> = [];
    final nextFloatingLinks:Array<FloatingMateLink> = [];
    var overallSeverity:ClashSeverity = None;

    for (ov in report.overlaps) {
      final sev = severityForVolume(ov.volume);
      overallSeverity = maxSeverity(overallSeverity, sev);
      nextClashing.set(ov.a, true);
      nextClashing.set(ov.b, true);
      nextSeverity.set(ov.a, maxSeverity(nextSeverity.get(ov.a) ?? None, sev));
      nextSeverity.set(ov.b, maxSeverity(nextSeverity.get(ov.b) ?? None, sev));
      nextClashPairs.push({
        a: ov.a,
        b: ov.b,
        sceneIdA: BlueprintScene.objectId(ov.a),
        sceneIdB: BlueprintScene.objectId(ov.b),
        volumeMm3: ov.volume,
        allowedVolumeMm3: ov.allowedVolume,
        severity: sev,
        pointA: occurrenceCenterWorldM(session, assembly, ov.a),
        pointB: occurrenceCenterWorldM(session, assembly, ov.b)
      });
    }

    if (includeFloatingMates) {
      for (contact in report.mateContacts) {
        if (contact.touching) continue;
        final endpoints = resolveMateEndpointsWorldM(session, assembly, contact);
        nextFloating.set(contact.fromOccurrence, true);
        nextFloating.set(contact.toOccurrence, true);
        nextFloatingLinks.push({
          mateId: contact.mateId,
          kind: contact.kind,
          fromOccurrence: contact.fromOccurrence,
          toOccurrence: contact.toOccurrence,
          sceneIdFrom: BlueprintScene.objectId(contact.fromOccurrence),
          sceneIdTo: BlueprintScene.objectId(contact.toOccurrence),
          fromPoint: endpoints.fromPoint,
          toPoint: endpoints.toPoint,
          gapMm: contact.distance
        });
      }
    }

    final sortedClashing = sortedKeys(nextClashing);
    final sortedFloating = sortedKeys(nextFloating);
    final nextHighlights = new Map<String, OccurrenceHighlightState>();

    for (id in sortedFloating) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: FloatingMate,
        severity: Warning,
        tintRgb: FLOATING_TINT_RGB.copy(),
        outlined: true
      });
    }
    // Clash severity (red) overrides floating-mate tint (amber) when an occurrence has both.
    for (id in sortedClashing) {
      nextHighlights.set(id, {
        occurrenceId: id,
        sceneId: BlueprintScene.objectId(id),
        kind: Clash,
        severity: nextSeverity.get(id) ?? Warning,
        tintRgb: CLASH_TINT_RGB.copy(),
        outlined: true
      });
    }

    clashingOccurrenceIds = sortedClashing;
    floatingOccurrenceIds = sortedFloating;
    clashPairs = nextClashPairs;
    floatingMateLinks = nextFloatingLinks;
    clashSeverity = overallSeverity;
    occurrenceSeverity = nextSeverity;
    occurrenceHighlights = nextHighlights;
    active = enabled && hasIssues();
    revision++;
  }

  /** Maximum overlap volume (mm³) across currently detected clash pairs, or `0.0` when clear. */
  public function maxOverlapVolumeMm3():Float {
    var maxVol = 0.0;
    for (clash in clashPairs) {
      if (Math.isFinite(clash.volumeMm3) && clash.volumeMm3 > maxVol) maxVol = clash.volumeMm3;
    }
    return maxVol;
  }

  /** Total overlap volume (mm³) summed across currently detected clash pairs, or `0.0` when clear. */
  public function totalOverlapVolumeMm3():Float {
    var total = 0.0;
    for (clash in clashPairs) {
      if (Math.isFinite(clash.volumeMm3) && clash.volumeMm3 > 0.0) total += clash.volumeMm3;
    }
    return total;
  }

  /** Clear all clash and floating-mate highlights cleanly. */
  public function clear():Void {
    final hadState = active || hasIssues() || clashSeverity != None;
    clashingOccurrenceIds = [];
    floatingOccurrenceIds = [];
    clashPairs = [];
    floatingMateLinks = [];
    clashSeverity = None;
    occurrenceSeverity = new Map();
    occurrenceHighlights = new Map();
    active = false;
    if (hadState) revision++;
  }

  /** Toggle whether detected integrity issues are highlighted in the 3D viewport. */
  public function setEnabled(nextEnabled:Bool):Void {
    final nextActive = nextEnabled && hasIssues();
    if (enabled == nextEnabled && active == nextActive) return;
    enabled = nextEnabled;
    active = nextActive;
    revision++;
  }

  /** Highlight state for `occurrenceId`, or null if unaffected or highlights are inactive. */
  public function stateForOccurrence(occurrenceId:String):Null<OccurrenceHighlightState> {
    return (enabled && active) ? occurrenceHighlights.get(occurrenceId) : null;
  }

  /** Sorted `BlueprintScene` object IDs currently emphasized (empty when inactive or clean). */
  public function highlightedSceneIds():Array<String> {
    if (!enabled || !active) return [];
    final ids:Array<String> = [];
    for (state in occurrenceHighlights) ids.push(state.sceneId);
    ids.sort((a, b) -> std.Comparison.compare(a, b));
    return ids;
  }

  /** Per-scene-object diagnostic tint map (`"clash"` red vs `"floating"` amber), or null when inactive. */
  public function diagnosticHighlightMap():Null<Map<String, String>> {
    if (!enabled || !active) return null;
    final out = new Map<String, String>();
    var count = 0;
    for (state in occurrenceHighlights) {
      out.set(state.sceneId, switch state.kind {
        case Clash: "clash";
        case FloatingMate: "floating";
      });
      count++;
    }
    return count == 0 ? null : out;
  }

  /** Project active clash pairs (red) and floating-mate links (amber) for `ViewportOverlays.paintCollisions`. */
  public function toCollisionPairs():Array<SceneCollisionPair> {
    if (!enabled || !active) return [];
    final pairs:Array<SceneCollisionPair> = [];
    for (clash in clashPairs) {
      pairs.push(new SceneCollisionPair(clash.sceneIdA, clash.sceneIdB, -0.001, clash.pointA, clash.pointB, true));
    }
    for (link in floatingMateLinks) {
      pairs.push(new SceneCollisionPair(link.sceneIdFrom, link.sceneIdTo,
        link.gapMm * CadSceneGeometry.METRES_PER_MILLIMETRE, link.fromPoint, link.toPoint, false));
    }
    return pairs;
  }

  static function occurrenceCenterWorldM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      occurrenceId:String):Array<Float> {
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    final occ = assembly.occurrence(occurrenceId);
    if (occ == null) return [0.0, 0.0, 0.0];
    final compiled = session.compiled(occurrenceId);
    if (compiled != null) {
      final bounds = compiled.part.shape.bounds();
      final lo = bounds.get_min();
      final hi = bounds.get_max();
      final cx = (lo.get_x() + hi.get_x()) * 0.5;
      final cy = (lo.get_y() + hi.get_y()) * 0.5;
      final cz = (lo.get_z() + hi.get_z()) * 0.5;
      final world = occ.pose.transformPoint(cx, cy, cz);
      return [world.x * scale, world.y * scale, world.z * scale];
    }
    return [occ.pose.ox * scale, occ.pose.oy * scale, occ.pose.oz * scale];
  }

  static function resolveMateEndpointsWorldM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      contact:BlueprintMateContact):{
        fromPoint:Array<Float>,
        toPoint:Array<Float>
      } {
    final mate = findMate(assembly, contact);
    if (mate != null) {
      final fromPt = portRefWorldPointM(session, assembly, mate.from);
      final toPt = portRefWorldPointM(session, assembly, mate.to);
      if (fromPt != null && toPt != null) return {fromPoint: fromPt, toPoint: toPt};
    }
    return {
      fromPoint: occurrenceCenterWorldM(session, assembly, contact.fromOccurrence),
      toPoint: occurrenceCenterWorldM(session, assembly, contact.toOccurrence)
    };
  }

  static function portRefWorldPointM(session:BlueprintAssemblySession, assembly:EvaluatedAssembly,
      portRef:String):Null<Array<Float>> {
    final pair = portRef.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    final occId = pair.before.trim();
    final portName = pair.after.trim();
    final occ = assembly.occurrence(occId);
    if (occ == null) return null;
    final worldPose = session.resolvePortWorldPose(occ, portName) ?? occ.pose;
    final scale = CadSceneGeometry.METRES_PER_MILLIMETRE;
    return [worldPose.ox * scale, worldPose.oy * scale, worldPose.oz * scale];
  }

  static function findMate(assembly:EvaluatedAssembly, contact:BlueprintMateContact):Null<AssemblyMate> {
    for (mate in assembly.mates) {
      if (mate.id != null && mate.id == contact.mateId) return mate;
      if (mate.label.trim() != "" && mate.label.trim() == contact.mateId) return mate;
    }
    for (mate in assembly.mates) {
      final fromOcc = mate.from.splitOnce(".")?.before?.trim();
      final toOcc = mate.to.splitOnce(".")?.before?.trim();
      if (fromOcc == contact.fromOccurrence && toOcc == contact.toOccurrence) return mate;
    }
    return null;
  }

  static function severityForVolume(volumeMm3:Float):ClashSeverity {
    if (!Math.isFinite(volumeMm3) || volumeMm3 <= 0.0) return None;
    return volumeMm3 >= SEVERE_OVERLAP_MM3 ? Severe : Warning;
  }

  static function maxSeverity(a:ClashSeverity, b:ClashSeverity):ClashSeverity {
    return severityRank(a) >= severityRank(b) ? a : b;
  }

  static function severityRank(s:ClashSeverity):Int {
    return switch s {
      case None: 0;
      case Warning: 1;
      case Severe: 2;
    };
  }

  static function sortedKeys(map:Map<String, Bool>):Array<String> {
    final out = [for (k in map.keys()) k];
    out.sort((a, b) -> std.Comparison.compare(a, b));
    return out;
  }
}
