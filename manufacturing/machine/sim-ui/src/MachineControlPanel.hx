package materia.machine.sim.ui;

import materia.machine.sim.ui.MachineSimulationSurface;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;
import materia.machine.sim.ui.EditorSimulationPanels.EditorMachineControlHost;
import app.core.project.AssemblyDocumentSurface.JointEditHandle;
import app.core.ui.AngleControl;
import app.core.ui.EditorStyles;
import app.core.ui.StudioPanel;
import haxeon.ui.component.ReadScope;
import haxeon.ui.icons.IconName;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import app.core.workbench.Workbench.WorkbenchHost;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutAlignmentX;
import haxeon.ui.LayoutStyle.LayoutAlignmentY;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.UiEvent;
import haxeon.ui.core.View;
import haxeon.ui.properties.PropertyEditor;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.AngleDial;
import haxeon.ui.widgets.controls.AngleDial.AngleDialOptions;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.controls.Checkbox;
import haxeon.ui.widgets.controls.SliderGestures.SliderGestureHandlers;
import haxeon.ui.widgets.layout.Column;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.scroll.ScrollController;
import haxeon.ui.widgets.scroll.ScrollView;
import haxeon.ui.widgets.scroll.ScrollView.ScrollAxis;
import haxeon.ui.widgets.text.Text;
import haxeon.ui.widgets.text.TextField;
import materia.sim.SimSession;
import materia.machine.sim.ui.MachineControlModel.MachineControlAxis;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.spatial.Metres;
import materia.spatial.Radians;
import std.Observable;

/** Host surface implemented directly by `EditorApp` for manual machine axis controls. */
interface MachineControlHost extends WorkbenchHost {
  public var machineSession:MachineDocumentSurface {
    get;
  }
  public var machineSimulation:MachineSimulationSurface {
    get;
  }

  public function beginAssemblyJointEdit(jointId:String):JointEditHandle;
}

/**
 * Optional machine-specific controls (e.g. flexspline cup loading/inspection) plugged into
 * `MachineControlPanel` without coupling `materia-sim-ui` to concrete machine packages.
 */
interface MachineControlExtension {
  public function appendControls(host:MachineControlHost, rows:Array<Keyed>):Void;
}

/**
 * Optional controls for a machine's safety guard, shown above every other control in `MachineControlPanel` without
 * coupling `materia-sim-ui` to the packages that implement the guard.
 */
interface MachineGuardSection {
  /** Controls for the simulated guard; null when the running simulation has none. */
  public function build(simulation:MachineSimulationSurface, context:BuildContext):Null<View>;

  /** Controls that move the guard in the document's design pose through `set`; null when the machine has none. */
  public function preview(session:MachineDocumentSurface, editable:Bool, set:(String, Float) -> Void):Null<View>;
}

/** Manual travel testing in design mode, independent of the selected component. */
class MachineControlPanel implements Observable {
  /** Host extension slot key storing the per-host manual machine control panel. */
  public static final HOST_KEY = ExtensionKey<MachineControlPanel>("simulation.machine-control-panel",
    raw -> raw as? MachineControlPanel);

  var drafts:Map<String, String> = [];
  /** Axes with detents that the user has set to turn freely instead of clicking into their positions. */
  var freeAxes:Map<String, Bool> = [];
  final scroll = ScrollController();
  var generation = -1;
  var error:Null<String>;
  var edit:Null<JointEditHandle>;
  var editAxis:Null<String>;
  var editOwner:Null<MachineControlHost>;
  var pointer:Null<{id:Int, x:Float, y:Float}>;
  /** Set while the edit in progress is a held key's, which letting go of the key commits. */
  @:unobservable var keyHeld = false;
  /** What each simulated axis reads now, by joint ID, as shown; empty while nothing is simulated. */
  var live:Map<String, String> = [];
  /** The simulation the live readouts follow, and each axis's design position when it was built, in display units. */
  @:unobservable var liveSession:Null<SimSession>;
  @:unobservable var livePlacements:Map<String, Float> = [];
  @:unobservable final extensions:Array<MachineControlExtension> = [];
  @:unobservable var guard:Null<MachineGuardSection> = null;

  public function new() {}

  /** Register a machine-specific control extension rendered above the axis list. */
  public function attachExtension(extension:MachineControlExtension):Void extensions.push(extension);

  /** Show `section` above the other controls, replacing any guard section attached before. */
  public function attachGuard(section:MachineGuardSection):Void guard = section;

  public function dragging():Bool return edit != null;
  public function commitGesture():Void finishGesture(true);
  public function cancelGesture():Void finishGesture(false);

  /** Latest formatted live reading for `id`, or null when not simulated. */
  public function liveReading(id:String):Null<String> return live.get(id);

  /** Whether any simulated axis currently has a live readout. */
  public function hasLiveReadings():Bool return live.keys().hasNext();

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
      if (captured != null) owner.cancelPointer(captured.id, captured.x, captured.y);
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
  public function update(host:MachineControlHost):Void {
    final session = host.machineSession;
    if (generation != session.generation) {
      cancelGesture();
      generation = session.generation;
      drafts = [];
      freeAxes = [];
      error = null;
    }
    if (host.machineSimulation.isActive() || session.hasScriptOwnership() || host.isDocumentBlocked()) cancelGesture();
  }

  /**
   * Reads the simulated axes, once per frame and before the build. A robot counts its joints from where the assembly
   * stood when the simulation was built, so that position is kept: an undo can still move the design meanwhile. The
   * robots are only read while `shown`, and keep their last readouts while a stop is releasing them.
   */
  public function updateLive(host:MachineControlHost, shown:Bool):Void {
    final simulation = host.machineSimulation;
    final session = host.machineSession;
    final running = simulation.activeSession();
    if (running == null) {
      liveSession = null;
      if (live.keys().hasNext()) live = [];
      return;
    }
    if (running != liveSession) {
      liveSession = running;
      livePlacements = [];
      for (axis in MachineControlModel.axes(session)) livePlacements.set(axis.id, axis.value);
    }
    if (!shown || host.isSimulationStopping()) return;
    final next:Map<String, String> = [];
    var changed = false;
    for (axis in MachineControlModel.axes(session)) {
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
  static function simulatedTravel(simulation:MachineSimulationSurface, joint:String):Null<Float> {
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
  function liveReadout(host:MachineControlHost, id:String):View
    return ReadScope("live-" + id, _ -> {
      final tokens = host.themeTokens();
      final reading = live.get(id);
      return Text(reading == null ? "Live · not simulated" : "Live · " + reading, null,
        reading == null ? tokens.textSecondary : tokens.accent);
    });

  static function captionText(text:String, tokens:ThemeTokens):Text {
    return Text(text, null, tokens.textSecondary,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(11)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  function appendSectionControls(host:MachineControlHost, rows:Array<Keyed>):Void {
    for (extension in extensions) extension.appendControls(host, rows);
    if (host.isSectionActive()) {
      rows.push(Keyed("section", Row([Keyed("close", Button("Close section", null, () -> {
        host.closeSection(false);
        host.invalidateView();
      })),
        Keyed("flip", Button("Flip side", null, () -> {
        host.flipSection();
        host.invalidateView();
      }))], EditorStyles.actionRowStyle())));
    }
  }

  function buildAxisCard(host:MachineControlHost, axis:MachineControlAxis, active:Bool, editable:Bool,
      carriesSelection:Bool):Keyed {
    final session = host.machineSession;
    final simulation = host.machineSimulation;
    final tokens = host.themeTokens();
    final id = axis.id;
    function set(value:Float):Void {
      try {
        cancelGesture();
        MachineControlModel.set(session, id, value, !simulation.isActive() && !host.isDocumentBlocked(),
          freeAxes.exists(id));
        error = null;
        drafts.remove(id);
        host.documentChanged();
      } catch (failure:Exception) {
        error = '$failure';
        host.invalidateView();
      }
    }
    function preview(value:Float):Void {
      final current = edit;
      if (current == null || editAxis != id) {
        set(value);
        return;
      }
      try {
        current.update(MachineControlModel.nativePosition(session, id, value,
          !simulation.isActive() && !host.isDocumentBlocked(), freeAxes.exists(id)));
        error = null;
        drafts.remove(id);
        host.invalidateView();
      } catch (failure:Exception) {
        error = '$failure';
        host.invalidateView();
      }
    }
    function begin(event:UiEvent):Void {
      cancelGesture();
      try {
        edit = host.beginAssemblyJointEdit(id);
        editAxis = id;
        editOwner = host;
        pointer = {id: event.pointerId, x: event.x, y: event.y};
      } catch (failure:Exception) {
        error = '$failure';
        event.preventDefault();
        event.stopImmediatePropagation();
        host.invalidateView();
      }
    }
    function accepted():Float {
      for (current in MachineControlModel.axes(session)) {
        if (current.id == id) return current.value;
      }
      return axis.value;
    }
    function hold(event:UiEvent):Void {
      if (edit != null) return;
      begin(event);
      pointer = null;
      keyHeld = edit != null;
    }
    function release():Void if (keyHeld) finishGesture(true);
    final gestures:SliderGestureHandlers = {
      onBegin: begin,
      onFinish: commit -> finishGesture(commit),
      onHold: hold,
      onRelease: release
    };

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
    if (active) controls.push(Keyed("live", liveReadout(host, id)));
    final range = if (wrapped) "0 to 360°, wraps around" else if (minimum != null && maximum != null) "Range "
      + number(minimum) + unit + " to " + number(maximum) + unit else if (minimum != null) "Minimum " + number(minimum)
      + unit + ", no maximum" else if (maximum != null) "Maximum " + number(maximum) + unit
      + ", no minimum" else "No travel limits";

    if (rotary) {
      final clicks = freeAxes.exists(id) ? [] : axis.detents;
      final angleOptions:AngleDialOptions = {
        minimum: minimum,
        maximum: maximum,
        detents: clicks,
        initial: axis.initial,
        // Shift makes a drag finer, as it does on the scrubber.
        snap: 0.0,
        accepted: accepted,
        gestures: gestures
      };
      // A joint whose limits meet cannot turn, and a dial takes no such range.
      final stuck = minimum != null && maximum != null && maximum <= minimum;
      final dial = AngleDial(title + " dial", axis.value, preview,
        stuck ? angleOptions with {maximum: null} : angleOptions, enabled: editable && !stuck);
      final scrub = AngleControl(title + " scrubber", axis.value, preview, angleOptions, editable);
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
      final angleStyle = EditorStyles.actionRowStyle();
      angleStyle.childGap = 12;
      angleStyle.childAlignY = LayoutAlignmentY.Center;
      controls.push(Keyed("angle", Row([Keyed("dial", dialColumn), Keyed("strip", strip)],
        angleStyle)));
    } else if (minimum != null && maximum != null && maximum > minimum) {
      controls.push(Keyed("slider", AxisSlider(id + " position (" + axis.unit + ")", axis.value,
        {minimum: minimum, maximum: maximum, step: Math.min(axis.step, (maximum - minimum) / 1000)}, preview,
        gestures, editable)));
    }

    if (axis.detents.length > 0) appendAxisDetents(host, axis, id, editable, controls);
    appendAxisValueAndButtons(host, axis, {
      id: id,
      title: title,
      rotary: rotary,
      position: position,
      unit: unit,
      range: range,
      editable: editable,
      tokens: tokens
    }, set, controls);

    return Keyed(id, StudioPanel.card(controls, tokens, Insets(10, 10, 10, 10), 8.0, carriesSelection));
  }

  function appendAxisDetents(host:MachineControlHost, axis:MachineControlAxis, id:String, editable:Bool,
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
      host.invalidateView();
    }, enabled: editable)));
  }

  function appendAxisValueAndButtons(host:MachineControlHost, axis:MachineControlAxis, section:{final id:String;
  final title:String;
  final rotary:Bool;
  final position:String;
  final unit:String;
  final range:String;
  final editable:Bool;
  final tokens:ThemeTokens;
  }, set:(Float) -> Void, controls:Array<Keyed>):Void {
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
          MachineControlModel.parsePosition(drafts.get(id) ?? position)));
      } catch (failure:Exception) {
        error = '$failure';
        host.invalidateView();
      }
    }
    final draft = drafts.get(id);
    final field = TextField(draft ?? position, value -> {
      final next = drafts.copy();
      next.set(id, value);
      drafts = next;
    }, style: LayoutStyle {width = LayoutAxis.grow()},
      label: title + (rotary ? " (deg)" : " target (" + axis.unit + ")"), enabled: editable,
      classes: [PropertyEditor.InputClass], onSubmit: _ -> applyPosition(),
      trailing: Text(rotary ? "°" : axis.unit, null, tokens.textSecondary));
    final pending = draft != null && differsFrom(draft, position);
    final apply = Button("Apply", LayoutStyle {width = LayoutAxis.fit()}, applyPosition, editable && pending,
      accessibilityLabel: "Apply " + title);
    final valueStyle = LayoutStyle {
      width = LayoutAxis.grow(),
      childGap = 6,
      childAlignY = LayoutAlignmentY.Center
    };
    controls.push(Keyed("value", Row([Keyed("field", field), Keyed("apply", apply)], valueStyle)));
    controls.push(Keyed("range", captionText(range, tokens)));

    final buttons:Array<Keyed> = [];
    function button(key:String, label:String, value:Float, goes:String, ?icon:IconName):Void {
      final b = Button(label, null, () -> set(value), editable, leadingIcon: icon, iconSize: Length.px(13.0),
        accessibilityLabel: label + " " + title);
      buttons.push(Keyed(key, explained(b, goes + " " + number(value) + unit)));
    }
    if (host.hasViewport()) {
      final inspect = Button("Inspect", null, () -> {
        try {
          final session = host.machineSession;
          final assembly = session.projectAssemblyDefinition;
          if (assembly != null) {
            for (joint in assembly.joints) {
              if (joint.id == id) {
                host.inspectSection(session.assemblySceneId(joint.child));
                error = null;
                host.invalidateView();
                break;
              }
            }
          }
        } catch (failure:Exception) {
          error = '$failure';
          host.invalidateView();
        }
      }, leadingIcon: IconName.Inspect, iconSize: Length.px(13.0), accessibilityLabel: "Inspect " + id);
      buttons.push(Keyed("inspect", explained(inspect, "Frame this axis's part in a section view")));
    }
    if (axis.minimum != null) button("min", "Min", axis.minimum, "Go to the lower limit,");
    button("initial", "Reset", axis.initial, "Return to the initial position,", IconName.Reset);
    if (axis.initial != 0 && (axis.minimum == null || axis.minimum <= 0)
      && (axis.maximum == null || axis.maximum >= 0)) {
      button("zero", "Zero", 0, "Go to");
    }
    if (axis.maximum != null) button("max", "Max", axis.maximum, "Go to the upper limit,");
    final btnRowStyle = EditorStyles.actionRowStyle();
    btnRowStyle.childGap = 4;
    btnRowStyle.rowGap = 4;
    controls.push(Keyed("buttons", Row(buttons, btnRowStyle)));
  }

  public function build(host:MachineControlHost, context:BuildContext):View {
    final session = host.machineSession;
    final simulation = host.machineSimulation;
    _ = session.projectAssemblyDefinition;
    _ = session.liveAssemblyState;
    _ = session.machineMotion;
    final axes = MachineControlModel.axes(session);
    final active = simulation.isActive();
    final owned = session.hasScriptOwnership();
    final editable = !active && !owned && !host.isDocumentBlocked();
    final tokens = host.themeTokens();
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 8, padding = Insets(12, 12, 12, 12)};
    final rows:Array<Keyed> = [Keyed("heading", StudioPanel.sectionBar("MACHINE CONTROL", tokens))];
    final guardPanel = active
      ? guard?.build(simulation, context) : guard?.preview(session, editable, (id,
      value) -> {
        try {
          cancelGesture();
          MachineControlModel.set(session, id, value,
            !simulation.isActive() && !session.hasScriptOwnership() && !host.isDocumentBlocked());
          error = null;
          host.documentChanged();
        } catch (failure:Exception) {
          error = '$failure';
          host.invalidateView();
        }
      });
    if (guardPanel != null) rows.push(Keyed("enclosure-guard", guardPanel));
    appendSectionControls(host, rows);
    if (axes.length == 0) {
      rows.push(Keyed("empty",
        Text("Open a machine assembly with movable joints to test its travel.", null, tokens.textSecondary,
        TextStyleOverride.paragraph(TextWrap.WordCharacter))));
    } else {
      if (active) rows.push(Keyed("lock", EditorStyles.simulationLockHint(host.commands, tokens, context)));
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
            session.saveCurrentPoseAsInitial();
            error = null;
            host.documentChanged();
          } catch (failure:Exception) {
            error = '$failure';
            host.invalidateView();
          }
        }, leadingIcon: IconName.Save, iconSize: Length.px(13.0), accessibilityLabel: "Save current pose as initial");
        rows.push(Keyed("save-initial-pose",
          explained(savePose, "Makes the pose shown now the one Reset returns to. Undo restores the previous one.")));
        rows.push(Keyed("save-initial-hint", captionText("Changes where Reset returns every axis.", tokens)));
      }
      var selectedJoint:Null<String> = null;
      final definition = session.projectAssemblyDefinition;
      final selectedPart = host.sceneSurface.selectedId;
      if (definition != null) {
        for (joint in definition.joints) {
          if (session.assemblySceneId(joint.child) == selectedPart)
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
        rows.push(buildAxisCard(host, axis, active, editable, selectedJoint == axis.id));
      }
      if (linked.length > 0) {
        rows.push(Keyed("linked", Text("Joints that move with the others")));
        for (joint in linked) {
          rows.push(Keyed("linked-" + joint.id, captionText(joint.text, tokens)));
          if (active) rows.push(Keyed("linked-live-" + joint.id, liveReadout(host, joint.id)));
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
      ScrollView(Column(rows, style), EditorStyles.fillStyle(), ScrollAxis.Vertical, scroll)));
    final fill = EditorStyles.fillStyle();
    fill.background = tokens.surface;
    return Column(sections, fill);
  }
}

/** What the machine control panel needs of a host. */
class MachineControlHosts {
  public static final KEY = ExtensionKey<MachineControlHost>("sim.machine-control-host",
    raw -> raw as? MachineControlHost);

  /**
   * The capability attached to `owner`, or `owner` itself when it implements the interface, else one made over the
   * simulation services of `owner` and kept in its slot; null without them.
   */
  @:borrowed public static function of(owner:Null<WorkbenchHost>):Null<MachineControlHost> {
    if (owner == null) return null;
    final attached = owner.extensions.get(KEY) ?? (owner as? MachineControlHost);
    if (attached != null) return attached;
    final service = owner.extensions.get(MachineSimulationServices.HOST);
    if (service == null) return null;
    return owner.extensions.getOrCreate(KEY, () -> EditorMachineControlHost(owner, service));
  }
}
