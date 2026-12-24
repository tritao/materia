package app;

import bimkit.BimHxonDocument;
import bimkit.BimHxonSchema.HxonFacility;
import cadkit.parametric.DocumentHxon;
import cadkit.parametric.DocumentHxonSchema.HxonPart;
import cadkit.parametric.ParameterKind;
import cadkit.sketch.edit.DimensionInput;
import materia.hxon.AssemblyContract;
import materia.hxon.AssemblyHxon;
import materia.hxon.AssemblyHxonSchema.HxonAssembly;
import projectkit.authoring.DocumentVariant;
import std.document.Document;
import std.expression.Value;
import std.fs.Files;
import std.schema.HxonDocument;
import std.schema.HxonSession;
import std.schema.HxonSession.HxonSessionHooks;

/** Supported Materia HXON authoring document kinds. */
enum HxonDocumentKind {
  Part;
  Assembly;
  Facility;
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

private class AssemblyState {
  public var live:AssemblyHxon;
  public var staged:Null<AssemblyHxon> = null;

  public function new(initial:AssemblyHxon) {
    this.live = initial;
  }
}

private class FacilityState implements std.Disposable {
  public var live:BimHxonDocument;
  public var staged:Null<BimHxonDocument> = null;

  public function new(initial:BimHxonDocument) {
    this.live = initial;
  }

  public function clearStaged():Void {
    final pending = staged;
    staged = null;
    if (pending != null && pending != live) pending.close();
  }

  public function adopt(next:BimHxonDocument):Void {
    final previous = live;
    live = next;
    if (previous != next) previous.close();
  }

  public function dispose():Void {
    clearStaged();
    live.close();
  }
}

private enum SessionBackend {
  Part(session:HxonSession<HxonPart>, state:PartState);
  Assembly(session:HxonSession<HxonAssembly>, state:AssemblyState);
  Facility(session:HxonSession<HxonFacility>, state:FacilityState);
}

/**
 * Unified editor session for Materia's three HXON authoring formats:
 * - `.part.hxon` (`cadkit.parametric.DocumentHxon`)
 * - `.assembly.hxon` (`materia.hxon.AssemblyHxon`)
 * - `.hxon` facility (`bimkit.BimHxonDocument`)
 *
 * Delegates scene-tree projection, formula-aware inspector rows (`drivingTargets`),
 * 60 Hz interactive drag preview, lossless field/structural editing, and immutable
 * undo/redo history to `std.schema.HxonSession<T>`, wiring each domain compiler and
 * native resource lifecycle via `HxonSessionHooks<T>`.
 */
class HxonDocumentSession implements std.Disposable {
  public static inline var DEFAULT_MAX_HISTORY:Int = HxonSession.DEFAULT_MAX_HISTORY;

  public final kind:HxonDocumentKind;
  final backend:SessionBackend;
  /** The files behind a composed document, or null for an ordinary one. */
  public private(set) var variant:Null<DocumentVariant> = null;

  function new(kind:HxonDocumentKind, backend:SessionBackend) {
    this.kind = kind;
    this.backend = backend;
  }

  public var path:Null<String> {
    get {
      return switch backend {
        case Part(s, _): s.path;
        case Assembly(s, _): s.path;
        case Facility(s, _): s.path;
      };
    }
  }

  public var revision:Int {
    get {
      return switch backend {
        case Part(s, _): s.revision;
        case Assembly(s, _): s.revision;
        case Facility(s, _): s.revision;
      };
    }
  }

  public var isDisposed:Bool {
    get {
      return switch backend {
        case Part(s, _): s.isDisposed;
        case Assembly(s, _): s.isDisposed;
        case Facility(s, _): s.isDisposed;
      };
    }
  }

  /** Committed lossless HXON source text (remains unchanged during an uncommitted drag preview). */
  public var source:String {
    get {
      return switch backend {
        case Part(s, _): s.source;
        case Assembly(s, _): s.source;
        case Facility(s, _): s.source;
      };
    }
  }

  /** Live HXON source text, reflecting an active drag preview if one is in progress. */
  public var previewSource:String {
    get {
      return switch backend {
        case Part(s, _): s.previewSource;
        case Assembly(s, _): s.previewSource;
        case Facility(s, _): s.previewSource;
      };
    }
  }

  /** Whether the committed HXON source differs from the last opened or saved snapshot. */
  public var dirty:Bool {
    get {
      return switch backend {
        case Part(s, _): s.dirty;
        case Assembly(s, _): s.dirty;
        case Facility(s, _): s.dirty;
      };
    }
  }

  /** Whether an interactive 60 Hz drag preview is currently active. */
  public var isDragging:Bool {
    get {
      return switch backend {
        case Part(s, _): s.isDragging;
        case Assembly(s, _): s.isDragging;
        case Facility(s, _): s.isDragging;
      };
    }
  }

  public var canUndo:Bool {
    get {
      return switch backend {
        case Part(s, _): s.canUndo;
        case Assembly(s, _): s.canUndo;
        case Facility(s, _): s.canUndo;
      };
    }
  }

  public var canRedo:Bool {
    get {
      return switch backend {
        case Part(s, _): s.canRedo;
        case Assembly(s, _): s.canRedo;
        case Facility(s, _): s.canRedo;
      };
    }
  }

  public var undoCount:Int {
    get {
      return switch backend {
        case Part(s, _): s.undoCount;
        case Assembly(s, _): s.undoCount;
        case Facility(s, _): s.undoCount;
      };
    }
  }

  public var redoCount:Int {
    get {
      return switch backend {
        case Part(s, _): s.redoCount;
        case Assembly(s, _): s.redoCount;
        case Facility(s, _): s.redoCount;
      };
    }
  }

  /** Live `.part.hxon` backend (preview during drag, committed otherwise), or `null` for non-part sessions. */
  @:borrowed public var partDocument:Null<DocumentHxon> {
    get {
      if (isDisposed) return null;
      return switch backend {
        case Part(_, state): state.live;
        default: null;
      };
    }
  }

  /** Live `.assembly.hxon` backend (preview during drag, committed otherwise), or `null` for non-assembly sessions. */
  public var assemblyDocument:Null<AssemblyHxon> {
    get {
      if (isDisposed) return null;
      return switch backend {
        case Assembly(_, state): state.live;
        default: null;
      };
    }
  }

  /** Live BIM facility `.hxon` backend (preview during drag, committed otherwise), or `null` for non-facility sessions. */
  public var facilityDocument:Null<BimHxonDocument> {
    get {
      if (isDisposed) return null;
      return switch backend {
        case Facility(_, state): state.live;
        default: null;
      };
    }
  }

  /** Open a `.part.hxon` parametric CAD document from source text. */
  public static function openPart(source:String, ?path:String,
      ?onFailure:String->Void):Result<HxonDocumentSession, String> {
    final initial = try DocumentHxon.parse(source, onFailure:);
    return Ok(adoptPart(initial, path));
  }

  @:allow(app.HxonPartProject)
  static function adoptPart(initial:DocumentHxon, ?path:String):HxonDocumentSession {
    final state = new PartState(initial);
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
      state.staged = try DocumentHxon.fromHxonDocument(candidate);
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
      if (DocumentHxon.fromHxonDocument(next) is Ok(compiled)) {
        state.adopt(compiled);
      }
    },
      onDispose: (_: HxonDocument<HxonPart>) -> state.dispose()};
    final session = new HxonSession<HxonPart>(initial.hxon, path, hooks, DEFAULT_MAX_HISTORY);
    return new HxonDocumentSession(HxonDocumentKind.Part, SessionBackend.Part(session, state));
  }

  /** Open an `.assembly.hxon` kinematic assembly document from source text. */
  public static function openAssembly(source:String, ?path:String):Result<HxonDocumentSession, String> {
    // Both contracts use `.assembly.hxon`, so decide from the content before compiling.
    final parsed = switch Document.parse(source) {
      case Ok(value): value;
      case Err(problem): return Err(problem.describe(source));
    };
    switch try AssemblyContract.resolve(parsed) {
      case Structural:
      case Recipe: return Err("This is a recipe assembly. Open it through its project, not the structural editor.");
    }
    final initial = try AssemblyHxon.parse(source);
    final state = new AssemblyState(initial);
    final hooks:HxonSessionHooks<HxonAssembly> = {onValidate: (_: HxonDocument<HxonAssembly>,
      candidate: HxonDocument<HxonAssembly>, _: Bool) -> {
        if (state.live.document == candidate) return Ok();
        final staged = state.staged;
        if (staged != null && staged.document == candidate) return Ok();
        state.staged = try AssemblyHxon.fromDocument(candidate);
        return Ok();
      },
        onChange: (_: HxonDocument<HxonAssembly>, next: HxonDocument<HxonAssembly>, _: Bool) -> {
      if (state.live.document == next) return;
      final staged = state.staged;
      if (staged != null && staged.document == next) {
        state.staged = null;
        state.live = staged;
        return;
      }
      state.staged = null;
      if (AssemblyHxon.fromDocument(next) is Ok(compiled)) {
        state.live = compiled;
      }
    }
    };
    final session = new HxonSession<HxonAssembly>(initial.document, path, hooks, DEFAULT_MAX_HISTORY);
    return Ok(new HxonDocumentSession(HxonDocumentKind.Assembly, SessionBackend.Assembly(session, state)));
  }

  /** Open a BIM facility `.hxon` document from source text. */
  public static function openFacility(source:String, ?path:String):Result<HxonDocumentSession, String> {
    final initial = try BimHxonDocument.parse(source);
    final state = new FacilityState(initial);
    final hooks:HxonSessionHooks<HxonFacility> = {onValidate: (_: HxonDocument<HxonFacility>,
      candidate: HxonDocument<HxonFacility>, _: Bool) -> {
        if (state.live.hxon == candidate) return Ok();
        final staged = state.staged;
        if (staged != null && staged.hxon == candidate) return Ok();
        state.clearStaged();
        state.staged = try BimHxonDocument.fromHxonDocument(candidate);
        return Ok();
      },
        onChange: (_: HxonDocument<HxonFacility>, next: HxonDocument<HxonFacility>, _: Bool) -> {
      if (state.live.hxon == next) return;
      final staged = state.staged;
      if (staged != null && staged.hxon == next) {
        state.staged = null;
        state.adopt(staged);
        return;
      }
      state.clearStaged();
      if (BimHxonDocument.fromHxonDocument(next) is Ok(compiled)) {
        state.adopt(compiled);
      }
    },
      onDispose: (_: HxonDocument<HxonFacility>) -> state.dispose()};
    final session = new HxonSession<HxonFacility>(initial.hxon, path, hooks, DEFAULT_MAX_HISTORY);
    return Ok(new HxonDocumentSession(HxonDocumentKind.Facility, SessionBackend.Facility(session, state)));
  }

  /** Open any supported HXON document from source text, dispatching by filename suffix or root block header. */
  public static function openSource(source:String, ?path:String):Result<HxonDocumentSession, String> {
    final kind = try detectKind(source, path);
    return switch kind {
      case Part: openPart(source, path);
      case Assembly: openAssembly(source, path);
      case Facility: openFacility(source, path);
    };
  }

  /** Read and open a `.part.hxon`, `.assembly.hxon`, or facility `.hxon` file from disk. */
  public static function openPath(path:String):Result<HxonDocumentSession, String> {
    final layers = try DocumentVariant.load(path,
      file -> Files.readText(file).mapErr(error -> 'Failed to read $file: $error'));
    if (layers == null) return openSource(try Files.readText(path).mapErr(error -> 'Failed to read $path: $error'),
      path);
    final session = try openSource(layers.source, path).mapErr(layers.explain);
    session.variant = layers;
    return Ok(session);
  }

  /** Writes the document to its file and marks it saved. An edited variant changes only its own file. */
  public function save():Result<Void, String> {
    final file = path;
    if (file == null) return Err("Choose a filename for this document");
    final layers = variant, next = layers == null ? null : try layers.revise(source);
    try Files.writeAtomicText(file, next == null ? source : next.active.document.source)
      .mapErr(error -> 'Could not write $file: ${error.describe()}');
    variant = next;
    markSaved();
    return Ok();
  }

  /** Mark the current committed source as saved, clearing the `dirty` flag. */
  public function markSaved(?savedPath:String):Void {
    switch backend {
      case Part(s, _): s.markSaved(savedPath);
      case Assembly(s, _): s.markSaved(savedPath);
      case Facility(s, _): s.markSaved(savedPath);
    }
  }

  /** Hierarchical pre-order scene-tree projection of all blocks in the active HXON document. */
  public function sceneTree():Array<HxonSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneTree();
      case Assembly(s, _): s.sceneTree();
      case Facility(s, _): s.sceneTree();
    };
  }

  /** Look up a single scene-tree node by block `#id` or 2-segment path. */
  public function sceneNode(blockId:String):Null<HxonSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneNode(blockId);
      case Assembly(s, _): s.sceneNode(blockId);
      case Facility(s, _): s.sceneNode(blockId);
    };
  }

  /** Build formula-aware inspector rows for a block, including resolved `drivingTargets`. */
  public function inspectorRows(blockId:String):Array<HxonInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRows(blockId);
      case Assembly(s, _): s.inspectorRows(blockId);
      case Facility(s, _): s.inspectorRows(blockId);
    };
  }

  /** Look up a single inspector row by block `#id` and field name. */
  public function inspectorRow(blockId:String, fieldName:String):Null<HxonInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRow(blockId, fieldName);
      case Assembly(s, _): s.inspectorRow(blockId, fieldName);
      case Facility(s, _): s.inspectorRow(blockId, fieldName);
    };
  }

  /** Resolve direct driving field targets for a specific block field ("jump to driving field"). */
  public function drivingTargets(blockId:String, fieldName:String):Array<HxonFieldTarget> {
    return switch backend {
      case Part(s, _): s.drivingTargets(blockId, fieldName);
      case Assembly(s, _): s.drivingTargets(blockId, fieldName);
      case Facility(s, _): s.drivingTargets(blockId, fieldName);
    };
  }

  /** Begin a 60 Hz interactive drag preview on an editable literal field. */
  public function beginDrag(blockId:String, fieldName:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.beginDrag(blockId, fieldName);
      case Assembly(s, _): s.beginDrag(blockId, fieldName);
      case Facility(s, _): s.beginDrag(blockId, fieldName);
    };
  }

  /** Advance the active drag preview to `value` without modifying committed `source` or undo history. */
  public function updateDrag(value:Value):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.updateDrag(value);
      case Assembly(s, _): s.updateDrag(value);
      case Facility(s, _): s.updateDrag(value);
    };
  }

  /** Commit the active drag preview to `source` via a single lossless edit and push ONE undo entry. */
  public function commitDrag():Result<Void, String> {
    return switch backend {
      case Part(s, _): s.commitDrag();
      case Assembly(s, _): s.commitDrag();
      case Facility(s, _): s.commitDrag();
    };
  }

  /** Cancel the active drag preview and restore the exact pre-drag source and live geometry/state. */
  public function cancelDrag():Result<Void, String> {
    return switch backend {
      case Part(s, _): s.cancelDrag();
      case Assembly(s, _): s.cancelDrag();
      case Facility(s, _): s.cancelDrag();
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
    final field = cadkit.parametric.HxonSketch.dimensionField(target.kind);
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
    if (cadkit.sketch.SketchConstraint.mustBePositive(target.kind) && input.canonical <= 0)
      return Err("A driving length must be positive");
    return Ok({field: field, value: std.expression.Units.lengthMm(input.canonical)});
  }

  /** Losslessly edit a literal field via `Binding.edit`, preserving comments, formatting, and formulas. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.editField(blockId, fieldName, value);
      case Assembly(s, _): s.editField(blockId, fieldName, value);
      case Facility(s, _): s.editField(blockId, fieldName, value);
    };
  }

  /** Losslessly insert an unset optional field or replace a field's expression via `Document.setField`. */
  public function setFieldExpression(blockId:String,
      fieldName:String,
      exprText:String,
      ?replace:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.setFieldExpression(blockId, fieldName, exprText, replace);
      case Assembly(s, _): s.setFieldExpression(blockId, fieldName, exprText, replace);
      case Facility(s, _): s.setFieldExpression(blockId, fieldName, exprText, replace);
    };
  }

  /** Losslessly remove an optional field assignment via `Document.removeField`. */
  public function removeField(blockId:String, fieldName:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.removeField(blockId, fieldName);
      case Assembly(s, _): s.removeField(blockId, fieldName);
      case Facility(s, _): s.removeField(blockId, fieldName);
    };
  }

  /** Rename a block's primary label atomically via `StructureTransaction.Rename`, rewriting all references. */
  public function renameBlock(blockId:String, newLabel:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.renameBlock(blockId, newLabel);
      case Assembly(s, _): s.renameBlock(blockId, newLabel);
      case Facility(s, _): s.renameBlock(blockId, newLabel);
    };
  }

  /** Reparent a block atomically via `StructureTransaction.Move`, preserving `#id`, comments, and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.moveBlock(blockId, targetParentId);
      case Assembly(s, _): s.moveBlock(blockId, targetParentId);
      case Facility(s, _): s.moveBlock(blockId, targetParentId);
    };
  }

  /** Delete an unreferenced block atomically via `StructureTransaction.Delete`. */
  public function deleteBlock(blockId:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.deleteBlock(blockId);
      case Assembly(s, _): s.deleteBlock(blockId);
      case Facility(s, _): s.deleteBlock(blockId);
    };
  }

  /** Insert a new child block fragment into `parentBlockId` atomically via `StructureTransaction.Insert`. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<Void, String> {
    return switch backend {
      case Part(s, _): s.insertBlock(parentBlockId, blockSource);
      case Assembly(s, _): s.insertBlock(parentBlockId, blockSource);
      case Facility(s, _): s.insertBlock(parentBlockId, blockSource);
    };
  }

  /** Undo the most recent committed edit, restoring exact HXON source, bindings, and live compiled model. */
  public function undo():Result<Bool, String> {
    return switch backend {
      case Part(s, _): s.undo();
      case Assembly(s, _): s.undo();
      case Facility(s, _): s.undo();
    };
  }

  /** Redo the most recently undone edit, restoring exact HXON source, bindings, and live compiled model. */
  public function redo():Result<Bool, String> {
    return switch backend {
      case Part(s, _): s.redo();
      case Assembly(s, _): s.redo();
      case Facility(s, _): s.redo();
    };
  }

  /** Release underlying native OCCT/BIM resources (idempotent). */
  public function dispose():Void {
    switch backend {
      case Part(s, _): s.dispose();
      case Assembly(s, _): s.dispose();
      case Facility(s, _): s.dispose();
    }
  }

  static function detectKind(source:String, ?path:String):Result<HxonDocumentKind, String> {
    if (path != null) {
      final lower = path.toLowerCase();
      if (lower.endsWith(".part.hxon")) return Ok(HxonDocumentKind.Part);
      if (lower.endsWith(".assembly.hxon")) return Ok(HxonDocumentKind.Assembly);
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
      case "assembly": Ok(HxonDocumentKind.Assembly);
      case "facility": Ok(HxonDocumentKind.Facility);
      case other: Err('Unsupported HXON root block kind "$other"');
    };
  }
}
