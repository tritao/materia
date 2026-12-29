package materia.cad.parametric.features;

import materia.cad.parametric.AssetStore;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParametricError;

/**
 * A supplier's model, named by its library and the SHA-256 of its file (resolved via the
 * document's explicit `AssetStore`), so a document carries the reference and never the model.
 * With `solids`, only the first that many solids of the file, fused: a model whose file also holds
 * loose parts beside the unit.
 */
class PinnedAssetFeature extends Feature {
  public final sha256:String;

  public function new(public final library:String, sha256:String, public final solids:Int = 0,
      public final assetStore:Null<AssetStore> = null) {
    super();
    if (library == null || library == "") throw ParametricError("a pinned asset needs a library");
    if (sha256 == null || sha256.byteLength() != 64) throw ParametricError("a pinned asset needs a SHA-256 digest");
    if (solids < 0) throw ParametricError("a pinned asset keeps a non-negative number of solids");
    this.sha256 = sha256.toLowerCase();
  }

  override public function serializationType():String return "pinned-asset";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final store = assetStore ?? context.owner().assetStore;
    if (store == null) {
      throw ParametricError('no AssetStore configured for pinned asset "$library" ($sha256)');
    }
    final whole = switch store.loadShape(library, sha256, "step") {
      case Ok(shape): shape;
      case Err(reason): throw ParametricError(reason);
    };
    if (solids == 0) return EvaluationResult.fromShape(whole);
    defer whole.close();
    final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
    if (count < solids)
      throw ParametricError('pinned asset $sha256 has $count solids, fewer than the $solids it keeps');
    final kept:Array<materia.cad.modeling.Part> = [];
    defer {
      for (part in kept) part.close();
    }
    for (i in 0...solids) kept.push(materia.cad.modeling.Part(whole.subshape(CadKit.ShapeKind.Solid, i)));
    final fused = materia.cad.modeling.Part.fuseAll(kept);
    return EvaluationResult.fromShape(fused.shape);
  }
}
