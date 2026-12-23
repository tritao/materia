package archkit;

import archkit.BuildingInput.CeilingInput;
import bimkit.core.Ceiling;
import bimkit.core.FootprintPart;
import bimkit.core.Slab;
import bimkit.core.Space;
import bimkit.core.Storey;
import framingkit.FloorFraming;
import framingkit.SteelPreset;

/** Resolve authored boundaries into independent, non-overlapping rectangular frames. */
class CeilingLayout {
  public static function add(level:Storey, spec:CeilingInput):Result<Void, String> {
    final id = try Plan.identity(spec.header);
    final system = SteelPreset.floors().find(s -> s.profile == spec.profile);
    if (system == null) return Err('Unknown ceiling profile on #$id');
    final spacing = try Plan.mm(spec.spacing, id, true);
    final elevation = try Plan.mm(spec.elevation, id, true);
    final insulation = try Plan.mm(spec.insulation, id);
    if (!["gypsum", "mgo", "none"].contains(spec.lining) || !["x", "y"].contains(spec.direction))
      return Err('Invalid lining or sheet direction on ceiling #$id');
    final ceiling = new Ceiling(id, elevation, spec.lining, insulation, spec.direction);
    if (insulation < 0 || insulation > system.web || elevation < ceiling.board()
      || elevation + system.web > level.clearHeight)
      return Err('Ceiling #$id exceeds the clear height or cavity depth');
    var parts:Array<FootprintPart> = [];
    if (spec.source == "") {
      final x = try Plan.mm(spec.x, id), y = try Plan.mm(spec.y, id);
      final w = try Plan.mm(spec.width, id, true), d = try Plan.mm(spec.depth, id, true);
      if (x > 2147483647 - w || y > 2147483647 - d) return Err('Ceiling #$id exceeds coordinate range');
      parts.push(new FootprintPart(id, x, y, w, d));
    } else {
      if (spec.x.amount != 0 || spec.y.amount != 0 || spec.width.amount != 0 || spec.depth.amount != 0)
        return Err('Ceiling #$id mixes a source with explicit bounds');
      final room = level.spaces.find(s -> s.id == spec.source);
      final slab = level.slabs.find(p -> p.id == spec.source);
      if (room != null) parts = room.parts.copy();
      else if (slab != null) parts.push(slab.part);
      else return Err('Unknown room or slab "${spec.source}" for ceiling #$id');
    }
    if (!["x", "y"].contains(spec.joistAxis)) return Err('Invalid ceiling joist axis on #$id');
    final turned = spec.joistAxis == "x";
    final cuts:Array<FootprintPart> = [];
    for (hole in spec.ceilingVoid) {
      final key = try Plan.identity(hole.header);
      final cut = try HorizontalLayout.opening(hole);
      cuts.push(cut);
      final clipped = parts.exists(p -> p.overlaps(cut));
      final next = [for (p in parts) for (bay in p.subtract(cut, turned)) bay];
      if (!clipped || next.length == 0) return Err('Void #$key must remove part of ceiling #$id');
      parts = next;
    }
    for (support in spec.ceilingSupport) {
      final key = try Plan.identity(support.header);
      final station = try HorizontalLayout.station(support, turned);
      final next = [for (p in parts) for (bay in HorizontalLayout.split(p, turned, station)) bay];
      if (parts.length == next.length) return Err('Support #$key must cross a ceiling bay');
      parts = next;
    }
    for (i in 0...parts.length) {
      final p = parts[i];
      final key = i == 0 ? id : id + "-bay-" + (i + 1);
      final zone = new Space(key, spec.header.labels[0], "ceiling", p.x, p.y, p.width, p.depth);
      final panel = new Slab(key, zone, system.web.toInt(), p, floorProfile: spec.profile, joistSpacing: spacing,
        ceiling:, turned:, frameCuts: cuts);
      final error = FloorFraming.problem(panel);
      if (error != null) return Err('Ceiling #$id has a bay too small for the selected framing');
      for (other in level.ceilings) {
        final low = other.base(0);
        if (p.overlaps(other.part) && elevation - ceiling.board() < low + other.thickness
          && elevation + panel.thickness > low - (other.ceiling?.board() ?? 0))
          return Err('Overlapping ceilings #$id and #${other.id}');
      }
      level.ceilings.push(panel);
    }
    return Ok();
  }
}
