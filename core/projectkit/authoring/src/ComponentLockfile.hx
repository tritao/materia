package projectkit.authoring;

import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly;
import std.collections.ReadonlyArray;
import std.document.Block as DocumentBlock;
import std.document.Document;
import std.expression.Context;
import std.expression.Evaluator;
import std.json.Json;
import std.schema.BlockHeader;
import std.schema.Schema;
import std.schema.meta.Block;
import std.schema.meta.Choice;
import std.schema.meta.Doc;
import std.schema.meta.Labels;
import std.text.StringBuilder;

/** Typed schema contract for one `package` block inside `.lock.hxon`. */
@:Labels(1)
struct LockPackageSchemaInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Canonical component ID resolved against the scoped ComponentRegistry.")
  public final component:String;
  @:Doc("Exact pinned component version.")
  public final version:String;
  @:Choice("code,hxonPart,pinnedAsset,assembly")
  @:Doc("Resolved ComponentSourceKind.")
  public final sourceKind:String;
  @:Doc("Optional SHA-256 digest of a PinnedAsset body.")
  public final assetSha256:Null<String>;
}

/** Typed schema contract for one `occurrence` block inside `.lock.hxon`. */
@:Labels(1)
struct LockOccurrenceSchemaInput {
  @:Labels(1)
  public final header:BlockHeader;
  @:Doc("Canonical component ID for this occurrence.")
  public final component:String;
  @:Doc("Exact pinned component version for this occurrence.")
  public final version:String;
  @:Doc("Canonical SHA-256 digest of the evaluated pure-data Blueprint.")
  public final blueprintSha256:String;
}

/** Root typed schema contract for ADR-006 `.lock.hxon` lockfiles (`lockfile.schema.hxon`). */
@:Block("lockfile")
@:Labels(0)
struct LockfileSchemaInput {
  @:Labels(0)
  public final header:BlockHeader;
  @:Doc("Lockfile format version (currently 1).")
  public final version:Int;
  public final packages:Array<LockPackageSchemaInput>;
  public final occurrence:Array<LockOccurrenceSchemaInput>;
}

/** Classification of drift or tampering found when verifying an assembly against a `.lock.hxon` lockfile. */
enum LockDriftKind {
  UnpinnedPackage;
  VersionMismatch;
  BlueprintDrift;
  AssetHashMismatch;
  MissingLockedOccurrence;
  UnresolvedOccurrence;
}

/** One pinned `package` entry parsed from `.lock.hxon`. */
struct LockedPackage {
  public final id:String;
  public final componentId:String;
  public final version:String;
  public final sourceKind:ComponentSourceKind;
  public final assetSha256:Null<String>;
}

/** One pinned `occurrence` entry parsed from `.lock.hxon`. */
struct LockedOccurrence {
  public final id:String;
  public final componentId:String;
  public final version:String;
  public final blueprintSha256:String;
}

/** Parsed, schema-validated representation of an ADR-006 `.lock.hxon` lockfile. */
class LockfileData {
  public final version:Int;
  public final packages:ReadonlyArray<LockedPackage>;
  public final occurrences:ReadonlyArray<LockedOccurrence>;

  final packagesByLabel:Map<String, LockedPackage>;
  final packagesByComponent:Map<String, Array<LockedPackage>>;
  final occurrencesById:Map<String, LockedOccurrence>;

  public function new(version:Int, packages:Array<LockedPackage>, occurrences:Array<LockedOccurrence>) {
    this.version = version;
    this.packages = packages;
    this.occurrences = occurrences;
    packagesByLabel = new Map();
    packagesByComponent = new Map();
    occurrencesById = new Map();
    for (pkg in packages) {
      if (!packagesByLabel.exists(pkg.id)) packagesByLabel.set(pkg.id, pkg);
      final bucket = packagesByComponent.get(pkg.componentId);
      if (bucket != null) bucket.push(pkg) else packagesByComponent.set(pkg.componentId, [pkg]);
    }
    for (occ in occurrences) {
      if (!occurrencesById.exists(occ.id)) occurrencesById.set(occ.id, occ);
    }
  }

  public function packageByLabel(label:String):Null<LockedPackage> return packagesByLabel.get(label);

  public function packageForComponent(componentId:String):Null<LockedPackage> {
    final list = packagesByComponent.get(componentId);
    return (list != null && list.length > 0) ? list[0] : null;
  }

  public function packagesForComponent(componentId:String):Array<LockedPackage> {
    final list = packagesByComponent.get(componentId);
    return list != null ? list.copy() : [];
  }

  public function packageForUse(alias:String, componentId:String):Null<LockedPackage> {
    final byAlias = packagesByLabel.get(alias);
    if (byAlias != null && byAlias.componentId == componentId) return byAlias;
    final byId = packagesByLabel.get(componentId);
    if (byId != null && byId.componentId == componentId) return byId;
    final bucket = packagesByComponent.get(componentId);
    if (bucket != null && bucket.length == 1) return bucket[0];
    return null;
  }

  public function occurrence(id:String):Null<LockedOccurrence> return occurrencesById.get(id);
}

/** One structured finding reported by `ComponentLockfile.verify`. */
struct LockFinding {
  public final kind:LockDriftKind;
  public final target:String;
  public final componentId:Null<String>;
  public final expected:Null<String>;
  public final actual:Null<String>;
  public final message:String;
}

/** Result of verifying an `EvaluatedAssembly` against a `.lock.hxon` lockfile. */
class LockVerification {
  public final clean:Bool;
  public final lockfile:LockfileData;
  public final findings:ReadonlyArray<LockFinding>;

  public function new(lockfile:LockfileData, findings:Array<LockFinding>) {
    this.lockfile = lockfile;
    this.findings = findings;
    this.clean = findings.length == 0;
  }

  public function findingsOf(kind:LockDriftKind):Array<LockFinding>
    return [for (f in findings) if (f.kind == kind) f];

  public function findingsFor(target:String):Array<LockFinding>
    return [for (f in findings) if (f.target == target) f];
}

/** Outcome of an explicit `ComponentLockfile.upgrade` or `ComponentLockfile.rollback`. */
struct LockTransition {
  public final assemblySource:String;
  public final lockSource:String;
  public final previousVersion:String;
  public final targetVersion:String;
  public final changedOccurrences:ReadonlyArray<String>;
  public final unchangedOccurrences:ReadonlyArray<String>;
}

/**
 * Pure-data package lockfile capture, verification, explicit upgrade, and verified rollback
 * for fixed-grammar ADR-006 HXON assemblies (`lockfile.schema.hxon`).
 * Has zero native CAD and zero MachineKit dependency.
 */
class ComponentLockfile {
  public static inline final FORMAT_VERSION = 1;

  static final parsedSchema = switch AuthoringStructSchema.derive(typeInfo<LockfileSchemaInput>(), "lockfile",
    ["packages" => "package"]) {
      case Ok(s): s;
      case Err(error): throw new Exception('Invalid LockfileSchemaInput: $error');
    };

  public static function schema():Schema return parsedSchema;

  /** Parse and schema-validate a `.lock.hxon` document into typed `LockfileData`. */
  public static function parse(source:String):Result<LockfileData, String> {
    final doc = try Document.parse(source).mapErr(e -> e.describe(source));
    if (doc.roots.length != 1 || doc.roots[0].kind != "lockfile")
      return Err("Expected one lockfile root block");
    final root = doc.roots[0];

    // Lockfiles must contain literal values only (no formulas or references).
    final blocks = [root];
    var cursor = 0;
    while (cursor < blocks.length) {
      final block = blocks[cursor++];
      for (child in block.children) blocks.push(child);
      for (label in block.labels) if (label.trim() == "")
        return Err('Empty label in ${block.kind} block at byte ${block.start}');
      for (field in block.fields) switch field.expression {
        case Text(_), Decimal(_, ""):
        default:
          return Err('Expected literal value for "${field.name}" in ${block.kind} block at byte ${field.start}');
      }
    }

    final pathFn = lockBlockPaths();
    final model = try parsedSchema.validate(doc, new Context(), pathFn);

    final version = switch try model.resolve("lockfile.version") {
      case Number(v, "") if (v == FORMAT_VERSION): FORMAT_VERSION;
      case Number(v, _): return Err('Unsupported lockfile version: $v');
      default: return Err("Invalid lockfile version");
    };

    final packages:Array<LockedPackage> = [];
    final seenPackages = new Map<String, Bool>();
    final occurrences:Array<LockedOccurrence> = [];
    final seenOccurrences = new Map<String, Bool>();

    for (block in root.children) {
      final prefix = pathFn(block);
      switch block.kind {
        case "package":
          final label = block.labels[0];
          if (seenPackages.exists(label)) return Err('Duplicate package entry "$label" in lockfile');
          seenPackages.set(label, true);
          final componentId = try resolveRequiredString(model, prefix + ".component", 'package "$label" component');
          final pkgVersion = try resolveRequiredString(model, prefix + ".version", 'package "$label" version');
          final kindText = try resolveRequiredString(model, prefix + ".sourceKind", 'package "$label" sourceKind');
          final sourceKind = try parseSourceKind(kindText);
          final assetSha = resolveOptionalString(model, block, prefix, "assetSha256");
          if (assetSha != null && assetSha.trim() == "")
            return Err('Empty assetSha256 on package "$label"');
          packages.push(new LockedPackage(label, componentId, pkgVersion, sourceKind, assetSha));

        case "occurrence":
          final id = block.labels[0];
          if (seenOccurrences.exists(id)) return Err('Duplicate occurrence entry "$id" in lockfile');
          seenOccurrences.set(id, true);
          final componentId = try resolveRequiredString(model, prefix + ".component",
            'occurrence "$id" component');
          final occVersion = try resolveRequiredString(model, prefix + ".version", 'occurrence "$id" version');
          final blueprintSha = try resolveRequiredString(model, prefix + ".blueprintSha256",
            'occurrence "$id" blueprintSha256');
          occurrences.push(new LockedOccurrence(id, componentId, occVersion, blueprintSha));

        default:
          return Err('Unexpected block "${block.kind}" in lockfile');
      }
    }

    return Ok(new LockfileData(version, packages, occurrences));
  }

  /**
   * Deterministically serialize a canonical `.lock.hxon` pinning every resolved `use` package
   * and every resolved occurrence's exact `blueprintSha256`. Rejects assemblies with unresolved
   * packages/occurrences or build errors.
   */
  public static function capture(assembly:EvaluatedAssembly):Result<String, String> {
    if (assembly.hasErrors()) {
      var firstMessage = "assembly has errors";
      for (d in assembly.diagnostics) {
        if (d.severity == Error) {
          firstMessage = '${d.code}: ${d.message}';
          break;
        }
      }
      return Err('Cannot capture lockfile: $firstMessage');
    }
    if (assembly.unresolved.length > 0) {
      final first = assembly.unresolved[0];
      return Err('Cannot capture lockfile: unresolved occurrence #${first.id} (${first.diagnostic.message})');
    }

    for (u in assembly.uses) {
      if (u.descriptor == null)
        return Err('Cannot capture lockfile: unresolved package "${u.componentId}" (alias "${u.alias}")');
    }

    final assetHashesByAlias = new Map<String, String>();
    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      final hash = occ.hash;
      if (bp == null || hash == null || hash.trim() == "")
        return Err('Cannot capture lockfile: occurrence #${occ.id} has no evaluated blueprint hash');
      if (bp.body is PinnedAsset(_, sha256, _)) {
        if (sha256.trim() == "")
          return Err('Cannot capture lockfile: PinnedAsset occurrence #${occ.id} has empty sha256');
        final existing = assetHashesByAlias.get(occ.alias);
        if (existing != null && existing != sha256)
          return Err('Cannot capture lockfile: conflicting PinnedAsset SHA-256 for alias "${occ.alias}"');
        assetHashesByAlias.set(occ.alias, sha256);
      }
    }

    final sortedUses = [for (u in assembly.uses) u];
    sortedUses.sort((a, b) -> {
      final aId = a.descriptor?.id ?? a.componentId;
      final bId = b.descriptor?.id ?? b.componentId;
      final cmp = std.Comparison.compare(aId, bId);
      return cmp != 0 ? cmp : std.Comparison.compare(a.alias, b.alias);
    });

    final sortedOccurrences = [for (o in assembly.resolved) o];
    sortedOccurrences.sort((a, b) -> std.Comparison.compare(a.id, b.id));

    final out = new StringBuilder();
    out.append("lockfile {\n");
    out.append('  version = $FORMAT_VERSION\n');

    for (u in sortedUses) {
      final desc = u.descriptor;
      if (desc == null) continue;
      final builtAssetSha = assetHashesByAlias.get(u.alias);
      final authoredSha = (u.sha256 != null && u.sha256.trim() != "") ? u.sha256.trim() : null;
      if (builtAssetSha != null && authoredSha != null && builtAssetSha != authoredSha)
        return Err('Cannot capture lockfile: use "${u.alias}" sha256 "$authoredSha" does not match PinnedAsset sha256 "$builtAssetSha"');
      final assetSha = builtAssetSha ?? (desc.sourceKind == PinnedAsset ? authoredSha : null);

      out.append('\n  package ${Json.print(Text(u.alias))} {\n');
      out.append('    component = ${Json.print(Text(desc.id))}\n');
      out.append('    version = ${Json.print(Text(desc.version))}\n');
      out.append('    sourceKind = ${Json.print(Text(formatSourceKind(desc.sourceKind)))}\n');
      if (assetSha != null) out.append('    assetSha256 = ${Json.print(Text(assetSha))}\n');
      out.append('  }\n');
    }

    for (occ in sortedOccurrences) {
      final hash = occ.hash ?? "";
      out.append('\n  occurrence ${Json.print(Text(occ.id))} {\n');
      out.append('    component = ${Json.print(Text(occ.componentId))}\n');
      out.append('    version = ${Json.print(Text(occ.version))}\n');
      out.append('    blueprintSha256 = ${Json.print(Text(hash))}\n');
      out.append('  }\n');
    }

    out.append("}\n");
    final text = out.toString();
    _ = try parse(text);
    return Ok(text);
  }

  /**
   * Compare an evaluated assembly against a `.lock.hxon` lockfile and report structured drift findings.
   * Detects unpinned packages, version mismatches, silent same-version generator drift (`BlueprintDrift`),
   * `PinnedAsset` SHA-256 tampering (`AssetHashMismatch`), missing locked occurrences, and unresolved occurrences.
   */
  public static function verify(assembly:EvaluatedAssembly, lockSource:String):Result<LockVerification, String> {
    final lock = try parse(lockSource);
    final findings:Array<LockFinding> = [];

    // Collect live PinnedAsset hashes per use alias from resolved occurrences.
    final liveAssetHashes = new Map<String, Array<String>>();
    for (occ in assembly.resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      if (bp.body is PinnedAsset(_, sha256, _)) {
        final list = liveAssetHashes.get(occ.alias);
        if (list != null) {
          if (!list.contains(sha256)) list.push(sha256);
        } else {
          liveAssetHashes.set(occ.alias, [sha256]);
        }
      }
    }

    // 1. Report unresolved occurrences deterministically.
    final sortedUnresolved = [for (u in assembly.unresolved) u];
    sortedUnresolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final unresolvedIds = new Map<String, Bool>();
    final unresolvedAliases = new Map<String, Bool>();
    for (u in sortedUnresolved) {
      unresolvedIds.set(u.id, true);
      unresolvedAliases.set(u.alias, true);
      final lockedOcc = lock.occurrence(u.id);
      findings.push(new LockFinding(UnresolvedOccurrence, u.id, u.componentId, lockedOcc?.version, u.version,
        'Occurrence #${u.id} is unresolved: ${u.diagnostic.message}'));
    }

    // 2. Verify every `use` package against locked packages.
    final sortedUses = [for (u in assembly.uses) u];
    sortedUses.sort((a, b) -> {
      final aId = a.descriptor?.id ?? a.componentId;
      final bId = b.descriptor?.id ?? b.componentId;
      final cmp = std.Comparison.compare(aId, bId);
      return cmp != 0 ? cmp : std.Comparison.compare(a.alias, b.alias);
    });

    final lockedPkgByAlias = new Map<String, LockedPackage>();
    for (u in sortedUses) {
      final resolvedId = u.descriptor?.id ?? u.componentId;
      final lockedPkg = lock.packageForUse(u.alias, resolvedId);
      if (lockedPkg != null) lockedPkgByAlias.set(u.alias, lockedPkg);

      final desc = u.descriptor;
      if (desc == null) {
        if (lockedPkg == null) {
          findings.push(new LockFinding(UnpinnedPackage, u.alias, resolvedId, null, u.version,
            'Unresolved package "$resolvedId" (alias "${u.alias}") is not pinned in lockfile'));
        } else if (u.version != null && u.version.trim() != "" && u.version != lockedPkg.version) {
          findings.push(new LockFinding(VersionMismatch, u.alias, resolvedId, lockedPkg.version, u.version,
            'Package "$resolvedId" (alias "${u.alias}") version mismatch: locked "${lockedPkg.version}", requested "${u.version}"'));
        } else if (!unresolvedAliases.exists(u.alias)) {
          findings.push(new LockFinding(UnresolvedOccurrence, u.alias, resolvedId, lockedPkg.version, null,
            'Locked package "$resolvedId" (alias "${u.alias}") could not be resolved from registry'));
        }
        continue;
      }

      if (lockedPkg == null) {
        findings.push(new LockFinding(UnpinnedPackage, u.alias, desc.id, null, desc.version,
          'Package "${desc.id}" (alias "${u.alias}") is not pinned in lockfile'));
        continue;
      }

      if (desc.version != lockedPkg.version) {
        findings.push(new LockFinding(VersionMismatch, u.alias, desc.id, lockedPkg.version, desc.version,
          'Package "${desc.id}" (alias "${u.alias}") version mismatch: locked "${lockedPkg.version}", resolved "${desc.version}"'));
      }

      // Check PinnedAsset SHA-256 integrity.
      final assetHashes = liveAssetHashes.get(u.alias);
      if (assetHashes != null) assetHashes.sort((a, b) -> std.Comparison.compare(a, b));
      final authoredSha = (u.sha256 != null && u.sha256.trim() != "") ? u.sha256.trim() : null;

      if (lockedPkg.assetSha256 != null) {
        if (assetHashes != null && assetHashes.length > 0) {
          for (liveSha in assetHashes) {
            if (liveSha != lockedPkg.assetSha256) {
              findings.push(new LockFinding(AssetHashMismatch, u.alias, desc.id, lockedPkg.assetSha256, liveSha,
                'PinnedAsset SHA-256 mismatch for "${desc.id}" (alias "${u.alias}"): locked "${lockedPkg.assetSha256}", actual "$liveSha"'));
            }
          }
        } else if (authoredSha != null) {
          if (authoredSha != lockedPkg.assetSha256) {
            findings.push(new LockFinding(AssetHashMismatch, u.alias, desc.id, lockedPkg.assetSha256, authoredSha,
              'PinnedAsset SHA-256 mismatch for "${desc.id}" (alias "${u.alias}"): locked "${lockedPkg.assetSha256}", authored "$authoredSha"'));
          }
        } else if (desc.sourceKind != PinnedAsset) {
          findings.push(new LockFinding(AssetHashMismatch, u.alias, desc.id, lockedPkg.assetSha256, null,
            'Package "${desc.id}" (alias "${u.alias}") expected PinnedAsset SHA-256 "${lockedPkg.assetSha256}" but resolved as "${formatSourceKind(desc.sourceKind)}"'));
        }
      } else if (assetHashes != null && assetHashes.length > 0) {
        for (liveSha in assetHashes) {
          findings.push(new LockFinding(AssetHashMismatch, u.alias, desc.id, null, liveSha,
            'Package "${desc.id}" (alias "${u.alias}") produced unpinned PinnedAsset SHA-256 "$liveSha"'));
        }
      }
    }

    // 3. Verify every resolved occurrence against locked occurrences.
    final sortedResolved = [for (o in assembly.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final seenOccIds = new Map<String, Bool>();

    for (occ in sortedResolved) {
      seenOccIds.set(occ.id, true);
      final lockedOcc = lock.occurrence(occ.id);
      final bp = occ.blueprint;
      final hash = occ.hash;

      if (bp == null || hash == null) {
        findings.push(new LockFinding(UnresolvedOccurrence, occ.id, occ.componentId, lockedOcc?.blueprintSha256, null,
          'Occurrence #${occ.id} ("${occ.componentId}") failed to build a blueprint'));
        continue;
      }

      if (lockedOcc == null) {
        findings.push(new LockFinding(BlueprintDrift, occ.id, occ.componentId, null, hash,
          'Occurrence #${occ.id} ("${occ.componentId}@${occ.version}") is not pinned in lockfile'));
        continue;
      }

      if (occ.componentId != lockedOcc.componentId || occ.version != lockedOcc.version) {
        findings.push(new LockFinding(VersionMismatch, occ.id, occ.componentId,
          '${lockedOcc.componentId}@${lockedOcc.version}', '${occ.componentId}@${occ.version}',
          'Occurrence #${occ.id} version mismatch: locked "${lockedOcc.componentId}@${lockedOcc.version}", actual "${occ.componentId}@${occ.version}"'));
        continue;
      }

      if (hash != lockedOcc.blueprintSha256) {
        // If this occurrence is a PinnedAsset whose ONLY change is the already-flagged asset SHA-256,
        // keep the report focused on AssetHashMismatch rather than duplicating BlueprintDrift.
        final lockedPkg = lockedPkgByAlias.get(occ.alias);
        final explainedOnlyByAssetTamper = isExplainedOnlyByAssetHash(bp, lockedPkg?.assetSha256,
          lockedOcc.blueprintSha256);
        if (!explainedOnlyByAssetTamper) {
          findings.push(new LockFinding(BlueprintDrift, occ.id, occ.componentId, lockedOcc.blueprintSha256, hash,
            'Blueprint drift on occurrence #${occ.id} ("${occ.componentId}@${occ.version}"): locked "${lockedOcc.blueprintSha256}", actual "$hash"'));
        }
      }
    }

    // 4. Report locked occurrences missing from the assembly.
    final sortedLockedOccs = [for (o in lock.occurrences) o];
    sortedLockedOccs.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (lockedOcc in sortedLockedOccs) {
      if (!seenOccIds.exists(lockedOcc.id) && !unresolvedIds.exists(lockedOcc.id)) {
        findings.push(new LockFinding(MissingLockedOccurrence, lockedOcc.id, lockedOcc.componentId,
          lockedOcc.blueprintSha256, null,
          'Locked occurrence #${lockedOcc.id} ("${lockedOcc.componentId}@${lockedOcc.version}") is missing from assembly'));
      }
    }

    return Ok(new LockVerification(lock, findings));
  }

  /**
   * Explicitly upgrade `componentId` in `assemblySource` to `targetVersion` via lossless
   * `std.document.Document.setField` edits, re-evaluate against `registry`, verify the upgrade
   * builds cleanly with zero errors, and capture the updated `.lock.hxon`.
   * Leaves inputs, overrides, formulas, mates, connections, bomItems, and comments untouched.
   * On failure (missing version, broken input validation, build error), returns `Err(...)`.
   */
  public static function upgrade(assemblySource:String, lockSource:String, registry:ComponentRegistry,
      componentId:String, targetVersion:String):Result<LockTransition, String> {
    if (componentId.trim() == "") return Err("Component ID must not be empty");
    if (targetVersion.trim() == "") return Err("Target version must not be empty");

    final previousLock = try parse(lockSource);
    _ = try registry.resolve(componentId, targetVersion);

    final updated = try rewriteComponentVersion(assemblySource, componentId, _ -> Ok(targetVersion),
      alias -> previousLock.packageForUse(alias, componentId)?.version);

    final evaluated = try ComponentAssembly.open(updated.source, registry);
    if (evaluated.unresolved.length > 0) {
      final first = evaluated.unresolved[0];
      return Err('Upgrade to "$componentId@$targetVersion" left unresolved occurrence #${first.id}: ${first.diagnostic.message}');
    }
    if (evaluated.hasErrors()) {
      final errDiag = firstError(evaluated);
      return Err('Upgrade to "$componentId@$targetVersion" failed validation: ${errDiag}');
    }

    // If a matching `use` block also had an explicit `sha256` field and the upgraded PinnedAsset
    // changed its asset SHA-256, keep that field in sync losslessly.
    var finalSource = updated.source;
    var finalEval = evaluated;
    final synced = try syncPinnedUseSha256(finalSource, finalEval, componentId);
    if (synced != finalSource) {
      finalSource = synced;
      finalEval = try ComponentAssembly.open(finalSource, registry);
      if (finalEval.hasErrors() || finalEval.unresolved.length > 0)
        return Err('Upgrade to "$componentId@$targetVersion" failed after asset sha256 sync');
    }

    final nextLockSource = try capture(finalEval);

    final changed:Array<String> = [];
    final unchanged:Array<String> = [];
    final sortedResolved = [for (o in finalEval.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      final prev = previousLock.occurrence(occ.id);
      if (prev != null && prev.componentId == occ.componentId && prev.version == occ.version
        && prev.blueprintSha256 == occ.hash) {
        unchanged.push(occ.id);
      } else {
        changed.push(occ.id);
      }
    }

    return Ok(new LockTransition(finalSource, nextLockSource, updated.previousVersion, targetVersion, changed,
      unchanged));
  }

  /**
   * Explicitly roll back `componentId` in `assemblySource` to the pinned version recorded in
   * `previousLockSource`, re-evaluate against `registry`, and verify that the rolled-back assembly
   * reproduces the exact `blueprintSha256` digests in `previousLockSource` (`verify().clean == true`).
   */
  public static function rollback(assemblySource:String, previousLockSource:String, registry:ComponentRegistry,
      componentId:String):Result<LockTransition, String> {
    if (componentId.trim() == "") return Err("Component ID must not be empty");

    final previousLock = try parse(previousLockSource);
    final lockedPkgs = previousLock.packagesForComponent(componentId);
    if (lockedPkgs.length == 0)
      return Err('Lockfile does not contain a pinned package for component "$componentId"');

    // Capture current occurrence hashes before rollback (best-effort; assembly may currently reference a removed version).
    final beforeHashes = new Map<String, {componentId:String, version:String, hash:String}>();
    if (ComponentAssembly.open(assemblySource, registry) is Ok(beforeEval)) {
      for (occ in beforeEval.resolved) {
        if (occ.hash != null)
          beforeHashes.set(occ.id, {componentId: occ.componentId, version: occ.version, hash: occ.hash});
      }
    }

    var restoredVersion = lockedPkgs[0].version;
    final updated = try rewriteComponentVersion(assemblySource, componentId, alias -> {
      final pkg = previousLock.packageForUse(alias, componentId) ?? lockedPkgs[0];
      restoredVersion = pkg.version;
      Ok(pkg.version);
    }, _ -> null, alias -> (previousLock.packageForUse(alias, componentId) ?? lockedPkgs[0]).assetSha256);

    final evaluated = try ComponentAssembly.open(updated.source, registry);
    if (evaluated.unresolved.length > 0) {
      final first = evaluated.unresolved[0];
      return Err('Rollback of "$componentId" to "$restoredVersion" left unresolved occurrence #${first.id}: ${first.diagnostic.message}');
    }
    if (evaluated.hasErrors()) {
      return Err('Rollback of "$componentId" to "$restoredVersion" failed validation: ${firstError(evaluated)}');
    }

    final verification = try verify(evaluated, previousLockSource);
    if (!verification.clean) {
      final summary = [for (f in verification.findings) f.message].join("; ");
      return Err('Rollback of "$componentId" to "$restoredVersion" did not reproduce locked digests: $summary');
    }

    final nextLockSource = try capture(evaluated);

    final changed:Array<String> = [];
    final unchanged:Array<String> = [];
    final sortedResolved = [for (o in evaluated.resolved) o];
    sortedResolved.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    for (occ in sortedResolved) {
      final before = beforeHashes.get(occ.id);
      if (before != null && before.componentId == occ.componentId && before.version == occ.version
        && before.hash == occ.hash) {
        unchanged.push(occ.id);
      } else {
        changed.push(occ.id);
      }
    }

    return Ok(new LockTransition(updated.source, nextLockSource, updated.previousVersion, restoredVersion, changed,
      unchanged));
  }

  public static function formatSourceKind(kind:ComponentSourceKind):String {
    return switch kind {
      case Code: "code";
      case HxonPart: "hxonPart";
      case PinnedAsset: "pinnedAsset";
      case Assembly: "assembly";
    };
  }

  public static function parseSourceKind(text:String):Result<ComponentSourceKind, String> {
    return switch text {
      case "code": Ok(Code);
      case "hxonPart": Ok(HxonPart);
      case "pinnedAsset": Ok(PinnedAsset);
      case "assembly": Ok(Assembly);
      default: Err('Unknown component sourceKind "$text"');
    };
  }

  static function rewriteComponentVersion(assemblySource:String, componentId:String,
      versionForAlias:String->Result<String, String>, fallbackPrevVersion:String->Null<String>,
      ?restoreShaForAlias:String->Null<String>):Result<{
        source:String,
        previousVersion:String
      }, String> {
    var doc = try Document.parse(assemblySource).mapErr(e -> e.describe(assemblySource));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly")
      return Err("Expected one assembly root block");

    final matchingAliases:Array<String> = [];
    var previousVersion:Null<String> = null;
    for (child in doc.roots[0].children) {
      if (child.kind != "use" || child.labels.length != 1) continue;
      final cid = literalStringField(child, "component") ?? literalStringField(child, "package");
      if (cid != componentId) continue;
      final alias = child.labels[0];
      matchingAliases.push(alias);
      if (previousVersion == null) {
        final authoredVer = literalStringField(child, "version");
        previousVersion = (authoredVer != null && authoredVer.trim() != "")
          ? authoredVer : fallbackPrevVersion(alias);
      }
    }

    if (matchingAliases.length == 0)
      return Err('Assembly does not declare a `use` block for component "$componentId"');

    for (alias in matchingAliases) {
      final targetVer = try versionForAlias(alias);
      final useBlock = findUseBlock(doc, alias);
      if (useBlock == null) return Err('Missing use block "$alias" while updating version');
      doc = switch doc.setField(useBlock, "version", Json.print(Text(targetVer))) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
      if (restoreShaForAlias != null) {
        final restoredSha = restoreShaForAlias(alias);
        final updatedUse = findUseBlock(doc, alias);
        if (updatedUse != null && updatedUse.field("sha256") != null && restoredSha != null) {
          doc = switch doc.setField(updatedUse, "sha256", Json.print(Text(restoredSha))) {
            case Ok(next): next;
            case Err(problem): return Err(problem.describe(doc.source));
          };
        }
      }
    }

    return Ok({source: doc.source, previousVersion: previousVersion ?? ""});
  }

  static function syncPinnedUseSha256(assemblySource:String, evaluated:EvaluatedAssembly,
      componentId:String):Result<String, String> {
    var doc = try Document.parse(assemblySource).mapErr(e -> e.describe(assemblySource));
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly") return Ok(assemblySource);

    final builtAssetShaByAlias = new Map<String, String>();
    for (occ in evaluated.resolved) {
      if (occ.componentId != componentId || occ.blueprint == null) continue;
      if (occ.blueprint.body is PinnedAsset(_, sha256, _)) {
        if (sha256.trim() != "") builtAssetShaByAlias.set(occ.alias, sha256);
      }
    }

    for (alias => sha256 in builtAssetShaByAlias) {
      final useBlock = findUseBlock(doc, alias);
      if (useBlock == null || useBlock.field("sha256") == null) continue;
      final currentSha = literalStringField(useBlock, "sha256");
      if (currentSha == sha256) continue;
      doc = switch doc.setField(useBlock, "sha256", Json.print(Text(sha256))) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(doc.source));
      };
    }

    return Ok(doc.source);
  }

  static function findUseBlock(doc:Document, alias:String):Null<DocumentBlock> {
    if (doc.roots.length != 1) return null;
    for (child in doc.roots[0].children) {
      if (child.kind == "use" && child.labels.length == 1 && child.labels[0] == alias) return child;
    }
    return null;
  }

  static function isExplainedOnlyByAssetHash(bp:Blueprint, lockedAssetSha:Null<String>,
      lockedBlueprintSha:String):Bool {
    if (lockedAssetSha == null) return false;
    return switch bp.body {
      case PinnedAsset(path, liveSha, format) if (liveSha != lockedAssetSha):
        final restored = new Blueprint(bp.componentId, bp.version, PinnedAsset(path, lockedAssetSha, format), bp.ports,
          bp.facets, bp.findings);
        restored.hash() == lockedBlueprintSha;
      default: false;
    };
  }

  static function firstError(evaluated:EvaluatedAssembly):String {
    for (d in evaluated.diagnostics) {
      if (d.severity == Error) return '${d.code}: ${d.message}';
    }
    return "unknown error";
  }

  static function lockBlockPaths():DocumentBlock->String {
    final cache = new Map<DocumentBlock, String>();
    return block -> {
      if (block.kind == "lockfile") {
        cache.set(block, "lockfile");
        final used = new Map<String, Bool>();
        for (child in block.children) {
          final seg = child.labels.length > 0 ? sanitizeIdent(child.labels[0]) : ("at_" + child.start);
          var prefix = child.kind + "." + seg;
          if (used.exists(prefix)) prefix = prefix + "_dup_" + child.start;
          used.set(prefix, true);
          cache.set(child, prefix);
        }
        return "lockfile";
      }
      return cache.get(block) ?? (block.kind + ".at_" + block.start);
    };
  }

  static function resolveRequiredString(model:Evaluator, key:String, label:String):Result<String, String> {
    return switch try model.resolve(key) {
      case Text(s) if (s.trim() != ""): Ok(s);
      default: Err('Missing or empty $label');
    };
  }

  static function resolveOptionalString(model:Evaluator, block:DocumentBlock, prefix:String,
      key:String):Null<String> {
    if (block.field(key) == null && !model.hasBinding(prefix + "." + key)) return null;
    return switch model.resolve(prefix + "." + key) {
      case Ok(Text(s)): s;
      default: null;
    };
  }

  static function literalStringField(block:DocumentBlock, key:String):Null<String> {
    return switch block.field(key)?.expression {
      case Text(s): s;
      case Reference(id): id;
      default: null;
    };
  }

  static function sanitizeIdent(text:String):String {
    final out = new StringBuilder();
    for (c in text.codePoints()) {
      final ok = (c >= "0".code && c <= "9".code) || (c >= "a".code && c <= "z".code)
        || (c >= "A".code && c <= "Z".code) || c == "_".code;
      out.appendChar(ok ? c : "_".code);
    }
    final result = out.toString();
    if (result == "") return "_";
    final first = result.codePointAt(result.startIndex());
    return (first >= "0".code && first <= "9".code) ? ("_" + result) : result;
  }
}
