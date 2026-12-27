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
  public final sha256:String;

  public function new(public final library:String, sha256:String, public final solids:Int = 0) {
    super();
    if (library == null || library == "") throw ParametricError("a pinned asset needs a library");
    if (sha256 == null || sha256.byteLength() != 64) throw ParametricError("a pinned asset needs a SHA-256 digest");
    if (solids < 0) throw ParametricError("a pinned asset keeps a non-negative number of solids");
    this.sha256 = sha256.toLowerCase();
  }

  override public function serializationType():String return "pinned-asset";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final whole = PinnedAssets.shape(library, sha256);
    if (solids == 0) return EvaluationResult.fromShape(whole);
    defer whole.close();
    final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
    if (count < solids)
      throw ParametricError('pinned asset $sha256 has $count solids, fewer than the $solids it keeps');
    final kept:Array<cadkit.modeling.Part> = [];
    defer {
      for (part in kept) part.close();
    }
    for (i in 0...solids) kept.push(cadkit.modeling.Part(whole.subshape(CadKit.ShapeKind.Solid, i)));
    final fused = cadkit.modeling.Part.fuseAll(kept);
    return EvaluationResult.fromShape(fused.shape);
  }
}
