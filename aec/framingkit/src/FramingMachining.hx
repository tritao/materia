package framingkit;

import framingkit.SteelFraming.CutMember;

enum abstract OperationKind(String) to String {
  var ConnectionHole = "CONNECTION_HOLE";
  var WebNotch = "WEB_NOTCH";
  var LipNotch = "LIP_NOTCH";
  var FlangeDimple = "FLANGE_DIMPLE";
  var Swage = "SWAGE";
  var Chamfer = "CHAMFER";
  var ServiceHole = "WEB_SERVICE_HOLE";
}

/** Profile-local station measured from the member origin, before orientation. */
struct MachiningOperation {
  public final kind:OperationKind;
  public final station:Float;
  public final length:Null<Float> = null;
  public final diameter:Null<Float> = null;
  public final step:Null<Float> = null;
  public final lead:Null<Float> = null;
  public final reversed:Bool = false;
  public final bore:Null<ConnectionPattern.Bore> = null;
  /** Local counterpart of a paired dimple. This records fit-up intent only. */
  public final mate:String = "";

  /** Offset along an upright header flange. Floor bore Z is a web coordinate. */
  public function flangeLift():Float {
    final b = bore;
    return kind == FlangeDimple && b != null && b.seat != 0 && b.dy != 0 ? b.z : 0;
  }
}

struct MemberSchedule {
  public final member:CutMember;
  public final operations:Array<MachiningOperation>;
}

/** FreeCAD C+C connection features. Geometry projection can still use the nominal section. */
class FramingMachining {
  static function addUnique(entry:MemberSchedule, operation:MachiningOperation):Void {
    if (!entry.operations.exists(op -> op.kind == operation.kind && op.reversed == operation.reversed
      && Math.abs(op.station - operation.station) <= 0.000001)) {
      entry.operations.push(operation);
    }
  }

  public static function applyAuthored(schedule:Array<MemberSchedule>, wall:bimkit.core.Wall,
      program:bimkit.core.WallMachining, flange:Float):Void {
    final studRuns = program.studRuns.copy();
    studRuns.sort((a, b) -> std.Comparison.compare(a.elevation, b.elevation));
    final trackRuns = program.trackRuns.copy();
    trackRuns.sort((a, b) -> std.Comparison.compare(a.along, b.along));
    for (entry in schedule) {
      final piece = entry.member;
      final along = piece.component.along + wall.startTrim;
      if (piece.role == "stud") {
        final low = piece.flipped ? along - flange : along;
        for (run in studRuns) {
          if (run.elevation >= piece.elevation && run.elevation <= piece.elevation + piece.length
            && run.start <= low + flange && run.finish >= low) {
            addUnique(entry, new MachiningOperation(ServiceHole, run.elevation - piece.elevation, diameter: 120));
          }
        }
      } else {
        for (run in trackRuns) {
          final x = run.along - wall.startTrim;
          final base = piece.trackBottomAt(x);
          final factor = piece.trackFactor();
          if (run.along >= along && run.along <= along + piece.component.width
            && run.bottom <= base + flange * factor && run.top >= base) {
            addUnique(entry, new MachiningOperation(ServiceHole, (run.along - along) * factor, diameter: 120));
          }
        }
      }
    }
    final length = flange / 3;
    for (rule in program.chamfers) {
      final entry = schedule.find(e -> e.member.component.id == rule.member);
      if (entry == null)
        throw new Exception('Chamfer #${rule.id} targets unknown member "${rule.member}" on wall #${wall.id}');
      if (entry.member.component.section?.lip == 0)
        throw new Exception('Chamfer #${rule.id} requires a lipped channel');
      if (entry.member.length < length * (rule.start && rule.end ? 2 : 1))
        throw new Exception('Chamfer #${rule.id} does not fit "${rule.member}"');
      if (rule.start) addUnique(entry, new MachiningOperation(Chamfer, 0, length:));
      if (rule.end) {
        addUnique(entry, new MachiningOperation(Chamfer, entry.member.length - length,
          length:, reversed: true));
      }
    }
  }

  public static function resolve(members:Array<CutMember>, flange:Float, thickness:Float):Array<MemberSchedule> {
    final schedule = [for (member in members) new MemberSchedule(member, [])];
    final studs = schedule.filter(entry -> entry.member.role == "stud" || entry.member.role == "joist");
    final tracks = schedule.filter(entry -> entry.member.role == "bottom-track" || entry.member.role == "rim-track")
      .concat(schedule.filter(entry -> entry.member.role == "top-track"))
      .concat(schedule.filter(entry -> entry.member.role == "header" || entry.member.role == "header-seat"
      || entry.member.role == "sill"));
    final notchLength = flange * 1.05;
    for (entry in tracks) {
      final track = entry.member;
      final trackX = track.component.along;
      final nested = track.component.section?.lip == 0;
      final paired = track.role == "header-seat" || (track.role == "header"
        && schedule.exists(e -> e.member.component.id == track.component.id + "-seat"));
      if ((track.role == "header" && !paired) || track.role == "sill") {
        entry.operations.push(new MachiningOperation(WebNotch, 0, length: notchLength));
        entry.operations.push(new MachiningOperation(WebNotch, track.length - flange, length: notchLength));
      }
      for (studEntry in studs) {
        final stud = studEntry.member;
        if (stud.panel != track.panel) continue;
        final studX = stud.component.along;
        final studZ = stud.elevation;
        // A king touches the cut end, but its flanges do not lap the opening track.
        if ((paired || (track.role == "sill"
          && schedule.exists(e -> e.member.component.id == track.component.id + "-cap")))
          && (studX < trackX || studX + flange > trackX + track.length)) {
          continue;
        }
        // Match the source workbench's contact envelope around the placement datum.
        final lowX = (stud.flipped && track.trackSlope == 0 && !paired
          && !stud.component.id.endsWith("/jack-end")) ? studX - flange : studX;
        final trackZ = track.trackBottomAt(studX);
        final trackEnd = trackX + track.component.width;
        final overlaps = track.trackSlope == 0 ? lowX + flange >= trackX && lowX <= trackEnd
          : lowX + flange > trackX + 0.000001 && lowX < trackEnd - 0.000001;
        if (!overlaps || studZ + stud.length < trackZ || studZ > trackZ + flange * track.trackFactor())
          continue;
        final trackStation = (studX - trackX) * track.trackFactor();
        // Floor joists stop at the inside face of each rim web.
        final contact = trackZ - studZ;
        final studStation = stud.role != "joist" ? contact : track.flipped ? stud.length - notchLength : 0;
        final rake = track.trackSlope;
        final punch = rake == 0 ? trackStation + flange / 2 : track.flangeStation(stud.centerX());
        final height = rake == 0 ? contact + flange / 2 : track.flangeZ(punch) - studZ;
        // Cover the full width of the plumb stud, including the low corner of its cut head.
        final swage = studStation + Math.min(0, rake * flange);
        if (!nested) {
          entry.operations.push(new MachiningOperation(LipNotch, trackStation - rake * flange,
            length: notchLength * track.trackFactor(), step: 3));
        }
        entry.operations.push(new MachiningOperation(FlangeDimple, punch, diameter: 5.1, mate: stud.component.id));
        if (!nested) {
          studEntry.operations.push(new MachiningOperation(Swage, swage,
            length: rake == 0 ? notchLength : stud.length - swage,
            step: thickness * 3, lead: 2));
        }
        studEntry.operations.push(new MachiningOperation(FlangeDimple, height, diameter: 5.1,
          mate: track.component.id));
      }
    }
    return schedule;
  }
}
