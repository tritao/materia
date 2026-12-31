package materia.project.authoring;

import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.component.PartFormatProvider;
import std.collections.ReadonlyArray;
import std.document.Document;
import std.fs.EntryKind;
import std.fs.Files;
import std.fs.Path;

/**
 * Pure-data project-tree discovery for fixed-grammar `.part.hxon` and `.assembly.hxon` blueprints.
 *
 * Shared by editor sessions (`app`), BOM export (`machinekit`), and CLI tools so dotted project
 * aliases, nested sub-assemblies, and cross-project sibling `use` resolution follow one contract.
 */
class ComponentProjectDiscovery {
  public static inline final MAX_SUBASSEMBLY_DEPTH = 16;

  static final BLUEPRINT_CHILDREN:ReadonlyArray<String> = [
    "use",
    "param",
    "variant",
    "component",
    "mate",
    "couple",
    "connection",
    "bomItem",
    "port",
    "pattern"
  ];
  static final BLUEPRINT_MARKERS:ReadonlyArray<String> = [
    "use",
    "variant",
    "couple",
    "connection",
    "bomItem",
    "port",
    "pattern"
  ];
  static final LEGACY_BLOCKS:ReadonlyArray<String> = [
    "recipe",
    "linkedPart",
    "linkedAssembly",
    "linearPattern",
    "circularPattern",
    "placement",
    "fixedMate",
    "faceMate",
    "coaxialMate",
    "prismaticJoint",
    "revoluteJoint",
    "group",
    "occurrence",
    "joint",
    "coupling",
    "state"
  ];

  /** True when `source` is a fixed-grammar `.assembly.hxon` blueprint document (not a legacy recipe/structural file). */
  public static function isBlueprintAssembly(source:String):Bool {
    return switch Document.parse(source) {
      case Ok(doc): isBlueprintAssemblyDocument(doc);
      case Err(_): false;
    };
  }

  /** Document-level variant of `isBlueprintAssembly` for callers that already parsed the HXON tree. */
  public static function isBlueprintAssemblyDocument(doc:Document):Bool {
    if (doc.roots.length != 1) return false;
    final root = doc.roots[0];
    if (root.kind != "assembly") return false;
    if (root.field("version") != null || root.field("contract") != null) return false;
    var hasMarker = false;
    for (child in root.children) {
      if (LEGACY_BLOCKS.contains(child.kind)) return false;
      if (!BLUEPRINT_CHILDREN.contains(child.kind)) return false;
      if (BLUEPRINT_MARKERS.contains(child.kind)) {
        hasMarker = true;
      } else if (child.kind == "component") {
        // Structural assemblies also use `component` blocks, but never with an `of` alias field.
        if (child.field("of") == null) return false;
        hasMarker = true;
      }
    }
    return hasMarker;
  }

  /**
   * Build a scoped `ComponentRegistry` populated with explicit `descriptors`, `.part.hxon` and
   * `.assembly.hxon` files beneath `partsDirectory`, and any inline `partSources` (`id => source`).
   */
  public static function createRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
      ?partSources:Map<String, String>, ?idPrefix:String,
      ?partFormat:PartFormatProvider):Result<ComponentRegistry, String> {
    final scoped = ComponentRegistry(partFormat);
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
        final described = try scoped.describePart(id, text);
        _ = try scoped.register(described);
      }
    }
    return Ok(scoped);
  }

  /**
   * Recursively discover all `.part.hxon` files (and sibling `.assembly.hxon` sub-assemblies)
   * beneath `partsDirectory` and register them into `registry`. Returns sorted registered IDs.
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
      final descriptor = try registry.describePart(entry.id, text, sourcePath: entry.filePath);
      _ = try registry.register(descriptor);
      registered.push(entry.id);
    }
    final subAssemblies = try registerProjectAssemblies(registry, partsDirectory, idPrefix);
    for (subId in subAssemblies) registered.push(subId);
    return Ok(registered);
  }

  /**
   * Recursively discover all fixed-grammar `.assembly.hxon` files beneath `assembliesDirectory`,
   * wrap each via `ComponentAssembly.asDescriptor`, and register them into `registry`.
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
      if (!isBlueprintAssembly(text)) continue;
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
   * Discover and register all local `.part.hxon` files and `.assembly.hxon` sub-assemblies beneath
   * `directory` under their relative slash path (`parts/<stem>`) and dotted project aliases
   * (`project.<folder>.<stem>`, `<parent>.<folder>.<stem>`, and `<parent>.<folder>` for root
   * `<folder>.assembly.hxon`). Skips `excludeAssemblyPath` when given.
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
   * Discover and register a complete project context for `rootDir`:
   * 1. Local `.part.hxon` files beneath `rootDir`.
   * 2. Transitive sibling projects under `Path.of(rootDir).parent()` referenced by `use`
   *    declarations in `assemblySource` or any local `.assembly.hxon` sub-assembly.
   * 3. Local `.assembly.hxon` sub-assemblies beneath `rootDir` (excluding `excludeAssemblyPath`),
   *    resolved in a fixpoint pass once both local parts and referenced siblings are registered.
   */
  public static function registerProjectContext(registry:ComponentRegistry, rootDir:String,
      ?assemblySource:String, ?excludeAssemblyPath:String, version:String = "1.0.0"):Result<Array<String>, String> {
    final registered:Array<String> = [];
    final partIds = try registerScopedParts(registry, rootDir, version);
    for (id in partIds) registered.push(id);

    final localAssemblies = try loadScopedAssemblyCandidates(registry, rootDir, excludeAssemblyPath, version);
    final siblingSeeds:Array<String> = [];
    if (assemblySource != null && assemblySource.trim() != "") siblingSeeds.push(assemblySource);
    for (item in localAssemblies) siblingSeeds.push(item.text);

    if (siblingSeeds.length > 0) {
      final siblingIds = try registerReferencedSiblingsForSources(registry, rootDir, siblingSeeds, version);
      for (id in siblingIds) registered.push(id);
    }

    final asmIds = try registerLoadedAssemblyCandidates(registry, localAssemblies, version);
    for (id in asmIds) registered.push(id);
    return Ok(registered);
  }

  /**
   * Inspect `use` declarations in `assemblySource` and auto-register any unresolved sibling
   * projects under `Path.of(rootDir).parent()` whose IDs match `<parent>.<sibling>` or
   * `<parent>.<sibling>.<item>` (for example `machines.robot-arm` from `../robot-arm/`).
   */
  public static function registerReferencedSiblings(registry:ComponentRegistry, rootDir:String,
      assemblySource:String, version:String = "1.0.0"):Result<Array<String>, String> {
    return registerReferencedSiblingsForSources(registry, rootDir, [assemblySource], version);
  }

  static function registerReferencedSiblingsForSources(registry:ComponentRegistry, rootDir:String,
      seedSources:Array<String>, version:String):Result<Array<String>, String> {
    final rootPath = Path.of(rootDir);
    final ownFolder = rootPath.name();
    final parentPath = rootPath.parent();
    if (parentPath == null) return Ok([]);
    final parentName = parentPath.name();
    if (parentName == "") return Ok([]);

    final prefix = parentName + ".";
    final visited = Map<String, Bool>();
    if (ownFolder != "") visited.set(ownFolder, true);

    final siblingDirs:Array<String> = [];
    final pendingSources:Array<String> = seedSources.copy();
    final maxSiblings = MAX_SUBASSEMBLY_DEPTH;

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
              case Ok(text) if (isBlueprintAssembly(text)):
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

  /** Directories of any existing cross-project sibling folders referenced by `use` declarations. */
  public static function referencedSiblingDirs(rootDir:String, assemblySource:String):Array<String> {
    final rootPath = Path.of(rootDir);
    final ownFolder = rootPath.name();
    final parentPath = rootPath.parent();
    if (parentPath == null) return [];
    final parentName = parentPath.name();
    if (parentName == "") return [];
    final prefix = parentName + ".";
    final visited = Map<String, Bool>();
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
        final descriptor = try registry.describePart(cid, text, version, entry.filePath);
        _ = try registry.register(descriptor);
        registered.push(cid);
      }
    }
    return Ok(registered);
  }

  static function registerScopedAssemblies(registry:ComponentRegistry, directory:String,
      excludeAssemblyPath:Null<String>, version:String):Result<Array<String>, String> {
    final candidates = try loadScopedAssemblyCandidates(registry, directory, excludeAssemblyPath, version);
    return registerLoadedAssemblyCandidates(registry, candidates, version);
  }

  static function loadScopedAssemblyCandidates(registry:ComponentRegistry, directory:String,
      excludeAssemblyPath:Null<String>, version:String):Result<Array<{
        ids:Array<String>,
        text:String
      }>, String> {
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
      if (!isBlueprintAssembly(text)) continue;
      candidates.push({ids: ids, text: text});
    }
    return Ok(candidates);
  }

  static function registerLoadedAssemblyCandidates(registry:ComponentRegistry,
      candidates:Array<{ids:Array<String>, text:String}>, version:String):Result<Array<String>, String> {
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
