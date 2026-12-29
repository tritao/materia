package materia.sim.blueprint.ui;

import materia.cad.parametric.BlueprintCompiler.CompiledBlueprint;
import materia.component.ComponentRegistry;
import materia.project.authoring.ComponentAssembly;
import materia.project.authoring.ComponentAssembly.EvaluatedAssembly;
import materia.sim.blueprint.ui.BlueprintQuantityInput.DisplayUnitSystem;
import std.Observable;
import std.expression.Value;

/** Parameter entry of `BlueprintAssemblySession`: display units, parsing, validation errors and live Manifold previews. */
class BlueprintParameterController implements Observable {
  public private(set) var parameterPreviewRevision:Int = 0;
  public private(set) var parameterErrorRevision:Int = 0;
  public private(set) var displayUnitSystem:DisplayUnitSystem = Metric;
  @:unobservable var parameterErrors:Map<String, String> = Map();
  /** The session's registry with the part that is previewed in context, while there is one. */
  @:unobservable var inContextRegistry:Null<ComponentRegistry> = null;

  public function new(final session:BlueprintAssemblySession) {}

  /** Drop every error for another assembly. */
  public function reset():Void {
    session.syncFastPreview();
    parameterErrors = Map();
    parameterPreviewRevision++;
    parameterErrorRevision++;
  }

  public function notePreviewChanged():Void parameterPreviewRevision++;

  public function noteInputChanged():Void parameterErrorRevision++;

  /** Preview what is shown now with the parts of `next`, and keep to those until the preview ends. */
  public function previewWithRegistry(next:ComponentRegistry):Result<Void, String> {
    try installSourcePreview(session.preview.previewSourceText ?? session.source, next, 0);
    inContextRegistry = next;
    return Ok();
  }

  /** Set the active display unit system (`Metric` or `Imperial`) for inspector formatting and bare-number input. */
  public function setDisplayUnitSystem(system:DisplayUnitSystem):Void {
    if (displayUnitSystem == system) return;
    displayUnitSystem = system;
    parameterErrorRevision++;
  }

  /** Toggle between `Metric` and `Imperial` display unit systems and return the newly active system. */
  public function toggleDisplayUnitSystem():DisplayUnitSystem {
    final next = BlueprintQuantityInput.toggle(displayUnitSystem);
    setDisplayUnitSystem(next);
    return next;
  }

  /** Inline validation error for `(targetId, paramName)`, or null if valid. */
  public function parameterError(targetId:String, paramName:String):Null<String> {
    _ = parameterErrorRevision;
    return parameterErrors.get(BlueprintSessionEdits.paramErrorKey(targetId, paramName));
  }

  /** Clear any stored inline validation error for `(targetId, paramName)`. */
  public function clearParameterError(targetId:String, paramName:String):Void {
    final key = BlueprintSessionEdits.paramErrorKey(targetId, paramName);
    if (!parameterErrors.exists(key)) return;
    parameterErrors.remove(key);
    parameterErrorRevision++;
  }

  /** Clear all inline parameter validation errors. */
  public function clearAllParameterErrors():Void {
    if (!BlueprintSessionEdits.hasAnyParameterErrors(parameterErrors)) return;
    parameterErrors = Map();
    parameterErrorRevision++;
  }

  /** Parse and apply a raw text parameter value (with physical unit conversion) as one undo step. */
  public function setParameterFromText(targetId:String, paramName:String, rawText:String):Result<Bool, String> {
    return applyTextParameterEdit(targetId, paramName, true,
      current -> BlueprintSessionEdits.parseParameterText(current, targetId, paramName, rawText, displayUnitSystem),
      parsed -> session.setInput(targetId, paramName, parsed));
  }

  /** Parse and apply a raw text host input value (with physical unit conversion and validation) as one undo step. */
  public function setHostParameterFromText(occurrenceId:String, hostName:String,
      rawText:String):Result<Bool, String> {
    final hasOccurrence = session.assembly?.occurrence(occurrenceId) != null;
    return applyTextParameterEdit(occurrenceId, "host:" + hostName, hasOccurrence,
      current -> BlueprintSessionEdits.parseHostParameterText(current, occurrenceId, hostName, rawText,
      displayUnitSystem),
      parsed -> session.setHostInput(occurrenceId, hostName, parsed));
  }

  /** Live-preview a candidate `.assembly.hxon` source string via Manifold fast preview without dirtying the file. */
  public function previewSource(candidateSource:String, circularSegments:Int = 0):Result<Bool, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    if (candidateSource == session.source) {
      if (!session.fastPreviewActive && session.preview.previewSourceText == null) {
        session.clearError();
        return Ok(false);
      }
      cancelParameterPreview();
      return Ok(true);
    }
    if (session.fastPreviewActive && session.preview.previewSourceText == candidateSource) {
      session.clearError();
      return Ok(false);
    }
    try installSourcePreview(candidateSource, inContextRegistry ?? session.registry, circularSegments);
    return Ok(true);
  }

  function installSourcePreview(candidateSource:String, reg:ComponentRegistry,
      circularSegments:Int):Result<Void, String> {
    final staged = try session.note(session.preview.stageSourcePreview(candidateSource, reg, session.assetStore,
      session.compilation, circularSegments));
    session.compilation.addCompileCount(staged.newlyCompiledOcctCount);
    session.syncFastPreview();
    session.applyActiveAssembly(staged.assembly);
    session.clearError();
    parameterPreviewRevision++;
    BlueprintCompilationStore.disposeUnretained(staged.oldPreviewOwned, staged.retainedPreviewOwned);
    session.notifyChanged();
    return Ok();
  }

  /** Live-preview a parameter change on a component occurrence or shared variant via Manifold fast preview. */
  public function previewParameter(targetId:String, paramName:String, value:Null<Value>,
      circularSegments:Int = 0):Result<Bool, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    final baseSource = session.preview.previewSourceText ?? session.source;
    final candidate = try session.note(ComponentAssembly.setInput(baseSource, targetId, paramName, value));
    return previewSource(candidate, circularSegments);
  }

  /** Promote the active Manifold parameter preview into one undoable exact OCCT edit. */
  public function commitParameterPreview(label:String = "Edit blueprint parameter"):Result<Bool, String> {
    if (session.closed || session.assembly == null) return Err("No open blueprint assembly");
    final candidate = session.preview.previewSourceText;
    if (!session.fastPreviewActive || candidate == null) return Ok(false);
    if (candidate == session.source) {
      cancelParameterPreview();
      return Ok(false);
    }
    final built = try session.note(session.compilation.evaluateAndCompile(candidate, session.registry,
      session.assetStore,
      session.preview.previewOwnedCompiledByHash, false));
    session.commitBuiltRevision(candidate, built, {
      historyLabel: label,
      clearClashAndOverlay: true,
      promotedPreview: built.promotedFromPreview
    });
    return Ok(true);
  }

  /** Cancel any active Manifold parameter preview, disposing temporary preview resources and restoring `authoredAssembly`. */
  public function cancelParameterPreview():Void {
    if (!session.fastPreviewActive && session.preview.previewSourceText == null) return;
    final oldPreviewOwned = clearPreviewState();
    BlueprintCompilationStore.disposeUnique(oldPreviewOwned);
    final base = session.authoredAssembly;
    if (base != null) session.applyActiveAssembly(base);
    session.clearError();
    parameterPreviewRevision++;
    session.notifyChanged();
    session.inContextEdit.assemblyChanged();
  }

  function applyTextParameterEdit(targetId:String, errorParamName:String, recordParseError:Bool,
      parse:(EvaluatedAssembly) -> Result<Value, String>,
      apply:(Value) -> Result<Bool, String>):Result<Bool, String> {
    final current = session.assembly;
    if (session.closed || current == null) return Err("No open blueprint assembly");
    final parsed = switch parse(current) {
      case Ok(val): val;
      case Err(reason):
        if (recordParseError) setParamError(targetId, errorParamName, reason);
        return session.reject(reason);
    };
    return switch apply(parsed) {
      case Ok(changed):
        clearParameterError(targetId, errorParamName);
        Ok(changed);
      case Err(reason):
        setParamError(targetId, errorParamName, reason);
        Err(reason);
    };
  }

  function setParamError(targetId:String, paramName:String, message:String):Void {
    parameterErrors.set(BlueprintSessionEdits.paramErrorKey(targetId, paramName), message);
    parameterErrorRevision++;
  }

  public function clearPreviewState():Map<String, CompiledBlueprint> {
    final owned = session.preview.clearPreviewStateOnly();
    inContextRegistry = null;
    session.syncFastPreview();
    return owned;
  }

}
