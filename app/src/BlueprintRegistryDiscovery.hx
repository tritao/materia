package app;

import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.parametric.PartComponent;
import componentkit.ComponentDescriptor;
import componentkit.ComponentRegistry;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import std.fs.EntryKind;
import std.fs.Files;
import std.fs.Path;

/**
 * Registry discovery and `.part.hxon` / `.assembly.hxon` scanning for ADR-006 blueprint projects.
 *
 * Keeps filesystem scanning, dotted-alias candidate generation, and cross-machine sibling
 * `use`-declaration discovery out of `BlueprintAssemblySession`.
 */
class BlueprintRegistryDiscovery {
  public static inline final MAX_SUBASSEMBLY_DEPTH = 16;

  /** Register all built-in mechanical (`MachineKitBlueprints`), ADR-006 AEC (`AecComponentRegistry`), and cabinetry (`KitchenCabinetBlueprint`) descriptors. */
  public static function registerBuiltinBlueprints(registry:ComponentRegistry):Result<Array<String>, String> {
    _ = try MachineKitBlueprints.registerAll(registry);
    for (descriptor in AecComponentRegistry.descriptors()) {
      if (!registry.has(descriptor.id, descriptor.version)) {
        _ = try registry.register(descriptor);
      }
    }
    final cabinet = KitchenCabinetBlueprint.descriptor();
    if (!registry.has(cabinet.id, cabinet.version)) {
      _ = try registry.register(cabinet);
    }
    return Ok([for (descriptor in registry.list()) descriptor.id]);
  }

  /**
   * Build a scoped `ComponentRegistry` populated with explicit `descriptors`, all `.part.hxon`
   * files discovered beneath `partsDirectory`, and any inline `partSources` (`id => source`).
   */
  public static function createRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
      ?partSources:Map<String, String>, ?idPrefix:String):Result<ComponentRegistry, String> {
    final scoped = new ComponentRegistry();
    if (descriptors != null) {
      for (descriptor in descriptors) {
        _ = try scoped.register(descriptor);
      }
    }
    if (partsDirectory != null && partsDirectory.trim() != "") {
      _ = try registerProjectParts(scoped, partsDirectory, idPrefix);
    }
    if (partSources != null) {
      final keys = [for (k in partSources.keys()) k];
      keys.sort((a, b) -> std.Comparison.compare(a, b));
      for (id in keys) {
        final text = partSources.get(id);
        if (text == null) continue;
        final described = try PartComponent.describe(id, text);
        _ = try scoped.register(described);
      }
    }
    return Ok(scoped);
  }

  /**
   * Recursively discover all `.part.hxon` files (and sibling ADR-006 `.assembly.hxon` sub-assemblies)
   * beneath `partsDirectory`, describe each via `PartComponent.describe` / `ComponentAssembly.asDescriptor`,
   * and register them into `registry`. Returns sorted registered IDs.
   */
  public static function registerProjectParts(registry:ComponentRegistry, partsDirectory:String,
      ?idPrefix:String):Result<Array<String>, String> {
    final found:Array<{id:String, filePath:String}> = [];
    final prefix = (idPrefix != null && idPrefix.trim() != "") ? trimSlashes(idPrefix.trim()) : "";
    _ = try collectFilesWithSuffix(partsDirectory, "", prefix, ".part.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final registered:Array<String> = [];
    for (entry in found) {
      final text = switch Files.readText(entry.filePath) {
        case Ok(content): content;
        case Err(error): return Err('Could not read part "${entry.filePath}": ${error.describe()}');
      };
      final descriptor = try PartComponent.describe(entry.id, text);
      _ = try registry.register(descriptor);
      registered.push(entry.id);
    }
    final subAssemblies = try registerProjectAssemblies(registry, partsDirectory, idPrefix);
    for (subId in subAssemblies) registered.push(subId);
    return Ok(registered);
  }

  /**
   * Recursively discover all ADR-006 `.assembly.hxon` files beneath `assembliesDirectory`, wrap each
   * via `ComponentAssembly.asDescriptor`, and register them into `registry` (skipping legacy non-ADR-006
   * assemblies and any already-registered component IDs). Returns sorted registered IDs.
   */
  public static function registerProjectAssemblies(registry:ComponentRegistry, assembliesDirectory:String,
      ?idPrefix:String, version:String = "1.0.0"):Result<Array<String>, String> {
    final found:Array<{id:String, filePath:String}> = [];
    final prefix = (idPrefix != null && idPrefix.trim() != "") ? trimSlashes(idPrefix.trim()) : "";
    _ = try collectFilesWithSuffix(assembliesDirectory, "", prefix, ".assembly.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final registered:Array<String> = [];
    for (entry in found) {
      if (registry.has(entry.id, version)) continue;
      final text = switch Files.readText(entry.filePath) {
        case Ok(content): content;
        case Err(error): return Err('Could not read assembly "${entry.filePath}": ${error.describe()}');
      };
      if (!BlueprintAssemblySession.isBlueprintAssembly(text)) continue;
      final descriptor = switch ComponentAssembly.asDescriptor(entry.id, version, text, registry) {
        case Ok(desc): desc;
        case Err(_): continue;
      };
      _ = try registry.register(descriptor);
      registered.push(entry.id);
    }
    return Ok(registered);
  }

  /**
   * Discover and register all local `.part.hxon` files and ADR-006 `.assembly.hxon` sub-assemblies
   * beneath `directory`, registering each under its relative slash path (`parts/<stem>`) as well as
   * its project-scoped dotted aliases (`project.<folder>.<stem>`, `<parent>.<folder>.<stem>`, and
   * `<parent>.<folder>` for a root `<folder>.assembly.hxon`). Skips `excludeAssemblyPath` when given.
   */
  public static function registerProjectTree(registry:ComponentRegistry, directory:String,
      ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String> {
    final registered:Array<String> = [];
    final partIds = try registerScopedParts(registry, directory, version);
    for (id in partIds) registered.push(id);
    final asmIds = try registerScopedAssemblies(registry, directory, excludeAssemblyPath, version);
    for (id in asmIds) registered.push(id);
    return Ok(registered);
  }

  /**
   * Inspect `use` declarations in `assemblySource` and auto-register any unresolved sibling
   * cross-machine projects under `Path.of(rootDir).parent()` whose IDs match `<parent>.<sibling>`
   * or `<parent>.<sibling>.<item>` (for example `machines.robot-arm` from `../robot-arm/`).
   */
  public static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String, version:String = "1.0.0"):Result<Array<String>, String> {
    final rootPath = Path.of(rootDir);
    final ownFolder = rootPath.name();
    final parentPath = rootPath.parent();
    if (parentPath == null) return Ok([]);
    final parentName = parentPath.name();
    if (parentName == "") return Ok([]);

    final prefix = parentName + ".";
    final visited = new Map<String, Bool>();
    if (ownFolder != "") visited.set(ownFolder, true);

    final siblingDirs:Array<String> = [];
    final pendingSources:Array<String> = [assemblySource];
    final maxSiblings = 16;

    while (pendingSources.length > 0 && siblingDirs.length < maxSiblings) {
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
        final foundAsms:Array<{id:String, filePath:String}> = [];
        if (collectFilesWithSuffix(siblingDir, "", "", ".assembly.hxon", foundAsms) is Ok(_)) {
          for (entry in foundAsms) {
            switch Files.readText(entry.filePath) {
              case Ok(text) if (BlueprintAssemblySession.isBlueprintAssembly(text)):
                pendingSources.push(text);
              default:
            }
          }
        }
      }
    }

    if (siblingDirs.length == 0) return Ok([]);
    final registered:Array<String> = [];
    for (dir in siblingDirs) {
      final partIds = try registerScopedParts(registry, dir, version);
      for (id in partIds) registered.push(id);
    }
    var progress = true;
    var pass = 0;
    while (progress && pass < MAX_SUBASSEMBLY_DEPTH) {
      progress = false;
      pass++;
      for (dir in siblingDirs) {
        final asmIds = try registerScopedAssemblies(registry, dir, null, version);
        if (asmIds.length > 0) {
          progress = true;
          for (id in asmIds) registered.push(id);
        }
      }
    }
    return Ok(registered);
  }

  /** Directories of any existing cross-machine sibling projects referenced by `use` declarations. */
  public static function referencedSiblingDirs(rootDir:String, assemblySource:String):Array<String> {
    final rootPath = Path.of(rootDir);
    final ownFolder = rootPath.name();
    final parentPath = rootPath.parent();
    if (parentPath == null) return [];
    final parentName = parentPath.name();
    if (parentName == "") return [];
    final prefix = parentName + ".";
    final visited = new Map<String, Bool>();
    if (ownFolder != "") visited.set(ownFolder, true);
    final dirs:Array<String> = [];
    for (compId in extractUseComponentIds(assemblySource)) {
      if (!compId.startsWith(prefix)) continue;
      final rest = compId.removePrefix(prefix);
      final siblingName = rest.splitOnce(".")?.before ?? rest;
      if (siblingName == "" || visited.exists(siblingName)) continue;
      visited.set(siblingName, true);
      final siblingDir = parentPath.join(siblingName).toString();
      final isDir = switch Files.metadata(siblingDir) {
        case Ok(meta): meta.isDirectory();
        case Err(_): false;
      };
      if (isDir) dirs.push(siblingDir);
    }
    return dirs;
  }

  static function registerScopedParts(registry:ComponentRegistry, directory:String,
      version:String):Result<Array<String>, String> {
    final found:Array<{id:String, filePath:String}> = [];
    _ = try collectFilesWithSuffix(directory, "", "", ".part.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final dirPath = Path.of(directory);
    final folderName = dirPath.name();
    final parentName = dirPath.parent()?.name() ?? "";
    final registered:Array<String> = [];
    for (entry in found) {
      final fileName = Path.of(entry.filePath).name();
      final stem = fileName.removeSuffix(".part.hxon");
      final candidateIds = partCandidateIds(entry.id, folderName, parentName, stem);
      var needsAny = false;
      for (cid in candidateIds) {
        if (!registry.has(cid, version)) {
          needsAny = true;
          break;
        }
      }
      if (!needsAny) continue;
      final text = switch Files.readText(entry.filePath) {
        case Ok(content): content;
        case Err(error): return Err('Could not read part "${entry.filePath}": ${error.describe()}');
      };
      for (cid in candidateIds) {
        if (registry.has(cid, version)) continue;
        final descriptor = try PartComponent.describe(cid, text, version);
        _ = try registry.register(descriptor);
        registered.push(cid);
      }
    }
    return Ok(registered);
  }

  static function registerScopedAssemblies(registry:ComponentRegistry, directory:String,
      excludeAssemblyPath:Null<String>, version:String):Result<Array<String>, String> {
    final found:Array<{id:String, filePath:String}> = [];
    _ = try collectFilesWithSuffix(directory, "", "", ".assembly.hxon", found);
    found.sort((a, b) -> std.Comparison.compare(a.id, b.id));
    final excludedCanonical = canonicalOrRaw(excludeAssemblyPath);
    final dirPath = Path.of(directory);
    final folderName = dirPath.name();
    final parentName = dirPath.parent()?.name() ?? "";

    final candidates:Array<{ids:Array<String>, text:String}> = [];
    for (entry in found) {
      if (excludedCanonical != null && canonicalOrRaw(entry.filePath) == excludedCanonical) continue;
      final fileName = Path.of(entry.filePath).name();
      final stem = fileName.removeSuffix(".assembly.hxon");
      final ids = assemblyCandidateIds(entry.id, folderName, parentName, stem);
      var needsAny = false;
      for (cid in ids) {
        if (!registry.has(cid, version)) {
          needsAny = true;
          break;
        }
      }
      if (!needsAny) continue;
      final text = switch Files.readText(entry.filePath) {
        case Ok(content): content;
        case Err(error): return Err('Could not read assembly "${entry.filePath}": ${error.describe()}');
      };
      if (!BlueprintAssemblySession.isBlueprintAssembly(text)) continue;
      candidates.push({ids: ids, text: text});
    }

    final registered:Array<String> = [];
    var progress = true;
    var pass = 0;
    while (progress && pass < MAX_SUBASSEMBLY_DEPTH) {
      progress = false;
      pass++;
      for (item in candidates) {
        for (cid in item.ids) {
          if (registry.has(cid, version)) continue;
          if (ComponentAssembly.asDescriptor(cid, version, item.text, registry) is Ok(desc)) {
            _ = try registry.register(desc);
            registered.push(cid);
            progress = true;
          }
        }
      }
    }
    return Ok(registered);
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
    final doc = switch std.document.Document.parse(source) {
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

  static function collectFilesWithSuffix(dirPath:String, relativeDir:String, idPrefix:String, suffix:String,
      out:Array<{id:String, filePath:String}>):Result<Void, String> {
    final entries = switch Files.list(dirPath) {
      case Ok(list): list;
      case Err(error): return Err('Could not list "$dirPath": ${error.describe()}');
    };
    entries.sort((a, b) -> std.Comparison.compare(a.name, b.name));
    for (entry in entries) {
      if (entry.name.startsWith(".")) continue;
      final fullPath = Path.of(dirPath).join(entry.name).toString();
      final relPath = relativeDir == "" ? entry.name : (relativeDir + "/" + entry.name);
      if (entry.kind == EntryKind.Directory) {
        if (entry.name == "build" || entry.name == "vendor") continue;
        _ = try collectFilesWithSuffix(fullPath, relPath, idPrefix, suffix, out);
      } else if (entry.kind == EntryKind.File && entry.name.endsWith(suffix)) {
        final stem = relPath.removeSuffix(suffix);
        final id = idPrefix == "" ? stem : (idPrefix + "/" + stem);
        out.push({id: id, filePath: fullPath});
      }
    }
    return Ok();
  }

  static function trimSlashes(text:String):String {
    var start = text.startIndex();
    var end = text.endIndex();
    while (start.isBefore(end) && text.codePointAt(start) == "/".code) start = text.indexAfter(start);
    while (start.isBefore(end)) {
      final before = text.indexBefore(end);
      if (text.codePointAt(before) != "/".code) break;
      end = before;
    }
    return text.slice(start, end);
  }
}
