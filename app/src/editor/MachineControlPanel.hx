package app.editor;

import std.Observable;

import app.Main.ReferenceEditorApp;
import app.MachineControlModel;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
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
@:access(app.Main.ReferenceEditorApp) class MachineControlPanel implements Observable {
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
  public function new() {
  }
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
    var stem = leaf == "rotor-turn" && path.length > 0 ? path[path.length - 1] : StringTools.replace(leaf, "-turn", "");
    stem = StringTools.replace(StringTools.replace(stem, "-", " "), "_", " ");
    var title = stem.substr(0, 1).toUpperCase() + stem.substr(1) + " rotation";
    var scope = leaf == "rotor-turn" ? path.slice(0, path.length - 1) : path;
    return scope.length == 0 ? title : scope.join(" / ") + " · " + title;
  }
  static function number(value:Float):String return Std.string(Math.fround(value * 1000) / 1000);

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
    var definition = app.session.projectAssemblyDefinition, state = app.session.liveAssemblyState;
    var motion = app.session.machineMotion;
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
      ? EnclosureGuardPanel.build(app.simulation, context) : EnclosureGuardPanel.preview(app.session, editable, (
        id,
        value
      ) -> {try {
      cancelGesture();
      MachineControlModel.set(
        app.session,
        id,
        value,
        !app.simulation.isActive() && app.session.scriptOwnership == null && !app.documents.blocked()
      );
      error = null;
      app.documentChanged();
    } catch (failure:Dynamic) {
      error = Std.string(failure);
      app.invalidateView();
    }
    });
    if (guardPanel != null) rows.push(new Keyed("enclosure-guard", guardPanel));
    var viewport = app.perspectiveViewport;
    var cup = app.simulation.hobbingPlayer();
    var machineMotion = app.session.machineMotion;
    var cupId = machineMotion == null || machineMotion.hobbing == null ? null : machineMotion.hobbing.stock;
    if (cup != null && cup.handling != null && (cup.scenario == null || cup.scenario == "loading")) {
      var safe = !cup.cutStarted || cup.completed;
      rows.push(new Keyed(
        "cup-status",
        new Text(cup.handling.inspection == "sequence" ? cup.handling.phase : "Inspection: " + cup.handling.inspection)
      ));
      rows.push(new Keyed(
        "cup-note",
        new Text("Guided loading; sleeve expansion illustrative. Reset → Play replays.")
      ));
      var views:Array<Keyed> = [];
      for (mode in ["blank", "clamped", "finished"]) {
        var name = mode;
        var button = new Button(name.substr(0, 1).toUpperCase() + name.substr(1), null, () -> {app.simulation.stop();
        cup.inspectCup(name);
        if (viewport != null && viewport.sectionActive()) {
          viewport.clearSection();
          viewport.fitAll();
        }
        app.invalidateView();
        }, safe && (name != "finished" || cup.cutCompleted)
        );
        views.push(new Keyed(name, button));
      }
      rows.push(new Keyed("cup-views", new Row(views, ReferenceEditorApp.actionRowStyle())));
      var resume = new Button("Continue sequence", null, () -> {cup.inspectCup("sequence");
      if (viewport != null && viewport.sectionActive()) {
        viewport.clearSection();
        viewport.fitAll();
      }
      app.simulation.start();
      app.invalidateView();
      }, !cup.completed && cup.scenario == null
      );
      var section = new Button("Clamped section", null, () -> {app.simulation.stop();
      cup.inspectCup("clamped");
      if (viewport != null) viewport.inspectObject("project:" + cupId);
      app.invalidateView();
      }, safe
      );
      rows.push(new Keyed(
        "cup-actions",
        new Row(
          [new Keyed("continue", resume), new Keyed("section", section)],
          ReferenceEditorApp.actionRowStyle()
        )
      ));
    } else if (app.session.machineMotion != null
      && app.session.machineMotion.hobbing != null && app.session.machineMotion.hobbing.handling != null) {
      rows.push(new Keyed("cup-start", new Text("Press Play to load, clamp, cut and unload the cup.")));
    }
    if (viewport != null && viewport.sectionActive()) {
      var close = new Button("Close section", null, () -> {viewport.clearSection();
      app.invalidateView();
      });
      var flip = new Button("Flip side", null, () -> {viewport.flipSection();
      app.invalidateView();
      });
      rows.push(new Keyed(
        "section",
        new Row(
          [new Keyed("close", close), new Keyed("flip", flip)],
          ReferenceEditorApp.actionRowStyle()
        )
      ));
    }
    if (axes.length == 0) rows.push(new Keyed(
      "empty",
      new Text("Open a machine assembly with movable joints to test its travel.")
    ));
    else {
      rows.push(new Keyed(
        "hint",
        new Text(editable
        ? "Move axes to check travel. Undoable previews do not require saving." : app.simulation.isActive()
        ? "Stop simulation to edit these design positions." : "The project currently controls this machine.")
      ));
      if (editable) {
        var savePose = new Button("Save current pose as initial", null, () -> {try {
          commitGesture();
          app.session.saveCurrentPoseAsInitial();
          error = null;
          app.documentChanged();
        } catch (failure:Dynamic) {
          error = Std.string(failure);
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
        var set = function(value:Float) {
          try {
            cancelGesture();
            MachineControlModel.set(
              app.session,
              id,
              value,
              !app.simulation.isActive() && !app.documents.blocked(),
              freeAxes.exists(id)
            );
            error = null;
            drafts.remove(id);
            app.documentChanged();
          } catch (failure:Dynamic) {
            error = Std.string(failure);
            app.invalidateView();
          }
        };
        var preview = function(value:Float) {
          var current = edit;
          if (current == null || editAxis != id) {
            set(value);
            return;
          }
          try {
            current.update(MachineControlModel.nativePosition(
              app.session,
              id,
              value,
              !app.simulation.isActive() && !app.documents.blocked(),
              freeAxes.exists(id)
            ));
            error = null;
            drafts.remove(id);
            app.invalidateView();
          } catch (failure:Dynamic) {
            error = Std.string(failure);
            app.invalidateView();
          }
        };
        var begin = function(event:haxeon.ui.core.UiEvent) {
          cancelGesture();
          try {
            edit = app.session.beginAssemblyJointEdit(id);
            editAxis = id;
            editOwner = app;
            pointer = {id: event.pointerId, x: event.x, y: event.y};

          } catch (failure:Dynamic) {
            error = Std.string(failure);
            event.preventDefault();
            event.stopImmediatePropagation();
            app.invalidateView();
          }
        };
        var finish = function(commit:Bool) {
          finishGesture(commit);

        };

        var rotary = axis.unit == "deg", wrapped = MachineControlModel.wrapsAngle(axis);
        // Round before wrapping so 359.9999 degrees displays as 0 rather than 360.
        var position = number(wrapped
          ? MachineControlModel.wrapDegrees(Math.fround(axis.value * 1000) / 1000) : axis.value);
        var title = rotary ? rotaryTitle(id) : id + " · " + number(axis.value) + " " + axis.unit;
        var controls:Array<Keyed> = [new Keyed("label", new Text(title))];
        var minimum = axis.minimum, maximum = axis.maximum;
        if (rotary) {
          var dial = new MachineAngleControl(
            title + " dial",
            axis.value,
            true,
            preview,
            begin,
            finish,
            minimum,
            maximum
          );
          var scrub = new MachineAngleControl(
            title + " scrubber",
            axis.value,
            false,
            preview,
            begin,
            finish,
            minimum,
            maximum
          );
          dial.enabled = editable;
          scrub.enabled = editable;
          scrub.style.width = LayoutAxis.fixed(120);
          var stripStyle = new LayoutStyle();
          stripStyle.width = LayoutAxis.fixed(120);
          stripStyle.childGap = 3;
          var strip = new Column(
            [
              new Keyed("scrub", scrub),
              new Keyed(
                "hint",
                new Text(
                  "Drag to turn",
                  null,
                  app.appearance.theme.tokens.textSecondary,
                  haxeon.ui.core.TextStyleOverride.text(11)
                )
              ),
              new Keyed(
                "fine",
                new Text(
                  "Shift for fine",
                  null,
                  app.appearance.theme.tokens.textSecondary,
                  haxeon.ui.core.TextStyleOverride.text(11)
                )
              )
            ],
            stripStyle
          );
          controls.push(new Keyed(
            "angle",
            new Row(
              [new Keyed("dial", dial), new Keyed("strip", strip)],
              ReferenceEditorApp.actionRowStyle()
            )
          ));
          if (wrapped) controls.push(new Keyed("range", new Text("0 … 360° · wraps")));
          else if (minimum != null && maximum != null) controls.push(new Keyed(
            "range",
            new Text(number(minimum) + " … " + number(maximum) + "°")
          ));
        } else if (minimum != null && maximum != null && maximum > minimum) {
          var slider = new MachineControlSlider(
            id + " position (" + axis.unit + ")",
            axis.value,
            minimum,
            maximum,
            Math.min(axis.step, (maximum - minimum) / 1000),
            preview,
            begin,
            finish,
            editable
          );
          controls.push(new Keyed("slider", slider));
          controls.push(new Keyed("range", new Text(number(minimum) + " … " + number(maximum) + " " + axis.unit)));
        }
        if (axis.detents.length > 0) {
          var at = 0, nearest = Math.POSITIVE_INFINITY;
          for (i in 0...axis.detents.length) if (Math.abs(axis.detents[i] - axis.value) < nearest) {
            nearest = Math.abs(axis.detents[i] - axis.value);
            at = i;
          }
          var onDetent = nearest < 1e-3;
          var free = freeAxes.exists(id);
          controls.push(new Keyed(
            "detents",
            new Text(onDetent ? "Position " + (at + 1) + " of " + axis.detents.length : "Between positions "
            + (at + 1) + " and " + axis.detents.length + " · " + (free ? "turning freely" : "clicks to a position"))
          ));
          var freeBox = new Checkbox("Turn freely", free, on -> {var next = copyFreeAxes(freeAxes);
          if (on) next.set(id, true);
          else next.remove(id);
          freeAxes = next;
          app.invalidateView();
          }, enabled: editable);
          controls.push(new Keyed("free", freeBox));
        }
        var applyPosition = function() {
          if (!editable) return;
          try {
            set(MachineControlModel.enteredPosition(
              axis,
              MachineControlModel.parsePosition(drafts.exists(id) ? drafts.get(id) : position)
            ));
          } catch (failure:Dynamic) {
            error = Std.string(failure);
            app.invalidateView();
          }
        };
        var fieldStyle = new LayoutStyle();
        fieldStyle.width = LayoutAxis.grow();
        var field = new TextField(
          drafts.get(id) ?? position,
          value -> {var next = copyDrafts(drafts); next.set(id, value); drafts = next;},
          style: fieldStyle, label: rotary ? title + " (deg)" : "Position (" + axis.unit + ")", enabled: editable,
          onSubmit: _ -> applyPosition()
        );
        if (!rotary) controls.push(new Keyed("value", field));
        var buttons:Array<Keyed> = [];
        function button(key:String, label:String, value:Float):Void {
          var b = new Button(label, null, () -> set(value), editable
          );
          buttons.push(new Keyed(key, b));
        }
        var apply = new Button(rotary ? "Apply" : "Set", null, applyPosition, editable
        );
        if (rotary) {
          var unitStyle = new LayoutStyle();
          unitStyle.padding = new Insets(0, 8, 0, 0);
          controls.push(new Keyed(
            "value",
            new Row(
              [
                new Keyed("field", field),
                new Keyed("unit", new Text("°", unitStyle)),
                new Keyed("apply", apply)
              ],
              ReferenceEditorApp.actionRowStyle()
            )
          ));
        } else buttons.push(new Keyed("set", apply));
        if (viewport != null) {
          var inspect = new Button("Inspect", null, () -> {try {
            var definition = app.session.projectAssemblyDefinition;
            if (definition != null) for (joint in definition.joints) if (joint.id == id) {
              viewport.inspectObject("project:" + joint.child);
              error = null;
              app.invalidateView();
              break;
            }
          } catch (failure:Dynamic) {
            error = Std.string(failure);
            app.invalidateView();
          }
          }, null, null, null, null, null, null, null, null, null, null, null, "Inspect " + id
          );
          buttons.push(new Keyed("inspect", inspect));
        }
        if (minimum != null) button("min", "Min", minimum);
        button("initial", rotary ? "Reset" : "Initial", axis.initial);
        if (axis.initial != 0 && (minimum == null || minimum <= 0) && (maximum == null || maximum >= 0)) button(
          "zero",
          "Zero",
          0
        );
        if (maximum != null) button("max", "Max", maximum);
        controls.push(new Keyed(
          "buttons",
          new Row(buttons, ReferenceEditorApp.actionRowStyle())
        ));
        rows.push(new Keyed(id, new Column(controls, style)));
      }
      if (linked > 0) rows.push(new Keyed(
        "linked",
        new Text('$linked linked or closure joints follow automatically.')
      ));
    }
    if (error != null) rows.push(new Keyed("error", new Text(error)));
    var fill = ReferenceEditorApp.fillStyle();
    fill.background = app.appearance.theme.tokens.surface;
    return new ScrollView(
      new Column(rows, style),
      fill,
      ScrollAxis.Vertical,
      scroll
    );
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
