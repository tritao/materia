package materia.machine.sim.ui;

import app.core.ui.StudioPanel;
import haxeon.ui.Color;
import haxeon.ui.CornerRadii;
import haxeon.ui.Insets;
import haxeon.ui.LayoutAxis;
import haxeon.ui.LayoutStyle;
import haxeon.ui.LayoutStyle.LayoutWrapMode;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.BuildContext;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.core.ViewRoot;
import haxeon.ui.theme.TextRole;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import materia.machine.sim.ui.MachineControlPanel.MachineGuardSection;
import materia.machine.sim.ui.MachineSimulationSurface.MachineDocumentSurface;
import materia.spatial.Metres;

/** Commands are queued to the playback owner; feedback is a coherent published image. */
class EnclosureGuardPanel {
  /** Buttons side by side, on more lines where the panel is narrow. */
  static function actionStyle():LayoutStyle {
    final style = LayoutStyle {width = LayoutAxis.grow(), childGap = 6};
    style.rowGap = 6;
    style.wrapMode = LayoutWrapMode.Wrap;
    return style;
  }

  static function paragraph(text:String, ?color:Color):Text
    return Text(text, null, color, TextStyleOverride.paragraph(TextWrap.WordCharacter));

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  /** Design previews edit the document pose; they never create a simulation or grant cut permission. */
  public static function preview(session:MachineDocumentSurface,
      editable:Bool, set:(String, Float) -> Void):Null<View> {
    final motion = session.machineMotion;
    final config = motion?.enclosureGuard;
    if (config == null) return null;
    final axes = MachineControlModel.axes(session).filter(a -> a.id == config.doorJoint);
    if (axes.length != 1) return null;
    final strokeMm = Metres.of(config.stroke).toMillimetres().value;
    final axis = axes[0];
    final closed = Math.abs(axis.value) < 0.5;
    final opened = Math.abs(axis.value - strokeMm) < 0.5;
    final open = Button("Open door", null, () -> set(config.doorJoint, strokeMm), editable && !opened);
    final close = Button("Close door", null, () -> set(config.doorJoint, 0), editable && !closed);
    final doorLabel = if (opened) "open" else if (closed) "closed" else "partly open";
    return StudioPanel.card([
      Keyed("heading", SectionHeading("ENCLOSURE · DESIGN PREVIEW")),
      Keyed("status", Text('Door $doorLabel')),
      Keyed("actions",
        Row([Keyed("open", open), Keyed("close", close)], actionStyle())),
      Keyed("hint",
        paragraph(if (editable) "Preview geometry only. Press Play for guarded operation."
        else if (session.hasScriptOwnership()) "The project's script controls the doors."
        else "The doors are locked until the open dialog or file operation finishes."))
    ]);
  }

  public static function build(simulation:MachineSimulationSurface, context:BuildContext):Null<View> {
    final guard = materia.machine.process.guard.EnclosureGuardSessionProvider.player(simulation);
    if (guard == null) return null;
    final s = guard.status();
    final tokens = context.theme.tokens;
    // What the guard waits for while an action is off.
    final waiting = if (s.fault) "Clear the guard fault first." else if (!s.running) "Resume the simulation first."
      else if (!s.initialized) "The guard is still waiting for its first feedback." else null;
    final controls:Array<Keyed> = [];
    function action(label:String, key:String, enabled:Bool, run:() -> Void, does:String,
        needs:String):Void {
      final button = Button(label, null, () -> simulation.control(run), enabled);
      controls.push(Keyed(key, explained(button, enabled ? does : needs)));
    }
    action("Open door", "guard-open", s.canOpen, guard.requestOpen, "Unlock and open the door",
      waiting ?? "The door must be closed and the machine idle.");
    action("Close door", "guard-close", s.canClose, guard.requestClose, "Close and lock the door",
      waiting ?? "The door must be fully open.");
    action("Start cut", "guard-start", s.canStartCut, guard.requestCut, "Start the cut behind the locked door",
      waiting ?? "The door must be closed and locked, and the machine stopped.");
    action("Reset guard", "guard-reset", s.canReset, guard.resetGuard, "Clear the guard fault",
      !s.fault ? "There is no guard fault to clear."
      : "The simulation must run with the door closed and locked, and the spindle and axes stopped.");
    final rows:Array<Keyed> = [
      Keyed("heading", SectionHeading("ENCLOSURE · SIMULATION")),
      Keyed("status", paragraph(s.message, s.fault ? tokens.danger : tokens.textPrimary)),
      Keyed("door-feedback", paragraph(s.doorMessage)),
      Keyed("motion-feedback", paragraph(s.motionMessage)),
      Keyed("door-actions", Row(controls.slice(0, 2), actionStyle())),
      Keyed("cut-actions", Row(controls.slice(2, 4), actionStyle()))
    ];
    if (s.canResume) {
      rows.push(Keyed("resume", Button("Resume simulation", null, simulation.start)));
      rows.push(Keyed("hint",
        paragraph("Resuming samples feedback and enables guarded door operation. Start cut remains a separate action.")));
    }
    if (s.canResetSimulation) {
      final reset = Button("Reset simulation", null, () -> {
        simulation.reset();
      });
      rows.push(Keyed("reset-simulation", reset));
    }
    return StudioPanel.card(rows);
  }
}

/** Shows `EnclosureGuardPanel` as the guard section of a `MachineControlPanel`. */
class EnclosureGuardSection implements MachineGuardSection {
  public function new() {}

  public function build(simulation:MachineSimulationSurface, context:BuildContext):Null<View>
    return EnclosureGuardPanel.build(simulation, context);

  public function preview(session:MachineDocumentSurface, editable:Bool, set:(String, Float) -> Void):Null<View>
    return EnclosureGuardPanel.preview(session, editable, set);
}

/** Tinted section bar matching `StudioPanel.sectionBar` that wraps cleanly in narrow docks. */
private struct SectionHeading implements View {
  static final LabelTextStyle = TextStyleOverride.combine(TextStyleOverride.text(Length.px(11.0), Length.px(0.8)),
    TextStyleOverride.paragraph(TextWrap.WordCharacter));

  final title:String;

  public function new(title:String) this.title = title;

  public function build(context:BuildContext):ViewRoot {
    final tokens = context.theme.tokens;
    final style = LayoutStyle {
      width = LayoutAxis.stretch(),
      height = LayoutAxis.fit(),
      padding = Insets(8.0, 4.0, 6.0, 4.0),
      background = tokens.surfaceSunken,
      radius = CornerRadii.all(tokens.radiusSmall)
    };
    return Row([
      Keyed("text", Text(title, LayoutStyle {width = LayoutAxis.grow()}, tokens.textSecondary, LabelTextStyle,
        TextRole.Caption))
    ], style).build(context);
  }
}
