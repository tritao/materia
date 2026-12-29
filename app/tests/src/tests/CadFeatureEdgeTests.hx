package tests;

import app.scene.EditorScene;
import app.scene.GeneratedMeshes;
import materia.cad.modeling.Part;
import materia.cad.scene.CadEdgeMode;
import materia.cad.scene.CadGeometryData;
import materia.cad.scene.CadSceneGeometry;
import materia.cad.ui.CadRenderContributor;
import materia.project.SceneArtifact.SceneArtifactPart;
import std.bytes.Bytes;

@:access(materia.scene.GeometryData) @:access(app.scene.EditorScene) class CadFeatureEdgeTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  static function sample(crease:Bool = false, open:Bool = false):SceneArtifactPart {
    final vertices = Bytes.alloc(6 * 24);
    final normals = Bytes.alloc(6 * 24);
    final indices = Bytes.alloc((open ? 3 : 6) * 4);
    final points = [[0.0, 0, 0], [1.0, 0, 0], [0.0, 1, 0], [1.0, 0, 0], [0.0, 0, 0], [1.0, -1, 0]];
    for (i in 0...6) {
      for (axis in 0...3) {
        vertices.setDouble(i * 24 + axis * 8, points[i][axis]);
        normals.setDouble(i * 24 + axis * 8, if (axis == (if (crease && i >= 3) 1 else 2)) 1 else 0);
      }
      if (i < (open ? 3 : 6)) indices.setInt32(i * 4, i);
    }
    final edges = Bytes.alloc(48);
    edges.setDouble(24, 1);
    final ids = Bytes.alloc(4);
    ids.setInt32(0, 17);
    return {
      id: "sample",
      name: "sample",
      red: 1,
      green: 1,
      blue: 1,
      vertexCount: 6,
      indexCount: open ? 3 : 6,
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: edges,
      edgeIds: ids,
      faceRanges: []
    };
  }
  static function classify(part:SceneArtifactPart):Array<Bool> return materia.cad.MeshFeatureEdges
    .classify(part.vertices,
    part.normals,
    part.indices,
    part.vertexCount,
    part.indexCount,
    part.edgeSegments,
    part.edgeIds);
  public static function main():Void {
    check(!classify(sample())[0], "Coplanar face split is hidden");
    check(classify(sample(true))[0], "Sharp crease stays visible");
    check(classify(sample(false, true))[0], "Open boundary stays visible");
    final cylinder = Part.cylinder(10, 30);
    final mesh = cylinder.shape.tessellate();
    final data = cast(CadSceneGeometry.fromMesh(mesh, cylinder.shape), CadGeometryData);
    final features = data.strokeSegments.length;
    check(features > 0, "Cylinder keeps real end rims");
    final featureIds = [for (stroke in data.strokeSegments) stroke.get_subelement()];
    final streams = data.vertexCount();
    data.setEdgeMode(All);
    final all = data.strokeSegments.length;
    check(all > features, "Cylinder periodic seam is hidden only in Feature mode");
    data.setEdgeMode(Shaded);
    check(data.strokeSegments.length == 0, "Shaded omits CAD edge overlay");
    data.setEdgeMode(Feature);
    check(data.strokeSegments.length == features, "Feature mode restores exact stroke count");
    for (i in 0...features) {
      check(data.strokeSegments[i].get_subelement() == featureIds[i],
        "Edge selection identity survives display changes");
    }
    check(data.vertexCount() == streams, "Display modes do not alter surface geometry");
    final scene = EditorScene([]);
    scene.createRectangle();
    final revision = scene.revision;
    final environment = scene.environmentRevision;
    scene.setRuntimeGeometry(scene.selectedId, data);
    CadRenderContributor.setEdgeMode(scene, All);
    check(data.strokeSegments.length == all, "Scene publishes All mode to live CAD geometry");
    CadRenderContributor.setEdgeMode(scene, Shaded);
    check(data.strokeSegments.length == 0, "Scene publishes Shaded mode");
    check(scene.revision == revision && scene.environmentRevision == environment,
      "Display changes leave document and physics revisions unchanged");
    scene.dispose();
    final generated:Map<String, materia.scene.GeometryData> = ["profile" => data];
    final members:Array<materia.project.scene.SceneObjectData> =
      [for (i in 0...2) materia.project.scene.SceneObjectData {
        id = 'post$i', label = 'Post $i',
        type = "cad-preview", x = i * 0.1, y = 0.0, z = 0.0, width = 0.04, height = 0.8, depth = 0.04,
        collisionEnabled = false, dynamicBody = false, mass = 1.0, red = 0.7, green = 0.7, blue = 0.7, visible = true,
        meshSnapshot = "profile"
      }];
    final loaded = EditorScene(members, null, null, GeneratedMeshes(generated));
    check(data.strokeSegments.length == features, "Batch loading applies the initial Feature mode");
    CadRenderContributor.setEdgeMode(loaded, Shaded);
    check(data.strokeSegments.length == 0, "Shaded reaches shared batch-loaded assembly geometry");
    CadRenderContributor.setEdgeMode(loaded, All);
    check(data.strokeSegments.length == all, "All restores batch-loaded assembly edges");
    CadRenderContributor.setEdgeMode(loaded, Feature);
    check(data.strokeSegments.length == features, "Feature restores batch-loaded assembly edges");
    CadRenderContributor.setEdgeMode(loaded, Shaded);
    final later = cast(materia.cad.scene.CadPreviewGeometry.fromArtifact(sample(true), [0, -1, 0], [1, 1, 0], 0.001),
      CadGeometryData);
    generated.set("later", later);
    final first = members[0];
    final next = materia.project.scene.SceneObjectData {
      id = "later",
      label = first.label,
      type = first.type,
      x = first.x,
      y = first.y,
      z = first.z,
      width = first.width,
      height = first.height,
      depth = first.depth,
      collisionEnabled = first.collisionEnabled,
      dynamicBody = first.dynamicBody,
      mass = first.mass,
      red = first.red,
      green = first.green,
      blue = first.blue,
      appearance = first.appearance,
      materialId = first.materialId,
      visible = first.visible,
      hiddenBy = first.hiddenBy,
      rotation = first.rotation,
      cadGraph = first.cadGraph,
      meshSnapshot = "later",
      sketchDraft = first.sketchDraft,
      extensions = materia.project.scene.SceneObjectData.copyExtensions(first.extensions)
    };
    loaded.addObjects([next]);
    check(later.strokeSegments.length == 0, "A later batch inherits the active Shaded mode");
    CadRenderContributor.setEdgeMode(loaded, All);
    check(later.strokeSegments.length == 1, "Later batch geometry participates in subsequent mode changes");
    CadRenderContributor.setEdgeMode(loaded, Shaded);
    final detached = cast(materia.cad.scene.CadPreviewGeometry.fromArtifact(sample(true), [0, -1, 0], [1, 1, 0], 0.001),
      CadGeometryData);
    loaded.setRuntimeGeometry("post0", detached);
    check(detached.strokeSegments.length == 0, "Runtime CAD replacements inherit Shaded mode");
    loaded.setRuntimeGeometry("post0", materia.scene.GeometryData());
    CadRenderContributor.setEdgeMode(loaded, All);
    check(detached.strokeSegments.length == 0, "Replaced CAD data no longer receives display updates");
    loaded.clearRuntimeGeometry("post0");
    CadRenderContributor.setEdgeMode(loaded, Shaded);
    check(data.strokeSegments.length == 0, "Restored shared assembly geometry remains registered");
    CadRenderContributor.setEdgeMode(loaded, Feature);
    check(data.strokeSegments.length == features, "Restored assembly geometry retains its feature edges");
    loaded.dispose();
    cylinder.close();

    final growing = CadGeometryData([], [0, 0, 0], 1);
    growing.setEdgeMode(Shaded);
    growing.addCadStroke([0, 0, 0, 1, 0, 0], 1, true);
    check(growing.strokeSegments.length == 0, "Edges appended in Shaded mode stay hidden");
    growing.setEdgeMode(All);
    growing.addCadStroke([0, 0, 0, 0, 1, 0], 2, false);
    check(growing.strokeSegments.length == 2, "All mode includes newly appended smooth edges");
    growing.setEdgeMode(Feature);
    check(growing.strokeSegments.length == 1, "Feature mode consistently filters appended edges");
    println('CAD feature edge checks passed: $checks');
  }
}
