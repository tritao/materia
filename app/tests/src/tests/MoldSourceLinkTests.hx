package tests;

import app.scene.EditorSceneTree;
import materia.assembly.AssemblyFrames as F;
import materia.cad.ui.CadRenderContributor;
import materia.machine.artifacts.MachineArtifacts;
import materia.project.SceneArtifact;
import materia.project.SceneArtifactExtension.SceneArtifactValidation;

/** Source selection is display-only and remains separate from occurrence ownership. */
@:access(app.scene.EditorScene) class MoldSourceLinkTests {
  static var checks = 0;
  static function check(ok:Bool, message:String):Void {
    checks++;
    if (!ok) throw message;
  }
  public static function main():Int {
    run();
    return 0;
  }
  public static function run():Void {
    final assembly = materia.machine.assembly.MachineAssembly();
    final block = materia.machine.tooling.ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: 10, depth: 10, height: 10},
      "steel");
    assembly.addComponent("casting", block, F.identity());
    assembly.addComponent("former", block, F.translation(30, 0, 0));
    final artifact = materia.machine.assembly.AssemblyPreview.scene(assembly, "mold-links");
    final definition = artifact.assemblyDefinition;
    if (definition == null) throw "Missing assembly";
    for (occurrence in definition.occurrences) {
      occurrence.includePath = occurrence.id
        == "casting" ? "Casting" : "Formers/seat";
    }
    final face = artifact.parts.filter(part -> part.id == "casting")[0].faceRanges[0].faceIndex;
    artifact.project = {
      dynamicParts: [],
      motions: [],
      sources: {
        features: [
          {id: "seat", label: "Rail seat", occurrence: "casting", faces: [face], whole: false},
          {id: "whole-casting", label: "Casting", occurrence: "casting", faces: [], whole: true}
        ],
        members: [{occurrence: "former", sources: ["seat"], shared: false}]
      },
      navigation: [{occurrence: "casting", label: "Back to Machine", variant: "machine", target: "frame/casting"}]
    };
    final bytes = SceneArtifact.encode(artifact);
    final session = app.project.ProjectDocumentSession(false);
    session.openGeneratedProject(MachineArtifacts.artifactLoader(SkipExtensions).load(bytes),
      "/tmp/mold-source-links.mtrg");
    final scene = session.scene;
    final tree = EditorSceneTree(scene, session.projectAssemblyDefinition);
    final before = materia.project.CanonicalJson.write(scene.records());
    final history = scene.document.history.undoCount;
    {
      defer session.dispose();
      check(tree.childCount("project:casting") == 2, "Source row is under its reference casting");
      check(tree.childKeyAt("project:casting", 0) == "source:seat", "Source rows retain authored feature IDs");
      tree.selectKey("project:former");
      check(tree.sourceFeatures().length == 1 && tree.sourceFeatures()[0].id == "seat",
        "Tooling selection resolves casting feature");
      scene.prepareFrame();
      check(CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length == 1,
        "Only the declared source face is highlighted");
      tree.selectKey("source:seat");
      check(tree.selectionKey() == "source:seat", "Feature selection survives the physical reference selection");
      check(tree.selectedObjects().join(",") == "project:former", "Source selection highlights its forming tooling");
      final path = tree.selectionPath();
      check(path[path.length - 2] == "project:casting" && path[path.length - 1] == "source:seat",
        "Feature path includes casting ownership");
      scene.prepareFrame();
      check(scene.items().length == 2, "Highlight overlays add no physical occurrence");
      check(materia.project.CanonicalJson.write(scene.records()) == before
        && scene.document.history.undoCount == history,
        "Cross-highlighting leaves engineering and history unchanged");
      final navigation = session.navigation;
      check(navigation != null && navigation[0].target == "frame/casting",
        "Generated navigation survives session installation");
      tree.selectKey("project:casting");
      scene.selection.selectedCadFaceIndex = face;
      check(tree.selectedObjects().join(",") == "project:former", "Picking a source face resolves its forming tooling");
      var faceNode:Null<materia.scene.NodeId> = null;
      for (entry in CadRenderContributor.of(scene.renderContributors).sourceFaces.entries) {
        if (entry.face == face) faceNode = entry.node;
      }
      if (faceNode == null) throw "Missing source-face overlay";
      final raw = new NativeKitSceneRender.nkscene_render_pick_result();
      raw.set_node(@:privateAccess faceNode.nativeValue());
      raw.set_subelement(12345);
      final hit = @:privateAccess materia.scene.PickResult(raw);
      check(scene.selectHit(hit) == "project:casting" && scene.selectedCadFaceIndex == face,
        "Overlay picks retain the source occurrence and original CAD face");
      final map = scene.sourceMap;
      scene.sourceMap = null;
      scene.selectHit(hit);
      check(scene.selectedCadFaceIndex < 0, "Generated previews without source links keep whole-part selection");
      scene.sourceMap = map;
      tree.selectKey("source:whole-casting");
      // A paint that runs before the next frame step prepares the new highlight may not publish it.
      std.reactive.Effect(() -> {
        scene.configureRenderView(materia.scene.SceneView(), materia.scene.Transform.identity());
        scene.renderSnapshot();
      }).dispose();
      scene.prepareFrame();
      check(CadRenderContributor.of(scene.renderContributors).sourceFaces.active.length == 1,
        "Whole casting highlights use one overlay");
      var borrowed = false;
      for (entry in CadRenderContributor.of(scene.renderContributors).sourceFaces.entries) {
        if (entry.face < 0) {
          borrowed = !entry.owned
            && entry.geometry == scene.runtimeFor("project:casting").geometry;
        }
      }
      check(borrowed, "Whole-part highlights reuse the existing geometry resource");
      scene.replaceObjects([], "scene");
      scene.prepareFrame();
      check(!CadRenderContributor.of(scene.renderContributors).sourceFaces.entries.keys().hasNext(),
        "Removed source occurrences retire owned overlays without disposing borrowed geometry twice");
    }
    println("Mold source links: " + checks + " checks passed");
  }
}
