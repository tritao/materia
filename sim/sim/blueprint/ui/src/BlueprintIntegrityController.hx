package materia.sim.blueprint.ui;

import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityOptions;
import materia.cad.parametric.BlueprintIntegrity.BlueprintIntegrityReport;
import materia.cad.parametric.BlueprintIntegrity.BlueprintSweepReport;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import std.Observable;

/** Integrity reports and live joint clash checks of `BlueprintAssemblySession`, and the highlights that show them. */
class BlueprintIntegrityController implements Observable {
  public private(set) var integrityRevision:Int = 0;
  public private(set) var liveJointClashCheck:Bool = true;
  public private(set) var liveJointClashCount:Int = 0;
  public private(set) var liveJointMaxOverlapMm3:Float = 0.0;
  public private(set) var liveJointCheckActive:Bool = false;
  @:unobservable var integrityState:Null<{revision:Int, report:BlueprintIntegrityReport}> = null;

  public function new(final session:BlueprintAssemblySession) {}

  /** Forget the report, which was about another assembly. */
  public function reset():Void {
    integrityState = null;
    clearLiveJointClashState();
    integrityRevision++;
  }

  public function noteChanged():Void integrityRevision++;

  /** Check joints that were just posed, unless that is off or nothing moved since the last check. */
  public function checkPosedJoints(posed:EvaluatedAssembly, unchanged:Bool):Void
    if (liveJointClashCheck && (!unchanged || !liveJointCheckActive)) runLiveJointClashCheck(posed);

  /** Run on-demand `BlueprintIntegrity` checks (rest overlaps + fixed-mate contacts) for the active revision. */
  public function runIntegrityCheck(?options:BlueprintIntegrityOptions):Result<BlueprintIntegrityReport, String> {
    if (session.fastPreviewActive || session.preview.previewSourceText != null) session.cancelParameterPreview();
    final current = session.authoredAssembly ?? session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    final report = session.compilation.runIntegrityCheck(current, session.registry, session.assetStore, options);
    integrityState = {revision: session.revision, report: report};
    clearLiveJointClashState();
    if (report.isOk()) session.integrityOverlay.clear();
    else session.integrityOverlay.updateFromReport(session, report);
    integrityRevision++;
    session.notifyAuthoringToolChanged();
    session.notifyIntegrityOverlayChanged();
    return Ok(report);
  }

  /** Run an on-demand `BlueprintIntegrity` kinematic sweep across all limited kinematic mates. */
  public function runIntegritySweep(?samplesPerJoint:Int = 3,
      ?options:BlueprintIntegrityOptions):Result<BlueprintSweepReport, String> {
    if (session.fastPreviewActive || session.preview.previewSourceText != null) session.cancelParameterPreview();
    final current = session.authoredAssembly ?? session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    return session.compilation.runIntegritySweep(current, session.registry, session.assetStore, samplesPerJoint,
      options);
  }

  /** Last integrity report for the current accepted revision, or null if unchecked or stale after an edit. */
  public function lastIntegrityReport():Null<BlueprintIntegrityReport> {
    _ = session.revision;
    _ = integrityRevision;
    final held = integrityState;
    return (held == null || session.closed || session.assembly == null || held.revision != session.revision)
      ? null : held.report;
  }

  /** Toggle live 3D clash & floating-mate highlights on or off. */
  public function setIntegrityHighlightsEnabled(nextEnabled:Bool):Void {
    session.integrityOverlay.setEnabled(nextEnabled);
    if (nextEnabled) {
      final report = lastIntegrityReport();
      if (report != null) session.integrityOverlay.updateFromReport(session, report);
      else if (liveJointClashCheck && !session.fastPreviewActive && session.hasDirtyJointPreview()) {
        final current = session.assembly;
        if (current != null) runLiveJointClashCheck(current, false);
      }
    }
    session.notifyAuthoringToolChanged();
    integrityRevision++;
    session.notifyIntegrityOverlayChanged();
  }

  /** Enable or disable live zero-recompile clash checking while scrubbing kinematic joints. */
  public function setLiveJointClashCheck(enabled:Bool):Void {
    if (liveJointClashCheck == enabled) return;
    liveJointClashCheck = enabled;
    if (!enabled) {
      if (liveJointCheckActive) {
        clearLiveJointClashState();
        final cachedReport = lastIntegrityReport();
        if (cachedReport != null && !cachedReport.isOk())
          session.integrityOverlay.updateFromReport(session, cachedReport);
        else session.integrityOverlay.clear();
        integrityRevision++;
        session.notifyIntegrityOverlayChanged();
      }
    } else if (!session.closed && !session.fastPreviewActive && session.hasDirtyJointPreview()) {
      final current = session.assembly;
      if (current != null) runLiveJointClashCheck(current);
    }
    session.notifyAuthoringToolChanged();
  }

  /** Clear all active 3D clash & floating-mate highlights without discarding the assembly state. */
  public function clearIntegrityHighlights():Void {
    clearLiveJointClashState();
    session.integrityOverlay.clear();
    session.notifyAuthoringToolChanged();
    integrityRevision++;
    session.notifyIntegrityOverlayChanged();
  }

  function runLiveJointClashCheck(targetAssembly:EvaluatedAssembly, notify:Bool = true):Void {
    if (session.closed || session.fastPreviewActive || !session.compilation.allOccurrencesCompiled(targetAssembly))
      return;
    final opts = BlueprintSessionEdits.resolveIntegrityOptions(null, session.assetStore, session.blueprintCache,
      session.compilation.externalFeature);
    final check = BlueprintPreviewController.checkLiveJointClash(targetAssembly, session.compilation.compiledById,
      opts);
    liveJointClashCount = check.clashCount;
    liveJointMaxOverlapMm3 = check.maxOverlapMm3;
    liveJointCheckActive = true;
    if (check.clashCount > 0) session.integrityOverlay.updateFromReport(session, check.report, false);
    else session.integrityOverlay.clear();
    if (notify) {
      integrityRevision++;
      session.notifyAuthoringToolChanged();
      session.notifyIntegrityOverlayChanged();
    }
  }

  public function clearLiveJointClashState():Void {
    liveJointClashCount = 0;
    liveJointMaxOverlapMm3 = 0.0;
    liveJointCheckActive = false;
  }
}
