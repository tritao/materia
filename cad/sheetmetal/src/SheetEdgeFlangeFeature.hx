package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.sheetmetal.SheetFlange.FlangeOptions;

/** Edge flanges consume graph edge references and derive their walls and bends on every rebuild. */
class SheetEdgeFlangeFeature extends SheetEdgeFeature implements SheetGraphEvaluator {
  public var angle:Parameter {
    get return requireParameter(_angle, "sheet.angle");
  }
  public var length:Parameter {
    get return requireParameter(_length, "sheet.length");
  }
  public var radius:Parameter {
    get return requireParameter(_radius, "sheet.radius");
  }
  public var offset:Parameter {
    get return requireParameter(_offset, "sheet.offset");
  }
  public var gap1:Parameter {
    get return requireParameter(_gap1, "sheet.gap1");
  }
  public var gap2:Parameter {
    get return requireParameter(_gap2, "sheet.gap2");
  }
  public var extend1:Parameter {
    get return requireParameter(_extend1, "sheet.extend1");
  }
  public var extend2:Parameter {
    get return requireParameter(_extend2, "sheet.extend2");
  }
  public final useMaterialRadius:Bool;
  public final lengthSpec:LengthSpec;
  public final position:FlangePosition;
  public final reliefType:ReliefType;
  public final reliefSizing:ReliefSizing;
  public var reliefWidth:Parameter {
    get return requireParameter(_reliefWidth, "sheet.relief.width");
  }
  public var reliefDepth:Parameter {
    get return requireParameter(_reliefDepth, "sheet.relief.depth");
  }

  private var _angle:Null<Parameter> = null;
  private var _length:Null<Parameter> = null;
  private var _radius:Null<Parameter> = null;
  private var _offset:Null<Parameter> = null;
  private var _gap1:Null<Parameter> = null;
  private var _gap2:Null<Parameter> = null;
  private var _extend1:Null<Parameter> = null;
  private var _extend2:Null<Parameter> = null;
  private var _reliefWidth:Null<Parameter> = null;
  private var _reliefDepth:Null<Parameter> = null;

  public function new(source:SheetFeature,
      edges:Array<SheetEdgeReference>,
      lengthValue:Float,
      angleValue:Float,
      ?radiusValue:Float,
      ?options:FlangeOptions) {
    final lengthSpec = options?.lengthSpec ?? Leg;
    final position = options?.position ?? BendOutside;
    final offsetValue = options?.offset ?? 0.0;
    final gap1Value = options?.gap1 ?? 0.0;
    final gap2Value = options?.gap2 ?? 0.0;
    final extend1Value = options?.extend1 ?? 0.0;
    final extend2Value = options?.extend2 ?? 0.0;
    final reliefType = options?.reliefType ?? None;
    final reliefSizing = options?.reliefSizing ?? Absolute;
    final reliefWidthValue = options?.reliefWidth ?? 0.0;
    final reliefDepthValue = options?.reliefDepth ?? 0.0;
    super(source, edges, options?.savedWallIds, options?.savedBendIds);
    this.lengthSpec = lengthSpec;
    this.position = position;
    this.reliefType = reliefType;
    this.reliefSizing = reliefSizing;
    useMaterialRadius = radiusValue == null;
    final reliefKind = reliefSizing == Absolute ? ParameterKind.Length : ParameterKind.Scalar;
    _reliefWidth = Parameter(this, "sheet.relief.width", reliefWidthValue, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, reliefKind);
    _reliefDepth = Parameter(this, "sheet.relief.depth", reliefDepthValue, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, reliefKind);
    _angle = Parameter(this, "sheet.angle", angleValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
    _length = Parameter(this, "sheet.length", lengthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    _radius = Parameter(this,
      "sheet.radius",
      radiusValue ?? 0,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _offset = Parameter(this, "sheet.offset", offsetValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _gap1 = Parameter(this, "sheet.gap1", gap1Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _gap2 = Parameter(this, "sheet.gap2", gap2Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _extend1 = Parameter(this, "sheet.extend1", extend1Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _extend2 = Parameter(this, "sheet.extend2", extend2Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }

  static function requireParameter(value:Null<Parameter>, name:String):Parameter {
    if (value == null) throw "uninitialized parameter: " + name;
    return value;
  }

  override public function serializationType():String {
    return "sheet-edge-flange";
  }
  public function buildSheet(context:EvaluationContext):Sheet {
    var graph = source.sheetForEvaluation(context);
    final selected = edges();
    final walls = wallIds();
    final bends = bendIds();
    final bendRadius = useMaterialRadius ? graph.material.defaultRadius(angle.value) : radius.value;
    final scale = reliefSizing == ThicknessRatio ? graph.thickness() : 1.0;
    for (slot in 0...selected.length) {
      final selection = selected[slot];
      final attachment = selection.resolve(graph);
      graph = SheetFlange.add(graph,
        {
          wall: selection.wall,
          edge: attachment,
          wallId: walls[slot],
          bendId: bends[slot]
        },
        length.value,
        angle.value,
        bendRadius,
        {
          lengthSpec: lengthSpec,
          position: position,
          offset: offset.value,
          gap1: gap1.value,
          gap2: gap2.value,
          extend1: extend1.value,
          extend2: extend2.value,
          reliefType: reliefType,
          reliefWidth: reliefWidth.value * scale,
          reliefDepth: reliefDepth.value * scale
        });
    }
    return graph;
  }
}
