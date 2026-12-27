package app.ui;

import app.Main.ReferenceEditorApp;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationMotion;
import materia.presentation.AssemblyPresentation.PresentationSource;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.presentation.AssemblyPresentation.StepAction;
import projectkit.scene.PresentationCopies;

/** Presentation viewport wiring, saved views, explode offset editing, and illustrative step authoring. */
class PresentationViewportController {
  public static function configure(app:ReferenceEditorApp):Void {
    final viewport = app.perspectiveViewport;
    if (viewport == null) return;
    final activeViewport = viewport;
    app.activeDomain()?.attachViewportHandles(app.session, activeViewport, app.scene);
    final wbContext = app.session.workbenchContext(app.files);
    activeViewport.overlayLayers.clear();
    for (layer in app.session.workbenches().collectViewportOverlays(wbContext)) {
      activeViewport.overlayLayers.add(layer);
    }
    final part = app.scene.part;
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
        app.contextMenuX = x;
        app.contextMenuY = y;
        app.contextMenuVisible = true;
        app.invalidateView();
      };
    }
    if (activeViewport.onSectionEdit == null) {
      activeViewport.onSectionEdit = planes -> saveView(app, activeViewport, planes);
    }
  }

  public static function editOffset(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Void {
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

  public static function saveView(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport,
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

  public static function addStep(app:ReferenceEditorApp, viewport:EditorPerspectiveViewport):Void {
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
}
