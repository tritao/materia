package app.editor.cad;

import app.cad.CadDocumentSession;
import app.cad.CadImportedModel;
import app.editor.ObjectKindProvider;
import app.editor.ScenePropertyProvider;
import app.ui.EditorScene;
import cadkit.scene.CadBracketModel;
import cadkit.scene.CadPartModel;
import cadkit.scene.CadPlateModel;
import cadkit.scene.CadSessionModel;
import haxeon.ui.properties.PropertyDescriptor;
import projectkit.scene.SceneObjectData;

/** CAD scene object kinds (`cad-part`, `cad-plate`, `cad-bracket`, `cad-step`, `cad-preview`) owned by `CadWorkbench`. */
class CadObjectKinds {
  static final shared:Array<ObjectKindProvider> = [
    new CadObjectKind("cad-part", "CAD", "Empty CAD part", "scene.create-part", true, true),
    new CadObjectKind("cad-plate", "CAD", "Mounting plate", "scene.create-plate", true, true),
    new CadObjectKind("cad-bracket", "CAD", "L bracket", "scene.create-bracket", true, true),
    new CadObjectKind("cad-step", "Import", "STEP part", "scene.import-step", true, true),
    new CadObjectKind("cad-preview", "", "Generated CAD preview", "", false, true)
  ];

  public static function all():Array<ObjectKindProvider> return shared.copy();
}

private class CadObjectKind implements ObjectKindProvider {
  final kind:String;
  final section:String;
  final label:String;
  final command:String;
  final cad:Bool;
  final faceHover:Bool;

  public function new(kind:String, section:String, label:String, command:String, cad:Bool, faceHover:Bool) {
    this.kind = kind;
    this.section = section;
    this.label = label;
    this.command = command;
    this.cad = cad;
    this.faceHover = faceHover;
  }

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

  public function createDefaultRecord(id:String):SceneObjectData {
    switch kind {
      case "cad-part":
        return record(id, "Part", 0.05, 0.05, 0.01, false, 0.66, 0.68, 0.72);
      case "cad-plate":
        final model = CadPlateModel.create(0.08, 0.05, 0.006, 0.012);
        final graph = model.encode();
        model.close();
        final result = record(id, "Mounting plate", 0.08, 0.05, 0.006, false, 0.34, 0.62, 0.78);
        result.cadGraph = graph;
        return result;
      case "cad-bracket":
        return record(id, "L bracket", 0.06, 0.04, 0.03, false, 0.64, 0.66, 0.70);
      default:
        throw 'Object kind "$kind" requires an external source';
    }
  }

  function record(id:String, name:String, width:Float, height:Float, depth:Float, collision:Bool, red:Float,
      green:Float, blue:Float):SceneObjectData return new SceneObjectData {
        id,
        label = name,
        type = kind,
        x = 0.0,
        y = 0.0,
        z = 0.0,
        width,
        height,
        depth,
        collisionEnabled = collision,
        dynamicBody = false,
        mass = 1.0,
        red,
        green,
        blue,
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
      return new CadDocumentSession(model);
    } catch (error:Exception) {
      model.close();
      throw error;
    }
  }

  public function properties(scene:EditorScene, id:String, prefix:String):Array<PropertyDescriptor> {
    final result:Array<PropertyDescriptor> = [];
    switch kind {
      case "cad-plate":
        result.push(scene.cadProperty(id, CadPlateModel.HOLE_DIAMETER, "Hole diameter", false, prefix));
        result.push(scene.cadProperty(id, CadPlateModel.HOLE_X, "Hole X", true, prefix));
        result.push(scene.cadProperty(id, CadPlateModel.HOLE_Y, "Hole Y", true, prefix));
      case "cad-bracket":
        result.push(scene.bracketProperty(id, "wall", "Wall thickness", model -> model.wallThickness(),
          value -> scene.setBracketWallThickness(id, value), prefix));
        result.push(scene.bracketProperty(id, "hole-radius", "Hole radius", model -> model.holeRadius(),
          value -> scene.setBracketHoleRadius(id, value), prefix));
      default:
    }
    return ScenePropertyProvider.common(scene, id, prefix, result);
  }

  public function commands(scene:EditorScene, id:String):Array<String> {
    final result:Array<String> = [];
    if (kind == "cad-part") {
      if (scene.canRollBackToSelectedFeature()) result.push("scene.roll-back-to-feature");
      if (scene.canRollForward()) result.push("scene.roll-forward");
      if (scene.canCreateSketch()) result.push("scene.create-sketch");
      if (scene.canCreateFaceSketch()) result.push("scene.create-face-sketch");
      if (scene.canCreateExtrusion()) {
        result.push("scene.create-extrusion");
        result.push("scene.create-sheet-base");
      }
      if (scene.canCreateSheetFlange()) result.push("scene.create-sheet-flange");
      if (scene.selectedSheetFeature() != null) {
        result.push("scene.export-sheet-dxf");
        result.push("scene.export-sheet-svg");
      }
      if (scene.canCreatePocket()) result.push("scene.create-pocket");
      if (scene.canCreateVerticalFillet()) result.push("scene.create-vertical-fillet");
    }
    if (kind == "cad-plate" && scene.canAddHoleOnSelectedFace()) result.push("scene.add-face-hole");
    return result;
  }
}
