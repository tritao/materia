package deliverykit;

import archkit.Plan;
import archkit.WindowBlueprint;
import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentLockfile;
import std.collections.ReadonlyArray;
import std.expression.Value;
import std.json.Json;
import std.text.StringBuilder;

/** Classification of one AEC kit component entry when verifying against a `.lock.hxon` lockfile. */
enum KitLockStatus implements Equatable {
  Clean;
  Drifted;
  Missing;
  Added;
  VersionMismatch;
  AssetMismatch;
  Unresolved;
}

/** One evaluated AEC blueprint pinned by occurrence/physical ID. */
struct KitBlueprintPin {
  public final id:String;
  public final blueprint:Blueprint;
  public final sourceKind:ComponentSourceKind = Code;
  public final alias:String = "";
}

/** Structured per-entry verification status with exact old vs new versions and hashes. */
struct KitLockEntryStatus {
  public final status:KitLockStatus;
  public final id:String;
  public final componentId:String;
  public final lockedVersion:Null<String>;
  public final actualVersion:Null<String>;
  public final lockedHash:Null<String>;
  public final actualHash:Null<String>;
  public final message:String;
}

/** Result of verifying an AEC kit or assembly against a `.lock.hxon` lockfile. */
class KitLockReport {
  public final clean:Bool;
  public final lockfile:LockfileData;
  public final entries:ReadonlyArray<KitLockEntryStatus>;

  public function new(lockfile:LockfileData, entries:Array<KitLockEntryStatus>) {
    this.lockfile = lockfile;
    this.entries = entries;
    var ok = true;
    for (entry in entries) if (entry.status != Clean) {
      ok = false;
      break;
    }
    clean = ok;
  }

  public function byStatus(status:KitLockStatus):Array<KitLockEntryStatus>
    return [for (e in entries) if (e.status == status) e];

  public function cleanEntries():Array<KitLockEntryStatus> return byStatus(Clean);
  public function drifted():Array<KitLockEntryStatus> return byStatus(Drifted);
  public function missing():Array<KitLockEntryStatus> return byStatus(Missing);
  public function added():Array<KitLockEntryStatus> return byStatus(Added);

  /** Renders a deterministic human-readable report with exact old vs new blueprint hashes. */
  public function report():String {
    final out = new StringBuilder();
    if (clean) {
      out.append('Lockfile clean: ${entries.length} pinned component(s) verified.\n');
    } else {
      final issues = entries.filter(e -> e.status != Clean);
      out.append('Lockfile verification failed: ${issues.length} issue(s) across ${entries.length} component(s).\n');
    }
    for (entry in entries) {
      final tag = switch entry.status {
        case Clean: "CLEAN";
        case Drifted: "DRIFTED";
        case Missing: "MISSING";
        case Added: "ADDED";
        case VersionMismatch: "VERSION";
        case AssetMismatch: "ASSET";
        case Unresolved: "UNRESOLVED";
      };
      out.append('  [$tag] ${entry.id} (${entry.componentId}): ${entry.message}\n');
      if (entry.status != Clean && (entry.lockedHash != null || entry.actualHash != null)) {
        out.append('    locked=${entry.lockedHash ?? "-"} actual=${entry.actualHash ?? "-"}\n');
      }
    }
    return out.toString();
  }
}

/** Result of upgrading an AEC kit lockfile to match live evaluated blueprints. */
struct KitUpgradeResult {
  public final lockSource:String;
  public final updatedIds:ReadonlyArray<String>;
  public final addedIds:ReadonlyArray<String>;
  public final removedIds:ReadonlyArray<String>;
  public final unchangedIds:ReadonlyArray<String>;
}

/**
 * AEC kit pinning, blueprint-hash drift detection, and upgrade workflow built directly on
 * `projectkit.authoring.ComponentLockfile` and `componentkit.BlueprintHash`.
 */
class KitLockfile {
  /** Fresh scoped registry populated with standard AEC component descriptors (`archkit.WindowBlueprint`). */
  public static function defaultRegistry():ComponentRegistry {
    final reg = new ComponentRegistry();
    _ = reg.register(WindowBlueprint.descriptor());
    return reg;
  }

  /** Evaluates every window occurrence in `plan.building` through `registry` as deterministic `KitBlueprintPin`s. */
  public static function pinsFromPlan(plan:Plan, ?registry:ComponentRegistry):Result<Array<KitBlueprintPin>, String> {
    final reg = registry ?? defaultRegistry();
    final desc = try reg.resolve(WindowBlueprint.ID);
    final pins:Array<KitBlueprintPin> = [];
    for (storey in plan.building.storeys) {
      for (wall in storey.walls) {
        for (opening in wall.openings) {
          if (opening.kind != "window") continue;
          final op = opening.operation.trim() == "" ? "fixed" : opening.operation.trim();
          final inputs:Map<String, Value> = [
            "width" => Number(opening.width, "length"),
            "height" => Number(opening.height, "length"),
            "sill" => Number(opening.sill, "length"),
            "frameWidth" => Number(opening.frameWidth, "length"),
            "frameDepth" => Number(opening.frameDepth, "length"),
            "framePosition" => Text(opening.framePosition),
            "setback" => Number(opening.setback, "length"),
            "sillThickness" => Number(opening.sillThickness, "length"),
            "sillProjection" => Number(opening.sillProjection, "length"),
            "lintelHeight" => Number(opening.lintelHeight, "length"),
            "mullions" => Number(opening.mullions, ""),
            "transoms" => Number(opening.transoms, ""),
            "operation" => Text(op),
            "frameFinish" => Text(opening.frameFinish)
          ];
          final wallFace = wall.face.trim() != "" ? wall.face : null;
          final host = WindowBlueprint.host(wall.assembly.thickness, wall.length, storey.clearHeight, wallFace);
          final bp = try desc.build(inputs, host);
          if (bp.hasErrors()) {
            final msg = [for (f in bp.findings) if (f.severity == Error) f.message].join("; ");
            return Err('Window ${storey.id}/${wall.id}/${opening.id} failed blueprint validation: $msg');
          }
          final pinId = '${storey.id}/${wall.id}/${opening.id}';
          pins.push(new KitBlueprintPin(pinId, bp, desc.sourceKind, WindowBlueprint.ID));
        }
      }
    }
    pins.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return Ok(pins);
  }

  /** Captures a canonical `.lock.hxon` directly from an evaluated ADR-006 `ComponentAssembly`. */
  public static function captureAssembly(assembly:EvaluatedAssembly):Result<String, String>
    return ComponentLockfile.capture(assembly);

  /** Captures a canonical `.lock.hxon` for all pinned AEC blueprint occurrences in `plan`. */
  public static function capturePlan(plan:Plan, ?registry:ComponentRegistry):Result<String, String> {
    final reg = registry ?? defaultRegistry();
    final pins = try pinsFromPlan(plan, reg);
    return captureBlueprints(pins, reg);
  }

  /**
   * Deterministically serializes a canonical `.lock.hxon` pinning component packages (ID, version,
   * sourceKind, optional PinnedAsset SHA-256) and every evaluated blueprint's `BlueprintHash` digest.
   * Round-trip validated against `ComponentLockfile.parse`.
   */
  public static function captureBlueprints(pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<String, String> {
    final seenIds = new Map<String, Bool>();
    final packages = new Map<String, {
      alias:String,
      componentId:String,
      version:String,
      sourceKind:ComponentSourceKind,
      assetSha256:Null<String>
    }>();

    final sorted = pins.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.id, b.id));

    for (pin in sorted) {
      if (pin.id.trim() == "") return Err("Cannot capture lockfile: empty component occurrence id");
      if (seenIds.exists(pin.id)) return Err('Cannot capture lockfile: duplicate occurrence id "${pin.id}"');
      seenIds.set(pin.id, true);
      final bp = pin.blueprint;
      if (bp.hasErrors())
        return Err('Cannot capture lockfile: blueprint "${pin.id}" (${bp.componentId}) has errors');

      var sourceKind = pin.sourceKind;
      if (registry != null) {
        final resolved = try registry.resolve(bp.componentId, bp.version);
        sourceKind = resolved.sourceKind;
      }

      var assetSha:Null<String> = null;
      switch bp.body {
        case PinnedAsset(_, sha256, _):
          if (sha256.trim() == "")
            return Err('Cannot capture lockfile: PinnedAsset "${pin.id}" has empty sha256');
          assetSha = sha256;
        default:
      }

      final pkgAlias = pin.alias.trim() != "" ? pin.alias.trim() : bp.componentId;
      final existing = packages.get(pkgAlias);
      if (existing != null) {
        if (existing.componentId != bp.componentId || existing.version != bp.version)
          return Err('Cannot capture lockfile: conflicting package versions for "$pkgAlias"');
        if (existing.assetSha256 != null && assetSha != null && existing.assetSha256 != assetSha)
          return Err('Cannot capture lockfile: conflicting PinnedAsset SHA-256 for "$pkgAlias"');
        if (existing.assetSha256 == null && assetSha != null) {
          packages.set(pkgAlias, {
            alias: pkgAlias,
            componentId: existing.componentId,
            version: existing.version,
            sourceKind: existing.sourceKind,
            assetSha256: assetSha
          });
        }
      } else {
        packages.set(pkgAlias, {
          alias: pkgAlias,
          componentId: bp.componentId,
          version: bp.version,
          sourceKind: sourceKind,
          assetSha256: assetSha
        });
      }
    }

    final pkgList = [for (p in packages) p];
    pkgList.sort((a, b) -> {
      final cmp = std.Comparison.compare(a.componentId, b.componentId);
      return cmp != 0 ? cmp : std.Comparison.compare(a.alias, b.alias);
    });

    final out = new StringBuilder();
    out.append("lockfile {\n");
    out.append('  version = ${ComponentLockfile.FORMAT_VERSION}\n');

    for (pkg in pkgList) {
      out.append('\n  package ${Json.print(Text(pkg.alias))} {\n');
      out.append('    component = ${Json.print(Text(pkg.componentId))}\n');
      out.append('    version = ${Json.print(Text(pkg.version))}\n');
      out.append('    sourceKind = ${Json.print(Text(ComponentLockfile.formatSourceKind(pkg.sourceKind)))}\n');
      if (pkg.assetSha256 != null) out.append('    assetSha256 = ${Json.print(Text(pkg.assetSha256))}\n');
      out.append('  }\n');
    }

    for (pin in sorted) {
      final bp = pin.blueprint;
      final hash = bp.hash();
      out.append('\n  occurrence ${Json.print(Text(pin.id))} {\n');
      out.append('    component = ${Json.print(Text(bp.componentId))}\n');
      out.append('    version = ${Json.print(Text(bp.version))}\n');
      out.append('    blueprintSha256 = ${Json.print(Text(hash))}\n');
      out.append('  }\n');
    }

    out.append("}\n");
    final text = out.toString();
    _ = try ComponentLockfile.parse(text);
    return Ok(text);
  }

  /**
   * Verifies a `.lock.hxon` lockfile against evaluated blueprints and optional live `ComponentRegistry`,
   * reporting clean, drifted, missing, added, version-mismatched, asset-mismatched, and unresolved entries
   * with exact old vs new blueprint hashes.
   */
  public static function verify(lockSource:String, pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<KitLockReport, String> {
    final lock = try ComponentLockfile.parse(lockSource);
    final entries:Array<KitLockEntryStatus> = [];
    final seen = new Map<String, Bool>();

    final sorted = pins.copy();
    sorted.sort((a, b) -> std.Comparison.compare(a.id, b.id));

    for (pin in sorted) {
      if (seen.exists(pin.id)) return Err('Duplicate occurrence id "${pin.id}" in verification input');
      seen.set(pin.id, true);

      final bp = pin.blueprint;
      final actualHash = bp.hash();
      final lockedOcc = lock.occurrence(pin.id);

      if (registry != null && !registry.has(bp.componentId, bp.version)) {
        entries.push(new KitLockEntryStatus(Unresolved, pin.id, bp.componentId, lockedOcc?.version, bp.version,
          lockedOcc?.blueprintSha256, actualHash,
          'Component "${bp.componentId}@${bp.version}" is not registered in live registry'));
        continue;
      }

      if (lockedOcc == null) {
        entries.push(new KitLockEntryStatus(Added, pin.id, bp.componentId, null, bp.version, null, actualHash,
          'Component occurrence "${pin.id}" (${bp.componentId}@${bp.version}) is not pinned in lockfile'));
        continue;
      }

      if (bp.componentId != lockedOcc.componentId || bp.version != lockedOcc.version) {
        entries.push(new KitLockEntryStatus(VersionMismatch, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash,
          'Version mismatch: locked "${lockedOcc.componentId}@${lockedOcc.version}", live "${bp.componentId}@${bp.version}"'));
        continue;
      }

      final alias = pin.alias.trim() != "" ? pin.alias.trim() : bp.componentId;
      final lockedPkg = lock.packageForUse(alias, bp.componentId);
      final assetSha = switch bp.body {
        case PinnedAsset(_, sha, _): sha;
        default: null;
      };
      if (lockedPkg != null && lockedPkg.assetSha256 != null && assetSha != null
        && lockedPkg.assetSha256 != assetSha) {
        entries.push(new KitLockEntryStatus(AssetMismatch, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash,
          'PinnedAsset SHA-256 mismatch: locked "${lockedPkg.assetSha256}", live "$assetSha"'));
        continue;
      }

      if (actualHash != lockedOcc.blueprintSha256) {
        entries.push(new KitLockEntryStatus(Drifted, pin.id, bp.componentId, lockedOcc.version, bp.version,
          lockedOcc.blueprintSha256, actualHash, 'Blueprint hash drifted at same version ${bp.version}'));
        continue;
      }

      entries.push(new KitLockEntryStatus(Clean, pin.id, bp.componentId, lockedOcc.version, bp.version,
        lockedOcc.blueprintSha256, actualHash, 'Matches locked digest'));
    }

    final lockedOccs = [for (occ in lock.occurrences) occ];
    lockedOccs.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (lockedOcc in lockedOccs) {
      if (!seen.exists(lockedOcc.id)) {
        entries.push(new KitLockEntryStatus(Missing, lockedOcc.id, lockedOcc.componentId, lockedOcc.version, null,
          lockedOcc.blueprintSha256, null,
          'Locked component occurrence "${lockedOcc.id}" (${lockedOcc.componentId}@${lockedOcc.version}) is missing'));
      }
    }

    return Ok(new KitLockReport(lock, entries));
  }

  /** Verifies an AEC `Plan` against an existing `.lock.hxon` lockfile. */
  public static function verifyPlan(plan:Plan, lockSource:String,
      ?registry:ComponentRegistry):Result<KitLockReport, String> {
    final reg = registry ?? defaultRegistry();
    final pins = try pinsFromPlan(plan, reg);
    return verify(lockSource, pins, reg);
  }

  /** Verifies an evaluated ADR-006 `ComponentAssembly` against `.lock.hxon` via `ComponentLockfile.verify`. */
  public static function verifyAssembly(assembly:EvaluatedAssembly, lockSource:String):Result<KitLockReport, String> {
    final raw = try ComponentLockfile.verify(assembly, lockSource);
    final entries:Array<KitLockEntryStatus> = [];
    final flaggedIds = new Map<String, Bool>();

    for (f in raw.findings) {
      final status = switch f.kind {
        case BlueprintDrift: f.expected == null ? Added : Drifted;
        case MissingLockedOccurrence: Missing;
        case VersionMismatch: VersionMismatch;
        case AssetHashMismatch: AssetMismatch;
        case UnpinnedPackage: Added;
        case UnresolvedOccurrence: Unresolved;
      };
      flaggedIds.set(f.target, true);
      final lockedOcc = raw.lockfile.occurrence(f.target);
      final liveOcc = assembly.occurrence(f.target);
      entries.push(new KitLockEntryStatus(status, f.target, f.componentId ?? lockedOcc?.componentId ?? "",
        lockedOcc?.version, liveOcc?.version, lockedOcc?.blueprintSha256 ?? f.expected, liveOcc?.hash ?? f.actual,
        f.message));
    }

    final sortedResolved = [for (o in assembly.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      if (flaggedIds.exists(occ.id)) continue;
      final lockedOcc = raw.lockfile.occurrence(occ.id);
      if (lockedOcc != null && occ.hash == lockedOcc.blueprintSha256) {
        entries.push(new KitLockEntryStatus(Clean, occ.id, occ.componentId, lockedOcc.version, occ.version,
          lockedOcc.blueprintSha256, occ.hash, "Matches locked digest"));
      }
    }

    entries.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    return Ok(new KitLockReport(raw.lockfile, entries));
  }

  /** Upgrades an existing `.lock.hxon` to match the live evaluated blueprints, reporting every transition. */
  public static function upgrade(lockSource:String, pins:Array<KitBlueprintPin>,
      ?registry:ComponentRegistry):Result<KitUpgradeResult, String> {
    final before = try verify(lockSource, pins, registry);
    final nextLock = try captureBlueprints(pins, registry);
    final after = try verify(nextLock, pins, registry);
    if (!after.clean) return Err('Upgraded lockfile failed self-verification: ${after.report()}');

    final updated:Array<String> = [];
    final added:Array<String> = [];
    final removed:Array<String> = [];
    final unchanged:Array<String> = [];
    for (entry in before.entries) switch entry.status {
      case Clean: unchanged.push(entry.id);
      case Added: added.push(entry.id);
      case Missing: removed.push(entry.id);
      case Drifted, VersionMismatch, AssetMismatch, Unresolved: updated.push(entry.id);
    }
    return Ok(new KitUpgradeResult(nextLock, updated, added, removed, unchanged));
  }

  /** Upgrades a building's `.lock.hxon` to match the current live building and registry. */
  public static function upgradePlan(plan:Plan, lockSource:String,
      ?registry:ComponentRegistry):Result<KitUpgradeResult, String> {
    final reg = registry ?? defaultRegistry();
    final pins = try pinsFromPlan(plan, reg);
    return upgrade(lockSource, pins, reg);
  }

  /** Delegates assembly-level component version upgrade directly to `ComponentLockfile.upgrade`. */
  public static function upgradeAssembly(assemblySource:String, lockSource:String, registry:ComponentRegistry,
      componentId:String, targetVersion:String):Result<LockTransition, String>
    return ComponentLockfile.upgrade(assemblySource, lockSource, registry, componentId, targetVersion);
}
