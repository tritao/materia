package cadkit.sheetmetal;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;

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
  public final lengthSpec:LengthSpec;
  public final position:FlangePosition;
  public final useMaterialRadius:Bool;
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
      lengthSpec:LengthSpec = Leg,
      position:FlangePosition = BendOutside,
      offsetValue:Float = 0,
      gap1Value:Float = 0,
      gap2Value:Float = 0,
      extend1Value:Float = 0,
      extend2Value:Float = 0,
      ?savedWallIds:Array<Int>,
      ?savedBendIds:Array<Int>,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidthValue:Float = 0,
      reliefDepthValue:Float = 0) {
    super(source, edges, savedWallIds, savedBendIds);
    this.lengthSpec = lengthSpec;
    this.position = position;
    this.reliefType = reliefType;
    this.reliefSizing = reliefSizing;
    useMaterialRadius = radiusValue == null;
    var reliefKind = reliefSizing == Absolute ? ParameterKind.Length : ParameterKind.Scalar;
    _reliefWidth = new Parameter(this, "sheet.relief.width", reliefWidthValue, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, reliefKind);
    _reliefDepth = new Parameter(this, "sheet.relief.depth", reliefDepthValue, Math.NEGATIVE_INFINITY, false,
      Math.POSITIVE_INFINITY, reliefKind);
    _angle = new Parameter(this, "sheet.angle", angleValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
    _length = new Parameter(this, "sheet.length", lengthValue, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    _radius = new Parameter(this,
      "sheet.radius",
      radiusValue ?? 0,
      Math.NEGATIVE_INFINITY,
      false,
      Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _offset = new Parameter(this, "sheet.offset", offsetValue, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _gap1 = new Parameter(this, "sheet.gap1", gap1Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _gap2 = new Parameter(this, "sheet.gap2", gap2Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _extend1 = new Parameter(this, "sheet.extend1", extend1Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    _extend2 = new Parameter(this, "sheet.extend2", extend2Value, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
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
    var selected = edges();
    var walls = wallIds();
    var bends = bendIds();
    var bendRadius = useMaterialRadius ? graph.material.defaultRadius(angle.value) : radius.value;
    var scale = reliefSizing == ThicknessRatio ? graph.thickness() : 1.0;
    for (slot in 0...selected.length) {
      var selection = selected[slot];
      var attachment = selection.resolve(graph);
      graph = SheetFlange.add(graph,
        selection.wall,
        attachment,
        walls[slot],
        bends[slot],
        length.value,
        angle.value,
        bendRadius,
        lengthSpec,
        position,
        offset.value,
        gap1.value,
        gap2.value,
        extend1.value,
        extend2.value,
        reliefType,
        reliefWidth.value * scale,
        reliefDepth.value * scale);
    }
    return graph;
  }
}
