package framingkit;

import bimkit.core.WallContribution.WallComponent;
import bimkit.core.WallContribution.WallSection;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.SteelFraming.CutMember;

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
    final c = 1 / sec, s = p * c;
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
    track = new SheetPiece([
      {y: -setback, z: -leg}, {y: -setback + t, z: -leg}, {y: -setback + t, z: -t},
      {y: 2 * seat - p * t, z: -t},
      {y: -leg * s - 2 * t * c, z: -leg * c + 2 * t * s}, {y: -leg * s - t * c, z: -leg * c + t * s},
      {y: seat, z: 0.0}, {y: -setback, z: 0.0}
    ], 0, 0, 90 - angle, t);
    plate = new SheetPiece([
      {y: -leg * s - t * c, z: -leg * c + t * s}, {y: -leg * s, z: -leg * c}, {y: 0.0, z: 0.0}, {
        y: seat,
        z: 0.0
      }
    ], angle, leg);
  }

  public function append(schedule:Array<MemberSchedule>, length:Float, width:Float, depth:Float):Void {
    function add(piece:SheetPiece, role:String, label:String, profile:String):Void {
      final base = depth + piece.centerZ - piece.height / 2;
      final item = new WallComponent(role, label, 0, base, length, piece.height, piece.width,
        new WallSection(gauge, 0, true, false), width + piece.centerY);
      schedule.push(new MemberSchedule(new CutMember(item, profile, length, role, base, false, "ridge",
        lattice: true, sheetPiece: piece), []));
    }
    add(track, "ridge-track", "Folded ridge track", "Ridge channel");
    add(plate, "ridge-closure", "Plumb ridge closure", "Ridge plate");
  }
}
