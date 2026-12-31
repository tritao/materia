package hobber.ui;

import app.core.ui.EditorStyles;
import haxeon.ui.Length;
import haxeon.ui.TextStyle.TextWrap;
import haxeon.ui.core.TextStyleOverride;
import haxeon.ui.core.View;
import haxeon.ui.theme.ThemeTokens;
import haxeon.ui.widgets.Keyed;
import haxeon.ui.widgets.controls.Button;
import haxeon.ui.widgets.layout.Row;
import haxeon.ui.widgets.overlays.Tooltip;
import haxeon.ui.widgets.overlays.Tooltip.TooltipPlacement;
import haxeon.ui.widgets.text.Text;
import hobber.session.HobbingSessionProvider;
import materia.machine.sim.ui.MachineControlPanel.MachineControlExtension;
import materia.machine.sim.ui.MachineControlPanel.MachineControlHost;

/** Flexspline cup loading and inspection controls plugged into `MachineControlPanel`. */
class HobberCupControls implements MachineControlExtension {
  public function new() {}

  static function capitalize(text:String):String {
    if (text == "") return "";
    final next = text.indexAfter(text.startIndex());
    return text.slice(text.startIndex(), next).toUpperCase() + text.slice(next);
  }

  static function explained(anchor:View, text:String):View
    return Tooltip(anchor, Text(text), placement: TooltipPlacement.Below);

  static function captionText(text:String, tokens:ThemeTokens):Text {
    return Text(text, null, tokens.textSecondary,
      TextStyleOverride.combine(TextStyleOverride.text(Length.px(11)),
      TextStyleOverride.paragraph(TextWrap.WordCharacter)));
  }

  public function appendControls(host:MachineControlHost, rows:Array<Keyed>):Void {
    final simulation = host.machineSimulation;
    final session = host.machineSession;
    final cup = HobbingSessionProvider.player(simulation);
    final hobbing = session.machineMotion?.hobbing;
    final cupId = hobbing?.stock;
    final tokens = host.themeTokens();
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
          simulation.stop();
          cup.inspectCup(name);
          if (host.isSectionActive()) host.closeSection(true);
          host.invalidateView();
        }, safe && (name != "finished" || cup.cutCompleted));
        views.push(Keyed(name, explained(button, if (!safe) "Available before the cut starts and after it completes."
          else if (name == "finished" && !cup.cutCompleted) "Available once the cut is complete."
          else "Pauses the simulation to show the " + name + " cup.")));
      }
      rows.push(Keyed("cup-views", Row(views, EditorStyles.actionRowStyle())));
      rows.push(Keyed("cup-views-hint",
        captionText("Showing a stage or its section pauses the simulation.", tokens)));
      final resume = Button("Continue sequence", null, () -> {
        cup.inspectCup("sequence");
        if (host.isSectionActive()) host.closeSection(true);
        simulation.start();
        host.invalidateView();
      }, !cup.completed && cup.scenario == null);
      final section = Button("Clamped section", null, () -> {
        simulation.stop();
        cup.inspectCup("clamped");
        if (host.hasViewport() && cupId != null) host.inspectSection(session.assemblySceneId(cupId));
        host.invalidateView();
      }, safe);
      rows.push(Keyed("cup-actions",
        Row([Keyed("continue", resume), Keyed("section", section)],
        EditorStyles.actionRowStyle())));
    } else if (hobbing?.handling != null) {
      rows.push(Keyed("cup-start", Text("Press Play to load, clamp, cut and unload the cup.")));
    }
  }
}
