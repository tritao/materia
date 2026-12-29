package materia.cad.parametric.features;

import materia.cad.Geometry;
import materia.cad.Shape;
import materia.cad.ir.PartFeatureSemantics;
import materia.cad.modeling.Vector;
import materia.cad.parametric.AssetStore;
import materia.cad.parametric.EvaluationContext;
import materia.cad.parametric.EvaluationResult;
import materia.cad.parametric.Feature;
import materia.cad.parametric.ParametricError;

/** Optional placement, scale, solid selection, and asset-store inputs for `ImportFeature`. */
typedef ImportFeatureOptions = {
  ?origin:Vector,
  ?xAxis:Vector,
  ?zAxis:Vector,
  ?scale:Float,
  ?solid:Int,
  ?assetStore:AssetStore
}

/**
 * First-class external geometry import feature (`block "import"` in `.part.hxon`).
 *
 * Resolves `(asset, sha256, format)` through an explicit `AssetStore`, verifies exact SHA-256,
 * loads `STEP`/`BREP`/`STL`, optionally selects a 0-based `solid`, applies isotropic `scale`
 * and rigid frame placement `(origin, xAxis, zAxis)`, and returns a normal B-Rep `Shape`
 * usable by every downstream parametric operation (`hole`, `extrude`, `boolean`, `split`, `fillet`,
 * `chamfer`, `mirror`, `pattern`, and topology `port`s).
 */
class ImportFeature extends Feature {
  public final sha256:String;
  public final format:String;
  public final scale:Float;
  public final solid:Int;

  public function new(public final asset:String, sha256:String, format:String = "step",
      ?options:ImportFeatureOptions) {
    super();
    this.origin = options?.origin ?? Vector(0, 0, 0);
    this.xAxis = options?.xAxis ?? Vector(1, 0, 0);
    this.zAxis = options?.zAxis ?? Vector(0, 0, 1);
    this.scale = options?.scale ?? 1.0;
    this.solid = options?.solid ?? -1;
    this.assetStore = options?.assetStore;
    final normFmt = switch PartFeatureSemantics.normalizeImportFormat(format) {
      case Ok(v): v;
      case Err(reason): throw ParametricError(reason);
    };
    if (asset.trim() == "") throw ParametricError("import feature requires a non-empty asset path");
    final cleanSha = sha256.trim().toLowerCase();
    if (!PartFeatureSemantics.isHexSha256(cleanSha)) {
      throw ParametricError('import feature requires a 64-char hex sha256 digest (got "$sha256")');
    }
    if (!Math.isFinite(scale) || scale <= 1e-12) {
      throw ParametricError('import feature scale must be finite and positive (got $scale)');
    }
    if (solid < -1) {
      throw ParametricError('import feature solid index must be >= -1 (got $solid)');
    }
    this.sha256 = cleanSha;
    this.format = normFmt;
  }

  public final origin:Vector;
  public final xAxis:Vector;
  public final zAxis:Vector;
  public final assetStore:Null<AssetStore>;

  override public function serializationType():String return "import";

  override public function evaluate(context:EvaluationContext):EvaluationResult {
    context.checkCancelled();
    final store = assetStore ?? context.owner().assetStore;
    final tempStore = store == null ? AssetStore.empty(true) : null;
    defer {
      tempStore?.close();
    }
    final activeStore = store ?? tempStore ?? AssetStore.empty(true);

    final whole = switch activeStore.loadShape(asset, sha256, format) {
      case Ok(shape): shape;
      case Err(reason): throw ParametricError(reason);
    };

    var current:Shape = if (solid >= 0) {
      defer whole.close();
      final count = whole.subshapeCount(CadKit.ShapeKind.Solid);
      if (solid >= count) {
        throw ParametricError('import "$asset" ($sha256) has $count solid(s); requested solid $solid is out of range');
      }
      whole.subshape(CadKit.ShapeKind.Solid, solid);
    } else {
      whole;
    };

    if (Math.abs(scale - 1.0) > 1e-12) {
      final prev = current;
      defer prev.close();
      current = prev.scale(scale);
    }

    final isIdentityOrigin = Math.abs(origin.x) <= 1e-12 && Math.abs(origin.y) <= 1e-12
      && Math.abs(origin.z) <= 1e-12;
    final isIdentityX = Math.abs(xAxis.x - 1.0) <= 1e-12 && Math.abs(xAxis.y) <= 1e-12
      && Math.abs(xAxis.z) <= 1e-12;
    final isIdentityZ = Math.abs(zAxis.x) <= 1e-12 && Math.abs(zAxis.y) <= 1e-12
      && Math.abs(zAxis.z - 1.0) <= 1e-12;
    if (!isIdentityOrigin || !isIdentityX || !isIdentityZ) {
      final prev = current;
      defer prev.close();
      current = Shape.fromOwnedHandle(CadKit.shapePlaceChecked(prev.borrowHandle(),
        Geometry.vec3(origin.x, origin.y, origin.z),
        Geometry.vec3(xAxis.x, xAxis.y, xAxis.z),
        Geometry.vec3(zAxis.x, zAxis.y, zAxis.z)));
    }

    return EvaluationResult.fromShape(current);
  }
}
