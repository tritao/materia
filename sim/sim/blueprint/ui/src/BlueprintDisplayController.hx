package materia.sim.blueprint.ui;

import materia.component.MassBudget.AssemblyMassSummary;
import materia.project.authoring.AssemblyMassEvaluator;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.blueprint.BlueprintSolidMass;

/** How `BlueprintAssemblySession` is shown without being edited: the exploded view and the mass reticle. */
class BlueprintDisplayController implements std.Observable {
  public private(set) var explodeFactor:Float = 0.0;
  public private(set) var explodeRevision:Int = 0;
  public private(set) var massOverlayVisible:Bool = false;
  @:unobservable final solidMass:BlueprintSolidMass = BlueprintSolidMass();
  @:unobservable var massState:Null<{assembly:EvaluatedAssembly, summary:AssemblyMassSummary}> = null;

  public function new(final session:BlueprintAssemblySession) {}

  public function reset():Void massState = null;

  /** Worked out on first use after a change, from solids measured once per blueprint hash. */
  public function massSummary():Null<AssemblyMassSummary> {
    _ = session.revision;
    final current = session.assembly;
    if (session.closed || current == null) return null;
    final held = massState;
    if (held != null && held.assembly == current) return held.summary;
    final exact = solidMass.collect(current, id -> session.previewMesh(id) == null ? session.compiled(id) : null);
    final summary = AssemblyMassEvaluator.evaluate(current, session.registry, {exact: exact});
    massState = {assembly: current, summary: summary};
    return summary;
  }

  public function massMeasurements():Int return solidMass.measurements;

  /** The reticle follows every edit, undo and joint move while it is shown. */
  public function followAssembly():Void
    if (massOverlayVisible) session.integrityOverlay.setMassSummary(massSummary());

  public function setMassOverlayVisible(visible:Bool):Void {
    if (session.closed || massOverlayVisible == visible) return;
    massOverlayVisible = visible;
    session.integrityOverlay.setMassSummary(visible ? massSummary() : null);
    session.notifyAuthoringToolChanged();
    session.notifyIntegrityOverlayChanged();
  }

  public function setExplodeFactor(next:Float):Void {
    final clamped = !Math.isFinite(next) ? 0.0 : Math.max(0.0, Math.min(1.0, next));
    if (Math.abs(explodeFactor - clamped) < 1e-4) return;
    explodeFactor = clamped;
    explodeRevision++;
    session.displayMoved();
  }
}
