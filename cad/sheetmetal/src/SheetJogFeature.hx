package materia.cad.sheetmetal;

import materia.cad.ir.PartFeatureSemantics;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.ParametricError;
import std.collections.ReadonlyArray;

/** Parameters for creating a Z-stepped double-bend `SheetJogFeature`. */
typedef SheetJogSpec = {
  offset:Float,
  height:Float,
  angle:Float,
  ?radius:Float,
  ?side:SheetSide,
  ?bendDeduction:Float
}

/** Z-stepped double-bend jog feature evaluated cleanly during recompute with exact riser kinematics. */
class SheetJogFeature extends SheetFeature implements SheetGraphEvaluator {
  public var offset:Parameter {
    get return requireParameter(_offset, "sheet.jog.offset");
  }
  public var height:Parameter {
    get return requireParameter(_height, "sheet.jog.height");
  }
  public var angle:Parameter {
    get return requireParameter(_angle, "sheet.jog.angle");
  }
  public var radius:Parameter {
    get return requireParameter(_radius, "sheet.jog.radius");
  }
  public final side:SheetSide;
  public final useMaterialRadius:Bool;
  public final bendDeduction:Null<Float>;
  public final wallIds:Array<Int>;
  public final bendIds:Array<Int>;
  private var _offset:Null<Parameter> = null;
  private var _height:Null<Parameter> = null;
  private var _angle:Null<Parameter> = null;
  private var _radius:Null<Parameter> = null;

  public function new(public final source:SheetFeature,
      public final edge:SheetEdgeReference,
      spec:SheetJogSpec) {
    super(source.identityLedger());
    final owner = "sheet-jog-" + id.toInt();
    wallIds = source.identityLedger().reserveWalls(owner, 2);
    bendIds = source.identityLedger().reserveBends(owner, 2);
    side = spec.side ?? SheetSide.A;
    useMaterialRadius = spec.radius == null;
    this.bendDeduction = spec.bendDeduction;
    _offset = Parameter(this, "sheet.jog.offset", spec.offset, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    _height = Parameter(this, "sheet.jog.height", spec.height, 0, false, Math.POSITIVE_INFINITY, ParameterKind.Length);
    _angle = Parameter(this, "sheet.jog.angle", spec.angle, Math.NEGATIVE_INFINITY, false, Math.POSITIVE_INFINITY,
      ParameterKind.Angle);
    _radius = Parameter(this, "sheet.jog.radius", spec.radius ?? 0.0, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }

  static function requireParameter(value:Null<Parameter>, name:String):Parameter {
    if (value == null) throw "uninitialized parameter: " + name;
    return value;
  }

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  override public function serializationType():String return "sheet-jog";

  public function buildSheet(context:EvaluationContext):Sheet {
    final graph = source.sheetForEvaluation(context);
    final thickness = graph.thickness();
    final innerRadius = useMaterialRadius ? graph.material.defaultRadius(angle.value) : radius.value;
    final kFactor = graph.material.kFactors?.at(innerRadius / thickness) ?? 0.44;
    final jog = switch PartFeatureSemantics.computeSheetJogGeometry(offset.value, angle.value, innerRadius, thickness,
      kFactor, bendDeduction) {
        case Ok(j): j;
        case Err(reason): throw ParametricError('sheetJog: $reason');
      };
    final sign = side == SheetSide.B ? -1.0 : 1.0;
    final firstEdge = edge.resolve(graph);
    final mid = SheetFlange.add(graph, {
      wall: edge.wall,
      edge: firstEdge,
      wallId: wallIds[0],
      bendId: bendIds[0]
    }, jog.riserLeg, sign * jog.angleRad, innerRadius, {
      lengthSpec: LengthSpec.Leg,
      position: FlangePosition.BendOutside,
      reliefType: ReliefType.None
    });
    final riserEdge = SheetEdgeReference(wallIds[0], "flange:tip").resolve(mid);
    return SheetFlange.add(mid, {
      wall: wallIds[0],
      edge: riserEdge,
      wallId: wallIds[1],
      bendId: bendIds[1]
    }, height.value, -sign * jog.angleRad, innerRadius, {
      lengthSpec: LengthSpec.Leg,
      position: FlangePosition.BendOutside,
      reliefType: ReliefType.None
    });
  }
}
