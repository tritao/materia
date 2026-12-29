package materia.machine.pressbrake.planning;

import materia.cad.modeling.Vector;
import materia.cad.sheetmetal.Sheet;
import materia.machine.pressbrake.ToolContactPrism;
import materia.machine.pressbrake.ToolRow;
import materia.material.sheetmetal.SheetDiagnosis;

private typedef ToolRowPlacement = {
  final offset:Float;
  final y:Float;
  final z:Float;
  final station:String;
  final punch:Bool;
}

/** Rebuild material collision geometry at each evaluated stroke pose, in press-frame mm. */
class PressCollisionGeometry {
  public static function sheet(source:Sheet, pose:PressSheetPose, maximumError:Float = 0.01):Array<PressCollisionBody> {
    return placed(source, pose.evaluation, pose.placement, maximumError);
  }

  /** Rebuild the same material pieces at an arbitrary evaluated sheet placement. */
  public static function placed(source:Sheet,
      evaluation:materia.cad.sheetmetal.SheetEvaluation,
      placement:materia.cad.modeling.Location,
      maximumError:Float = 0.01):Array<PressCollisionBody> {
    final result:Array<PressCollisionBody> = [];
    for (wall in source.walls()) {
      final profile = SheetPrismProfile.of("wall:" + wall.id, wall.outline, source.thickness(), maximumError);
      result.push(PressCollisionBody(SheetWall(wall.id),
        [for (piece in profile.pieces()) piece.placed(placement.compose(evaluation.wall(wall.id)))],
        profile.curveError));
    }
    for (bend in source.bends()) {
      final profile = BendPrismProfile.of(bend, evaluation.bend(bend.id), maximumError);
      result.push(PressCollisionBody(SheetBend(bend.id),
        [for (piece in profile.pieces()) piece.placed(placement)],
        profile.error));
    }
    return result;
  }

  /** All installed rows participate, including adjacent stations, gaps and end-horn reliefs. */
  public static function tools(press:PressGeometry,
      ramTravel:Float, maximumError:Float = 0.01):Array<PressCollisionBody> {
    travel(ramTravel, press.ramTravel, "ram");
    if (!Math.isFinite(maximumError) || maximumError <= 0) {
      throw SheetDiagnosis("press.collision-error",
        "Tool collision error must be finite positive mm");
    }
    final result:Array<PressCollisionBody> = [];
    for (station in press.installedTools.stations()) {
      final contact = press.station(station.id);
      final offset = station.offset - press.bedLength / 2;
      row(result,
        station.punches,
        {offset: offset, y: contact.punchLineY, z: contact.openTipHeight - ramTravel, station: station.id, punch: true},
        maximumError);
      row(result,
        station.dies,
        {offset: offset, y: contact.punchLineY, z: contact.dieTopHeight, station: station.id, punch: false},
        maximumError);
    }
    return result;
  }
  static function row(result:Array<PressCollisionBody>,
      row:ToolRow,
      placement:ToolRowPlacement,
      error:Float):Void {
    final placed = row.placements(placement.offset);
    for (i in 0...placed.length) {
      final segment = placed[i];
      final pieces:Array<ConvexPrism> = [];
      final label = (placement.punch ? "punch:" : "die:") + placement.station + ":segment:" + i;
      for (prism in segment.segment.collisionPrisms(error)) {
        final polygon = [for (point in prism.section.points()) Vector(segment.start + prism.start,
          placement.y + point.y,
          placement.z + point.z)];
        pieces.push(ConvexPrism(label + ":piece:" + pieces.length,
          polygon,
          Vector(prism.end - prism.start, 0, 0)));
      }
      result.push(PressCollisionBody(placement.punch ? Punch(placement.station, i) : Die(placement.station, i), pieces,
        error));
    }
  }
  /** Analytic sections share the installed row placements and retain every groove and horn. */
  public static function toolContacts(press:PressGeometry, ramTravel:Float):Array<PressToolContact> {
    travel(ramTravel, press.ramTravel, "ram");
    final result:Array<PressToolContact> = [];
    for (station in press.installedTools.stations()) {
      final contact = press.station(station.id);
      final offset = station.offset - press.bedLength / 2;
      contactRow(result,
        station.punches,
        offset,
        contact.punchLineY,
        contact.openTipHeight - ramTravel,
        station.id,
        true);
      contactRow(result, station.dies, offset, contact.punchLineY, contact.dieTopHeight, station.id, false);
    }
    return result;
  }
  static function contactRow(result:Array<PressToolContact>,
      row:ToolRow,
      offset:Float,
      y:Float,
      z:Float,
      station:String,
      punch:Bool):Void {
    final placed = row.placements(offset);
    for (i in 0...placed.length) {
      final segment = placed[i];
      final prisms:Array<ToolContactPrism> = [];
      for (prism in segment.segment.contactPrisms()) prisms.push(prism.placed(segment.start, y, z));
      result.push(PressToolContact(punch ? Punch(station, i) : Die(station, i), prisms));
    }
  }

  /** Assembly-derived machine boxes and open frame volumes, including backgauge carriers. */
  public static function machineMembers(press:PressGeometry,
      ramTravel:Float, gaugeX:Float, gaugeR:Float, depthTravel:Float = 0):Array<PressCollisionBody> {
    travel(ramTravel, press.ramTravel, "ram");
    travel(gaugeX, press.backgaugeX, "backgauge-X");
    travel(gaugeR, press.backgaugeR, "backgauge-R");
    travel(depthTravel, press.depthTravel, "depth");
    final result:Array<PressCollisionBody> = [];
    for (member in press.machineMembers()) result.push(member.at(ramTravel, gaugeX, gaugeR, depthTravel));
    return result;
  }
  public static function box(owner:PressCollisionOwner,
      id:String, envelope:PressEnvelope, shift:Vector):PressCollisionBody {
    final x = envelope.minX + shift.x;
    final y = envelope.minY + shift.y;
    final z = envelope.minZ + shift.z;
    final highX = envelope.maxX + shift.x;
    final highY = envelope.maxY + shift.y;
    return PressCollisionBody(owner,
      [ConvexPrism(id,
      [Vector(x, y, z), Vector(highX, y, z), Vector(highX, highY, z), Vector(x, highY, z)],
      Vector(0, 0, envelope.maxZ - envelope.minZ))],
      0);
  }
  static function travel(value:Float, range:PressTravel, member:String):Void {
    if (!Math.isFinite(value) || value < range.lower - 1e-8
      || value > range.upper + 1e-8) {
      throw SheetDiagnosis("press.collision-travel",
        "Collision pose exceeds nominal travel",
        [member]);
    }
  }
}
