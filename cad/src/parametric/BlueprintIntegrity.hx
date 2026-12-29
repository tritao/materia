package materia.cad.parametric;

import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.Part;
import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.cad.parametric.BlueprintCompiler.ExternalFeatureProvider;
import materia.component.Blueprint.BlueprintPose;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.collections.ReadonlyArray;

/** Severity level of a `BlueprintIntegrity` physical check diagnostic. */
enum abstract BlueprintIntegritySeverity(String) to String {
  var Error = "error";
  var Warning = "warning";
}

/** One structured physical integrity finding emitted by `BlueprintIntegrity`. */
typedef BlueprintIntegrityDiagnostic = {
  var severity:BlueprintIntegritySeverity;
  var code:String;
  var subject:String;
  var message:String;
}

/** Ordered validation findings collected during a `BlueprintIntegrity` check or kinematic sweep. */
class BlueprintIntegrityDiagnostics {
  public final items:Array<BlueprintIntegrityDiagnostic> = [];

  public function new() {}

  public function add(severity:BlueprintIntegritySeverity, code:String, subject:String, message:String):Void {
    items.push({
      severity: severity,
      code: code,
      subject: subject,
      message: message
    });
  }

  public function error(code:String, subject:String, message:String):Void add(Error, code, subject, message);

  public function warning(code:String, subject:String, message:String):Void add(Warning, code, subject, message);

  public function hasErrors():Bool return items.any(item -> item.severity == Error);

  public function warnings():Array<String> return [for (item in items) if (item.severity == Warning) item.message];

  public function throwIfErrors():Void {
    final errors = [for (item in items) if (item.severity == Error) item.message];
    if (errors.length > 0) throw Exception(errors.join("\n"));
  }
}

private struct BlueprintPartBox {

  public function new(public final minX:Float, public final minY:Float, public final minZ:Float,
      public final maxX:Float, public final maxY:Float, public final maxZ:Float) {}
}

/** Pair of occurrences explicitly allowed to share up to `maxVolume` mm³ (unlimited when absent). */
typedef BlueprintPairAllowance = {
  var a:String;
  var b:String;
  @:optional var maxVolume:Float;
}

/** Configuration for `BlueprintIntegrity` physical checks on an ADR-006 `EvaluatedAssembly`. */
typedef BlueprintIntegrityOptions = {
  /** Two occurrences closer than this (mm) count as touching (`BlueprintIntegrity.DEFAULT_CONTACT_TOLERANCE` when absent). */
  @:optional var contactTolerance:Float;
  /** Shared volume (mm³) above which two occurrences interfere (`BlueprintIntegrity.DEFAULT_OVERLAP_LIMIT` when absent). */
  @:optional var overlapLimit:Float;
  /** Shared volume (mm³) allowed for meshing mates (`BlueprintIntegrity.DEFAULT_MESH_OVERLAP_LIMIT` when absent). */
  @:optional var meshOverlapLimit:Float;
  /** Optional floor height (mm). When given, every occurrence must be held up from the floor through touching mates. */
  @:optional var floorZ:Float;
  /** Explicit occurrence pairs allowed to share volume (e.g. process contacts, threaded interfaces). */
  @:optional var allowedInterfaces:Array<BlueprintPairAllowance>;
  /** Optional explicit external geometry asset store passed to `BlueprintCompiler.compileWithRegistry`. */
  @:optional var assetStore:AssetStore;
  /** Maximum recursion depth for `SubAssembly` blueprints (default 16). */
  @:optional var maxDepth:Int;
  /** Optional content-hash cache reused across checks and editor sessions (borrowed, never closed). */
  @:optional var cache:CompiledBlueprintCache;
  /** Supplies the solids of feature kinds that `BlueprintCompiler` does not know. */
  @:optional var externalFeature:ExternalFeatureProvider;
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
  public final overlaps:ReadonlyArray<BlueprintOverlap>;
  public final mateContacts:ReadonlyArray<BlueprintMateContact>;

  public function new(public final diagnostics:BlueprintIntegrityDiagnostics, public final occurrencesChecked:Int,
      overlaps:Array<BlueprintOverlap>, mateContacts:Array<BlueprintMateContact>) {
    this.overlaps = overlaps;
    this.mateContacts = mateContacts;
  }

  public function errors():Array<BlueprintIntegrityDiagnostic>
    return [for (item in diagnostics.items) if (item.severity == Error) item];

  public function isOk():Bool return !diagnostics.hasErrors();

  /** Throws every error found, one per line. */
  public function require():Void diagnostics.throwIfErrors();
}

/** One sampled joint configuration evaluated during `BlueprintIntegrity.checkSweep`. */
typedef BlueprintSweepSample = {
  var mateId:String;
  var kind:String;
  var value:Float;
  var report:BlueprintIntegrityReport;
  var overlaps:ReadonlyArray<BlueprintOverlap>;
}

/** Structured swept kinematic clearance report across sampled joint configurations. */
class BlueprintSweepReport {
  public final samples:ReadonlyArray<BlueprintSweepSample>;
  public final collisionSamples:ReadonlyArray<BlueprintSweepSample>;

  public function new(public final diagnostics:BlueprintIntegrityDiagnostics, public final jointsSwept:Int,
      public final samplesChecked:Int,
      samples:Array<BlueprintSweepSample>, collisionSamples:Array<BlueprintSweepSample>) {
    this.samples = samples;
    this.collisionSamples = collisionSamples;
  }

  public function errors():Array<BlueprintIntegrityDiagnostic>
    return [for (item in diagnostics.items) if (item.severity == Error) item];

  public function isOk():Bool return !diagnostics.hasErrors();

  /** Throws every error found, one per line. */
  public function require():Void diagnostics.throwIfErrors();
}

/**
 * Generic physical integrity checks (rest interference, fixed-mate contact/support, and swept
 * kinematic clearance) for ADR-006 `EvaluatedAssembly` and `CompiledBlueprint` shapes with
 * deterministic OCCT handle cleanup.
 */
class BlueprintIntegrity {
  /** Default distance threshold (mm) within which two occurrences count as touching. */
  public static inline final DEFAULT_CONTACT_TOLERANCE:Float = 0.05;
  /** Default shared volume threshold (mm³) above which two occurrences interfere. */
  public static inline final DEFAULT_OVERLAP_LIMIT:Float = 1e-3;
  /** Default shared volume threshold (mm³) allowed for meshing gear/rack mates. */
  public static inline final DEFAULT_MESH_OVERLAP_LIMIT:Float = 0.05;

  static inline final DEFAULT_MAX_DEPTH:Int = 16;
  static inline final BOX_APART_MARGIN:Float = 1.0;

  /**
   * Compiles every resolved occurrence of `assembly` through `BlueprintCompiler.compileWithRegistry`,
   * runs rest interference and support/fixed-mate contact checks, and deterministically releases all
   * compiled blueprints and temporary posed OCCT shapes before returning.
   */
  public static function check(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      ?options:BlueprintIntegrityOptions):BlueprintIntegrityReport {
    final opts = options ?? ({}:BlueprintIntegrityOptions);
    final diagnostics = BlueprintIntegrityDiagnostics();
    final cache = opts.cache ?? CompiledBlueprintCache();
    final ownsCache = opts.cache == null;
    defer {
      if (ownsCache) cache.close();
    }

    final compiled = compileOccurrences(assembly, registry, opts, cache, diagnostics);
    return runChecks(assembly, compiled.compiledByOcc, opts, diagnostics, compiled.compileFailed);
  }

  /**
   * Runs rest interference and support/fixed-mate contact checks against caller-owned `CompiledBlueprint`s.
   * Caller-owned `CompiledBlueprint`s are borrowed and never closed; all temporary posed OCCT shapes created
   * during checking are deterministically closed before returning.
   */
  public static function checkCompiled(assembly:EvaluatedAssembly,
      compiledByOccurrence:Map<String, CompiledBlueprint>,
      ?options:BlueprintIntegrityOptions):BlueprintIntegrityReport {
    final opts = options ?? ({}:BlueprintIntegrityOptions);
    return runChecks(assembly, compiledByOccurrence, opts, BlueprintIntegrityDiagnostics(),
      Map<String, Bool>());
  }

  /**
   * Sweeps every kinematic `mate` (`prismatic` / `revolute` with finite `[min, max]` limits) across
   * `samplesPerJoint` positions (including `min`, `home`/midpoint, and `max`), evaluates shifted poses via
   * `EvaluatedAssembly.withJointValues`, checks interference against all other occurrences at each sample
   * (skipping fixed-mate contact complaints on moving joints), and deterministically frees EVERY OCCT handle.
   */
  public static function checkSweep(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      samplesPerJoint:Int = 3, ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String> {
    final count = samplesPerJoint ?? 3;
    if (count < 1) return Err('samplesPerJoint must be >= 1 (got $count)');

    final opts = options ?? ({}:BlueprintIntegrityOptions);
    final sweepDiagnostics = BlueprintIntegrityDiagnostics();
    final cache = opts.cache ?? CompiledBlueprintCache();
    final ownsCache = opts.cache == null;
    defer {
      if (ownsCache) cache.close();
    }

    final compiled = compileOccurrences(assembly, registry, opts, cache, sweepDiagnostics);
    return runSweep(assembly, registry, compiled.compiledByOcc, count, opts, sweepDiagnostics, compiled.compileFailed);
  }

  /**
   * Sweeps every kinematic `mate` against caller-owned `CompiledBlueprint`s without recompiling any OCCT
   * solid. Caller-owned `CompiledBlueprint`s are borrowed and never closed; every temporary posed OCCT
   * shape created during sampling is deterministically closed before returning.
   */
  public static function checkSweepCompiled(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOccurrence:Map<String, CompiledBlueprint>, samplesPerJoint:Int = 3,
      ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String> {
    final count = samplesPerJoint ?? 3;
    if (count < 1) return Err('samplesPerJoint must be >= 1 (got $count)');
    final opts = options ?? ({}:BlueprintIntegrityOptions);
    return runSweep(assembly, registry, compiledByOccurrence, count, opts, BlueprintIntegrityDiagnostics(),
      Map<String, Bool>());
  }

  static function compileOccurrences(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      opts:BlueprintIntegrityOptions, cache:CompiledBlueprintCache, diagnostics:BlueprintIntegrityDiagnostics):{
        compiledByOcc:Map<String, CompiledBlueprint>,
        compileFailed:Map<String, Bool>
      } {
    final maxDepth = opts.maxDepth ?? DEFAULT_MAX_DEPTH;
    final compiledByOcc = Map<String, CompiledBlueprint>();
    final compileFailed = Map<String, Bool>();
    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        compileFailed.set(occ.id, true);
        diagnostics.error("integrity.blueprint.missing", occ.id,
          'Occurrence "${occ.id}" (${occ.componentId}) has no evaluated blueprint');
        continue;
      }
      switch cache.getOrCompile(bp, opts.assetStore, registry, maxDepth, opts.externalFeature) {
        case Ok(cached):
          compiledByOcc.set(occ.id, cached.borrowCompiled());
        case Err(reason):
          compileFailed.set(occ.id, true);
          diagnostics.error("integrity.blueprint.compile", occ.id,
            'Occurrence "${occ.id}" (${occ.componentId}) failed to compile: $reason');
      }
    }
    return {compiledByOcc: compiledByOcc, compileFailed: compileFailed};
  }

  static function resolvePendingTopologyMates(assembly:EvaluatedAssembly,
      compiledByOccurrence:Map<String, CompiledBlueprint>):EvaluatedAssembly {
    if (assembly.pendingTopologyMates.length == 0) return assembly;
    final extraPorts = Map<String, Map<String, BlueprintPose>>();
    for (occ in assembly.resolved) {
      final compiled = compiledByOccurrence.get(occ.id);
      if (compiled == null) continue;
      final portMap = Map<String, BlueprintPose>();
      for (portName => rp in compiled.ports) portMap.set(portName, rp.pose);
      extraPorts.set(occ.id, portMap);
    }
    // A face that cannot be found leaves its mate unsolved, which the integrity checks then report.
    _ = BlueprintCompiler.addMateFacePorts(assembly, extraPorts, id -> compiledByOccurrence.get(id)?.part?.shape);
    return switch assembly.resolveWithPortFrames(extraPorts) {
      case Ok(resolved): resolved;
      case Err(_): assembly;
    };
  }

  static function runSweep(assembly:EvaluatedAssembly, registry:ComponentRegistry,
      compiledByOcc:Map<String, CompiledBlueprint>, count:Int, opts:BlueprintIntegrityOptions,
      sweepDiagnostics:BlueprintIntegrityDiagnostics,
      compileFailed:Map<String, Bool>):Result<BlueprintSweepReport, String> {
    final effectiveAssembly = resolvePendingTopologyMates(assembly, compiledByOcc);
    for (unresolved in effectiveAssembly.unresolved) {
      sweepDiagnostics.error("integrity.blueprint.unresolved", unresolved.id,
        'Unresolved occurrence "${unresolved.id}" (${unresolved.alias}): ${unresolved.diagnostic.message}');
    }

    final samples:Array<BlueprintSweepSample> = [];
    final collisionSamples:Array<BlueprintSweepSample> = [];
    var jointsSwept = 0;

    for (mate in effectiveAssembly.mates) {
      if (!mate.isKinematic() || !mate.hasLimits()) continue;
      final lo = mate.min;
      final hi = mate.max;
      if (lo == null || hi == null) continue;
      final toOcc = parseOccurrenceId(mate.to);
      final mateKey = mate.id ?? (toOcc ?? mate.label);
      if (mateKey.trim() == "") continue;
      final mateLabel = mate.id ?? (if (mate.label.trim() != "") mate.label.trim() else '${mate.from}->${mate.to}');
      final unitSuffix = mate.kind.trim().toLowerCase() == "prismatic" ? "mm" : "deg";

      jointsSwept++;
      final values = sweepSampleValues(lo, hi, mate.home, count);
      for (value in values) {
        final overrides = Map<String, Float>();
        overrides.set(mateKey, value);
        final shifted = try effectiveAssembly.withJointValues(overrides, registry);
        final sampleReport = runChecks(shifted, compiledByOcc, opts, BlueprintIntegrityDiagnostics(),
          compileFailed, true);
        final sample:BlueprintSweepSample = {
          mateId: mateLabel,
          kind: mate.kind,
          value: value,
          report: sampleReport,
          overlaps: sampleReport.overlaps
        };
        samples.push(sample);

        if (sampleReport.overlaps.length > 0) {
          collisionSamples.push(sample);
          for (ov in sampleReport.overlaps) {
            sweepDiagnostics.error("integrity.sweep.overlap", '$mateLabel@${round(value)}|${ov.a}|${ov.b}',
              'Kinematic sweep of "$mateLabel" (${mate.kind}) at ${round(value)}$unitSuffix: '
              + '${ov.a} and ${ov.b} overlap by ${round(ov.volume)} mm³');
          }
        }
        for (err in sampleReport.errors()) {
          if (err.code == "integrity.overlap") continue;
          sweepDiagnostics.error("integrity.sweep.error", '$mateLabel@${round(value)}|${err.subject}',
            'Kinematic sweep of "$mateLabel" (${mate.kind}) at ${round(value)}$unitSuffix: ${err.message}');
        }
      }
    }

    return Ok(BlueprintSweepReport(sweepDiagnostics, jointsSwept, samples.length, samples, collisionSamples));
  }

  static function sweepSampleValues(lo:Float, hi:Float, home:Float, samplesPerJoint:Int):Array<Float> {
    if (Math.abs(hi - lo) <= 1e-9) return [lo];
    final homeInside = Math.isFinite(home) && home > lo + 1e-9 && home < hi - 1e-9;
    if (samplesPerJoint == 1) return [homeInside ? home : (lo + hi) * 0.5];
    if (samplesPerJoint == 2) return [lo, hi];
    if (samplesPerJoint == 3) return [lo, homeInside ? home : (lo + hi) * 0.5, hi];

    final out:Array<Float> = [];
    for (k in 0...samplesPerJoint) {
      final t = k / (samplesPerJoint - 1);
      out.push(lo + (hi - lo) * t);
    }
    if (homeInside) {
      var hasHome = false;
      for (v in out) {
        if (Math.abs(v - home) <= 1e-6) {
          hasHome = true;
          break;
        }
      }
      if (!hasHome) {
        var bestIdx = 1;
        var bestDist = Math.abs(out[1] - home);
        for (i in 2...(out.length - 1)) {
          final d = Math.abs(out[i] - home);
          if (d < bestDist) {
            bestDist = d;
            bestIdx = i;
          }
        }
        out[bestIdx] = home;
      }
    }
    return out;
  }

  static function runChecks(assembly:EvaluatedAssembly, compiledByOccurrence:Map<String, CompiledBlueprint>,
      opts:BlueprintIntegrityOptions, diagnostics:BlueprintIntegrityDiagnostics,
      compileFailed:Map<String, Bool>, sweepMode:Bool = false):BlueprintIntegrityReport {
    final effectiveAssembly = resolvePendingTopologyMates(assembly, compiledByOccurrence);
    final contactTolerance = opts.contactTolerance ?? DEFAULT_CONTACT_TOLERANCE;
    final overlapLimit = opts.overlapLimit ?? DEFAULT_OVERLAP_LIMIT;
    final meshOverlapLimit = opts.meshOverlapLimit ?? DEFAULT_MESH_OVERLAP_LIMIT;
    final floorZ = opts.floorZ;

    for (unresolved in effectiveAssembly.unresolved) {
      diagnostics.error("integrity.blueprint.unresolved", unresolved.id,
        'Unresolved occurrence "${unresolved.id}" (${unresolved.alias}): ${unresolved.diagnostic.message}');
    }

    final posedParts = Map<String, Part>();
    final boxes = Map<String, BlueprintPartBox>();
    final checkedIds:Array<String> = [];
    defer {
      for (part in posedParts) part.close();
    }

    for (occ in effectiveAssembly.resolved) {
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
      final posed = Part(placedShape);
      posedParts.set(occ.id, posed);
      boxes.set(occ.id, boxOf(posed));
      checkedIds.push(occ.id);
    }

    final allowedVolumes = buildAllowedVolumes(effectiveAssembly, opts, meshOverlapLimit);
    final overlaps = checkInterference(checkedIds, posedParts, boxes, overlapLimit, allowedVolumes, diagnostics);
    final mateContacts = checkSupport({
      assembly: effectiveAssembly,
      ids: checkedIds,
      parts: posedParts,
      boxes: boxes,
      contactTolerance: contactTolerance,
      floorZ: floorZ,
      sweepMode: sweepMode
    }, diagnostics);

    return BlueprintIntegrityReport(diagnostics, checkedIds.length, overlaps, mateContacts);
  }

  static function buildAllowedVolumes(assembly:EvaluatedAssembly, opts:BlueprintIntegrityOptions,
      meshOverlapLimit:Float):Map<String, Float> {
    final allowed = Map<String, Float>();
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

  static function checkInterference(ids:Array<String>, parts:Map<String, Part>, boxes:Map<String, BlueprintPartBox>,
      overlapLimit:Float, allowedVolumes:Map<String, Float>,
      diagnostics:BlueprintIntegrityDiagnostics):Array<BlueprintOverlap> {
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

        final shared = commonVolume(partA, boxA, partB, boxB);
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

  static function checkSupport(ctx:SupportCheckContext,
      diagnostics:BlueprintIntegrityDiagnostics):Array<BlueprintMateContact> {
    final assembly = ctx.assembly;
    final ids = ctx.ids;
    final parts = ctx.parts;
    final boxes = ctx.boxes;
    final contactTolerance = ctx.contactTolerance;
    final floorZ = ctx.floorZ;
    final sweepMode = ctx.sweepMode;
    final parent = Map<String, String>();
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

    final carried = Map<String, Bool>();
    final declaredChildren = Map<String, Array<String>>();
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
      final mateId = mate.id ?? (if (mate.label.trim() != "") mate.label.trim() else '${mate.from}->${mate.to}');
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
      } else if (isTouching || (sweepMode && mate.isKinematic())) {
        join(fromOcc, toOcc);
      }
    }

    final grounded = Map<String, Bool>();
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

    final loose = Map<String, Array<String>>();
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

  static function boxOf(part:Part):BlueprintPartBox {
    final bounds = part.shape.bounds();
    final low = bounds.get_min();
    final high = bounds.get_max();
    return BlueprintPartBox(low.get_x(), low.get_y(), low.get_z(), high.get_x(), high.get_y(), high.get_z());
  }

  static function boxesApart(a:BlueprintPartBox, b:BlueprintPartBox, margin:Float = BOX_APART_MARGIN):Bool
    return a.minX > b.maxX + margin || b.minX > a.maxX + margin || a.minY > b.maxY + margin
      || b.minY > a.maxY + margin || a.minZ > b.maxZ + margin || b.minZ > a.maxZ + margin;

  static function commonVolume(first:Part, firstBox:BlueprintPartBox, second:Part, secondBox:BlueprintPartBox):Float
    return boxesApart(firstBox, secondBox) ? 0.0 : first.intersectionVolume(second);

  static function isFixedMateKind(normalizedKind:String):Bool
    return normalizedKind == "" || normalizedKind == "fixed" || normalizedKind == "bolted"
      || normalizedKind == "welded" || normalizedKind == "fastened";

  static function parseOccurrenceId(portRef:String):Null<String> {
    final dot = portRef.find(".");
    if (dot == null || dot.equals(portRef.startIndex())) return null;
    final occ = portRef.slice(portRef.startIndex(), dot).trim();
    return occ == "" ? null : occ;
  }

  static function reaches(edges:Map<String, Array<String>>, start:String, target:String):Bool {
    if (start == target) return true;
    final visited = Map<String, Bool>();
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

  static function round(value:Float):Float return value.roundTo(3);
}

private typedef SupportCheckContext = {
  assembly:EvaluatedAssembly,
  ids:Array<String>,
  parts:Map<String, Part>,
  boxes:Map<String, BlueprintPartBox>,
  contactTolerance:Float,
  floorZ:Null<Float>,
  sweepMode:Bool
}
