package app.editor.viewport;

import app.ui.EditorPerspectiveViewport;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;

/** Shared controls for the main viewport, dock and picture-in-picture. */
class PresentationControls {
  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  static function paragraph(text:String, ?color:haxeon.ui.Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function rowStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4, rowGap = 4, wrapMode = LayoutWrapMode.Wrap};
    return style;
  }

  static function columnStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4};
    return style;
  }

  static function appendViewAndExplode(viewport:EditorPerspectiveViewport, controller:PresentationController,
      actions:Keyed, enabled:Bool, changed:() -> Void, rows:Array<Keyed>):{
        expanded:Bool,
        viewLabel:String
      } {
    final options = [for (view in controller.record.views) SelectOption<String>(view.id, view.label, view.id)];
    final current = viewport.presentationFrame();
    final shown = current?.view ?? controller.cursor.view;
    var viewLabel = "";
    for (view in controller.record.views) {
      if (view.id == shown) viewLabel = view.label;
    }
    rows.push(Keyed("views", Select<String>(options, shown, id -> {
      viewport.selectPresentationView(id);
      changed();
    }, LayoutStyle {width = LayoutAxis.grow()}, enabled:, accessibilityLabel: "Assembly view")));
    rows.push(actions);
    if (!enabled) {
      rows.push(Keyed("locked",
        paragraph("Views, explode and procedures are locked during a simulation. Stop it to change them.")));
    }
    final expanded = viewport.presentationControlsExpanded || viewport.presentationOffsetEditing();
    rows.push(Keyed("disclosure", Button(expanded ? "Hide controls" : "Explode & procedures", null, () -> {
      viewport.presentationControlsExpanded = !expanded;
      changed();
    }, !viewport.presentationOffsetEditing())));
    final percent = Math.round(controller.cursor.explode * 100);
    if (!expanded) {
      // Folding the slider away leaves the parts where they are.
      if (percent > 0) rows.push(Keyed("exploded", Text('Exploded $percent%')));
      return {expanded: false, viewLabel: viewLabel};
    }
    if (controller.record.explode.length > 0) {
      rows.push(Keyed("explode-label", Text('Explode · $percent%')));
      rows.push(Keyed("explode", Slider("Explode", controller.cursor.explode, 0, 1, 0.01, value -> {
        viewport.setPresentationExplode(value);
        changed();
      }, enabled:)));
    }
    return {expanded: true, viewLabel: viewLabel};
  }

  static function appendProcedureControls(viewport:EditorPerspectiveViewport, controller:PresentationController,
      enabled:Bool, changed:() -> Void, rows:Array<Keyed>):Void {
    if (controller.record.procedures.length == 0) return;
    final options = [SelectOption<String>("none", "No procedure", "")];
    for (procedure in controller.record.procedures) {
      options.push(SelectOption<String>(procedure.id,
        procedure.label, procedure.id));
    }
    rows.push(Keyed("procedure",
      Select<String>(options, controller.cursor.procedure ?? "", id -> {
        viewport.selectPresentationProcedure(id == "" ? null : id);
        changed();
      }, enabled:, accessibilityLabel: "Procedure")));
    final procedure = controller.selectedProcedure();
    if (procedure == null) return;
    function action(id:String, label:String, active:Bool, run:() -> Void):Keyed {
      return Keyed(id, Button(label, null, () -> {
        run();
        changed();
      }, enabled && active));
    }
    rows.push(Keyed("transport", Row([
      action("previous", "Previous", controller.cursor.step > 0 || controller.animating,
        viewport.previousPresentationStep),
      action("next", "Next",
        controller.cursor.step < procedure.steps.length && !controller.animating && !controller.failedMovement(),
        viewport.nextPresentationStep),
      action("restart", "Restart", controller.cursor.step > 0 || controller.animating,
        viewport.restartPresentationProcedure)
    ], rowStyle())));
    final frame = viewport.presentationFrame();
    if (frame != null && frame.activeStep != null) {
      final step = frame.activeStep;
      rows.push(Keyed("step-title",
        paragraph((controller.cursor.step + 1) + " / " + procedure.steps.length + " · " + step.title)));
      rows.push(Keyed("instruction", paragraph(step.instruction)));
      if (frame.evidence != null) {
        rows.push(Keyed("evidence", Text(frame.evidence, null,
          if (frame.evidence == "Failed") haxeon.ui.Color.fromBytes(180, 35,
          24) else if (frame.evidence == "Stale") haxeon.ui.Color.fromBytes(148, 98, 0) else null)));
      }
    } else {
      rows.push(Keyed("complete", Text("Procedure complete")));
    }
  }

  static function appendPartEditControls(viewport:EditorPerspectiveViewport, enabled:Bool, locked:String,
      addStep:Null<() -> Void>, editOffset:Null<() -> Void>, rows:Array<Keyed>):Void {
    final selected = viewport.scene.object(viewport.scene.selectedId);
    final partSelected = selected != null
      && (projectkit.scene.ProjectSceneId.isProject(selected.id)
      || selected.id.startsWith(simkit.blueprint.ui.BlueprintScene.OBJECT_PREFIX));
    final needsPart = if (!enabled) locked else if (partSelected) null else "Select an assembly part first";
    if (editOffset != null) {
      final editing = viewport.presentationOffsetEditing();
      final button = Button(editing ? "Cancel offset edit" : "Edit explode offset", null, editOffset,
        enabled && (editing || partSelected));
      rows.push(Keyed("edit-offset", explained(button, editing ? "Leave the offset as it was" : needsPart
        ?? "Drag how far the selected part moves when exploded")));
      if (editing) {
        rows.push(Keyed("offset-instruction",
          paragraph("Drag the orange handle along the offset direction. Escape cancels.")));
      }
    }
    if (addStep != null) {
      rows.push(Keyed("add-step",
        explained(Button("Add step", null, addStep, needsPart == null),
        needsPart ?? "Add a step that removes the selected part to the procedure")));
    }
    if ((editOffset != null || addStep != null) && enabled && !partSelected) {
      rows.push(Keyed("needs-part",
        paragraph("Select an assembly part to edit its offset or add a step.")));
    }
  }

  public static function build(viewport:EditorPerspectiveViewport,
      changed:() -> Void,
      ?save:() -> Void,
      ?addStep:() -> Void,
      ?editOffset:() -> Void):View
    return buildWithLabel(viewport, changed, save, addStep, editOffset).view;

  public static function buildWithLabel(viewport:EditorPerspectiveViewport,
      changed:() -> Void,
      ?save:() -> Void,
      ?addStep:() -> Void,
      ?editOffset:() -> Void):{
        view:View,
        viewLabel:String
      } {
    final controller = viewport.presentation;
    final rows:Array<Keyed> = [];
    final enabled = viewport.presentationControlsEnabled();
    final locked = "Stop the simulation first";
    // The view's own actions stay beside its picker, whatever else is folded away.
    final reset = Button("Reset view", null, () -> {
      viewport.resetPresentation();
      changed();
    }, enabled);
    final cells = [Keyed("reset",
      explained(reset, enabled ? "Return to the default view and leave any procedure" : locked))];
    if (save != null) {
      cells.push(Keyed("save",
        explained(Button("Save current view", null, save, enabled),
        enabled ? "Save the camera and explode as an assembly view" : locked)));
    }
    final actions = Keyed("actions", Row(cells, rowStyle()));
    var viewLabel = "";
    if (controller != null) {
      final header = appendViewAndExplode(viewport, controller, actions, enabled, changed, rows);
      viewLabel = header.viewLabel;
      if (!header.expanded) return {view: Column(rows, columnStyle()), viewLabel: viewLabel};
      appendProcedureControls(viewport, controller, enabled, changed, rows);
    }
    appendPartEditControls(viewport, enabled, locked, addStep, editOffset, rows);
    if (controller == null) rows.push(actions);
    return {view: Column(rows, columnStyle()), viewLabel: viewLabel};
  }
}
