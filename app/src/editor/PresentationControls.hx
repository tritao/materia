package app.editor;

import app.EditorPerspectiveViewport;
import haxeon.ui.core.View;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Select;
import haxeon.ui.widgets.controls.Slider;
import haxeon.ui.widgets.controls.Select.SelectOption;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.text.Text;

/** Shared controls for the main viewport, dock and picture-in-picture. */
class PresentationControls {
  /**
   * Label of the assembly view the latest `build` showed, for the scene card's summary. Read from what build
   * already read, so the card adds no reads of the presentation of its own; empty without a presentation.
   */
  public static var lastViewLabel:String = "";

  public static function build(
    viewport:EditorPerspectiveViewport,
    changed:Void -> Void,
    ?save:Void -> Void,
    ?addStep:Void -> Void,
    ?editOffset:Void -> Void
  ):View {
    var controller = viewport.presentation;
    var cells:Array<Keyed> = [];
    var rows:Array<Keyed> = [];
    if (controller != null) {
      var options = [for (view in controller.record.views) new SelectOption<String>(view.id, view.label, view.id)];
      var selectStyle = new LayoutStyle();
      selectStyle.width = LayoutAxis.grow();
      var current = viewport.presentationFrame();
      var shown = current == null ? controller.cursor.view : current.view;
      lastViewLabel = "";
      for (view in controller.record.views) if (view.id == shown) lastViewLabel = view.label;
      var select = new Select<String>(options, current == null ? controller.cursor.view : current.view, id -> {viewport.selectPresentationView(id);
      changed();
      }, selectStyle, enabled: viewport.presentationControlsEnabled(), accessibilityLabel: "Assembly view");
      rows.push(new Keyed("views", select));
      var expanded = viewport.presentationControlsExpanded || viewport.presentationOffsetEditing();
      var disclosure = new Button(expanded ? "Hide controls" : "Explode & procedures", null, () -> {viewport.presentationControlsExpanded = !expanded;
      changed();
      }, !viewport.presentationOffsetEditing()
      );
      rows.push(new Keyed("disclosure", disclosure));
      if (!expanded) {
        var compactStyle = new LayoutStyle();
        compactStyle.width = LayoutAxis.grow();
        compactStyle.childGap = 4;
        return new Column(rows, compactStyle);
      }
      if (controller.record.explode.length > 0) {
        rows.push(new Keyed(
          "explode-label",
          new Text("Explode · " + Std.int(controller.cursor.explode * 100) + "%")
        ));
        var slider = new Slider("Explode", controller.cursor.explode, 0, 1, 0.01, value -> {viewport.setPresentationExplode(value);
        changed();
        }, enabled: viewport.presentationControlsEnabled());
        rows.push(new Keyed("explode", slider));
      }
    }
    if (controller != null && controller.record.procedures.length > 0) {
      var options = [new SelectOption<String>("none", "No procedure", "")];
      for (procedure in controller.record.procedures) options.push(new SelectOption<String>(
        procedure.id,
        procedure.label,
        procedure.id
      ));
      var picker = new Select<String>(options, controller.cursor.procedure == null ? "" : controller.cursor.procedure,
        id -> {viewport.selectPresentationProcedure(id == "" ? null : id);
      changed();
      }, enabled: viewport.presentationControlsEnabled(), accessibilityLabel: "Procedure");
      rows.push(new Keyed("procedure", picker));
      var procedure = controller.selectedProcedure();
      if (procedure != null) {
        var transport:Array<Keyed> = [];
        function action(id:String, label:String, enabled:Bool, run:Void -> Void):Void {
          var button = new Button(label, null, () -> {run();
          changed();
          }, viewport.presentationControlsEnabled() && enabled
          );
          transport.push(new Keyed(id, button));
        }
        action(
          "previous",
          "Previous",
          controller.cursor.step > 0 || controller.animating,
          viewport.previousPresentationStep
        );
        action(
          "next",
          "Next",
          controller.cursor.step < procedure.steps.length && !controller.animating && !controller.failedMovement(),
          viewport.nextPresentationStep
        );
        action(
          "restart",
          "Restart",
          controller.cursor.step > 0 || controller.animating,
          viewport.restartPresentationProcedure
        );
        rows.push(new Keyed("transport", new Row(transport)));
        var frame = viewport.presentationFrame();
        if (frame != null && frame.activeStep != null) {
          var step = frame.activeStep;
          rows.push(new Keyed(
            "step-title",
            new Text((controller.cursor.step + 1) + " / " + procedure.steps.length + " · " + step.title)
          ));
          rows.push(new Keyed("instruction", new Text(step.instruction)));
          if (frame.evidence != null) rows.push(new Keyed(
            "evidence",
            new Text(
              frame.evidence,
              null,
              frame.evidence == "Failed" ? haxeon.ui.Color.fromBytes(180,
            35, 24) : frame.evidence == "Stale" ? haxeon.ui.Color.fromBytes(
              148,
              98,
              0
            ) : null
          )
          ));
        } else rows.push(new Keyed("complete", new Text("Procedure complete")));
      }
    }
    if (editOffset != null) {
      var button = new Button(viewport.presentationOffsetEditing() ? "Cancel offset edit" : "Edit explode offset", null, editOffset, viewport.presentationControlsEnabled()
      );
      rows.push(new Keyed("edit-offset", button));
      if (viewport.presentationOffsetEditing()) rows.push(new Keyed(
        "offset-instruction",
        new Text("Drag the orange handle along the offset direction. Escape cancels.")
      ));
    }
    if (addStep != null) {
      var button = new Button("Add step", null, addStep, viewport.presentationControlsEnabled()
      );
      rows.push(new Keyed("add-step", button));
    }
    var reset = new Button("Reset view", null, () -> {viewport.resetPresentation();
    changed();
    }, viewport.presentationControlsEnabled()
    );
    cells.push(new Keyed("reset", reset));
    if (save != null) {
      var button = new Button("Save current view", null, save, viewport.presentationControlsEnabled()
      );
      cells.push(new Keyed("save", button));
    }
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 4;
    rows.push(new Keyed("actions", new Row(cells, style)));
    return new Column(rows, style);
  }
}
