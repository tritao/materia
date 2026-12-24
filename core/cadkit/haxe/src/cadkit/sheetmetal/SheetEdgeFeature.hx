package cadkit.sheetmetal;

import cadkit.parametric.Feature;
import cadkit.parametric.FeatureId;
import cadkit.parametric.ParametricError;
import materialkit.sheetmetal.SheetDiagnosis;
import std.collections.ReadonlyArray;

/** Wall-side selections by graph identity and authored output identities, shared by flange and hem features. */
class SheetEdgeFeature extends SheetFeature {
  public final source:SheetFeature;
  final edgeData:Array<SheetEdgeReference>;
  var outputWallIds:Array<Int>;
  var outputBendIds:Array<Int>;
  final restoreIdentities:Bool;

  function new(source:SheetFeature, edges:Array<SheetEdgeReference>,
      ?savedWallIds:Array<Int>, ?savedBendIds:Array<Int>) {
    super(source.identityLedger());
    if (edges == null || edges.length == 0)
      throw new ParametricError("sheet edge selection must not be empty");
    if ((savedWallIds == null) != (savedBendIds == null))
      throw new ParametricError("saved sheet edge identities must cover every selected edge");
    if (savedWallIds != null && savedWallIds.length != edges.length)
      throw new ParametricError("saved sheet edge wall identities must cover every selected edge");
    if (savedBendIds != null && savedBendIds.length != edges.length)
      throw new ParametricError("saved sheet edge bend identities must cover every selected edge");
    var seen:Map<String, Bool> = new Map();
    for (edge in edges) {
      if (seen.exists(edge.key()))
        throw new SheetDiagnosis("sheet.duplicate-edge-selection",
          "Sheet edge feature selects one edge more than once", [edge.key()]);
      seen.set(edge.key(), true);
    }
    restoreIdentities = savedWallIds != null;
    outputWallIds = savedWallIds == null ? [] : savedWallIds.copy();
    outputBendIds = savedBendIds == null ? [] : savedBendIds.copy();
    this.source = source;
    edgeData = edges.copy();
  }

  override public function onAttached():Void {
    var identities = identityLedger();
    var owner = "feature:" + id.toInt();
    if (restoreIdentities) {
      identities.claimWalls(owner, outputWallIds);
      identities.claimBends(owner, outputBendIds);
    } else {
      outputWallIds = identities.reserveWalls(owner, edgeData.length);
      outputBendIds = identities.reserveBends(owner, edgeData.length);
    }
  }

  public function wallIds():ReadonlyArray<Int> {
    return outputWallIds;
  }

  public function bendIds():ReadonlyArray<Int> {
    return outputBendIds;
  }

  public function edges():ReadonlyArray<SheetEdgeReference> {
    return edgeData;
  }

  override public function dependencies():Array<FeatureId> {
    return [source.id];
  }

  override public function dependencyFeatures():ReadonlyArray<Feature> {
    return [source];
  }
}

/** Selection roles survive graph edits independently of a contour's current indices. */
struct SheetSelectedEdge {
  public final wall:Int;
  public final identity:String;
}
