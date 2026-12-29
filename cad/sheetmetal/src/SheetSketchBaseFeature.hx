package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.features.ProfileFeature;
import materia.cad.parametric.features.SketchFeature;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Base sheet derived from a primitive `SketchFeature` (including cutouts) or `ProfileFeature`. */
class SheetSketchBaseFeature extends SheetFeature implements SheetGraphEvaluator {
  public var thickness:Parameter {
    get {
      final value = _thickness;
      if (value == null) throw "uninitialized parameter: sheet.thickness";
      return value;
    }
  }
  final authoredStock:SheetMaterial;
  var rootWall:Int;
  private var _thickness:Null<Parameter> = null;

  public function new(public final source:Feature, stock:SheetMaterial, public final side:SheetSide = A) {
    super(SheetIdentityLedger());
    if (!(source is SketchFeature || source is ProfileFeature)) {
      throw SheetDiagnosis("sheet.invalid-base-source",
        "SheetSketchBaseFeature requires a SketchFeature or ProfileFeature source");
    }
    rootWall = 0;
    authoredStock = stock;
    _thickness = Parameter(this, "sheet.thickness", stock.thickness, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }

  public function stock():SheetMaterial return authoredStock.withThickness(thickness.value);

  override public function onAttached():Void {
    final owner = "feature:" + id.toInt();
    rootWall = identityLedger().reserveWalls(owner, 1)[0];
  }

  public function wallId():Int return rootWall;

  override public function serializationType():String return "sheet-sketch-base";

  override public function dependencies():Array<FeatureId> return [source.id];

  override public function dependencyFeatures():ReadonlyArray<Feature> return [source];

  public function buildSheet(context:EvaluationContext):Sheet {
    if (source is SketchFeature) {
      final sf:SketchFeature = source;
      final plane = side == SheetSide.A ? sf.plane : sf.plane.offset(thickness.value);
      final graph = Sheet(stock(), plane.location());
      graph.addWall(rootWall, SheetProfile.fromPrimitive(sf.resolvedPrimitive(), sf.cutoutSpecs, sf.plane, sf.plane));
      return graph;
    }
    if (source is ProfileFeature) {
      final pf:ProfileFeature = source;
      final plane = side == SheetSide.A ? pf.plane : pf.plane.offset(thickness.value);
      final graph = Sheet(stock(), plane.location());
      graph.addWall(rootWall, SheetProfile.fromProfileFeature(pf, pf.plane));
      return graph;
    }
    throw SheetDiagnosis("sheet.invalid-base-source",
      "SheetSketchBaseFeature requires a SketchFeature or ProfileFeature source");
  }
}
