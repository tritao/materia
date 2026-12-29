package materia.machine.structural;

import materia.casting.CastingFeature;
import materia.casting.CastingPatterns;

typedef CastingBoxBounds = {
  width:Float,
  depth:Float,
  height:Float,
  ?x:Float,
  ?y:Float,
  ?z:Float
}

typedef CastingBoxOptions = {
  ?owner:String,
  ?adjustable:Array<CastingDimension>
}

typedef CastingFootSpec = {
  x:Float,
  y:Float,
  edge:Float,
  alongX:Bool,
  accessWidth:Float,
  accessDepth:Float,
  floor:Float,
  roof:Float,
  stemSize:Float
}

typedef CastingFootOpenings = {
  access:Array<CastingOpening>,
  stem:Array<CastingOpening>
}

/** Shared source patterns; constants and ownership belong to the caller. */
class CastingFeaturePatterns {
  public static function box(id:String,
      kind:CastingFeatureKind,
      openings:Array<CastingOpening>,
      bounds:CastingBoxBounds,
      ?options:CastingBoxOptions):CastingFeature {
    return CastingPatterns.box(id, kind, openings, bounds.width, bounds.depth, bounds.height, {
      x: bounds.x ?? 0,
      y: bounds.y ?? 0,
      z: bounds.z ?? 0,
      owner: options?.owner,
      adjustable: options?.adjustable
    });
  }

  public static function underside(id:String,
      width:Float, depth:Float, height:Float, x:Float, y:Float):CastingFeature return box(id,
    Lightening,
    [CastingPatterns.face("body.z-min")],
    {width: width, depth: depth, height: height, x: x, y: y, z: 0},
    {adjustable: [CastingDimension.Width, CastingDimension.Depth, CastingDimension.Height]});

  /** Compression-foot pocket: the removable plate bears directly on the solid
   * ceiling. Only the lower stud passage is cast; no plate register or upper bore. */
  public static function foot(ids:{access:String, stem:String},
      spec:CastingFootSpec,
      openings:CastingFootOpenings):Array<CastingFeature> {
    final centre = spec.alongX ? spec.x : spec.y;
    final low = Math.min(centre - spec.accessWidth / 2, spec.edge);
    final high = Math.max(centre + spec.accessWidth / 2, spec.edge);
    return [
      box(ids.access,
        ServiceOpening,
        openings.access,
        {
          width: spec.alongX ? high - low : spec.accessDepth,
          depth: spec.alongX ? spec.accessDepth : high - low,
          height: spec.roof - spec.floor,
          x: spec.alongX ? (low + high) / 2 : spec.x,
          y: spec.alongX ? spec.y : (low + high) / 2,
          z: spec.floor
        }),
      box(ids.stem,
        Clearance,
        openings.stem.concat([CastingPatterns.feature(ids.access)]),
        {
          width: spec.stemSize,
          depth: spec.stemSize,
          height: spec.floor,
          x: spec.x,
          y: spec.y,
          z: 0
        })
    ];
  }
}
