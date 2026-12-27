package app.editor.machine;

import machinekit.ui.EnclosureGuardPanel;

import app.core.ui.MachineAngleControl;

import app.core.ui.MachineControlSlider;
import app.core.ui.ReadScope;

import std.Observable;

import app.Main.ReferenceEditorApp;
import app.project.ProjectJointEdit;
import app.ui.EditorPerspectiveViewport;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import machinekit.ui.MachineControlModel;
import machinekit.ui.MachineControlModel.MachineControlAxis;
import materia.presentation.AssemblyPresentation.SectionPlane;
import nativekit.sim.SimSession;
import spatialkit.Metres;
import spatialkit.Radians;

/** Manual travel testing in design mode, independent of the selected component. */
class MachineControlPanel implements Observable {
  var drafts:Map<String, String> = [];
  /** Axes with detents that the user has set to turn freely instead of clicking into their positions. */
  var freeAxes:Map<String, Bool> = [];
  final scroll = ScrollController();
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
    final current = edit;
    final owner = editOwner;
    final captured = pointer;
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
  static function capitalize(text:String):String {
    if (text == "") return "";
    final next = text.indexAfter(text.startIndex());
    return text.slice(text.startIndex(), next).toUpperCase() + text.slice(next);
  }

  public static function rotaryTitle(id:String):String return MachineControlModel.rotaryTitle(id);

  /** A linear joint's name, scoped as `rotaryTitle` scopes one: "gantry/x-slide" is "gantry · X slide". */
  static function linearTitle(id:String):String {
    final path = id.split("/");
    final leaf = path.pop();
    if (leaf == null || leaf == "") return id;
    final name = leaf.replace("-", " ").replace("_", " ");
    final title = capitalize(name);
    return path.length == 0 ? title : path.join(" / ") + " · " + title;
  }

  static function axisTitle(axis:MachineControlAxis):String
    return axis.unit == "deg" ? rotaryTitle(axis.id) : linearTitle(axis.id);

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  /** Cuts through part `id` and frames it. Only this viewport's display changes; the document and its views do not. */
  static function inspectSection(viewport:EditorPerspectiveViewport, id:String):Void {
    if (viewport.presentation == null) throw "Section view needs an open assembly";
    final before = viewport.camera.state();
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
    final controller = viewport.presentation;
    controller?.showInspection(planes, camera);
    viewport.preparePresentationFrame();
  }

  /** Returns to the view and camera from before the inspection. */
  static function closeSection(viewport:EditorPerspectiveViewport):Void {
    viewport.cancelPresentationOffsetEdit();
    final controller = viewport.presentation;
    final camera = controller?.closeInspection();
    if (camera != null) viewport.camera.restore(camera);
    viewport.preparePresentationFrame();
  }

  static function number(value:Float):String return '${value.roundTo(3)}';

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
    final simulation = app.simulation;
    final running = simulation.activeSession();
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
    final next:Map<String, String> = [];
    var changed = false;
    for (axis in MachineControlModel.axes(app.session)) {
      final travel = simulatedTravel(simulation, axis.id);
      final placement = livePlacements.get(axis.id);
      if (travel == null || placement == null) continue;
      final value = placement + (axis.unit == "mm" ? Metres.of(travel).toMillimetres().value
        : Radians.of(travel).toDegrees().value);
      final text = liveText(axis, value);
      next.set(axis.id, text);
      if (live.get(axis.id) != text) changed = true;
    }
    for (id in live.keys()) {
      if (!next.exists(id)) changed = true;
    }
    if (changed) live = next;
  }

  /** How far a joint of the simulated assembly has moved since the simulation was built, in metres or radians. */
  static function simulatedTravel(simulation:app.simulation.ApplicationSimulation, joint:String):Null<Float> {
    for (id in simulation.simulatedRobotIds()) {
      // Robots set up in the scene can have joints of the same name; the machine's axes are the assembly's.
      if (!id.startsWith("assembly:")) continue;
      final robot = simulation.world.robot(id);
      if (robot == null) continue;
      final index = robot.description().joints.indexOf(joint);
      if (index < 0) continue;
      final positions = robot.snapshot().positions;
      if (index < positions.length) return positions.get(index);
    }
    return null;
  }

  /** A measured position. Two decimals: a third would only show the servo's noise. */
  static function liveText(axis:MachineControlAxis, value:Float):String {
    var rounded = value.roundTo(2);
    if (MachineControlModel.wrapsAngle(axis)) rounded = MachineControlModel.wrapDegrees(rounded).roundTo(2);
    return number(rounded) + (axis.unit == "deg" ? "°" : " " + axis.unit);
  }

  /** An axis's live readout. It alone is built again as the simulation steps, not the whole panel. */
  function liveReadout(app:ReferenceEditorApp, id:String):View
    return ReadScope("live-" + id, _ -> {
      final tokens = app.appearance.theme.tokens, reading = live.get(id);
      return Text(reading == null ? "Live · not simulated" : "Live · " + reading, null,
        reading == null ? tokens.textSecondary : tokens.accent);
    });

  static function captionText(text:String, tokens:haxeon.ui.theme.ThemeTokens):Text {
    return Text(text, null, tokens.textSecondary,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(11)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  function appendCupAndSectionControls(app:ReferenceEditorApp, viewport:Null<EditorPerspectiveViewport>,
      tokens:haxeon.ui.theme.ThemeTokens, rows:Array<Keyed>):Void {
    final cup = hobber.session.HobbingSessionProvider.player(app.simulation);
    final machineMotion = app.session.machineMotion;
    final cupId = machineMotion == null || machineMotion.hobbing == null ? null : machineMotion.hobbing.stock;
    if (cup != null && cup.handling != null && (cup.scenario == null || cup.scenario == "loading")) {
      final safe = !cup.cutStarted || cup.completed;
      rows.push(Keyed("cup-status", Text(cup.handling.inspection == "sequence"
        ? cup.handling.phase : "Inspection: " + cup.handling.inspection)));
      rows.push(Keyed("cup-note",
        Text("Guided loading; sleeve expansion illustrative. Reset → Play replays.")));
      final views:Array<Keyed> = [];
      for (mode in ["blank", "clamped", "finished"]) {
        final name = mode;
        final button = Button(capitalize(name), null, () -> {
          app.simulation.stop();
          cup.inspectCup(name);
          if (viewport != null && viewport.sectionActive()) {
            closeSection(viewport);
            viewport.fitAll();
          }
          app.invalidateView();
        }, safe && (name != "finished" || cup.cutCompleted));
        views.push(Keyed(name, explained(button, if (!safe) "Available before the cut starts and after it completes."
          else if (name == "finished" && !cup.cutCompleted) "Available once the cut is complete."
          else "Pauses the simulation to show the " + name + " cup.")));
      }
      rows.push(Keyed("cup-views", Row(views, ReferenceEditorApp.actionRowStyle())));
      rows.push(Keyed("cup-views-hint",
        captionText("Showing a stage or its section pauses the simulation.", tokens)));
      final resume = Button("Continue sequence", null, () -> {
        cup.inspectCup("sequence");
        if (viewport != null && viewport.sectionActive()) {
          closeSection(viewport);
          viewport.fitAll();
        }
        app.simulation.start();
        app.invalidateView();
      }, !cup.completed && cup.scenario == null);
      final section = Button("Clamped section", null, () -> {
        app.simulation.stop();
        cup.inspectCup("clamped");
        if (viewport != null && cupId != null) inspectSection(viewport, app.session.assemblySceneId(cupId));
        app.invalidateView();
      }, safe);
      rows.push(Keyed("cup-actions",
        Row([Keyed("continue", resume), Keyed("section", section)],
        ReferenceEditorApp.actionRowStyle())));
    } else if (machineMotion != null && machineMotion.hobbing != null && machineMotion.hobbing.handling != null) {
      rows.push(Keyed("cup-start", Text("Press Play to load, clamp, cut and unload the cup.")));
    }
    if (viewport != null && viewport.sectionActive()) {
      rows.push(Keyed("section", Row([Keyed("close", Button("Close section", null, () -> {
        closeSection(viewport);
        app.invalidateView();
      })),
        Keyed("flip", Button("Flip side", null, () -> {
        flipSection(viewport);
        app.invalidateView();
      }))], ReferenceEditorApp.actionRowStyle())));
    }
  }

  function buildAxisCard(app:ReferenceEditorApp, axis:MachineControlAxis, viewport:Null<EditorPerspectiveViewport>,
      active:Bool, editable:Bool, carriesSelection:Bool, tokens:haxeon.ui.theme.ThemeTokens):Keyed {
    final id = axis.id;
    function set(value:Float):Void {
      try {
        cancelGesture();
        MachineControlModel.set(app.session, id, value, !app.simulation.isActive() && !app.documents.blocked(),
          freeAxes.exists(id));
        error = null;
        drafts.remove(id);
        app.documentChanged();
      } catch (failure:Exception) {
        error = '$failure';
        app.invalidateView();
      }
    }
    function preview(value:Float):Void {
      final current = edit;
      if (current == null || editAxis != id) {
        set(value);
        return;
      }
      try {
        current.update(MachineControlModel.nativePosition(app.session, id, value,
          !app.simulation.isActive() && !app.documents.blocked(), freeAxes.exists(id)));
        error = null;
        drafts.remove(id);
        app.invalidateView();
      } catch (failure:Exception) {
        error = '$failure';
        app.invalidateView();
      }
    }
    function begin(event:haxeon.ui.core.UiEvent):Void {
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
    function accepted():Float {
      for (current in MachineControlModel.axes(app.session)) {
        if (current.id == id) return current.value;
      }
      return axis.value;
    }
    final finish = (commit:Bool) -> finishGesture(commit);
    function hold(event:haxeon.ui.core.UiEvent):Void {
      if (edit != null) return;
      begin(event);
      pointer = null;
      keyHeld = edit != null;
    }
    function release():Void if (keyHeld) finishGesture(true);

    final rotary = axis.unit == "deg";
    final wrapped = MachineControlModel.wrapsAngle(axis);
    final position = number(wrapped ? MachineControlModel.wrapDegrees(axis.value.roundTo(3))
      : axis.value);
    final title = axisTitle(axis);
    final minimum = axis.minimum;
    final maximum = axis.maximum;
    final unit = rotary ? "°" : " " + axis.unit;
    final keys = "\nArrow keys step; Shift+arrows step finely; Page Up and Page Down step far."
      + (minimum != null && maximum != null ? "\nHome and End go to the limits." : "");
    final controls:Array<Keyed> = [Keyed("label",
      explained(Text((if (rotary) title else title + (if (active) " · design " else " · ") + number(axis.value) + " "
      + axis.unit) + (carriesSelection ? " · selected part" : "")), id + keys))];
    if (active) controls.push(Keyed("live", liveReadout(app, id)));
    final range = if (wrapped) "0 to 360°, wraps around" else if (minimum != null && maximum != null) "Range "
      + number(minimum) + unit + " to " + number(maximum) + unit else if (minimum != null) "Minimum " + number(minimum)
      + unit + ", no maximum" else if (maximum != null) "Maximum " + number(maximum) + unit
      + ", no minimum" else "No travel limits";

    if (rotary) {
      final clicks = freeAxes.exists(id) ? [] : axis.detents;
      final angleOptions = {minimum: minimum, maximum: maximum, accepted: accepted, detents: clicks};
      final dial = MachineAngleControl(title + " dial", axis.value, true, preview, begin, finish, angleOptions);
      final scrub = MachineAngleControl(title + " scrubber", axis.value, false, preview, begin, finish, angleOptions);
      dial.enabled = editable;
      scrub.enabled = editable;
      dial.initial = wrapped ? MachineControlModel.wrapDegrees(axis.initial) : axis.initial;
      dial.hold = hold;
      dial.release = release;
      scrub.hold = hold;
      scrub.release = release;
      final strip = Column([
        Keyed("scrub", scrub),
        Keyed("hint", captionText("Drag to turn · Shift for fine", tokens))
      ], LayoutStyle {
        width = LayoutAxis.grow(120),
        childGap = 3
      });
      final dialColumn = Column([
        Keyed("dial", dial),
        Keyed("readout", Text((active ? "Design " : "") + position + "°", null,
          active ? tokens.textSecondary : tokens.textPrimary, TextStyleOverride.text(Length.px(12))))
      ], LayoutStyle {
        childGap = 2,
        childAlignX = LayoutAlignmentX.Center
      });
      final angleStyle = ReferenceEditorApp.actionRowStyle();
      angleStyle.childGap = 12;
      angleStyle.childAlignY = LayoutAlignmentY.Center;
      controls.push(Keyed("angle", Row([Keyed("dial", dialColumn), Keyed("strip", strip)],
        angleStyle)));
    } else if (minimum != null && maximum != null && maximum > minimum) {
      controls.push(Keyed("slider", MachineControlSlider(id + " position (" + axis.unit + ")", axis.value, {
        minimum: minimum,
        maximum: maximum,
        step: Math.min(axis.step, (maximum - minimum) / 1000)
      }, {
        change: preview,
        begin: begin,
        finish: finish,
        enabled: editable,
        hold: hold,
        release: release
      })));
    }

    if (axis.detents.length > 0) appendAxisDetents(app, axis, id, editable, controls);
    appendAxisValueAndButtons(app, axis, {
      id: id,
      title: title,
      rotary: rotary,
      position: position,
      unit: unit,
      range: range,
      editable: editable,
      tokens: tokens
    }, viewport, set, controls);

    final axisStyle = LayoutStyle {width = LayoutAxis.grow(), childGap = 8, padding = Insets(12, 12, 12, 12)};
    if (carriesSelection) {
      axisStyle.background = tokens.selection;
      axisStyle.radius = CornerRadii.all(tokens.radiusMedium);
    }
    return Keyed(id, Column(controls, axisStyle));
  }

  function appendAxisDetents(app:ReferenceEditorApp, axis:MachineControlAxis, id:String, editable:Bool,
      controls:Array<Keyed>):Void {
    final count = axis.detents.length;
    var at = -1;
    for (i in 0...count) {
      if (axis.detents[i] <= axis.value + 1e-3) at = i;
    }
    final onDetent = at >= 0 && Math.abs(axis.detents[at] - axis.value) < 1e-3;
    final place = if (onDetent) "Position " + (at + 1) + " of " + count else if (at < 0) "Before position 1"
      else if (at == count - 1) "Past position " + count else "Between positions " + (at + 1) + " and " + (at + 2);
    final free = freeAxes.exists(id);
    controls.push(Keyed("detents",
      Text(if (onDetent) place else place + " · " + (if (free) "turning freely" else "clicks to a position"))));
    controls.push(Keyed("free", Checkbox("Turn freely", free, on -> {
      final next = freeAxes.copy();
      if (on) next.set(id, true);
      else next.remove(id);
      freeAxes = next;
      app.invalidateView();
    }, enabled: editable)));
  }

  function appendAxisValueAndButtons(app:ReferenceEditorApp, axis:MachineControlAxis, section:{final id:String;
  final title:String;
  final rotary:Bool;
  final position:String;
  final unit:String;
  final range:String;
  final editable:Bool;
  final tokens:haxeon.ui.theme.ThemeTokens;
  }, viewport:Null<EditorPerspectiveViewport>, set:(Float) -> Void, controls:Array<Keyed>):Void {
    final id = section.id;
    final title = section.title;
    final rotary = section.rotary;
    final position = section.position;
    final unit = section.unit;
    final range = section.range;
    final editable = section.editable;
    final tokens = section.tokens;
    function applyPosition():Void {
      if (!editable) return;
      try {
        set(MachineControlModel.enteredPosition(axis,
          MachineControlModel.parsePosition(drafts.exists(id) ? drafts.get(id) : position)));
      } catch (failure:Exception) {
        error = '$failure';
        app.invalidateView();
      }
    }
    final field = TextField(drafts.get(id) ?? position, value -> {
      final next = drafts.copy();
      next.set(id, value);
      drafts = next;
    }, style: LayoutStyle {width = LayoutAxis.grow()},
      label: title + (rotary ? " (deg)" : " target (" + axis.unit + ")"), enabled: editable,
      classes: [haxeon.ui.properties.PropertyEditor.InputClass], onSubmit: _ -> applyPosition(),
      trailing: Text(rotary ? "°" : axis.unit, null, tokens.textSecondary));
    final draft = drafts.get(id);
    final pending = draft != null && differsFrom(draft, position);
    final apply = Button("Apply", null, applyPosition, editable && pending, accessibilityLabel: "Apply " + title);
    final valueStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 8,
      childAlignY = LayoutAlignmentY.Center
    };
    controls.push(Keyed("value", Row([Keyed("field", field), Keyed("apply", apply)], valueStyle)));
    controls.push(Keyed("range", captionText(range, tokens)));

    final buttons:Array<Keyed> = [];
    function button(key:String, label:String, value:Float, goes:String):Void {
      final b = Button(label, null, () -> set(value), editable, accessibilityLabel: label + " " + title);
      buttons.push(Keyed(key, explained(b, goes + " " + number(value) + unit)));
    }
    if (viewport != null) {
      final inspect = Button("Inspect", null, () -> {
        try {
          final assembly = app.session.projectAssemblyDefinition;
          if (assembly != null) {
            for (joint in assembly.joints) {
              if (joint.id == id) {
                inspectSection(viewport, app.session.assemblySceneId(joint.child));
                error = null;
                app.invalidateView();
                break;
              }
            }
          }
        } catch (failure:Exception) {
          error = '$failure';
          app.invalidateView();
        }
      }, accessibilityLabel: "Inspect " + id);
      buttons.push(Keyed("inspect", explained(inspect, "Frame this axis's part in a section view")));
    }
    if (axis.minimum != null) button("min", "Min", axis.minimum, "Go to the lower limit,");
    button("initial", "Reset", axis.initial, "Return to the initial position,");
    if (axis.initial != 0 && (axis.minimum == null || axis.minimum <= 0)
      && (axis.maximum == null || axis.maximum >= 0)) {
      button("zero", "Zero", 0, "Go to");
    }
    if (axis.maximum != null) button("max", "Max", axis.maximum, "Go to the upper limit,");
    controls.push(Keyed("buttons", Row(buttons, ReferenceEditorApp.actionRowStyle())));
  }

  public function build(app:ReferenceEditorApp, context:BuildContext):View {
    _ = app.session.projectAssemblyDefinition;
    _ = app.session.liveAssemblyState;
    _ = app.session.machineMotion;
    final axes = MachineControlModel.axes(app.session);
    final active = app.simulation.isActive();
    final owned = app.session.scriptOwnership != null;
    final editable = !active && !owned && !app.documents.blocked();
    final tokens = app.appearance.theme.tokens;
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 8, padding = Insets(12, 12, 12, 12)};
    final rows:Array<Keyed> = [Keyed("heading", app.sectionHeading("MACHINE CONTROL"))];
    final guardPanel = active
      ? EnclosureGuardPanel.build(app.simulation, context) : EnclosureGuardPanel.preview(app.session, editable, (id,
      value) -> {
        try {
          cancelGesture();
          MachineControlModel.set(app.session, id, value,
            !app.simulation.isActive() && app.session.scriptOwnership == null && !app.documents.blocked());
          error = null;
          app.documentChanged();
        } catch (failure:Exception) {
          error = '$failure';
          app.invalidateView();
        }
      });
    if (guardPanel != null) rows.push(Keyed("enclosure-guard", guardPanel));
    final viewport = app.perspectiveViewport;
    appendCupAndSectionControls(app, viewport, tokens, rows);
    if (axes.length == 0) {
      rows.push(Keyed("empty",
        Text("Open a machine assembly with movable joints to test its travel.", null, tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    else {
      if (active) rows.push(Keyed("lock", HierarchyPanel.simulationLockHint(app, context)));
      rows.push(Keyed("hint",
        captionText(if (editable) "Move axes to check travel. Undoable previews do not require saving." else if (active)
        "These are the design positions. The simulated machine in the viewport moves on its own." else if (owned)
        "The project's script controls this machine, so its axes cannot be moved here."
        else "Axes are locked until the open dialog or file operation finishes.", tokens)));
      if (active) {
        rows.push(Keyed("live-hint",
          captionText("Live is where each simulated axis is now. Stop returns to the design positions.", tokens)));
      }
      if (editable) {
        final savePose = Button("Save as initial", null, () -> {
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
        rows.push(Keyed("save-initial-pose",
          explained(savePose, "Makes the pose shown now the one Reset returns to. Undo restores the previous one.")));
        rows.push(Keyed("save-initial-hint", captionText("Changes where Reset returns every axis.", tokens)));
      }
      var selectedJoint:Null<String> = null;
      final definition = app.session.projectAssemblyDefinition;
      final selectedPart = app.scene.selectedId;
      if (definition != null) {
        for (joint in definition.joints) {
          if (app.session.assemblySceneId(joint.child) == selectedPart)
            selectedJoint = joint.id;
        }
      }
      final linked:Array<{id:String, text:String}> = [];
      for (axis in axes) {
        if (axis.follows != null) {
          var source = axis.follows;
          for (other in axes) {
            if (other.id == axis.follows) source = axisTitle(other);
          }
          linked.push({
            id: axis.id,
            text: axisTitle(axis) + (axis.follows == "closure" ? " closes a linkage" : " follows " + source)
          });
          continue;
        }
        rows.push(buildAxisCard(app, axis, viewport, active, editable, selectedJoint == axis.id, tokens));
      }
      if (linked.length > 0) {
        rows.push(Keyed("linked", Text("Joints that move with the others")));
        for (joint in linked) {
          rows.push(Keyed("linked-" + joint.id, captionText(joint.text, tokens)));
          if (active) rows.push(Keyed("linked-live-" + joint.id, liveReadout(app, joint.id)));
        }
      }
    }
    final sections:Array<Keyed> = [];
    final problem = error;
    if (problem != null) {
      final errorStyle = LayoutStyle {width = LayoutAxis.grow(), padding = Insets(12, 8, 12, 8)};
      sections.push(Keyed("error",
        Text(problem, errorStyle, tokens.danger, TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    }
    sections.push(Keyed("axes",
      ScrollView(Column(rows, style), ReferenceEditorApp.fillStyle(), ScrollAxis.Vertical, scroll)));
    final fill = ReferenceEditorApp.fillStyle();
    fill.background = tokens.surface;
    return Column(sections, fill);
  }
}
