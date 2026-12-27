package materia.casting;

import materia.assembly.AssemblyFrames as F;
import materia.casting.CastingFeature;
import materia.casting.CastingFeature.CastingDimension;
import materia.casting.CastingFeature.CastingFeatureKind;
import materia.casting.CastingFeature.CastingOpening;

typedef CastingBoxOptions = {
  ?x:Float,
  ?y:Float,
  ?z:Float,
  ?owner:String,
  ?adjustable:Array<CastingDimension>
}

typedef CastingGridSpec = {
  width:Float,
  depth:Float,
  height:Float,
  wall:Float,
  sole:Float,
  roof:Float,
  rib:Float,
  ?columns:Int,
  ?rows:Int
}

/** Shared design patterns. Cuts carry design intent; openings are explicit. */
class CastingPatterns {
  public static function box(id:String,
      kind:CastingFeatureKind,
      openings:Array<CastingOpening>,
      width:Float,
      depth:Float,
      height:Float,
      ?options:CastingBoxOptions):CastingFeature return {
        id: id,
        kind: kind,
        geometry: {
          solid: kind == InsertRecess ? Insert(InsertSpec.InsertBody.Primitive(CastingSolid.Box(width,
            depth, height))) : Cut(CastingSolid.Box(width,
            depth,
            height)),
          pose: F.translation(options?.x ?? 0.0, options?.y ?? 0.0, options?.z ?? 0.0)
        },
        openings: openings,
        draft: {degrees: 0, axis: {x: 0, y: 0, z: 1}},
        cornerRadius: 0,
        owner: options?.owner,
        adjustable: options?.adjustable ?? []
      };

  public static function face(target:String):CastingOpening return {kind: BodyFace, target: target};

  public static function feature(target:String):CastingOpening return {kind: Feature, target: target};

  public static function encode(features:Array<CastingFeature>):String return CastingFeatureCodec.encode(features);

  public static function decode(text:String):Array<CastingFeature> return CastingFeatureCodec.decode(text);

  public static function grid(spec:CastingGridSpec):Array<CastingFeature> {
    final columns = spec.columns ?? 2;
    final rows = spec.rows ?? 2;
    if (columns < 1 || rows < 1
      || columns * rows > 256 || spec.wall <= 0 || spec.sole < 0 || spec.roof < 0 || spec.rib <= 0) {
      throw "Invalid casting grid";
    }
    final w = (spec.width - 2 * spec.wall - (columns - 1) * spec.rib) / columns;
    final d = (spec.depth - 2 * spec.wall - (rows - 1) * spec.rib) / rows;
    final h = spec.height - spec.sole - spec.roof;
    if (w <= 0 || d <= 0 || h <= 0) throw "Casting cores leave no usable space";
    return [for (x in 0...columns) for (y in 0...rows) box('core-$x-$y',
      Lightening,
      spec.sole == 0 ? [face("body.z-min")] : [],
      w,
      d,
      h, {
        x: -spec.width / 2 + spec.wall + w / 2 + x * (w + spec.rib),
        y: -spec.depth / 2 + spec.wall + d / 2 + y * (d + spec.rib),
        z: spec.sole,
        adjustable: [CastingDimension.Width, CastingDimension.Depth, CastingDimension.Height]
      })];
  }
}
