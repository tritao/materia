package materia.machine.ui;

import app.core.ui.ForwardingSceneRenderHost;
import app.core.ui.SceneEditSurface;
import materia.machine.ui.StockSimulationKind.StockSimulationSceneSurface;
import std.Observable;

/** Stock simulation objects of one editable scene. */
class EditorStockScene extends ForwardingSceneRenderHost implements StockSimulationSceneSurface implements Observable {
  public function new(final scene:SceneEditSurface) {
    super(scene);
  }

  public function canCreate():Bool return scene.canCreate();
  public function createStockSimulation(?source:String,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool
    return scene.createDefault(StockSimulationKind.KIND, "stock", "Create stock simulation",
      record -> {
        if (source != null) record.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
      });
  public function setStockSimulationSource(id:String, source:Null<String>,
      ?size:{width:Float, height:Float, depth:Float}, ?label:String):Bool {
    final item = scene.objectRecord(id);
    if (item == null) throw 'Scene object "$id" does not exist';
    if (item.type != StockSimulationKind.KIND) throw 'Scene object "$id" is not a stock simulation';
    final after = scene.records();
    for (record in after) {
      if (record.id == id) {
        record.setExtension(StockSimulationKind.SOURCE_EXTENSION_KEY, source);
        if (size != null) {
          record.width = size.width;
          record.height = size.height;
          record.depth = size.depth;
        }
        if (label != null && label != "") record.label = label;
        break;
      }
    }
    return scene.replaceRecordsWithUndo("Change stock simulation source", after, id, 256);
  }
  public function setStockSimulationPosition(id:String, position:Int):Void
    StockSimulationRenderContributor.setPosition(this, id, position);
  public function setStockSimulationColouring(id:String, mode:String):Void
    StockSimulationRenderContributor.setColouring(this, id, mode);
}
