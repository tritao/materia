package app;

import cadkit.parametric.BlueprintCompiler;
import cadkit.parametric.BlueprintCompiler.CompiledBlueprint;
import cadkit.parametric.PartComponent;
import componentkit.Blueprint;
import componentkit.ComponentDescriptor;
import componentkit.ComponentDiagnostic;
import componentkit.ComponentRegistry;
import projectkit.authoring.ComponentAssembly;
import projectkit.authoring.ComponentAssembly.AssemblyParameterState;
import projectkit.authoring.ComponentAssembly.AssemblyVariant;
import projectkit.authoring.ComponentAssembly.EvaluatedAssembly;
import projectkit.authoring.ComponentAssembly.InsertComponentOptions;
import projectkit.authoring.ComponentAssembly.ResolvedOccurrence;
import projectkit.authoring.ComponentAssembly.UnresolvedOccurrence;
import std.Observable;
import std.expression.Value;
import std.fs.EntryKind;
import std.fs.Files;
import std.fs.Path;

private typedef CompiledRevision = {
  final assembly:EvaluatedAssembly;
  final compiled:Map<String, CompiledBlueprint>;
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
  public private(set) var assembly:Null<EvaluatedAssembly>;
  public private(set) var registry:ComponentRegistry;
  public private(set) var revision:Int = 0;
  public private(set) var lastError:Null<String>;
  public private(set) var closed:Bool = false;

  /** Optional listener invoked after every accepted state mutation (edit, undo, redo, retry). */
  @:unobservable public var onChanged:Null<Void->Void> = null;

  @:unobservable var assetResolver:Null<String->Result<String, String>>;
  @:unobservable var compiledById:Map<String, CompiledBlueprint> = new Map();
  @:unobservable var undoStack:Array<String> = [];
  @:unobservable var redoStack:Array<String> = [];
  @:unobservable var savedSource:Null<String>;

  public var canUndo:Bool {
    get {
      _ = revision;
      return undoStack.length > 0;
    }
  }

  public var canRedo:Bool {
    get {
      _ = revision;
      return redoStack.length > 0;
    }
  }

  public var undoCount:Int {
    get {
      _ = revision;
      return undoStack.length;
    }
  }

  public var redoCount:Int {
    get {
      _ = revision;
      return redoStack.length;
    }
  }

  public var isDirty:Bool {
    get {
      _ = revision;
      return assembly != null && savedSource != null && source != savedSource;
    }
  }

  public function new(?registry:ComponentRegistry, ?assetResolver:String->Result<String, String>) {
    this.registry = registry == null ? new ComponentRegistry() : registry.fork();
    this.assetResolver = assetResolver;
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
   * Recursively discover all `.part.hxon` files beneath `partsDirectory`, describe each via
   * `PartComponent.describe`, and register them into `registry`. Returns sorted registered IDs.
   */
  public static function registerProjectParts(registry:ComponentRegistry, partsDirectory:String,
      ?idPrefix:String):Result<Array<String>, String> {
    final found:Array<{id:String, filePath:String}> = [];
    final prefix = (idPrefix != null && idPrefix.trim() != "") ? trimSlashes(idPrefix.trim()) : "";
    _ = try collectPartFiles(partsDirectory, "", prefix, found);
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
    return Ok(registered);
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
    this.savedSource = source;
    this.assembly = built.assembly;
    this.compiledById = built.compiled;
    this.undoStack = [];
    this.redoStack = [];
    this.lastError = null;
    this.closed = false;
    this.revision++;
    disposeMap(previous);
    notifyChanged();
    return Ok(built.assembly);
  }

  /** Associate an opened in-memory assembly with its path on disk without re-reading the file. */
  public function attachPath(filePath:Null<String>):Void {
    this.path = filePath;
    this.savedSource = source;
    this.revision++;
  }

  /** Record that the current source has been written to `savedPath` (e.g. via `ProjectPersistence.save`). */
  public function markSaved(savedPath:String):Void {
    this.path = savedPath;
    this.savedSource = source;
    this.lastError = null;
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
    this.revision++;
    return Ok(opened);
  }

  /** Write the current accepted assembly source snapshot to disk. */
  public function save(?targetPath:String):Result<String, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    final destination = targetPath ?? path;
    if (destination == null || destination.trim() == "") return Err("No file path specified for save");
    switch Files.writeText(destination, source) {
      case Ok(_):
        this.path = destination;
        this.savedSource = source;
        this.lastError = null;
        this.revision++;
        return Ok(destination);
      case Err(error):
        final reason = 'Could not save "$destination": ${error.describe()}';
        lastError = reason;
        return Err(reason);
    }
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

  /** Undo the previous accepted edit, restoring exact source, blueprint hashes, and compiled solids. */
  public function undo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (undoStack.length == 0) return Ok(false);
    final previousSource = undoStack[undoStack.length - 1];
    final built = switch evaluateAndCompile(previousSource, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    undoStack.pop();
    redoStack.push(source);
    source = previousSource;
    assembly = built.assembly;
    compiledById = built.compiled;
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(true);
  }

  /** Redo the most recently undone edit, restoring exact source, blueprint hashes, and compiled solids. */
  public function redo():Result<Bool, String> {
    if (closed || assembly == null) return Err("No open blueprint assembly");
    if (redoStack.length == 0) return Ok(false);
    final nextSource = redoStack[redoStack.length - 1];
    final built = switch evaluateAndCompile(nextSource, registry, assetResolver) {
      case Ok(v): v;
      case Err(reason):
        lastError = reason;
        return Err(reason);
    };
    final oldCompiled = compiledById;
    redoStack.pop();
    undoStack.push(source);
    source = nextSource;
    assembly = built.assembly;
    compiledById = built.compiled;
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(true);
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
    assembly = built.assembly;
    compiledById = built.compiled;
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
    undoStack = [];
    redoStack = [];
    assembly = null;
    lastError = null;
    closed = true;
    revision++;
  }

  public function dispose():Void close();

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
    undoStack.push(source);
    redoStack = [];
    source = candidateSource;
    assembly = built.assembly;
    compiledById = built.compiled;
    lastError = null;
    revision++;
    disposeMap(oldCompiled);
    notifyChanged();
    return Ok(true);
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

  static function collectPartFiles(dirPath:String, relativeDir:String, idPrefix:String,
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
        _ = try collectPartFiles(fullPath, relPath, idPrefix, out);
      } else if (entry.kind == EntryKind.File && entry.name.endsWith(".part.hxon")) {
        final stem = relPath.substr(0, relPath.length - ".part.hxon".length);
        final id = idPrefix == "" ? stem : (idPrefix + "/" + stem);
        out.push({id: id, filePath: fullPath});
      }
    }
    return Ok();
  }

  static function trimSlashes(text:String):String {
    var start = 0;
    var end = text.length;
    while (start < end && text.charAt(start) == "/") start++;
    while (end > start && text.charAt(end - 1) == "/") end--;
    return text.substr(start, end - start);
  }

  static function disposeMap(map:Map<String, CompiledBlueprint>):Void {
    for (compiled in map) compiled.close();
  }
}
