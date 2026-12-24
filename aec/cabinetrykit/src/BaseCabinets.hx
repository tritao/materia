package cabinetrykit;

import bimkit.core.Building;
import bimkit.core.CabinetRun;
import bimkit.core.Storey;
import bimkit.core.Wall;
import bimkit.core.WallContribution;
import bimkit.core.WallContribution.WallComponent;
import std.text.StringBuilder;

struct CabinetPart {
  public final component:WallComponent;
  public final length:Float;
  public final width:Float;
  public final thickness:Float;
  public final material:String;
  /** Number of its cabinet along the run, from 1. */
  public final cabinet:Int;

  /** Panels with the same key are cut from interchangeable blanks. */
  public function blank():String return '$material/${length}x${width}x$thickness';
}

/** One straight run of frameless base carcasses using Cabinetry's panel defaults. */
class BaseCabinets implements WallContribution {
  static inline final WIDTH = 600;
  static inline final HEIGHT = 720;
  static inline final DEPTH = 560;
  static inline final PANEL = 18;
  static inline final BACK = 6;
  static inline final TOE = 100;
  static inline final SETBACK = 60;

  public function new() {}

  public function resolve(wall:Wall, storey:Storey):Array<WallComponent>
    return [for (part in parts(wall, storey)) part.component];

  public static function parts(wall:Wall, storey:Storey):Array<CabinetPart> {
    final result:Array<CabinetPart> = [];
    final run = wall.cabinetRun;
    if (run == null) return result;
    final start = run.along - wall.startTrim;
    final span = run.count * 1.0 * WIDTH;
    if (run.count < 1 || start < 0 || start + span > wall.span() || HEIGHT > storey.clearHeight)
      throw new Exception('${name(run)} does not fit its host wall');
    for (opening in wall.openings) {
      final x = opening.along - wall.startTrim;
      if (opening.sill < HEIGHT && x < start + span && x + opening.width > start)
        throw new Exception('${name(run)} intersects opening #${opening.id}');
    }
    final sign = run.positiveSide ? 1 : -1;
    for (i in 0...run.count) {
      final id = run.id + "/cabinet/" + (i + 1);
      append(result, i + 1, id, run.label + " / " + (i + 1), start + i * WIDTH, wall.assembly.thickness / 2, sign);
    }
    return result;
  }

  /** The run as its author named it, or by its ID when it has no name. */
  static function name(run:CabinetRun):String return run.label == "" ? 'Base run #${run.id}' : run.label;

  /** A single standard cabinet in local coordinates for independent cut schedules. */
  public static function standardParts(id:String, label:String):Array<CabinetPart> {
    final parts:Array<CabinetPart> = [];
    append(parts, 1, id, label, 0, 0, 1);
    return parts;
  }

  static function append(result:Array<CabinetPart>, cabinet:Int, id:String, labelPrefix:String, along:Float,
      wallFace:Float, sign:Int):Void {
    final inside = WIDTH - 2 * PANEL;
    function part(key:String, label:String, x:Float, z:Float, y:Float, width:Float, height:Float,
        depth:Float, cutLength:Float, cutWidth:Float, thickness:Float, material:String):Void {
      final offset = sign * (wallFace + y + depth / 2);
      final component = new WallComponent(id + "/" + key, labelPrefix + " / " + label,
        along + x, z, width, height, depth, offset:);
      result.push(new CabinetPart(component, cutLength, cutWidth, thickness, material, cabinet));
    }
    part("left", "Left side", 0, 0, 0, PANEL, HEIGHT, DEPTH, HEIGHT, DEPTH, PANEL, "carcass");
    part("right", "Right side", WIDTH - PANEL, 0, 0, PANEL, HEIGHT, DEPTH, HEIGHT, DEPTH, PANEL, "carcass");
    part("bottom", "Bottom", PANEL, TOE, 0, inside, PANEL, DEPTH, inside, DEPTH, PANEL, "carcass");
    part("top", "Top", PANEL, HEIGHT - PANEL, 0, inside, PANEL, DEPTH, inside, DEPTH, PANEL, "carcass");
    part("back", "Back", PANEL, TOE, 0, inside, HEIGHT - TOE, BACK, inside, HEIGHT - TOE, BACK, "back");
    part("plinth", "Plinth rail", PANEL, 0, DEPTH - SETBACK, inside, TOE, PANEL, inside, TOE,
      PANEL, "carcass");
  }

  public static function cutList(building:Building):String {
    final csv = new StringBuilder();
    csv.append("storey,wall,part,material,length_mm,width_mm,thickness_mm\n");
    for (storey in building.storeys) for (wall in storey.walls) for (part in parts(wall, storey))
      csv.append('${storey.id},${wall.id},${part.component.id},${part.material},${part.length},${part.width},${part.thickness}\n');
    return csv.toString();
  }
}
