package materia.machine.pressbrake;

import std.schema.BlockHeader;
import std.schema.meta.Block;
import std.schema.meta.Labels;

/** The root of `tooling.hxon`: reference punches and V-dies. */
@:Block("pressBrakeTooling")
@:Labels(0)
struct PressBrakeToolingCatalog {
  public final header:BlockHeader;
  public final punch:Array<PunchBlock>;
  public final die:Array<DieBlock>;
  public final multiVDie:Array<MultiVDieBlock>;
}

/** One body point of a punch section, mm. */
@:Block("point")
@:Labels(0)
struct PunchPointBlock {
  public final header:BlockHeader;
  public final y:Float;
  public final z:Float;
}

/** One `punch "<id>"` block; `name` is `straight`, `gooseneck` or `acute`. */
@:Block("punch")
@:Labels(1)
struct PunchBlock {
  public final header:BlockHeader;
  public final name:String;
  public final angle:Float;
  public final radius:Float;
  public final height:Float;
  public final shoulderHeight:Float;
  public final point:Array<PunchPointBlock>;

  public function definition():PunchProfile {
    final included = angle * Math.PI / 180;
    final z = radius * (1 - Math.sin(included / 2));
    final y = radius * Math.cos(included / 2);
    final shoulderY = y + (shoulderHeight - z) * Math.tan(included / 2);
    final points = [ToolProfilePoint(-y, z), ToolProfilePoint(y, z), ToolProfilePoint(shoulderY, shoulderHeight)];
    for (body in point) points.push(ToolProfilePoint(body.y, body.z));
    points.push(ToolProfilePoint(-shoulderY, shoulderHeight));
    return PunchProfile(header.labels[0], kind(), radius, included, height, ToolProfilePolygon(points));
  }

  function kind():PunchKind return switch name {
    case "straight": Straight;
    case "gooseneck": Gooseneck;
    case "acute": Acute;
    default: throw Exception('Unknown punch name "$name" in tooling.hxon');
  };
}

/** One single-V die block; a `raised` one is not among the standard openings. */
@:Block("die")
@:Labels(1)
struct DieBlock {
  public final header:BlockHeader;
  public final opening:Float;
  public final angle:Float;
  public final radius:Float;
  public final width:Float;
  public final height:Float;
  public final raised:Bool;

  public function definition():DieProfile return DieProfile(header.labels[0],
    DieGroove(opening, angle * Math.PI / 180, radius),
    width,
    height);
}

/** One groove of a four-V die. */
@:Block("groove")
@:Labels(0)
struct GrooveBlock {
  public final header:BlockHeader;
  public final opening:Float;
  public final angle:Float;
  public final radius:Float;

  public function definition():DieGroove return DieGroove(opening, angle * Math.PI / 180, radius);
}

/** One four-V die block. */
@:Block("multiVDie")
@:Labels(1)
struct MultiVDieBlock {
  public final header:BlockHeader;
  public final size:Float;
  public final groove:Array<GrooveBlock>;

  public function definition():MultiVDieProfile
    return MultiVDieProfile(header.labels[0], size, [for (block in groove) block.definition()]);
}
