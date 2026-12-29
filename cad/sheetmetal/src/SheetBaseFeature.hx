package materia.cad.sheetmetal;

import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.Feature;
import materia.cad.parametric.FeatureId;
import materia.cad.parametric.Parameter;
import materia.cad.parametric.ParameterKind;
import materia.cad.parametric.features.ConstrainedSketchFeature;
import materia.material.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Base sheet from one validated constrained-sketch region; the sketch can describe either sheet surface. */
class SheetBaseFeature extends SheetFeature implements SheetGraphEvaluator {
  public var thickness:Parameter {
    get {
      final value = _thickness;
      if (value == null) throw "uninitialized parameter: sheet.thickness";
      return value;
    }
  }
  /** Authored stock; its thickness is the `sheet.thickness` parameter below. */
  final authoredStock:SheetMaterial;
  var rootWall:Int;
  final restoreWall:Bool;
  private var _thickness:Null<Parameter> = null;

  /** A new chain starts its own ledger; a decoded one passes its saved ledger and root wall identity. */
  public function new(public final source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      public final side:SheetSide = A,
      ?identities:SheetIdentityLedger,
      ?savedWall:Int) {
    super(identities ?? SheetIdentityLedger());
    if ((identities == null) != (savedWall == null)) {
      throw SheetDiagnosis("sheet.invalid-identity-ledger",
        "A saved sheet ledger and its root wall identity restore together");
    }
    restoreWall = savedWall != null;
    rootWall = savedWall ?? 0;
    authoredStock = stock;
    _thickness = Parameter(this, "sheet.thickness", stock.thickness, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }

  public function stock():SheetMaterial {
    return authoredStock.withThickness(thickness.value);
  }

  override public function onAttached():Void {
    final owner = "feature:" + id.toInt();
    if (restoreWall) identityLedger().claimWalls(owner, [rootWall]);
    else rootWall = identityLedger().reserveWalls(owner, 1)[0];
  }

  public function wallId():Int {
    return rootWall;
  }

  override public function serializationType():String {
    return "sheet-base";
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }

  public function buildSheet(context:EvaluationContext):Sheet {
    final geometry = source.profileForEvaluation(context);
    final regions = geometry.regions();
    if (regions.length != 1) {
      throw SheetDiagnosis("sheet.base-region-count",
        "A sheet base requires one connected region, got " + regions.length,
        ["feature:" + source.id.toInt()]);
    }
    final plane = side == SheetSide.A ? geometry.plane : geometry.plane.offset(thickness.value);
    final graph = Sheet(stock(), plane.location());
    graph.addWall(rootWall, SheetProfile.region(regions[0], geometry.plane, geometry.plane));
    return graph;
  }
}
