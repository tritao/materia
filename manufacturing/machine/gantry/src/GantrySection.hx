package materia.machine.gantry;

import materia.machine.component.MachineComponent;
import materia.machine.gantry.GantryParts.GantryExtrusion;
import materia.machine.structural.RectTube;
import materia.machine.structural.RectTubeMember;
import materia.machine.structural.TSlotExtrusion;

/** Cross-section used by layout and by the actual cut member. */
class GantrySection {
  public final size:Float;
  public final height:Float;
  final extrusion:Null<TSlotExtrusion>;
  final tube:Null<RectTube>;
  public function new(?extrusion:TSlotExtrusion, ?tube:RectTube) {
    if ((extrusion == null) == (tube == null)) throw 'Select one structural section';
    this.extrusion = extrusion;
    this.tube = tube;
    if (extrusion != null) {
      size = extrusion.size;
      height = extrusion.height;
    } else {
      final section = tube;
      if (section == null) throw "Select one structural section";
      size = section.width;
      height = section.height;
    }
  }
  public function member(length:Float):MachineComponent {
    final profile = extrusion;
    if (profile != null) return GantryExtrusion(profile, length);
    final section = tube;
    if (section == null) throw "Select one structural section";
    return RectTubeMember(section.width, section.height, section.wall, length);
  }
}
