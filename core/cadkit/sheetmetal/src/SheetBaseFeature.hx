package cadkit.sheetmetal;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.Parameter;
import cadkit.parametric.ParameterKind;
import cadkit.parametric.features.ConstrainedSketchFeature;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Base sheet from one validated constrained-sketch region; the sketch can describe either sheet surface. */
class SheetBaseFeature extends SheetFeature implements SheetGraphEvaluator {
  public final source:ConstrainedSketchFeature;
  public var thickness:Parameter {
    get {
      var value = _thickness;
      if (value == null) throw "uninitialized parameter: sheet.thickness";
      return value;
    }
  }
  public final side:SheetSide;
  /** Authored stock; its thickness is the `sheet.thickness` parameter below. */
  final authoredStock:SheetMaterial;
  var rootWall:Int;
  final restoreWall:Bool;
  private var _thickness:Null<Parameter> = null;

  /** A new chain starts its own ledger; a decoded one passes its saved ledger and root wall identity. */
  public function new(source:ConstrainedSketchFeature,
      stock:SheetMaterial,
      side:SheetSide = A,
      ?identities:SheetIdentityLedger,
      ?savedWall:Int) {
    super(identities ?? new SheetIdentityLedger());
    if ((identities == null) != (savedWall == null)) {
      throw new SheetDiagnosis("sheet.invalid-identity-ledger",
        "A saved sheet ledger and its root wall identity restore together");
    }
    restoreWall = savedWall != null;
    rootWall = savedWall ?? 0;
    this.source = source;
    this.side = side;
    authoredStock = stock;
    _thickness = new Parameter(this, "sheet.thickness", stock.thickness, 0, false, Math.POSITIVE_INFINITY,
      ParameterKind.Length);
    setEvaluator(this);
  }

  public function stock():SheetMaterial {
    return authoredStock.withThickness(thickness.value);
  }

  override public function onAttached():Void {
    var owner = "feature:" + id.toInt();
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
    var geometry = source.profileForEvaluation(context);
    var regions = geometry.regions();
    if (regions.length != 1) {
      throw new SheetDiagnosis("sheet.base-region-count",
        "A sheet base requires one connected region, got " + regions.length,
        ["feature:" + source.id.toInt()]);
    }
    var plane = side == SheetSide.A ? geometry.plane : geometry.plane.offset(thickness.value);
    var graph = new Sheet(stock(), plane.location());
    graph.addWall(rootWall, SheetProfile.region(regions[0], geometry.plane, geometry.plane));
    return graph;
  }
}
