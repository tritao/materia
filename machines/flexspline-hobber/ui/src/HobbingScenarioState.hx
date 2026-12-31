package hobber.ui;

import app.core.project.DocumentSessionSurface;
import app.core.workbench.ExtensionSlots.ExtensionKey;
import materia.machine.sim.ui.MachineSimulationHostService.HobbingScenarioSource;
import std.Observable;

/**
 * Per-document active flexspline-hobber scenario stored in `session.extensions` so
 * `app.core.project.AssemblyDocumentSurface` and `materia.sim.ui` stay free of hobber state.
 */
class HobbingScenarioState implements HobbingScenarioSource implements Observable {
  public static final KEY = ExtensionKey<HobbingScenarioState>("hobber.scenario-state",
    raw -> raw as? HobbingScenarioState);

  public var scenario:Null<String> = null;

  public function new(?scenario:String) this.scenario = scenario;

  public function currentScenario():Null<String> return scenario;
  public function setCurrentScenario(value:Null<String>):Void scenario = value;

  /** Returns this session's hobber scenario state, creating it on first use. */
  @:borrowed public static function of(session:DocumentSessionSurface):HobbingScenarioState
    return session.extensions.getOrCreate(KEY, () -> HobbingScenarioState());

  /** Returns this session's existing hobber scenario state, or `null` if none has been attached yet. */
  @:borrowed public static function existing(session:DocumentSessionSurface):Null<HobbingScenarioState>
    return session.extensions.get(KEY);
}
