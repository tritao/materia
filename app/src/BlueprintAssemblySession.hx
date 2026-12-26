package app;

import app.BlueprintQuantityInput.DisplayUnitSystem;
import archkit.AecComponentRegistry;
import cabinetrykit.KitchenCabinetBlueprint;
import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.PartComponent;
import componentkit.Blueprint.BlueprintPose;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import haxeon.ui.editing.EditHistory;
import haxeon.ui.editing.EditHistory.EditOperation;
import machinekit.assembly.BlueprintIntegrityBridge;
import machinekit.assembly.BlueprintIntegrityBridge.BlueprintIntegrityOptions;
import machinekit.assembly.BlueprintIntegrityBridge.BlueprintIntegrityReport;
import machinekit.blueprints.MachineKitBlueprints;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyMate;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import projectkit.authoring.ComponentLockfile;
import projectkit.authoring.ComponentLockfile.LockDriftKind;
import projectkit.authoring.ComponentLockfile.LockTransition;
import projectkit.authoring.ComponentLockfile.LockVerification;
import std.Observable;
import std.expression.Value;
import std.fs.EntryKind;
import std.fs.Files;
import std.fs.Path;

typedef LockfileVerification = LockVerification;

/** Live inspector descriptor for one kinematic mate (`prismatic`, `revolute`, or `continuous`). */
typedef KinematicJointState = {
  final key:String;
  final id:Null<String>;
  final label:String;
  final kind:String;
  final axis:String;
  final from:String;
  final to:String;
  final unit:String;
  final min:Null<Float>;
  final max:Null<Float>;
  final sliderMin:Float;
  final sliderMax:Float;
  final home:Float;
  final value:Float;
  final previewValue:Float;
  final isPreviewDirty:Bool;
}

private typedef CompiledRevision = {
  final assembly:EvaluatedAssembly;
  final compiled:Map<String, CompiledBlueprint>;
}

private typedef SessionSnapshot = {
  final source:String;
  final lockfileSource:Null<String>;
  final previousLockfileSource:Null<String>;
}

/**
 * Live editor session controller for fixed-grammar ADR-006 `.assembly.hxon` documents.
 *
 * Maintains source-snapshot undo/redo history, a scoped `ComponentRegistry` (with `.part.hxon`
 * auto-discovery via `PartComponent.describe`), the current `EvaluatedAssembly`, and compiled
 * CadKit `CompiledBlueprint` solids with resolved 3D `ResolvedPort` frames. Every edit validates
 * and compiles its candidate before swapping state and atomically disposing the previous OCCT
 * handles, leaving accepted state, geometry, and redo history untouched on rejection.
 */
class BlueprintAssemblySession implements Observable implements std.Disposable {
  static inline final MAX_SUBASSEMBLY_DEPTH = 16;
  static final BLUEPRINT_CHILDREN = [
    "use",
    "param",
    "variant",
    "component",
    "mate",
    "connection",
    "bomItem",
    "port"
  ];
  static final BLUEPRINT_MARKERS = ["use", "variant", "connection", "bomItem", "port"];
  static final LEGACY_BLOCKS = [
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

  public private(set) var source:String = "";
  public private(set) var path:Null<String>;
  public private(set) var lockfilePath:Null<String> = null;
  public private(set) var lockfileSource:Null<String> = null;
  public private(set) var lockfileError:Null<String> = null;
  public private(set) var assembly:Null<EvaluatedAssembly>;
  public private(set) var registry:ComponentRegistry;
  public private(set) var revision:Int = 0;
  public private(set) var integrityRevision:Int = 0;
  public private(set) var jointPreviewRevision:Int = 0;
  public private(set) var parameterErrorRevision:Int = 0;
  public private(set) var displayUnitSystem:DisplayUnitSystem = Metric;
  public private(set) var snapFromPort:Null<String> = null;
  public private(set) var snapToPort:Null<String> = null;
  public private(set) var lastError:Null<String>;
  public private(set) var closed:Bool = false;

  /** Optional listener invoked after every accepted state mutation (edit, undo, redo, retry). */
  @:unobservable public var onChanged:Null<Void->Void> = null;

  @:unobservable var assetResolver:Null<String->Result<String, String>>;
  @:unobservable var authoredAssembly:Null<EvaluatedAssembly> = null;
  @:unobservable var jointOverrides:Map<String, Float> = new Map();
  @:unobservable var parameterErrors:Map<String, String> = new Map();
  @:unobservable var compiledById:Map<String, CompiledBlueprint> = new Map();
  @:unobservable var history:EditHistory;
  @:unobservable var savedSource:Null<String>;
  @:unobservable var savedLockfileSource:Null<String> = null;
  @:unobservable var previousLockfileSource:Null<String> = null;
  @:unobservable var cachedLockVerification:Null<LockVerification> = null;
  @:unobservable var integrityState:Null<{revision:Int, report:BlueprintIntegrityReport}> = null;

  public var canUndo:Bool {
    get {
      _ = revision;
      return history.canUndo;
    }
  }

  public var canRedo:Bool {
    get {
      _ = revision;
      return history.canRedo;
    }
  }

  public var undoCount:Int {
    get {
      _ = revision;
      return history.undoCount;
    }
  }

  public var redoCount:Int {
    get {
      _ = revision;
      return history.redoCount;
    }
  }

  public var isLockfileDirty:Bool {
    get {
      _ = revision;
      return assembly != null && lockfileSource != savedLockfileSource;
    }
  }

  public var isDirty:Bool {
    get {
      _ = revision;
      return assembly != null && ((savedSource != null && source != savedSource) || isLockfileDirty);
    }
  }

  public function new(?registry:ComponentRegistry, ?assetResolver:String->Result<String, String>,
      ?history:EditHistory) {
    this.registry = registry == null ? new ComponentRegistry() : registry.fork();
    this.assetResolver = assetResolver;
    this.history = history ?? new EditHistory();
  }

  /**
   * Detect whether `source` is an ADR-006 fixed-grammar `.assembly.hxon` document: a single root
   * `assembly` block whose children use ADR-006 fixed-grammar kinds (`use`, `variant`, `component`,
   * `connection`, `bomItem`, `port`) and NO legacy recipe/structural blocks (`recipe`, `linkedPart`,
   * `linkedAssembly`, `group`, `occurrence`, `joint`, etc.) or legacy `version`/`contract` headers.
   */
  public static function isBlueprintAssembly(source:String):Bool {
    return switch std.document.Document.parse(source) {
      case Ok(doc): isBlueprintAssemblyDocument(doc);
      case Err(_): false;
    };
  }

  /** Document-level variant of `isBlueprintAssembly` for callers that have already parsed the HXON tree. */
  public static function isBlueprintAssemblyDocument(doc:std.document.Document):Bool {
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
        // Structural assemblies also use `component` blocks, but never with an ADR-006 `of` alias field.
        if (child.field("of") == null) return false;
        hasMarker = true;
      }
    }
    return hasMarker;
  }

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

  /** Default host context values for inserting a blueprint that declares required host inputs (e.g. `wallDepth`). */
  public static function defaultHostInputs(descriptor:ComponentDescriptor):Null<Map<String, Value>> {
    var host:Null<Map<String, Value>> = null;
    for (spec in descriptor.hostInputs) {
      if (!spec.required) continue;
      final value:Null<Value> = switch spec.name {
        case "wallDepth": Value.Number(200.0, "length");
        default: spec.type.startsWith("quantity:")
          ? Value.Number(200.0, spec.type.removePrefix("quantity:")) : null;
      };
      if (value != null) {
        if (host == null) host = new Map();
        host.set(spec.name, value);
      }
    }
    return host;
  }

  /** All component descriptors currently registered in this session's scoped `ComponentRegistry`. */
  public function availableComponents():Array<ComponentDescriptor> {
    _ = revision;
    return registry.list();
  }

  /**
   * Build a fresh scoped `ComponentRegistry` combining explicit host/built-in descriptors with
   * auto-discovered `.part.hxon` files (on disk and/or in-memory) via `PartComponent.describe`.
   */
  public static function discoverRegistry(?descriptors:Array<ComponentDescriptor>, ?partsDirectory:String,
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
      if (!isBlueprintAssembly(text)) continue;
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

  /** Open an ADR-006 `.assembly.hxon` source string against a scoped `ComponentRegistry`. */
  public function open(source:String, registry:ComponentRegistry,
      ?assetResolver:String->Result<String, String>):Result<EvaluatedAssembly, String> {
    final scoped = registry.fork();
    final resolver = assetResolver ?? this.assetResolver;
    final built = switch evaluateAndCompile(source, scoped, resolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final previous = compiledById;
    this.registry = scoped;
    this.assetResolver = resolver;
    this.source = source;
    this.path = null;
    this.lockfilePath = null;
    this.lockfileSource = null;
    this.lockfileError = null;
    this.savedSource = source;
    this.savedLockfileSource = null;
    this.previousLockfileSource = null;
    this.cachedLockVerification = null;
    this.integrityState = null;
    this.authoredAssembly = built.assembly;
    this.assembly = built.assembly;
    this.jointOverrides = new Map();
    this.parameterErrors = new Map();
    this.snapFromPort = null;
    this.snapToPort = null;
    this.compiledById = built.compiled;
    this.history.clear();
    this.lastError = null;
    this.closed = false;
    this.revision++;
    this.integrityRevision++;
    this.jointPreviewRevision++;
    this.parameterErrorRevision++;
    disposeMap(previous);
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Conventional sibling lockfile path (`materia.lock.hxon`) beside an assembly or project file. */
  public static function siblingLockfilePath(filePath:String):String {
    final parent = Path.of(filePath).parent();
    return parent == null ? "materia.lock.hxon" : parent.join("materia.lock.hxon").toString();
  }

  /** Associate an opened in-memory assembly with its path on disk without re-reading the assembly file. */
  public function attachPath(filePath:Null<String>, ?extraLockSearchPaths:Array<String>):Void {
    this.path = filePath;
    this.savedSource = source;
    if (filePath == null) {
      this.lockfilePath = null;
      this.savedLockfileSource = lockfileSource;
    } else {
      final candidates = [filePath];
      if (extraLockSearchPaths != null) {
        for (extra in extraLockSearchPaths) candidates.push(extra);
      }
      _ = detectSiblingLockfile(candidates);
    }
    this.revision++;
  }

  /**
   * Auto-detect a sibling `materia.lock.hxon` beside the assembly (or any fallback path such as
   * the enclosing `.project.hxon`). Attaches the lockfile cleanly when found, or records the default
   * target path so a subsequent `captureLockfile()` + `save()` persists beside the assembly.
   */
  public function detectSiblingLockfile(?searchPaths:Array<String>):Bool {
    final basePaths = searchPaths ?? (path == null ? [] : [path]);
    if (basePaths.length == 0) return false;
    final defaultTarget = siblingLockfilePath(basePaths[0]);
    for (candidateOwner in basePaths) {
      if (candidateOwner == null || candidateOwner.trim() == "") continue;
      final candidate = siblingLockfilePath(candidateOwner);
      if (Files.metadata(candidate).isOk()) {
        switch Files.readText(candidate) {
          case Ok(content):
            this.lockfilePath = candidate;
            this.lockfileSource = content;
            this.savedLockfileSource = content;
            this.previousLockfileSource = null;
            refreshLockfileCache();
            return true;
          case Err(error):
            this.lockfilePath = candidate;
            this.lockfileSource = null;
            this.savedLockfileSource = null;
            this.cachedLockVerification = null;
            this.lockfileError = 'Could not read "$candidate": ${error.describe()}';
            return false;
        }
      }
    }
    this.lockfilePath = defaultTarget;
    this.lockfileSource = null;
    this.savedLockfileSource = null;
    this.previousLockfileSource = null;
    this.cachedLockVerification = null;
    this.lockfileError = null;
    return false;
  }

  /** Attach (or clear when `lockSource == null`) an in-memory lockfile string for verification and transitions. */
  public function attachLockfile(lockSource:Null<String>, ?lockPath:String, markClean:Bool = true):Void {
    this.lockfileSource = lockSource;
    if (lockPath != null) this.lockfilePath = lockPath;
    if (markClean) this.savedLockfileSource = lockSource;
    this.previousLockfileSource = null;
    refreshLockfileCache();
    this.revision++;
    notifyChanged();
  }

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void {
    this.path = savedPath;
    this.savedSource = source;
    final lockContent = lockfileSource;
    if (lockContent != null && lockContent != savedLockfileSource) {
      final lockDest = lockfilePath ?? siblingLockfilePath(savedPath);
      switch Files.writeText(lockDest, lockContent) {
        case Ok(_):
          this.lockfilePath = lockDest;
          this.savedLockfileSource = lockContent;
          this.lastError = null;
        case Err(error):
          this.lastError = 'Could not save lockfile "$lockDest": ${error.describe()}';
      }
    } else {
      this.lastError = null;
    }
    this.revision++;
  }

  /** Open an ADR-006 `.assembly.hxon` file from disk against a scoped `ComponentRegistry`. */
  public function openFile(filePath:String, registry:ComponentRegistry,
      ?assetResolver:String->Result<String, String>):Result<EvaluatedAssembly, String> {
    final text = switch Files.readText(filePath) {
      case Ok(content): content;
      case Err(error):
        final reason = 'Could not read "$filePath": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    };
    final opened = try open(text, registry, assetResolver);
    this.path = filePath;
    this.savedSource = text;
    _ = detectSiblingLockfile([filePath]);
    this.revision++;
    return Ok(opened);
  }

  /** Write the current accepted assembly source snapshot (and any dirty lockfile) to disk. */
  public function save(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final destination = targetPath ?? path;
    if (destination == null || destination.trim() == "") return Err("No file path specified for save");
    switch Files.writeText(destination, source) {
      case Ok(_):
        this.path = destination;
        this.savedSource = source;
        final lockContent = lockfileSource;
        if (lockContent != null && lockContent != savedLockfileSource) {
          final lockDest = lockfilePath ?? siblingLockfilePath(destination);
          switch Files.writeText(lockDest, lockContent) {
            case Ok(_):
              this.lockfilePath = lockDest;
              this.savedLockfileSource = lockContent;
            case Err(error):
              final reason = 'Could not save lockfile "$lockDest": ${error.describe()}';
              lastError = reason;
              return Err(reason);
          }
        }
        this.lastError = null;
        this.revision++;
        return Ok(destination);
      case Err(error):
        final reason = 'Could not save "$destination": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    }
  }

  /** Explicitly save the current lockfile to `targetPath` (or the sibling `materia.lock.hxon`). */
  public function saveLockfile(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final content = lockfileSource;
    if (content == null) return Err("No lockfile captured to save");
    final fallbackPath:Null<String> = path == null ? null : siblingLockfilePath(path);
    final destination:Null<String> = targetPath ?? lockfilePath ?? fallbackPath;
    if (destination == null || destination.trim() == "") return Err("No lockfile path specified for save");
    switch Files.writeText(destination, content) {
      case Ok(_):
        this.lockfilePath = destination;
        this.savedLockfileSource = content;
        this.lastError = null;
        this.revision++;
        return Ok(destination);
      case Err(error):
        final reason = 'Could not save lockfile "$destination": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    }
  }

  /** Current evaluated ADR-006 assembly (including any live kinematic joint preview), or null when closed. */
  public function evaluated():Null<EvaluatedAssembly> {
    _ = revision;
    _ = jointPreviewRevision;
    return assembly;
  }

  /** Set the active display unit system (`Metric` or `Imperial`) for inspector formatting and bare-number input. */
  public function setDisplayUnitSystem(system:DisplayUnitSystem):Void {
    if (displayUnitSystem == system) return;
    displayUnitSystem = system;
    parameterErrorRevision++;
  }

  /** Toggle between `Metric` and `Imperial` display unit systems and return the newly active system. */
  public function toggleDisplayUnitSystem():DisplayUnitSystem {
    final next = BlueprintQuantityInput.toggle(displayUnitSystem);
    setDisplayUnitSystem(next);
    return next;
  }

  /** Inline validation error for `(targetId, paramName)`, or null if valid. */
  public function parameterError(targetId:String, paramName:String):Null<String> {
    _ = parameterErrorRevision;
    return parameterErrors.get(paramErrorKey(targetId, paramName));
  }

  /** Clear any stored inline validation error for `(targetId, paramName)`. */
  public function clearParameterError(targetId:String, paramName:String):Void {
    final key = paramErrorKey(targetId, paramName);
    if (!parameterErrors.exists(key)) return;
    parameterErrors.remove(key);
    parameterErrorRevision++;
  }

  /** Clear all inline parameter validation errors. */
  public function clearAllParameterErrors():Void {
    var hasAny = false;
    for (_ in parameterErrors.keys()) {
      hasAny = true;
      break;
    }
    if (!hasAny) return;
    parameterErrors = new Map();
    parameterErrorRevision++;
  }

  /**
   * Parse and apply a raw text parameter value (supporting physical units such as `"1.5in"`, `"0.6m"`,
   * `"0.5kW"`, `"0.5rad"`, or bare numbers in the active `displayUnitSystem`) as one undo step.
   * Rejects incompatible dimensions or out-of-range values with a clear inline error without corrupting state.
   */
  public function setParameterFromText(targetId:String, paramName:String, rawText:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final param = switch inspectParam(targetId, paramName) {
      case Ok(state): state;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    final parsed = switch BlueprintQuantityInput.parseParameterText(rawText, param, displayUnitSystem) {
      case Ok(val): val;
      case Err(reason):
        setParamError(targetId, paramName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch setInput(targetId, paramName, parsed) {
      case Ok(changed):
        clearParameterError(targetId, paramName);
        Ok(changed);
      case Err(reason):
        setParamError(targetId, paramName, reason);
        Err(reason);
    };
  }

  /** Parse and apply a raw text host input value (with physical unit conversion and validation) as one undo step. */
  public function setHostParameterFromText(occurrenceId:String, hostName:String,
      rawText:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final occ = occurrence(occurrenceId);
    if (occ == null) {
      final reason = 'Unknown component #$occurrenceId';
      lastError = reason;
      return Err(reason);
    }
    var hostType = "Any";
    for (spec in occ.descriptor.hostInputs) {
      if (spec.name == hostName) {
        hostType = spec.type;
        break;
      }
    }
    final currentVal = occ.resolvedHost.get(hostName);
    final parsed = switch BlueprintQuantityInput.parseTypedText(rawText, hostType, currentVal, displayUnitSystem) {
      case Ok(val): val;
      case Err(reason):
        setParamError(occurrenceId, "host:" + hostName, reason);
        lastError = reason;
        return Err(reason);
    };
    return switch setHostInput(occurrenceId, hostName, parsed) {
      case Ok(changed):
        clearParameterError(occurrenceId, "host:" + hostName);
        Ok(changed);
      case Err(reason):
        setParamError(occurrenceId, "host:" + hostName, reason);
        Err(reason);
    };
  }

  /** Insert any component kind (`HxonPart`, `PinnedAsset`, `Code`, `Assembly`) as one undo step. */
  public function insertComponent(componentId:String, label:String,
      ?options:InsertComponentOptions):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final inserted = switch ComponentAssembly.insertComponent(source, registry, componentId, label, options) {
      case Ok(result): result;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    _ = try commitCandidate(inserted.source);
    return Ok(inserted.id);
  }

  /** Add a `component` occurrence referencing an existing `use` alias as one undo step. */
  public function addComponent(id:String, alias:String, ?variantName:String, ?inputs:Map<String, Value>,
      ?label:String, x:Float = 0.0, y:Float = 0.0, z:Float = 0.0, yaw:Float = 0.0, pitch:Float = 0.0,
      roll:Float = 0.0, ?host:Map<String, Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.addComponent(source, id, alias, variantName, inputs, label, x, y, z,
      yaw, pitch, roll, host) {
        case Ok(next): next;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    return commitCandidate(candidate);
  }

  /** Remove component `#id` (and optionally its dangling mates/connections/ports/bomItems) as one undo step. */
  public function removeComponent(id:String, pruneReferences:Bool = true):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeComponent(source, id, pruneReferences) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Update an occurrence's pose (`x`, `y`, `z`, optional rotation) as one undo step. */
  public function setPose(occurrenceId:String, x:Float, y:Float, z:Float, ?yaw:Float, ?pitch:Float,
      ?roll:Float):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setPose(source, occurrenceId, x, y, z, yaw, pitch, roll) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Losslessly remove authored pose fields (`x`/`y`/`z`/`yaw`/`pitch`/`roll`) on `#occurrenceId` as one
   * undo step so the rigid port-to-port mate solver (`solveRigidMates`) owns its placement.
   */
  public function clearPose(occurrenceId:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.clearPose(source, occurrenceId) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Pin `#occurrenceId` at its current solved 3D `BlueprintPose` by writing explicit pose fields into
   * `.assembly.hxon` as one undo step.
   */
  public function pinPose(occurrenceId:String):Result<Bool, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final occ = current.occurrence(occurrenceId);
    if (occ == null) {
      final reason = 'Unknown component #$occurrenceId';
      lastError = reason;
      return Err(reason);
    }
    final euler = poseToEulerDeg(occ.pose);
    final hasRot = Math.abs(euler.yaw) > 1e-6 || Math.abs(euler.pitch) > 1e-6 || Math.abs(euler.roll) > 1e-6;
    return hasRot
      ? setPose(occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz, euler.yaw, euler.pitch, euler.roll)
      : setPose(occurrenceId, occ.pose.ox, occ.pose.oy, occ.pose.oz);
  }

  /**
   * Atomically add a `fixed` mate `fromInstance.fromPort -> toInstance.toPort` AND clear manual pose fields
   * on `#toInstance` (when `autoClearPose` is true and `#toInstance` is not otherwise constrained) as ONE
   * undo step, so `solveRigidMates` immediately snaps `#toInstance` flush onto `fromInstance.fromPort`.
   */
  public function snapMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      ?label:String, ?id:String, autoClearPose:Bool = true):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final snapped = switch ComponentAssembly.snapMate(source, fromInstance, fromPort, toInstance, toPort, label, id,
      autoClearPose) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(snapped.source);
    return Ok(snapped.id);
  }

  /** Whether occurrence `#occurrenceId` is currently auto-positioned by rigid/kinematic mates rather than pinned. */
  public function isAutoPosed(occurrenceId:String):Bool {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return false;
    final occ = current.occurrence(occurrenceId);
    if (occ == null || occ.hasExplicitPose) return false;
    for (mate in current.mates) {
      final fromOcc = splitPortRef(mate.from)?.occId;
      final toOcc = splitPortRef(mate.to)?.occId;
      if (fromOcc == occurrenceId || toOcc == occurrenceId) return true;
    }
    return false;
  }

  /** All sorted `"occurrenceId.portName"` port references available on currently resolved occurrences. */
  public function availablePortRefs():Array<String> {
    _ = revision;
    final current = assembly;
    if (closed || current == null) return [];
    final refs:Array<String> = [];
    for (occ in current.resolved) {
      final bp = occ.blueprint;
      if (bp == null) continue;
      for (port in bp.ports) {
        final ref = '${occ.id}.${port.name}';
        if (!refs.contains(ref)) refs.push(ref);
      }
    }
    refs.sort((a, b) -> std.Comparison.compare(a, b));
    return refs;
  }

  /** Set the draft source `"occ.port"` selection for the inspector's Snap Fixed Mate control. */
  public function setSnapFromPort(portRef:Null<String>):Void {
    snapFromPort = portRef;
    parameterErrorRevision++;
  }

  /** Set the draft target `"occ.port"` selection for the inspector's Snap Fixed Mate control. */
  public function setSnapToPort(portRef:Null<String>):Void {
    snapToPort = portRef;
    parameterErrorRevision++;
  }

  /**
   * All kinematic mates (`prismatic`, `revolute`, `continuous`) in the open assembly with their
   * limits, home position, authored value, and current live preview coordinate.
   */
  public function kinematicJoints():Array<KinematicJointState> {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    if (closed || base == null) return [];
    final out:Array<KinematicJointState> = [];
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final normKind = mate.kind.trim().toLowerCase();
      final unit = normKind == "prismatic" ? "mm" : "deg";
      final bounds = sliderBoundsFor(mate, normKind);
      final preview = jointOverrides.get(key) ?? mate.value;
      final displayLabel = mate.label.trim() != "" ? mate.label.trim() : (mate.id ?? mate.to);
      out.push({
        key: key,
        id: mate.id,
        label: displayLabel,
        kind: normKind,
        axis: mate.axis,
        from: mate.from,
        to: mate.to,
        unit: unit,
        min: mate.min,
        max: mate.max,
        sliderMin: bounds.min,
        sliderMax: bounds.max,
        home: mate.home,
        value: mate.value,
        previewValue: preview,
        isPreviewDirty: Math.abs(preview - mate.value) > 1e-6
      });
    }
    return out;
  }

  /** Whether any live kinematic joint preview currently differs from its authored `.assembly.hxon` value. */
  public function hasDirtyJointPreview():Bool {
    _ = revision;
    _ = jointPreviewRevision;
    final base = authoredAssembly;
    if (closed || base == null) return false;
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final preview = jointOverrides.get(canonicalMateKey(mate));
      if (preview != null && Math.abs(preview - mate.value) > 1e-6) return true;
    }
    return false;
  }

  /**
   * Scrub a kinematic joint live (clamped to `[min, max]` when limited) via `EvaluatedAssembly.withJointValues`,
   * updating evaluated poses and the live 3D scene immediately WITHOUT modifying or dirtying `.assembly.hxon`.
   */
  public function setJointPreview(jointKey:String, value:Float):Result<Float, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    if (!Math.isFinite(value)) return Err('Joint value for "$jointKey" must be a finite number');
    final mate = findKinematicMate(base, jointKey);
    if (mate == null) {
      final reason = 'Unknown kinematic joint "$jointKey"';
      lastError = reason;
      return Err(reason);
    }
    final key = canonicalMateKey(mate);
    final clamped = clampJointValue(mate, value);
    final nextOverrides = copyFloatMap(jointOverrides);
    if (Math.abs(clamped - mate.value) <= 1e-9) nextOverrides.remove(key)
    else nextOverrides.set(key, clamped);
    _ = try applyJointOverrides(base, nextOverrides);
    return Ok(clamped);
  }

  /** Reset a single kinematic joint's live preview coordinate to its authored `home` value. */
  public function resetJointToHome(jointKey:String):Result<Float, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final mate = findKinematicMate(base, jointKey);
    if (mate == null) {
      final reason = 'Unknown kinematic joint "$jointKey"';
      lastError = reason;
      return Err(reason);
    }
    return setJointPreview(canonicalMateKey(mate), mate.home);
  }

  /** Reset all kinematic joints' live preview coordinates to their authored `home` values in one update. */
  public function resetJointsToHome():Result<Bool, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final nextOverrides = new Map<String, Float>();
    var hasKin = false;
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      hasKin = true;
      final key = canonicalMateKey(mate);
      final clampedHome = clampJointValue(mate, mate.home);
      if (Math.abs(clampedHome - mate.value) > 1e-9) nextOverrides.set(key, clampedHome);
    }
    if (!hasKin) return Ok(false);
    _ = try applyJointOverrides(base, nextOverrides);
    return Ok(true);
  }

  /**
   * Persist all currently previewed kinematic joint values into `.assembly.hxon` as one undoable edit
   * ("Apply to File"). Returns `Ok(false)` when no preview differs from the authored file.
   */
  public function commitJointValues():Result<Bool, String> {
    final base = authoredAssembly;
    if (closed || base == null) return Err("No open blueprint assembly");
    final toPersist = new Map<String, Float>();
    var count = 0;
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final preview = jointOverrides.get(key);
      if (preview != null && Math.abs(preview - mate.value) > 1e-6) {
        toPersist.set(key, preview);
        count++;
      }
    }
    if (count == 0) return Ok(false);
    final candidate = switch ComponentAssembly.setMateValues(source, toPersist) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final savedOverrides = copyFloatMap(jointOverrides);
    jointOverrides = new Map();
    return switch commitCandidate(candidate) {
      case Ok(changed):
        jointPreviewRevision++;
        Ok(changed);
      case Err(reason):
        jointOverrides = savedOverrides;
        Err(reason);
    };
  }

  /** Add a `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function addMate(fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String = "fixed", ?label:String, ?id:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addMate(source, fromInstance, fromPort, toInstance, toPort, kind, label,
      id) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `mate` block at 0-based `index` as one undo step. */
  public function removeMate(index:Int):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMate(source, index) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Remove the `mate` block with `#id` as one undo step. */
  public function removeMateById(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMateById(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Remove the first `mate` block connecting `fromInstance.fromPort` to `toInstance.toPort` as one undo step. */
  public function removeMateByEndpoints(fromInstance:String, fromPort:String, toInstance:String,
      toPort:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeMateByEndpoints(source, fromInstance, fromPort, toInstance,
      toPort) {
        case Ok(next): next;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    return commitCandidate(candidate);
  }

  /** Add a `connection` block routing a service between two occurrence ports as one undo step. */
  public function addConnection(id:String, fromInstance:String, fromPort:String, toInstance:String, toPort:String,
      kind:String, ?length:String, ?spec:String, ?label:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addConnectionBetween(source, id, fromInstance, fromPort, toInstance,
      toPort, kind, length, spec, label) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `connection` block with `#id` as one undo step. */
  public function removeConnection(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeConnection(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Add a parts-list-only `bomItem` block (`sku` stored as `partNumber`) as one undo step. */
  public function addBomItem(id:String, sku:String, qty:Float, unit:String = "ea", ?description:String,
      category:String = "consumable", ?manufacturer:String, ?forOccurrence:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final added = switch ComponentAssembly.addBomItem(source, description ?? sku, sku, qty, unit, category,
      manufacturer, forOccurrence, id) {
        case Ok(result): result;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
    _ = try commitCandidate(added.source);
    return Ok(added.id);
  }

  /** Remove the `bomItem` block with `#id` as one undo step. */
  public function removeBomItem(id:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.removeBomItem(source, id) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Edit or reset (`value == null`) a parameter on any component occurrence or shared variant as
   * one undo step. Rejects invalid candidates while preserving accepted state, geometry, and redo stack.
   */
  public function setInput(targetId:String, paramName:String, value:Null<Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setInput(source, targetId, paramName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /**
   * Edit or reset (`value == null`) a host context binding on an occurrence as one undo step.
   * Rejects invalid candidates while preserving accepted state, geometry, and redo stack.
   */
  public function setHostInput(occurrenceId:String, hostName:String, value:Null<Value>):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.setHostInput(source, occurrenceId, hostName, value) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Fork a shared variant referenced by `occurrenceId` into `#newVariantId` as one undo step. */
  public function makeUnique(occurrenceId:String, newVariantId:String, label:String):Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final candidate = switch ComponentAssembly.makeUnique(source, occurrenceId, newVariantId, label) {
      case Ok(next): next;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    return commitCandidate(candidate);
  }

  /** Uniform inspector view across all resolved component kinds, unresolved occurrences, and variants. */
  public function inspect(targetId:String):Result<Array<AssemblyParameterState>, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return ComponentAssembly.inspect(current, targetId);
  }

  /** Inspect one parameter on a component occurrence or variant. */
  public function inspectParam(targetId:String, paramName:String):Result<AssemblyParameterState, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    return ComponentAssembly.inspectParam(current, targetId, paramName);
  }

  /** Current `ComponentLockfile.verify` result against the attached lockfile, or null if none is attached. */
  public function lockfileStatus():Null<LockfileVerification> {
    _ = revision;
    return closed || assembly == null ? null : cachedLockVerification;
  }

  /** Whether a lockfile rollback action is currently meaningful (either post-upgrade or drifted version). */
  public function canRollbackLockfile():Bool {
    _ = revision;
    if (closed || assembly == null) return false;
    if (previousLockfileSource != null) return true;
    final status = cachedLockVerification;
    return status != null && !status.clean && status.findingsOf(VersionMismatch).length > 0;
  }

  /** Deterministically capture a canonical `.lock.hxon` for the current evaluated assembly as one undo step. */
  public function captureLockfile():Result<String, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final captured = switch ComponentLockfile.capture(current) {
      case Ok(text): text;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final before = currentSnapshot();
    if (lockfileSource != null && lockfileSource != captured) previousLockfileSource = lockfileSource;
    lockfileSource = captured;
    final after = currentSnapshot();
    recordHistoryStep("Capture lockfile", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    notifyChanged();
    return Ok(captured);
  }

  /**
   * Explicitly upgrade a component (or all drifted packages/hashes when `componentId == null`) and
   * re-pin the lockfile as one undoable, saveable session transition.
   */
  public function upgradeLockfile(?componentId:String, ?targetVersion:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final currentLock = lockfileSource;
    if (currentLock == null) {
      final reason = "No lockfile attached; capture a lockfile first";
      lastError = reason;
      return Err(reason);
    }

    if (componentId != null && componentId.trim() != "") {
      final cleanId = componentId.trim();
      final resolvedTargetVer = if (targetVersion != null && targetVersion.trim() != "") {
        targetVersion.trim();
      } else {
        switch registry.resolve(cleanId) {
          case Ok(desc): desc.version;
          case Err(reason):
            lastError = reason;
            return Err(reason);
        }
      };
      final transition = switch ComponentLockfile.upgrade(source, currentLock, registry, cleanId, resolvedTargetVer) {
        case Ok(tr): tr;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      };
      _ = try commitTransition(transition.assemblySource, transition.lockSource, currentLock);
      return Ok(transition);
    }

    final status = cachedLockVerification;
    if (status != null && status.clean) {
      final unchanged = [for (occ in current.resolved) occ.id];
      unchanged.sort((a, b) -> std.Comparison.compare(a, b));
      return Ok(new LockTransition(source, currentLock, "", "", [], unchanged));
    }

    final prevLockData = switch ComponentLockfile.parse(currentLock) {
      case Ok(parsed): parsed;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };

    var workingSource = source;
    var workingLock = currentLock;
    var previousVersion = "";
    var nextVersion = "";

    // Upgrade any version-mismatched components via ComponentLockfile.upgrade first.
    if (status != null) {
      final upgradedComponents = new Map<String, Bool>();
      for (finding in status.findingsOf(VersionMismatch)) {
        final cid = finding.componentId;
        if (cid == null || cid.trim() == "" || upgradedComponents.exists(cid)) continue;
        final resolvedVer = switch registry.resolve(cid) {
          case Ok(desc): desc.version;
          case Err(_): null;
        };
        if (resolvedVer == null) continue;
        switch ComponentLockfile.upgrade(workingSource, workingLock, registry, cid, resolvedVer) {
          case Ok(tr):
            workingSource = tr.assemblySource;
            workingLock = tr.lockSource;
            if (previousVersion == "") previousVersion = tr.previousVersion;
            nextVersion = tr.targetVersion;
            upgradedComponents.set(cid, true);
          case Err(reason):
            lastError = reason;
            return Err(reason);
        }
      }
    }

    final built = switch evaluateAndCompile(workingSource, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final capturedLock = switch ComponentLockfile.capture(built.assembly) {
      case Ok(text): text;
      case Err(reason):
        disposeMap(built.compiled);
        lastError = reason;
        return Err(reason);
    };

    final changed:Array<String> = [];
    final unchanged:Array<String> = [];
    final sortedResolved = [for (o in built.assembly.resolved) o];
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

    final oldCompiled = compiledById;
    final before = currentSnapshot();
    previousLockfileSource = currentLock;
    source = workingSource;
    lockfileSource = capturedLock;
    final after = currentSnapshot();
    installAuthoredAssembly(built.assembly);
    compiledById = built.compiled;
    recordHistoryStep("Upgrade lockfile", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(new LockTransition(workingSource, capturedLock, previousVersion, nextVersion, changed, unchanged));
  }

  /**
   * Explicitly roll back a component (or drifted/upgraded components) to a prior pinned lockfile,
   * verifying exact `blueprintSha256` reproduction as one undoable, saveable session transition.
   */
  public function rollbackLockfile(?componentId:String, ?targetLockSource:String):Result<LockTransition, String> {
    final current = assembly;
    if (closed || current == null) return Err("No open blueprint assembly");

    final verification = cachedLockVerification;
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

    if (baseLock == null) {
      final reason = "No previous lockfile available for rollback";
      lastError = reason;
      return Err(reason);
    }

    final parsedBase = switch ComponentLockfile.parse(baseLock) {
      case Ok(data): data;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };

    final targetComponents:Array<String> = [];
    if (componentId != null && componentId.trim() != "") {
      targetComponents.push(componentId.trim());
    } else {
      final seen = new Map<String, Bool>();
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

    if (targetComponents.length == 0) {
      final reason = "No locked component packages found to roll back";
      lastError = reason;
      return Err(reason);
    }

    // If multiple components drifted, restore earlier version pins before verifying the final rollback.
    var workingSource = source;
    if (targetComponents.length > 1) {
      for (i in 0...targetComponents.length - 1) {
        final cid = targetComponents[i];
        final pkg = parsedBase.packageForComponent(cid);
        if (pkg == null) continue;
        switch ComponentLockfile.upgrade(workingSource, baseLock, registry, cid, pkg.version) {
          case Ok(step): workingSource = step.assemblySource;
          case Err(reason):
            lastError = reason;
            return Err(reason);
        }
      }
    }

    final finalCid = targetComponents[targetComponents.length - 1];
    final transition = switch ComponentLockfile.rollback(workingSource, baseLock, registry, finalCid) {
      case Ok(tr): tr;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };

    final nextPrev = (baseLock == previousLockfileSource) ? null : previousLockfileSource;
    _ = try commitTransition(transition.assemblySource, transition.lockSource, nextPrev);
    return Ok(transition);
  }

  /** Run on-demand `BlueprintIntegrityBridge.check` (rest overlaps + fixed-mate contacts) for the active revision. */
  public function runIntegrityCheck(?options:BlueprintIntegrityOptions):Result<BlueprintIntegrityReport, String> {
    final current = authoredAssembly ?? assembly;
    if (closed || current == null) return Err("No open blueprint assembly");
    final opts:BlueprintIntegrityOptions = if (options == null) {
      assetResolver == null ? {} : {assetResolver: assetResolver};
    } else if (options.assetResolver == null && assetResolver != null) {
      {
        contactTolerance: options.contactTolerance,
        overlapLimit: options.overlapLimit,
        meshOverlapLimit: options.meshOverlapLimit,
        floorZ: options.floorZ,
        allowedInterfaces: options.allowedInterfaces,
        assetResolver: assetResolver,
        maxDepth: options.maxDepth
      };
    } else {
      options;
    };
    final report = BlueprintIntegrityBridge.check(current, registry, opts);
    integrityState = {revision: revision, report: report};
    integrityRevision++;
    return Ok(report);
  }

  /** Last integrity report for the current accepted revision, or null if unchecked or stale after an edit. */
  public function lastIntegrityReport():Null<BlueprintIntegrityReport> {
    _ = revision;
    _ = integrityRevision;
    final held = integrityState;
    return (held == null || closed || assembly == null || held.revision != revision) ? null : held.report;
  }

  /** Discard any cached integrity report without modifying the assembly. */
  public function clearIntegrityReport():Void {
    if (integrityState == null) return;
    integrityState = null;
    integrityRevision++;
  }

  /** Undo the previous accepted edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function undo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (!history.canUndo) return Ok(false);
    try {
      return Ok(history.undo());
    } catch (error:Exception) {
      lastError = error.message;
      return Err(error.message);
    }
  }

  /** Redo the most recently undone edit, restoring exact source, lockfile, blueprint hashes, and compiled solids. */
  public function redo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (!history.canRedo) return Ok(false);
    try {
      return Ok(history.redo());
    } catch (error:Exception) {
      lastError = error.message;
      return Err(error.message);
    }
  }

  function restoreSnapshot(target:SessionSnapshot):Void {
    if (target.source == source) {
      lockfileSource = target.lockfileSource;
      previousLockfileSource = target.previousLockfileSource;
      clearAllParameterErrors();
      refreshLockfileCache();
      lastError = null;
      revision++;
      notifyChanged();
      return;
    }
    final built = switch evaluateAndCompile(target.source, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        throw new Exception(reason);
    };
    final oldCompiled = compiledById;
    source = target.source;
    lockfileSource = target.lockfileSource;
    previousLockfileSource = target.previousLockfileSource;
    installAuthoredAssembly(built.assembly);
    compiledById = built.compiled;
    clearAllParameterErrors();
    refreshLockfileCache();
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
  }

  function recordHistoryStep(label:String, before:SessionSnapshot, after:SessionSnapshot):Void {
    final bytes = (before.source.length + after.source.length) * 2
      + (before.lockfileSource == null ? 0 : before.lockfileSource.length * 2)
      + (after.lockfileSource == null ? 0 : after.lockfileSource.length * 2);
    history.record(new EditOperation(label, () -> restoreSnapshot(after), () -> restoreSnapshot(before),
      estimatedRetainedBytes: bytes));
  }

  /**
   * Reload an externally edited `.assembly.hxon` source string from disk against `nextRegistry`,
   * atomically swapping the evaluated assembly and compiled solids in-place while preserving the
   * live viewport/session. Leaves existing state untouched if the external edit does not validate.
   */
  public function reloadExternal(diskSource:String, nextRegistry:ComponentRegistry,
      ?nextAssetResolver:String->Result<String, String>):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final resolver = nextAssetResolver ?? assetResolver;
    final built = switch evaluateAndCompile(diskSource, scoped, resolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    registry = scoped;
    assetResolver = resolver;
    source = diskSource;
    savedSource = diskSource;
    history.clear();
    authoredAssembly = built.assembly;
    assembly = built.assembly;
    jointOverrides = new Map();
    parameterErrors = new Map();
    compiledById = built.compiled;
    refreshLockfileCache();
    lastError = null;
    revision++;
    integrityState = null;
    integrityRevision++;
    jointPreviewRevision++;
    parameterErrorRevision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(built.assembly);
  }

  /**
   * Re-evaluate and recompile the current accepted source against `nextRegistry` (e.g. after
   * installing a previously missing package), preserving all edits and undo/redo history.
   */
  public function retryWithRegistry(nextRegistry:ComponentRegistry,
      ?nextAssetResolver:String->Result<String, String>):Result<EvaluatedAssembly, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final scoped = nextRegistry.fork();
    final resolver = nextAssetResolver ?? assetResolver;
    final built = switch evaluateAndCompile(source, scoped, resolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    registry = scoped;
    assetResolver = resolver;
    installAuthoredAssembly(built.assembly);
    compiledById = built.compiled;
    refreshLockfileCache();
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Materialized CadKit solid and resolved 3D `ResolvedPort` frames for `occurrenceId`, or null. */
  public function compiled(occurrenceId:String):Null<CompiledBlueprint> {
    _ = revision;
    return compiledById.get(occurrenceId);
  }

  /** Sorted occurrence IDs currently materialized in this session. */
  public function compiledIds():Array<String> {
    _ = revision;
    final ids = [for (id in compiledById.keys()) id];
    ids.sort((a, b) -> std.Comparison.compare(a, b));
    return ids;
  }

  public function occurrence(occurrenceId:String):Null<ResolvedOccurrence> return assembly?.occurrence(occurrenceId);

  public function unresolvedOccurrence(occurrenceId:String):Null<UnresolvedOccurrence>
    return assembly?.unresolvedOccurrence(occurrenceId);

  public function variant(variantId:String):Null<AssemblyVariant> return assembly?.variant(variantId);

  public function clearError():Void {
    lastError = null;
  }

  /** Cleanly dispose all compiled OCCT handles and release session state. Safe to call repeatedly. */
  public function close():Void {
    onChanged = null;
    final oldCompiled = compiledById;
    compiledById = new Map();
    disposeMap(oldCompiled);
    history.clear();
    authoredAssembly = null;
    assembly = null;
    jointOverrides = new Map();
    parameterErrors = new Map();
    snapFromPort = null;
    snapToPort = null;
    lockfileSource = null;
    savedLockfileSource = null;
    previousLockfileSource = null;
    cachedLockVerification = null;
    lockfileError = null;
    integrityState = null;
    lastError = null;
    closed = true;
    revision++;
    integrityRevision++;
    jointPreviewRevision++;
    parameterErrorRevision++;
  }

  public function dispose():Void close();

  function currentSnapshot():SessionSnapshot {
    return {
      source: source,
      lockfileSource: lockfileSource,
      previousLockfileSource: previousLockfileSource
    };
  }

  function refreshLockfileCache():Void {
    final current = authoredAssembly ?? assembly;
    final content = lockfileSource;
    if (current == null || content == null) {
      cachedLockVerification = null;
      lockfileError = null;
      return;
    }
    switch ComponentLockfile.verify(current, content) {
      case Ok(verification):
        cachedLockVerification = verification;
        lockfileError = null;
      case Err(reason):
        cachedLockVerification = null;
        lockfileError = reason;
    }
  }

  function commitTransition(candidateSource:String, nextLockSource:Null<String>,
      nextPreviousLock:Null<String>):Result<Bool, String> {
    final built = switch evaluateAndCompile(candidateSource, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    final before = currentSnapshot();
    source = candidateSource;
    lockfileSource = nextLockSource;
    previousLockfileSource = nextPreviousLock;
    final after = currentSnapshot();
    installAuthoredAssembly(built.assembly);
    compiledById = built.compiled;
    recordHistoryStep("Blueprint assembly transition", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(true);
  }

  function notifyChanged():Void {
    final cb = onChanged;
    if (cb != null) cb();
  }

  function commitCandidate(candidateSource:String):Result<Bool, String> {
    if (candidateSource == source) {
      lastError = null;
      return Ok(false);
    }
    final built = switch evaluateAndCompile(candidateSource, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    final before = currentSnapshot();
    source = candidateSource;
    final after = currentSnapshot();
    installAuthoredAssembly(built.assembly);
    compiledById = built.compiled;
    recordHistoryStep("Edit blueprint assembly", before, after);
    refreshLockfileCache();
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(true);
  }

  function installAuthoredAssembly(nextAuthored:EvaluatedAssembly):Void {
    authoredAssembly = nextAuthored;
    final pruned = new Map<String, Float>();
    var count = 0;
    for (mate in nextAuthored.mates) {
      if (!mate.isKinematic()) continue;
      final key = canonicalMateKey(mate);
      final existing = jointOverrides.get(key);
      if (existing != null) {
        final clamped = clampJointValue(mate, existing);
        if (Math.abs(clamped - mate.value) > 1e-9) {
          pruned.set(key, clamped);
          count++;
        }
      }
    }
    jointOverrides = pruned;
    if (count == 0) {
      assembly = nextAuthored;
    } else {
      switch nextAuthored.withJointValues(pruned, registry) {
        case Ok(previewed): assembly = previewed;
        case Err(_):
          jointOverrides = new Map();
          assembly = nextAuthored;
      }
    }
  }

  function applyJointOverrides(base:EvaluatedAssembly, nextOverrides:Map<String, Float>):Result<Void, String> {
    var hasAny = false;
    for (_ in nextOverrides.keys()) {
      hasAny = true;
      break;
    }
    final nextAssembly = if (!hasAny) {
      base;
    } else {
      switch base.withJointValues(nextOverrides, registry) {
        case Ok(previewed): previewed;
        case Err(reason):
          lastError = reason;
          return Err(reason);
      }
    };
    jointOverrides = nextOverrides;
    assembly = nextAssembly;
    lastError = null;
    jointPreviewRevision++;
    notifyChanged();
    return Ok();
  }

  function setParamError(targetId:String, paramName:String, message:String):Void {
    parameterErrors.set(paramErrorKey(targetId, paramName), message);
    parameterErrorRevision++;
  }

  static function paramErrorKey(targetId:String, paramName:String):String return '$targetId:$paramName';

  static function canonicalMateKey(mate:AssemblyMate):String {
    if (mate.id != null && mate.id.trim() != "") return mate.id.trim();
    final toOcc = splitPortRef(mate.to)?.occId;
    if (toOcc != null && toOcc != "") return toOcc;
    return mate.label.trim();
  }

  static function findKinematicMate(base:EvaluatedAssembly, jointKey:String):Null<AssemblyMate> {
    for (mate in base.mates) {
      if (!mate.isKinematic()) continue;
      if (mate.id != null && mate.id == jointKey) return mate;
      final toOcc = splitPortRef(mate.to)?.occId;
      if (toOcc != null && toOcc == jointKey) return mate;
      if (mate.label.trim() != "" && mate.label == jointKey) return mate;
    }
    return null;
  }

  static function clampJointValue(mate:AssemblyMate, value:Float):Float {
    var out = value;
    if (mate.min != null && Math.isFinite(mate.min) && out < mate.min) out = mate.min;
    if (mate.max != null && Math.isFinite(mate.max) && out > mate.max) out = mate.max;
    return out;
  }

  static function sliderBoundsFor(mate:AssemblyMate, normKind:String):{min:Float, max:Float} {
    final defaultLo = normKind == "prismatic" ? -250.0 : -180.0;
    final defaultHi = normKind == "prismatic" ? 250.0 : 180.0;
    var lo = (mate.min != null && Math.isFinite(mate.min)) ? mate.min : defaultLo;
    var hi = (mate.max != null && Math.isFinite(mate.max)) ? mate.max : defaultHi;
    if (hi <= lo) {
      lo = Math.min(lo, mate.value) - (normKind == "prismatic" ? 100.0 : 90.0);
      hi = Math.max(hi, mate.value) + (normKind == "prismatic" ? 100.0 : 90.0);
    }
    return {min: lo, max: hi};
  }

  static function poseToEulerDeg(pose:BlueprintPose):{yaw:Float, pitch:Float, roll:Float} {
    final radToDeg = 180.0 / Math.PI;
    final sp = Math.max(-1.0, Math.min(1.0, -pose.xz));
    final pitchRad = Math.asin(sp);
    final cp = Math.cos(pitchRad);
    var yawDeg = 0.0;
    var rollDeg = 0.0;
    if (Math.abs(cp) > 1e-6) {
      yawDeg = Math.atan2(pose.xy, pose.xx) * radToDeg;
      rollDeg = Math.atan2(pose.yz, pose.zz) * radToDeg;
    } else {
      yawDeg = Math.atan2(-pose.yx, pose.yy) * radToDeg;
    }
    final pitchDeg = pitchRad * radToDeg;
    return {
      yaw: Math.abs(yawDeg) < 1e-9 ? 0.0 : yawDeg,
      pitch: Math.abs(pitchDeg) < 1e-9 ? 0.0 : pitchDeg,
      roll: Math.abs(rollDeg) < 1e-9 ? 0.0 : rollDeg
    };
  }

  static function splitPortRef(ref:String):Null<{occId:String, portName:String}> {
    final pair = ref.trim().splitOnce(".");
    if (pair == null || pair.before.trim() == "" || pair.after.trim() == "") return null;
    return {occId: pair.before.trim(), portName: pair.after.trim()};
  }

  static function copyFloatMap(sourceMap:Map<String, Float>):Map<String, Float> {
    final out = new Map<String, Float>();
    for (k => v in sourceMap) out.set(k, v);
    return out;
  }

  static function evaluateAndCompile(candidateSource:String, reg:ComponentRegistry,
      resolver:Null<String->Result<String, String>>):Result<CompiledRevision, String> {
    final evaluated = try ComponentAssembly.open(candidateSource, reg);
    if (evaluated.hasErrors()) {
      final errors = [for (d in evaluated.diagnostics) if (d.severity == Error) d.describe()];
      return Err(errors.join("; "));
    }
    final compiledMap = new Map<String, CompiledBlueprint>();
    for (occ in evaluated.resolved) {
      final bp = occ.blueprint;
      if (bp == null) {
        disposeMap(compiledMap);
        return Err('Occurrence #${occ.id} ("${occ.componentId}") produced no blueprint');
      }
      switch BlueprintCompiler.compileWithRegistry(bp, reg, resolver, MAX_SUBASSEMBLY_DEPTH) {
        case Ok(compiledBp):
          compiledMap.set(occ.id, compiledBp);
        case Err(reason):
          disposeMap(compiledMap);
          return Err('Occurrence #${occ.id} ("${occ.componentId}"): $reason');
      }
    }
    return Ok({assembly: evaluated, compiled: compiledMap});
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

  static function disposeMap(map:Map<String, CompiledBlueprint>):Void {
    for (compiled in map) compiled.close();
  }
}
