package app.viewport;

import materia.sim.ui.SensorConfiguration;
import app.EditorApp;
import app.core.ui.EditorWorkspaceLayout;
import app.core.ui.SceneCollisionPair;
import app.simulation.ApplicationPresentationSnapshot;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationMotion;
import materia.presentation.AssemblyPresentation.PresentationSource;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.presentation.AssemblyPresentation.StepAction;
import materia.sim.runtime.SceneCollision;
import materia.sim.runtime.SceneCollision.SceneCollisionEntry;
import materia.sim.ui.RobotViewportOverlayLayer;
import materia.sim.ui.SimulationEditorExtension;
import materia.sim.ui.ViewportRobotAnnotations;
import materia.project.scene.PresentationCopies;

/** Presentation viewport wiring, saved views, explode offset editing, and illustrative step authoring. */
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
    final sim = app.simState;
    final preview = sim.kinematicPreview;
    if (preview != null) {
      sim.activeFramePresentation = ApplicationPresentationSnapshot(null,
        [],
        preview.poses(),
        materia.sim.SimulationFidelity.Kinematic, {
          geometryTime: preview.geometryTime(),
          geometryRevision: preview.geometryRevision()
        });
    } else if (app.simulation.isActive()) sim.activeFramePresentation = app.simulation.capturePresentationSnapshot();
    else sim.idleFramePresentation = app.simulation.capturePresentationSnapshot();
    app.session.workbenches().updateFrame(app);
    viewport = app.perspectiveViewport;
    if (viewport != null) {
      configure(app);
      viewport.setPlacementOptions(app.gridSnapEnabled, app.gridSpacing, app.gridVisible);
      final frame = app.currentFramePresentation();
      final active = app.simulation.isActive() || sim.kinematicPreview != null;
      if (sim.syncedPerspectiveViewport != viewport || sim.syncedPerspectiveFrame != frame
        || sim.syncedPerspectiveActive != active) {
        viewport.setSimulationState(active,
          frame == null ? [] : frame.environment,
          frame == null ? 0 : frame.revision,
          frame?.robots);
        sim.syncedPerspectiveViewport = viewport;
        sim.syncedPerspectiveFrame = frame;
        sim.syncedPerspectiveActive = active;
      }
      final robotLayer = RobotViewportOverlayLayer.existing(app.scene);
      if (robotLayer != null) robotLayer.delegatedToRenderSurface = true;
      viewport.setSimulationOverlays(app.simulationOverlaysVisible);
      final inspectedSensor = EditorWorkspaceLayout.panelVisible(app.workspace.root, "sensors")
        ? SensorConfiguration.of(app.session).selected() : null;
      final annotationSettings = app.preferences.store;
      viewport.setAnnotations(ViewportAnnotations({
        enabled: app.simulationOverlaysVisible,
        sensors: annotationSettings.getBool(SimulationEditorExtension.SENSOR_MOUNTS),
        readings: annotationSettings.getBool(SimulationEditorExtension.SENSOR_READINGS),
        links: annotationSettings.getBool(SimulationEditorExtension.LINK_FRAMES),
        throughGeometry: annotationSettings.getBool(SimulationEditorExtension.ANNOTATIONS_THROUGH_GEOMETRY),
        robotId: inspectedSensor == null ? null : SensorConfiguration.of(app.session).robotId,
        sensorId: inspectedSensor?.id,
        collisions: annotationSettings.getBool(SimulationEditorExtension.COLLISION_DETAILS)
      }));
      if (viewport.annotationsRequested()) {
        final previewKey = app.session.generation + ":" + SensorConfiguration.of(app.session).document.revision + ":"
          + app.scene.visualRevision;
        if (sim.annotationPreviewKey != previewKey) {
          sim.annotationPreview = ViewportRobotAnnotations.authored(SensorConfiguration.of(app.session),
            app.session.liveAssemblyState,
            app.session.assemblyUnitMetres());
          sim.annotationPreviewKey = previewKey;
        }
        var annotationRevision = previewKey;
        if (active && frame != null) {
          annotationRevision += ":" + frame.revision;
          for (robot in frame.robots) {
            for (sensor in robot.sensors)
              annotationRevision += ":" + robot.id + ":" + sensor.sensorId + ":" + sensor.sequence;
          }
        }
        viewport.setAnnotationRobots(active && frame != null
          ? ViewportRobotAnnotations.measured(frame.robots, sim.annotationPreview) : sim.annotationPreview,
          annotationRevision);
      }
      viewport.setCosmeticThreads(app.cosmeticThreadsVisible);
      viewport.setCollisions(editingCollisions(app));
      viewport.syncMissionOverlay(app.missionController,
        app.simulation.isActive() && app.simulationOverlaysVisible);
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
    final sim = app.simState;
    final integrityPairs = app.activeDomain()?.integrityCollisionPairs(app.session) ?? [];
    if (!app.collisionsVisible) {
      sim.collisionSummary = null;
      return integrityPairs;
    }
    var collision = sim.sceneCollision;
    if (collision == null) {
      collision = SceneCollision.native();
      sim.sceneCollision = collision;
    }
    var entries:Array<SceneCollisionEntry>;
    final frame = app.simulation.isActive() || sim.kinematicPreview != null ? sim.activeFramePresentation : null;
    try entries = frame == null ? collision.query(app.scene.simulated, app.session.surfaces.simulation,
      app.collisionNearMillimetres / 1000.0,
      SceneCollision.EDITING_CONTACT, {
        projectGeneration: app.session.generation
      }) : collision.query(app.scene.simulated,
      app.session.surfaces.simulation,
      app.collisionNearMillimetres / 1000.0,
      SceneCollision.SIMULATION_CONTACT, {
        poses: frame.environment,
        posesRevision: frame.revision,
        projectGeneration: app.session.generation
      }) catch (error:Exception) {
        sim.collisionSummary = "Collisions unavailable: " + '$error';
        return integrityPairs;
      }
    sim.collisionSummary = SceneCollision.summary(entries, id -> {
      final item = app.scene.object(id);
      return item == null ? id : item.label;
    });
    final pairs = [for (entry in entries) SceneCollisionPair(entry.a,
      entry.b,
      entry.distance,
      entry.pointA,
      entry.pointB,
      entry.colliding())];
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

  public static function configure(app:EditorApp):Void {
    final viewport = app.perspectiveViewport;
    if (viewport == null) return;
    final activeViewport = viewport;
    app.activeDomain()?.attachViewportHandles(app.session, activeViewport, app.scene);
    final wbContext = app.session.workbenchContext(app.files);
    activeViewport.overlayLayers.clear();
    for (layer in app.session.workbenches().collectViewportOverlays(wbContext)) {
      activeViewport.overlayLayers.add(layer);
    }
    final part = app.scene.cad.part;
    if (part != null && part.previewScheduler == null) part.previewScheduler = activeViewport.host.scheduler;
    if (activeViewport.parameters == null) {
      final handles = app.session.workbenches().collectViewportHandles(wbContext);
      if (handles.length > 0) {
        activeViewport.parameters = handles[0];
        for (i in 1...handles.length) handles[i].dispose();
      }
    }
    final controller = activeViewport.presentation;
    if (controller == null || controller.record != app.session.presentation
      || controller.definition != app.session.projectAssemblyDefinition) {
      activeViewport.setPresentation(app.session.presentation,
        app.session.projectAssemblyDefinition,
        app.session.presentationCenters(),
        app.session.assemblyUnitMetres());
    }
    if (activeViewport.solvePresentationJoints == null) {
      activeViewport.solvePresentationJoints = app.session.presentationJointPoses;
    }
    activeViewport.presentationGeometryFingerprint = app.session.presentationGeometryFingerprint;
    if (activeViewport.onContextMenu == null) {
      activeViewport.onContextMenu = (x, y) -> {
        if (app.documents.blocked()) return;
        app.chrome.contextMenuX = x;
        app.chrome.contextMenuY = y;
        app.chrome.contextMenuVisible = true;
        app.invalidateView();
      };
    }
    if (activeViewport.onSectionEdit == null) {
      activeViewport.onSectionEdit = planes -> saveView(app, activeViewport, planes);
    }
  }

  public static function editOffset(app:EditorApp, viewport:EditorPerspectiveViewport):Void {
    if (viewport.presentationOffsetEditing()) {
      viewport.cancelPresentationOffsetEdit();
      app.invalidateView();
      return;
    }
    final selected = app.scene.selectedId;
    if (!viewport.beginPresentationOffsetEdit(selected, offset -> {
      app.session.savePresentationOffset(offset);
      configure(app);
      app.invalidateView();
    })) {
      app.log("Select an assembly part, then drag its orange offset handle. Orbit if the direction points into the camera.");
    }
    app.invalidateView();
  }

  public static function saveView(app:EditorApp, viewport:EditorPerspectiveViewport,
      ?sections:Array<SectionPlane>):Void {
    final controller = viewport.presentation;
    if (controller == null) return;
    var id = controller.cursor.view;
    final existing = controller.record.views.filter(v -> v.id == id)[0];
    if (sections == null || !(switch (existing.source) {
      case PresentationSource.Authored: true;
      default: false;
    })) {
      var index = 1;
      while (controller.record.views.any(v -> v.id == "view-" + index)) index++;
      id = "view-" + index;
    }
    final view = viewport.capturePresentationView(id, sections == null ? "Saved view " + id : "Section view");
    if (sections != null) view.sections = sections;
    app.session.savePresentationView(view);
    configure(app);
    viewport.selectPresentationView(id);

    app.invalidateView();
  }

  public static function addStep(app:EditorApp, viewport:EditorPerspectiveViewport):Void {
    final controller = viewport.presentation;
    final item = app.scene.object(app.scene.selectedId);
    final occurrence = item == null ? null : app.session.assemblyOccurrenceId(item.id);
    if (controller == null || item == null || occurrence == null) {
      app.log("Select an assembly part before adding a procedure step.");
      return;
    }
    final select:PartSelector = {occurrence: occurrence, subtree: false};
    final selected = controller.selectedProcedure();
    var procedure:Procedure = selected == null ? {
      id: "", label: "Service procedure", kind: Service, start: Assembled, steps: [], source: Authored
    } : PresentationCopies.procedure(selected);
    if (!(switch (procedure.source) {
      case Authored: true;
      default: false;
    }) || procedure.id == "") {
      var index = 1;
      while (controller.record.procedures.any(p -> p.id == "procedure-" + index)) index++;
      function illustrativeMotion(motion:PresentationMotion):PresentationMotion
        return {path: motion.path, evidence: Illustrative};
      function illustrativeAction(action:StepAction):StepAction
        return switch (action) {
          case Remove(s, m): Remove(s, illustrativeMotion(m));
          case Install(s, m): Install(s, illustrativeMotion(m));
          case RemoveGroup(members):
            RemoveGroup([for (member in members) {select: member.select, motion: illustrativeMotion(member.motion)}]);
          case InstallGroup(members):
            InstallGroup([for (member in members) {select: member.select, motion: illustrativeMotion(member.motion)}]);
          case SetJoints(_) | Note: action;
        };
      procedure = {
        id: "procedure-" + index,
        label: procedure.label,
        kind: procedure.kind,
        start: procedure.start,
        steps: [for (step in procedure.steps) {
          id: step.id,
          title: step.title,
          instruction: step.instruction,
          view: step.view,
          highlight: step.highlight,
          action: illustrativeAction(step.action)
        }],
        source: Authored
      };
    }
    var direction = AssemblyVector(0, 0, 1);
    var distance = Math.max(item.width, Math.max(item.height, item.depth)) * 2 / app.session.assemblyUnitMetres();
    for (offset in controller.record.explode) {
      if (offset.select.occurrence == select.occurrence) {
        direction = offset.direction;
        distance = offset.distance;
        break;
      }
    }
    var index = 1;
    while (procedure.steps.any(s -> s.id == "step-" + index)) index++;
    procedure.steps.push({
      id: "step-" + index,
      title: "Remove " + item.label,
      instruction: "Withdraw " + item.label + " along the illustrated path.",
      view: controller.cursor.view,
      highlight: [select],
      action: Remove(select, {
        path: [
          AssemblyVector(0, 0, 0),
          AssemblyVector(direction.x * distance, direction.y * distance, direction.z * distance)
        ],
        evidence: Illustrative
      })
    });
    app.session.savePresentationProcedure(procedure);
    configure(app);
    viewport.selectPresentationProcedure(procedure.id);
    final current = viewport.presentation;
    if (current != null) {
      for (_ in 0...procedure.steps.length - 1) current.next(false);
    }

    app.invalidateView();
  }

  /** Cuts through part `id` and frames it. Only this viewport's display changes; the document and its views do not. */
  public static function inspectSection(viewport:EditorPerspectiveViewport, id:String):Void {
    if (viewport.presentation == null) throw "Section view needs an open assembly";
    final before = viewport.camera.state();
    viewport.onSectionEdit = planes -> showSection(viewport, planes, before);
    viewport.inspectObject(id);
  }

  public static function flipSection(viewport:EditorPerspectiveViewport):Void {
    viewport.onSectionEdit = planes -> showSection(viewport, planes);
    viewport.flipSection();
  }

  static function showSection(viewport:EditorPerspectiveViewport, planes:Array<SectionPlane>,
      ?camera:Array<Float>):Void {
    // Ends an offset edit's preview and drops the evaluated frame, so the next one takes the new section.
    viewport.cancelPresentationOffsetEdit();
    final controller = viewport.presentation;
    controller?.showInspection(planes, camera);
    viewport.preparePresentationFrame();
  }

  /** Returns to the view and camera from before the inspection. */
  public static function closeSection(viewport:EditorPerspectiveViewport, fitAll:Bool = false):Void {
    viewport.cancelPresentationOffsetEdit();
    final controller = viewport.presentation;
    final camera = controller?.closeInspection();
    if (camera != null) viewport.camera.restore(camera);
    viewport.preparePresentationFrame();
    if (fitAll) viewport.fitAll();
  }
}
