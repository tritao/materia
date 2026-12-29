package materia.cad.ui;

import materia.cad.ui.HxonPartProject.CadPartSceneSurface;
import app.core.ui.SceneSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import CadKit;
import materia.cad.Shape;
import materia.cad.modeling.Plane;
import materia.cad.modeling.Vector;
import materia.cad.parametric.Feature;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.cad.parametric.features.ExtrudeFeature;
import materia.cad.parametric.features.FilletFeature;
import materia.cad.parametric.features.PocketFeature;
import materia.cad.scene.CadBracketModel;
import materia.cad.scene.CadPlateModel;
import materia.cad.scene.CadPlateModel.CadPlateHoleEdit;
import materia.cad.scene.CadPlateModel.CadPlateParameters;
import materia.cad.sheetmetal.FlatBend;
import materia.cad.sheetmetal.FlatPattern;
import materia.cad.sheetmetal.SheetBaseFeature;
import materia.cad.sheetmetal.SheetDrawing;
import materia.cad.sheetmetal.SheetEdgeFlangeFeature;
import materia.cad.sheetmetal.SheetEdgeReference;
import materia.cad.sheetmetal.SheetFeature;
import materia.cad.sheetmetal.SheetHxon;
import materia.cad.sheetmetal.SheetMaterial;
import materia.cad.sketch.ConstrainedSketch;
import materia.cad.sketch.FaceWorkplane;
import materia.cad.sketch.SolvedSketch;
import materia.cad.sketch.edit.ContourRemoval;
import materia.cad.sketch.edit.HudField;
import materia.cad.sketch.edit.SketchAnnotation;
import materia.cad.sketch.edit.SketchEditor;
import materia.cad.sketch.edit.SketchPreview;
import materia.cad.sketch.edit.SketchSpace;
import materia.cad.ui.CadObjectKinds.CadReferenceIssue;
import materia.cad.ui.CadObjectKinds.PendingReferenceChoiceView;
import materia.cad.ui.CadReferenceRepair.CadReferenceRepairSurface;
import materia.cad.ui.MechanicalDrawingSession.DrawingPartInput;
import materia.cad.ui.SheetBendOverlayLayer.SheetFlatOverlayData;
import materia.drawing.dxf.Drawing2D;
import materia.drawing.dxf.Dxf;
import materia.drawing.dxf.Svg;
import haxeon.ui.editing.EditorDocument;
import materia.spatial.Millimetres;
import materia.spatial.Radians;
import std.collections.ReadonlyArray;
import std.fs.Files;

/**
 * Typed scene-sync surface for CAD feature editing, sheet metal, reference repair, and sketch-tool forwarding.
 * Supplies default implementations for all high-level CAD feature/repair/sketch-controller actions so scene
 * implementations such as `app.ui.EditorScene` only provide the minimal state hooks.
 */
interface CadFeatureSceneSurface extends CadReferenceRepairSurface {
  public final document:EditorDocument;
  public var selectedCadFaceX:Float {
    get;
  }
  public var selectedCadFaceY:Float {
    get;
  }

  public function openCadSketch(id:String, session:CadSketchEditSession, plane:Plane):Void;
  public function clearSelectedCadFace():Void;
  public function refreshSelectionRevision():Void;
  public function selectCadFeatureKey(key:String):Void;
  public function canCreate():Bool;
  public function createMountingPlate():Bool;
  public function createBracket():Bool;
  public function importStep(path:String, ?supplierId:String):Bool;
  public function canRollBackToStep(sourceId:String):Bool;
  public function rollBackToStep(sourceId:String):Bool;
  public function isHistoryRolledBack(objectId:String):Bool;
  public function rollHistoryForward(objectId:String):Bool;
  public function rollBackToSelectedFeature():Bool;
  public function rollForward():Bool;

  // ---- Default CAD queries, drawing extraction, and collision bounds ----
  public function isCadPart(id:String):Bool {
    final item = sceneObject(id);
    if (item == null) return false;
    final provider = objectKinds.find(item.kind);
    return provider != null && provider.isCad();
  }
  /** Whether the object has a body to collide or simulate: a CAD part only once it has a solid. */
  public function hasCollisionBody(id:String):Bool
    return !isCadPart(id) || cadSession(id).collisionBounds != null;
  public function hasCadOutput(id:String):Bool
    return isCadPart(id) && cadSession(id).document.outputFeatureOrNull()?.currentShape() != null;
  public function currentCadGraph(id:String):String return cadSession(id).encode();
  public function partCollisionBounds(id:String):Null<{center:Array<Float>, halfExtents:Array<Float>}>
    return CadFeatureEditing.partCollisionBounds(this, id);
  public function drawingPartKey():Null<String> return CadFeatureEditing.drawingPartKey(this);
  public function drawingPartExtract():std.Result<Null<DrawingPartInput>, String>
    return CadFeatureEditing.drawingPartExtract(this);
  public function drawingSelectedCadKey():Null<String> return CadFeatureEditing.drawingSelectedCadKey(this);
  public function drawingSelectedCadExtract():Null<DrawingPartInput>
    return CadFeatureEditing.drawingSelectedCadExtract(this);
  public function canCreateSketch():Bool {
    final item = sceneObject(selectedId);
    return item != null && objectKinds.require(item.kind).supportsSketchEdit() && !hasActiveCadSketchDraft();
  }

  // ---- Default CAD feature & sheet-metal forwarding ----
  public function canCreateFaceSketch():Bool return CadFeatureEditing.canCreateFaceSketch(this);
  /** Create a face-attached sketch using the exact face selected in the viewport. */
  public function createFaceSketch():Bool return CadFeatureEditing.createFaceSketch(this);
  public function canCreateExtrusion():Bool return CadFeatureEditing.canCreateExtrusion(this);
  /** Add a default Z extrusion from the selected solved sketch. */
  public function createExtrusion():Bool return CadFeatureEditing.createExtrusion(this);
  public function setExtrusionDepth(id:String, featureId:Int, depth:Float):Void
    CadFeatureEditing.setExtrusionDepth(this, id, featureId, depth);
  public function canCreatePocket():Bool return CadFeatureEditing.canCreatePocket(this);
  /** Cut the selected face-supported sketch through its source solid. */
  public function createPocket():Bool return CadFeatureEditing.createPocket(this);
  public function canCreateVerticalFillet():Bool return CadFeatureEditing.canCreateVerticalFillet(this);
  /** Fillet every straight edge parallel to world Z, preserving that query in the feature. */
  public function createVerticalFillet(radius:Float = 0.5):Bool
    return CadFeatureEditing.createVerticalFillet(this, radius);
  public function setFilletRadius(id:String, featureId:Int, radius:Float):Void
    CadFeatureEditing.setFilletRadius(this, id, featureId, radius);
  public function exportSelectedCad(path:String):Void CadFeatureEditing.exportSelectedCad(this, path);
  public function setBracketHoleRadius(id:String, value:Float):Void
    CadFeatureEditing.setBracketHoleRadius(this, id, value);
  public function setBracketWallThickness(id:String, value:Float):Void
    CadFeatureEditing.setBracketWallThickness(this, id, value);
  public function canAddHoleOnSelectedFace():Bool return CadFeatureEditing.canAddHoleOnSelectedFace(this);
  public function addHoleOnSelectedFace(diameter:Float = 0.008):Bool
    return CadFeatureEditing.addHoleOnSelectedFace(this, diameter);
  /** Set any feature's named parameter (`slot.x`, `block.x`) as one undoable edit. */
  public function setCadFeatureParameter(id:String, featureId:Int, parameter:String, value:Float):Void
    CadFeatureEditing.setCadFeatureParameter(this, id, featureId, parameter, value);
  public function cadParameters(id:String):CadPlateParameters return CadFeatureEditing.cadPlateParameters(this, id);
  public function setCadSheetFlatView(id:String, flat:Bool):Void {
    cadSession(id).setSheetFlatView(flat);
    clearSelectedCadFace();
    syncCadSession(id);
    refreshSelectionRevision();
  }
  public function canCreateSheetFlange():Bool return CadFeatureEditing.canCreateSheetFlange(this);
  public function hasSelectedSheetFeature():Bool return CadFeatureEditing.selectedSheetFeature(this) != null;
  public function selectedSheetBends():ReadonlyArray<FlatBend> return CadFeatureEditing.selectedSheetBends(this);
  public function activeSheetFlatOverlay():Null<SheetFlatOverlayData>
    return CadFeatureEditing.activeSheetFlatOverlay(this);

  // ---- Default CAD reference-repair forwarding ----
  public function pendingReferenceChoice():Null<PendingReferenceChoiceView>
    return CadReferenceRepair.pendingReferenceChoice(this);
  public function resolvePendingReferenceChoice(candidate:Int):Bool
    return CadReferenceRepair.resolvePendingReferenceChoice(this, candidate);
  public function cancelPendingReferenceChoice():Void CadReferenceRepair.cancelPendingReferenceChoice(this);
  public function selectedReferenceIssues():Array<CadReferenceIssue>
    return CadReferenceRepair.selectedReferenceIssues(this);
  public function repairSelectedReference(referenceIndex:Int, candidateIndex:Int):Bool
    return CadReferenceRepair.repairSelectedReference(this, referenceIndex, candidateIndex);
  public function repairSelectedReferenceWithPick(referenceIndex:Int):Bool
    return CadReferenceRepair.repairSelectedReferenceWithPick(this, referenceIndex);
  public function selectedSketchSupportStatus():Null<String>
    return CadReferenceRepair.selectedSketchSupportStatus(this);
  public function selectedElementLabel():Null<String> return CadReferenceRepair.selectedElementLabel(this);
  public function canRepairSelectedSketchSupportFace():Bool
    return CadReferenceRepair.canRepairSelectedSketchSupportFace(this);
  public function repairSelectedSketchSupportFace():Bool
    return CadReferenceRepair.repairSelectedSketchSupportFace(this);

  // ---- Default sketch-controller forwarding ----
  /** The editor of the active sketch draft: tools, selection and the draft's undo history; null outside sketch edit. */
  @:borrowed public function sketchEditor():Null<SketchEditor> return sketchControllerRef().editor();
  /** Where the active sketch is in the scene (see `SketchSpace`), or null outside sketch edit. */
  public function sketchSpace():Null<SketchSpace> return sketchControllerRef().space();
  /** The draft's curves as display polylines within `deflection` sketch units, with how each is drawn. */
  public function sketchOverlay(deflection:Float):Array<SketchOverlayCurve>
    return sketchControllerRef().overlay(deflection);
  /** Starts typing over a dimension's value on the canvas; keys then go to it (see `SketchEditor.beginDimensionEdit`). */
  public function sketchBeginDimensionEdit(id:String):Bool {
    final project = activePart();
    return project?.beginDimension(id) ?? sketchControllerRef().beginDimensionEdit(id);
  }
  public function sketchEditingDimension():Null<String> return sketchControllerRef().editingDimension();
  public function sketchDimensionText():String return sketchControllerRef().dimensionText();
  public function sketchDimensionError():String return sketchControllerRef().dimensionError();
  public function sketchHudFields():Array<HudField> return sketchControllerRef().hudFields();
  public function sketchHudFocus():Int return sketchControllerRef().hudFocus();
  public function sketchLabelOffset(id:String):Array<Float> return sketchControllerRef().labelOffset(id);
  public function sketchSetLabelOffset(id:String, x:Float, y:Float):Void
    sketchControllerRef().setLabelOffset(id, x, y);
  public function sketchSelectConstraint(id:String, additive:Bool = false):Bool
    return sketchControllerRef().selectConstraint(id, additive);
  public function sketchSelectedConstraints():ReadonlyArray<String>
    return sketchControllerRef().selectedConstraints();
  /** The draft's constraints laid out for display; `pixel` is sketch units per screen pixel. */
  public function sketchAnnotations(pixel:Float):Array<SketchAnnotation>
    return sketchControllerRef().annotations(pixel);
  /** A sketch command by name (see `SketchEditController.command`); `sketchMessage` says what it said. */
  public function sketchCommand(name:String, argument:String = ""):Bool
    return sketchControllerRef().command(name, argument);
  public function sketchMessage():String return sketchControllerRef().message;
  /** Sets the snapping grid of the active sketch: `metres` is the viewport grid's spacing in the scene. */
  public function sketchSetGrid(enabled:Bool, metres:Float):Void sketchControllerRef().setGrid(enabled, metres);
  public function sketchProjectionTool():Null<ProjectGeometryTool> return sketchControllerRef().projectionTool();
  public function sketchToolName():Null<String> return sketchControllerRef().toolName();
  /** The revision the viewport watches to repaint the sketch overlay. */
  public function sketchRevision():Int return sketchControllerRef().sketchDraftRevision;
  /** Changes when the active tool's preview does (not the draft): the viewport repaints for it. */
  public function sketchPreviewRevision():Int return sketchControllerRef().previewRevision;
  /** Activates a sketch tool by keymap action, e.g. "tool:line". */
  public function sketchSetTool(action:String):Bool return sketchControllerRef().setTool(action);
  /** A pointer event in sketch coordinates: phase 0 down, 1 move, 2 up; `pixel` is sketch units per screen pixel. */
  public function sketchPointer(phase:Int, x:Float, y:Float, pixel:Float, shift:Bool = false, ctrl:Bool = false,
      clicks:Int = 1):Bool return sketchControllerRef().pointer(phase, x, y, pixel, shift, ctrl, clicks);
  /** A key for the sketch scope (a tool letter, Escape, Enter, Delete, ctrl+z, ...); true when something used it. */
  public function sketchKey(name:String):Bool return sketchControllerRef().key(name);
  /**
   * A key pressed while sketching. When a double click on a dimension opened the draft, Enter also applies it and Escape
   * also closes it. Every other key goes to `sketchKey`.
   */
  public function sketchInput(name:String):Bool {
    final project = activePart();
    if (project == null || !project.editingOnlyDimension || (name != "Enter" && name != "Escape")) {
      return sketchKey(name);
    }
    project.finishDimension(name == "Enter");
    return true;
  }
  public function previewPattern(group:String, command:String, key:String, text:Null<String>):Void
    sketchControllerRef().previewPattern(group, command, key, text);
  public function sketchPreview():Null<SketchPreview> return sketchControllerRef().preview();
  public function sketchUndo():Bool return sketchControllerRef().undo();
  public function sketchRedo():Bool return sketchControllerRef().redo();
  public function canAddSketchDraftRectangle():Bool return sketchControllerRef().canAddRectangle();
  public function addSketchDraftRectangle():Bool return sketchControllerRef().addRectangle();
  public function addSketchDraftRectangleBetween(startX:Float, startY:Float, endX:Float, endY:Float):Bool
    return sketchControllerRef().addRectangleBetween(startX, startY, endX, endY);
  public function canClearSketchDraft():Bool return sketchControllerRef().canClearDraft();
  public function clearSketchDraft():Bool return sketchControllerRef().clearDraft();
  public function hasActiveSketchEdit():Bool return sketchControllerRef().editor() != null;
  public function sketchSupportsCommand(name:String, argument:String = ""):Bool
    return sketchControllerRef().supportsCommand(name, argument);
  public function sketchSupportsTool(name:String):Bool return sketchControllerRef().supportsTool(name);
  public function sketchRemoval():Null<ContourRemoval> return sketchControllerRef().removal();
  public function sketchDraftPlane():Null<Plane> return sketchControllerRef().plane();
  public function sketchDraftSnapshot():Null<ConstrainedSketch> return sketchControllerRef().snapshot();
  public function sketchDraftSolution():Null<SolvedSketch> return sketchControllerRef().solution();
  public function canApplySelectedSketchEdit():Bool {
    final openPart = activePart();
    if (openPart != null) {
      return openPart.editingSketch && sketchEditingDimension() == null && sketchRemoval() == null;
    }
    return sketchControllerRef().canApply();
  }
  public function sketchEditSummary():Null<String> return sketchControllerRef().summary();
}

/** Creates, edits and exports the features of the selected CAD part, sheet metal included, as undoable edits. */
class CadFeatureEditing {
  /** What the history calls the edit that makes a sheet base. */
  static inline final CREATE_SHEET_BASE = "Create sheet base";

  public static function canCreateFaceSketch(scene:CadFeatureSceneSurface):Bool {
    final part = scene.activePart();
    if (part != null) return !part.rolledBack && !part.editingFeature && part.flatFacePicked;
    final face = scene.selectedCadFaceShape();
    if (scene.hasActiveCadSketchDraft() || face == null || scene.selectedCadFaceIndex < 0) return false;
    final item = scene.sceneObject(scene.selectedId);
    if (item == null || !scene.objectKinds.require(item.kind).supportsSketchEdit()) return false;
    final output = scene.cadSession(scene.selectedId).document.outputFeatureOrNull();
    final shape = output?.currentShape();
    return face.surfaceKind() == CadKit.SurfaceKind.Plane
      && shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0;
  }

  public static function createFaceSketch(scene:CadFeatureSceneSurface):Bool {
    if (!canCreateFaceSketch(scene)) return false;
    final project = scene.activePart();
    if (project != null) return project.beginFaceSketch(scene.pickedFaceInfo()?.index ?? -1);
    final face = scene.selectedCadFaceShape();
    if (face == null) return false;
    final id = scene.selectedId;
    final session = scene.cadSession(id);
    final support = session.document.outputFeatureOrNull();
    if (support == null) return false;
    final supportShape = support.currentShape();
    if (supportShape == null) return false;
    final normal = Vector.fromNative(face.faceNormal()).normalized();
    final xDirection = FaceWorkplane.xForNormal(normal);
    final fallback = FaceWorkplane.selectionForFace(supportShape, face, normal);
    final feature = ConstrainedSketchFeature(SketchEditController.starterSketch(6), {
      support: support,
      selection: fallback,
      xDirection: xDirection,
      offset: 0,
      flipped: false,
      face: face
    });
    if (!addCadFeature(scene, id, "Create face sketch", feature, false)) return false;
    final featureIndex = selectCadFeature(scene, id, feature);
    scene.clearSelectedCadFace();
    scene.openCadSketch(id, session.beginSketchEdit(featureIndex), feature.workplane());
    scene.refreshSelectionRevision();
    return true;
  }

  public static function canCreateSheetBase(scene:CadFeatureSceneSurface):Bool {
    final part = scene.activePart();
    if (part != null) return part.canAddSheetBase();
    return canCreateExtrusion(scene);
  }

  public static function createSheetBase(scene:CadFeatureSceneSurface, stock:SheetMaterial):Bool {
    final part = scene.activePart();
    if (part != null) {
      final kFactor = stock.kFactors != null ? stock.kFactors.at(1.0) : 0.4;
      return switch part.addSheetBase(stock.thickness, stock.id, kFactor) {
        case Ok(ok): ok;
        case Err(reason): throw Exception(reason);
      };
    }
    if (!canCreateExtrusion(scene)) return false;
    final source = scene.selectedCadFeature(scene.selectedId) as? ConstrainedSketchFeature;
    if (source == null) return false;
    final feature = SheetBaseFeature(source, stock);
    if (!addCadFeature(scene, scene.selectedId, CREATE_SHEET_BASE, feature)) return false;
    selectCadFeature(scene, scene.selectedId, feature);
    scene.refreshSelectionRevision();
    return true;
  }

  /** The selected sheet base when making it was the latest edit, with nothing undone since; null otherwise. */
  public static function justCreatedSheetBase(scene:CadFeatureSceneSurface):Null<SheetBaseFeature> {
    final history = scene.document.history;
    if (history.canRedo || history.undoLabel() != CREATE_SHEET_BASE) return null;
    return selectedSheetFeature(scene) as? SheetBaseFeature;
  }

  /** The unit normal in the world of the flat faces of `base`, a feature of the selected part. */
  public static function sheetBaseNormal(scene:CadFeatureSceneSurface, base:SheetBaseFeature):Vector {
    final item = scene.sceneObject(scene.selectedId) ?? throw Exception("Unknown scene object: " + scene.selectedId);
    var rotation:Null<Array<Float>> = item.rotation;
    if (rotation != null && rotation.length != 4) rotation = null;
    return SketchSpace(base.source.workplane(), base.source.sketch().units, null, rotation).worldNormal();
  }

  public static function selectedSheetFeature(scene:CadFeatureSceneSurface):Null<SheetFeature> {
    final part = scene.activePart();
    if (part != null) {
      final doc = part.current.partDocument;
      return doc == null ? null : SheetHxon.sheetFeature(doc);
    }
    if (!scene.isCadPart(scene.selectedId)) return null;
    final feature = scene.selectedCadFeature(scene.selectedId) as? SheetFeature;
    return feature != null && feature.active ? feature : null;
  }

  public static function activeSheetFlatOverlay(scene:CadFeatureSceneSurface):Null<SheetFlatOverlayData> {
    final part = scene.activePart();
    if (part != null) {
      if (!part.sheetFlatView) return null;
      final flat = part.sheetFlatPattern();
      final item = flat == null ? null : scene.sceneObject(part.objectId);
      return flat == null || item == null ? null : {item: item, flat: flat};
    }
    final item = scene.sceneObject(scene.selectedId);
    if (item == null || selectedSheetFeature(scene) == null || !scene.cadSession(scene.selectedId).sheetFlatView) {
      return null;
    }
    return {item: item, flat: selectedSheetFlatPattern(scene)};
  }

  public static function canCreateSheetFlange(scene:CadFeatureSceneSurface):Bool {
    final part = scene.activePart();
    if (part != null) return part.canAddSheetFlange();
    return !scene.hasActiveCadSketchDraft()
      && scene.selectedCadFaceShape() != null && selectedSheetFeature(scene) != null
      && !scene.cadSession(scene.selectedId).sheetFlatView;
  }

  public static function createSheetFlange(scene:CadFeatureSceneSurface, length:Millimetres, angle:Radians,
      radius:Millimetres):Bool {
    if (!canCreateSheetFlange(scene)) return false;
    final part = scene.activePart();
    if (part != null) {
      return switch part.addSheetFlange(length.value, Radians.of(angle.value).toDegrees().value, radius.value) {
        case Ok(ok): ok;
        case Err(reason): throw Exception(reason);
      };
    }
    final source = selectedSheetFeature(scene);
    final face = scene.selectedCadFaceShape();
    if (source == null || face == null) return false;
    final edge = SheetEdgeReference.fromFace(source.sheet(), face);
    final feature = SheetEdgeFlangeFeature(source, [edge], length.value, angle.value, radius.value);
    if (!addCadFeature(scene, scene.selectedId, "Create sheet flange", feature)) return false;
    selectCadFeature(scene, scene.selectedId, feature);
    scene.clearSelectedCadFace();
    scene.refreshSelectionRevision();
    return true;
  }

  public static function selectedSheetFlatPattern(scene:CadFeatureSceneSurface):FlatPattern {
    final part = scene.activePart();
    if (part != null) return part.sheetFlatPattern() ?? throw "Select a sheet feature";
    final feature = selectedSheetFeature(scene);
    if (feature == null) throw "Select a sheet feature";
    return scene.cadSession(scene.selectedId).sheetFlatPattern(feature);
  }

  public static function setSelectedSheetFlatView(scene:CadFeatureSceneSurface, flat:Bool):Void {
    final part = scene.activePart();
    if (part != null) {
      part.setSheetFlatView(flat);
      return;
    }
    if (selectedSheetFeature(scene) == null) throw "Select a sheet feature";
    scene.cadSession(scene.selectedId).setSheetFlatView(flat);
    scene.clearSelectedCadFace();
    scene.syncCadSession(scene.selectedId);
    scene.refreshSelectionRevision();
  }

  public static function selectedSheetBends(scene:CadFeatureSceneSurface):ReadonlyArray<FlatBend> {
    return selectedSheetFlatPattern(scene).bends();
  }

  public static function exportSelectedSheet(scene:CadFeatureSceneSurface, path:String, svg:Bool = false):Void
    switch saveDrawing(selectedSheetDrawing(scene), path, svg) {
      case Ok():
      case Err(reason): throw Exception(reason);
    }

  /** The selected sheet's flat drawing: plain lines, arcs and text of its own, which no edit of the part changes. */
  public static function selectedSheetDrawing(scene:CadFeatureSceneSurface):Drawing2D
    return SheetDrawing.of(selectedSheetFlatPattern(scene), true);

  /** Encodes and writes a drawing. It reads no scene and calls no CAD kernel, so a worker thread may run it. */
  public static function saveDrawing(drawing:Drawing2D, path:String, svg:Bool):std.Result<Void, String>
    return switch Files.writeAtomicText(path, svg ? Svg.write(drawing) : Dxf.write(drawing)) {
      case Ok(): Ok();
      case Err(error): Err('Could not write $path: ${error.describe()}');
    }

  public static function canCreateExtrusion(scene:CadFeatureSceneSurface):Bool {
    if (scene.hasActiveCadSketchDraft()) return false;
    final item = scene.sceneObject(scene.selectedId);
    if (item == null || !scene.objectKinds.require(item.kind).supportsSketchEdit()) return false;
    final feature = scene.selectedCadFeature(scene.selectedId);
    return feature != null && feature.active && feature.currentShape() != null && (feature is ConstrainedSketchFeature);
  }

  public static function createExtrusion(scene:CadFeatureSceneSurface):Bool {
    if (!canCreateExtrusion(scene)) return false;
    final id = scene.selectedId;
    final source = scene.selectedCadFeature(id);
    if (source == null) return false;
    final feature = ExtrudeFeature.along(source, 10, Vector.Z());
    if (!addCadFeature(scene, id, "Create extrusion", feature)) return false;
    selectCadFeature(scene, id, feature);
    scene.refreshSelectionRevision();
    return true;
  }

  public static function setExtrusionDepth(scene:CadFeatureSceneSurface, id:String, featureId:Int, depth:Float):Void {
    final session = scene.cadSession(id);
    final feature = session.document.featureById(featureId) as? ExtrudeFeature
      ?? throw Exception("selected extrusion is no longer available");
    if (feature.amount == null) throw "extrusion has no editable depth parameter";
    final previous = feature.amount.value;
    if (depth == previous) return;
    if (!Math.isFinite(depth) || depth <= 0) throw "Extrusion depth must be finite and positive";
    scene.applyCadEdit(id, "Edit extrusion depth", owner -> {
      final current = owner.document.featureById(featureId) as? ExtrudeFeature
        ?? throw Exception("selected extrusion is no longer available");
      if (current.amount == null) throw "extrusion has no editable depth parameter";
      current.amount.set(depth);
      owner.document.recompute();
    }, owner -> {
      final current = owner.document.featureById(featureId) as? ExtrudeFeature
        ?? throw Exception("selected extrusion is no longer available");
      if (current.amount == null) throw "extrusion has no editable depth parameter";
      current.amount.set(previous);
      owner.document.recompute();
    });
  }

  public static function canCreatePocket(scene:CadFeatureSceneSurface):Bool {
    if (scene.hasActiveCadSketchDraft()) return false;
    final item = scene.sceneObject(scene.selectedId);
    if (item == null || !scene.objectKinds.require(item.kind).supportsSketchEdit()) return false;
    final feature = scene.selectedCadFeature(scene.selectedId);
    return feature != null && feature.active && (feature is ConstrainedSketchFeature)
      && feature.supportFaceReference != null && feature.currentShape() != null;
  }

  public static function createPocket(scene:CadFeatureSceneSurface):Bool {
    if (!canCreatePocket(scene)) return false;
    final id = scene.selectedId;
    final sketch = scene.selectedCadFeature(id) as? ConstrainedSketchFeature;
    if (sketch == null) return false;
    final support = sketch.support;
    if (support == null) return false;
    final pocket = PocketFeature.throughAll(support, sketch);
    if (!addCadFeature(scene, id, "Create pocket", pocket)) return false;
    selectCadFeature(scene, id, pocket);
    scene.refreshSelectionRevision();
    return true;
  }

  public static function canCreateVerticalFillet(scene:CadFeatureSceneSurface):Bool {
    if (scene.hasActiveCadSketchDraft()) return false;
    final item = scene.sceneObject(scene.selectedId);
    if (item == null || !scene.objectKinds.require(item.kind).supportsSketchEdit()) return false;
    final output = scene.cadSession(scene.selectedId).document.outputFeatureOrNull();
    final shape = output?.currentShape();
    return shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0 && verticalEdgeCount(shape) > 0;
  }

  public static function createVerticalFillet(scene:CadFeatureSceneSurface, radius:Float = 0.5):Bool {
    if (!canCreateVerticalFillet(scene)) return false;
    if (!Math.isFinite(radius) || radius <= 0) throw "Fillet radius must be finite and positive";
    final session = scene.cadSession(scene.selectedId);
    final source = session.document.outputFeatureOrNull();
    final sourceShape = source?.currentShape();
    if (source == null || sourceShape == null) return false;
    final count = verticalEdgeCount(sourceShape);
    if (count == 0) return false;
    final query = SelectionRecipe("edge", "line", Vector.Z(), "all", Vector.Z(), count);
    final feature = FilletFeature(source, radius, null, null, query);
    final id = scene.selectedId;
    if (!addCadFeature(scene, id, "Fillet vertical edges", feature)) return false;
    selectCadFeature(scene, id, feature);
    scene.refreshSelectionRevision();
    return true;
  }

  public static function setFilletRadius(scene:CadFeatureSceneSurface, id:String, featureId:Int, radius:Float):Void {
    final session = scene.cadSession(id);
    final feature = session.document.featureById(featureId) as? FilletFeature
      ?? throw Exception("selected fillet is no longer available");
    final previous = feature.radius.value;
    if (radius == previous) return;
    if (!Math.isFinite(radius) || radius <= 0) throw "Fillet radius must be finite and positive";
    scene.applyCadEdit(id, "Edit fillet radius", owner -> {
      final current = owner.document.featureById(featureId) as? FilletFeature
        ?? throw Exception("selected fillet is no longer available");
      current.radius.set(radius);
      owner.document.recompute();
    }, owner -> {
      final current = owner.document.featureById(featureId) as? FilletFeature
        ?? throw Exception("selected fillet is no longer available");
      current.radius.set(previous);
      owner.document.recompute();
    });
  }

  static function verticalEdgeCount(shape:Shape):Int {
    var count = 0;
    for (index in 0...shape.subshapeCount(CadKit.ShapeKind.Edge)) {
      final edge = shape.subshape(CadKit.ShapeKind.Edge, index);
      defer edge.close();
      if (edge.curveKind() == CadKit.CurveKind.Line) {
        final direction = Vector.fromNative(edge.tangentAt()).normalized();
        if (1.0 - Math.abs(direction.dot(Vector.Z())) <= 0.000001) count++;
      }
    }
    return count;
  }

  public static function addCadFeature(scene:CadFeatureSceneSurface, id:String, label:String, feature:Feature,
      publishAsOutput:Bool = true):Bool {
    final session = scene.cadSession(id);
    final previousOutput = session.document.outputFeatureOrNull();
    return scene.applyCadEdit(id, label, owner -> {
      final transaction = owner.document.beginTransaction();
      try {
        if (feature.document == null) {
          _ = owner.document.add(feature);
          owner.document.trackFeatureCreation(feature);
        } else {
          owner.document.setFeatureActive(feature, true);
        }
        if (publishAsOutput) owner.document.setOutputTracked(feature);
        owner.document.recompute();
        transaction.commit();
      } catch (error:Exception) {
        transaction.cancel();
        throw error;
      }
    }, owner -> {
      final transaction = owner.document.beginTransaction();
      try {
        owner.document.setFeatureActive(feature, false);
        owner.document.setOutputTracked(previousOutput);
        owner.document.recompute();
        transaction.commit();
      } catch (error:Exception) {
        transaction.cancel();
        throw error;
      }
    });
  }

  public static function selectCadFeature(scene:CadFeatureSceneSurface, id:String, feature:Feature):Int {
    final session = scene.cadSession(id);
    for (index in 0...session.document.featureCount()) {
      if (session.document.featureAt(index) != feature) continue;
      scene.selectCadFeatureKey(id + ":feature:" + index);
      return index;
    }
    throw "created CAD feature is missing from its document";
  }

  public static function setCadFeatureParameter(scene:CadFeatureSceneSurface, id:String, featureId:Int,
      parameter:String, value:Float):Void {
    final session = scene.cadSession(id);
    final feature = session.document.featureById(featureId);
    if (feature == null) throw "the feature is no longer available";
    final previous = feature.parameter(parameter).value;
    if (value == previous) return;
    if (!Math.isFinite(value)) throw "Feature parameters must be finite";
    scene.applyCadEdit(id, "Edit " + parameter, owner -> {
      final current = owner.document.featureById(featureId);
      if (current == null) throw "the feature is no longer available";
      current.parameter(parameter).set(value);
      owner.document.recompute();
    }, owner -> {
      final current = owner.document.featureById(featureId);
      if (current == null) throw "the feature is no longer available";
      current.parameter(parameter).set(previous);
      owner.document.recompute();
    });
  }

  /**
   * Writes the selected part as STEP, on the UI thread only. OCCT keeps STEP state for the whole process without locks
   * (the translator's registration, message tables and product counters), which a STEP import or rebuild uses too. A copied
   * shape also shares its faces with the shown part, and meshing that part writes to them.
   */
  public static function exportSelectedCad(scene:CadFeatureSceneSurface, path:String):Void {
    final item = scene.sceneObject(scene.selectedId) ?? throw Exception("Unknown scene object: " + scene.selectedId);
    if (!scene.isCadPart(item.id)) throw "Select a CAD part to export";
    scene.cadSession(item.id).model.exportStep(path);
  }

  public static function cadPlateParameters(scene:CadFeatureSceneSurface, id:String):CadPlateParameters {
    final model = scene.cadSession(id).model as? CadPlateModel
      ?? throw Exception('Expected CadPlateModel for "$id"');
    return model.parameters();
  }

  /** Validate and apply one named metre parameter edit on a `cad-plate` object as an undoable CAD edit. */
  public static function setCadPlateParameter(scene:CadFeatureSceneSurface, id:String, name:String,
      value:Float):Void {
    final isHoleOffset = name == CadPlateModel.HOLE_X || name == CadPlateModel.HOLE_Y;
    if (!isHoleOffset && (!value.isFinite() || value < 0.000001 || value > 1000000.0)) {
      throw "CAD dimensions must be finite and positive";
    }
    if (isHoleOffset && (!value.isFinite() || Math.abs(value) > 1000000.0)) {
      throw "Hole position must be finite";
    }
    final target = scene.sceneObject(id);
    if (target == null) throw "Unknown scene object: " + id;
    if (target.kind != "cad-plate") throw "Object is not a CAD plate";
    final values = cadPlateParameters(scene, id);
    final before:Float = switch (name) {
      case CadPlateModel.WIDTH:
        values.width;
      case CadPlateModel.HEIGHT:
        values.height;
      case CadPlateModel.THICKNESS:
        values.thickness;
      case CadPlateModel.HOLE_DIAMETER:
        values.holeDiameter;
      case CadPlateModel.HOLE_X:
        values.holeX;
      case CadPlateModel.HOLE_Y:
        values.holeY;
      default:
        throw "Unknown CAD parameter";
    };
    final next = [{name: name, value: value}];
    final previous = [{name: name, value: before}];
    scene.applyCadEdit(id, "Edit CAD parameter", session -> {
      final plate = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      plate.setMetreValues(next);
    }, session -> {
      final plate = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      plate.setMetreValues(previous);
    });
  }

  public static function setBracketHoleRadius(scene:CadFeatureSceneSurface, id:String, value:Float):Void {
    final item = scene.sceneObject(id) ?? throw Exception("Unknown scene object: " + id);
    if (item.kind != "cad-bracket") throw "Object is not a CAD bracket";
    final model = scene.cadSession(id).model as? CadBracketModel
      ?? throw Exception('Expected CadBracketModel for "$id"');
    final before = model.holeRadius();
    if (before == value) return;
    scene.applyCadEdit(id, "Edit bracket hole radius", session -> {
      final target = session.model as? CadBracketModel ?? throw Exception("Expected CadBracketModel");
      target.setHoleRadius(value);
    }, session -> {
      final target = session.model as? CadBracketModel ?? throw Exception("Expected CadBracketModel");
      target.setHoleRadius(before);
    });
  }

  public static function setBracketWallThickness(scene:CadFeatureSceneSurface, id:String, value:Float):Void {
    final item = scene.sceneObject(id) ?? throw Exception("Unknown scene object: " + id);
    if (item.kind != "cad-bracket") throw "Object is not a CAD bracket";
    final model = scene.cadSession(id).model as? CadBracketModel
      ?? throw Exception('Expected CadBracketModel for "$id"');
    final before = model.wallThickness();
    final beforeHoleRadius = model.holeRadius();
    if (before == value) return;
    scene.applyCadEdit(id, "Edit bracket wall thickness", session -> {
      final target = session.model as? CadBracketModel ?? throw Exception("Expected CadBracketModel");
      target.setWallThickness(value);
    }, session -> {
      final target = session.model as? CadBracketModel ?? throw Exception("Expected CadBracketModel");
      target.setWallThickness(before);
      target.setHoleRadius(beforeHoleRadius);
    });
  }

  public static function canAddHoleOnSelectedFace(scene:CadFeatureSceneSurface):Bool {
    final item = scene.sceneObject(scene.selectedId);
    return item != null && item.kind == "cad-plate" && scene.selectedCadFaceIndex >= 0;
  }

  public static function addHoleOnSelectedFace(scene:CadFeatureSceneSurface, diameter:Float = 0.008):Bool {
    if (!canAddHoleOnSelectedFace(scene)) return false;
    final id = scene.selectedId;
    final faceIndex = scene.selectedCadFaceIndex;
    final x = scene.selectedCadFaceX;
    final y = scene.selectedCadFaceY;
    var edit:Null<CadPlateHoleEdit> = null;
    return scene.applyCadEdit(id, "Add through hole", session -> {
      final model = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      final currentEdit = edit;
      if (currentEdit == null) edit = model.addThroughHole(faceIndex, x, y, diameter);
      else model.setHoleEditActive(currentEdit, true);
    }, session -> {
      final currentEdit = edit;
      if (currentEdit == null) throw "CAD hole edit was not created";
      final model = session.model as? CadPlateModel ?? throw Exception("Expected CadPlateModel");
      model.setHoleEditActive(currentEdit, false);
    });
  }

  public static function partCollisionBounds(scene:CadFeatureSceneSurface,
      id:String):Null<{
        center:Array<Float>,
        halfExtents:Array<Float>
      }> {
    if (!scene.isCadPart(id)) return null;
    final bounds = scene.cadSession(id).collisionBounds;
    return bounds == null ? null : {
      center: [bounds.center.x, bounds.center.y, bounds.center.z],
      halfExtents: [bounds.halfExtents.x, bounds.halfExtents.y, bounds.halfExtents.z]
    };
  }

  public static function drawingPartKey(scene:CadFeatureSceneSurface):Null<String> {
    final openPart = scene.activePart();
    if (openPart == null) return null;
    final doc = openPart.current.partDocument;
    if (doc == null) return null;
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    return "hxon:" + openPart.revision + ":" + id;
  }

  public static function drawingPartExtract(scene:CadFeatureSceneSurface):std.Result<Null<DrawingPartInput>, String> {
    final openPart = scene.activePart();
    if (openPart == null) return Ok(null);
    final doc = openPart.current.partDocument;
    if (doc == null) return Err("Open part has no evaluated CAD geometry");
    final shape = doc.result();
    final label = doc.part.header.labels.length > 0 ? doc.part.header.labels[0] : (doc.part.header.id ?? "Part");
    final id = doc.part.header.id ?? label;
    final sheetMat = SheetHxon.sheetFeature(doc)?.sheet()?.material?.id ?? "";
    return Ok({
      key: "hxon:" + openPart.revision + ":" + id,
      id: id,
      label: label,
      shape: shape,
      metresPerUnit: doc.document.metresPerUnit,
      material: sheetMat
    });
  }

  public static function drawingSelectedCadKey(scene:CadFeatureSceneSurface):Null<String> {
    final selected = scene.sceneObject(scene.selectedId);
    if (selected == null || !scene.isCadPart(selected.id)) return null;
    final cad = scene.cadSession(selected.id);
    return cad.document.outputFeatureOrNull()?.currentShape() != null
      ? "cad:" + selected.id + ":" + cad.revision : null;
  }

  public static function drawingSelectedCadExtract(scene:CadFeatureSceneSurface):Null<DrawingPartInput> {
    final selected = scene.sceneObject(scene.selectedId);
    if (selected == null || !scene.isCadPart(selected.id)) return null;
    final cad = scene.cadSession(selected.id);
    final shape = cad.document.outputFeatureOrNull()?.currentShape();
    if (shape == null) return null;
    return {
      key: "cad:" + selected.id + ":" + cad.revision,
      id: selected.id,
      label: selected.label,
      shape: shape,
      metresPerUnit: cad.document.metresPerUnit,
      material: ""
    };
  }
}

/**
 * Tracks newly created sheet-metal bases so `EditorPerspectiveViewport` can offer a one-shot
 * camera tilt off the sheet's normal without importing `materia.cad.sheetmetal` directly.
 */
class SheetCameraTiltTracker {
  var sheetHistoryRevision:Int = -1;
  var shownSheetBase:Null<SheetBaseFeature> = null;
  var pendingSheetBase:Null<SheetBaseFeature> = null;

  public function new() {}

  /** Returns the new sheet base's normal once when the camera is ready to tilt, or null otherwise. */
  public function pendingNormal(scene:CadFeatureSceneSurface, cameraAnimating:Bool, blocked:Bool):Null<Vector> {
    final revision = scene.document.history.revision;
    if (revision != sheetHistoryRevision) {
      sheetHistoryRevision = revision;
      final created = CadFeatureEditing.justCreatedSheetBase(scene);
      pendingSheetBase = created == shownSheetBase ? null : created;
      if (created != null) shownSheetBase = created;
    }
    final base = pendingSheetBase;
    if (base == null || cameraAnimating) return null;
    pendingSheetBase = null;
    if (blocked || scene.hasActiveSketchEdit() || CadFeatureEditing.selectedSheetFeature(scene) != base) return null;
    return CadFeatureEditing.sheetBaseNormal(scene, base);
  }
}

/** The CAD editing surface of a scene. */
class CadSceneSurfaces {
  public static final KEY = ExtensionKey<CadPartSceneSurface>("cad.scene-surface", raw -> raw as? CadPartSceneSurface);

  /** The capability attached to `owner`, or `owner` itself when it implements the interface; null otherwise. */
  @:borrowed public static function of(owner:Null<SceneSurface>):Null<CadPartSceneSurface> {
    return owner == null ? null : owner.extensions.get(KEY) ?? (owner as? CadPartSceneSurface);
  }
}
