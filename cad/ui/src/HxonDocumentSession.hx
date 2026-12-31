package materia.cad.ui;

import haxeon.ui.hxon.HxonCodeState;
import std.schema.HxonSourceLinks;
import std.schema.HxonSourceLinks.HxonSourceLocation;
import materia.cad.parametric.DocumentHxon;
import materia.cad.parametric.DocumentHxon.PartHxonExtension;
import materia.cad.parametric.DocumentHxonSchema.HxonPart;
import materia.cad.parametric.ParameterKind;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sketch.edit.DimensionInput;
import materia.cad.blueprint.commands.ExtensionCatalog;
import std.document.Document;
import std.document.DocumentVariant;
import std.expression.Value;
import std.fs.Files;
import std.schema.HxonDocument;
import std.schema.HxonSession;
import std.schema.HxonSession.HxonSessionHooks;

/** Supported Materia HXON authoring document kinds in `HxonDocumentSession`. */
enum HxonDocumentKind {
  Part;
}

/** Hierarchical scene-tree projection of an HXON block. */
typedef HxonSceneNode = std.schema.HxonSession.HxonSceneNode;

/** Resolved driving field target for "jump to driving field" navigation in the inspector. */
typedef HxonFieldTarget = std.schema.HxonSession.HxonFieldTarget;

/** Inspector projection for one authored, defaulted, or unset optional field on an HXON block. */
typedef HxonInspectorRow = std.schema.HxonSession.HxonInspectorRow;

private class PartState implements std.Disposable {
  public var live:DocumentHxon;
  public var staged:Null<DocumentHxon> = null;

  public function new(initial:DocumentHxon) {
    this.live = initial;
  }

  public function clearStaged():Void {
    final pending = staged;
    staged = null;
    if (pending != null && pending.document != live.document) pending.close();
  }

  public function adopt(next:DocumentHxon):Void {
    final previous = live;
    live = next;
    if (previous.document != next.document) previous.close();
  }

  public function dispose():Void {
    clearStaged();
    live.close();
  }
}

private enum SessionBackend {
  Part(session:HxonSession<HxonPart>, state:PartState);
}

/**
 * Editor session for Materia's parametric part HXON format (`.part.hxon` / `materia.cad.parametric.DocumentHxon`).
 *
 * ADR-006 `.assembly.hxon` files use `BlueprintAssemblySession`. Architectural buildings use
 * `materia.arch.Plan` (`materia.bim.core.Building`) through `ArchitectureSession`.
 * Delegates scene-tree projection, formula-aware inspector rows (`drivingTargets`),
 * 60 Hz interactive drag preview, lossless field/structural editing, and immutable
 * undo/redo history to `std.schema.HxonSession<T>`, wiring each domain compiler and
 * native resource lifecycle via `HxonSessionHooks<T>`.
 */
class HxonDocumentSession implements std.Disposable {
  public static inline final DEFAULT_MAX_HISTORY:Int = HxonSession.DEFAULT_MAX_HISTORY;

  /** The files behind a composed document, or null for an ordinary one. */
  public private(set) var variant:Null<DocumentVariant> = null;

  /** Whether this session was opened from a `DocumentVariant` overlay `.hxon` file. */
  public var isVariantDocument:Bool {
    get return variant != null;
  }

  /** Path of the active variant overlay file, or null for a standalone document. */
  public var variantSourcePath:Null<String> {
    get return variant?.active?.path;
  }

  /** Path of the root complete base document beneath this variant, or null for a standalone document. */
  public var variantBasePath:Null<String> {
    get {
      final layers = variant;
      return layers == null || layers.layers.length == 0 ? null : layers.layers[0].path;
    }
  }

  function new(public final kind:HxonDocumentKind, final backend:SessionBackend) {}

  public var path:Null<String> {
    get return switch backend {
      case Part(s, _): s.path;
    };
  }

  public var revision:Int {
    get return switch backend {
      case Part(s, _): s.revision;
    };
  }

  public var isDisposed:Bool {
    get return switch backend {
      case Part(s, _): s.isDisposed;
    };
  }

  /** Committed lossless HXON source text (remains unchanged during an uncommitted drag preview). */
  public var source:String {
    get return switch backend {
      case Part(s, _): s.source;
    };
  }

  /** Live HXON source text, reflecting an active drag preview if one is in progress. */
  public var previewSource:String {
    get return switch backend {
      case Part(s, _): s.previewSource;
    };
  }

  /** Whether the committed HXON source differs from the last opened or saved snapshot. */
  public var dirty:Bool {
    get return switch backend {
      case Part(s, _): s.dirty;
    };
  }

  /** Whether an interactive 60 Hz drag preview is currently active. */
  public var isDragging:Bool {
    get return switch backend {
      case Part(s, _): s.isDragging;
    };
  }

  public var canUndo:Bool {
    get return switch backend {
      case Part(s, _): s.canUndo;
    };
  }

  public var canRedo:Bool {
    get return switch backend {
      case Part(s, _): s.canRedo;
    };
  }

  public var undoCount:Int {
    get return switch backend {
      case Part(s, _): s.undoCount;
    };
  }

  public var redoCount:Int {
    get return switch backend {
      case Part(s, _): s.redoCount;
    };
  }

  /** Live `.part.hxon` backend (preview during drag, committed otherwise), or `null` when disposed. */
  @:borrowed public var partDocument:Null<DocumentHxon> {
    get {
      if (isDisposed) return null;
      return switch backend {
        case Part(_, state): state.live;
      };
    }
  }

  /** Active parsed `std.document.Document` snapshot, or null when disposed. */
  public var parsedDocument:Null<Document> {
    get {
      if (isDisposed) return null;
      return switch backend {
        case Part(s, _): s.document.document;
      };
    }
  }

  /**
   * Resolve exact HXON source location (`file`, `line`, `column`, `blockId`) for any block `#id`,
   * 2-segment block path (e.g. `param.reach`), or `part:<id>` scene key.
   */
  public function sourceLocation(id:String):Null<HxonSourceLocation> {
    if (isDisposed) return null;
    final clean = HxonSourceLinks.normalizeId(id).removePrefix("part:");
    if (clean == "") return null;
    return switch backend {
      case Part(s, _):
        final hxon = s.document;
        final block = hxon.findBlock(clean);
        block == null ? null : HxonSourceLinks.locationOfBlock(hxon.document, block, path, clean);
    };
  }

  /** Reverse lookup: authored HXON block `#id` (without `#`) covering 1-based `line` in this document, or null. */
  public function blockIdAtLine(line:Int):Null<String> {
    final doc = parsedDocument;
    return doc == null ? null : HxonSourceLinks.blockIdAtLine(doc, line);
  }

  /**
   * Focus an authored `#id` (sketch, feature, constraint, parameter, or block path) in `codeState`
   * against `previewSource` without modifying the document.
   */
  public function focusBlock(id:String, ?codeState:HxonCodeState):Bool {
    final loc = sourceLocation(id);
    if (loc == null) return false;
    if (codeState != null) return codeState.focusLocation(previewSource, loc);
    return true;
  }

  internal static function activePartExtensions(?catalog:ExtensionCatalog):Array<PartHxonExtension> {
    if (catalog != null) {
      final registered = catalog.partExtensions();
      if (registered.length > 0) return registered;
    }
    return SheetHxon.extensions();
  }

  /** Open a `.part.hxon` parametric CAD document from source text. */
  public static function openPart(source:String, ?path:String,
      ?onFailure:(String) -> Void):Result<HxonDocumentSession, String> {
    final initial = try DocumentHxon.parse(source, onFailure:,
      extensions: activePartExtensions());
    return Ok(adoptPart(initial, path));
  }

  public static function adoptPart(initial:DocumentHxon, ?path:String):HxonDocumentSession {
    final state = PartState(initial);
    final hooks:HxonSessionHooks<HxonPart> = {onEditField: (current: HxonDocument<HxonPart>, blockId: String,
      fieldName: String, value: Value) -> {
        final updated = try state.live.editField(blockId, fieldName, value);
        if (updated.source == current.source) {
          state.clearStaged();
          state.adopt(updated);
          return Ok(updated.hxon);
        }
        state.clearStaged();
        state.staged = updated;
        return Ok(updated.hxon);
      },
        onValidate: (_: HxonDocument<HxonPart>, candidate: HxonDocument<HxonPart>, _: Bool) -> {
      if (state.live.hxon == candidate) return Ok();
      final staged = state.staged;
      if (staged != null && staged.hxon == candidate) return Ok();
      state.clearStaged();
      state.staged = try DocumentHxon.fromHxonDocument(candidate, activePartExtensions());
      return Ok();
    },
      onChange: (_: HxonDocument<HxonPart>, next: HxonDocument<HxonPart>, _: Bool) -> {
      if (state.live.hxon == next) return;
      final staged = state.staged;
      if (staged != null && staged.hxon == next) {
        state.staged = null;
        state.adopt(staged);
        return;
      }
      state.clearStaged();
      if (DocumentHxon.fromHxonDocument(next, activePartExtensions()) is Ok(compiled)) {
        state.adopt(compiled);
      }
    },
      onDispose: (_: HxonDocument<HxonPart>) -> state.dispose()};
    final session = HxonSession<HxonPart>(initial.hxon, path, hooks, DEFAULT_MAX_HISTORY);
    return HxonDocumentSession(HxonDocumentKind.Part, SessionBackend.Part(session, state));
  }

  /** Open a supported `.part.hxon` document from source text. */
  public static function openSource(source:String, ?path:String):Result<HxonDocumentSession, String> {
    final kind = try detectKind(source, path);
    return switch kind {
      case Part: openPart(source, path);
    };
  }

  /** Read and open a `.part.hxon` file from disk. */
  public static function openPath(path:String):Result<HxonDocumentSession, String> {
    final layers = try DocumentVariant.load(path,
      file -> Files.readText(file).mapErr(error -> 'Failed to read $file: $error'));
    if (layers == null) {
      return openSource(try Files.readText(path).mapErr(error -> 'Failed to read $path: $error'),
        path);
    }
    final session = try openSource(layers.source, path).mapErr(layers.explain);
    session.variant = layers;
    return Ok(session);
  }

  /** Writes the document to its file and marks it saved. An edited variant changes only its own file. */
  public function save():Result<Void, String> {
    final file = path;
    if (file == null) return Err("Choose a filename for this document");
    final layers = variant;
    if (layers == null) {
      if (isVariantOverlayFile(file)) {
        return Err('Refusing to overwrite variant overlay "${std.fs.Path.of(file).name()}" with a flattened document. '
          + "Open the variant directly to edit it, or use saveAsResolved with a new filename.");
      }
      try Files.writeAtomicText(file, source).mapErr(error -> 'Could not write $file: ${error.describe()}');
      markSaved();
      return Ok();
    }
    final next = try layers.revise(source);
    final overlayText = next.active.document.source;
    switch DocumentVariant.sourcesOf(overlayText) {
      case Ok(found) if (found != null):
      default:
        return Err('Refusing to flatten variant overlay "${std.fs.Path.of(file).name()}". '
          + "Use saveAsResolved with a different filename to export a resolved copy.");
    }
    try Files.writeAtomicText(file, overlayText).mapErr(error -> 'Could not write $file: ${error.describe()}');
    variant = next;
    markSaved();
    return Ok();
  }

  /**
   * Explicitly export the flattened resolved document to `targetPath` without modifying or overwriting
   * the variant overlay file or any file it builds on.
   */
  public function saveAsResolved(targetPath:String):Result<Void, String> {
    if (targetPath.trim() == "") return Err("Choose a filename for the resolved document");
    final destination = canonicalOrRaw(targetPath);
    final layers = variant;
    if (layers != null) {
      for (layer in layers.layers) {
        if (canonicalOrRaw(layer.path) == destination) {
          return Err('Refusing to overwrite variant layer "${layer.fileName()}" with a flattened resolved document. '
            + "Choose a different filename.");
        }
      }
    }
    if (isVariantOverlayFile(targetPath)) {
      return Err('Refusing to overwrite variant overlay "${std.fs.Path.of(targetPath).name()}" with a flattened '
        + "resolved document. Choose a different filename.");
    }
    try Files.writeAtomicText(targetPath, source).mapErr(error -> 'Could not write $targetPath: ${error.describe()}');
    return Ok();
  }

  static function isVariantOverlayFile(filePath:String):Bool {
    return switch Files.readText(filePath) {
      case Ok(content):
        switch DocumentVariant.sourcesOf(content) {
          case Ok(found): found != null;
          case Err(_): false;
        }
      case Err(_): false;
    };
  }

  static function canonicalOrRaw(filePath:String):String {
    final target = std.fs.Path.of(filePath);
    return switch Files.canonical(target) {
      case Ok(resolved): resolved.toString();
      case Err(_):
        final parent = target.parent();
        if (parent == null) return target.toString();
        switch Files.canonical(parent) {
          case Ok(dir): dir.join(target.name()).toString();
          case Err(_): target.toString();
        }
    };
  }

  /** Mark the current committed source as saved, clearing the `dirty` flag. */
  public function markSaved(?savedPath:String):Void {
    switch backend {
      case Part(s, _): s.markSaved(savedPath);
    }
  }

  /** Hierarchical pre-order scene-tree projection of all blocks in the active HXON document. */
  public function sceneTree():Array<HxonSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneTree();
    };
  }

  /** Look up a single scene-tree node by block `#id` or 2-segment path. */
  public function sceneNode(blockId:String):Null<HxonSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneNode(blockId);
    };
  }

  /** Build formula-aware inspector rows for a block, including resolved `drivingTargets`. */
  public function inspectorRows(blockId:String):Array<HxonInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRows(blockId);
    };
  }

  /** Look up a single inspector row by block `#id` and field name. */
  public function inspectorRow(blockId:String, fieldName:String):Null<HxonInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRow(blockId, fieldName);
    };
  }

  /** Resolve direct driving field targets for a specific block field ("jump to driving field"). */
  public function drivingTargets(blockId:String, fieldName:String):Array<HxonFieldTarget> {
    return switch backend {
      case Part(s, _): s.drivingTargets(blockId, fieldName);
    };
  }

  /** Begin a 60 Hz interactive drag preview on an editable literal field. */
  public function beginDrag(blockId:String, fieldName:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.beginDrag(blockId, fieldName);
    };
  }

  /** Advance the active drag preview to `value` without modifying committed `source` or undo history. */
  public function updateDrag(value:Value):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.updateDrag(value);
    };
  }

  /** Commit the active drag preview to `source` via a single lossless edit and push ONE undo entry. */
  public function commitDrag():Result<Void, String> {
    return switch backend {
      case Part(s, _): s.commitDrag();
    };
  }

  /** Cancel the active drag preview and restore the exact pre-drag source and live geometry/state. */
  public function cancelDrag():Result<Void, String> {
    return switch backend {
      case Part(s, _): s.cancelDrag();
    };
  }

  /** Interpret sketch input in the part's display units. Only the HXON session publishes the solve and history. */
  public function editSketchDimension(sketchId:String, constraintId:String, text:String,
      expectedRevision:Int):Result<Void, String> {
    final value = try sketchDimensionEdit(sketchId, constraintId, text, expectedRevision);
    return editField(constraintId, value.field, value.value);
  }

  public function isReferenceDimension(id:String):Bool {
    return switch inspectorRow(id, "reference")?.evaluatedValue {
      case Boolean(true): true;
      default: false;
    }
  }

  /** How a message names the file to edit: by its name, or by the part in it while the session has no path. */
  function sourceName():String {
    final file = path;
    if (file != null) return std.fs.Path.of(file).name();
    final part = partDocument;
    return part == null ? "the document's HXON file" : 'the .part.hxon file of "${part.part.header.labels[0]}"';
  }

  /** Why a dimension with an expression cannot be typed over, and where to change it. */
  public function drivenDimensionProblem():String
    return 'An expression drives this dimension. Edit it in ${sourceName()}';

  public function sketchDimensionValue(sketchId:String, constraintId:String, text:String,
      expectedRevision:Int):Result<Value, String> {
    final edit = try sketchDimensionEdit(sketchId, constraintId, text, expectedRevision);
    return Ok(edit.value);
  }

  public function sketchDimensionEdit(sketchId:String, constraintId:String, text:String,
      expectedRevision:Int):Result<{
        field:String,
        value:Value
      }, String> {
    final part = partDocument;
    if (part == null) return Err("A live HXON part is required");
    if (revision != expectedRevision || isDragging) return Err("Sketch changed while editing the dimension");
    final sketch = sceneNode(sketchId);
    final target = sceneNode(constraintId);
    if (sketch == null || sketch.kind != "constrained" || target == null || target.parentId != sketchId)
      return Err("Unknown sketch dimension");
    final field = materia.cad.parametric.HxonSketch.dimensionField(target.kind);
    if (field == null) return Err("Unknown sketch dimension");
    if (isReferenceDimension(constraintId)) return Err("Reference dimensions are measured");
    final row = inspectorRow(constraintId, field);
    if (row == null || !row.isEditableLiteral) return Err(drivenDimensionProblem());
    final input = DimensionInput.parse(text, field == "angle" ? ParameterKind.Angle : ParameterKind.Length,
      part.part.length_unit);
    if (input.error != null) return Err(input.error);
    if (input.name != null || input.expression != null)
      return Err('Enter a number here. Named dimensions and expressions are written in ${sourceName()}');
    if (field == "angle") return Ok({field: field, value: std.expression.Units.angle(input.canonical)});
    if (materia.cad.sketch.SketchConstraint.mustBePositive(target.kind) && input.canonical <= 0)
      return Err("A driving length must be positive");
    return Ok({field: field, value: std.expression.Units.lengthMm(input.canonical)});
  }

  /** Losslessly edit a literal field via `Binding.edit`, preserving comments, formatting, and formulas. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.editField(blockId, fieldName, value);
    };
  }

  /** Losslessly insert an unset optional field or replace a field's expression via `Document.setField`. */
  public function setFieldExpression(blockId:String,
      fieldName:String,
      exprText:String,
      ?replace:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.setFieldExpression(blockId, fieldName, exprText, replace);
    };
  }

  /** Losslessly remove an optional field assignment via `Document.removeField`. */
  public function removeField(blockId:String, fieldName:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.removeField(blockId, fieldName);
    };
  }

  /** Rename a block's primary label atomically via `StructureTransaction.Rename`, rewriting all references. */
  public function renameBlock(blockId:String, newLabel:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.renameBlock(blockId, newLabel);
    };
  }

  /** Reparent a block atomically via `StructureTransaction.Move`, preserving `#id`, comments, and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.moveBlock(blockId, targetParentId);
    };
  }

  /** Delete an unreferenced block atomically via `StructureTransaction.Delete`. */
  public function deleteBlock(blockId:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.deleteBlock(blockId);
    };
  }

  /** Insert a new child block fragment into `parentBlockId` atomically via `StructureTransaction.Insert`. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.insertBlock(parentBlockId, blockSource);
    };
  }

  /** Undo the most recent committed edit, restoring exact HXON source, bindings, and live compiled model. */
  public function undo():Result<Bool, String> {
    return switch backend {
      case Part(s, _): s.undo();
    };
  }

  /** Redo the most recently undone edit, restoring exact HXON source, bindings, and live compiled model. */
  public function redo():Result<Bool, String> {
    return switch backend {
      case Part(s, _): s.redo();
    };
  }

  /** Release underlying native OCCT/BIM resources (idempotent). */
  public function dispose():Void {
    switch backend {
      case Part(s, _): s.dispose();
    }
  }

  static function detectKind(source:String, ?path:String):Result<HxonDocumentKind, String> {
    if (path != null) {
      final lower = path.toLowerCase();
      if (lower.endsWith(".part.hxon")) return Ok(HxonDocumentKind.Part);
      if (lower.endsWith(".assembly.hxon")) {
        return Err("Assembly documents open via BlueprintAssemblySession, not HxonDocumentSession");
      }
    }
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    if (doc.roots.length != 1) {
      return Err('Expected a single root HXON block, found ${doc.roots.length}');
    }
    return switch doc.roots[0].kind {
      case "part": Ok(HxonDocumentKind.Part);
      case other: Err('Unsupported HXON root block kind "$other"');
    };
  }
}
