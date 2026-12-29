package materia.cad.ui;

import app.core.ui.SceneDetailSurface;
import app.core.ui.SceneDetailSurface.SceneDetailItem;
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

/** A scene as the cosmetic-thread overlays read it. */
class SceneCosmeticThreadHost implements CosmeticThreadHost {
  /** `sessionGeometry` is the live geometry of a CAD object, or null while it has no session. */
  public function new(final owner:SceneDetailSurface, final sessionGeometry:(String) -> Null<GeometryData>) {}

  @:borrowed public function scene():Scene return owner.nativeScene();

  public function contentRevision():Int return owner.contentRevision;

  public function items():Array<CosmeticThreadItem> {
    final result:Array<CosmeticThreadItem> = [];
    for (item in owner.detailItems()) {
      var source:Null<GeometryData> = null;
      if (item.cad) {
        source = sessionGeometry(item.id);
      } else if (item.kind == "cad-preview" && item.meshSnapshot != null) {
        source = owner.previewGeometry(item.meshSnapshot);
      }
      final node = owner.objectNode(item.id);
      if (node == null) continue;
      final entry = CosmeticThreadPresentation.itemIfDetailed({
        id: item.id,
        red: item.red,
        green: item.green,
        blue: item.blue,
        appearance: item.appearance,
        kind: item.kind,
        geometry: source,
        parentNode: node
      });
      if (entry != null) result.push(entry);
    }
    return result;
  }

  public function materialFor(item:CosmeticThreadItem):MaterialData {
    final detail:SceneDetailItem = {
      id: item.id,
      kind: item.kind,
      red: item.red,
      green: item.green,
      blue: item.blue,
      appearance: item.appearance,
      meshSnapshot: null,
      cad: false
    };
    return owner.itemMaterial(detail);
  }

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function mapNode(node:NodeId, id:String):Void owner.mapRuntimeNode(node, id);

  public function unmapNode(node:NodeId):Void owner.unmapRuntimeNode(node);

  public function publishContent():Void owner.publishRender(null, false);

  public function publishRuntimeNodes(nodes:Array<NodeId>):Void owner.publishRuntimeNodes(nodes);
}

/** A scene as the source-face highlights read it. */
class SceneSourceFaceHost implements SourceFaceHost {
  /** `focusedPart` is the open part project, or null outside one. */
  public function new(final owner:SceneDetailSurface, final detailNode:(String, Int) -> Null<NodeId>,
      final focusedPart:() -> Null<HxonPartProject>) {}

  @:borrowed public function scene():Scene return owner.nativeScene();

  public function selectionMaterial():Material return owner.presentationHighlightMaterial();

  public function targets():Array<SourceFaceTarget> {
    final selected = owner.sourceSelection;
    final project = focusedPart();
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

  public function meshSnapshot(id:String):Null<String>
    return owner.detailItem(id)?.meshSnapshot;

  public function previewMeshSnapshot(id:String):Null<String> {
    final item = owner.detailItem(id);
    return item == null || item.kind != "cad-preview" ? null : item.meshSnapshot;
  }

  public function previewFaceGeometry(snapshot:String, face:Int):Null<GeometryData>
    return owner.previewGeometry(snapshot).subelementGeometry(face);

  public function runtimeGeometry(id:String):Geometry return owner.objectGeometry(id);

  public function worldTransform(id:String):Transform return owner.objectWorldTransform(id);

  public function isVisible(id:String):Bool return owner.isVisible(id);

  public function cosmeticFaceNode(id:String, face:Int):Null<NodeId> return detailNode(id, face);

  public function publish():Void owner.publishRender(null, true);
}
