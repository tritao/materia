package materia.framing;

import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SteelFraming.CutMember;

/** Shared floor and ceiling frame, local XY in mm. Joists span Y. */
class HorizontalFraming {
  public static function machining(width:Int, depth:Int, spacing:Int, system:SteelPreset):Array<MemberSchedule> {
    final flange = system.flange;
    final t = system.thickness;
    final members:Array<CutMember> = [];
    function add(id:String, x:Float, y:Float, rim:Bool, flipped:Bool):Void {
      final length = rim ? width : depth - 2 * t;
      final section = WallSection(t, system.lip, rim, flipped);
      final component = WallComponent(id, rim ? "Rim track" : "Joist", x, y,
        rim ? length : flange, rim ? flange : length, system.web, section);
      members.push(CutMember(component, system.profile, length, rim ? "rim-track" : "joist", y, flipped));
    }
    add("joist/start", 0, t, false, false);
    SteelFraming.intermediate(width - flange, spacing, flange,
      (x, slot) -> add("joist/" + (slot == "end" ? "mid" : slot), x, t, false, false));
    add("joist/end", width - flange, t, false, true);
    add("rim/start", 0, 0, true, false);
    add("rim/end", 0, depth - flange, true, true);
    return FramingMachining.resolve(members, flange, t);
  }
}
