package cadkit.parametric.features;

import cadkit.parametric.EvaluationContext;
import cadkit.parametric.EvaluationResult;
import cadkit.parametric.Feature;
import cadkit.parametric.ParametricError;
import cadkit.parametric.PinnedAssets;

/**
 * A supplier's model, named by its library and the SHA-256 of its file (`PinnedAssets` finds and checks the file), so a
 * document carries the reference and never the model. With `solids`, only the first that many solids of the file, fused:
 * a model whose file also holds loose parts beside the unit.
 */
class PinnedAssetFeature extends Feature {
  public final library:String;
  public final sha256:String;
  public final solids:Int;

  public function new(library:String, sha256:String, solids:Int = 0) {
    super();
    if (library == null || library == "") throw new ParametricError("a pinned asset needs a library");
    if (sha256 == null || sha256.length != 64) throw new ParametricError("a pinned asset needs a SHA-256 digest");
    if (solids < 0) throw new ParametricError("a pinned asset keeps a non-negative number of solids");
    this.library = library;
    this.sha256 = sha256.toLowerCase();
    this.solids = solids;
  }

  override public function serializationType():String return "pinned-asset";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    var whole = PinnedAssets.shape(library, sha256);
    if (solids == 0) return EvaluationResult.fromShape(whole);
    try {
      var count = whole.subshapeCount(CadKit.ShapeKind.Solid);
      if (count < solids)
        throw new ParametricError('pinned asset $sha256 has $count solids, fewer than the $solids it keeps');
      var kept = [for (i in 0...solids) new cadkit.modeling.Part(whole.subshape(CadKit.ShapeKind.Solid, i))];
      var fused = cadkit.modeling.Part.fuseAll(kept);
      for (part in kept) part.close();
      whole.close();
      return EvaluationResult.fromShape(fused.shape);
    } catch (error:Exception) {
      whole.close();
      throw error;
    }
  }
}
