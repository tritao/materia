package app.editor;

import std.Observable;

import app.EditorPerspectiveViewport;
import app.Main.ReferenceEditorApp;
import app.MachineControlModel;
import materia.presentation.AssemblyPresentation.SectionPlane;
import haxeon.ui.Length;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.BuildContext;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Checkbox;
import app.ProjectJointEdit;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;

/** Manual travel testing in design mode, independent of the selected component. */
@:access(app.Main
  .ReferenceEditorApp) @:access(app.EditorPerspectiveViewport) class MachineControlPanel implements Observable {
  var drafts:Map<String, String> = [];
  /** Axes with detents that the user has set to turn freely instead of clicking into their positions. */
  var freeAxes:Map<String, Bool> = [];
  final scroll = new ScrollController();
  var generation = -1;
  var error:Null<String>;
  var edit:Null<ProjectJointEdit>;
  var editAxis:Null<String>;
  var editOwner:Null<ReferenceEditorApp>;
  var pointer:Null<{id:Int, x:Float, y:Float}>;
  public function new() {}
  public function dragging():Bool return edit != null;
  public function commitGesture():Void finishGesture(true);
  public function cancelGesture():Void finishGesture(false);
  function finishGesture(commit:Bool):Void {
    var current = edit, owner = editOwner, captured = pointer;
    edit = null;
    editAxis = null;
    editOwner = null;
    pointer = null;
    if (current == null) return;
    if (commit) current.commit();
    else current.cancel();
    if (owner != null) {
      if (captured != null) owner.ui.pointerCancel(captured.id, captured.x, captured.y);
      owner.invalidateView();
    }
  }
  public static function rotaryTitle(id:String):String {
    var path = id.split("/"), leaf = path.pop();
    if (leaf == null) return "Rotation";
    var stem = leaf == "rotor-turn" && path.length > 0 ? path[path.length - 1] : leaf.replace("-turn", "");
    stem = stem.replace("-", " ").replace("_", " ");
    var title = stem.substr(0, 1).toUpperCase() + stem.substr(1) + " rotation";
    var scope = leaf == "rotor-turn" ? path.slice(0, path.length - 1) : path;
    return scope.length == 0 ? title : scope.join(" / ") + " · " + title;
  }
  /** Cuts through part `id` and frames it. Only this viewport's display changes; the document and its views do not. */
  static function inspectSection(viewport:EditorPerspectiveViewport, id:String):Void {
    if (viewport.presentation == null) throw "Section view needs an open assembly";
    var before = viewport.camera.state();
    viewport.onSectionEdit = planes -> showSection(viewport, planes, before);
    viewport.inspectObject(id);
  }

  static function flipSection(viewport:EditorPerspectiveViewport):Void {
    viewport.onSectionEdit = planes -> showSection(viewport, planes);
    viewport.flipSection();
  }

  static function showSection(viewport:EditorPerspectiveViewport, planes:Array<SectionPlane>,
      ?camera:Array<Float>):Void {
    // Ends an offset edit's preview and drops the evaluated frame, so the next one takes the new section.
    viewport.cancelPresentationOffsetEdit();
    var controller = viewport.presentation;
    if (controller != null) controller.showInspection(planes, camera);
    viewport.preparePresentationFrame();
  }

  /** Returns to the view and camera from before the inspection. */
  static function closeSection(viewport:EditorPerspectiveViewport):Void {
    viewport.cancelPresentationOffsetEdit();
    var controller = viewport.presentation;
    var camera = controller == null ? null : controller.closeInspection();
    if (camera != null) viewport.camera.restore(camera);
    viewport.preparePresentationFrame();
  }

  static function number(value:Float):String return '${Math.fround(value * 1000) / 1000}';

  /** Whether a typed entry names a position other than `shown`; text that does not parse counts as different. */
  static function differsFrom(text:String, shown:String):Bool {
    try {
      return Math.abs(MachineControlModel.parsePosition(text) - MachineControlModel.parsePosition(shown)) > 1e-9;
    } catch (_:Exception) {
      return true;
    }
  }

  /** Synchronize gesture ownership before testing retained dependencies. Viewport setup belongs to the document lifecycle. */
  public function update(app:ReferenceEditorApp):Void {
    if (generation != app.session.generation) {
      cancelGesture();
      generation = app.session.generation;
      drafts = [];
      freeAxes = [];
      error = null;
    }
    if (app.simulation.isActive() || app.session.scriptOwnership != null || app.documents.blocked()) cancelGesture();
  }

  public function build(app:ReferenceEditorApp, context:BuildContext):View {
    _ = app.session.projectAssemblyDefinition;
    _ = app.session.liveAssemblyState;
    _ = app.session.machineMotion;
    var axes = MachineControlModel.axes(app.session);
    var active = app.simulation.isActive();
    var owned = app.session.scriptOwnership != null;
    var blocked = app.documents.blocked();
    var editable = !active && !owned && !blocked;
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 8;
    style.padding = new Insets(12, 12, 12, 12);
    var rows:Array<Keyed> = [new Keyed("heading", app.sectionHeading("MACHINE CONTROL"))];
    var guardPanel = active
      ? EnclosureGuardPanel.build(app.simulation, context) : EnclosureGuardPanel.preview(app.session, editable, (id,
      value) -> {
        try {
          cancelGesture();
          MachineControlModel.set(app.session,
            id,
            value,
            !app.simulation.isActive() && app.session.scriptOwnership == null && !app.documents.blocked());
          error = null;
          app.documentChanged();
        } catch (failure:Exception) {
          error = '$failure';
          app.invalidateView();
        }
      });
    if (guardPanel != null) rows.push(new Keyed("enclosure-guard", guardPanel));
    var viewport = app.perspectiveViewport;
    var cup = hobber.session.HobbingSessionProvider.player(app.simulation);
    var machineMotion = app.session.machineMotion;
    var cupId = machineMotion == null || machineMotion.hobbing == null ? null : machineMotion.hobbing.stock;
    if (cup != null && cup.handling != null && (cup.scenario == null || cup.scenario == "loading")) {
      var safe = !cup.cutStarted || cup.completed;
      rows.push(new Keyed("cup-status",
        new Text(cup.handling.inspection == "sequence"
        ? cup.handling.phase : "Inspection: " + cup.handling.inspection)));
      rows.push(new Keyed("cup-note",
        new Text("Guided loading; sleeve expansion illustrative. Reset → Play replays.")));
      var views:Array<Keyed> = [];
      for (mode in ["blank", "clamped", "finished"]) {
        var name = mode;
        var button = new Button(name.substr(0, 1).toUpperCase() + name.substr(1), null, () -> {
          app.simulation.stop();
          cup.inspectCup(name);
          if (viewport != null && viewport.sectionActive()) {
            closeSection(viewport);
            viewport.fitAll();
          }
          app.invalidateView();
        }, safe && (name != "finished" || cup.cutCompleted));
        views.push(new Keyed(name, button));
      }
      rows.push(new Keyed("cup-views", new Row(views, ReferenceEditorApp.actionRowStyle())));
      var resume = new Button("Continue sequence", null, () -> {
        cup.inspectCup("sequence");
        if (viewport != null && viewport.sectionActive()) {
          closeSection(viewport);
          viewport.fitAll();
        }
        app.simulation.start();
        app.invalidateView();
      }, !cup.completed && cup.scenario == null);
      var section = new Button("Clamped section", null, () -> {
        app.simulation.stop();
        cup.inspectCup("clamped");
        if (viewport != null) inspectSection(viewport, "project:" + cupId);
        app.invalidateView();
      }, safe);
      rows.push(new Keyed("cup-actions",
        new Row([new Keyed("continue", resume), new Keyed("section", section)],
        ReferenceEditorApp.actionRowStyle())));
    } else if (app.session.machineMotion != null
      && app.session.machineMotion.hobbing != null && app.session.machineMotion.hobbing.handling != null) {
      rows.push(new Keyed("cup-start", new Text("Press Play to load, clamp, cut and unload the cup.")));
    }
    if (viewport != null && viewport.sectionActive()) {
      var close = new Button("Close section", null, () -> {
        closeSection(viewport);
        app.invalidateView();
      });
      var flip = new Button("Flip side", null, () -> {
        flipSection(viewport);
        app.invalidateView();
      });
      rows.push(new Keyed("section",
        new Row([new Keyed("close", close), new Keyed("flip", flip)],
        ReferenceEditorApp.actionRowStyle())));
    }
    if (axes.length == 0) rows.push(new Keyed("empty",
      new Text("Open a machine assembly with movable joints to test its travel.")));
    else {
      rows.push(new Keyed("hint",
        new Text(editable
        ? "Move axes to check travel. Undoable previews do not require saving." : app.simulation.isActive()
        ? "Stop simulation to edit these design positions." : "The project currently controls this machine.")));
      if (editable) {
        var savePose = new Button("Save current pose as initial", null, () -> {
          try {
            commitGesture();
            app.session.saveCurrentPoseAsInitial();
            error = null;
            app.documentChanged();
          } catch (failure:Exception) {
            error = '$failure';
            app.invalidateView();
          }
        });
        rows.push(new Keyed("save-initial-pose", savePose));
      }
      var linked = 0;
      for (axis in axes) {
        if (axis.follows != null) {
          linked++;
          continue;
        }
        var id = axis.id;
        function set(value:Float) {
          try {
            cancelGesture();
            MachineControlModel.set(app.session,
              id,
              value,
              !app.simulation.isActive() && !app.documents.blocked(),
              freeAxes.exists(id));
            error = null;
            drafts.remove(id);
            app.documentChanged();
          } catch (failure:Exception) {
            error = '$failure';
            app.invalidateView();
          }
        }
        function preview(value:Float) {
          var current = edit;
          if (current == null || editAxis != id) {
            set(value);
            return;
          }
          try {
            current.update(MachineControlModel.nativePosition(app.session,
              id,
              value,
              !app.simulation.isActive() && !app.documents.blocked(),
              freeAxes.exists(id)));
            error = null;
            drafts.remove(id);
            app.invalidateView();
          } catch (failure:Exception) {
            error = '$failure';
            app.invalidateView();
          }
        }
        function begin(event:haxeon.ui.core.UiEvent) {
          cancelGesture();
          try {
            edit = app.session.beginAssemblyJointEdit(id);
            editAxis = id;
            editOwner = app;
            pointer = {id: event.pointerId, x: event.x, y: event.y};

          } catch (failure:Exception) {
            error = '$failure';
            event.preventDefault();
            event.stopImmediatePropagation();
            app.invalidateView();
          }
        }
        // Where the joint is after an edit: at a detent, at a limit, or where it was when the edit was refused.
        function accepted():Float {
          for (current in MachineControlModel.axes(app.session)) if (current.id == id) return current.value;
          return axis.value;
        }
        var finish = (commit:Bool) -> {
          finishGesture(commit);

        };

        var rotary = axis.unit == "deg", wrapped = MachineControlModel.wrapsAngle(axis);
        // Round before wrapping so 359.9999 degrees displays as 0 rather than 360.
        var position = number(wrapped
          ? MachineControlModel.wrapDegrees(Math.fround(axis.value * 1000) / 1000) : axis.value);
        var title = rotary ? rotaryTitle(id) : id + " · " + number(axis.value) + " " + axis.unit;
        var controls:Array<Keyed> = [new Keyed("label", new Text(title))];
        var minimum = axis.minimum, maximum = axis.maximum;
        var tokens = app.appearance.theme.tokens;
        // Secondary text under a control: what it accepts, or how to use it.
        function caption(text:String):Text
          return new Text(text, null, tokens.textSecondary, haxeon.ui.core.TextStyleOverride.text(Length.px(11)));
        // The range the field accepts, said once, under the field it describes.
        var range:Null<String> = rotary ? (wrapped ? "0 to 360°, wraps around" : minimum != null && maximum != null
          ? number(minimum) + "° to " + number(maximum) + "°" : null) : minimum != null && maximum != null
          && maximum > minimum ? number(minimum) + " to " + number(maximum) + " " + axis.unit : null;
        if (rotary) {
          var clicks = freeAxes.exists(id) ? [] : axis.detents;
          var dial = new MachineAngleControl(title + " dial",
            axis.value,
            true,
            preview,
            begin,
            finish,
            minimum,
            maximum,
            accepted,
            clicks);
          var scrub = new MachineAngleControl(title + " scrubber",
            axis.value,
            false,
            preview,
            begin,
            finish,
            minimum,
            maximum,
            accepted,
            clicks);
          dial.enabled = editable;
          scrub.enabled = editable;
          scrub.style.width = LayoutAxis.fixed(120);
          var stripStyle = new LayoutStyle();
          stripStyle.width = LayoutAxis.fixed(120);
          stripStyle.childGap = 3;
          var strip = new Column([
            new Keyed("scrub", scrub),
            new Keyed("hint", caption("Drag to turn · Shift for fine"))
          ],
            stripStyle);
          // The joint's angle under the dial, so the dial, its value and a typed draft can be told apart.
          var dialStyle = new LayoutStyle();
          dialStyle.childGap = 2;
          dialStyle.childAlignX = LayoutAlignmentX.Center;
          var dialColumn = new Column([
            new Keyed("dial", dial),
            new Keyed("readout",
              new Text(position + "°", null, tokens.textPrimary, haxeon.ui.core.TextStyleOverride.text(Length.px(12))))
          ],
            dialStyle);
          var angleStyle = ReferenceEditorApp.actionRowStyle();
          angleStyle.childGap = 12;
          angleStyle.childAlignY = LayoutAlignmentY.Center;
          controls.push(new Keyed("angle",
            new Row([new Keyed("dial", dialColumn), new Keyed("strip", strip)], angleStyle)));
        } else if (minimum != null && maximum != null && maximum > minimum) {
          var slider = new MachineControlSlider(id + " position (" + axis.unit + ")",
            axis.value,
            minimum,
            maximum,
            Math.min(axis.step, (maximum - minimum) / 1000),
            preview,
            begin,
            finish,
            editable);
          controls.push(new Keyed("slider", slider));
        }
        if (axis.detents.length > 0) {
          // Detents ascend, so the joint is at or past the last one not above it.
          var count = axis.detents.length, at = -1;
          for (i in 0...count) if (axis.detents[i] <= axis.value + 1e-3) at = i;
          var onDetent = at >= 0 && Math.abs(axis.detents[at] - axis.value) < 1e-3;
          var place = onDetent ? "Position " + (at + 1) + " of " + count
            : at < 0 ? "Before position 1" : at == count - 1 ? "Past position " + count
            : "Between positions " + (at + 1) + " and " + (at + 2);
          var free = freeAxes.exists(id);
          controls.push(new Keyed("detents",
            new Text(onDetent ? place : place + " · " + (free ? "turning freely" : "clicks to a position"))));
          var freeBox = new Checkbox("Turn freely", free, on -> {
            var next = copyFreeAxes(freeAxes);
            if (on) next.set(id, true);
            else next.remove(id);
            freeAxes = next;
            app.invalidateView();
          }, enabled: editable);
          controls.push(new Keyed("free", freeBox));
        }
        function applyPosition() {
          if (!editable) return;
          try {
            set(MachineControlModel.enteredPosition(axis,
              MachineControlModel.parsePosition(drafts.exists(id) ? drafts.get(id) : position)));
          } catch (failure:Exception) {
            error = '$failure';
            app.invalidateView();
          }
        }
        // The inspector's field box (the theme's property-input: height, padding, outline, focus ring); only its width is
        // the panel's. The unit sits inside the box, after the number.
        var fieldStyle = new LayoutStyle();
        fieldStyle.width = LayoutAxis.grow();
        var field = new TextField(drafts.get(id) ?? position,
          value -> {
            var next = copyDrafts(drafts);
            next.set(id, value);
            drafts = next;
          },
            style: fieldStyle, label: rotary ? title + " (deg)" : "Position (" + axis.unit + ")", enabled: editable,
            classes: [haxeon.ui.properties.PropertyEditor.InputClass], onSubmit: _ -> applyPosition(),
            trailing: new Text(rotary ? "°" : axis.unit, null, tokens.textSecondary));
        // Apply says there is an edit to apply: it is enabled only while the field holds something other than the
        // joint's position. Enter applies too.
        var draft = drafts.get(id);
        var pending = draft != null && differsFrom(draft, position);
        if (!rotary) {
          controls.push(new Keyed("value", field));
          if (range != null) controls.push(new Keyed("range", caption(range)));
        }
        var buttons:Array<Keyed> = [];
        function button(key:String, label:String, value:Float):Void {
          var b = new Button(label, null, () -> set(value), editable);
          buttons.push(new Keyed(key, b));
        }
        var apply = new Button(rotary ? "Apply" : "Set", null, applyPosition, editable && pending);
        if (rotary) {
          var valueStyle = new LayoutStyle();
          valueStyle.width = LayoutAxis.grow();
          valueStyle.childGap = 8;
          valueStyle.childAlignY = LayoutAlignmentY.Center;
          controls.push(new Keyed("value",
            new Row([new Keyed("field", field), new Keyed("apply", apply)], valueStyle)));
          if (range != null) controls.push(new Keyed("range", caption(range)));
        } else buttons.push(new Keyed("set", apply));
        if (viewport != null) {
          var inspect = new Button("Inspect", null, () -> {
            try {
              var definition = app.session.projectAssemblyDefinition;
              if (definition != null) for (joint in definition.joints) if (joint.id == id) {
                inspectSection(viewport, "project:" + joint.child);
                error = null;
                app.invalidateView();
                break;
              }
            } catch (failure:Exception) {
              error = '$failure';
              app.invalidateView();
            }
          }, null, null, null, null, null, null, null, null, null, null, null, "Inspect " + id);
          buttons.push(new Keyed("inspect", inspect));
        }
        if (minimum != null) button("min", "Min", minimum);
        button("initial", rotary ? "Reset" : "Initial", axis.initial);
        if (axis.initial != 0 && (minimum == null || minimum <= 0) && (maximum == null || maximum >= 0)) button("zero",
          "Zero",
          0);
        if (maximum != null) button("max", "Max", maximum);
        controls.push(new Keyed("buttons",
          new Row(buttons, ReferenceEditorApp.actionRowStyle())));
        rows.push(new Keyed(id, new Column(controls, style)));
      }
      if (linked > 0) rows.push(new Keyed("linked",
        new Text('$linked linked or closure joints follow automatically.')));
    }
    // Above the scrolling axes, so a refused edit is seen wherever the panel is scrolled to.
    var sections:Array<Keyed> = [];
    var problem = error;
    if (problem != null) {
      var errorStyle = new LayoutStyle();
      errorStyle.width = LayoutAxis.grow();
      errorStyle.padding = new Insets(12, 8, 12, 8);
      sections.push(new Keyed("error",
        new Text(problem, errorStyle, app.appearance.theme.tokens.danger,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    sections.push(new Keyed("axes",
      new ScrollView(new Column(rows, style), ReferenceEditorApp.fillStyle(), ScrollAxis.Vertical, scroll)));
    var fill = ReferenceEditorApp.fillStyle();
    fill.background = app.appearance.theme.tokens.surface;
    return new Column(sections, fill);
  }

  static function copyDrafts(source:Map<String, String>):Map<String, String> {
    var result:Map<String, String> = new Map();
    for (key in source.keys()) result.set(key, source.get(key));
    return result;
  }

  static function copyFreeAxes(source:Map<String, Bool>):Map<String, Bool> {
    var result:Map<String, Bool> = new Map();
    for (key in source.keys()) result.set(key, source.get(key));
    return result;
  }
}
