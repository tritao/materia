package cadkit.sheetmetal;

import cadkit.Shape;
import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.TopologyFingerprint;

/** Edge flanges consume persistent wall-side faces and derive their walls and bends on every rebuild. */
class SheetEdgeFlangeFeature extends SheetEdgeFeature {
  public var angle(get, never):Parameter;
  public var length(get, never):Parameter;
  public var radius(get, never):Parameter;
  public var offset(get, never):Parameter;
  public var gap1(get, never):Parameter;
  public var gap2(get, never):Parameter;
  public var extend1(get, never):Parameter;
  public var extend2(get, never):Parameter;
  public final lengthSpec:LengthSpec;
  public final position:FlangePosition;
  public final useMaterialRadius:Bool;
  public final reliefType:ReliefType;
  public final reliefSizing:ReliefSizing;
  public var reliefWidth(get, never):Parameter;
  public var reliefDepth(get, never):Parameter;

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
      selectedFaces:Null<Array<Shape>>,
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
      ?savedFingerprints:Array<TopologyFingerprint>,
      ?savedWallIds:Array<Int>,
      ?savedBendIds:Array<Int>,
      reliefType:ReliefType = None,
      reliefSizing:ReliefSizing = Absolute,
      reliefWidthValue:Float = 0,
      reliefDepthValue:Float = 0,
      ?namedEdges:Array<SheetEdgeFeature.SheetSelectedEdge>) {
    super(source, selectedFaces, savedFingerprints, savedWallIds, savedBendIds, namedEdges);
    this.lengthSpec = lengthSpec;
    this.position = position;
    this.reliefType = reliefType;
    this.reliefSizing = reliefSizing;
    useMaterialRadius = radiusValue == null;
    var reliefKind = reliefSizing == Absolute ? ParameterKind.Length : ParameterKind.Scalar;
    _reliefWidth = new Parameter(this, "sheet.relief.width", reliefWidthValue, -1e300, false, 1e300, reliefKind);
    _reliefDepth = new Parameter(this, "sheet.relief.depth", reliefDepthValue, -1e300, false, 1e300, reliefKind);
    _angle = new Parameter(this, "sheet.angle", angleValue, -1e300, false, 1e300, ParameterKind.Angle);
    _length = new Parameter(this, "sheet.length", lengthValue, 0, false, 1e300, ParameterKind.Length);
    _radius = new Parameter(this,
      "sheet.radius",
      radiusValue == null ? 0 : radiusValue,
      -1e300,
      false,
      1e300,
      ParameterKind.Length);
    _offset = new Parameter(this, "sheet.offset", offsetValue, -1e300, false, 1e300, ParameterKind.Length);
    _gap1 = new Parameter(this, "sheet.gap1", gap1Value, -1e300, false, 1e300, ParameterKind.Length);
    _gap2 = new Parameter(this, "sheet.gap2", gap2Value, -1e300, false, 1e300, ParameterKind.Length);
    _extend1 = new Parameter(this, "sheet.extend1", extend1Value, -1e300, false, 1e300, ParameterKind.Length);
    _extend2 = new Parameter(this, "sheet.extend2", extend2Value, -1e300, false, 1e300, ParameterKind.Length);
  }

  static function requireParameter(value:Null<Parameter>, name:String):Parameter {
    if (value == null) throw "uninitialized parameter: " + name;
    return value;
  }

  function get_angle():Parameter return requireParameter(_angle, "sheet.angle");
  function get_length():Parameter return requireParameter(_length, "sheet.length");
  function get_radius():Parameter return requireParameter(_radius, "sheet.radius");
  function get_offset():Parameter return requireParameter(_offset, "sheet.offset");
  function get_gap1():Parameter return requireParameter(_gap1, "sheet.gap1");
  function get_gap2():Parameter return requireParameter(_gap2, "sheet.gap2");
  function get_extend1():Parameter return requireParameter(_extend1, "sheet.extend1");
  function get_extend2():Parameter return requireParameter(_extend2, "sheet.extend2");
  function get_reliefWidth():Parameter return requireParameter(_reliefWidth, "sheet.relief.width");
  function get_reliefDepth():Parameter return requireParameter(_reliefDepth, "sheet.relief.depth");

  override public function serializationType():String {
    return "sheet-edge-flange";
  }
  override public function buildSheet(context:EvaluationContext):Sheet {
    var graph = source.sheetForEvaluation(context);
    var selected = selectedEdges(context, graph);
    var walls = wallIds();
    var bends = bendIds();
    var bendRadius = useMaterialRadius ? graph.material.defaultRadius(angle.value) : radius.value;
    var scale = reliefSizing == ThicknessRatio ? graph.thickness() : 1.0;
    for (slot in 0...selected.length) {
      var selection = selected[slot];
      var attachment = SheetEdgeFeature.attachment(graph, selection);
      graph = SheetFlange.add(graph,
        selection.wall,
        attachment,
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
        walls[slot],
        bends[slot],
        reliefType,
        reliefWidth.value * scale,
        reliefDepth.value * scale);
    }
    return graph;
  }
}
