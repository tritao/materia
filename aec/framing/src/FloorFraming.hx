package materia.framing;

import materia.bim.core.Slab;
import materia.framing.FramingMachining.MemberSchedule;

/** Panel coordinates are measured from the low X/Y corner. Joists span local Y. */
class FloorFraming {
  public static function problem(panel:Slab):Null<String> {
    if (panel.floorProfile == "") return null;
    final system = SteelPreset.floors().find(p -> p.profile == panel.floorProfile);
    if (system == null) return 'Invalid floor profile on #${panel.id}';
    if (panel.assembly != null
      || (panel.latticePattern == "" ? panel.thickness != system.web : panel.thickness != panel.latticeDepth)) {
      return 'Invalid floor profile on #${panel.id}';
    }
    if (panel.latticePattern != "") return LatticeJoist.problem(panel, system);
    if (panel.joistSpacing < 2 * system.flange || panel.across() < 2 * system.flange
      || panel.span() - 2 * system.thickness < 2 * (system.flange * 1.05 + 2)) {
      return 'Insufficient space for floor framing on #${panel.id}';
    }
    return null;
  }

  public static function machining(panel:Slab):Array<MemberSchedule> {
    if (panel.floorProfile == "") return [];
    final error = problem(panel);
    if (error != null) throw Exception(error);
    final system = SteelPreset.floors().find(p -> p.profile == panel.floorProfile)
      ?? throw Exception("Missing floor system");
    if (panel.latticePattern != "") return LatticeJoist.floor(panel, system);
    final schedule = HorizontalFraming.machining(panel.across(), panel.span(), panel.joistSpacing, system);
    final p = panel.part;
    for (i in 0...schedule.length) {
      final entry = schedule[i];
      final m = entry.member;
      final c = m.component;
      final joist = m.role == "joist";
      final x = p.x + panel.planX(m.centerX(), m.centerZ());
      final y = p.y + panel.planY(m.centerX(), m.centerZ());
      final side = joist != panel.turned;
      final edge = system.flange;
      final opening = panel.frameCuts.find(o -> side
        ? ((p.x == o.east() && x - p.x < edge) || (p.east() == o.x && p.east() - x < edge))
        && p.y < o.north() && o.y < p.north()
        : ((p.y == o.north() && y - p.y < edge) || (p.north() == o.y && p.north() - y < edge))
        && p.x < o.east() && o.x < p.east());
      if (opening == null) continue;
      final label = (joist ? "Trimmer" : "Opening header") + " #" + opening.id;
      schedule[i] = MemberSchedule(m.with(component: c.with(label:)), entry.operations);
    }
    return schedule;
  }
}
