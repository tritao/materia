package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;

/** Hem features derive the circular bend and straight return from typed authored dimensions. */
class SheetHemFeature extends SheetEdgeFeature implements SheetGraphEvaluator {
  public final type:HemType;
  public var length:Parameter {
    get {
      final value = _length;
      if (value == null) throw "uninitialized parameter: sheet.hem.length";
      return value;
    }
  }
  public final gap:Null<Parameter>;
  public final radius:Null<Parameter>;
  private var _length:Null<Parameter> = null;
  public function new(source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      spec:HemSpec,
      lengthValue:Float,
      public final side:SheetSide = A,
      ?savedWallIds:Array<Int>,
      ?savedBendIds:Array<Int>) {
    super(source, edges, savedWallIds, savedBendIds);
    type = switch (spec) {
      case Closed: HemType.Closed;
      case Open(_): HemType.Open;
      case Teardrop(_, _): HemType.Teardrop;
    };
    _length = Parameter(this, "sheet.hem.length", lengthValue, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    gap = switch (spec) {
      case Closed:
        null;
      case Open(value) | Teardrop(value, _):
        Parameter(this, "sheet.hem.gap", value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
          ParameterKind.Length);
    };
    radius = switch (spec) {
      case Closed | Open(_):
        null;
      case Teardrop(_, bulb):
        bulb == null ? null : Parameter(this,
          "sheet.hem.radius",
          bulb,
          Math.NEGATIVE_INFINITY,
          false,
          Math.POSITIVE_INFINITY,
          ParameterKind.Length);
    };
    setEvaluator(this);
  }
  public function gapValue():Float {
    final value = gap;
    return value?.value ?? 0;
  }
  public function radiusValue():Null<Float> {
    final value = radius;
    return value?.value;
  }
  public function authoredSpec():HemSpec {
    return switch (type) {
      case Closed:
        HemSpec.Closed;
      case Open:
        HemSpec.Open(gapValue());
      case Teardrop:
        HemSpec.Teardrop(gapValue(), radiusValue());
    };
  }
  override public function serializationType():String {
    return "sheet-hem";
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    var graph = source.sheetForEvaluation(context);
    final selected = edges();
    final walls = wallIds();
    final bends = bendIds();
    for (i in 0...selected.length) {
      final edge = selected[i];
      graph = SheetHem.add(graph,
        {
          wall: edge.wall,
          edge: edge.resolve(graph),
          wallId: walls[i],
          bendId: bends[i]
        },
        type,
        length.value,
        gapValue(),
        side,
        radiusValue());
    }
    return graph;
  }
}
