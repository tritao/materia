package app.editor;

import std.Observable;

import app.EditorPerspectiveViewport;
import app.Main.ReferenceEditorApp;
import app.MachineControlModel;
import app.MachineControlModel.MachineControlAxis;
import materia.presentation.AssemblyPresentation.SectionPlane;
import haxeon.ui.Length;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.CornerRadii;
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
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import nativekit.sim.SimSession;
import spatialkit.Metres;
import spatialkit.Radians;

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
  /** Set while the edit in progress is a held key's, which letting go of the key commits. */
  @:unobservable var keyHeld = false;
  /** What each simulated axis reads now, by joint ID, as shown; empty while nothing is simulated. */
  var live:Map<String, String> = [];
  /** The simulation the live readouts follow, and each axis's design position when it was built, in display units. */
  @:unobservable var liveSession:Null<SimSession>;
  @:unobservable var livePlacements:Map<String, Float> = [];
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
    keyHeld = false;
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

  /** A linear joint's name, scoped as `rotaryTitle` scopes one: "gantry/x-slide" is "gantry · X slide". */
  static function linearTitle(id:String):String {
    var path = id.split("/"), leaf = path.pop();
    if (leaf == null || leaf == "") return id;
    var name = leaf.replace("-", " ").replace("_", " ");
    var title = name.substr(0, 1).toUpperCase() + name.substr(1);
    return path.length == 0 ? title : path.join(" / ") + " · " + title;
  }

  static function axisTitle(axis:MachineControlAxis):String
    return axis.unit == "deg" ? rotaryTitle(axis.id) : linearTitle(axis.id);

  static function explained(anchor:View, text:String):View
    return new Tooltip(anchor, new Text(text), placement: TooltipPlacement.Below);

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

  /**
   * Reads the simulated axes, once per frame and before the build. A robot counts its joints from where the assembly
   * stood when the simulation was built, so that position is kept: an undo can still move the design meanwhile. The
   * robots are only read while `shown`, and keep their last readouts while a stop is releasing them.
   */
  public function updateLive(app:ReferenceEditorApp, shown:Bool):Void {
    var simulation = app.simulation, running = simulation.activeSession();
    if (running == null) {
      liveSession = null;
      if (live.keys().hasNext()) live = [];
      return;
    }
    if (running != liveSession) {
      liveSession = running;
      livePlacements = [];
      for (axis in MachineControlModel.axes(app.session)) livePlacements.set(axis.id, axis.value);
    }
    if (!shown || app.simulationStop != null) return;
    var next:Map<String, String> = [], changed = false;
    for (axis in MachineControlModel.axes(app.session)) {
      var travel = simulatedTravel(simulation, axis.id), placement = livePlacements.get(axis.id);
      if (travel == null || placement == null) continue;
      var value = placement + (axis.unit == "mm" ? Metres.of(travel).toMillimetres().value
        : Radians.of(travel).toDegrees().value);
      var text = liveText(axis, value);
      next.set(axis.id, text);
      if (live.get(axis.id) != text) changed = true;
    }
    for (id in live.keys()) if (!next.exists(id)) changed = true;
    if (changed) live = next;
  }

  /** How far a joint of the simulated assembly has moved since the simulation was built, in metres or radians. */
  static function simulatedTravel(simulation:app.ApplicationSimulation, joint:String):Null<Float> {
    for (id in simulation.simulatedRobotIds()) {
      // Robots set up in the scene can have joints of the same name; the machine's axes are the assembly's.
      if (!id.startsWith("assembly:")) continue;
      var robot = simulation.world.robot(id);
      if (robot == null) continue;
      var index = robot.description().joints.indexOf(joint);
      if (index < 0) continue;
      var positions = robot.snapshot().positions;
      if (index < positions.length) return positions.get(index);
    }
    return null;
  }

  /** A measured position. Two decimals: a third would only show the servo's noise. */
  static function liveText(axis:MachineControlAxis, value:Float):String {
    var rounded = Math.fround(value * 100) / 100;
    if (MachineControlModel.wrapsAngle(axis)) rounded = Math.fround(MachineControlModel.wrapDegrees(rounded) * 100)
      / 100;
    return number(rounded) + (axis.unit == "deg" ? "°" : " " + axis.unit);
  }

  /** An axis's live readout. It alone is built again as the simulation steps, not the whole panel. */
  function liveReadout(app:ReferenceEditorApp, id:String):View
    return new ReadScope("live-" + id, _ -> {
      var tokens = app.appearance.theme.tokens, reading = live.get(id);
      return new Text(reading == null ? "Live · not simulated" : "Live · " + reading, null,
        reading == null ? tokens.textSecondary : tokens.accent);
    });

  public function build(app:ReferenceEditorApp, context:BuildContext):View {
    _ = app.session.projectAssemblyDefinition;
    _ = app.session.liveAssemblyState;
    _ = app.session.machineMotion;
    var axes = MachineControlModel.axes(app.session);
    var active = app.simulation.isActive();
    var owned = app.session.scriptOwnership != null;
    var blocked = app.documents.blocked();
    var editable = !active && !owned && !blocked;
    var tokens = app.appearance.theme.tokens;
    var style = new LayoutStyle();
    style.width = LayoutAxis.grow();
    style.childGap = 8;
    style.padding = new Insets(12, 12, 12, 12);
    // Secondary text under a control: what it accepts, or how to use it.
    function caption(text:String):Text
      return new Text(text, null, tokens.textSecondary,
        TextStyleOverride.combine(TextStyleOverride.text(Length.px(11)),
        TextStyleOverride.paragraph(TextWrap.WordCharacter)));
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
        views.push(new Keyed(name, explained(button, !safe ? "Available before the cut starts and after it completes."
          : name == "finished" && !cup.cutCompleted ? "Available once the cut is complete."
          : "Pauses the simulation to show the " + name + " cup.")));
      }
      rows.push(new Keyed("cup-views", new Row(views, ReferenceEditorApp.actionRowStyle())));
      rows.push(new Keyed("cup-views-hint", caption("Showing a stage or its section pauses the simulation.")));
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
      new Text("Open a machine assembly with movable joints to test its travel.", null, tokens.textSecondary,
      TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    else {
      if (active) rows.push(new Keyed("lock", HierarchyPanel.simulationLockHint(app, context)));
      rows.push(new Keyed("hint",
        caption(editable ? "Move axes to check travel. Undoable previews do not require saving."
        : active ? "These are the design positions. The simulated machine in the viewport moves on its own."
        : owned ? "The project's script controls this machine, so its axes cannot be moved here."
        : "Axes are locked until the open dialog or file operation finishes.")));
      if (active) rows.push(new Keyed("live-hint",
        caption("Live is where each simulated axis is now. Stop returns to the design positions.")));
      if (editable) {
        // Short enough for a narrow dock; assistive technology reads the full wording.
        var savePose = new Button("Save as initial", null, () -> {
          try {
            commitGesture();
            app.session.saveCurrentPoseAsInitial();
            error = null;
            app.documentChanged();
          } catch (failure:Exception) {
            error = '$failure';
            app.invalidateView();
          }
        }, accessibilityLabel: "Save current pose as initial");
        rows.push(new Keyed("save-initial-pose",
          explained(savePose, "Makes the pose shown now the one Reset returns to. Undo restores the previous one.")));
        rows.push(new Keyed("save-initial-hint", caption("Changes where Reset returns every axis.")));
      }
      // The joint that carries the selected part, whose axis stands out from the others.
      var selectedJoint:Null<String> = null;
      var definition = app.session.projectAssemblyDefinition, selectedPart = app.scene.selectedId;
      if (definition != null) for (joint in definition.joints) if ("project:" + joint.child == selectedPart)
        selectedJoint = joint.id;
      var linked:Array<{id:String, text:String}> = [];
      for (axis in axes) {
        if (axis.follows != null) {
          var source = axis.follows;
          for (other in axes) if (other.id == axis.follows) source = axisTitle(other);
          linked.push({
            id: axis.id,
            text: axisTitle(axis) + (axis.follows == "closure" ? " closes a linkage" : " follows " + source)
          });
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
        // A held key's steps join one edit, so undo takes them back together.
        function hold(event:haxeon.ui.core.UiEvent):Void {
          if (edit != null) return;
          begin(event);
          pointer = null;
          keyHeld = edit != null;
        }
        function release():Void if (keyHeld) finishGesture(true);

        var rotary = axis.unit == "deg", wrapped = MachineControlModel.wrapsAngle(axis);
        // Round before wrapping so 359.9999 degrees displays as 0 rather than 360.
        var position = number(wrapped
          ? MachineControlModel.wrapDegrees(Math.fround(axis.value * 1000) / 1000) : axis.value);
        var title = axisTitle(axis), carriesSelection = selectedJoint == id;
        var keys = "\nArrow keys step; Shift+arrows step finely; Page Up and Page Down step far."
          + (axis.minimum != null && axis.maximum != null ? "\nHome and End go to the limits." : "");
        var controls:Array<Keyed> = [new Keyed("label",
          explained(new Text((rotary ? title
          : title + (active ? " · design " : " · ") + number(axis.value) + " " + axis.unit)
          + (carriesSelection ? " · selected part" : "")), id + keys))];
        if (active) controls.push(new Keyed("live", liveReadout(app, id)));
        var minimum = axis.minimum, maximum = axis.maximum;
        // The range the field accepts, said once, under the field it describes.
        var unit = rotary ? "°" : " " + axis.unit;
        var range = wrapped ? "0 to 360°, wraps around" : minimum != null && maximum != null
          ? "Range " + number(minimum) + unit + " to " + number(maximum) + unit
          : minimum != null ? "Minimum " + number(minimum) + unit + ", no maximum"
          : maximum != null ? "Maximum " + number(maximum) + unit + ", no minimum" : "No travel limits";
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
          dial.initial = wrapped ? MachineControlModel.wrapDegrees(axis.initial) : axis.initial;
          dial.hold = hold;
          dial.release = release;
          scrub.hold = hold;
          scrub.release = release;
          var stripStyle = new LayoutStyle();
          stripStyle.width = LayoutAxis.grow(120);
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
              new Text((active ? "Design " : "") + position + "°", null,
              active ? tokens.textSecondary : tokens.textPrimary, haxeon.ui.core.TextStyleOverride.text(Length.px(12))))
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
            editable,
            hold,
            release);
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
            style: fieldStyle, label: title + (rotary ? " (deg)" : " target (" + axis.unit + ")"), enabled: editable,
            classes: [haxeon.ui.properties.PropertyEditor.InputClass], onSubmit: _ -> applyPosition(),
            trailing: new Text(rotary ? "°" : axis.unit, null, tokens.textSecondary));
        // Apply says there is an edit to apply: it is enabled only while the field holds something other than the
        // joint's position. Enter applies too.
        var draft = drafts.get(id);
        var pending = draft != null && differsFrom(draft, position);
        var buttons:Array<Keyed> = [];
        // Each says where it goes on hover, and names its axis to assistive technology.
        function button(key:String, label:String, value:Float, goes:String):Void {
          var b = new Button(label, null, () -> set(value), editable, accessibilityLabel: label + " " + title);
          buttons.push(new Keyed(key, explained(b, goes + " " + number(value) + unit)));
        }
        var apply = new Button("Apply", null, applyPosition, editable && pending,
          accessibilityLabel: rotary ? null : "Apply " + title);
        var valueStyle = new LayoutStyle();
        valueStyle.width = LayoutAxis.grow();
        valueStyle.childGap = 8;
        valueStyle.childAlignY = LayoutAlignmentY.Center;
        controls.push(new Keyed("value",
          new Row([new Keyed("field", field), new Keyed("apply", apply)], valueStyle)));
        controls.push(new Keyed("range", caption(range)));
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
          buttons.push(new Keyed("inspect", explained(inspect, "Frame this axis's part in a section view")));
        }
        if (minimum != null) button("min", "Min", minimum, "Go to the lower limit,");
        button("initial", "Reset", axis.initial, "Return to the initial position,");
        if (axis.initial != 0 && (minimum == null || minimum <= 0) && (maximum == null || maximum >= 0)) button("zero",
          "Zero",
          0,
          "Go to");
        if (maximum != null) button("max", "Max", maximum, "Go to the upper limit,");
        controls.push(new Keyed("buttons",
          new Row(buttons, ReferenceEditorApp.actionRowStyle())));
        var axisStyle = new LayoutStyle();
        axisStyle.width = LayoutAxis.grow();
        axisStyle.childGap = 8;
        axisStyle.padding = new Insets(12, 12, 12, 12);
        if (carriesSelection) {
          axisStyle.background = tokens.selection;
          axisStyle.radius = CornerRadii.all(tokens.radiusMedium);
        }
        rows.push(new Keyed(id, new Column(controls, axisStyle)));
      }
      if (linked.length > 0) {
        rows.push(new Keyed("linked", new Text("Joints that move with the others")));
        for (joint in linked) {
          rows.push(new Keyed("linked-" + joint.id, caption(joint.text)));
          if (active) rows.push(new Keyed("linked-live-" + joint.id, liveReadout(app, joint.id)));
        }
      }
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
