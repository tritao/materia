package materia.bim.core;

/** Intersection of a door threshold with this floor, in slab-local coordinates. */
struct ThresholdPocket {
  public final x:Float;
  public final y:Float;
  public final width:Float;
  public final depth:Float;
  public final drop:Float;
}

/** Optional framing, lattice, pocket, ceiling, and subdivision properties for a `Slab`. */
typedef SlabOptions = {
  ?floorProfile:String,
  ?joistSpacing:Int,
  ?latticePattern:String,
  ?latticeDepth:Int,
  ?braceSpacing:Int,
  ?cuts:Array<ThresholdPocket>,
  ?floorFoundation:Int,
  ?ceiling:Ceiling,
  ?turned:Bool,
  ?frameCuts:Array<FootprintPart>,
  ?subdivided:Bool
}

/** One rectangular floor panel below its storey datum. */
class Slab {
  public final floorProfile:String;
  public final joistSpacing:Int;
  public final latticePattern:String;
  public final latticeDepth:Int;
  public final braceSpacing:Int;
  public final floorFoundation:Int;
  public final turned:Bool;
  public final subdivided:Bool;
  public final assembly:Null<Assembly>;
  public final ceiling:Null<Ceiling>;
  public final frameCuts:Array<FootprintPart>;
  public function across():Int return turned ? part.depth : part.width;
  public function span():Int return turned ? part.width : part.depth;
  /** A clockwise quarter-turn keeps the right-handed shop coordinate system. */
  public function planX(u:Float, v:Float):Float return turned ? v : u;
  public function planY(u:Float, v:Float):Float return turned ? part.depth - u : v;
  public function localX(x:Float, y:Float):Float return turned ? part.depth - y : x;
  public function localY(x:Float, y:Float):Float return turned ? x : y;
  public function group():String return ceiling?.source ?? "slab-" + part.id;

  public function bay(key:String, bounds:FootprintPart, openings:Array<FootprintPart>):Slab
    return Slab(key, space, thickness, bounds, assembly, {
      floorProfile: floorProfile,
      joistSpacing: joistSpacing,
      latticePattern: latticePattern,
      latticeDepth: latticeDepth,
      braceSpacing: braceSpacing,
      floorFoundation: floorFoundation,
      ceiling: ceiling,
      turned: turned,
      frameCuts: openings,
      subdivided: true
    });

  public function base(elevation:Int):Int return elevation + (ceiling?.elevation ?? -thickness);
  public final part:FootprintPart;
  public final layers:Array<PanelLayer>;

  public final pockets:Array<ThresholdPocket>;

  public function pocketKey():String {
    if (pockets.length == 0) return "";
    return ':cuts:${part.width}:${part.depth}:$thickness:' + [for (p in pockets)
      '${p.x},${p.y},${p.width},${p.depth},${p.drop}'].join(";");
  }

  public function volume():Float {
    var total = 1.0 * part.width * part.depth * thickness;
    for (p in pockets) total -= p.width * p.depth * p.drop;
    return total;
  }

  public function withThresholds(walls:Array<Wall>):Result<Slab, String> {
    final cuts:Array<ThresholdPocket> = [];
    for (w in walls) {
      for (o in w.openings) {
        final drop = o.slabPocket();
        if (drop <= 0) continue;
        final left = Math.max(part.x, w.vertical ? w.left() : w.x + o.along);
        final right = Math.min(part.east(), w.vertical ? w.right() : w.x + o.along + o.width);
        final bottom = Math.max(part.y, w.vertical ? w.y + o.along : w.bottom());
        final top = Math.min(part.north(), w.vertical ? w.y + o.along + o.width : w.top());
        if (right <= left || top <= bottom) continue;
        if (drop >= thickness) return Err('Threshold #${o.id} must leave slab material below it');
        final x = left - part.x;
        final y = bottom - part.y;
        for (c in cuts) {
          if (x < c.x + c.width && y < c.y + c.depth && right - part.x > c.x && top - part.y > c.y)
            return Err('Overlapping threshold pockets #${o.id}');
        }
        cuts.push(ThresholdPocket(x, y, right - left, top - bottom, drop));
      }
    }
    if (cuts.length == 0 && pockets.length == 0) return Ok(this);
    return Ok(Slab(id, space, thickness, part, assembly, {
      floorProfile: floorProfile,
      joistSpacing: joistSpacing,
      latticePattern: latticePattern,
      latticeDepth: latticeDepth,
      braceSpacing: braceSpacing,
      cuts: cuts,
      floorFoundation: floorFoundation,
      ceiling: ceiling,
      turned: turned,
      frameCuts: frameCuts,
      subdivided: subdivided
    }));
  }

  public function new(public final id:String, public final space:Space, public final thickness:Int, ?part:FootprintPart,
      ?assembly:Assembly, ?options:SlabOptions) {
    floorProfile = options?.floorProfile ?? "";
    joistSpacing = options?.joistSpacing ?? 600;
    latticePattern = options?.latticePattern ?? "";
    latticeDepth = options?.latticeDepth ?? 300;
    braceSpacing = options?.braceSpacing ?? 600;
    floorFoundation = options?.floorFoundation ?? 0;
    turned = options?.turned ?? false;
    subdivided = options?.subdivided ?? false;
    this.frameCuts = options?.frameCuts ?? [];
    this.ceiling = options?.ceiling;
    pockets = options?.cuts ?? [];
    this.assembly = assembly;
    this.part = part ?? space.parts[0];
    layers = [];
    for (layer in PanelLayer.resolve(assembly, 1.0 * this.part.width * this.part.depth)) {
      var net = layer.volume;
      for (p in pockets) {
        net -= p.width * p.depth * Math.min(layer.layer.thickness,
          Math.max(0, layer.offset + layer.layer.thickness - thickness + p.drop));
      }
      layers.push(PanelLayer(layer.layer, layer.offset, net));
    }
  }
}
