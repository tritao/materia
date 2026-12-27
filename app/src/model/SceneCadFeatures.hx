package app.model;

import CadKit;
import app.core.editor.ObjectKindRegistry;
import app.ui.EditorScene;
import cadkit.Shape;
import cadkit.modeling.Vector;
import cadkit.parametric.Feature;
import cadkit.parametric.SelectionRecipe;
import cadkit.parametric.features.ConstrainedSketchFeature;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.parametric.features.PocketFeature;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadPlateModel;
import cadkit.scene.CadPlateModel.CadPlateHoleEdit;
import cadkit.sheetmetal.FlatBend;
import cadkit.sheetmetal.FlatPattern;
import cadkit.sheetmetal.SheetBaseFeature;
import cadkit.sheetmetal.SheetDrawing;
import cadkit.sheetmetal.SheetEdgeFlangeFeature;
import cadkit.sheetmetal.SheetFeature;
import cadkit.sheetmetal.SheetHxon;
import cadkit.sheetmetal.SheetMaterial;
import cadkit.sketch.edit.SketchSpace;
import cadkit.ui.SketchEditController;
import drawingkit.dxf.Drawing2D;
import drawingkit.dxf.Dxf;
import drawingkit.dxf.Svg;
import spatialkit.Millimetres;
import spatialkit.Radians;
import std.collections.ReadonlyArray;
import std.fs.Files;

/** Creates, edits and exports the features of the selected CAD part, sheet metal included, as undoable edits. */
class SceneCadFeatures {
  /** What the history calls the edit that makes a sheet base. */
  static inline final CREATE_SHEET_BASE = "Create sheet base";

  public static function canCreateFaceSketch(scene:EditorScene):Bool {
    if (scene.part != null) {
      return scene.part?.rolledBack == false && scene.part?.editingFeature == false
        && scene.part?.flatFacePicked == true;
    }
    final face = scene.selectedCadFace;
    if (scene.activeSketchEdit != null || face == null || scene.selectedCadFaceIndex < 0) return false;
    final item = scene.object(scene.selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    final output = scene.requireCadSession(scene.selectedId).document.outputFeatureOrNull();
    final shape = output?.currentShape();
    return face.surfaceKind() == CadKit.SurfaceKind.Plane
      && shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0;
  }

  public static function createFaceSketch(scene:EditorScene):Bool {
    if (!canCreateFaceSketch(scene)) return false;
    final project = scene.part;
    if (project != null) return project.beginFaceSketch(scene.pickedFace?.index ?? -1);
    final face = scene.selectedCadFace;
    if (face == null) return false;
    final id = scene.selectedId;
    final session = scene.requireCadSession(id);
    final support = session.document.outputFeatureOrNull();
    if (support == null) return false;
    final supportShape = support.currentShape();
    if (supportShape == null) return false;
    final normal = Vector.fromNative(face.faceNormal()).normalized();
    final xDirection = cadkit.sketch.FaceWorkplane.xForNormal(normal);
    final fallback = cadkit.sketch.FaceWorkplane.selectionForFace(supportShape, face, normal);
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

  public static function canCreateSheetBase(scene:EditorScene):Bool {
    final part = scene.part;
    if (part != null) return part.canAddSheetBase();
    return canCreateExtrusion(scene);
  }

  public static function createSheetBase(scene:EditorScene, stock:SheetMaterial):Bool {
    final part = scene.part;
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
  public static function justCreatedSheetBase(scene:EditorScene):Null<SheetBaseFeature> {
    final history = scene.document.history;
    if (history.canRedo || history.undoLabel() != CREATE_SHEET_BASE) return null;
    return selectedSheetFeature(scene) as? SheetBaseFeature;
  }

  /** The unit normal in the world of the flat faces of `base`, a feature of the selected part. */
  public static function sheetBaseNormal(scene:EditorScene, base:SheetBaseFeature):Vector {
    final item = scene.requiredObject(scene.selectedId);
    var rotation:Null<Array<Float>> = item.rotation;
    if (rotation != null && rotation.length != 4) rotation = null;
    return SketchSpace(base.source.workplane(), base.source.sketch().units, null, rotation).worldNormal();
  }

  public static function selectedSheetFeature(scene:EditorScene):Null<SheetFeature> {
    final part = scene.part;
    if (part != null) {
      final doc = part.current.partDocument;
      return doc == null ? null : SheetHxon.sheetFeature(doc);
    }
    if (scene.object(scene.selectedId) == null
      || !EditorScene.isCadKind(scene.requiredObject(scene.selectedId).kind)) {
      return null;
    }
    final feature = scene.selectedCadFeature(scene.selectedId) as? SheetFeature;
    return feature != null && feature.active ? feature : null;
  }

  public static function activeSheetFlatOverlay(scene:EditorScene):Null<{
    item:app.ui.EditorScene.EditorSceneObject,
    flat:FlatPattern
  }> {
    final part = scene.part;
    if (part != null) {
      if (!part.sheetFlatView) return null;
      final flat = part.sheetFlatPattern();
      final item = flat == null ? null : scene.object(part.objectId);
      return flat == null || item == null ? null : {item: item, flat: flat};
    }
    if (selectedSheetFeature(scene) == null || !scene.cadSession(scene.selectedId).sheetFlatView) return null;
    return {item: scene.requiredObject(scene.selectedId), flat: selectedSheetFlatPattern(scene)};
  }

  public static function formatBendTable(bends:ReadonlyArray<FlatBend>):Array<String> {
    final lines:Array<String> = ["Bend · direction · angle (deg) · radius (mm) · allowance (mm) · length (mm)"];
    for (bend in bends) {
      lines.push("B" + bend.id + " · " + (bend.up() ? "up" : "down") + " · "
        + '${Radians.of(bend.angle).toDegrees().value.roundTo(2)}' + " · "
        + '${bend.innerRadius.roundTo(2)}' + " · "
        + '${bend.allowance.roundTo(2)}' + " · "
        + '${bend.length().roundTo(2)}');
    }
    return lines;
  }

  public static function canCreateSheetFlange(scene:EditorScene):Bool {
    final part = scene.part;
    if (part != null) return part.canAddSheetFlange();
    return scene.activeSketchEdit == null
      && scene.selectedCadFace != null && selectedSheetFeature(scene) != null
      && !scene.requireCadSession(scene.selectedId).sheetFlatView;
  }

  public static function createSheetFlange(scene:EditorScene, length:Millimetres, angle:Radians,
      radius:Millimetres):Bool {
    if (!canCreateSheetFlange(scene)) return false;
    final part = scene.part;
    if (part != null) {
      return switch part.addSheetFlange(length.value, Radians.of(angle.value).toDegrees().value, radius.value) {
        case Ok(ok): ok;
        case Err(reason): throw Exception(reason);
      };
    }
    final source = selectedSheetFeature(scene);
    final face = scene.selectedCadFace;
    if (source == null || face == null) return false;
    final edge = cadkit.sheetmetal.SheetEdgeReference.fromFace(source.sheet(), face);
    final feature = SheetEdgeFlangeFeature(source, [edge], length.value, angle.value, radius.value);
    if (!addCadFeature(scene, scene.selectedId, "Create sheet flange", feature)) return false;
    selectCadFeature(scene, scene.selectedId, feature);
    scene.clearSelectedCadFace();
    scene.refreshSelectionRevision();
    return true;
  }

  public static function selectedSheetFlatPattern(scene:EditorScene):FlatPattern {
    final part = scene.part;
    if (part != null) return part.sheetFlatPattern() ?? throw "Select a sheet feature";
    final feature = selectedSheetFeature(scene);
    if (feature == null) throw "Select a sheet feature";
    return scene.requireCadSession(scene.selectedId).sheetFlatPattern(feature);
  }

  public static function setSelectedSheetFlatView(scene:EditorScene, flat:Bool):Void {
    final part = scene.part;
    if (part != null) {
      part.setSheetFlatView(flat);
      return;
    }
    if (selectedSheetFeature(scene) == null) throw "Select a sheet feature";
    scene.requireCadSession(scene.selectedId).setSheetFlatView(flat);
    scene.clearSelectedCadFace();
    scene.syncCadSession(scene.selectedId);
    scene.refreshSelectionRevision();
  }

  public static function selectedSheetBends(scene:EditorScene):ReadonlyArray<FlatBend> {
    return selectedSheetFlatPattern(scene).bends();
  }

  public static function exportSelectedSheet(scene:EditorScene, path:String, svg:Bool = false):Void
    switch saveDrawing(selectedSheetDrawing(scene), path, svg) {
      case Ok():
      case Err(reason): throw Exception(reason);
    }

  /** The selected sheet's flat drawing: plain lines, arcs and text of its own, which no edit of the part changes. */
  public static function selectedSheetDrawing(scene:EditorScene):Drawing2D
    return SheetDrawing.of(selectedSheetFlatPattern(scene));

  /** Encodes and writes a drawing. It reads no scene and calls no CAD kernel, so a worker thread may run it. */
  public static function saveDrawing(drawing:Drawing2D, path:String, svg:Bool):std.Result<Void, String>
    return switch Files.writeAtomicText(path, svg ? Svg.write(drawing) : Dxf.write(drawing)) {
      case Ok(): Ok();
      case Err(error): Err('Could not write $path: ${error.describe()}');
    }

  public static function canCreateExtrusion(scene:EditorScene):Bool {
    if (scene.activeSketchEdit != null) return false;
    final item = scene.object(scene.selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    final feature = scene.selectedCadFeature(scene.selectedId);
    return feature != null && feature.active && feature.currentShape() != null && (feature is ConstrainedSketchFeature);
  }

  public static function createExtrusion(scene:EditorScene):Bool {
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

  public static function setExtrusionDepth(scene:EditorScene, id:String, featureId:Int, depth:Float):Void {
    final session = scene.requireCadSession(id);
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

  public static function canCreatePocket(scene:EditorScene):Bool {
    if (scene.activeSketchEdit != null) return false;
    final item = scene.object(scene.selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    final feature = scene.selectedCadFeature(scene.selectedId);
    return feature != null && feature.active && (feature is ConstrainedSketchFeature)
      && feature.supportFaceReference != null && feature.currentShape() != null;
  }

  public static function createPocket(scene:EditorScene):Bool {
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

  public static function canCreateVerticalFillet(scene:EditorScene):Bool {
    if (scene.activeSketchEdit != null) return false;
    final item = scene.object(scene.selectedId);
    if (item == null || !ObjectKindRegistry.require(item.kind).supportsSketchEdit()) return false;
    final output = scene.requireCadSession(scene.selectedId).document.outputFeatureOrNull();
    final shape = output?.currentShape();
    return shape != null && shape.subshapeCount(CadKit.ShapeKind.Solid) > 0 && verticalEdgeCount(shape) > 0;
  }

  public static function createVerticalFillet(scene:EditorScene, radius:Float = 0.5):Bool {
    if (!canCreateVerticalFillet(scene)) return false;
    if (!Math.isFinite(radius) || radius <= 0) throw "Fillet radius must be finite and positive";
    final session = scene.requireCadSession(scene.selectedId);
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

  public static function setFilletRadius(scene:EditorScene, id:String, featureId:Int, radius:Float):Void {
    final session = scene.requireCadSession(id);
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

  public static function addCadFeature(scene:EditorScene, id:String, label:String, feature:Feature,
      publishAsOutput:Bool = true):Bool {
    final session = scene.requireCadSession(id);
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

  public static function selectCadFeature(scene:EditorScene, id:String, feature:Feature):Int {
    final session = scene.requireCadSession(id);
    for (index in 0...session.document.featureCount()) {
      if (session.document.featureAt(index) != feature) continue;
      scene.selection.selectedFeatureKey = id + ":feature:" + index;
      return index;
    }
    throw "created CAD feature is missing from its document";
  }

  public static function setCadFeatureParameter(scene:EditorScene, id:String, featureId:Int, parameter:String,
      value:Float):Void {
    final session = scene.requireCadSession(id);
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
  public static function exportSelectedCad(scene:EditorScene, path:String):Void {
    final item = scene.requiredObject(scene.selectedId);
    if (!EditorScene.isCadKind(item.kind)) throw "Select a CAD part to export";
    scene.requireCadSession(item.id).model.exportStep(path);
  }

  public static function setBracketHoleRadius(scene:EditorScene, id:String, value:Float):Void {
    if (scene.requiredObject(id).kind != "cad-bracket") throw "Object is not a CAD bracket";
    final model = scene.cadBracketModel(id);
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

  public static function setBracketWallThickness(scene:EditorScene, id:String, value:Float):Void {
    if (scene.requiredObject(id).kind != "cad-bracket") throw "Object is not a CAD bracket";
    final model = scene.cadBracketModel(id);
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

  public static function canAddHoleOnSelectedFace(scene:EditorScene):Bool {
    final item = scene.object(scene.selectedId);
    return item != null && item.kind == "cad-plate" && scene.selectedCadFaceIndex >= 0;
  }

  public static function addHoleOnSelectedFace(scene:EditorScene, diameter:Float = 0.008):Bool {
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
}

/**
 * Tracks newly created sheet-metal bases so `EditorPerspectiveViewport` can offer a one-shot
 * camera tilt off the sheet's normal without importing `cadkit.sheetmetal` directly.
 */
class SheetCameraTiltTracker {
  var sheetHistoryRevision:Int = -1;
  var shownSheetBase:Null<SheetBaseFeature> = null;
  var pendingSheetBase:Null<SheetBaseFeature> = null;

  public function new() {}

  /** Returns the new sheet base's normal once when the camera is ready to tilt, or null otherwise. */
  public function pendingNormal(scene:EditorScene, cameraAnimating:Bool, blocked:Bool):Null<Vector> {
    final revision = scene.document.history.revision;
    if (revision != sheetHistoryRevision) {
      sheetHistoryRevision = revision;
      final created = SceneCadFeatures.justCreatedSheetBase(scene);
      pendingSheetBase = created == shownSheetBase ? null : created;
      if (created != null) shownSheetBase = created;
    }
    final base = pendingSheetBase;
    if (base == null || cameraAnimating) return null;
    pendingSheetBase = null;
    if (blocked || scene.hasActiveSketchEdit() || SceneCadFeatures.selectedSheetFeature(scene) != base) return null;
    return SceneCadFeatures.sheetBaseNormal(scene, base);
  }
}
