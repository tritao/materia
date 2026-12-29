package materia.framing;

import materia.bim.core.Roof;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.RoofTopology.RoofEdgeRole;
import materia.framing.RoofTopology.RoofFaceNode;
import std.collections.ReadonlyArray;
import std.text.StringBuilder;

struct InsulationPanel {
  public final index:Int;
  public final x:Float;
  public final y:Float;
  public final length:Float;
  public final width:Float;
  public final low:Float;
  public final high:Float;

  public function area():Float return length * width;
  public function volume():Float return area() * (low + high) / 2;
}

/** One right-handed frame, with its datum at the outer eave and Y running up the slope. */
class RoofCassette extends RoofFace {
  public final neighbor:Int;
  public final bearings:Array<EaveBearing> = [];
  public final rivets:Array<ConnectionPattern.Rivet> = [];
  public private(set) var lift:Float = 0;
  public final schedule:Array<MemberSchedule> = [];
  public final joint:RidgeJoint;
  public final cuts:Array<CassetteOpening> = [];
  public final panels:Array<InsulationPanel> = [];
  public static final edges:ReadonlyArray<String> = ["RAKE", "RAKE", "EAVE", "RIDGE"];

  public function supported():Bool return bearings.exists(b -> !b.high)
    && (neighbor != 0 || bearings.exists(b -> b.high));

  public static function problem(roof:Roof):Null<String> {
    final s = roof.spec;
    if (s.cassettePattern == "") return null;
    if (!LatticeJoist.patterns().contains(s.cassettePattern)) return 'Unknown cassette pattern on #${s.id}';
    if (s.assembly != null || (s.form == "mono" && roof.panels != null) || (s.form != "gable" && s.form != "mono")
      || roof.surface.faces.length != (s.form == "mono" ? 1 : 2)
      || roof.surface.faces.exists(face -> face.length != 4)) {
      return 'Roof #${s.id} needs a rectangular gable or mono roof without a layered assembly for cassettes';
    }
    final system = SteelPreset.DEFAULT;
    if (s.thickness < 2 * (system.flange * 1.05 + system.thickness + 2) || s.cassetteSpacing < system.web)
      return 'Insufficient cassette depth or joist spacing on #${s.id}';
    var setback = 0.0;
    if (s.form == "gable") {
      final joint = RidgeJoint(s.pitch, s.thickness, system);
      if (joint.leg <= joint.gauge * s.pitch / 100) return "Pitch too steep for the ridge closure";
      setback = joint.setback;
    }
    final graph = RoofTopology.from(roof);
    if (!graph.isRegularGableOrMono()) return 'Unsupported cassette face on #${s.id}';
    for (faceNode in graph.faces) {
      if (faceNode.length < 2 * system.flange || faceNode.width - setback < 2 * system.web)
        return 'Roof #${s.id} is too small for lattice joists';
    }
    return null;
  }

  public static function resolve(roof:Roof, ?building:materia.bim.core.Building):Array<RoofCassette> {
    if (roof.spec.cassettePattern == "") return [];
    final error = problem(roof);
    if (error != null) throw Exception(error);
    final graph = RoofTopology.from(roof);
    final units = [for (faceNode in graph.faces) RoofCassette(roof, faceNode)];
    if (building != null) {
      for (level in building.storeys) {
        if (level.id == roof.spec.level) {
          final network = level.wallNetwork();
          for (wall in level.walls) {
            if (wall.assembly.wallContribution != SteelFraming.ID || wall.vertical == roof.alongX()
              || wall.independent() || wall.neighbor != "") {
              continue;
            }
            for (u in units) {
              final distance = ((wall.x - u.origin.x) * u.y.x + (wall.y - u.origin.y) * u.y.y) / u.normal.z;
              final high = u.neighbor == 0 && distance > u.width * u.normal.z / 2;
              final outer = wall.faceDepth((wall.vertical ? u.y.x > 0 : u.y.y < 0) != high);
              final edge = high ? u.width * u.normal.z - distance : distance;
              if (Math.abs(edge - outer - roof.spec.overhang) > 0.001) continue;
              SteelFraming.preset(wall);
              final extension = SteelFraming.frameExtensions(wall, level, network);
              u.bearings.push(EaveBearing(u, wall, distance, extension, high));
            }
          }
        }
      }
    }
    final supported = units.exists(u -> u.bearings.length > 0);
    for (unit in units) unit.frame(supported);
    return units;
  }

  function new(roof:Roof, faceNode:RoofFaceNode) {
    super(roof, faceNode.index, roof.spec.id + "/cassette/" + faceNode.index, faceNode);
    final ridges = faceNode.edgesByRole(Ridge);
    neighbor = ridges.length > 0 ? (ridges[0].neighborFace ?? 0) : 0;
    origin = {x: origin.x, y: origin.y, z: origin.z + roof.spec.thickness};
    joint = RidgeJoint(Math.abs(roof.spec.pitch).toInt(), roof.spec.thickness, SteelPreset.DEFAULT);
  }

  function frame(supported:Bool):Void {
    if (roof.spec.cassetteCover != null) {
      lift = roof.spec.frameTop() - roof.spec.thickness;
      origin = {x: origin.x, y: origin.y, z: origin.z + lift};
    } else if (supported) {
      // Both slopes must move together. The cassette depth is normal to the roof.
      lift = (roof.spec.thickness + EaveBearing.clearance) / normal.z - roof.spec.thickness;
      origin = {x: origin.x, y: origin.y, z: origin.z + lift};
    }
    final inset = bearings.find(b -> !b.high)?.row ?? 0.0;
    final web = SteelPreset.DEFAULT.web;
    final last = bearings.find(b -> b.high)?.row ?? (width - web - (if (neighbor == 0) 0 else joint.setback));
    for (bearing in bearings) {
      if (Math.abs(bearing.row - (bearing.high ? last : inset)) > 0.001)
        throw Exception('Misaligned support walls on $id');
    }
    final spacing = roof.spec.cassetteSpacing;
    for (opening in roof.openings) {
      final cut = CassetteOpening.project(this, opening);
      if (cut != null) cuts.push(cut);
    }
    final rows = cuts.length > 0 ? CassetteOpening.frame(this, inset, last) : LatticeJoist.rows(SteelPreset.DEFAULT, {
      length: length,
      width: last + web - inset,
      depth: roof.spec.thickness,
      spacing: spacing,
      pitch: 600,
      pattern: roof.spec.cassettePattern,
      inset: inset,
      ridge: neighbor != 0
    });
    for (entry in rows) schedule.push(entry);
    for (i in 1...Math.ceil(inset / spacing)) {
      for (entry in LatticeJoist.resolve(SteelPreset.DEFAULT, length, roof.spec.thickness, 600,
        roof.spec.cassettePattern, {slot: "tail" + i, offset: inset - i * spacing})) {
        schedule.push(entry);
      }
    }
    if (neighbor == 0) {
      for (i in 1...Math.ceil((width - last - web) / spacing)) {
        for (entry in LatticeJoist.resolve(SteelPreset.DEFAULT, length, roof.spec.thickness, 600,
          roof.spec.cassettePattern, {slot: "high-tail" + i, offset: last + i * spacing})) {
          schedule.push(entry);
        }
      }
    }
    for (bearing in bearings) bearing.append(schedule, joint.gauge);
    if (neighbor != 0) joint.append(schedule, length, width, roof.spec.thickness);
    if (roof.spec.cassetteCover != null) return;
    final end = width - (neighbor == 0 ? 0 : joint.epsTrim);
    for (row in 0...Math.ceil(end / 2400)) {
      for (column in 0...Math.ceil(length / 1200)) {
        final u = column * 1200.0;
        final v = row * 2400.0;
        final finish = Math.min(end, v + 2400);
        insulation(u, v, Math.min(u + 1200, length), finish, 0);
      }
    }
  }

  function insulation(l:Float, b:Float, r:Float, h:Float, index:Int):Void {
    if (r - l < 0.001 || h - b < 0.001) return;
    for (i in index...cuts.length) {
      final cut = cuts[i];
      if (cut.left >= r || cut.right <= l || cut.low >= h || cut.high <= b) continue;
      insulation(l, b, r, cut.low, i + 1);
      insulation(l, cut.high, r, h, i + 1);
      insulation(l, Math.max(b, cut.low), cut.left, Math.min(h, cut.high), i + 1);
      insulation(cut.right, Math.max(b, cut.low), r, Math.min(h, cut.high), i + 1);
      return;
    }
    panels.push(InsulationPanel(panels.length + 1, l, b, r - l, h - b, 20 + 0.015 * b, 20 + 0.015 * h));
  }

  public static function report(units:Array<RoofCassette>):String {
    final csv = StringBuilder();
    csv.append("cassette,neighbor,edges,origin_x,origin_y,origin_z,x_x,x_y,x_z,y_x,y_y,y_z,n_x,n_y,n_z,length_mm,width_mm,depth_mm,spacing_mm,panel,x_mm,y_mm,panel_length_mm,panel_width_mm,low_mm,high_mm,setback_mm,eps_trim_mm,gauge_mm,leg_mm,bevel_deg,lift_mm,bearing_row_mm,high_bearing_row_mm\n");
    for (u in units) {
      final axes = [
        u.origin.x,
        u.origin.y,
        u.origin.z,
        u.x.x,
        u.x.y,
        u.x.z,
        u.y.x,
        u.y.y,
        u.y.z,
        u.normal.x,
        u.normal.y,
        u.normal.z,
        u.length,
        u.width
      ].join(",");
      final other = u.neighbor == 0 ? "" : u.roof.spec.id + "/cassette/" + u.neighbor;
      final low = u.bearings.find(b -> !b.high);
      final high = u.bearings.find(b -> b.high);
      final prefix =
        '${SteelFraming.quote(u.id)},${SteelFraming.quote(other)},${u.neighbor == 0 ? "RAKE/RAKE/EAVE/HIGH" : edges.join("/")},$axes,'
        + '${u.roof.spec.thickness},${u.roof.spec.cassetteSpacing},';
      final suffix =
        '${u.neighbor == 0 ? 0 : u.joint.setback},${u.neighbor == 0 || u.panels.length == 0 ? 0 : u.joint.epsTrim},${u.joint.gauge},${u.neighbor == 0 ? 0 : u.joint.leg},${u.joint.angle},${u.lift},'
        + (low == null ? "" : '${low.row}') + "," + (high == null ? "" : '${high.row}') + '\n';
      if (u.panels.length == 0) csv.append(prefix + ",,,,,,," + suffix);
      for (p in u.panels)
        csv.append(prefix + '${p.index},${p.x},${p.y},${p.length},${p.width},${p.low},${p.high},' + suffix);
    }
    return csv.toString();
  }
}
