package app.workbench;

import app.scene.EditorScene;
import app.scene.ScenePresentation;
import materia.cad.ui.CosmeticThreadPresentation;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadHost;
import materia.cad.ui.CosmeticThreadPresentation.CosmeticThreadItem;
import materia.cad.ui.SourceFacePresentation.SourceFaceHost;
import materia.cad.ui.SourceFacePresentation.SourceFaceTarget;
import materia.scene.Geometry;
import materia.scene.GeometryData;
import materia.scene.Material;
import materia.scene.MaterialData;
import materia.scene.NodeId;
import materia.scene.Scene;
import materia.scene.Transform;

/** The scene as the cosmetic-thread overlays read it. */
class SceneCosmeticThreadHost implements CosmeticThreadHost {
  public function new(final owner:EditorScene) {}

  @:borrowed public function scene():Scene return owner.scene;

  public function contentRevision():Int return owner.contentRevision;

  public function items():Array<CosmeticThreadItem> {
    final result:Array<CosmeticThreadItem> = [];
    for (item in owner.items()) {
      var source:Null<GeometryData> = null;
      if (owner.isCadKind(item.kind)) {
        final session = owner.cad.cadSessions.get(item.id);
        if (session != null) source = session.geometry();
      } else if (item.kind == "cad-preview" && item.meshSnapshot != null) {
        source = owner.previewGeometry(item.meshSnapshot);
      }
      final entry = CosmeticThreadPresentation.itemIfDetailed({
        id: item.id,
        red: item.red,
        green: item.green,
        blue: item.blue,
        appearance: item.appearance,
        kind: item.kind,
        geometry: source,
        parentNode: owner.runtimeFor(item.id).node
      });
      if (entry != null) result.push(entry);
    }
    return result;
  }

  public function materialFor(item:CosmeticThreadItem):MaterialData
    return ScenePresentation.materialFor(item.red, item.green, item.blue, item.appearance, item.kind);

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function mapNode(node:NodeId, id:String):Void owner.bridge.mapNode(node, id);

  public function unmapNode(node:NodeId):Void owner.bridge.unmapNode(node);

  public function publishContent():Void owner.publish(null, false);

  public function publishRuntimeNodes(nodes:Array<NodeId>):Void owner.publishRuntimeNodes(nodes);
}

/** The scene as the source-face highlights read it. */
class SceneSourceFaceHost implements SourceFaceHost {
  public function new(final owner:EditorScene, final detailNode:(String, Int) -> Null<NodeId>) {}

  @:borrowed public function scene():Scene return owner.scene;

  public function selectionMaterial():Material return owner.presentation.selectionMaterial;

  public function targets():Array<SourceFaceTarget> {
    final selected = owner.sourceSelection;
    final project = owner.cad.part;
    final result:Array<SourceFaceTarget> = [];
    if (project != null) {
      final focus = project.focusedStep;
      if (focus != null) result.push({id: project.objectId, label: focus.id, faces: project.highlightedFaces});
    } else if (selected != null) {
      for (feature in selected()) {
        result.push({
          id: "project:" + feature.occurrence,
          label: feature.id,
          faces: feature.whole ? [-1] : feature.faces
        });
      }
    }
    return result;
  }

  public function meshSnapshot(id:String):Null<String> return owner.object(id)?.meshSnapshot;

  public function previewMeshSnapshot(id:String):Null<String> {
    final item = owner.object(id);
    return item == null || item.kind != "cad-preview" ? null : item.meshSnapshot;
  }

  public function previewFaceGeometry(snapshot:String, face:Int):Null<GeometryData>
    return owner.previewGeometry(snapshot).subelementGeometry(face);

  public function runtimeGeometry(id:String):Geometry return owner.runtimeFor(id).geometry;

  public function worldTransform(id:String):Transform return owner.info(id).worldTransform();

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function cosmeticFaceNode(id:String, face:Int):Null<NodeId> return detailNode(id, face);

  public function publish():Void owner.publish();
}
