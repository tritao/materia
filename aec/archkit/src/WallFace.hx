package archkit;

import bimkit.core.Boundary.Face;
import bimkit.core.Storey;
import bimkit.core.Wall;

/** A rectangle on the plan grid, standing against a wall. */
struct WallFootprint {
  public final level:Storey;
  public final x:Int;
  public final y:Int;
  public final width:Int;
  public final depth:Int;
  /** The side turned to the room. */
  public final face:Face;
}

/** A straight wall from its start, with its two faces. The positive one is on the left. */
internal struct WallFace {
  public final x:Float;
  public final y:Float;
  public final ux:Float;
  public final uy:Float;
  public final length:Float;
  public final positive:Float;
  public final negative:Float;
  /** The face that offsets are measured from by default, 1 or -1. */
  public final side:Int;

  /** Without a room to choose, the face is the one to the owner, or the interior one of an independent wall. */
  public static function of(wall:Wall):WallFace {
    final positive = wall.owner == "" ? !wall.exteriorPositive : wall.face == "east" || wall.face == "south";
    return new WallFace(wall.x, wall.y, wall.vertical ? 0 : 1, wall.vertical ? 1 : 0, wall.length,
      wall.faceDepth(true), wall.faceDepth(false), positive ? 1 : -1);
  }

  public function at(along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final v = side > 0 ? positive + offset : -negative - offset;
    return {x: x + ux * along - uy * v, y: y + uy * along + ux * v};
  }

  /** The room `width` along a wall from `near` to `far` out of its face, on the side of `space` when it is given. */
  public static function footprint(storeys:Array<Storey>, id:String, wall:String, space:Null<String>, along:Int,
      width:Int, near:Int, far:Int):Result<WallFootprint, String> {
    for (level in storeys) for (w in level.walls) if (w.id == wall) {
      final face = WallFace.of(w);
      if (space != null && space != w.owner && space != w.neighbor)
        return Err('Wall #$wall has no face to space #$space at #$id');
      final side = space == null || space == w.owner ? face.side : -face.side;
      if (along < 0 || along + width > w.length) return Err('#$id is beyond the end of wall #$wall');
      final a = face.at(along, side, near), b = face.at(along + width, side, far);
      final x = Math.round(Math.min(a.x, b.x)), y = Math.round(Math.min(a.y, b.y));
      return Ok(new WallFootprint(level, x, y, w.vertical ? far - near : width, w.vertical ? width : far - near,
        w.vertical ? (side > 0 ? West : East) : side > 0 ? North : South));
    }
    return Err('Unknown straight wall #$wall for #$id');
  }
}
