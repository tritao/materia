package app;

import bimkit.BimHxdDocument;
import bimkit.BimHxdSchema.HxdFacility;
import cadkit.parametric.DocumentHxd;
import cadkit.parametric.DocumentHxdSchema.HxdPart;
import cadkit.parametric.ParameterKind;
import cadkit.sketch.edit.DimensionInput;
import materia.hxd.AssemblyHxd;
import materia.hxd.AssemblyHxdSchema.HxdAssembly;
import std.document.Document;
import std.expression.Value;
import std.fs.Files;
import std.schema.HxdDocument;
import std.schema.HxdSession;
import std.schema.HxdSession.HxdSessionHooks;

/** Supported Materia HXD authoring document kinds. */
enum HxdDocumentKind {
  Part;
  Assembly;
  Facility;
}

/** Hierarchical scene-tree projection of an HXD block. */
typedef HxdSceneNode = std.schema.HxdSession.HxdSceneNode;

/** Resolved driving field target for "jump to driving field" navigation in the inspector. */
typedef HxdFieldTarget = std.schema.HxdSession.HxdFieldTarget;

/** Inspector projection for one authored, defaulted, or unset optional field on an HXD block. */
typedef HxdInspectorRow = std.schema.HxdSession.HxdInspectorRow;

private class PartState implements std.Disposable {
  public var live:DocumentHxd;
  public var staged:Null<DocumentHxd> = null;

  public function new(initial:DocumentHxd) {
    this.live = initial;
  }

  public function clearStaged():Void {
    final pending = staged;
    staged = null;
    if (pending != null && pending.document != live.document) pending.close();
  }

  public function adopt(next:DocumentHxd):Void {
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
  public var live:AssemblyHxd;
  public var staged:Null<AssemblyHxd> = null;

  public function new(initial:AssemblyHxd) {
    this.live = initial;
  }
}

private class FacilityState implements std.Disposable {
  public var live:BimHxdDocument;
  public var staged:Null<BimHxdDocument> = null;

  public function new(initial:BimHxdDocument) {
    this.live = initial;
  }

  public function clearStaged():Void {
    final pending = staged;
    staged = null;
    if (pending != null && pending != live) pending.close();
  }

  public function adopt(next:BimHxdDocument):Void {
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
  Part(session:HxdSession<HxdPart>, state:PartState);
  Assembly(session:HxdSession<HxdAssembly>, state:AssemblyState);
  Facility(session:HxdSession<HxdFacility>, state:FacilityState);
}

/**
 * Unified editor session for Materia's three HXD authoring formats:
 * - `.part.hxd` (`cadkit.parametric.DocumentHxd`)
 * - `.assembly.hxd` (`materia.hxd.AssemblyHxd`)
 * - `.hxd` facility (`bimkit.BimHxdDocument`)
 *
 * Delegates scene-tree projection, formula-aware inspector rows (`drivingTargets`),
 * 60 Hz interactive drag preview, lossless field/structural editing, and immutable
 * undo/redo history to `std.schema.HxdSession<T>`, wiring each domain compiler and
 * native resource lifecycle via `HxdSessionHooks<T>`.
 */
class HxdDocumentSession implements std.Disposable {
  public static inline var DEFAULT_MAX_HISTORY:Int = HxdSession.DEFAULT_MAX_HISTORY;

  public final kind:HxdDocumentKind;
  final backend:SessionBackend;

  function new(kind:HxdDocumentKind, backend:SessionBackend) {
    this.kind = kind;
    this.backend = backend;
  }

  public var path(get, never):Null<String>;

  function get_path():Null<String> {
    return switch backend {
      case Part(s, _): s.path;
      case Assembly(s, _): s.path;
      case Facility(s, _): s.path;
    };
  }

  public var revision(get, never):Int;

  function get_revision():Int {
    return switch backend {
      case Part(s, _): s.revision;
      case Assembly(s, _): s.revision;
      case Facility(s, _): s.revision;
    };
  }

  public var isDisposed(get, never):Bool;

  function get_isDisposed():Bool {
    return switch backend {
      case Part(s, _): s.isDisposed;
      case Assembly(s, _): s.isDisposed;
      case Facility(s, _): s.isDisposed;
    };
  }

  /** Committed lossless HXD source text (remains unchanged during an uncommitted drag preview). */
  public var source(get, never):String;

  function get_source():String {
    return switch backend {
      case Part(s, _): s.source;
      case Assembly(s, _): s.source;
      case Facility(s, _): s.source;
    };
  }

  /** Live HXD source text, reflecting an active drag preview if one is in progress. */
  public var previewSource(get, never):String;

  function get_previewSource():String {
    return switch backend {
      case Part(s, _): s.previewSource;
      case Assembly(s, _): s.previewSource;
      case Facility(s, _): s.previewSource;
    };
  }

  /** Whether the committed HXD source differs from the last opened or saved snapshot. */
  public var dirty(get, never):Bool;

  function get_dirty():Bool {
    return switch backend {
      case Part(s, _): s.dirty;
      case Assembly(s, _): s.dirty;
      case Facility(s, _): s.dirty;
    };
  }

  /** Whether an interactive 60 Hz drag preview is currently active. */
  public var isDragging(get, never):Bool;

  function get_isDragging():Bool {
    return switch backend {
      case Part(s, _): s.isDragging;
      case Assembly(s, _): s.isDragging;
      case Facility(s, _): s.isDragging;
    };
  }

  public var canUndo(get, never):Bool;

  function get_canUndo():Bool {
    return switch backend {
      case Part(s, _): s.canUndo;
      case Assembly(s, _): s.canUndo;
      case Facility(s, _): s.canUndo;
    };
  }

  public var canRedo(get, never):Bool;

  function get_canRedo():Bool {
    return switch backend {
      case Part(s, _): s.canRedo;
      case Assembly(s, _): s.canRedo;
      case Facility(s, _): s.canRedo;
    };
  }

  public var undoCount(get, never):Int;

  function get_undoCount():Int {
    return switch backend {
      case Part(s, _): s.undoCount;
      case Assembly(s, _): s.undoCount;
      case Facility(s, _): s.undoCount;
    };
  }

  public var redoCount(get, never):Int;

  function get_redoCount():Int {
    return switch backend {
      case Part(s, _): s.redoCount;
      case Assembly(s, _): s.redoCount;
      case Facility(s, _): s.redoCount;
    };
  }

  /** Live `.part.hxd` backend (preview during drag, committed otherwise), or `null` for non-part sessions. */
  @:borrowed public var partDocument(get, never):Null<DocumentHxd>;

  function get_partDocument():Null<DocumentHxd> {
    if (isDisposed) return null;
    return switch backend {
      case Part(_, state): state.live;
      default: null;
    };
  }

  /** Live `.assembly.hxd` backend (preview during drag, committed otherwise), or `null` for non-assembly sessions. */
  public var assemblyDocument(get, never):Null<AssemblyHxd>;

  function get_assemblyDocument():Null<AssemblyHxd> {
    if (isDisposed) return null;
    return switch backend {
      case Assembly(_, state): state.live;
      default: null;
    };
  }

  /** Live BIM facility `.hxd` backend (preview during drag, committed otherwise), or `null` for non-facility sessions. */
  public var facilityDocument(get, never):Null<BimHxdDocument>;

  function get_facilityDocument():Null<BimHxdDocument> {
    if (isDisposed) return null;
    return switch backend {
      case Facility(_, state): state.live;
      default: null;
    };
  }

  /** Open a `.part.hxd` parametric CAD document from source text. */
  public static function openPart(source:String, ?path:String,
      ?onFailure:String->Void):Result<HxdDocumentSession, String> {
    final initial = try DocumentHxd.parse(source, onFailure:);
    return Ok(adoptPart(initial, path));
  }

  @:allow(app.HxdPartProject)
  static function adoptPart(initial:DocumentHxd, ?path:String):HxdDocumentSession {
    final state = new PartState(initial);
    final hooks:HxdSessionHooks<HxdPart> = {onEditField: (current: HxdDocument<HxdPart>, blockId: String,
      fieldName: String, value: Value) -> {
        final updated = try state.live.editField(blockId, fieldName, value);
        if (updated.source == current.source) {
          state.clearStaged();
          state.adopt(updated);
          return Ok(updated.hxd);
        }
        state.clearStaged();
        state.staged = updated;
        return Ok(updated.hxd);
      },
        onValidate: (_: HxdDocument<HxdPart>, candidate: HxdDocument<HxdPart>, _: Bool) -> {
      if (state.live.hxd == candidate) return Ok();
      final staged = state.staged;
      if (staged != null && staged.hxd == candidate) return Ok();
      state.clearStaged();
      state.staged = try DocumentHxd.fromHxdDocument(candidate);
      return Ok();
    },
      onChange: (_: HxdDocument<HxdPart>, next: HxdDocument<HxdPart>, _: Bool) -> {
      if (state.live.hxd == next) return;
      final staged = state.staged;
      if (staged != null && staged.hxd == next) {
        state.staged = null;
        state.adopt(staged);
        return;
      }
      state.clearStaged();
      switch DocumentHxd.fromHxdDocument(next) {
        case Ok(compiled): state.adopt(compiled);
        case Err(_):
      }
    },
      onDispose: (_: HxdDocument<HxdPart>) -> state.dispose()};
    final session = new HxdSession<HxdPart>(initial.hxd, path, hooks, DEFAULT_MAX_HISTORY);
    return new HxdDocumentSession(HxdDocumentKind.Part, SessionBackend.Part(session, state));
  }

  /** Open an `.assembly.hxd` kinematic assembly document from source text. */
  public static function openAssembly(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final initial = try AssemblyHxd.parse(source);
    final state = new AssemblyState(initial);
    final hooks:HxdSessionHooks<HxdAssembly> = {onValidate: (_: HxdDocument<HxdAssembly>,
      candidate: HxdDocument<HxdAssembly>, _: Bool) -> {
        if (state.live.document == candidate) return Ok();
        final staged = state.staged;
        if (staged != null && staged.document == candidate) return Ok();
        state.staged = try AssemblyHxd.fromDocument(candidate);
        return Ok();
      },
        onChange: (_: HxdDocument<HxdAssembly>, next: HxdDocument<HxdAssembly>, _: Bool) -> {
      if (state.live.document == next) return;
      final staged = state.staged;
      if (staged != null && staged.document == next) {
        state.staged = null;
        state.live = staged;
        return;
      }
      state.staged = null;
      switch AssemblyHxd.fromDocument(next) {
        case Ok(compiled): state.live = compiled;
        case Err(_):
      }
    }
    };
    final session = new HxdSession<HxdAssembly>(initial.document, path, hooks, DEFAULT_MAX_HISTORY);
    return Ok(new HxdDocumentSession(HxdDocumentKind.Assembly, SessionBackend.Assembly(session, state)));
  }

  /** Open a BIM facility `.hxd` document from source text. */
  public static function openFacility(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final initial = try BimHxdDocument.parse(source);
    final state = new FacilityState(initial);
    final hooks:HxdSessionHooks<HxdFacility> = {onValidate: (_: HxdDocument<HxdFacility>,
      candidate: HxdDocument<HxdFacility>, _: Bool) -> {
        if (state.live.hxd == candidate) return Ok();
        final staged = state.staged;
        if (staged != null && staged.hxd == candidate) return Ok();
        state.clearStaged();
        state.staged = try BimHxdDocument.fromHxdDocument(candidate);
        return Ok();
      },
        onChange: (_: HxdDocument<HxdFacility>, next: HxdDocument<HxdFacility>, _: Bool) -> {
      if (state.live.hxd == next) return;
      final staged = state.staged;
      if (staged != null && staged.hxd == next) {
        state.staged = null;
        state.adopt(staged);
        return;
      }
      state.clearStaged();
      switch BimHxdDocument.fromHxdDocument(next) {
        case Ok(compiled): state.adopt(compiled);
        case Err(_):
      }
    },
      onDispose: (_: HxdDocument<HxdFacility>) -> state.dispose()};
    final session = new HxdSession<HxdFacility>(initial.hxd, path, hooks, DEFAULT_MAX_HISTORY);
    return Ok(new HxdDocumentSession(HxdDocumentKind.Facility, SessionBackend.Facility(session, state)));
  }

  /** Open any supported HXD document from source text, dispatching by filename suffix or root block header. */
  public static function openSource(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final kind = try detectKind(source, path);
    return switch kind {
      case Part: openPart(source, path);
      case Assembly: openAssembly(source, path);
      case Facility: openFacility(source, path);
    };
  }

  /** Read and open a `.part.hxd`, `.assembly.hxd`, or facility `.hxd` file from disk. */
  public static function openPath(path:String):Result<HxdDocumentSession, String> {
    final source = switch Files.readText(path) {
      case Ok(text): text;
      case Err(error): return Err('Failed to read $path: $error');
    };
    return openSource(source, path);
  }

  /** Mark the current committed source as saved, clearing the `dirty` flag. */
  public function markSaved(?savedPath:String):Void {
    switch backend {
      case Part(s, _): s.markSaved(savedPath);
      case Assembly(s, _): s.markSaved(savedPath);
      case Facility(s, _): s.markSaved(savedPath);
    }
  }

  /** Hierarchical pre-order scene-tree projection of all blocks in the active HXD document. */
  public function sceneTree():Array<HxdSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneTree();
      case Assembly(s, _): s.sceneTree();
      case Facility(s, _): s.sceneTree();
    };
  }

  /** Look up a single scene-tree node by block `#id` or 2-segment path. */
  public function sceneNode(blockId:String):Null<HxdSceneNode> {
    return switch backend {
      case Part(s, _): s.sceneNode(blockId);
      case Assembly(s, _): s.sceneNode(blockId);
      case Facility(s, _): s.sceneNode(blockId);
    };
  }

  /** Build formula-aware inspector rows for a block, including resolved `drivingTargets`. */
  public function inspectorRows(blockId:String):Array<HxdInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRows(blockId);
      case Assembly(s, _): s.inspectorRows(blockId);
      case Facility(s, _): s.inspectorRows(blockId);
    };
  }

  /** Look up a single inspector row by block `#id` and field name. */
  public function inspectorRow(blockId:String, fieldName:String):Null<HxdInspectorRow> {
    return switch backend {
      case Part(s, _): s.inspectorRow(blockId, fieldName);
      case Assembly(s, _): s.inspectorRow(blockId, fieldName);
      case Facility(s, _): s.inspectorRow(blockId, fieldName);
    };
  }

  /** Resolve direct driving field targets for a specific block field ("jump to driving field"). */
  public function drivingTargets(blockId:String, fieldName:String):Array<HxdFieldTarget> {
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

  /** Interpret sketch input in the part's display units. Only the HXD session publishes the solve and history. */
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
    return part == null ? "the document's HXD file" : 'the .part.hxd file of "${part.part.header.labels[0]}"';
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
    if (part == null) return Err("A live HXD part is required");
    if (revision != expectedRevision || isDragging) return Err("Sketch changed while editing the dimension");
    final sketch = sceneNode(sketchId);
    final target = sceneNode(constraintId);
    if (sketch == null || sketch.kind != "constrained" || target == null || target.parentId != sketchId)
      return Err("Unknown sketch dimension");
    final field = cadkit.parametric.HxdSketch.dimensionField(target.kind);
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

  /** Undo the most recent committed edit, restoring exact HXD source, bindings, and live compiled model. */
  public function undo():Result<Bool, String> {
    return switch backend {
      case Part(s, _): s.undo();
      case Assembly(s, _): s.undo();
      case Facility(s, _): s.undo();
    };
  }

  /** Redo the most recently undone edit, restoring exact HXD source, bindings, and live compiled model. */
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

  static function detectKind(source:String, ?path:String):Result<HxdDocumentKind, String> {
    if (path != null) {
      final lower = path.toLowerCase();
      if (lower.endsWith(".part.hxd")) return Ok(HxdDocumentKind.Part);
      if (lower.endsWith(".assembly.hxd")) return Ok(HxdDocumentKind.Assembly);
    }
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    if (doc.roots.length != 1) {
      return Err('Expected a single root HXD block, found ${doc.roots.length}');
    }
    return switch doc.roots[0].kind {
      case "part": Ok(HxdDocumentKind.Part);
      case "assembly": Ok(HxdDocumentKind.Assembly);
      case "facility": Ok(HxdDocumentKind.Facility);
      case other: Err('Unsupported HXD root block kind "$other"');
    };
  }
}
