package materia.framing;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SheetPiece.SectionPoint;
import materia.framing.SteelFraming.CutMember;

/** Symmetric joint. Positive Y runs uphill and positive Z points out of the roof. */
class RidgeJoint {
  public static inline final clearance = 2.0;
  public final setback:Float;
  public final epsTrim:Float;
  public final gauge:Float;
  public final leg:Float;
  public final angle:Float;
  public final track:SheetPiece;
  public final plate:SheetPiece;

  public function new(pitch:Int, depth:Float, system:SteelPreset) {
    final p = pitch / 100;
    final sec = Math.sqrt(1 + p * p);
    final c = 1 / sec;
    final s = p * c;
    final t = system.thickness;
    gauge = t;
    leg = system.flange;
    angle = Math.atan(p) * 180 / Math.PI;
    // The low brace web starts at t + f/2. Even an uncut flange projects at most f/2 - t below the chord.
    final reach = depth + system.flange / 2 - t;
    setback = Math.max(reach * p + clearance * sec, leg * s + (3 * t + 2 * ConnectionPattern.headHeight + 1) * sec);
    epsTrim = Math.max(10, clearance * sec);
    // The plumb centre plane is y = p*z. Its parallel bearing face is one gauge downhill.
    final seat = -t * sec;
    track = SheetPiece([
      SectionPoint(-setback, -leg), SectionPoint(-setback + t, -leg), SectionPoint(-setback + t, -t),
      SectionPoint(2 * seat - p * t, -t),
      SectionPoint(-leg * s - 2 * t * c, -leg * c + 2 * t * s),
      SectionPoint(-leg * s - t * c, -leg * c + t * s),
      SectionPoint(seat, 0.0), SectionPoint(-setback, 0.0)
    ], 0, 0, 90 - angle, t);
    plate = SheetPiece([
      SectionPoint(-leg * s - t * c, -leg * c + t * s), SectionPoint(-leg * s, -leg * c),
      SectionPoint(0.0, 0.0), SectionPoint(seat, 0.0)
    ], angle, leg);
  }

  public function append(schedule:Array<MemberSchedule>, length:Float, width:Float, depth:Float):Void {
    function add(piece:SheetPiece, role:String, label:String, profile:String):Void {
      final base = depth + piece.centerZ - piece.height / 2;
      final item = WallComponent(role, label, 0, base, length, piece.height, piece.width,
        WallSection(gauge, 0, true, false), width + piece.centerY);
      schedule.push(MemberSchedule(CutMember(item, profile, length, role, base, false, "ridge",
        lattice: true, sheetPiece: piece), []));
    }
    add(track, "ridge-track", "Folded ridge track", "Ridge channel");
    add(plate, "ridge-closure", "Plumb ridge closure", "Ridge plate");
  }
}
