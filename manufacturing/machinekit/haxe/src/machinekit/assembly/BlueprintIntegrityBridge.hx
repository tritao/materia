package machinekit.assembly;

import cadkit.modeling.Part;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.PlacementFrames;
import componentkit.ComponentRegistry;
import machinekit.assembly.Diagnostics.Diagnostic;
import machinekit.assembly.PosedParts.PartBox;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import std.collections.ReadonlyArray;

/** Pair of occurrences explicitly allowed to share up to `maxVolume` mm³ (unlimited when absent). */
typedef BlueprintPairAllowance = {
  var a:String;
  var b:String;
  @:optional var maxVolume:Float;
}

/** Configuration for `BlueprintIntegrityBridge` physical checks on an ADR-006 `EvaluatedAssembly`. */
typedef BlueprintIntegrityOptions = {
  /** Two occurrences closer than this (mm) count as touching (`AssemblyIntegrity.CONTACT_TOLERANCE` when absent). */
  @:optional var contactTolerance:Float;
  /** Shared volume (mm³) above which two occurrences interfere (`AssemblyIntegrity.OVERLAP_LIMIT` when absent). */
  @:optional var overlapLimit:Float;
  /** Shared volume (mm³) allowed for meshing mates (`AssemblyIntegrity.MESH_OVERLAP_LIMIT` when absent). */
  @:optional var meshOverlapLimit:Float;
  /** Optional floor height (mm). When given, every occurrence must be held up from the floor through touching mates. */
  @:optional var floorZ:Float;
  /** Explicit occurrence pairs allowed to share volume (e.g. process contacts, threaded interfaces). */
  @:optional var allowedInterfaces:Array<BlueprintPairAllowance>;
  /** Optional asset resolver passed to `BlueprintCompiler.compileWithRegistry` for `PinnedAsset` blueprints. */
  @:optional var assetResolver:String->Result<String, String>;
  /** Maximum recursion depth for `SubAssembly` blueprints (default 16). */
  @:optional var maxDepth:Int;
}

/** One detected rest interference between two distinct resolved occurrences. */
typedef BlueprintOverlap = {
  var a:String;
  var b:String;
  var volume:Float;
  var allowedVolume:Float;
}

/** One evaluated mate contact between two resolved occurrences. */
typedef BlueprintMateContact = {
  var mateId:String;
  var kind:String;
  var fromOccurrence:String;
  var toOccurrence:String;
  var distance:Float;
  var touching:Bool;
}

/** Structured physical integrity report for an ADR-006 `EvaluatedAssembly`. */
class BlueprintIntegrityReport {
  public final diagnostics:Diagnostics;
  public final occurrencesChecked:Int;
  public final overlaps:ReadonlyArray<BlueprintOverlap>;
  public final mateContacts:ReadonlyArray<BlueprintMateContact>;

  public function new(diagnostics:Diagnostics, occurrencesChecked:Int, overlaps:Array<BlueprintOverlap>,
      mateContacts:Array<BlueprintMateContact>) {
    this.diagnostics = diagnostics;
    this.occurrencesChecked = occurrencesChecked;
    this.overlaps = overlaps;
    this.mateContacts = mateContacts;
  }

  public function errors():Array<Diagnostic> return [for (item in diagnostics.items) if (item.severity == Error) item];

  public function isOk():Bool return !diagnostics.hasErrors();

  /** Throws every error found, one per line. */
  public function require():Void diagnostics.throwIfErrors();
}

/**
 * Lifts `AssemblyIntegrity` physical checks (rest interference + fixed-mate contact/support) onto
 * ADR-006 `EvaluatedAssembly` and `CompiledBlueprint` shapes with deterministic OCCT handle cleanup.
 */
class BlueprintIntegrityBridge {
  static inline final DEFAULT_MAX_DEPTH = 16;

  /**
   * Compiles every resolved occurrence of `assembly` through `BlueprintCompiler.compileWithRegistry`,
   * runs rest interference and support/fixed-mate contact checks, and deterministically releases all
   * compiled blueprints and temporary posed OCCT shapes before returning.
   */
  public static function check(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      ?options:BlueprintIntegrityOptions):BlueprintIntegrityReport {
    final opts = options == null ? ({}:BlueprintIntegrityOptions) : options;
    final maxDepth = opts.maxDepth ?? DEFAULT_MAX_DEPTH;
    final diagnostics = new Diagnostics();
    final compiledByOcc = new Map<String, CompiledBlueprint>();
    final compileFailed = new Map<String, Bool>();
    defer {
      for (compiled in compiledByOcc) compiled.close();
    }

    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        compileFailed.set(occ.id, true);
        diagnostics.error("integrity.blueprint.missing", occ.id,
          'Occurrence "${occ.id}" (${occ.componentId}) has no evaluated blueprint');
        continue;
      }
      switch BlueprintCompiler.compileWithRegistry(bp, registry, opts.assetResolver, maxDepth) {
        case Ok(compiled):
          compiledByOcc.set(occ.id, compiled);
        case Err(reason):
          compileFailed.set(occ.id, true);
          diagnostics.error("integrity.blueprint.compile", occ.id,
            'Occurrence "${occ.id}" (${occ.componentId}) failed to compile: $reason');
      }
    }

    return runChecks(assembly, compiledByOcc, opts, diagnostics, compileFailed);
  }

  /**
   * Runs rest interference and support/fixed-mate contact checks against caller-owned `CompiledBlueprint`s.
   * Caller-owned `CompiledBlueprint`s are borrowed and never closed; all temporary posed OCCT shapes created
   * during checking are deterministically closed before returning.
   */
  public static function checkCompiled(assembly:EvaluatedAssembly,
      compiledByOccurrence:Map<String, CompiledBlueprint>,
      ?options:BlueprintIntegrityOptions):BlueprintIntegrityReport {
    final opts = options == null ? ({}:BlueprintIntegrityOptions) : options;
    return runChecks(assembly, compiledByOccurrence, opts, new Diagnostics(), new Map<String, Bool>());
  }

  static function runChecks(assembly:EvaluatedAssembly, compiledByOccurrence:Map<String, CompiledBlueprint>,
      opts:BlueprintIntegrityOptions, diagnostics:Diagnostics,
      compileFailed:Map<String, Bool>):BlueprintIntegrityReport {
    final contactTolerance = opts.contactTolerance ?? AssemblyIntegrity.CONTACT_TOLERANCE;
    final overlapLimit = opts.overlapLimit ?? AssemblyIntegrity.OVERLAP_LIMIT;
    final meshOverlapLimit = opts.meshOverlapLimit ?? AssemblyIntegrity.MESH_OVERLAP_LIMIT;
    final floorZ = opts.floorZ;

    for (unresolved in assembly.unresolved) {
      diagnostics.error("integrity.blueprint.unresolved", unresolved.id,
        'Unresolved occurrence "${unresolved.id}" (${unresolved.alias}): ${unresolved.diagnostic.message}');
    }

    final posedParts = new Map<String, Part>();
    final boxes = new Map<String, PartBox>();
    final checkedIds:Array<String> = [];
    defer {
      for (part in posedParts) part.close();
    }

    for (occ in assembly.resolved) {
      final compiled = compiledByOccurrence.get(occ.id);
      if (compiled == null) {
        if (!compileFailed.exists(occ.id)) {
          diagnostics.error("integrity.blueprint.missing", occ.id,
            'Missing compiled blueprint for occurrence "${occ.id}" (${occ.componentId})');
        }
        continue;
      }
      if (!occ.pose.isValid()) {
        diagnostics.error("integrity.blueprint.pose", occ.id, 'Occurrence "${occ.id}" has an invalid pose');
        continue;
      }
      var frame:AssemblyFrame;
      try {
        frame = BlueprintCompiler.poseToFrame(occ.pose);
      } catch (error:Exception) {
        diagnostics.error("integrity.blueprint.pose", occ.id,
          'Occurrence "${occ.id}" has an invalid pose: ${error.message}');
        continue;
      }
      final placedShape = PlacementFrames.fromAssemblyFrame(frame).location.apply(compiled.part.shape);
      final posed = new Part(placedShape);
      posedParts.set(occ.id, posed);
      boxes.set(occ.id, PosedParts.boxOf(posed));
      checkedIds.push(occ.id);
    }

    final allowedVolumes = buildAllowedVolumes(assembly, opts, meshOverlapLimit);
    final overlaps = checkInterference(checkedIds, posedParts, boxes, overlapLimit, allowedVolumes, diagnostics);
    final mateContacts = checkSupport(assembly, checkedIds, posedParts, boxes, contactTolerance, floorZ, diagnostics);

    return new BlueprintIntegrityReport(diagnostics, checkedIds.length, overlaps, mateContacts);
  }

  static function buildAllowedVolumes(assembly:EvaluatedAssembly, opts:BlueprintIntegrityOptions,
      meshOverlapLimit:Float):Map<String, Float> {
    final allowed = new Map<String, Float>();
    function allowPair(a:String, b:String, volume:Float):Void {
      allowed.set(a + "|" + b, volume);
      allowed.set(b + "|" + a, volume);
    }
    for (mate in assembly.mates) {
      final fromOcc = parseOccurrenceId(mate.from);
      final toOcc = parseOccurrenceId(mate.to);
      if (fromOcc == null || toOcc == null || fromOcc == toOcc) continue;
      switch mate.kind.trim().toLowerCase() {
        case "mesh", "gear", "rack":
          allowPair(fromOcc, toOcc, meshOverlapLimit);
        case "thread", "process", "interference":
          allowPair(fromOcc, toOcc, Math.POSITIVE_INFINITY);
        default:
      }
    }
    if (opts.allowedInterfaces != null) {
      for (entry in opts.allowedInterfaces) {
        allowPair(entry.a, entry.b, entry.maxVolume ?? Math.POSITIVE_INFINITY);
      }
    }
    return allowed;
  }

  static function checkInterference(ids:Array<String>, parts:Map<String, Part>, boxes:Map<String, PartBox>,
      overlapLimit:Float, allowedVolumes:Map<String, Float>, diagnostics:Diagnostics):Array<BlueprintOverlap> {
    final overlaps:Array<BlueprintOverlap> = [];
    for (i in 0...ids.length) {
      for (j in i + 1...ids.length) {
        final a = ids[i];
        final b = ids[j];
        final partA = parts.get(a);
        final partB = parts.get(b);
        final boxA = boxes.get(a);
        final boxB = boxes.get(b);
        if (partA == null || partB == null || boxA == null || boxB == null) continue;

        final shared = PosedParts.commonVolume(partA, boxA, partB, boxB);
        final declared = allowedVolumes.get(a + "|" + b);
        final limit = declared == null ? overlapLimit : Math.max(declared, overlapLimit);
        if (shared <= limit) continue;

        overlaps.push({
          a: a,
          b: b,
          volume: shared,
          allowedVolume: limit
        });
        diagnostics.error("integrity.overlap", '$a|$b',
          '$a and $b share ${round(shared)} mm³ at rest'
          + (limit > overlapLimit ? ' (allowed interface limit ${round(limit)} mm³)' : ''));
      }
    }
    return overlaps;
  }

  static function checkSupport(assembly:EvaluatedAssembly, ids:Array<String>, parts:Map<String, Part>,
      boxes:Map<String, PartBox>, contactTolerance:Float, floorZ:Null<Float>,
      diagnostics:Diagnostics):Array<BlueprintMateContact> {
    final parent = new Map<String, String>();
    function find(id:String):String {
      var current = id;
      while (true) {
        final next = parent.get(current);
        if (next == null || next == current) return current;
        current = next;
      }
    }
    function join(a:String, b:String):Void parent.set(find(a), find(b));
    for (id in ids) parent.set(id, id);

    final carried = new Map<String, Bool>();
    final declaredChildren = new Map<String, Array<String>>();
    final mateContacts:Array<BlueprintMateContact> = [];

    for (mate in assembly.mates) {
      final fromOcc = parseOccurrenceId(mate.from);
      final toOcc = parseOccurrenceId(mate.to);
      if (fromOcc == null || toOcc == null || fromOcc == toOcc) continue;
      final partA = parts.get(fromOcc);
      final partB = parts.get(toOcc);
      final boxA = boxes.get(fromOcc);
      final boxB = boxes.get(toOcc);
      if (partA == null || partB == null || boxA == null || boxB == null) continue;

      final normalizedKind = mate.kind.trim().toLowerCase();
      final isFixed = isFixedMateKind(normalizedKind);
      final mateId = mate.id ?? (mate.label.trim() != "" ? mate.label.trim() : '${mate.from}->${mate.to}');
      final gap = partA.distance(partB);
      final isTouching = gap <= contactTolerance;

      if (isFixed) {
        if (!reaches(declaredChildren, toOcc, fromOcc)) {
          carried.set(toOcc, true);
          var list = declaredChildren.get(fromOcc);
          if (list == null) {
            list = [];
            declaredChildren.set(fromOcc, list);
          }
          list.push(toOcc);
        }
        mateContacts.push({
          mateId: mateId,
          kind: mate.kind,
          fromOccurrence: fromOcc,
          toOccurrence: toOcc,
          distance: gap,
          touching: isTouching
        });
        if (isTouching) {
          join(fromOcc, toOcc);
        } else {
          diagnostics.error("integrity.support.gap", mateId,
            'Mate $mateId (${mate.kind}) holds $toOcc on $fromOcc, '
            + (Math.isFinite(gap) ? 'which it does not touch: ${round(gap)} mm apart' : 'which it does not reach'));
        }
      } else if (isTouching) {
        join(fromOcc, toOcc);
      }
    }

    final grounded = new Map<String, Bool>();
    for (id in ids) {
      final box = boxes.get(id);
      if (box == null) continue;
      final isGround = if (floorZ == null) {
        !carried.exists(id);
      } else {
        if (box.minZ < floorZ - contactTolerance) {
          diagnostics.error("integrity.support.floor", id,
            '$id reaches ${round(floorZ - box.minZ)} mm below the floor');
        }
        Math.abs(box.minZ - floorZ) <= contactTolerance;
      };
      if (isGround) grounded.set(find(id), true);
    }

    final loose = new Map<String, Array<String>>();
    for (id in ids) {
      final root = find(id);
      if (grounded.exists(root)) continue;
      var group = loose.get(root);
      if (group == null) {
        group = [];
        loose.set(root, group);
      }
      group.push(id);
    }
    for (group in loose) {
      diagnostics.error("integrity.support.ground", group[0],
        'Nothing holds up ${group.length} occurrence(s) from the '
        + (floorZ == null ? "ground" : "floor")
        + ': ${group.slice(0, 6).join(", ")}${group.length > 6 ? ", ..." : ""}');
    }

    return mateContacts;
  }

  static function isFixedMateKind(normalizedKind:String):Bool
    return normalizedKind == "" || normalizedKind == "fixed" || normalizedKind == "bolted"
      || normalizedKind == "welded" || normalizedKind == "fastened";

  static function parseOccurrenceId(portRef:String):Null<String> {
    final dot = portRef.indexOf(".");
    if (dot <= 0) return null;
    final occ = portRef.substr(0, dot).trim();
    return occ == "" ? null : occ;
  }

  static function reaches(edges:Map<String, Array<String>>, start:String, target:String):Bool {
    if (start == target) return true;
    final visited = new Map<String, Bool>();
    final queue = [start];
    visited.set(start, true);
    var head = 0;
    while (head < queue.length) {
      final cur = queue[head++];
      final nextList = edges.get(cur);
      if (nextList == null) continue;
      for (next in nextList) {
        if (next == target) return true;
        if (!visited.exists(next)) {
          visited.set(next, true);
          queue.push(next);
        }
      }
    }
    return false;
  }

  static function round(value:Float):Float return Math.round(value * 1000.0) / 1000.0;
}
