package materia.machine.extrusion.ui;

import materia.assembly.AssemblyFrames;
import materia.cad.scene.CadModelDimensions;
import materia.cad.ui.CadDocumentSession;
import materia.cad.ui.CadPartCreation;
import materia.machine.catalog.MotedisCatalog;
import materia.machine.extrusion.ExtrusionAccessory;
import materia.machine.extrusion.ExtrusionLibrary;
import materia.machine.extrusion.ExtrusionMount.ExtrusionSlotMate;
import materia.machine.extrusion.ui.ExtrusionPlacement.ExtrusionSceneSurface;
import materia.project.scene.SceneObjectData;
import materia.spatial.Millimetres;

/** Scene editing hooks needed to insert, import, mount, resize, and detach extrusion objects. */
interface ExtrusionEditingSurface extends ExtrusionSceneSurface {
  public function allocateSceneId(prefix:String):String;
  public function addSceneRecord(label:String, record:SceneObjectData):Bool;
  public function applyCadEdit(id:String, label:String, redo:(CadDocumentSession) -> Void,
      undo:(CadDocumentSession) -> Void):Bool;
  public function notifyExtrusionSelection(id:String):Void;
}

/** Authored STEP/supplier imports and extrusion library mutations operating on `ExtrusionEditingSurface`. */
class ExtrusionEditing {
  public static function importStep(s:ExtrusionEditingSurface, path:String, ?supplierId:String):Bool {
    if (!s.canCreate()) return false;
    final supplier = supplierId == null ? null : MotedisCatalog.product(supplierId);
    final id = s.allocateSceneId("step");
    final record = CadPartCreation.importStepRecord(id, path, supplier?.name,
      supplier == null ? null : model -> CadExtrusionModel.writeSupplierProduct(model, supplier));
    return s.addSceneRecord("Import STEP", record);
  }

  /** Insert a library part through the same membership edit used by authored CAD. */
  public static function insertExtrusion(s:ExtrusionEditingSurface, partId:String, length:Float,
      ?slotMate:ExtrusionSlotMate):Bool {
    if (!s.canCreate()) return false;
    final component = ExtrusionLibrary.component(partId, length);
    var pose = AssemblyFrames.identity();
    if (slotMate != null) {
      final accessory = component as? ExtrusionAccessory
        ?? throw Exception("Choose an accessory to mount");
      pose = s.extrusionPlacementRef().frame(accessory, slotMate);
    }
    final model = CadExtrusionModel.create(partId, length);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer model.close();
      if (slotMate != null) model.setSlotMate(slotMate);
      graph = model.encode();
      dimensions = model.sceneDimensions();
    }
    final id = s.allocateSceneId("extrusion");
    final record = SceneObjectData {
      id,
      label = component.designation,
      type = ExtrusionObjectKind.KIND,
      x = Millimetres.of(pose.x).toMetres().value,
      y = Millimetres.of(pose.y).toMetres().value,
      z = Millimetres.of(pose.z).toMetres().value,
      rotation = [pose.qx, pose.qy, pose.qz, pose.qw],
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.68,
      green = 0.71,
      blue = 0.76,
      visible = true,
      cadGraph = graph
    };
    return s.addSceneRecord("Insert extrusion library part", record);
  }

  public static function importSupplierHardware(s:ExtrusionEditingSurface, path:String, productId:String):Bool {
    if (!s.canCreate()) return false;
    final imported = CadExtrusionModel.createSupplierHardware(path, productId);
    var graph:String;
    var dimensions:CadModelDimensions;
    {
      defer imported.close();
      graph = imported.encode();
      dimensions = imported.sceneDimensions();
    }
    final id = s.allocateSceneId("supplier-hardware");
    final record = SceneObjectData {
      id,
      label = MotedisCatalog.product(productId).name,
      type = ExtrusionObjectKind.KIND,
      x = 0.0,
      y = 0.0,
      z = 0.0,
      width = dimensions.width,
      height = dimensions.height,
      depth = dimensions.depth,
      collisionEnabled = false,
      dynamicBody = false,
      mass = 1.0,
      red = 0.68,
      green = 0.71,
      blue = 0.76,
      visible = true,
      cadGraph = graph
    };
    return s.addSceneRecord("Import verified supplier hardware", record);
  }

  public static function mountExtrusion(s:ExtrusionEditingSurface, id:String, after:ExtrusionSlotMate):Bool {
    final placement = s.extrusionPlacementRef();
    final model = placement.model(id);
    if (model == null) throw "Select an extrusion accessory";
    final accessory = model.component() as? ExtrusionAccessory
      ?? throw Exception("Select an accessory");
    placement.frame(accessory, after);
    final before = model.slotMate();
    return s.applyCadEdit(id, "Mount extrusion accessory", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(after);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
    });
  }

  public static function setExtrusionLength(s:ExtrusionEditingSurface, id:String, value:Float):Void {
    final item = s.sceneObject(id);
    if (item == null) throw "Unknown scene object: " + id;
    if (item.kind != ExtrusionObjectKind.KIND) throw "Select a library extrusion";
    final model = s.cadModelFor(id) as? CadExtrusionModel
      ?? throw Exception('Expected CadExtrusionModel for "$id"');
    final previous = model.length();
    if (previous == null) throw "This accessory has no cut length";
    final previousLength = previous;
    if (previousLength == value) return;
    if (!Math.isFinite(value) || value <= 0) throw "Cut length must be finite and positive";
    final placement = s.extrusionPlacementRef();
    placement.validateLength(id, value);
    s.applyCadEdit(id, "Change extrusion length", session -> {
      placement.validateLength(id, value);
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setLength(value);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setLength(previousLength);
    });
  }

  public static function setExtrusionSlotDistance(s:ExtrusionEditingSurface, id:String, distance:Float):Void {
    final placement = s.extrusionPlacementRef();
    final model = placement.model(id);
    if (model == null) throw "Select a mounted accessory";
    final before = model.slotMate();
    if (before == null) throw "This accessory is not mounted";
    if (before.end != null) throw "End caps follow the selected cut end";
    final after:ExtrusionSlotMate = {
      parent: before.parent,
      face: before.face,
      slot: before.slot,
      distance: distance
    };
    final accessory = model.component() as? ExtrusionAccessory
      ?? throw Exception("Select an accessory");
    placement.frame(accessory, after);
    s.applyCadEdit(id, "Move accessory along slot", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(after);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
    });
  }

  public static function detachExtrusion(s:ExtrusionEditingSurface, id:String):Bool {
    final model = s.extrusionPlacementRef().model(id);
    if (model == null) return false;
    final before = model.slotMate();
    if (before == null) return false;
    return s.applyCadEdit(id, "Detach extrusion accessory", session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(null);
      s.notifyExtrusionSelection(id);
    }, session -> {
      final target = session.model as? CadExtrusionModel ?? throw Exception("Expected CadExtrusionModel");
      target.setSlotMate(before);
      s.notifyExtrusionSelection(id);
    });
  }
}
