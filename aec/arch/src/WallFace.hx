package materia.arch;

import materia.bim.core.Boundary.Face;
import materia.bim.core.Storey;
import materia.bim.core.Wall;

typedef WallFaceSpan = {
  along:Int,
  width:Int,
  near:Int,
  far:Int
}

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
    return WallFace(wall.x, wall.y, wall.vertical ? 0 : 1, wall.vertical ? 1 : 0, wall.length,
      wall.faceDepth(true), wall.faceDepth(false), positive ? 1 : -1);
  }

  public function at(along:Float, side:Int, offset:Float):{x:Float, y:Float} {
    final v = side > 0 ? positive + offset : -negative - offset;
    return {x: x + ux * along - uy * v, y: y + uy * along + ux * v};
  }

  public static function oppositeFace(face:String):String return switch face {
    case "east": "west";
    case "west": "east";
    case "north": "south";
    case "south": "north";
    default: "";
  }

  /** Resolve the derived boundary wall on `face` of `spaceId` for a span `[along, along + span]` (or `fromEnd`). */
  public static function onSpaceFace(storeys:Array<Storey>, spaceId:String, face:String, along:Null<Int>,
      fromEnd:Null<Int>, span:Int, itemId:String):Result<{
        level:Storey,
        wall:Wall,
        along:Int
      }, String> {
    final opp = oppositeFace(face);
    if (opp == "") return Err('Invalid face "$face" for #$itemId');
    for (level in storeys) {
      for (room in level.spaces) {
        if (room.id == spaceId) {
          final primary = room.parts[0];
          final vertical = face == "east" || face == "west";
          final faceStart = vertical ? primary.y : primary.x;
          final faceEnd = vertical ? primary.north() : primary.east();
          final pos = fromEnd != null ? faceEnd - span - fromEnd : faceStart + (along ?? 0);
          final matching:Array<Wall> = [];
          for (w in level.walls) {
            if ((w.owner == spaceId && w.face == face) || (w.neighbor == spaceId && w.face == opp)) matching.push(w);
          }
          if (matching.length == 0)
            return Err('Space #$spaceId has no wall on its $face face for #$itemId');
          var chosen:Null<Wall> = null;
          for (w in matching) {
            final wStart = vertical ? w.y : w.x;
            final wEnd = wStart + w.length;
            if (pos >= wStart && pos + span <= wEnd) {
              chosen = w;
              break;
            }
          }
          if (chosen == null) {
            if (matching.length == 1) chosen = matching[0];
            else return Err('#$itemId on $face face of space #$spaceId does not fit within any boundary wall segment');
          }
          final wStart = vertical ? chosen.y : chosen.x;
          return Ok({level: level, wall: chosen, along: pos - wStart});
        }
      }
    }
    return Err('Unknown space #$spaceId for #$itemId');
  }

  /** The room `width` along a wall from `near` to `far` out of its face, on the side of `space` when it is given. */
  public static function footprint(storeys:Array<Storey>, id:String, wall:String, space:Null<String>,
      span:WallFaceSpan):Result<WallFootprint, String> {
    final along = span.along;
    final width = span.width;
    final near = span.near;
    final far = span.far;
    for (level in storeys) {
      for (w in level.walls) {
        if (w.id == wall) {
          final face = WallFace.of(w);
          if (space != null && space != w.owner && space != w.neighbor)
            return Err('Wall #$wall has no face to space #$space at #$id');
          final side = space == null || space == w.owner ? face.side : -face.side;
          if (along < 0 || along + width > w.length) return Err('#$id is beyond the end of wall #$wall');
          final a = face.at(along, side, near);
          final b = face.at(along + width, side, far);
          final x = Math.round(Math.min(a.x, b.x));
          final y = Math.round(Math.min(a.y, b.y));
          return Ok(WallFootprint(level, x, y, w.vertical ? far - near : width, w.vertical ? width : far - near,
            if (w.vertical)(if (side > 0) West else East) else if (side > 0) North else South));
        }
      }
    }
    return Err('Unknown straight wall #$wall for #$id');
  }
}
