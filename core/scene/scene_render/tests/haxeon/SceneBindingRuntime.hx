import NativeKitScene;
import NativeKitSceneInteraction;
import NativeKitSceneRender;
import haxeon.gpu.Renderer;
import haxeon.gpu.SurfaceOptions;
import haxeon.platform.app.Runtime;
import haxeon.platform.event.PlatformEvent;
import haxeon.platform.window.WindowOptions;
import nativekit.ffi.NativeKit;
import nativekit.ffi.NativeKitGpu;
import nativekit.ffi.NativeKitTypes;
import nativekit.ffi.NativeKitWindowTypes.WindowFlags;
import nativekit.scene.CameraData;
import nativekit.scene.GeometryData;
import nativekit.scene.ImageData;
import nativekit.scene.LightData;
import nativekit.scene.MaterialData;
import nativekit.scene.NodeId;
import nativekit.scene.PickPollResult;
import nativekit.scene.PickResult;
import nativekit.scene.SamplerData;
import nativekit.scene.Scene;
import nativekit.scene.SceneInteraction;
import nativekit.scene.ScenePresentation;
import nativekit.scene.SceneRenderer;
import nativekit.scene.SceneSession;
import nativekit.scene.SceneView;
import nativekit.scene.SceneViewPolicy;
import nativekit.scene.SelectionMode;
import nativekit.scene.SelectionSet;
import nativekit.scene.SourceEntityFilter;
import nativekit.scene.SpatialIndex;
import nativekit.scene.TextureData;
import nativekit.scene.Transform;
import nativekit.scene.TransformUpdate;
import nativekit.scene.VisibilityFilter;
import std.bytes.Bytes;

/** End-to-end smoke of the scene, renderer and interaction bindings on a real GPU surface; exits with 42 when it passes. */
class SceneBindingRuntime {
  static function main():Int {
    final scene = Scene.create();
    final geometry = scene.createGeometry();
    final material = scene.createMaterial();

    final geometryData = GeometryData();
    geometryData.addVertex(-0.6, -0.6, 0.0);
    geometryData.addVertex(0.6, -0.6, 0.0);
    geometryData.addVertex(0.0, 0.6, 0.0);
    geometryData.addTriangle(0, 1, 2);
    geometryData.setBounds(-0.6, -0.6, 0.0, 0.6, 0.6, 0.0);
    geometryData.addSubelement(0, 1, 42);
    scene.setGeometryData(geometry, geometryData);
    final image = scene.createImage();
    final pixels = Bytes.alloc(4);
    pixels.set(0, 255);
    pixels.set(1, 128);
    pixels.set(2, 64);
    pixels.set(3, 255);
    scene.setImageData(image, ImageData(1, 1).setPixels(pixels));
    final texture = scene.createTexture();
    scene.setTextureData(texture, TextureData(image));
    final sampler = scene.createSampler();
    scene.setSamplerData(sampler, SamplerData());
    scene.setMaterialData(material, MaterialData.opaque(0.2, 0.7, 1.0)
      .setBaseColorTexture(texture, sampler));
    final highlight = scene.createMaterial();
    scene.setMaterialData(highlight, MaterialData.opaque(1.0, 0.8, 0.1));
    final hoverHighlight = scene.createMaterial();
    scene.setMaterialData(hoverHighlight, MaterialData.opaque(1.0, 0.2, 0.1));
    final camera = scene.createCamera();
    scene.setCameraData(camera, CameraData().setPerspective(1.0, 0.01, 100.0, 1.0));
    final light = scene.createLight();
    scene.setLightData(light, LightData().setIntensity(1.25));

    final transaction = scene.beginTransaction();
    final group = transaction.createNode();
    final first = transaction.createNode();
    final second = transaction.createNode();
    final cameraNode = transaction.createNode();
    final lightNode = transaction.createNode();
    transaction.setParent(first, group);
    transaction.setParent(second, group);
    transaction.setName(group, "World");
    transaction.setEntityName(std.Int64.ofInt(42), "Panda");
    transaction.setGeometry(first, geometry);
    transaction.setGeometry(second, geometry);
    transaction.setMaterial(first, material);
    transaction.setMaterial(second, material);
    transaction.setSourceEntity(first, std.Int64.ofInt(42));
    transaction.setSourceEntity(second, std.Int64.ofInt(84));
    transaction.setCamera(cameraNode, camera);
    transaction.setLight(lightNode, light);
    transaction.setTransforms([
      TransformUpdate(first, Transform.identity().translated(-0.65, 0.0, 0.0)),
      TransformUpdate(second, Transform.identity().translated(0.65, 0.0, 0.0))
    ]);
    final changes = transaction.commitWithChanges();
    final snapshot = scene.snapshot();
    final view = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .setCameraNode(cameraNode);
    final infos = snapshot.nodes();
    final groupInfo = snapshot.findNode(group);
    final firstInfo = snapshot.findNode(first);
    final secondInfo = snapshot.findNode(second);
    final children = snapshot.childrenOf(group);
    if (infos.length != 5 || groupInfo == null || firstInfo == null || secondInfo == null)
      return 10;
    final interaction = SceneInteraction.create();
    interaction.select(first, SelectionMode.Replace);
    if (!interaction.isSelected(first) || interaction.selected().length != 1)
      return 26;
    interaction.select(second, SelectionMode.Add);
    if (interaction.selected().length != 2)
      return 26;
    interaction.select(first, SelectionMode.Toggle);
    if (interaction.isSelected(first) || !interaction.isSelected(second))
      return 26;
    interaction.clearSelection();
    interaction.select(second, SelectionMode.Replace);
    final interactionView = SceneView().setRoot(group);
    interaction.applySelection(interactionView, highlight);
    if (interaction.selectionSet().count() != 1
      || interactionView.materialOverrideCount() != 1
      || interactionView.selectionOverrideCount() != 1) {
      return 27;
    }
    interaction.select(first, SelectionMode.Add);
    interaction.applySelection(interactionView, highlight);
    if (interactionView.selectionOverrideCount() != 2)
      return 27;
    interaction.select(second, SelectionMode.Toggle);
    interaction.applySelection(interactionView, highlight);
    if (interactionView.selectionOverrideCount() != 1
      || interactionView.materialOverrideCount() != 1
      || interactionView.hoverOverrideCount() != 0) {
      return 27;
    }
    interaction.applyHover(interactionView, highlight);
    if (interactionView.selectionOverrideCount() != 1
      || interactionView.hoverOverrideCount() != 0) {
      return 27;
    }
    interaction.dispose();
    final spatialIndex = SpatialIndex.create(snapshot);
    final spatialBounds = spatialIndex.queryBounds(-2.0, -1.0, -1.0, 0.0, 1.0, 1.0);
    final spatialRay = spatialIndex.queryRay(-0.65, 0.0, 1.0, 0.0, 0.0, -1.0);
    final spatialPick = spatialIndex.pickRay(-0.65, 0.0, 1.0, 0.0, 0.0, -1.0);
    if (spatialIndex.sourceRevision() != snapshot.revision()
      || spatialBounds.length != 1
      || !spatialBounds[0].equals(first)
      || spatialRay.length != 1
      || !spatialRay[0].equals(first)
      || !spatialPick.node().equals(first)
      || spatialPick.sourceValue() != std.Int64.ofInt(42)
      || spatialPick.subelement() != 42
      || Math.abs(spatialPick.depth() - 1.0) > 0.0001) {
      return 25;
    }
    final ffiSpatialIndex = NativeKitSceneRender.nkscene_render_spatial_index_create(snapshot.nativeHandle());
    if (ffiSpatialIndex.status != 0) return 25;
    final batchRay = new nkscene_render_ray();
    batchRay.set_origin(0, -0.65);
    batchRay.set_origin(1, 0.0);
    batchRay.set_origin(2, 1.0);
    batchRay.set_direction(0, 0.0);
    batchRay.set_direction(1, 0.0);
    batchRay.set_direction(2, -1.0);
    final batchPick = NativeKitSceneRender.nkscene_render_spatial_index_pick_rays(ffiSpatialIndex.out_index.borrow(),
      [batchRay]);
    ffiSpatialIndex.out_index.close();
    if (batchPick.status != 0 || batchPick.out_results.length != 1
      || batchPick.out_results[0].get_subelement() != 42
      || Math.abs(batchPick.out_results[0].get_depth() - 1.0) > 0.0001) {
      return 25;
    }
    final firstParent = firstInfo.parent();
    final secondParent = secondInfo.parent();
    if (children.length != 2
      || !children[0].equals(first)
      || !children[1].equals(second)
      || firstParent == null
      || !firstParent.equals(group)
      || secondParent == null
      || !secondParent.equals(group)
      || !firstInfo.visible()
      || firstInfo.sourceValue() != std.Int64.ofInt(42)
      || secondInfo.sourceValue() != std.Int64.ofInt(84)
      || Math.abs(firstInfo.worldTransform().element(12) + 0.65) > 0.0001
      || Math.abs(secondInfo.worldTransform().element(12) - 0.65) > 0.0001) {
      return 10;
    }

    final queryScene = Scene.create();
    final queryTransaction = queryScene.beginTransaction();
    final queryGroup = queryTransaction.createNode();
    final queryLeaves:Array<NodeId> = [];
    for (_ in 0...49999) {
      final leaf = queryTransaction.createNode();
      queryTransaction.setParent(leaf, queryGroup);
      queryLeaves.push(leaf);
    }
    queryTransaction.commit();
    final querySnapshot = queryScene.snapshot();
    final queryRevision = querySnapshot.revision();
    final queryStart = std.time.Clock.unixTime();
    final queryInfos = querySnapshot.nodes();
    final queryElapsed = std.time.Clock.unixTime() - queryStart;
    final queryLast = querySnapshot.findNode(queryLeaves[queryLeaves.length - 1]);
    final queryChildren = querySnapshot.childrenOf(queryGroup);
    println("NativeKit scene query 50k: " + queryElapsed + "s");
    if (queryInfos.length != 50000
      || queryLast == null
      || queryChildren.length != 49999
      || querySnapshot.revision() != queryRevision) {
      return 9;
    }
    querySnapshot.dispose();
    queryScene.dispose();

    final sceneRenderer = SceneRenderer.createHeadless();
    final execution = sceneRenderer.render(snapshot, view);
    if (std.Int64.toInt(execution.get_commands()) != 2
      || std.Int64.toInt(execution.get_draw_calls()) != 2
      || std.Int64.toInt(execution.get_geometry_resources_created()) != 1) {
      return 11;
    }
    final filter = VisibilityFilter().hide(first);
    final hiddenView = SceneView().setRoot(group).applyVisibilityFilter(filter);
    final hiddenExecution = sceneRenderer.render(snapshot, hiddenView);
    final hiddenUpdate = sceneRenderer.lastUpdate();
    if (filter.count() != 1
      || hiddenView.visibilityOverrideCount() != 1
      || hiddenUpdate == null
      || hiddenUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(hiddenUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(hiddenExecution.get_commands()) != 1) {
      return 12;
    }
    final selection = SelectionSet().add(second);
    final materialView = SceneView().setRoot(group).applySelection(selection, highlight);
    // Selection and hover tint what is drawn; the source material stays, so no material is patched.
    final materialExecution = sceneRenderer.render(snapshot, materialView);
    final materialUpdate = sceneRenderer.lastUpdate();
    if (selection.count() != 1
      || materialView.materialOverrideCount() != 1
      || materialView.selectionOverrideCount() != 1
      || materialUpdate == null
      || materialUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(materialUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(materialUpdate.get_patched_materials()) != 0
      || std.Int64.toInt(materialExecution.get_commands()) != 2) {
      return 13;
    }
    final refreshView = SceneView().setRoot(group).setViewProjection(Transform.identity());
    refreshView.setIncludeInvisible(true);
    final refreshedExecution = sceneRenderer.render(snapshot, refreshView);
    final refreshed = sceneRenderer.lastUpdate();
    if (refreshed == null || refreshed.get_plan_rebuilt() != 0
      || std.Int64.toInt(refreshed.get_patched_materials()) != 0
      || std.Int64.toInt(refreshedExecution.get_commands()) != 2) {
      return 14;
    }
    final subtreePolicy = SceneViewPolicy().hideSubtree(group);
    final subtreeView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .applyPolicy(subtreePolicy);
    final subtreeExecution = sceneRenderer.render(snapshot, subtreeView);
    final subtreeUpdate = sceneRenderer.lastUpdate();
    if (subtreePolicy.visibilityCount() != 1
      || subtreeView.visibilityOverrideCount() != 1
      || subtreeUpdate == null
      || subtreeUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(subtreeUpdate.get_patched_visibility()) != 2
      || std.Int64.toInt(subtreeExecution.get_commands()) != 0) {
      return 29;
    }
    final sourceFilter = SourceEntityFilter()
      .hideSource(std.Int64.ofInt(84))
      .setSourceMaterial(std.Int64.ofInt(42), highlight);
    final sourcePolicy = SceneViewPolicy().applySourceFilter(snapshot, sourceFilter);
    final sourceView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .applyPolicy(sourcePolicy);
    final sourceExecution = sceneRenderer.render(snapshot, sourceView);
    final sourceUpdate = sceneRenderer.lastUpdate();
    if (sourceFilter.visibilityRuleCount() != 1
      || sourceFilter.materialRuleCount() != 1
      || sourceView.visibilityOverrideCount() != 0
      || sourceView.materialOverrideCount() != 0
      || sourceView.sourceVisibilityOverrideCount() != 1
      || sourceView.sourceMaterialOverrideCount() != 1
      || sourceUpdate == null
      || sourceUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(sourceUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(sourceUpdate.get_patched_materials()) != 1
      || std.Int64.toInt(sourceUpdate.get_updated_geometry_resources()) != 0
      || std.Int64.toInt(sourceUpdate.get_updated_material_resources()) != 0
      || std.Int64.toInt(sourceExecution.get_commands()) != 1) {
      return 30;
    }
    final isolationFilter = SourceEntityFilter().isolateSource(std.Int64.ofInt(42));
    final isolationPolicy = SceneViewPolicy().applySourceFilter(snapshot, isolationFilter);
    final isolationView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .applyPolicy(isolationPolicy);
    final isolationRenderer = SceneRenderer.createHeadless();
    final isolationBaseView = SceneView().setRoot(group).setViewProjection(Transform.identity());
    final isolationBaseExecution = isolationRenderer.render(snapshot, isolationBaseView);
    final isolationExecution = isolationRenderer.render(snapshot, isolationView);
    final isolationUpdate = isolationRenderer.lastUpdate();
    if (isolationFilter.isolationRuleCount() != 1
      || isolationPolicy.isolationRuleCount() != 1
      || isolationView.isolatedSourceCount() != 1
      || isolationView.visibilityOverrideCount() != 0
      || isolationView.sourceVisibilityOverrideCount() != 0
      || isolationUpdate == null
      || isolationUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(isolationUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(isolationExecution.get_commands()) != 1
      || std.Int64.toInt(isolationBaseExecution.get_commands()) != 2) {
      return 31;
    }
    isolationRenderer.dispose();
    final presentationView = SceneView().setRoot(group).setViewProjection(Transform.identity());
    final presentationRenderer = SceneRenderer.createHeadless();
    final sourcePresentation = ScenePresentation.create(presentationView, highlight, hoverHighlight);
    sourcePresentation.select(first, SelectionMode.Replace);
    presentationView.setSourceVisibility(std.Int64.ofInt(84), false);
    final sourcePresentationExecution = sourcePresentation.render(presentationRenderer, snapshot);
    final sourcePresentationUpdate = presentationRenderer.lastUpdate();
    if (presentationView.sourceVisibilityOverrideCount() != 1
      || presentationView.isolatedSourceCount() != 0
      || presentationView.selectionOverrideCount() != 1
      || sourcePresentationUpdate != null
      || std.Int64.toInt(sourcePresentationExecution.get_commands()) != 1) {
      return 32;
    }
    presentationView.setIsolatedSource(std.Int64.ofInt(42), true);
    final selectedIsolationExecution = sourcePresentation.render(presentationRenderer, snapshot);
    final selectedIsolationUpdate = presentationRenderer.lastUpdate();
    if (presentationView.isolatedSourceCount() != 1
      || selectedIsolationUpdate == null
      || selectedIsolationUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(selectedIsolationUpdate.get_patched_visibility()) != 0
      || std.Int64.toInt(selectedIsolationExecution.get_commands()) != 1) {
      return 32;
    }
    presentationView.clearIsolation();
    final clearedIsolationExecution = sourcePresentation.render(presentationRenderer, snapshot);
    final clearedIsolationUpdate = presentationRenderer.lastUpdate();
    if (presentationView.isolatedSourceCount() != 0
      || clearedIsolationUpdate == null
      || clearedIsolationUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(clearedIsolationExecution.get_commands()) != 1) {
      return 32;
    }
    presentationView.clearSourceFilter();
    final restoredPresentationExecution = sourcePresentation.render(presentationRenderer, snapshot);
    final restoredPresentationUpdate = presentationRenderer.lastUpdate();
    if (presentationView.sourceVisibilityOverrideCount() != 0
      || restoredPresentationUpdate == null
      || restoredPresentationUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(restoredPresentationUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(restoredPresentationExecution.get_commands()) != 2) {
      return 32;
    }
    sourcePresentation.clearSelection();
    sourcePresentation.select(group, SelectionMode.Replace);
    presentationView.setIsolatedNode(group, true);
    final fallbackIsolationExecution = sourcePresentation.render(presentationRenderer, snapshot);
    final fallbackIsolationUpdate = presentationRenderer.lastUpdate();
    if (presentationView.isolatedSourceCount() != 0
      || presentationView.isolatedNodeCount() != 1
      || fallbackIsolationUpdate == null
      || fallbackIsolationUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(fallbackIsolationExecution.get_commands()) != 2) {
      return 33;
    }
    presentationView.clearIsolation();
    sourcePresentation.dispose();
    presentationRenderer.dispose();
    final clippedView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .addClipPlane(1.0, 0.0, 0.0, 0.0);
    final clippedExecution = sceneRenderer.render(snapshot, clippedView);
    final clippedUpdate = sceneRenderer.lastUpdate();
    if (clippedView.clipPlaneCount() != 1
      || clippedUpdate == null
      || clippedUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(clippedUpdate.get_patched_culling()) != 1
      || std.Int64.toInt(clippedExecution.get_commands()) != 1) {
      return 15;
    }
    final visibilityPolicy = SceneViewPolicy().hide(first).show(first).hide(first);
    final materialPolicy = SceneViewPolicy().setMaterial(second, material)
      .setMaterial(second, highlight);
    final composedView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .applyPolicy(visibilityPolicy)
      .applyPolicy(materialPolicy)
      .addClipPlane(1.0, 0.0, 0.0, 0.6);
    final composedExecution = sceneRenderer.render(snapshot, composedView);
    final composedUpdate = sceneRenderer.lastUpdate();
    if (visibilityPolicy.visibilityCount() != 1
      || materialPolicy.materialCount() != 1
      || composedUpdate == null
      || composedUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(composedUpdate.get_patched_visibility()) != 1
      || std.Int64.toInt(composedUpdate.get_patched_materials()) != 1
      || std.Int64.toInt(composedUpdate.get_patched_culling()) != 1
      || std.Int64.toInt(composedExecution.get_commands()) != 1) {
      return 16;
    }
    view.setIncludeInvisible(true);

    final movedTransaction = scene.beginTransaction();
    final transform = Transform.identity().translated(-0.55, 0.0, 0.0);
    movedTransaction.setTransform(first, transform);
    final movedFrame = movedTransaction.commitFrame();
    final movedChanges = movedFrame.changeSet();
    final movedSnapshot = movedFrame.sceneSnapshot();
    final movedExecution = sceneRenderer.renderFrame(movedFrame, view);
    final update = sceneRenderer.lastUpdate();
    final oldFirstInfo = snapshot.findNode(first);
    final movedFirstInfo = movedSnapshot.findNode(first);
    if (oldFirstInfo == null || movedFirstInfo == null
      || Math.abs(oldFirstInfo.worldTransform().element(12) + 0.65) > 0.0001
      || Math.abs(movedFirstInfo.worldTransform().element(12) + 0.55) > 0.0001
      || movedChanges == null
      || update == null
      || update.get_plan_rebuilt() != 0
      || std.Int64.toInt(update.get_patched_instances()) != 1
      || std.Int64.toInt(update.get_updated_geometry_resources()) != 0
      || std.Int64.toInt(movedExecution.get_commands()) != 2) {
      return 17;
    }
    final culledTransaction = scene.beginTransaction();
    culledTransaction.setTransform(first, Transform.identity().translated(2.0, 0.0, 0.0));
    final culledChanges = culledTransaction.commitWithChanges();
    final culledSnapshot = scene.snapshot();
    final culledExecution = sceneRenderer.render(culledSnapshot, view, culledChanges);
    final culledUpdate = sceneRenderer.lastUpdate();
    if (culledUpdate == null
      || culledUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(culledUpdate.get_patched_instances()) != 1
      || std.Int64.toInt(culledUpdate.get_patched_culling()) != 1
      || std.Int64.toInt(culledUpdate.get_visible_items()) != 1
      || std.Int64.toInt(culledUpdate.get_culled_items()) != 1
      || std.Int64.toInt(culledExecution.get_commands()) != 1) {
      return 22;
    }
    final restoredTransaction = scene.beginTransaction();
    restoredTransaction.setTransform(first, Transform.identity().translated(-0.55, 0.0, 0.0));
    final restoredChanges = restoredTransaction.commitWithChanges();
    final restoredSnapshot = scene.snapshot();
    sceneRenderer.render(restoredSnapshot, view, restoredChanges);

    final realRuntime = Runtime.start();
    final windowOptions = WindowOptions(64, 64);
    windowOptions.title = "Haxeon: NativeKit scene renderer";
    windowOptions.flags = WindowFlags.Resizable;
    final window = realRuntime.createWindow(windowOptions);
    final surface = window.createSurface(SurfaceOptions.forGpu(64, 64));
    var ready = false;
    final subscription = realRuntime.events.listen(value -> switch value {
      case SurfaceReady(source) if (source.rawValue == surface.nativeHandle().rawValue):
        ready = true;
      case _:
    });
    final deadline = std.time.Clock.unixTime() + 5.0;
    while (!ready && std.time.Clock.unixTime() < deadline)
      realRuntime.events.poll();
    if (!ready) return 18;
    final renderer:Renderer = Renderer.create(surface).unwrap();
    final realSceneRenderer = SceneRenderer.create(renderer.nativeHandle());
    final realExecution = realSceneRenderer.render(snapshot, view);
    if (realExecution.get_result() != NativeKitGpu.GpuStatus.Ok
      || std.Int64.toInt(realExecution.get_commands()) != 2
      || std.Int64.toInt(realExecution.get_draw_calls()) != 1
      || std.Int64.toInt(realExecution.get_geometry_resources_created()) != 1) {
      return 19;
    }
    final realMovedExecution = realSceneRenderer.render(movedSnapshot, view, movedChanges);
    if (realMovedExecution.get_result() != NativeKitGpu.GpuStatus.Ok
      || std.Int64.toInt(realMovedExecution.get_commands()) != 2
      || std.Int64.toInt(realMovedExecution.get_draw_calls()) != 1
      || std.Int64.toInt(realMovedExecution.get_geometry_resources_created()) != 0
      || std.Int64.toInt(realMovedExecution.get_geometry_resources_updated()) != 0
      || std.Int64.toInt(realMovedExecution.get_instance_records_updated()) != 1) {
      return 20;
    }
    final pickedFirst = realSceneRenderer.pickPixel(movedSnapshot, 64, 64, 16, 32);
    final pickedSecond = realSceneRenderer.pickPixel(movedSnapshot, 64, 64, 48, 32);
    if (!pickedFirst.node().equals(first)
      || !pickedSecond.node().equals(second)
      || pickedFirst.sourceValue() != std.Int64.ofInt(42)
      || pickedSecond.sourceValue() != std.Int64.ofInt(84)
      || pickedFirst.subelement() != 42
      || pickedSecond.subelement() != 42) {
      return 21;
    }
    final depth = realSceneRenderer.captureDepth(movedSnapshot, view, 64, 64);
    if (depth.length != 64 * 64 * 4
      || Math.abs(depth.getFloat((32 * 64 + 16) * 4) - 0.5) > 1e-5
      || Math.abs(depth.getFloat((32 * 64 + 48) * 4) - 0.5) > 1e-5
      || Math.abs(depth.getFloat(0) - 1.0) > 1e-5) {
      return 40;
    }
    final asyncPickRequest = realSceneRenderer.pickPixelAsync(movedSnapshot, 64, 64, 16, 32);
    var asyncPick:Null<PickResult> = null;
    for (_ in 0...100) {
      switch (asyncPickRequest.poll(movedSnapshot)) {
        case Pending:
          std.time.Clock.sleep(0.001);
        case Ready(value):
          asyncPick = value;
          break;
        case Stale:
          asyncPickRequest.dispose();
          return 22;
        case Failed(_):
          asyncPickRequest.dispose();
          return 22;
      }
    }
    if (asyncPick == null
      || !asyncPick.node().equals(first)
      || asyncPick.sourceValue() != std.Int64.ofInt(42)
      || asyncPick.subelement() != 42
      || Math.abs(asyncPick.worldX() + 0.484375) > 0.05
      || Math.abs(asyncPick.worldZ()) > 0.001
      || Math.abs(asyncPick.depth() - 0.5) > 0.01) {
      asyncPickRequest.dispose();
      return 22;
    }
    asyncPickRequest.dispose();
    final presentation = ScenePresentation.create(view, highlight, hoverHighlight);
    presentation.select(second, SelectionMode.Replace);
    final presentationFrameTransaction = scene.beginTransaction();
    final presentationFrameChanges = presentationFrameTransaction.commitWithChanges();
    final presentationSnapshot = scene.snapshot();
    presentation.requestHover(realSceneRenderer, presentationSnapshot, 64, 64, 16, 32);
    var presentationExecution = presentation.render(realSceneRenderer, presentationSnapshot,
      presentationFrameChanges);
    var hoverReady = presentation.interaction.hovered() != null;
    for (_ in 0...100) {
      if (hoverReady)
        break;
      std.time.Clock.sleep(0.001);
      presentationExecution = presentation.render(realSceneRenderer, presentationSnapshot,
        presentationFrameChanges);
      hoverReady = presentation.interaction.hovered() != null;
    }
    final presentationUpdate = realSceneRenderer.lastUpdate();
    final presentationPatchedMaterials = presentationUpdate == null
      ? -1 : std.Int64.toInt(presentationUpdate.get_patched_materials());
    presentationSnapshot.dispose();
    presentationFrameChanges.dispose();
    final nextFrameTransaction = scene.beginTransaction();
    final nextFrameChanges = nextFrameTransaction.commitWithChanges();
    final nextFrameSnapshot = scene.snapshot();
    final nextFrameExecution = presentation.render(realSceneRenderer, nextFrameSnapshot,
      nextFrameChanges);
    final nextFrameUpdate = realSceneRenderer.lastUpdate();
    // Both nodes keep the one material and carry their tint per instance, so they share a draw.
    final validPresentationFrames = hoverReady
      && presentation.view.selectionOverrideCount() == 1
      && presentation.view.hoverOverrideCount() == 1
      && presentation.view.materialOverrideCount() == 2
      && presentationUpdate != null
      && presentationUpdate.get_plan_rebuilt() == 0
      && presentationPatchedMaterials == 0
      && presentationExecution.get_result() == NativeKitGpu.GpuStatus.Ok
      && std.Int64.toInt(presentationExecution.get_draw_calls()) == 1
      && nextFrameUpdate != null
      && nextFrameUpdate.get_plan_rebuilt() == 0
      && std.Int64.toInt(nextFrameUpdate.get_patched_materials()) == 0
      && nextFrameExecution.get_result() == NativeKitGpu.GpuStatus.Ok
      && std.Int64.toInt(nextFrameExecution.get_draw_calls()) == 1;
    nextFrameChanges.dispose();
    presentation.dispose();
    if (!validPresentationFrames)
      return 28;
    final gpuClippedView = SceneView().setRoot(group).setViewProjection(Transform.identity())
      .addClipPlane(1.0, 0.0, 0.0, 0.6);
    final gpuClippedExecution = realSceneRenderer.render(nextFrameSnapshot, gpuClippedView);
    final gpuClippedUpdate = realSceneRenderer.lastUpdate();
    if (gpuClippedUpdate == null
      || gpuClippedUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(gpuClippedExecution.get_commands()) != 2
      || std.Int64.toInt(gpuClippedExecution.get_draw_calls()) != 1) {
      return 23;
    }
    final clippedLeft = realSceneRenderer.pickPixel(nextFrameSnapshot, 64, 64, 8, 32);
    final clippedRight = realSceneRenderer.pickPixel(nextFrameSnapshot, 64, 64, 16, 32);
    if (clippedLeft.node().stableValue() != std.Int64.ofInt(0)
      || !clippedRight.node().equals(first)
      || clippedRight.subelement() != 42) {
      return 24;
    }
    realSceneRenderer.dispose();
    subscription.dispose();
    renderer.dispose();
    surface.dispose();
    realRuntime.dispose();

    sceneRenderer.dispose();
    spatialIndex.dispose();
    nextFrameSnapshot.dispose();
    culledSnapshot.dispose();
    restoredSnapshot.dispose();
    movedFrame.dispose();
    if (!movedFrame.isDisposed()
      || !movedSnapshot.isDisposed()
      || movedChanges == null
      || !movedChanges.isDisposed()) {
      return 34;
    }
    culledChanges.dispose();
    restoredChanges.dispose();
    snapshot.dispose();
    changes.dispose();
    scene.dispose();

    final scaleSession = SceneSession.createHeadless();
    final scaleScene = scaleSession.scene();
    final scaleGeometry = scaleScene.createGeometry();
    final scaleMaterial = scaleScene.createMaterial();
    final scaleGeometryData = GeometryData();
    scaleGeometryData.addVertex(-0.01, -0.01, 0.0);
    scaleGeometryData.addVertex(0.01, -0.01, 0.0);
    scaleGeometryData.addVertex(0.0, 0.01, 0.0);
    scaleGeometryData.addTriangle(0, 1, 2);
    scaleGeometryData.setBounds(-0.01, -0.01, 0.0, 0.01, 0.01, 0.0);
    scaleScene.setGeometryData(scaleGeometry, scaleGeometryData);
    scaleScene.setMaterialData(scaleMaterial, MaterialData.opaque(0.3, 0.8, 0.4));
    final scaleTransaction = scaleSession.beginTransaction();
    var scaleLast:Null<NodeId> = null;
    for (_ in 0...50000) {
      final node = scaleTransaction.createNode();
      scaleTransaction.setGeometry(node, scaleGeometry);
      scaleTransaction.setMaterial(node, scaleMaterial);
      scaleLast = node;
    }
    final scaleInitialFrame = scaleSession.commit(scaleTransaction);
    final scaleInitialStats = scaleSession.render(scaleInitialFrame);
    final scaleUpdate = scaleSession.renderer().lastUpdate();
    if (scaleLast == null
      || std.Int64.toInt(scaleInitialStats.get_commands()) != 50000
      || std.Int64.toInt(scaleInitialStats.get_draw_calls()) != 50000
      || scaleUpdate != null) {
      return 35;
    }
    final scaleMoveTransaction = scaleSession.beginTransaction();
    scaleMoveTransaction.setTransform(scaleLast, Transform.identity().translated(0.25, 0.0, 0.0));
    final scaleMovedFrame = scaleSession.commit(scaleMoveTransaction);
    final scaleMovedStats = scaleSession.render(scaleMovedFrame);
    final scaleMovedUpdate = scaleSession.renderer().lastUpdate();
    if (scaleMovedUpdate == null
      || scaleMovedUpdate.get_plan_rebuilt() != 0
      || std.Int64.toInt(scaleMovedUpdate.get_patched_instances()) != 1
      || std.Int64.toInt(scaleMovedUpdate.get_updated_geometry_resources()) != 0
      || std.Int64.toInt(scaleMovedUpdate.get_updated_material_resources()) != 0
      || std.Int64.toInt(scaleMovedStats.get_geometry_resources_created()) != 0
      || std.Int64.toInt(scaleMovedStats.get_geometry_resources_updated()) != 0
      || std.Int64.toInt(scaleMovedStats.get_material_resources_created()) != 0
      || std.Int64.toInt(scaleMovedStats.get_material_resources_updated()) != 0) {
      return 35;
    }
    scaleMovedFrame.dispose();
    scaleInitialFrame.dispose();
    scaleSession.dispose();
    if (!scaleSession.isDisposed()) return 35;
    return 42;
  }
}
