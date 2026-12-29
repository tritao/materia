package materia.cad.parametric.features;

import CadKit;
import materia.cad.Edge;
import materia.cad.Operation;
import materia.cad.Shape;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import materia.cad.parametric.SelectionRecipe;
import materia.cad.parametric.TopologyFingerprint;
import materia.cad.parametric.TopologyReference;
import std.collections.ReadonlyArray;

/** Applies a symmetric chamfer to a source solid or its selected edges. */
class ChamferFeature extends Feature {
  public final distance:Parameter;
  public final selection:Null<SelectionRecipe>;
  public final edgeReferences:Array<TopologyReference>;

  private var pendingEdges:Null<Array<Shape>>;
  private var pendingFingerprints:Null<Array<TopologyFingerprint>>;

  public function new(public final source:Feature,
      distanceValue:Float,
      ?selectedEdges:Array<Edge>,
      ?savedFingerprints:Array<TopologyFingerprint>,
      ?selection:SelectionRecipe) {
    super();
    if (selection != null && (selectedEdges != null || savedFingerprints != null || selection.kind
      != "edge")) {
      throw ParametricError("finishing requires either edge references or an edge selection recipe");
    }
    this.selection = selection;
    if (selectedEdges != null
      && savedFingerprints != null) {
      throw ParametricError("chamfer selection cannot be both live and serialized");
    }
    if (selectedEdges != null
      && selectedEdges.length == 0) {
      throw ParametricError("chamfer selection must not be empty");
    }
    if (savedFingerprints != null
      && savedFingerprints.length == 0) {
      throw ParametricError("chamfer selection must not be empty");
    }
    edgeReferences = [];
    pendingEdges = null;
    distance = Parameter(this, "chamfer.distance", distanceValue, 0.0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    if (selectedEdges != null) {
      final clonedEdges:Array<Shape> = [];
      try {
        for (edge in selectedEdges) {
          if (edge == null) throw ParametricError("chamfer selection contains a null edge");
          final topology = edge.cloneShape();
          if (topology.kind() != CadKit.ShapeKind.Edge) {
            topology.close();
            throw ParametricError("chamfer selection contains a non-edge shape");
          }
          clonedEdges.push(topology);
        }
      } catch (error:Exception) {
        for (topology in clonedEdges) topology.close();
        throw error;
      }
      pendingEdges = clonedEdges;
    }
    pendingFingerprints = savedFingerprints;
  }

  override public function onAttached():Void {
    if (pendingEdges != null) {
      for (topology in pendingEdges) edgeReferences.push(TopologyReference.fromShape(this, topology, source));
      pendingEdges = null;
    } else if (pendingFingerprints != null) {
      for (fingerprint in pendingFingerprints) {
        edgeReferences.push(TopologyReference.fromFingerprint(this,
          CadKit.ShapeKind.Edge,
          fingerprint,
          source));
      }
      pendingFingerprints = null;
    }
  }

  override public function serializationType():String {
    return "chamfer";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    final sourceShape = context.shape(source);
    var operation:Operation;
    if (selection != null) {
      final shapes = selection.resolve(sourceShape);
      final edges:Array<Edge> = [];
      for (shape in shapes) edges.push(Edge(shape));
      defer {
        for (edge in edges) edge.close();
      }
      operation = sourceShape.chamferEdgesOperation(edges, distance.value);
    } else if (edgeReferences.length == 0) {
      operation = sourceShape.chamferOperation(distance.value);
    } else {
      final selected:Array<Edge> = [];
      defer {
        for (edge in selected) edge.close();
      }
      for (reference in edgeReferences) selected.push(Edge(reference.resolveFor(sourceShape)));
      operation = sourceShape.chamferEdgesOperation(selected, distance.value);
    }
    return EvaluationResult.fromOperation(operation);
  }

  override public function onClose():Void {
    if (pendingEdges != null) {
      for (topology in pendingEdges) topology.close();
      pendingEdges = null;
    }
  }
}
