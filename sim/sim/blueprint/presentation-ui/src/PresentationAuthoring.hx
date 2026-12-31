package materia.sim.blueprint.presentation.ui;

import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.presentation.AssemblyPresentation.PartSelector;
import materia.presentation.AssemblyPresentation.PresentationMotion;
import materia.presentation.AssemblyPresentation.PresentationSource;
import materia.presentation.AssemblyPresentation.PresentationView;
import materia.presentation.AssemblyPresentation.Procedure;
import materia.presentation.AssemblyPresentation.SectionPlane;
import materia.presentation.AssemblyPresentation.StepAction;
import materia.project.scene.PresentationCopies;

/** Callbacks supplied by the editor shell for presentation authoring actions. */
typedef PresentationAuthoringContext = {
  final store:AssemblyPresentationStore;
  final reconfigure:() -> Void;
  final invalidate:() -> Void;
  final log:(String) -> Void;
  final unitMetres:() -> Float;
  final occurrenceId:(String) -> Null<String>;
}

/** Saved views, explode offset editing, section inspection, and illustrative procedure step authoring. */
class PresentationAuthoring {
  public static function editOffset(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      context:PresentationAuthoringContext):Void {
    if (host.isOffsetEditing()) {
      host.cancelOffsetEdit(target);
      context.invalidate();
      return;
    }
    final selected = target.sceneSurface().selectedId;
    if (!host.beginOffsetEdit(target, selected, offset -> {
      context.store.saveOffset(offset);
      context.reconfigure();
      context.invalidate();
    })) {
      context.log("Select an assembly part, then drag its orange offset handle. Orbit if the direction points into the camera.");
    }
    context.invalidate();
  }

  public static function saveView(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      context:PresentationAuthoringContext, ?sections:Array<SectionPlane>):Void {
    final controller = host.controller;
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
    final view:PresentationView = host.captureView(target, id,
      sections == null ? "Saved view " + id : "Section view");
    if (sections != null) view.sections = sections;
    context.store.saveView(view);
    context.reconfigure();
    host.selectView(id, target);
    context.invalidate();
  }

  public static function addStep(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      context:PresentationAuthoringContext):Void {
    final controller = host.controller;
    final scene = target.sceneSurface();
    final item = scene.sceneObject(scene.selectedId);
    final occurrence = item == null ? null : context.occurrenceId(item.id);
    if (controller == null || item == null || occurrence == null) {
      context.log("Select an assembly part before adding a procedure step.");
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
    var distance = Math.max(item.width, Math.max(item.height, item.depth)) * 2 / context.unitMetres();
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
    context.store.saveProcedure(procedure);
    context.reconfigure();
    host.selectProcedure(procedure.id, target);
    final current = host.controller;
    if (current != null) {
      for (_ in 0...procedure.steps.length - 1) current.next(false);
    }
    context.invalidate();
  }

  /** Cuts through part `id` and frames it. Only this viewport's display changes; the document and its views do not. */
  public static function inspectSection(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      id:String, inspectObject:(String) -> Void):Void {
    if (host.controller == null) throw "Section view needs an open assembly";
    final before = target.perspectiveCamera().state();
    host.onSectionEdit = planes -> showSection(host, target, planes, before);
    inspectObject(id);
  }

  public static function flipSection(host:AssemblyPresentationHost, target:ViewportPresentationTarget):Void {
    host.onSectionEdit = planes -> showSection(host, target, planes);
    host.flipSection(target);
  }

  public static function showSection(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      planes:Array<SectionPlane>, ?camera:Array<Float>):Void {
    // Ends an offset edit's preview and drops the evaluated frame, so the next one takes the new section.
    host.cancelOffsetEdit(target);
    host.controller?.showInspection(planes, camera);
    host.prepareFrame(target);
  }

  /** Returns to the view and camera from before the inspection. */
  public static function closeSection(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      fitAll:Bool, runFitAll:() -> Void):Void {
    host.cancelOffsetEdit(target);
    final camera = host.controller?.closeInspection();
    if (camera != null) target.perspectiveCamera().restore(camera);
    host.prepareFrame(target);
    if (fitAll) runFitAll();
  }
}
