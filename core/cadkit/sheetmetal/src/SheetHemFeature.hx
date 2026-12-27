package cadkit.sheetmetal;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;

/** Hem features derive the circular bend and straight return from typed authored dimensions. */
class SheetHemFeature extends SheetEdgeFeature implements SheetGraphEvaluator {
  public final type:HemType;
  public final side:SheetSide;
  public var length:Parameter {
    get {
      var value = _length;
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
      side:SheetSide = A,
      ?savedWallIds:Array<Int>,
      ?savedBendIds:Array<Int>) {
    super(source, edges, savedWallIds, savedBendIds);
    this.side = side;
    type = switch (spec) {
      case Closed: HemType.Closed;
      case Open(_): HemType.Open;
      case Teardrop(_, _): HemType.Teardrop;
    };
    _length = new Parameter(this, "sheet.hem.length", lengthValue, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    gap = switch (spec) {
      case Closed:
        null;
      case Open(value) | Teardrop(value, _):
        new Parameter(this, "sheet.hem.gap", value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
          ParameterKind.Length);
    };
    radius = switch (spec) {
      case Closed | Open(_):
        null;
      case Teardrop(_, bulb):
        bulb == null ? null : new Parameter(this,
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
    var value = gap;
    return value?.value ?? 0;
  }
  public function radiusValue():Null<Float> {
    var value = radius;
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
    var selected = edges();
    var walls = wallIds();
    var bends = bendIds();
    for (i in 0...selected.length) {
      var edge = selected[i];
      graph = SheetHem.add(graph,
        edge.wall,
        edge.resolve(graph),
        walls[i],
        bends[i],
        type,
        length.value,
        gapValue(),
        side,
        radiusValue());
    }
    return graph;
  }
}
