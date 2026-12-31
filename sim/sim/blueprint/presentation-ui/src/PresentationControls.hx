package materia.sim.blueprint.presentation.ui;

import app.core.ui.ViewportPresentationHost.ViewportPresentationControlActions;
import app.core.ui.ViewportPresentationHost.ViewportPresentationControlsView;
import app.core.ui.ViewportPresentationHost.ViewportPresentationTarget;
import haxeon.ui.Color;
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

  static function paragraph(text:String, ?color:Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function rowStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4, rowGap = 4, wrapMode = LayoutWrapMode.Wrap};
    return style;
  }

  static function columnStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 4};
    return style;
  }

  /** Picks the assembly view, or null without a presentation. */
  public static function viewSelect(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      changed:() -> Void, minimum:Float = 0.0):Null<View> {
    final controller = host.controller;
    if (controller == null) return null;
    final frame = host.frame();
    final style = LayoutStyle();
    style.width = LayoutAxis.grow(minimum);
    return Select<String>([for (view in controller.record.views) SelectOption<String>(view.id, view.label, view.id)],
      frame?.view ?? controller.cursor.view, id -> {
        host.selectView(id, target);
        changed();
      }, style, accessibilityLabel: "Inspection camera view");
  }

  static function appendViewAndExplode(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
    controller:PresentationController, context:{final actions:Keyed;
  final enabled:Bool;
  final changed:() -> Void;
  final rows:Array<Keyed>;
  }):{
    expanded:Bool,
    viewLabel:String
  } {
    final options = [for (view in controller.record.views) SelectOption<String>(view.id, view.label, view.id)];
    final current = host.frame();
    final shown = current?.view ?? controller.cursor.view;
    var viewLabel = "";
    for (view in controller.record.views) {
      if (view.id == shown) viewLabel = view.label;
    }
    context.rows.push(Keyed("views", Select<String>(options, shown, id -> {
      host.selectView(id, target);
      context.changed();
    }, LayoutStyle {width = LayoutAxis.grow()}, enabled: context.enabled, accessibilityLabel: "Assembly view")));
    context.rows.push(context.actions);
    if (!context.enabled) {
      context.rows.push(Keyed("locked",
        paragraph("Views, explode and procedures are locked during a simulation. Stop it to change them.")));
    }
    final expanded = target.controlsExpanded() || host.isOffsetEditing();
    context.rows.push(Keyed("disclosure", Button(expanded ? "Hide controls" : "Explode & procedures", null, () -> {
      target.setControlsExpanded(!expanded);
      context.changed();
    }, !host.isOffsetEditing())));
    final percent = Math.round(controller.cursor.explode * 100);
    if (!expanded) {
      // Folding the slider away leaves the parts where they are.
      if (percent > 0) context.rows.push(Keyed("exploded", Text('Exploded $percent%')));
      return {expanded: false, viewLabel: viewLabel};
    }
    if (controller.record.explode.length > 0) {
      context.rows.push(Keyed("explode-label", Text('Explode · $percent%')));
      context.rows.push(Keyed("explode", Slider("Explode", controller.cursor.explode, 0, 1, 0.01, value -> {
        host.setExplode(value, target);
        context.changed();
      }, enabled: context.enabled)));
    }
    return {expanded: true, viewLabel: viewLabel};
  }

  static function appendProcedureControls(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
    controller:PresentationController, context:{final enabled:Bool;
  final changed:() -> Void;
  final rows:Array<Keyed>;
  }):Void {
    if (controller.record.procedures.length == 0) return;
    final options = [SelectOption<String>("none", "No procedure", "")];
    for (procedure in controller.record.procedures) {
      options.push(SelectOption<String>(procedure.id, procedure.label, procedure.id));
    }
    context.rows.push(Keyed("procedure",
      Select<String>(options, controller.cursor.procedure ?? "", id -> {
        host.selectProcedure(id == "" ? null : id, target);
        context.changed();
      }, enabled: context.enabled, accessibilityLabel: "Procedure")));
    final procedure = controller.selectedProcedure();
    if (procedure == null) return;
    function action(id:String, label:String, active:Bool, run:() -> Void):Keyed {
      return Keyed(id, Button(label, null, () -> {
        run();
        context.changed();
      }, context.enabled && active));
    }
    context.rows.push(Keyed("transport", Row([
      action("previous", "Previous", controller.cursor.step > 0 || controller.animating,
        () -> host.previousStep(target)),
      action("next", "Next",
        controller.cursor.step < procedure.steps.length && !controller.animating && !controller.failedMovement(),
        () -> host.nextStep(target)),
      action("restart", "Restart", controller.cursor.step > 0 || controller.animating,
        () -> host.restartProcedure(target))
    ], rowStyle())));
    final frame = host.frame();
    if (frame != null && frame.activeStep != null) {
      final step = frame.activeStep;
      context.rows.push(Keyed("step-title",
        paragraph((controller.cursor.step + 1) + " / " + procedure.steps.length + " · " + step.title)));
      context.rows.push(Keyed("instruction", paragraph(step.instruction)));
      if (frame.evidence != null) {
        context.rows.push(Keyed("evidence", Text(frame.evidence, null,
          if (frame.evidence == "Failed") Color.fromBytes(180, 35, 24)
          else if (frame.evidence == "Stale") Color.fromBytes(148, 98, 0)
          else null)));
      }
    } else {
      context.rows.push(Keyed("complete", Text("Procedure complete")));
    }
  }

  static function appendPartEditControls(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      actions:ViewportPresentationControlActions, enabled:Bool, rows:Array<Keyed>):Void {
    final locked = "Stop the simulation first";
    final scene = target.sceneSurface();
    final selected = scene.sceneObject(scene.selectedId);
    final partSelected = selected != null && ViewportPresentation.isAssemblyObject(selected.id);
    final needsPart = if (!enabled) locked else if (partSelected) null else "Select an assembly part first";
    final editOffset = actions.editOffset;
    if (editOffset != null) {
      final editing = host.isOffsetEditing();
      final button = Button(editing ? "Cancel offset edit" : "Edit explode offset", null, editOffset,
        enabled && (editing || partSelected));
      rows.push(Keyed("edit-offset", explained(button, editing ? "Leave the offset as it was" : needsPart
        ?? "Drag how far the selected part moves when exploded")));
      if (editing) {
        rows.push(Keyed("offset-instruction",
          paragraph("Drag the orange handle along the offset direction. Escape cancels.")));
      }
    }
    final addStep = actions.addStep;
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

  public static function buildWithLabel(host:AssemblyPresentationHost, target:ViewportPresentationTarget,
      actions:ViewportPresentationControlActions):ViewportPresentationControlsView {
    final controller = host.controller;
    final rows:Array<Keyed> = [];
    final enabled = !target.isSimulationActive();
    final locked = "Stop the simulation first";
    // The view's own actions stay beside its picker, whatever else is folded away.
    final reset = Button("Reset view", null, () -> {
      host.reset(target);
      actions.changed();
    }, enabled);
    final cells = [Keyed("reset",
      explained(reset, enabled ? "Return to the default view and leave any procedure" : locked))];
    final save = actions.save;
    if (save != null) {
      cells.push(Keyed("save",
        explained(Button("Save current view", null, save, enabled),
        enabled ? "Save the camera and explode as an assembly view" : locked)));
    }
    final actionRow = Keyed("actions", Row(cells, rowStyle()));
    var viewLabel = "";
    if (controller != null) {
      final header = appendViewAndExplode(host, target, controller, {
        actions: actionRow,
        enabled: enabled,
        changed: actions.changed,
        rows: rows
      });
      viewLabel = header.viewLabel;
      if (!header.expanded) return {view: Column(rows, columnStyle()), viewLabel: viewLabel};
      appendProcedureControls(host, target, controller, {
        enabled: enabled,
        changed: actions.changed,
        rows: rows
      });
    }
    appendPartEditControls(host, target, actions, enabled, rows);
    if (controller == null) rows.push(actionRow);
    return {view: Column(rows, columnStyle()), viewLabel: viewLabel};
  }
}
