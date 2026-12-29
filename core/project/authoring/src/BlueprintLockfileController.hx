package materia.project.authoring;

import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.project.authoring.ComponentLockfile.LockDriftKind;
import materia.project.authoring.ComponentLockfile.LockTransition;
import materia.project.authoring.ComponentLockfile.LockVerification;
import std.fs.Files;
import std.fs.Path;

typedef PreparedBulkUpgrade = {
  final workingSource:String;
  final prevLockData:materia.project.authoring.ComponentLockfile.LockfileData;
  final previousVersion:String;
  final nextVersion:String;
}

enum SiblingLockfileProbe {
  Found(path:String, content:String);
  ReadFailed(path:String, error:String);
  Missing(defaultTarget:String);
}

/** Structured outcome of verifying a sibling lockfile against an evaluated assembly. */
typedef SiblingLockfileCheck = {
  final status:String;
  final path:Null<String>;
  final ok:Bool;
  final findings:Array<String>;
}

/** Lockfile context and optional target selector for `BlueprintLockfileController.computeRollback`. */
typedef RollbackRequest = {
  verification:Null<LockVerification>,
  lockfileSource:Null<String>,
  previousLockfileSource:Null<String>,
  ?componentId:String,
  ?targetLockSource:String
}

/**
 * Lockfile sibling discovery, verification, upgrade planning, and rollback resolution shared by
 * `BlueprintAssemblySession` (desktop app) and `BlueprintCommandHandler` (headless CLI/MCP).
 */
class BlueprintLockfileController {
  /** Conventional sibling lockfile path (`materia.lock.hxon`) beside an assembly or project file. */
  public static function siblingLockfilePath(filePath:String):String {
    final parent = Path.of(filePath).parent();
    return parent?.join("materia.lock.hxon")?.toString() ?? "materia.lock.hxon";
  }

  /** Named sibling lockfile path (`<stem>.lock.hxon`) beside a `<stem>.assembly.hxon` file, or null. */
  public static function namedSiblingLockfilePath(filePath:String):Null<String> {
    final p = Path.of(filePath);
    final name = p.name();
    if (!name.endsWith(".assembly.hxon")) return null;
    final stem = name.removeSuffix(".assembly.hxon");
    if (stem == "") return null;
    final parent = p.parent();
    return parent?.join('$stem.lock.hxon')?.toString() ?? '$stem.lock.hxon';
  }

  /**
   * Probe `basePaths` in order for an existing sibling lockfile (`materia.lock.hxon`, then
   * `<stem>.lock.hxon` for `.assembly.hxon` files), returning either the loaded file, a read error
   * for an existing file, or the default `materia.lock.hxon` target path beside `basePaths[0]`.
   */
  public static function probeSiblingLockfile(basePaths:Array<String>):Null<SiblingLockfileProbe> {
    if (basePaths.length == 0) return null;
    final defaultTarget = siblingLockfilePath(basePaths[0]);
    for (candidateOwner in basePaths) {
      if (candidateOwner == null || candidateOwner.trim() == "") continue;
      final candidates = [siblingLockfilePath(candidateOwner)];
      final named = namedSiblingLockfilePath(candidateOwner);
      if (named != null) candidates.push(named);
      for (candidate in candidates) {
        if (Files.metadata(candidate).isOk()) {
          return switch Files.readText(candidate) {
            case Ok(content): Found(candidate, content);
            case Err(error): ReadFailed(candidate, 'Could not read "$candidate": ${error.describe()}');
          };
        }
      }
    }
    return Missing(defaultTarget);
  }

  /**
   * Discover and verify a sibling lockfile beside `filePath` against `assembly`.
   * When `hadParamOverrides` is true, validates lockfile syntax without flagging parameter-override drift.
   */
  public static function verifySiblingLockfile(filePath:Null<String>, assembly:EvaluatedAssembly,
      hadParamOverrides:Bool = false):SiblingLockfileCheck {
    if (filePath == null || filePath.trim() == "") {
      return {status: "missing", path: null, ok: true, findings: []};
    }
    return switch probeSiblingLockfile([filePath]) {
      case null | Missing(_):
        {status: "missing", path: null, ok: true, findings: []};
      case ReadFailed(lockPath, error):
        {status: "corrupted", path: lockPath, ok: false, findings: [error]};
      case Found(lockPath, lockSource):
        if (hadParamOverrides) {
          switch ComponentLockfile.parse(lockSource) {
            case Ok(_): {status: "skipped_param_override", path: lockPath, ok: true, findings: []};
            case Err(reason): {status: "corrupted", path: lockPath, ok: false, findings: [reason]};
          }
        } else {
          switch ComponentLockfile.verify(assembly, lockSource) {
            case Ok(verification):
              if (verification.clean) {
                {status: "pinned", path: lockPath, ok: true, findings: []};
              } else {
                {status: "drifted", path: lockPath, ok: false, findings: [for (f in verification.findings) f.message]};
              }
            case Err(reason):
              {status: "corrupted", path: lockPath, ok: false, findings: [reason]};
          }
        }
    };
  }

  /** Compute a single-component lockfile upgrade transition. */
  public static function singleComponentUpgrade(source:String, currentLock:String, registry:ComponentRegistry,
      componentId:String, ?targetVersion:String):Result<LockTransition, String> {
    final cleanId = componentId.trim();
    final resolvedTargetVer = if (targetVersion != null && targetVersion.trim() != "") {
      targetVersion.trim();
    } else {
      switch PurePartComponent.resolveReference(registry, cleanId) {
        case Ok(desc): desc.version;
        case Err(reason): return Err(reason);
      }
    };
    return ComponentLockfile.upgrade(source, currentLock, registry, cleanId, resolvedTargetVer);
  }

  /** Prepare all drifted version upgrades prior to recompiling and re-capturing the lockfile. */
  public static function prepareBulkUpgrade(source:String, currentLock:String, registry:ComponentRegistry,
      status:Null<LockVerification>):Result<PreparedBulkUpgrade, String> {
    final prevLockData = try ComponentLockfile.parse(currentLock);
    var workingSource = source;
    var workingLock = currentLock;
    var previousVersion = "";
    var nextVersion = "";

    if (status != null) {
      final upgradedComponents = Map<String, Bool>();
      for (finding in status.findingsOf(VersionMismatch)) {
        final cid = finding.componentId;
        if (cid == null || cid.trim() == "" || upgradedComponents.exists(cid)) continue;
        final resolvedVer = switch PurePartComponent.resolveReference(registry, cid) {
          case Ok(desc): desc.version;
          case Err(_): null;
        };
        if (resolvedVer == null) continue;
        final tr = try ComponentLockfile.upgrade(workingSource, workingLock, registry, cid, resolvedVer);
        workingSource = tr.assemblySource;
        workingLock = tr.lockSource;
        if (previousVersion == "") previousVersion = tr.previousVersion;
        nextVersion = tr.targetVersion;
        upgradedComponents.set(cid, true);
      }
    }

    return Ok({
      workingSource: workingSource,
      prevLockData: prevLockData,
      previousVersion: previousVersion,
      nextVersion: nextVersion
    });
  }

  /** Classify occurrences changed vs unchanged between `prevLockData` and `evaluated`. */
  public static function diffOccurrences(prevLockData:materia.project.authoring.ComponentLockfile.LockfileData,
      evaluated:EvaluatedAssembly):{
        changed:Array<String>,
        unchanged:Array<String>
      } {
    final changed:Array<String> = [];
    final unchanged:Array<String> = [];
    final sortedResolved = [for (o in evaluated.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      final prev = prevLockData.occurrence(occ.id);
      if (prev != null && prev.componentId == occ.componentId && prev.version == occ.version
        && prev.blueprintSha256 == occ.hash) {
        unchanged.push(occ.id);
      } else {
        changed.push(occ.id);
      }
    }
    return {changed: changed, unchanged: unchanged};
  }

  /** Compute a rollback transition against `request.targetLockSource`, `request.previousLockfileSource`, or current drifted lockfile. */
  public static function computeRollback(source:String, current:EvaluatedAssembly, registry:ComponentRegistry,
      request:RollbackRequest):Result<{
        transition:LockTransition,
        nextPreviousLock:Null<String>
      }, String> {
    final verification = request.verification;
    final lockfileSource = request.lockfileSource;
    final previousLockfileSource = request.previousLockfileSource;
    final componentId = request.componentId;
    final targetLockSource = request.targetLockSource;
    final currentDrifted = verification != null && !verification.clean;
    final hasVersionDrift = verification != null && !verification.clean
      && verification.findingsOf(VersionMismatch).length > 0;
    final baseLock:Null<String> = if (targetLockSource != null) {
      targetLockSource;
    } else if (hasVersionDrift && lockfileSource != null) {
      lockfileSource;
    } else if (previousLockfileSource != null) {
      previousLockfileSource;
    } else if (currentDrifted && lockfileSource != null) {
      lockfileSource;
    } else {
      null;
    };

    if (baseLock == null) return Err("No previous lockfile available for rollback");
    final parsedBase = try ComponentLockfile.parse(baseLock);

    final targetComponents:Array<String> = [];
    if (componentId != null && componentId.trim() != "") {
      targetComponents.push(componentId.trim());
    } else {
      final seen = Map<String, Bool>();
      for (u in current.uses) {
        final cid = u.descriptor?.id ?? u.componentId;
        final locked = parsedBase.packageForUse(u.alias, cid);
        final currentVer = u.descriptor?.version ?? u.version ?? "";
        if (locked != null && locked.version != currentVer && !seen.exists(cid)) {
          seen.set(cid, true);
          targetComponents.push(cid);
        }
      }
      if (targetComponents.length == 0) {
        for (u in current.uses) {
          final cid = u.descriptor?.id ?? u.componentId;
          if (parsedBase.packageForUse(u.alias, cid) != null && !seen.exists(cid)) {
            seen.set(cid, true);
            targetComponents.push(cid);
          }
        }
      }
    }

    if (targetComponents.length == 0) return Err("No locked component packages found to roll back");

    var workingSource = source;
    if (targetComponents.length > 1) {
      for (i in 0...targetComponents.length - 1) {
        final cid = targetComponents[i];
        final pkg = parsedBase.packageForComponent(cid);
        if (pkg == null) continue;
        final step = try ComponentLockfile.upgrade(workingSource, baseLock, registry, cid, pkg.version);
        workingSource = step.assemblySource;
      }
    }

    final finalCid = targetComponents[targetComponents.length - 1];
    final transition = try ComponentLockfile.rollback(workingSource, baseLock, registry, finalCid);
    final nextPrev = (baseLock == previousLockfileSource) ? null : previousLockfileSource;
    return Ok({transition: transition, nextPreviousLock: nextPrev});
  }
}
