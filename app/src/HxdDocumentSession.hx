package app;

import bimkit.BimHxdDocument;
import bimkit.BimHxdSchema;
import cadkit.parametric.DocumentHxd;
import cadkit.parametric.DocumentHxdSchema;
import materia.hxd.AssemblyHxd;
import materia.hxd.AssemblyHxdSchema;
import materia.hxd.MateriaUnits;
import std.Comparison;
import std.bytes.Bytes;
import std.document.Block;
import std.document.Document;
import std.document.StructureEdit;
import std.expression.Context;
import std.expression.Evaluator;
import std.expression.Expression;
import std.expression.Value;
import std.fs.Files;
import std.schema.Schema;

/** Supported Materia HXD authoring document kinds. */
enum HxdDocumentKind {
  Part;
  Assembly;
  Facility;
}

/** Hierarchical scene-tree projection of an HXD block. */
typedef HxdSceneNode = {
  final id:String;
  final kind:String;
  final label:String;
  final parentId:Null<String>;
  final path:String;
  final depth:Int;
  final childIds:Array<String>;
  final hasExplicitId:Bool;
}

/** Resolved driving field target for "jump to driving field" navigation in the inspector. */
typedef HxdFieldTarget = {
  final key:String;
  final blockId:String;
  final blockKind:String;
  final blockLabel:String;
  final blockPath:String;
  final fieldName:String;
}

/** Inspector projection for one authored, defaulted, or unset optional field on an HXD block. */
typedef HxdInspectorRow = {
  final blockId:String;
  final fieldName:String;
  final schemaType:String;
  final required:Bool;
  final displayValue:String;
  final rawExpression:Null<String>;
  final evaluatedValue:Null<Value>;
  final unitSuffix:Null<String>;
  final isFormula:Bool;
  final isSet:Bool;
  final isEditableLiteral:Bool;
  final drivingTargets:Array<HxdFieldTarget>;
}

private enum HxdBackend {
  Part(doc:DocumentHxd);
  Assembly(doc:AssemblyHxd);
  Facility(doc:BimHxdDocument);
}

private typedef LiteralEditMeta = {
  final blockId:String;
  final fieldName:String;
  final beforeValue:Value;
  final afterValue:Value;
}

private typedef HistorySnapshot = {
  final source:String;
  final description:String;
  final literalEdit:Null<LiteralEditMeta>;
  final assemblySnapshot:Null<AssemblyHxd>;
}

private typedef ActiveDrag = {
  final blockId:String;
  final fieldName:String;
  final preDragSource:String;
  final preDragValue:Value;
  final preDragBackend:HxdBackend;
  var hasPreviewUpdate:Bool;
  var lastPreviewValue:Null<Value>;
}

/**
 * Unified editor session for Materia's three HXD authoring formats:
 * - `.part.hxd` (`cadkit.parametric.DocumentHxd`)
 * - `.assembly.hxd` (`materia.hxd.AssemblyHxd`)
 * - `.hxd` facility (`bimkit.BimHxdDocument`)
 *
 * Provides scene-tree projection, formula-aware inspector rows with "jump to driving field"
 * resolution, 60 Hz interactive drag preview with single lossless commit on release,
 * `Document.setField` optional field authoring, `StructureTransaction` rename/move/delete/insert,
 * immutable undo/redo snapshots, and deterministic native resource disposal.
 */
class HxdDocumentSession {
  public static inline var DEFAULT_MAX_HISTORY:Int = 256;

  public final kind:HxdDocumentKind;
  public var path(default, null):Null<String>;
  public var revision(default, null):Int = 0;
  public var isDisposed(default, null):Bool = false;

  final schema:Schema;
  final context:Context;
  final maxHistory:Int;
  var committedBackend:HxdBackend;
  var previewBackend:Null<HxdBackend> = null;
  var activeDrag:Null<ActiveDrag> = null;
  var savedSource:String;
  final undoStack:Array<HistorySnapshot> = [];
  final redoStack:Array<HistorySnapshot> = [];

  function new(kind:HxdDocumentKind,
      backend:HxdBackend,
      schema:Schema,
      context:Context,
      ?path:String,
      maxHistory:Int = DEFAULT_MAX_HISTORY) {
    this.kind = kind;
    this.committedBackend = backend;
    this.schema = schema;
    this.context = context;
    this.path = path;
    this.maxHistory = maxHistory > 0 ? maxHistory : DEFAULT_MAX_HISTORY;
    this.savedSource = sourceOf(backend);
  }

  /** Committed lossless HXD source text (remains unchanged during an uncommitted drag preview). */
  public var source(get, never):String;

  function get_source():String return sourceOf(committedBackend);

  /** Live HXD source text, reflecting an active drag preview if one is in progress. */
  public var previewSource(get, never):String;

  function get_previewSource():String return sourceOf(activeBackend());

  /** Whether the committed HXD source differs from the last opened or saved snapshot. */
  public var dirty(get, never):Bool;

  function get_dirty():Bool return source != savedSource;

  /** Whether an interactive 60 Hz drag preview is currently active. */
  public var isDragging(get, never):Bool;

  function get_isDragging():Bool return activeDrag != null;

  public var canUndo(get, never):Bool;

  function get_canUndo():Bool return !isDisposed && activeDrag == null && undoStack.length > 0;

  public var canRedo(get, never):Bool;

  function get_canRedo():Bool return !isDisposed && activeDrag == null && redoStack.length > 0;

  public var undoCount(get, never):Int;

  function get_undoCount():Int return undoStack.length;

  public var redoCount(get, never):Int;

  function get_redoCount():Int return redoStack.length;

  /** Live `.part.hxd` backend (preview during drag, committed otherwise), or `null` for non-part sessions. */
  public var partDocument(get, never):Null<DocumentHxd>;

  function get_partDocument():Null<DocumentHxd> {
    if (isDisposed) return null;
    return switch activeBackend() {
      case Part(doc): doc;
      default: null;
    };
  }

  /** Live `.assembly.hxd` backend (preview during drag, committed otherwise), or `null` for non-assembly sessions. */
  public var assemblyDocument(get, never):Null<AssemblyHxd>;

  function get_assemblyDocument():Null<AssemblyHxd> {
    if (isDisposed) return null;
    return switch activeBackend() {
      case Assembly(doc): doc;
      default: null;
    };
  }

  /** Live BIM facility `.hxd` backend (preview during drag, committed otherwise), or `null` for non-facility sessions. */
  public var facilityDocument(get, never):Null<BimHxdDocument>;

  function get_facilityDocument():Null<BimHxdDocument> {
    if (isDisposed) return null;
    return switch activeBackend() {
      case Facility(doc): doc;
      default: null;
    };
  }

  /** Open a `.part.hxd` parametric CAD document from source text. */
  public static function openPart(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final schema = try DocumentHxdSchema.load();
    final context = MateriaUnits.cadContext();
    final doc = try DocumentHxd.parse(source, schema, context);
    return Ok(new HxdDocumentSession(HxdDocumentKind.Part, HxdBackend.Part(doc), schema, context, path));
  }

  /** Open an `.assembly.hxd` kinematic assembly document from source text. */
  public static function openAssembly(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final schema = try AssemblyHxdSchema.load();
    final context = MateriaUnits.cadContext();
    final doc = try AssemblyHxd.parse(source, schema, context);
    return Ok(new HxdDocumentSession(HxdDocumentKind.Assembly, HxdBackend.Assembly(doc), schema, context, path));
  }

  /** Open a BIM facility `.hxd` document from source text. */
  public static function openFacility(source:String, ?path:String):Result<HxdDocumentSession, String> {
    final schema = try BimHxdSchema.load();
    final context = MateriaUnits.cadContext();
    final doc = try BimHxdDocument.parse(source, schema, context);
    return Ok(new HxdDocumentSession(HxdDocumentKind.Facility, HxdBackend.Facility(doc), schema, context, path));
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
    if (savedPath != null) path = savedPath;
    savedSource = source;
  }

  /** Hierarchical pre-order scene-tree projection of all blocks in the active HXD document. */
  public function sceneTree():Array<HxdSceneNode> {
    if (isDisposed) return [];
    final doc = documentOf(activeBackend());
    final nodes:Array<HxdSceneNode> = [];
    for (root in doc.roots) collectSceneNodes(root, null, 0, nodes);
    return nodes;
  }

  /** Look up a single scene-tree node by block `#id` or 2-segment path. */
  public function sceneNode(blockId:String):Null<HxdSceneNode> {
    for (node in sceneTree()) {
      if (node.id == blockId || node.path == blockId) return node;
    }
    return null;
  }

  /**
   * Build inspector rows for a block, ordered with explicitly authored fields first (in source order)
   * followed by defaulted and unset optional schema fields (sorted alphabetically).
   *
   * Formula rows expose `isFormula = true`, `isEditableLiteral = false`, and resolved `drivingTargets`
   * via `binding.model.dependencies(key)` + `binding.owner(depKey)` for "jump to driving field".
   */
  public function inspectorRows(blockId:String):Array<HxdInspectorRow> {
    if (isDisposed) return [];
    final backend = activeBackend();
    final doc = documentOf(backend);
    final block = findBlock(doc, blockId);
    if (block == null) return [];
    final model = evaluatorOf(backend);
    final blockPath = MateriaUnits.blockPath(block);
    final resolvedBlockId = blockIdOf(block);
    final rule = schema.rule(block.kind);
    final sourceBytes = Bytes.ofString(doc.source);

    final rows:Array<HxdInspectorRow> = [];
    final seen = new Map<String, Bool>();

    for (field in block.fields) {
      seen.set(field.name, true);
      final fieldRule = rule == null ? null : rule.fields.get(field.name);
      final key = blockPath + "." + field.name;
      final raw = sourceBytes.getString(field.start, field.end - field.start);
      final evalVal = resolveOptionalValue(model, key);
      final suffix = literalUnitSuffix(field.expression);
      rows.push({
        blockId: resolvedBlockId,
        fieldName: field.name,
        schemaType: fieldRule == null ? "Any" : fieldRule.type,
        required: fieldRule == null ? false : fieldRule.required,
        displayValue: formatDisplayValue(evalVal, suffix, context),
        rawExpression: raw,
        evaluatedValue: evalVal,
        unitSuffix: suffix,
        isFormula: isFormulaExpression(field.expression),
        isSet: true,
        isEditableLiteral: isEditableLiteralExpression(field.expression),
        drivingTargets: resolveDrivingTargets(backend, model, key)
      });
    }

    if (rule != null) {
      final remaining:Array<String> = [];
      for (fieldName in rule.fields.keys()) {
        if (!seen.exists(fieldName)) remaining.push(fieldName);
      }
      remaining.sort((a, b) -> Comparison.compare(a, b));
      for (fieldName in remaining) {
        final fieldRule = rule.fields.get(fieldName);
        if (fieldRule == null) continue;
        final key = blockPath + "." + fieldName;
        final evalVal = resolveOptionalValue(model, key);
        final fallback = fieldRule.fallback;
        final suffix = fallback == null ? null : literalUnitSuffix(fallback);
        rows.push({
          blockId: resolvedBlockId,
          fieldName: fieldName,
          schemaType: fieldRule.type,
          required: fieldRule.required,
          displayValue: formatDisplayValue(evalVal, suffix, context),
          rawExpression: null,
          evaluatedValue: evalVal,
          unitSuffix: suffix,
          isFormula: fallback == null ? false : isFormulaExpression(fallback),
          isSet: false,
          isEditableLiteral: false,
          drivingTargets: resolveDrivingTargets(backend, model, key)
        });
      }
    }

    return rows;
  }

  /** Look up a single inspector row by block `#id` and field name. */
  public function inspectorRow(blockId:String, fieldName:String):Null<HxdInspectorRow> {
    for (row in inspectorRows(blockId)) {
      if (row.fieldName == fieldName) return row;
    }
    return null;
  }

  /** Resolve direct driving field targets for a specific block field ("jump to driving field"). */
  public function drivingTargets(blockId:String, fieldName:String):Array<HxdFieldTarget> {
    final row = inspectorRow(blockId, fieldName);
    return row == null ? [] : row.drivingTargets;
  }

  /**
   * Begin a 60 Hz interactive drag preview on an editable literal field.
   *
   * Rejects formula fields cleanly so callers can jump to a driving field instead.
   * Does not modify committed `source` or push onto undo history until `commitDrag()`.
   */
  public function beginDrag(blockId:String, fieldName:String):Result<Void, String> {
    if (isDisposed) return Err("HXD document session has been disposed");
    if (activeDrag != null) return Err("An interactive drag is already in progress");
    final doc = documentOf(committedBackend);
    final block = doc.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final field = block.field(fieldName);
    if (field == null) return Err('Missing field $fieldName on block #$blockId');
    if (!isEditableLiteralExpression(field.expression)) {
      return Err('Field $fieldName on block #$blockId is a formula or non-scalar expression; edit its driving field instead');
    }
    final key = MateriaUnits.blockPath(block) + "." + fieldName;
    final currentValue = switch evaluatorOf(committedBackend).resolve(key) {
      case Ok(v): v;
      case Err(e): return Err(e);
    };
    activeDrag = {
      blockId: blockId,
      fieldName: fieldName,
      preDragSource: sourceOf(committedBackend),
      preDragValue: currentValue,
      preDragBackend: committedBackend,
      hasPreviewUpdate: false,
      lastPreviewValue: null
    };
    return Ok();
  }

  /**
   * Advance the active drag preview to `value`.
   *
   * On `.part.hxd` documents, this invokes `DocumentHxd.editField` (`Binding.editProjected` +
   * dirty-only incremental OCCT recomputation) without touching committed `source` or undo history.
   */
  public function updateDrag(value:Value):Result<Void, String> {
    if (isDisposed) return Err("HXD document session has been disposed");
    final drag = activeDrag;
    if (drag == null) return Err("No active drag in progress");
    final current = activeBackend();
    final next = try editFieldOnBackend(current, drag.blockId, drag.fieldName, value);
    final previousPreview = previewBackend;
    if (previousPreview != null) {
      closeIfDistinctFrom(previousPreview, committedBackend, next);
    }
    previewBackend = next;
    drag.hasPreviewUpdate = true;
    drag.lastPreviewValue = value;
    revision++;
    return Ok();
  }

  /**
   * Commit the active drag preview to `source` via a single lossless edit and push ONE undo entry.
   *
   * If no preview value changed relative to the pre-drag source, ends the drag without adding an undo entry.
   */
  public function commitDrag():Result<Void, String> {
    if (isDisposed) return Err("HXD document session has been disposed");
    final drag = activeDrag;
    if (drag == null) return Err("No active drag in progress");
    final preview = previewBackend;
    if (!drag.hasPreviewUpdate || preview == null) {
      activeDrag = null;
      previewBackend = null;
      return Ok();
    }
    final finalSource = sourceOf(preview);
    if (finalSource == drag.preDragSource) {
      switch [committedBackend, preview] {
        case [Part(oldPart), Part(newPart)]:
          if (oldPart.document != newPart.document) oldPart.close();
          committedBackend = preview;
        case [Facility(oldFac), Facility(newFac)]:
          if (oldFac != newFac) newFac.close();
        default:
      }
      previewBackend = null;
      activeDrag = null;
      return Ok();
    }

    final finalVal = drag.lastPreviewValue;
    pushUndo({
      source: drag.preDragSource,
      description: 'Drag #${drag.blockId}.${drag.fieldName}',
      literalEdit: finalVal == null ? null : {
        blockId: drag.blockId,
        fieldName: drag.fieldName,
        beforeValue: drag.preDragValue,
        afterValue: finalVal
      },
      assemblySnapshot: assemblyOf(drag.preDragBackend)
    });
    closeIfDistinct(committedBackend, preview);
    committedBackend = preview;
    previewBackend = null;
    activeDrag = null;
    revision++;
    return Ok();
  }

  /** Cancel the active drag preview and restore the exact pre-drag source and live geometry/state. */
  public function cancelDrag():Result<Void, String> {
    if (isDisposed) return Err("HXD document session has been disposed");
    final drag = activeDrag;
    if (drag == null) return Err("No active drag in progress");
    final preview = previewBackend;
    if (!drag.hasPreviewUpdate || preview == null) {
      activeDrag = null;
      previewBackend = null;
      return Ok();
    }

    switch [committedBackend, preview] {
      case [Assembly(_), Assembly(_)]:
        previewBackend = null;
        activeDrag = null;
        revision++;
        return Ok();
      case [Facility(_), Facility(prevFac)]:
        prevFac.close();
        previewBackend = null;
        activeDrag = null;
        revision++;
        return Ok();
      case [Part(commPart), Part(prevPart)]:
        if (prevPart.document != commPart.document) {
          prevPart.close();
          previewBackend = null;
          activeDrag = null;
          revision++;
          return Ok();
        }
        // Incremental preview mutated the shared CadKit document in place; restore it incrementally first.
        switch prevPart.editField(drag.blockId, drag.fieldName, drag.preDragValue) {
          case Ok(restored) if (restored.source == drag.preDragSource):
            if (restored.document != prevPart.document) prevPart.close();
            committedBackend = HxdBackend.Part(restored);
            previewBackend = null;
            activeDrag = null;
            revision++;
            return Ok();
          case Ok(restored):
            // Numeric spelling differed (e.g. `16.00mm` vs `16mm`): rebuild exact byte-for-byte pre-drag source.
            final fresh = try DocumentHxd.parse(drag.preDragSource, schema, context);
            if (restored.document != prevPart.document) restored.close();
            prevPart.close();
            committedBackend = HxdBackend.Part(fresh);
            previewBackend = null;
            activeDrag = null;
            revision++;
            return Ok();
          case Err(_):
            final fresh = try DocumentHxd.parse(drag.preDragSource, schema, context);
            prevPart.close();
            committedBackend = HxdBackend.Part(fresh);
            previewBackend = null;
            activeDrag = null;
            revision++;
            return Ok();
        }
      default:
        previewBackend = null;
        activeDrag = null;
        return Ok();
    }
  }

  /** Losslessly edit a literal field via `Binding.edit`, preserving comments, formatting, and formulas. */
  public function editField(blockId:String, fieldName:String, value:Value):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final beforeBlock = documentOf(committedBackend).byId(blockId);
    final beforeValue:Null<Value> = if (beforeBlock != null) {
      resolveOptionalValue(evaluatorOf(committedBackend), MateriaUnits.blockPath(beforeBlock) + "." + fieldName);
    } else null;

    final next = try editFieldOnBackend(committedBackend, blockId, fieldName, value);
    if (sourceOf(next) == beforeSource) {
      closeIfDistinct(committedBackend, next);
      committedBackend = next;
      return Ok();
    }
    pushUndo({
      source: beforeSource,
      description: 'Edit #$blockId.$fieldName',
      literalEdit: beforeValue == null ? null : {
        blockId: blockId,
        fieldName: fieldName,
        beforeValue: beforeValue,
        afterValue: value
      },
      assemblySnapshot: beforeAssembly
    });
    closeIfDistinct(committedBackend, next);
    committedBackend = next;
    revision++;
    return Ok();
  }

  /**
   * Losslessly insert an unset optional field or replace a field's expression via `Document.setField`.
   *
   * Preserves surrounding comments, indentation, and unrelated formulas.
   */
  public function setFieldExpression(blockId:String,
      fieldName:String,
      exprText:String,
      ?replace:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try setFieldOnBackend(committedBackend, blockId, fieldName, exprText, replace);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Set #$blockId.$fieldName');
    return Ok();
  }

  /** Losslessly remove an optional field assignment via `Document.removeField`. */
  public function removeField(blockId:String, fieldName:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final doc = documentOf(committedBackend);
    final block = doc.byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final field = block.field(fieldName);
    if (field == null) return Err('Missing field $fieldName on block #$blockId');
    final nextDoc = switch doc.removeField(field) {
      case Ok(updated): updated;
      case Err(problem): return Err(problem.describe(doc.source));
    };
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try parseBackend(kind, nextDoc.source, schema, context);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Remove #$blockId.$fieldName');
    return Ok();
  }

  /** Rename a block's primary label atomically via `StructureTransaction.Rename`, rewriting all references. */
  public function renameBlock(blockId:String, newLabel:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try renameOnBackend(committedBackend, blockId, newLabel);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Rename #$blockId to "$newLabel"');
    return Ok();
  }

  /** Reparent a block atomically via `StructureTransaction.Move`, preserving `#id`, comments, and formatting. */
  public function moveBlock(blockId:String, targetParentId:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try moveOnBackend(committedBackend, blockId, targetParentId);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Move #$blockId into #$targetParentId');
    return Ok();
  }

  /**
   * Delete a block atomically via `StructureTransaction.Delete`.
   *
   * Rejects root deletion and any deletion that leaves dangling formula or structural references,
   * leaving the current document state intact.
   */
  public function deleteBlock(blockId:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final block = documentOf(committedBackend).byId(blockId);
    if (block == null) return Err('Unknown block ID #$blockId');
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try restructureOnBackend(committedBackend, [StructureEdit.Delete(block)]);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Delete #$blockId');
    return Ok();
  }

  /** Insert a new child block fragment into `parentBlockId` atomically via `StructureTransaction.Insert`. */
  public function insertBlock(parentBlockId:String, blockSource:String):Result<Void, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final parent = documentOf(committedBackend).byId(parentBlockId);
    if (parent == null) return Err('Unknown parent block ID #$parentBlockId');
    final beforeSource = sourceOf(committedBackend);
    final beforeAssembly = assemblyOf(committedBackend);
    final next = try restructureOnBackend(committedBackend, [StructureEdit.Insert(parent, blockSource)]);
    commitStructuralOrSourceChange(beforeSource, beforeAssembly, next, 'Insert block in #$parentBlockId');
    return Ok();
  }

  /** Undo the most recent committed edit, restoring exact HXD source, bindings, and live compiled model. */
  public function undo():Result<Bool, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final entry = undoStack.pop();
    if (entry == null) return Ok(false);
    final currentSource = sourceOf(committedBackend);
    final currentAssembly = assemblyOf(committedBackend);
    final restored = switch restoreSnapshot(entry, true) {
      case Ok(next): next;
      case Err(error):
        undoStack.push(entry);
        return Err(error);
    };
    redoStack.push({
      source: currentSource,
      description: entry.description,
      literalEdit: entry.literalEdit,
      assemblySnapshot: currentAssembly
    });
    closeIfDistinct(committedBackend, restored);
    committedBackend = restored;
    revision++;
    return Ok(true);
  }

  /** Redo the most recently undone edit, restoring exact HXD source, bindings, and live compiled model. */
  public function redo():Result<Bool, String> {
    final guard = ensureEditable();
    if (guard != null) return Err(guard);
    final entry = redoStack.pop();
    if (entry == null) return Ok(false);
    final currentSource = sourceOf(committedBackend);
    final currentAssembly = assemblyOf(committedBackend);
    final restored = switch restoreSnapshot(entry, false) {
      case Ok(next): next;
      case Err(error):
        redoStack.push(entry);
        return Err(error);
    };
    undoStack.push({
      source: currentSource,
      description: entry.description,
      literalEdit: entry.literalEdit,
      assemblySnapshot: currentAssembly
    });
    closeIfDistinct(committedBackend, restored);
    committedBackend = restored;
    revision++;
    return Ok(true);
  }

  /** Release underlying native OCCT/BIM resources (idempotent). */
  public function dispose():Void {
    if (isDisposed) return;
    isDisposed = true;
    final preview = previewBackend;
    if (preview != null) {
      closeIfDistinct(preview, committedBackend);
      previewBackend = null;
    }
    closeBackend(committedBackend);
    activeDrag = null;
    undoStack.truncate(0);
    redoStack.truncate(0);
  }

  function activeBackend():HxdBackend return previewBackend ?? committedBackend;

  function ensureEditable():Null<String> {
    if (isDisposed) return "HXD document session has been disposed";
    if (activeDrag != null) return "Cannot modify document while a drag is in progress; commit or cancel first";
    return null;
  }

  function pushUndo(snapshot:HistorySnapshot):Void {
    undoStack.push(snapshot);
    while (undoStack.length > maxHistory) undoStack.shift();
    redoStack.truncate(0);
  }

  function commitStructuralOrSourceChange(beforeSource:String,
      beforeAssembly:Null<AssemblyHxd>,
      next:HxdBackend,
      description:String):Void {
    if (sourceOf(next) == beforeSource) {
      closeIfDistinct(committedBackend, next);
      committedBackend = next;
      return;
    }
    pushUndo({
      source: beforeSource,
      description: description,
      literalEdit: null,
      assemblySnapshot: beforeAssembly
    });
    closeIfDistinct(committedBackend, next);
    committedBackend = next;
    revision++;
  }

  function restoreSnapshot(entry:HistorySnapshot, isUndo:Bool):Result<HxdBackend, String> {
    return switch committedBackend {
      case Assembly(_):
        final cached = entry.assemblySnapshot;
        if (cached != null && cached.source == entry.source) Ok(HxdBackend.Assembly(cached));
        else parseBackend(HxdDocumentKind.Assembly, entry.source, schema, context);
      case Part(currentPart):
        final meta = entry.literalEdit;
        if (meta != null) {
          final targetValue = isUndo ? meta.beforeValue : meta.afterValue;
          switch currentPart.editField(meta.blockId, meta.fieldName, targetValue) {
            case Ok(restored) if (restored.source == entry.source):
              return Ok(HxdBackend.Part(restored));
            case Ok(restored):
              if (restored.document != currentPart.document) restored.close();
            case Err(_):
          }
        }
        parseBackend(HxdDocumentKind.Part, entry.source, schema, context);
      case Facility(_):
        parseBackend(HxdDocumentKind.Facility, entry.source, schema, context);
    };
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

  static function parseBackend(kind:HxdDocumentKind,
      source:String,
      schema:Schema,
      context:Context):Result<HxdBackend, String> {
    return switch kind {
      case Part:
        switch DocumentHxd.parse(source, schema, context) {
          case Ok(doc): Ok(HxdBackend.Part(doc));
          case Err(e): Err(e);
        }
      case Assembly:
        switch AssemblyHxd.parse(source, schema, context) {
          case Ok(doc): Ok(HxdBackend.Assembly(doc));
          case Err(e): Err(e);
        }
      case Facility:
        switch BimHxdDocument.parse(source, schema, context) {
          case Ok(doc): Ok(HxdBackend.Facility(doc));
          case Err(e): Err(e);
        }
    };
  }

  static function editFieldOnBackend(backend:HxdBackend,
      blockId:String,
      fieldName:String,
      value:Value):Result<HxdBackend, String> {
    return switch backend {
      case Part(doc):
        switch doc.editField(blockId, fieldName, value) {
          case Ok(updated): Ok(HxdBackend.Part(updated));
          case Err(e): Err(e);
        }
      case Assembly(doc):
        switch doc.editField(blockId, fieldName, value) {
          case Ok(updated): Ok(HxdBackend.Assembly(updated));
          case Err(e): Err(e);
        }
      case Facility(doc):
        switch doc.editField(blockId, fieldName, value) {
          case Ok(updated): Ok(HxdBackend.Facility(updated));
          case Err(e): Err(e);
        }
    };
  }

  static function setFieldOnBackend(backend:HxdBackend,
      blockId:String,
      fieldName:String,
      exprText:String,
      ?replace:String):Result<HxdBackend, String> {
    return switch backend {
      case Part(doc):
        switch doc.setField(blockId, fieldName, exprText, replace) {
          case Ok(updated): Ok(HxdBackend.Part(updated));
          case Err(e): Err(e);
        }
      case Assembly(doc):
        switch doc.setField(blockId, fieldName, exprText, replace) {
          case Ok(updated): Ok(HxdBackend.Assembly(updated));
          case Err(e): Err(e);
        }
      case Facility(doc):
        switch doc.setField(blockId, fieldName, exprText, replace) {
          case Ok(updated): Ok(HxdBackend.Facility(updated));
          case Err(e): Err(e);
        }
    };
  }

  static function renameOnBackend(backend:HxdBackend, blockId:String, newLabel:String):Result<HxdBackend, String> {
    return switch backend {
      case Part(doc):
        switch doc.renameBlock(blockId, newLabel) {
          case Ok(updated): Ok(HxdBackend.Part(updated));
          case Err(e): Err(e);
        }
      case Assembly(doc):
        switch doc.renameBlock(blockId, newLabel) {
          case Ok(updated): Ok(HxdBackend.Assembly(updated));
          case Err(e): Err(e);
        }
      case Facility(doc):
        switch doc.renameBlock(blockId, newLabel) {
          case Ok(updated): Ok(HxdBackend.Facility(updated));
          case Err(e): Err(e);
        }
    };
  }

  static function moveOnBackend(backend:HxdBackend,
      blockId:String,
      targetParentId:String):Result<HxdBackend, String> {
    return switch backend {
      case Part(doc):
        switch doc.moveBlock(blockId, targetParentId) {
          case Ok(updated): Ok(HxdBackend.Part(updated));
          case Err(e): Err(e);
        }
      case Assembly(doc):
        switch doc.moveBlock(blockId, targetParentId) {
          case Ok(updated): Ok(HxdBackend.Assembly(updated));
          case Err(e): Err(e);
        }
      case Facility(doc):
        switch doc.moveBlock(blockId, targetParentId) {
          case Ok(updated): Ok(HxdBackend.Facility(updated));
          case Err(e): Err(e);
        }
    };
  }

  static function restructureOnBackend(backend:HxdBackend, changes:Array<StructureEdit>):Result<HxdBackend, String> {
    return switch backend {
      case Part(doc):
        switch doc.restructure(changes) {
          case Ok(updated): Ok(HxdBackend.Part(updated));
          case Err(e): Err(e);
        }
      case Assembly(doc):
        switch doc.restructure(changes) {
          case Ok(updated): Ok(HxdBackend.Assembly(updated));
          case Err(e): Err(e);
        }
      case Facility(doc):
        switch doc.restructure(changes) {
          case Ok(updated): Ok(HxdBackend.Facility(updated));
          case Err(e): Err(e);
        }
    };
  }

  static function sourceOf(backend:HxdBackend):String {
    return switch backend {
      case Part(doc): doc.source;
      case Assembly(doc): doc.source;
      case Facility(doc): doc.source;
    };
  }

  static function documentOf(backend:HxdBackend):Document {
    return switch backend {
      case Part(doc): doc.binding.document;
      case Assembly(doc): doc.binding.document;
      case Facility(doc): doc.binding.document;
    };
  }

  static function evaluatorOf(backend:HxdBackend):Evaluator {
    return switch backend {
      case Part(doc): doc.binding.model;
      case Assembly(doc): doc.binding.model;
      case Facility(doc): doc.binding.model;
    };
  }

  static function ownerOf(backend:HxdBackend, key:String):Null<Block> {
    return switch backend {
      case Part(doc): doc.binding.owner(key);
      case Assembly(doc): doc.binding.owner(key);
      case Facility(doc): doc.binding.owner(key);
    };
  }

  static function assemblyOf(backend:HxdBackend):Null<AssemblyHxd> {
    return switch backend {
      case Assembly(doc): doc;
      default: null;
    };
  }

  static function closeBackend(backend:HxdBackend):Void {
    switch backend {
      case Part(doc): doc.close();
      case Facility(doc): doc.close();
      case Assembly(_):
    }
  }

  static function closeIfDistinct(candidate:HxdBackend, keep:HxdBackend):Void {
    switch [candidate, keep] {
      case [Part(oldPart), Part(keepPart)]:
        if (oldPart.document != keepPart.document) oldPart.close();
      case [Facility(oldFac), Facility(keepFac)]:
        if (oldFac != keepFac) oldFac.close();
      default:
    }
  }

  static function closeIfDistinctFrom(candidate:HxdBackend, keepA:HxdBackend, keepB:HxdBackend):Void {
    switch [candidate, keepA, keepB] {
      case [Part(candPart), Part(aPart), Part(bPart)]:
        if (candPart.document != aPart.document && candPart.document != bPart.document) candPart.close();
      case [Facility(candFac), Facility(aFac), Facility(bFac)]:
        if (candFac != aFac && candFac != bFac) candFac.close();
      default:
    }
  }

  static function collectSceneNodes(block:Block,
      parentId:Null<String>,
      depth:Int,
      out:Array<HxdSceneNode>):Void {
    final id = blockIdOf(block);
    final childIds = [for (child in block.children) blockIdOf(child)];
    out.push({
      id: id,
      kind: block.kind,
      label: labelOf(block),
      parentId: parentId,
      path: MateriaUnits.blockPath(block),
      depth: depth,
      childIds: childIds,
      hasExplicitId: block.id != null
    });
    for (child in block.children) collectSceneNodes(child, id, depth + 1, out);
  }

  static function findBlock(doc:Document, blockId:String):Null<Block> {
    final byId = doc.byId(blockId);
    if (byId != null) return byId;
    final pending = doc.roots.copy();
    var cursor = 0;
    while (cursor < pending.length) {
      final node = pending[cursor++];
      if (MateriaUnits.blockPath(node) == blockId) return node;
      for (child in node.children) pending.push(child);
    }
    return null;
  }

  static function resolveDrivingTargets(backend:HxdBackend,
      model:Evaluator,
      key:String):Array<HxdFieldTarget> {
    final targets:Array<HxdFieldTarget> = [];
    final seen = new Map<String, Bool>();
    for (depKey in model.dependencies(key)) {
      if (seen.exists(depKey)) continue;
      seen.set(depKey, true);
      final ownerBlock = ownerOf(backend, depKey);
      if (ownerBlock == null) continue;
      final dot = depKey.lastIndexOf(".");
      final depField = dot >= 0 ? depKey.substring(dot + 1) : depKey;
      targets.push({
        key: depKey,
        blockId: blockIdOf(ownerBlock),
        blockKind: ownerBlock.kind,
        blockLabel: labelOf(ownerBlock),
        blockPath: MateriaUnits.blockPath(ownerBlock),
        fieldName: depField
      });
    }
    return targets;
  }

  static function resolveOptionalValue(model:Evaluator, key:String):Null<Value> {
    if (!model.hasBinding(key)) return null;
    return switch model.resolve(key) {
      case Ok(v): v;
      case Err(_): null;
    };
  }

  static function isEditableLiteralExpression(expr:Expression):Bool {
    return switch expr {
      case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Boolean(_): true;
      default: false;
    };
  }

  static function isFormulaExpression(expr:Expression):Bool {
    return switch expr {
      case Decimal(_, _), Text(_), Boolean(_), Nil: false;
      case Negative(Decimal(_, _)): false;
      case Path(_), Binary(_, _, _), Call(_, _), Negative(_): true;
      case Items(values):
        for (item in values) if (isFormulaExpression(item)) return true;
        false;
      case Record(fields):
        for (item in fields) if (isFormulaExpression(item)) return true;
        false;
    };
  }

  static function literalUnitSuffix(expr:Expression):Null<String> {
    return switch expr {
      case Decimal(_, suffix) if (suffix != ""): suffix;
      case Negative(Decimal(_, suffix)) if (suffix != ""): suffix;
      default: null;
    };
  }

  static function formatDisplayValue(value:Null<Value>, preferredSuffix:Null<String>, context:Context):String {
    if (value == null) return "";
    return switch value {
      case Number(amount, ""):
        formatNumber(amount);
      case Number(amount, dim):
        if (preferredSuffix != null) {
          final unit = context.units.get(preferredSuffix);
          if (unit != null && unit.dimension == dim && unit.factor.isFinite() && unit.factor != 0.0) {
            return formatNumber(amount / unit.factor) + preferredSuffix;
          }
        }
        final canonical = canonicalSuffixForDimension(dim);
        canonical != null ? formatNumber(amount) + canonical : formatNumber(amount) + " " + dim;
      case Text(s): s;
      case Boolean(b): b ? "true" : "false";
      case Nil: "";
      case List(items):
        "[" + [for (item in items) formatDisplayValue(item, null, context)].join(", ") + "]";
      case Record(fields):
        final keys = [for (k in fields.keys()) k];
        keys.sort((a, b) -> Comparison.compare(a, b));
        "{" + [for (k in keys) '$k: ${formatDisplayValue(fields.get(k), null, context)}'].join(", ") + "}";
    };
  }

  static function canonicalSuffixForDimension(dim:String):Null<String> {
    return switch dim {
      case MateriaUnits.LENGTH_DIMENSION: "mm";
      case MateriaUnits.AREA_DIMENSION: "mm2";
      case MateriaUnits.VOLUME_DIMENSION: "mm3";
      case MateriaUnits.ANGLE_DIMENSION: "rad";
      case MateriaUnits.TIME_DIMENSION: "s";
      case MateriaUnits.FREQUENCY_DIMENSION: "Hz";
      case MateriaUnits.MASS_DIMENSION: "kg";
      case MateriaUnits.FORCE_DIMENSION: "N";
      case MateriaUnits.TORQUE_DIMENSION: "Nm";
      case MateriaUnits.PRESSURE_DIMENSION: "Pa";
      case MateriaUnits.STIFFNESS_DIMENSION: "Nm_rad";
      case MateriaUnits.DAMPING_DIMENSION: "Nms_rad";
      case MateriaUnits.LINEAR_VELOCITY_DIMENSION: "m_s";
      case MateriaUnits.ANGULAR_VELOCITY_DIMENSION: "rad_s";
      case MateriaUnits.LINEAR_ACCELERATION_DIMENSION: "m_s2";
      case MateriaUnits.ANGULAR_ACCELERATION_DIMENSION: "rad_s2";
      default: null;
    };
  }

  static function formatNumber(n:Float):String {
    final normalized = Math.abs(n) < 1e-12 ? 0.0 : n;
    final roundedInt = Math.round(normalized);
    if (Math.abs(normalized - roundedInt) < 1e-9 && Math.abs(normalized) < 1e15) {
      return '$roundedInt';
    }
    final scaled = Math.round(normalized * 1e6) / 1e6;
    if (Math.abs(normalized - scaled) < 1e-9) return '$scaled';
    return '$normalized';
  }

  static function blockIdOf(block:Block):String return block.id ?? MateriaUnits.blockPath(block);

  static function labelOf(block:Block):String {
    return block.labels.length > 0 ? block.labels[0] : (block.id ?? block.kind);
  }
}
