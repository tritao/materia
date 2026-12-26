package machinekit.assembly;

import componentkit.ComponentRegistry;
import machinekit.assembly.BomDocument.BomAssemblyNode;
import machinekit.assembly.BomDocument.BomUseKind;
import machinekit.blueprints.MachineKitBlueprints;
import machinekit.catalog.RepositoryRoot;
import machinekit.component.BomItem;
import machinekit.component.BomReleases;
import machinekit.component.BomRevision;
import machinekit.component.Procurement;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.PurePartComponent;
import std.document.Document;
import std.fs.EntryKind;
import std.fs.Files;
import std.fs.Path;

/** Exports a schema-v1 `BomDocument` directly from an ADR-006 `.assembly.hxon` file. */
class Adr006Bom {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;

  /** Evaluates `assemblyPath` (relative to the repository root or direct) and builds its BOM document. */
  public static function fromAssemblyFile(machineId:String, assemblyPath:String, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    final resolved = resolvePath(assemblyPath);
    final source = switch Files.readText(resolved) {
      case Ok(text): text;
      case Err(error): throw 'Failed to read ADR-006 assembly "$resolved": $error';
    };
    final registry = new ComponentRegistry();
    if (MachineKitBlueprints.registerAll(registry) is Err(error)) {
      throw 'Failed to register MachineKit blueprints: $error';
    }
    final parent = Path.of(resolved).parent();
    if (parent != null) {
      final rootDir = parent.toString();
      registerProjectTree(registry, rootDir, resolved);
      registerReferencedSiblings(registry, rootDir, source);
      // Re-run local sub-assemblies in case one depended on a sibling machine (e.g. machines.robot-arm).
      registerScopedAssemblies(registry, rootDir, resolved);
    }
    final evaluated = switch ComponentAssembly.open(source, registry) {
      case Ok(result): result;
      case Err(error): throw 'Failed to evaluate ADR-006 assembly "$resolved": $error';
    };
    return fromEvaluated(machineId, evaluated, sourceCommit, generatedAt, releases);
  }

  /** Converts an already-evaluated ADR-006 assembly into a schema-v1 `BomDocument`. */
  public static function fromEvaluated(machineId:String, evaluated:EvaluatedAssembly, sourceCommit:String,
      generatedAt:String, ?releases:BomReleases):BomDocument {
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      throw 'ADR-006 assembly "$machineId" has evaluation errors: ' + errors.join("; ");
    }
    if (evaluated.unresolved.length > 0) {
      final missing = [for (u in evaluated.unresolved) '${u.id}(${u.componentId ?? u.alias})'];
      throw 'ADR-006 assembly "$machineId" has unresolved occurrences: ' + missing.join(", ");
    }
    final root = new BomAssemblyNode("");
    for (line in evaluated.billOfMaterials()) {
      final firstOcc = line.sources.length > 0 ? evaluated.occurrence(line.sources[0]) : null;
      final kind = firstOcc != null ? BomUseKind.Member : BomUseKind.Inventory;
      final usePath = firstOcc != null
        ? line.sources.join(",")
        : "@inventory/" + (line.sources.length > 0 ? line.sources[0] : line.partNumber);
      final typeId = firstOcc != null ? firstOcc.descriptor.id : null;
      final fallbackFingerprint = BomRevision.fingerprint([
        "adr006",
        line.partNumber,
        line.description,
        line.unit,
        line.category,
        line.manufacturer ?? ""
      ].join("|"), 1);
      final fingerprint = (firstOcc != null && line.sources.length == 1 && firstOcc.hash != null)
        ? firstOcc.hash
        : fallbackFingerprint;
      final item:BomItem = {
        partNumber: line.partNumber,
        description: line.description,
        quantity: 1,
        material: null,
        typeId: typeId,
        fingerprint: fingerprint,
        procurement: Procurement.Buy(line.manufacturer, null, null),
        maturity: "Stated",
        measure: {value: line.quantity, unit: bomUnit(line.unit)}
      };
      root.lines.push(BomDocument.occurrence(item, kind, usePath, 1, null));
    }
    return new BomDocument(machineId, sourceCommit, generatedAt, root, releases);
  }

  static function resolvePath(assemblyPath:String):String {
    if (Files.metadata(assemblyPath).isOk()) return assemblyPath;
    if (!Path.of(assemblyPath).isAbsolute()) {
      final candidate = RepositoryRoot.path(assemblyPath);
      if (Files.metadata(candidate).isOk()) return candidate;
    }
    return assemblyPath;
  }

  static function registerProjectTree(registry:ComponentRegistry, directory:String,
      excludeAssemblyPath:Null<String>):Void {
    registerScopedParts(registry, directory);
    registerScopedAssemblies(registry, directory, excludeAssemblyPath);
  }

  static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String):Void {
    final rootPath = Path.of(rootDir);
    final ownFolder = rootPath.name();
    final parentPath = rootPath.parent();
    if (parentPath == null) return;
    final parentName = parentPath.name();
    if (parentName == "") return;

    final prefix = parentName + ".";
    final visited = new Map<String, Bool>();
    if (ownFolder != "") visited.set(ownFolder, true);

    final siblingDirs:Array<String> = [];
    final pendingSources:Array<String> = [assemblySource];
    while (pendingSources.length > 0 && siblingDirs.length < MAX_SUBASSEMBLY_DEPTH) {
      final src = pendingSources.shift();
      if (src == null) break;
      for (compId in extractUseComponentIds(src)) {
        if (registry.has(compId) || !compId.startsWith(prefix)) continue;
        final rest = compId.removePrefix(prefix);
        final siblingName = rest.splitOnce(".")?.before ?? rest;
        if (siblingName == "" || visited.exists(siblingName)) continue;
        visited.set(siblingName, true);
        final siblingDir = parentPath.join(siblingName).toString();
        final isDir = switch Files.metadata(siblingDir) {
          case Ok(meta): meta.isDirectory();
          case Err(_): false;
        };
        if (!isDir) continue;
        siblingDirs.push(siblingDir);
        final foundAsms:Array<{relStem:String, filePath:String}> = [];
        collectFilesWithSuffix(siblingDir, "", ".assembly.hxon", foundAsms);
        for (entry in foundAsms) {
          if (Files.readText(entry.filePath) is Ok(text)) pendingSources.push(text);
        }
      }
    }
    if (siblingDirs.length == 0) return;
    for (dir in siblingDirs) registerScopedParts(registry, dir);
    var progress = true;
    var pass = 0;
    while (progress && pass < MAX_SUBASSEMBLY_DEPTH) {
      progress = false;
      pass++;
      for (dir in siblingDirs) {
        if (registerScopedAssemblies(registry, dir, null) > 0) progress = true;
      }
    }
  }

  static function registerScopedParts(registry:ComponentRegistry, directory:String):Void {
    final found:Array<{relStem:String, filePath:String}> = [];
    collectFilesWithSuffix(directory, "", ".part.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.relStem, b.relStem));
    final dirPath = Path.of(directory);
    final folderName = dirPath.name();
    final parentName = dirPath.parent()?.name() ?? "";
    for (entry in found) {
      final stem = Path.of(entry.filePath).name().removeSuffix(".part.hxon");
      final candidateIds = partCandidateIds(entry.relStem, folderName, parentName, stem);
      var needsAny = false;
      for (cid in candidateIds) {
        if (!registry.has(cid, "1.0.0")) {
          needsAny = true;
          break;
        }
      }
      if (!needsAny) continue;
      final source = switch Files.readText(entry.filePath) {
        case Ok(text): text;
        case Err(error): throw 'Failed to read local part "${entry.filePath}": $error';
      };
      for (cid in candidateIds) {
        if (registry.has(cid, "1.0.0")) continue;
        final descriptor = switch PurePartComponent.describe(cid, source, "1.0.0") {
          case Ok(desc): desc;
          case Err(error): throw 'Failed to describe local part "${entry.filePath}": $error';
        };
        if (registry.register(descriptor) is Err(error)) {
          throw 'Failed to register local part "${entry.filePath}": $error';
        }
      }
    }
  }

  static function registerScopedAssemblies(registry:ComponentRegistry, directory:String,
      excludeAssemblyPath:Null<String>):Int {
    final found:Array<{relStem:String, filePath:String}> = [];
    collectFilesWithSuffix(directory, "", ".assembly.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.relStem, b.relStem));
    final excludedCanonical = canonicalOrRaw(excludeAssemblyPath);
    final dirPath = Path.of(directory);
    final folderName = dirPath.name();
    final parentName = dirPath.parent()?.name() ?? "";

    final candidates:Array<{ids:Array<String>, text:String}> = [];
    for (entry in found) {
      if (excludedCanonical != null && canonicalOrRaw(entry.filePath) == excludedCanonical) continue;
      final stem = Path.of(entry.filePath).name().removeSuffix(".assembly.hxon");
      final ids = assemblyCandidateIds(entry.relStem, folderName, parentName, stem);
      var needsAny = false;
      for (cid in ids) {
        if (!registry.has(cid, "1.0.0")) {
          needsAny = true;
          break;
        }
      }
      if (!needsAny) continue;
      final text = switch Files.readText(entry.filePath) {
        case Ok(content): content;
        case Err(error): throw 'Failed to read sub-assembly "${entry.filePath}": $error';
      };
      candidates.push({ids: ids, text: text});
    }

    var registeredCount = 0;
    var progress = true;
    var pass = 0;
    while (progress && pass < MAX_SUBASSEMBLY_DEPTH) {
      progress = false;
      pass++;
      for (item in candidates) {
        for (cid in item.ids) {
          if (registry.has(cid, "1.0.0")) continue;
          if (ComponentAssembly.asDescriptor(cid, "1.0.0", item.text, registry) is Ok(desc)) {
            if (registry.register(desc) is Ok(_)) {
              registeredCount++;
              progress = true;
            }
          }
        }
      }
    }
    return registeredCount;
  }

  static function partCandidateIds(relStem:String, folderName:String, parentName:String,
      stem:String):Array<String> {
    final ids:Array<String> = [relStem];
    if (folderName != "" && stem != "") {
      final projectScoped = 'project.$folderName.$stem';
      if (!ids.contains(projectScoped)) ids.push(projectScoped);
      if (parentName != "") {
        final parentScoped = '$parentName.$folderName.$stem';
        if (!ids.contains(parentScoped)) ids.push(parentScoped);
      }
    }
    return ids;
  }

  static function assemblyCandidateIds(relStem:String, folderName:String, parentName:String,
      stem:String):Array<String> {
    final ids = partCandidateIds(relStem, folderName, parentName, stem);
    if (parentName != "" && folderName != "" && stem == folderName) {
      final machineId = '$parentName.$folderName';
      if (!ids.contains(machineId)) ids.push(machineId);
    }
    return ids;
  }

  static function extractUseComponentIds(source:String):Array<String> {
    final ids:Array<String> = [];
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(_): return ids;
    };
    if (doc.roots.length != 1 || doc.roots[0].kind != "assembly") return ids;
    for (child in doc.roots[0].children) {
      if (child.kind != "use") continue;
      final comp = switch child.field("component")?.expression {
        case Text(s): s;
        default: null;
      };
      if (comp != null && comp.trim() != "" && !ids.contains(comp.trim())) {
        ids.push(comp.trim());
      }
    }
    return ids;
  }

  static function canonicalOrRaw(filePath:Null<String>):Null<String> {
    if (filePath == null || filePath.trim() == "") return null;
    return switch Files.canonical(filePath) {
      case Ok(p): p.toString();
      case Err(_): filePath;
    };
  }

  static function collectFilesWithSuffix(dirPath:String, relativeDir:String, suffix:String,
      out:Array<{relStem:String, filePath:String}>):Void {
    final entries = switch Files.list(dirPath) {
      case Ok(list): list;
      case Err(_): return;
    };
    entries.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    for (entry in entries) {
      if (entry.name.startsWith(".")) continue;
      final fullPath = Path.of(dirPath).join(entry.name).toString();
      final relPath = relativeDir == "" ? entry.name : (relativeDir + "/" + entry.name);
      if (entry.kind == EntryKind.Directory) {
        if (entry.name == "build" || entry.name == "vendor") continue;
        collectFilesWithSuffix(fullPath, relPath, suffix, out);
      } else if (entry.kind == EntryKind.File && entry.name.endsWith(suffix)) {
        out.push({relStem: relPath.removeSuffix(suffix), filePath: fullPath});
      }
    }
  }

  static function bomUnit(unit:String):String {
    return switch unit.trim().toLowerCase() {
      case "m", "meter", "metre", "meters", "metres": "m";
      case "m2", "sqm": "m2";
      case "kg": "kg";
      case "l", "liter", "litre": "l";
      case "piece", "ea", "kit", "set", "pair", "box", "pack", "spool", "roll", "sheet", "jug", "pail", "cyl",
        "cylinder", "tube", "bottle", "bag", "":
        "piece";
      case other: throw 'Unsupported ADR-006 BOM unit "$other"';
    };
  }
}
