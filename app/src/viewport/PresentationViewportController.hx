package app.viewport;

import app.EditorApp;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneCollisionPair;
import materia.cad.ui.SceneCadAdapter;
import materia.sim.blueprint.ui.AssemblyPresentationHost;
import materia.sim.blueprint.ui.AssemblyPresentationStore;
import materia.sim.blueprint.ui.PresentationAuthoring;
import materia.sim.blueprint.ui.PresentationAuthoring.PresentationAuthoringContext;
import materia.sim.ui.RobotViewportOverlayLayer.RobotAnnotationVisibility;
import materia.sim.ui.SensorConfiguration;
import materia.sim.ui.SimulationEditorExtension;
import materia.sim.ui.SimulationHostState;

private class ViewportAnnotationVisibilityAdapter implements RobotAnnotationVisibility {
  public function new(final annotations:ViewportAnnotations) {}

  public function linksVisible():Bool return annotations.linksVisible();
  public function mountVisible(robot:String, sensor:String):Bool return annotations.mountVisible(robot, sensor);
  public function readingsVisible(robot:String, sensor:String):Bool return annotations.readingsVisible(robot, sensor);
}

/** Presentation viewport wiring, overlay/annotation sync, and delegation to `PresentationAuthoring`. */
class PresentationViewportController {
  /** A new object that would look smaller than this is framed. */
  static inline final MIN_CREATED_PIXELS:Float = 48.0;

  /**
   * Per-frame presentation update run before build: samples live simulation state into panels and
   * inspection camera, updates viewport overlays/annotations/collisions, and advances animations.
   */
  public static function updatePresentation(app:EditorApp, deltaSeconds:Float):Void {
    var viewport = app.perspectiveViewport;
    viewport?.flushAssemblyDrag();
    if (app.workspace.isOpen("start")) app.preferences.refreshRecentAvailability();
    app.projectVariants.update();
    app.project.ProjectUiExtension.updateHost(app);
    app.playback.samplePresentation();
    app.session.workbenches().updateFrame(app);
    viewport = app.perspectiveViewport;
    if (viewport != null) {
      final sim = SimulationHostState.of(app);
      configure(app);
      viewport.setPlacementOptions(app.gridSnapEnabled, app.gridSpacing, app.gridVisible);
      final frame = sim.currentFramePresentation(app.playback.isActive());
      final active = app.playback.isActive() || app.playback.isPreviewOpen();
      if (sim.syncedViewport != viewport || sim.syncedPerspectiveFrame != frame
        || sim.syncedPerspectiveActive != active) {
        viewport.setSimulationState(active,
          frame == null ? [] : frame.environment,
          frame == null ? 0 : frame.revision);
        sim.syncedViewport = viewport;
        sim.syncedPerspectiveFrame = frame;
        sim.syncedPerspectiveActive = active;
      }
      viewport.setSimulationOverlays(app.simulationOverlaysVisible);
      final inspectedSensor = EditorWorkspaceLayout.panelVisible(app.workspace.root, "sensors")
        ? SensorConfiguration.of(app.session).selected() : null;
      final annotationSettings = app.preferences.store;
      final nextAnnotations = ViewportAnnotations({
        enabled: app.simulationOverlaysVisible,
        sensors: annotationSettings.getBool(SimulationEditorExtension.SENSOR_MOUNTS),
        readings: annotationSettings.getBool(SimulationEditorExtension.SENSOR_READINGS),
        links: annotationSettings.getBool(SimulationEditorExtension.LINK_FRAMES),
        throughGeometry: annotationSettings.getBool(SimulationEditorExtension.ANNOTATIONS_THROUGH_GEOMETRY),
        robotId: inspectedSensor == null ? null : SensorConfiguration.of(app.session).robotId,
        sensorId: inspectedSensor?.id,
        collisions: annotationSettings.getBool(SimulationEditorExtension.COLLISION_DETAILS)
      });
      viewport.setAnnotations(nextAnnotations);
      if (sim.syncRobotOverlay(app.scene, {
        doc: app.session.surfaces.machine,
        sensors: SensorConfiguration.of(app.session),
        visualRevision: app.scene.visualRevision,
        active: active,
        frame: frame,
        requested: viewport.annotationsRequested(),
        annotations: ViewportAnnotationVisibilityAdapter(nextAnnotations),
        annotationKey: nextAnnotations.key()
      })) {
        viewport.host.requestFrame();
      }
      viewport.setCosmeticThreads(app.cosmeticThreadsVisible);
      viewport.setCollisions(editingCollisions(app));
      viewport.syncMissionOverlay(app.missionController,
        app.playback.isActive() && app.simulationOverlaysVisible);
      viewport.advanceNavigation(deltaSeconds);
      if (viewport.advancePresentation(deltaSeconds)) app.invalidateView();
      viewport.preparePresentationFrame();
      if (!viewport.updateRetainedPaint()) app.invalidateView();
    }
    app.session.workbenches().tickPresentation(app, deltaSeconds);
  }

  /**
   * The scene's colliding and near pairs (COLLISION.md CL8b), and the toolbar's summary; none when
   * the setting is off. While a simulation runs, bodies follow its presentation (CL8c) and resting
   * contact is tolerated. The world answers once per scene revision or presented frame.
   */
  public static function editingCollisions(app:EditorApp):Array<SceneCollisionPair> {
    final integrityPairs = app.activeDomain()?.integrityCollisionPairs(app.session) ?? [];
    final pairs = app.playback.editingCollisions(app.collisionNearMillimetres, app.collisionsVisible, id -> {
      final item = app.scene.object(id);
      return item == null ? id : item.label;
    });
    return integrityPairs.length == 0 ? pairs : pairs.concat(integrityPairs);
  }

  /** Frames a new object that is partly outside the 3D view or too small in it to notice; otherwise the view stays. */
  public static function revealCreated(app:EditorApp, id:String):Void {
    final viewport = app.perspectiveViewport;
    final item = app.scene.object(id);
    if (viewport == null || item == null) return;
    final size = Math.max(item.width, Math.max(item.height, item.depth));
    final width = viewport.viewportWidth;
    final height = viewport.viewportHeight;
    final camera = viewport.camera;
    final centre = camera.project(item.x, item.y, item.z, width, height);
    if (centre != null) {
      // The view direction points back at the eye, so depth is measured against it.
      final eye = camera.eyePosition();
      final back = camera.viewDirection();
      final depth = camera.orthographic ? camera.distance
        : (eye[0] - item.x) * back[0] + (eye[1] - item.y) * back[1] + (eye[2] - item.z) * back[2];
      final pixels = size / camera.pixelSizeAt(depth, height);
      final half = pixels / 2;
      if (pixels >= MIN_CREATED_PIXELS && centre.x >= half && centre.x <= width - half && centre.y >= half
        && centre.y <= height - half) {
        return;
      }
    }
    viewport.frameRegion(item.x, item.y, item.z, size);
  }

  static function authoringContext(app:EditorApp):PresentationAuthoringContext return {
    store: AssemblyPresentationStore.of(app.session),
    reconfigure: () -> configure(app),
    invalidate: () -> app.invalidateView(),
    log: message -> app.log(message),
    unitMetres: () -> app.session.assemblyUnitMetres(),
    occurrenceId: id -> app.session.assemblyOccurrenceId(id)
  };

  public static function configure(app:EditorApp):Void {
    final viewport = app.perspectiveViewport;
    if (viewport == null) return;
    final activeViewport = viewport;
    app.activeDomain()?.attachViewportHandles(app.session, activeViewport, app.scene);
    final wbContext = app.session.workbenchContext(app.files);
    final collected = app.session.workbenches().collectViewportOverlays(wbContext);
    activeViewport.overlayLayers.clear();
    for (layer in collected) activeViewport.overlayLayers.add(layer);
    final part = SceneCadAdapter.existing(app.scene)?.part;
    if (part != null && part.previewScheduler == null) part.previewScheduler = activeViewport.host.scheduler;
    if (activeViewport.parameters == null) {
      final handles = app.session.workbenches().collectViewportHandles(wbContext);
      if (handles.length > 0) {
        activeViewport.parameters = handles[0];
        for (i in 1...handles.length) handles[i].dispose();
      }
    }
    final presentationHost = AssemblyPresentationHost.of(activeViewport.presentationHost);
    if (presentationHost != null) {
      final controller = presentationHost.controller;
      if (controller == null || !controller.matchesSource(app.session.presentation,
        app.session.projectAssemblyDefinition)) {
        presentationHost.setPresentation(activeViewport, {
          record: app.session.presentation,
          definition: app.session.projectAssemblyDefinition,
          centers: app.session.presentationCenters(),
          scale: app.session.assemblyUnitMetres()
        });
      }
      if (presentationHost.solveJoints == null) {
        presentationHost.solveJoints = AssemblyPresentationStore.of(app.session).jointPoses;
      }
      presentationHost.setGeometryFingerprint(app.session.presentationGeometryFingerprint);
      if (presentationHost.onSectionEdit == null) {
        presentationHost.onSectionEdit = planes -> PresentationAuthoring.saveView(presentationHost, activeViewport,
          authoringContext(app), planes);
      }
    }
    if (activeViewport.onContextMenu == null) {
      activeViewport.onContextMenu = (x, y) -> {
        if (app.documents.blocked()) return;
        app.chrome.contextMenuX = x;
        app.chrome.contextMenuY = y;
        app.chrome.contextMenuVisible = true;
        app.invalidateView();
      };
    }
  }

  public static function editOffset(app:EditorApp, viewport:EditorPerspectiveViewport):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host != null) PresentationAuthoring.editOffset(host, viewport, authoringContext(app));
  }

  public static function saveView(app:EditorApp, viewport:EditorPerspectiveViewport):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host != null) PresentationAuthoring.saveView(host, viewport, authoringContext(app));
  }

  public static function addStep(app:EditorApp, viewport:EditorPerspectiveViewport):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host != null) PresentationAuthoring.addStep(host, viewport, authoringContext(app));
  }

  /** Cuts through part `id` and frames it. Only this viewport's display changes; the document and its views do not. */
  public static function inspectSection(viewport:EditorPerspectiveViewport, id:String):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host == null) throw "Section view needs an open assembly";
    PresentationAuthoring.inspectSection(host, viewport, id, targetId -> viewport.inspectObject(targetId));
  }

  public static function flipSection(viewport:EditorPerspectiveViewport):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host != null) PresentationAuthoring.flipSection(host, viewport);
  }

  /** Returns to the view and camera from before the inspection. */
  public static function closeSection(viewport:EditorPerspectiveViewport, fitAll:Bool = false):Void {
    final host = AssemblyPresentationHost.of(viewport.presentationHost);
    if (host != null) PresentationAuthoring.closeSection(host, viewport, fitAll, () -> viewport.fitAll());
  }
}
