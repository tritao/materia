package app.editor;

import app.EditorPerspectiveViewport;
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
@:access(app.EditorPerspectiveViewport) class PresentationControls {
  /**
   * Label of the assembly view the latest `build` showed, for the scene card's summary. Read from what build
   * already read, so the card adds no reads of the presentation of its own; empty without a presentation.
   */
  @:processWide("what the latest build of the one editor window showed, on the editor's thread")
  public static var lastViewLabel:String = "";

  static function explained(anchor:View, text:String):View
    return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);

  static function paragraph(text:String, ?color:haxeon.ui.Color):Text
    return new Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function rowStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4, rowGap = 4, wrapMode = LayoutWrapMode.Wrap};
    return style;
  }

  static function columnStyle():LayoutStyle {
    var style = new LayoutStyle {width = LayoutAxis.grow(), childGap = 4};
    return style;
  }

  public static function build(viewport:EditorPerspectiveViewport,
      changed:Void->Void,
      ?save:Void->Void,
      ?addStep:Void->Void,
      ?editOffset:Void->Void):View {
    var controller = viewport.presentation;
    var rows:Array<Keyed> = [];
    var enabled = viewport.presentationControlsEnabled();
    final locked = "Stop the simulation first";
    // The view's own actions stay beside its picker, whatever else is folded away.
    var reset = new Button("Reset view", null, () -> {
      viewport.resetPresentation();
      changed();
    }, enabled);
    var cells = [new Keyed("reset",
      explained(reset, enabled ? "Return to the default view and leave any procedure" : locked))];
    if (save != null) cells.push(new Keyed("save",
      explained(new Button("Save current view", null, save, enabled),
      enabled ? "Save the camera and explode as an assembly view" : locked)));
    var actions = new Keyed("actions", new Row(cells, rowStyle()));
    if (controller != null) {
      var options = [for (view in controller.record.views) new SelectOption<String>(view.id, view.label, view.id)];
      var selectStyle = new LayoutStyle();
      selectStyle.width = LayoutAxis.grow();
      var current = viewport.presentationFrame();
      var shown = current == null ? controller.cursor.view : current.view;
      lastViewLabel = "";
      for (view in controller.record.views) if (view.id == shown) lastViewLabel = view.label;
      var select = new Select<String>(options, current == null ? controller.cursor.view : current.view, id -> {
        viewport.selectPresentationView(id);
        changed();
      }, selectStyle, enabled: viewport.presentationControlsEnabled(), accessibilityLabel: "Assembly view");
      rows.push(new Keyed("views", select));
      rows.push(actions);
      if (!enabled) rows.push(new Keyed("locked",
        paragraph("Views, explode and procedures are locked during a simulation. Stop it to change them.")));
      var expanded = viewport.presentationControlsExpanded || viewport.presentationOffsetEditing();
      var disclosure = new Button(expanded ? "Hide controls" : "Explode & procedures", null, () -> {
        viewport.presentationControlsExpanded = !expanded;
        changed();
      }, !viewport.presentationOffsetEditing());
      rows.push(new Keyed("disclosure", disclosure));
      var percent = Math.round(controller.cursor.explode * 100);
      if (!expanded) {
        // Folding the slider away leaves the parts where they are.
        if (percent > 0) rows.push(new Keyed("exploded", new Text('Exploded $percent%')));
        return new Column(rows, columnStyle());
      }
      if (controller.record.explode.length > 0) {
        rows.push(new Keyed("explode-label",
          new Text('Explode · $percent%')));
        var slider = new Slider("Explode", controller.cursor.explode, 0, 1, 0.01, value -> {
          viewport.setPresentationExplode(value);
          changed();
        }, enabled: viewport.presentationControlsEnabled());
        rows.push(new Keyed("explode", slider));
      }
    }
    if (controller != null && controller.record.procedures.length > 0) {
      var options = [new SelectOption<String>("none", "No procedure", "")];
      for (procedure in controller.record.procedures) options.push(new SelectOption<String>(procedure.id,
        procedure.label,
        procedure.id));
      var picker = new Select<String>(options, controller.cursor.procedure == null ? "" : controller.cursor.procedure,
        id -> {
          viewport.selectPresentationProcedure(id == "" ? null : id);
          changed();
        }, enabled: viewport.presentationControlsEnabled(), accessibilityLabel: "Procedure");
      rows.push(new Keyed("procedure", picker));
      var procedure = controller.selectedProcedure();
      if (procedure != null) {
        var transport:Array<Keyed> = [];
        function action(id:String, label:String, active:Bool, run:Void->Void):Void {
          var button = new Button(label, null, () -> {
            run();
            changed();
          }, viewport.presentationControlsEnabled() && active);
          transport.push(new Keyed(id, button));
        }
        action("previous",
          "Previous",
          controller.cursor.step > 0 || controller.animating,
          viewport.previousPresentationStep);
        action("next",
          "Next",
          controller.cursor.step < procedure.steps.length && !controller.animating && !controller.failedMovement(),
          viewport.nextPresentationStep);
        action("restart",
          "Restart",
          controller.cursor.step > 0 || controller.animating,
          viewport.restartPresentationProcedure);
        rows.push(new Keyed("transport", new Row(transport, rowStyle())));
        var frame = viewport.presentationFrame();
        if (frame != null && frame.activeStep != null) {
          var step = frame.activeStep;
          rows.push(new Keyed("step-title",
            paragraph((controller.cursor.step + 1) + " / " + procedure.steps.length + " · " + step.title)));
          rows.push(new Keyed("instruction", paragraph(step.instruction)));
          if (frame.evidence != null) rows.push(new Keyed("evidence",
            new Text(frame.evidence,
            null,
            frame.evidence == "Failed" ? haxeon.ui.Color.fromBytes(180,
            35, 24) : frame.evidence == "Stale" ? haxeon.ui.Color.fromBytes(148,
            98,
            0) : null)));
        } else rows.push(new Keyed("complete", new Text("Procedure complete")));
      }
    }
    // Both edits act on the part selected in the scene.
    var selected = viewport.scene.object(viewport.scene.selectedId);
    var partSelected = selected != null && selected.id.startsWith("project:");
    var needsPart = !enabled ? locked : partSelected ? null : "Select an assembly part first";
    if (editOffset != null) {
      var editing = viewport.presentationOffsetEditing();
      var button = new Button(editing ? "Cancel offset edit" : "Edit explode offset", null, editOffset,
        enabled && (editing || partSelected));
      rows.push(new Keyed("edit-offset",
        explained(button, editing ? "Leave the offset as it was" : needsPart
        ?? "Drag how far the selected part moves when exploded")));
      if (editing) rows.push(new Keyed("offset-instruction",
        paragraph("Drag the orange handle along the offset direction. Escape cancels.")));
    }
    if (addStep != null) rows.push(new Keyed("add-step",
      explained(new Button("Add step", null, addStep, needsPart == null),
      needsPart ?? "Add a step that removes the selected part to the procedure")));
    if ((editOffset != null || addStep != null) && enabled && !partSelected) rows.push(new Keyed("needs-part",
      paragraph("Select an assembly part to edit its offset or add a step.")));
    if (controller == null) rows.push(actions);
    return new Column(rows, columnStyle());
  }
}
