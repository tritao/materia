package materia.framing;

import materia.bim.core.Slab;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallContribution.WallSection;
import materia.framing.FramingMachining.MachiningOperation;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.SteelFraming.CutMember;

/** Placement metadata for a single lattice joist row. */
typedef LatticePlacement = {
  ?slot:String,
  ?offset:Float,
  ?ridge:Bool
}

/** Layout dimensions and pattern for a row of lattice joists. */
typedef LatticeRowSpec = {
  length:Float,
  width:Float,
  depth:Float,
  spacing:Float,
  pitch:Float,
  pattern:String,
  ?inset:Float,
  ?ridge:Bool
}

/** FreeCAD C+C lattice elevations. The cut origin of a diagonal is on its web. */
class LatticeJoist {
  public static function present(building:materia.bim.core.Building):Bool
    return building.roofs.exists(r -> r.spec.cassettePattern != "")
      || building.storeys.exists(level -> level.slabs.exists(panel -> panel.latticePattern != ""));

  public static function patterns():Array<String> return ["PRATT", "HOWE", "WARREN"];

  public static function problem(panel:Slab, system:SteelPreset):Null<String> {
    if (!patterns().contains(panel.latticePattern)) return "Unknown lattice pattern";
    if (panel.part.depth < 2 * system.web || panel.joistSpacing < system.web)
      return 'Insufficient width or spacing for lattice joists on #${panel.id}';
    if (panel.part.width < 2 * system.flange || panel.braceSpacing < 4 * system.flange
      || panel.latticeDepth < 2 * (system.flange * 1.05 + system.thickness + 2)) {
      return 'Insufficient room for lattice bracing on #${panel.id}';
    }
    return null;
  }

  public static function floor(panel:Slab, system:SteelPreset):Array<MemberSchedule> {
    final error = problem(panel, system);
    if (error != null) throw Exception(error);
    return rows(system, {
      length: panel.part.width,
      width: panel.part.depth,
      depth: panel.latticeDepth,
      spacing: panel.joistSpacing,
      pitch: panel.braceSpacing,
      pattern: panel.latticePattern
    });
  }

  public static function rows(system:SteelPreset, spec:LatticeRowSpec):Array<MemberSchedule> {
    final width = spec.width;
    final spacing = spec.spacing;
    final inset = spec.inset ?? 0.0;
    final ridge = spec.ridge ?? false;
    if (width < 2 * system.web || spacing < system.web) throw Exception("Invalid lattice row spacing or width");
    final result:Array<MemberSchedule> = [];
    function append(slot:String, y:Float):Void {
      for (entry in resolve(system, spec.length, spec.depth, spec.pitch, spec.pattern, {
        slot: slot,
        offset: y + inset,
        ridge: ridge && slot == "end"
      })) {
        result.push(entry);
      }
    }
    append("start", 0);
    var index = 1;
    while (index * spacing < width - 2 * system.web) {
      append('${index}', index * spacing);
      index++;
    }
    append("end", width - system.web);
    return result;
  }

  public static function resolve(system:SteelPreset, span:Float, depth:Float, spacing:Float,
      pattern:String, ?placement:LatticePlacement):Array<MemberSchedule> {
    final slot = placement?.slot ?? "start";
    final offset = placement?.offset ?? 0.0;
    final ridge = placement?.ridge ?? false;
    final f = system.flange;
    final t = system.thickness;
    if (!patterns().contains(pattern) || span < 2 * f || spacing < 4 * f || depth < 2 * (f * 1.05 + t + 2))
      throw Exception("Invalid lattice joist dimensions or pattern");
    final panel = "lattice/" + slot;
    final members:Array<CutMember> = [];
    final stations:Array<Float> = [];
    function piece(id:String, label:String, role:String, x:Float, z:Float, length:Float,
        horizontal:Bool, flipped:Bool, rise:Float = 0):Void {
      final section = WallSection(t, system.lip, horizontal, flipped);
      final item = WallComponent(panel + "/" + id, label, x, z, horizontal ? length : f,
        horizontal ? f : length, system.web, section, offset + system.web / 2);
      members.push(CutMember(item, system.profile, length, role, z, flipped, panel, lattice: true,
        braceRise: rise));
    }
    function post(x:Float, key:String):Void {
      stations.push(x);
      piece("post/" + key, "Lattice post", "stud", x, t, depth - 2 * t, false, key == "end");
    }
    post(0, "start");
    SteelFraming.intermediate(span - f, spacing, f, (x, key) -> {
      // A ridge return is riveted at the clear bay centre. A short last bay
      // puts that rivet through the diagonal tip. Share the remaining span
      // between the last two bays, preserving post IDs and maximum pitch.
      final end = span - f;
      final balance = ridge && end - x < 4 * f;
      post(balance ? (stations[stations.length - 1] + end) / 2 : x, key == "end" ? "mid" : key);
    });
    post(span - f, "end");
    piece("bottom-track", "Lower chord", "bottom-track", 0, 0, span, true, false);
    piece("top-track", "Upper chord", "top-track", 0, depth - f, span, true, true);
    final schedule = FramingMachining.resolve(members, f, t);
    final bevel = f / 3;
    final inset = f / 2 + bevel;
    final low = t + f / 2;
    for (i in 1...stations.length) {
      final up = pattern == "HOWE" || (pattern == "WARREN" && i % 2 == 1);
      final x = stations[i - 1] + f + (up ? 0 : inset);
      final run = stations[i] - (up ? inset : 0) - x;
      final rise = up ? depth - low : low - depth;
      final length = Math.sqrt(run * run + rise * rise);
      piece("brace/" + i, "Diagonal brace", "diagonal-brace", x, up ? low : depth, length, false, false, rise);
      schedule.push(MemberSchedule(members[members.length - 1], [
        MachiningOperation(Chamfer, 0, length: bevel),
        MachiningOperation(Chamfer, length - bevel, length: bevel, reversed: true)
      ]));
    }
    return schedule;
  }
}
