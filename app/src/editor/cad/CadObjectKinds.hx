package app.editor.cad;

import app.core.editor.ObjectKindAction;
import app.core.editor.ObjectKindProvider;
import app.core.ui.SceneSurface;
import app.editor.ScenePropertyProvider;
import app.model.SceneCadFeatures;
import app.model.ScenePropertyFields;
import app.ui.EditorScene;
import cadkit.parametric.features.ExtrudeFeature;
import cadkit.parametric.features.FilletFeature;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadPartModel;
import cadkit.scene.CadPlateModel;
import cadkit.scene.CadSessionModel;
import cadkit.ui.CadDocumentSession;
import cadkit.ui.CadImportedModel;
import cadkit.ui.CadObjectKindProvider;
import haxeon.ui.icons.IconName;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyDescriptorOptions;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import projectkit.scene.SceneObjectData;

/** CAD scene object kinds (`cad-part`, `cad-plate`, `cad-bracket`, `cad-step`, `cad-preview`) owned by `CadWorkbench`. */
class CadObjectKinds {
  static final shared:Array<ObjectKindProvider> = [
    CadObjectKind("cad-part", "CAD", "Empty CAD part", "scene.create-part", true, true),
    CadObjectKind("cad-plate", "CAD", "Mounting plate", "scene.create-plate", true, true),
    CadObjectKind("cad-bracket", "CAD", "L bracket", "scene.create-bracket", true, true),
    CadObjectKind("cad-step", "Import", "STEP part", "scene.import-step", true, true),
    CadObjectKind("cad-preview", "", "Generated CAD preview", "", false, true)
  ];

  public static function all():Array<ObjectKindProvider> return shared.copy();

  /** Appends read-only supplier metadata rows for imported STEP or supplier extrusion models. */
  public static function appendSupplierProperties(scene:EditorScene, id:String, prefix:String,
      correspondence:String, result:Array<PropertyDescriptor>):Void {
    final model = scene.cadSession(id).model;
    if (!(model is CadImportedModel)) return;
    final product = machinekit.ui.CadExtrusionModel.readSupplierProduct(model);
    if (product == null) return;
    final supplierOptions = PropertyDescriptorOptions {category = "Supplier", readOnly = true};
    function field(key:String, label:String, text:String):Void result.push(PropertyDescriptor(prefix + key, label,
      PropertyType.Text, () -> PropertyValue.Text(text), (_, _) -> {}, supplierOptions));
    field("supplier-sku", "Motedis SKU", product.sku);
    field("supplier-article", "Article number", product.articleNumber);
    field("supplier-url", "Product page", product.productUrl);
    field("supplier-cad", "CAD correspondence", correspondence);
  }
}

private typedef DefaultCadRecordSpec = {
  final name:String;
  final width:Float;
  final height:Float;
  final depth:Float;
  final collision:Bool;
  final red:Float;
  final green:Float;
  final blue:Float;
}

private class CadObjectKind implements CadObjectKindProvider {

  public function new(final kind:String, final section:String, final label:String, final command:String, final cad:Bool,
      final faceHover:Bool) {}

  public function id():String return kind;
  public function addSection():String return section;
  public function addLabel():String return label;
  public function addCommand():String return command;
  public function isCad():Bool return cad;
  public function supportsFaceHover():Bool return faceHover;
  public function supportsEdgeHover():Bool return faceHover;
  public function hasGeneratedGeometry():Bool return kind == "cad-preview";
  public function supportsSketchEdit():Bool return kind == "cad-part";
  public function isPrimitive():Bool return false;
  public function showsDimensions():Bool return kind != "cad-step" && kind != "cad-part";

  public function createDefaultRecord(id:String):SceneObjectData {
    switch kind {
      case "cad-part":
        return record(id, {
          name: "Part",
          width: 0.05,
          height: 0.05,
          depth: 0.01,
          collision: false,
          red: 0.66,
          green: 0.68,
          blue: 0.72
        });
      case "cad-plate":
        final model = CadPlateModel.create(0.08, 0.05, 0.006, 0.012);
        final graph = model.encode();
        model.close();
        final result = record(id, {
          name: "Mounting plate",
          width: 0.08,
          height: 0.05,
          depth: 0.006,
          collision: false,
          red: 0.34,
          green: 0.62,
          blue: 0.78
        });
        result.cadGraph = graph;
        return result;
      case "cad-bracket":
        return record(id, {
          name: "L bracket",
          width: 0.06,
          height: 0.04,
          depth: 0.03,
          collision: false,
          red: 0.64,
          green: 0.66,
          blue: 0.70
        });
      default:
        throw 'Object kind "$kind" requires an external source';
    }
  }

  function record(id:String, spec:DefaultCadRecordSpec):SceneObjectData return SceneObjectData {
    id,
    label = spec.name,
    type = kind,
    x = 0.0,
    y = 0.0,
    z = 0.0,
    width = spec.width,
    height = spec.height,
    depth = spec.depth,
    collisionEnabled = spec.collision,
    dynamicBody = false,
    mass = 1.0,
    red = spec.red,
    green = spec.green,
    blue = spec.blue,
    visible = true
  };

  public function createCadSession(graph:Null<String>, width:Float, height:Float,
      depth:Float):Null<CadDocumentSession> {
    if (!cad) return null;
    final model:CadSessionModel = switch kind {
      case "cad-step":
        if (graph == null) throw "Imported STEP object has no persisted source graph";
        CadImportedModel.decode(graph);
      case "cad-part":
        graph == null ? CadPartModel.createEmpty() : CadPartModel.decode(graph);
      case "cad-bracket":
        graph == null ? CadBracketModel.create(width, height, depth) : CadBracketModel.decode(graph);
      case "cad-plate":
        graph == null ? CadPlateModel.create(width, height, depth,
          Math.min(0.012, Math.min(width, height) * 0.5)) : CadPlateModel.decode(graph);
      default:
        throw "Unknown CAD object kind: " + kind;
    };
    try {
      return CadDocumentSession(model);
    } catch (error:Exception) {
      model.close();
      throw error;
    }
  }

  public function properties(surface:SceneSurface, id:String, prefix:String):Array<PropertyDescriptor> {
    final scene = surface as? EditorScene;
    if (scene == null) return surface.commonProperties(id, prefix, []);
    final result:Array<PropertyDescriptor> = [];
    if (kind == "cad-step") {
      CadObjectKinds.appendSupplierProperties(scene, id, prefix, "User-selected STEP; not independently verified",
        result);
    }
    switch kind {
      case "cad-plate":
        result.push(ScenePropertyFields.cadProperty(scene, id, CadPlateModel.HOLE_DIAMETER, "Hole diameter", false,
          prefix));
        result.push(ScenePropertyFields.cadProperty(scene, id, CadPlateModel.HOLE_X, "Hole X", true, prefix));
        result.push(ScenePropertyFields.cadProperty(scene, id, CadPlateModel.HOLE_Y, "Hole Y", true, prefix));
      case "cad-bracket":
        result.push(ScenePropertyFields.bracketProperty(scene, id, "wall", "Wall thickness",
          model -> model.wallThickness(), value -> scene.setBracketWallThickness(id, value), prefix));
        result.push(ScenePropertyFields.bracketProperty(scene, id, "hole-radius", "Hole radius",
          model -> model.holeRadius(), value -> scene.setBracketHoleRadius(id, value), prefix));
      default:
    }
    ScenePropertyFields.appendSheetProperties(scene, result, id, prefix);
    final selectedFeature = scene.selectedCadFeature(id);
    if (selectedFeature is ExtrudeFeature && selectedFeature.active) {
      if (selectedFeature.amount != null) {
        result.push(ScenePropertyFields.extrusionDepthProperty(scene, id, selectedFeature.id.toInt(), prefix));
      }
    }
    if (selectedFeature != null && selectedFeature.active && (selectedFeature is FilletFeature)) {
      result.push(ScenePropertyFields.filletRadiusProperty(scene, id, selectedFeature.id.toInt(), prefix));
    }
    final sketchEdit = scene.activeSketchEdit;
    if (sketchEdit != null && scene.activeSketchObjectId == id) {
      ScenePropertyFields.appendSketchDraftProperties(scene, result, sketchEdit, prefix);
    }
    return ScenePropertyProvider.common(scene, id, prefix, result);
  }

  public function commands(surface:SceneSurface, id:String):Array<String> {
    final scene = surface as? EditorScene;
    if (scene == null) return [];
    final result = [for (action in commandActions(surface, id)) action.commandId];
    if (kind == "cad-plate" && scene.canAddHoleOnSelectedFace()) result.push("scene.add-face-hole");
    return result;
  }

  public function commandActions(surface:SceneSurface, _id:String):Array<ObjectKindAction> {
    final scene = surface as? EditorScene;
    if (scene == null) return [];
    final actions:Array<ObjectKindAction> = [];
    if (kind == "cad-part") {
      if (scene.canRollBackToSelectedFeature()) {
        actions.push(ObjectKindAction("roll-back-to-feature", "scene.roll-back-to-feature", "Roll back to here",
          IconName.Undo));
      }
      if (scene.canRollForward()) {
        actions.push(ObjectKindAction("roll-forward", "scene.roll-forward", "Roll forward", IconName.Redo));
      }
      if (scene.canCreateSketch()) {
        actions.push(ObjectKindAction("create-sketch", "scene.create-sketch", "Create sketch", IconName.Plus));
      }
      if (scene.canCreateFaceSketch()) {
        actions.push(ObjectKindAction("create-face-sketch", "scene.create-face-sketch", "Sketch on face",
          IconName.Plus));
      }
      if (scene.canCreateExtrusion()) {
        actions.push(ObjectKindAction("create-extrusion", "scene.create-extrusion", "Extrude", IconName.Plus));
        actions.push(ObjectKindAction("create-sheet-base", "scene.create-sheet-base", "Create sheet base",
          IconName.Plus));
      }
      if (SceneCadFeatures.canCreateSheetFlange(scene)) {
        actions.push(ObjectKindAction("create-sheet-flange", "scene.create-sheet-flange", "Create edge flange",
          IconName.Plus));
      }
      if (SceneCadFeatures.selectedSheetFeature(scene) != null) {
        actions.push(ObjectKindAction("scene.export-sheet-dxf", "scene.export-sheet-dxf", "Export flat DXF",
          IconName.Save));
        actions.push(ObjectKindAction("scene.export-sheet-svg", "scene.export-sheet-svg", "Export flat SVG",
          IconName.Save));
      }
      if (scene.canCreatePocket()) {
        actions.push(ObjectKindAction("create-pocket", "scene.create-pocket", "Pocket", IconName.Plus));
      }
      if (scene.canCreateVerticalFillet()) {
        actions.push(ObjectKindAction("create-vertical-fillet", "scene.create-vertical-fillet",
          "Fillet vertical edges", IconName.Plus));
      }
    }
    return actions;
  }
}
