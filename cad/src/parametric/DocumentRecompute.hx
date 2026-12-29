package materia.cad.parametric;

import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.parametric.RecomputeError;
import materia.project.Patterns;

/** Recompute execution, staging/commit/rollback, hooks, dependency graph, and feature naming helpers for `Document`. */
class DocumentRecompute {
  @:borrowed public static function featureByTag(doc:Document, tag:String):Null<Feature> {
    final named = doc.featuresByName.get(tag);
    if (named != null) return named;
    if (!Patterns.compile("^f[0-9]+$").isMatch(tag)) return null;
    final id = (switch Int.parse(tag.slice(tag.indexAfter(tag.startIndex())).trim()) {
      case Ok(v): v;
      case Err(_): null;
    });
    return id == null ? null : doc.featureById(id);
  }

  public static function nameFeature(doc:Document, feature:Feature, name:String):Void {
    doc.ensureOpen();
    if (feature.document != doc) throw ParametricError("named feature belongs to another document");
    if (feature.name == name) return;
    if (!validFeatureName(name))
      throw ParametricError('"$name" is not a step name: use lower-case letters, digits and . _ -');
    final holder = doc.featuresByName.get(name);
    if (holder != null) throw ParametricError('step name "$name" is already used by feature ${holder.id.toInt()}');
    if (feature.tagIssued)
      throw ParametricError('feature ${Document.tagOf(feature)} is renamed after its faces were named; name it first');
    if (feature.name != "") doc.featuresByName.remove(feature.name);
    feature.assignName(name);
    doc.featuresByName.set(name, feature);
  }

  static function validFeatureName(name:String):Bool {
    final bytes = name.utf8Bytes();
    if (bytes.length == 0) return false;
    var numbered = bytes.length > 1 && bytes.get(0) == "f".code;
    for (i in 0...bytes.length) {
      final c = bytes.get(i);
      final lower = c >= "a".code && c <= "z".code;
      final digit = c >= "0".code && c <= "9".code;
      if (!lower && !digit && (i == 0 || (c != ".".code && c != "_".code && c != "-".code))) return false;
      if (i > 0 && !digit) numbered = false;
    }
    return !numbered;
  }

  public static function brokenReferences(doc:Document):Array<TopologyReference> {
    final broken:Array<TopologyReference> = [];
    for (feature in doc.features) {
      for (index in 0...feature.topologyReferenceCount()) {
        final reference = feature.topologyReferenceAt(index);
        if (reference.state == ReferenceState.Ambiguous || reference.state == ReferenceState.Unresolved
          || reference.state == ReferenceState.Deleted) {
          broken.push(reference);
        }
      }
    }
    return broken;
  }

  public static function removeHook(hooks:Array<{id:Int, callback:() -> Void}>, hookId:Int):Bool {
    for (index in 0...hooks.length) {
      if (hooks[index].id == hookId) {
        hooks.splice(index, 1);
        return true;
      }
    }
    return false;
  }

  public static function runBeforeRecomputeHooks(doc:Document):Void {
    var failure:Null<Exception> = null;
    if (doc.beforeRecompute != null) {
      try doc.beforeRecompute() catch (error:Exception) failure = error;
    }
    for (hook in doc.beforeHooks.copy()) {
      try hook.callback() catch (error:Exception) if (failure == null)
        failure = error;
    }
    if (failure != null) throw failure;
  }

  static function runAfterRecomputeHooks(doc:Document):Void {
    var failure:Null<Exception> = null;
    if (doc.afterRecompute != null) {
      try doc.afterRecompute() catch (error:Exception) failure = error;
    }
    for (hook in doc.afterHooks.copy()) {
      try hook.callback() catch (error:Exception) if (failure == null)
        failure = error;
    }
    if (failure != null) throw failure;
  }

  static function stampNames(feature:Feature, result:EvaluationResult, context:EvaluationContext):EvaluationResult {
    final inputs:Array<Shape> = [];
    try {
      for (dependency in feature.dependencyFeatures()) {
        if (dependency.active) inputs.push(context.shape(dependency));
      }
      return result.stamped(Document.tagOf(feature), inputs);
    } catch (error:Exception) {
      result.dispose();
      throw error;
    }
  }

  public static function recomputeCore(doc:Document):Void {
    if (doc.stagedInvalidations != null) throw ParametricError("finish staging before recomputing");
    doc.ensureOpen();
    final started = std.time.Clock.unixTime();
    final context = EvaluationContext(doc);
    var order:Array<Feature>;
    try {
      runBeforeRecomputeHooks(doc);
      context.checkCancelled();
      DocumentParameters.synchronizeExpressions(doc);
      order = topologicalOrder(doc);
    } catch (error:Exception) {
      recordRecomputeMetrics(doc, started, 0, context);
      throw error;
    }
    final stagedFeatures:Array<Feature> = [];
    final stagedResults:Array<EvaluationResult> = [];
    final stagedByFeature:Map<Int, EvaluationResult> = Map();
    final stagedTopologyUpdates:Array<TopologyReferenceUpdate> = [];
    final preparedRemapReport = TopologyRemapReport();
    final retiredFeatureShapes:Array<Shape> = [];
    final retiredOperations:Array<Operation> = [];
    final retiredReferences:Array<Shape> = [];
    final retiredElements:Array<Shape> = [];
    var evaluatedFeatureCount = 0;
    var current:Null<Feature> = null;
    final previousStates:Map<Int, Array<Int>> = Map();
    for (feature in doc.features) {
      final generations:Array<Int> = [];
      for (index in 0...feature.topologyReferenceCount()) {
        final reference = feature.topologyReferenceAt(index);
        generations.push(reference.stateGeneration());
      }
      previousStates.set(feature.id.toInt(), generations);
    }

    try {
      for (feature in order) {
        context.checkCancelled();
        current = feature;
        if (!feature.active || !feature.dirty) continue;

        evaluatedFeatureCount++;
        final checkpoint = doc.checkpoints.get(Document.tagOf(feature));
        if (checkpoint != null) feature.stageCheckpoint(context);
        final result:EvaluationResult = checkpoint != null
          ? EvaluationResult.fromShape(checkpoint.cloneShape())
          : stampNames(feature, feature.evaluate(context), context);
        stagedFeatures.push(feature);
        stagedResults.push(result);
        stagedByFeature.set(feature.id.toInt(), result);
        context.stage(feature, result);
      }
      context.checkCancelled();

      for (feature in stagedFeatures) {
        current = feature;
        final updates = feature.prepareTopologyRemaps(stagedByFeature);
        for (update in updates) {
          stagedTopologyUpdates.push(update);
          preparedRemapReport.add(update.state, update.method);
        }
      }
      for (feature in stagedFeatures) {
        if (feature.shape != null) retiredFeatureShapes.push(feature.shape);
        if (feature.provenance != null) retiredOperations.push(feature.provenance);
      }
      for (update in stagedTopologyUpdates) {
        final previous = update.skipped ? null : update.reference.currentShape();
        if (previous != null) retiredReferences.push(previous);
      }
      for (element in doc.elements) {
        final previous = element.cachedPlacedShape();
        if (previous != null) retiredElements.push(previous);
      }
      for (update in stagedTopologyUpdates) update.reference.validateRemapUpdate(update);
      context.checkCancelled();
    } catch (error:Exception) {
      for (feature in doc.features) feature.discardEvaluation();
      doc.setLastRemapReport(TopologyRemapReport());
      var recomputeError:Null<RecomputeError> = null;
      if (current != null) {
        recomputeError = RecomputeError(current.id, error);
        if (recomputeError.referenceState != null) doc.lastRemapReport.add(recomputeError.referenceState);
      }
      if (recomputeError == null || recomputeError.referenceState == null) {
        for (feature in doc.features) {
          final generations = previousStates.get(feature.id.toInt());
          if (generations != null) doc.lastRemapReport.merge(feature.topologyReferenceReport(generations));
        }
      }
      for (index in 0...stagedResults.length) {
        final reverse = stagedResults.length - index - 1;
        stagedResults[reverse].dispose();
      }
      for (update in stagedTopologyUpdates) {
        try update.dispose() catch (_:Exception) {}
      }
      recordRecomputeMetrics(doc, started, evaluatedFeatureCount, context);
      if ((error is EvaluationCancelled)) throw error;
      if (recomputeError != null) throw recomputeError;
      throw error;
    }

    // Everything that can allocate, resolve topology, or report a model error
    // is prepared. The following section only swaps document-owned references.
    for (index in 0...stagedFeatures.length) stagedFeatures[index].install(stagedResults[index]);
    for (feature in stagedFeatures) feature.commitEvaluation();
    for (update in stagedTopologyUpdates) update.reference.publishRemap(update);
    for (element in doc.elements) element.commitOutput();
    doc.setLastRemapReport(preparedRemapReport);
    for (shape in retiredFeatureShapes) {
      try shape.close() catch (_:Exception) {}
    }
    for (operation in retiredOperations) {
      try operation.close() catch (_:Exception) {}
    }
    for (shape in retiredReferences) {
      try shape.close() catch (_:Exception) {}
    }
    for (shape in retiredElements) {
      try shape.close() catch (_:Exception) {}
    }
    recordRecomputeMetrics(doc, started, evaluatedFeatureCount, context);

    // Publication succeeded. Observer failures are reported to the caller, but cannot
    // roll back or dispose resources that are now owned by committed features.
    runAfterRecomputeHooks(doc);
  }

  static function recordRecomputeMetrics(doc:Document, started:Float, evaluated:Int, context:EvaluationContext):Void {
    doc.recordRecomputeStats(Math.max(0, std.time.Clock.unixTime() - started), evaluated,
      context.sketchSolveSeconds, context.sketchSolveCount, context.sketchProfileSeconds);
  }

  public static function discardCancelledFeatures(doc:Document, start:Int):Void {
    for (index in start...doc.features.length) {
      if (doc.features[index].active) return;
    }
    if (doc.selectedOutput != null && doc.selectedOutput.id.toInt() > start) return;
    for (element in doc.elements) {
      if (element.output != null && element.output.id.toInt() > start) return;
    }
    for (index in 0...start) {
      for (dependency in doc.features[index].dependencies()) {
        if (dependency.toInt()
          > start) {
          return;
        }
      }
    }
    while (doc.features.length > start) {
      final feature = doc.features.pop();
      if (feature == null) throw ParametricError("missing cancelled feature");
      doc.byId.remove(feature.id.toInt());
      feature.close();
    }
    doc.nextId = start + 1;
  }

  public static function invalidateFrom(doc:Document, source:DependencyNode):Void {
    final pending = doc.stagedInvalidations;
    if (pending == null) propagate(doc, [source]);
    else pending.push(source);
  }

  public static function propagate(doc:Document, pending:Array<DependencyNode>):Void {
    if (pending.length == 0) return;
    final index = DependencyIndex(doc);
    final visited = Map<String, Bool>();
    var cursor = 0;
    while (cursor < pending.length) {
      final current = pending[cursor++];
      final currentKey = DependencyIndex.key(current);
      if (visited.exists(currentKey)) continue;
      visited.set(currentKey, true);

      switch (current) {
        case FeatureNode(featureId):
          final feature = doc.featureById(featureId);
          if (feature != null) feature.dirty = true;
        case ElementNode(elementId):
          final element = doc.findElement(ElementId(elementId));
          element?.clearPlacedShape();
        case DefinitionNode(_), ParameterNode(_):
      }

      for (dependent in index.dependents(current)) pending.push(dependent);
    }
  }

  static function topologicalOrder(doc:Document):Array<Feature> {
    final order:Array<Feature> = [];
    final visiting = Map<Int, Bool>();
    final visited = Map<Int, Bool>();
    final limit = doc.rollbackIndex < 0 ? doc.features.length : doc.rollbackIndex + 1;
    for (index in 0...limit) {
      if (doc.features[index].active) visit(doc, doc.features[index], visiting, visited, order);
    }
    return order;
  }

  static function visit(doc:Document,
      feature:Feature,
      visiting:Map<Int, Bool>,
      visited:Map<Int, Bool>,
      order:Array<Feature>):Void {
    final key = feature.id.toInt();
    if (visited.exists(key)) return;
    if (visiting.exists(key)) throw ParametricError("feature dependency cycle detected");

    visiting.set(key, true);
    for (dependency in feature.dependencies()) {
      final dependencyFeature = doc.byId.get(dependency.toInt());
      if (dependencyFeature == null) throw ParametricError("feature dependency is missing");
      if (!dependencyFeature.active) throw ParametricError("active feature depends on an inactive feature");
      visit(doc, dependencyFeature, visiting, visited, order);
    }
    visiting.remove(key);
    visited.set(key, true);
    order.push(feature);
  }
}
