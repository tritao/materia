package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallNetwork.WallJunction;
import materia.drawing.Sheet;
import materia.drawing.Sheet.Viewport;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.GeneralRoofFraming.DormerFrame;
import materia.framing.GeneralRoofFraming.EndCut;
import materia.framing.GeneralRoofFraming.RoofFrameMember;
import materia.framing.RoofTopology.RoofFaceNode;

private typedef TrussSheetSpec = {
  final label:String;
  final host:String;
  final span:Float;
  final depth:Float;
  final pattern:String;
  final profile:String;
  final spacing:Int;
  final ?panel:String;
}

/** Printable floor plans and wall elevations from the same member schedule as the machining CSV. */
class FabricationSheets {
  static inline final studInk = "#dbe6ed";
  static inline final trackInk = "#a9c2cf";
  static inline final ghostInk = "#70838c";
  static inline final cutInk = "#9c3827";

  public static function pages(building:Building, ?resolved:ResolvedFraming):Array<Sheet> {
    final result = resolved ?? ResolvedFraming(building);
    result.requireSnapshot(building);
    final sheets:Array<Sheet> = [];
    for (host in result.hosts()) {
      if (host.source is WallHost(wall)) {
        sheets.push(elevation(building.label, wall.storey, wall.wall, wall.schedule, wall.junctions));
      }
    }
    for (run in result.walls) {
      final anchors = result.anchors.filter(a -> a.run.wall.id == run.wall.id);
      for (i in 0...Math.ceil(anchors.length / 10))
        sheets.push(anchorDetail(building.label, anchors.slice(i * 10, i * 10 + 10), i + 1));
    }
    for (host in result.hosts()) {
      if (host.source is FloorHost(floor)) {
        sheets.push(floorPlan(building.label, floor, result.bearings.filter(a -> a.spec.frame == floor.panel.id)));
        if (floor.panel.latticePattern != "") sheets.push(latticeElevation(building.label, floor));
      }
    }
    for (i in 0...Math.ceil(result.dowels.length / 12))
      sheets.push(dowelDetail(building.label, result.dowels.slice(i * 12, i * 12 + 12), i + 1));
    for (host in result.roofs()) {
      switch host.source {
        case CassetteHost(unit):
          final spec = unit.roof.spec;
          final label = spec.label + " / Cassette " + unit.index;
          if (unit.neighbor != 0 && unit.index == 1) sheets.push(ridgeDetail(building.label, unit));
          for (bearing in unit.bearings) {
            sheets.push(eaveDetail(building.label, unit, bearing));
            sheets.push(tieDetail(building.label, unit, bearing));
          }
          sheets.push(cassettePlan(building.label, label, unit));
          sheets.push(trussSheet(building.label, {
            label: label,
            host: unit.id,
            span: unit.length,
            depth: spec.thickness,
            pattern: spec.cassettePattern,
            profile: SteelPreset.DEFAULT.profile,
            spacing: 600
          }, unit.schedule));
          for (entry in unit.schedule) {
            final m = entry.member;
            if (m.role != "bottom-track" || !m.panel.startsWith("lattice/short/")) continue;
            final local = [for (e in unit.schedule) if (e.member.panel == m.panel)
              e.with(member: e.member
              .with(component: e.member.component.with(along: e.member.component.along - m.component.along)))];
            sheets.push(trussSheet(building.label, {
              label: label + " / " + m.panel,
              host: unit.id + "/" + m.panel,
              span: m.length,
              depth: spec.thickness,
              pattern: spec.cassettePattern,
              profile: SteelPreset.DEFAULT.profile,
              spacing: 600,
              panel: m.panel
            }, local));
          }
        case GeneralRoofHost(roofFrame):
          sheets.push(generalRoofPlan(building.label, roofFrame));
          for (face in roofFrame.topology.faces) sheets.push(generalRoofFaceSheet(building.label, roofFrame, face));
          for (dormer in roofFrame.dormers) sheets.push(generalRoofDormerSheet(building.label, roofFrame, dormer));
          final perPage = 20;
          final totalPages = Math.max(1, Math.ceil(roofFrame.members.length / perPage)).toInt();
          for (page in 0...totalPages) {
            final slice = roofFrame.members.slice(page * perPage, (page + 1) * perPage);
            if (slice.length > 0) {
              sheets.push(generalRoofSchedule(building.label, roofFrame, slice, page + 1,
                totalPages));
            }
          }
        case WallHost(_) | FloorHost(_):
      }
    }
    return sheets;
  }

  static function roofMemberInk(m:RoofFrameMember):String return switch m.role {
    case RidgeBeam | HipRafter | ValleyRafter | SeamRafter: cutInk;
    case EaveTrack | RakeTrack | HighEaveTrack: trackInk;
    case DormerCheekStud | DormerCheekTrack | DormerFrontStud | DormerFrontTrack | DormerFrontJamb
      | DormerFrontHeader | DormerFrontSill | DormerRafter | DormerRoofTrack:
      Sheet.accent;
    case CommonRafter | JackRafter | TrimmerRafter | OpeningHeader: studInk;
  }

  static function roofMemberStroke(m:RoofFrameMember):Float return switch m.role {
    case RidgeBeam | HipRafter | ValleyRafter | SeamRafter: 0.75;
    case EaveTrack | RakeTrack | HighEaveTrack | TrimmerRafter | OpeningHeader: 0.5;
    case DormerCheekStud | DormerCheekTrack | DormerFrontStud | DormerFrontTrack | DormerFrontJamb
      | DormerFrontHeader | DormerFrontSill | DormerRafter | DormerRoofTrack:
      0.45;
    case CommonRafter | JackRafter: 0.35;
  }

  static function formatEndCut(cut:EndCut):String return switch cut.kind {
    case Square: "SQUARE";
    case Plumb: 'PLUMB ${number(cut.plumbDeg)}°';
    case Mitre: 'MITRE ${number(cut.bevelDeg)}°';
    case CompoundBevel: 'BEVEL ${number(cut.plumbDeg)}°/${number(cut.bevelDeg)}°';
  }

  static function generalRoofPlan(project:String, rf:GeneralRoofFraming):Sheet {
    final id = rf.id + "-plan";
    final spec = rf.roof.spec;
    final paper = Sheet(id, project, spec.label + " / Roof framing plan", id.toUpperCase(), "A3", false);
    var minX = Math.POSITIVE_INFINITY;
    var maxX = Math.NEGATIVE_INFINITY;
    var minY = Math.POSITIVE_INFINITY;
    var maxY = Math.NEGATIVE_INFINITY;
    for (face in rf.topology.faces) {
      for (pt in face.worldPolygon) {
        minX = Math.min(minX, pt.x);
        maxX = Math.max(maxX, pt.x);
        minY = Math.min(minY, pt.y);
        maxY = Math.max(maxY, pt.y);
      }
    }
    for (m in rf.members) {
      for (pt in [m.start, m.end]) {
        minX = Math.min(minX, pt.x);
        maxX = Math.max(maxX, pt.x);
        minY = Math.min(minY, pt.y);
        maxY = Math.max(maxY, pt.y);
      }
    }
    if (!minX.isFinite()) {
      minX = 0;
      maxX = 1000;
      minY = 0;
      maxY = 1000;
    }
    final scale = drawingScale(Math.max(100, maxX - minX), Math.max(100, maxY - minY));
    final view = Viewport("roof-plan", "General roof framing plan / world XY in mm", 16, 43, scale,
      {left: minX, bottom: minY, right: maxX, top: maxY}, {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    final ridges = rf.membersByRole(RidgeBeam).length;
    final hips = rf.membersByRole(HipRafter).length;
    final valleys = rf.membersByRole(ValleyRafter).length;
    final rafters = rf.membersByRole(CommonRafter).length + rf.membersByRole(JackRafter).length;
    paper.marks.push(Label(210, 19, spec.label + " / General roof framing plan", 5.5, Sheet.dark));
    paper.marks.push(Label(210, 28,
      '${spec.pitch}% pitch / ${rf.preset.profile} / ${rf.topology.faces.length} faces / ${rf.members.length} members / '
      + '${number(rf.totalKg())} kg', 3.2, Sheet.accent));
    paper.marks.push(Label(210, 35,
      '$ridges ridge / $hips hip / $valleys valley / $rafters rafters & jacks / '
      + '${rf.dormers.length} dormers / ${rf.penetrations.length} penetrations / ${rf.connections.length} fixings',
      3.0, Sheet.dark));
    for (face in rf.topology.faces) {
      view.marks.push(Polygon([for (pt in face.worldPolygon) {x: view.px(pt.x), y: view.py(pt.y)}], "#f5efdd", 0.2));
    }
    for (m in rf.members) {
      view.marks.push(Line(view.px(m.start.x), view.py(m.start.y), view.px(m.end.x), view.py(m.end.y),
        roofMemberInk(m), roofMemberStroke(m)));
    }
    for (conn in rf.connections) {
      final px = view.px(conn.point.x);
      final py = view.py(conn.point.y);
      view.marks.push(Line(px - 0.8, py, px + 0.8, py, cutInk, 0.3));
      view.marks.push(Line(px, py - 0.8, px, py + 0.8, cutInk, 0.3));
    }
    for (face in rf.topology.faces) {
      var cx = 0.0;
      var cy = 0.0;
      for (pt in face.worldPolygon) {
        cx += pt.x;
        cy += pt.y;
      }
      cx /= face.worldPolygon.length;
      cy /= face.worldPolygon.length;
      view.label(view.px(cx), view.py(cy), 'F${face.index}', 3.0, 24, Sheet.accent);
    }
    dimension(view, minX, maxX, view.py(minY) + 10);
    depthDimension(view, maxX, maxY - minY);
    return paper;
  }

  static function generalRoofFaceSheet(project:String, rf:GeneralRoofFraming, face:RoofFaceNode):Sheet {
    final id = rf.id + "-face-" + face.index;
    final spec = rf.roof.spec;
    final paper = Sheet(id, project, spec.label + " / Face " + face.index, id.toUpperCase(), "A3", false);
    final faceMembers = rf.membersOnFace(face.index);
    final borderJoints:Array<RoofFrameMember> = [];
    for (ref in face.edges) {
      final joint = rf.jointMemberForEdge(ref.edgeIndex);
      if (joint != null && joint.faceIndex != face.index && !borderJoints.contains(joint)) borderJoints.push(joint);
    }
    var minU = 0.0;
    var maxU = face.length;
    var minV = 0.0;
    var maxV = face.width;
    function expand(m:RoofFrameMember):Void {
      for (pt in [m.start, m.end]) {
        final local = face.toLocal(pt);
        minU = Math.min(minU, local.x);
        maxU = Math.max(maxU, local.x);
        minV = Math.min(minV, local.y);
        maxV = Math.max(maxV, local.y);
      }
    }
    for (m in faceMembers) expand(m);
    for (m in borderJoints) expand(m);
    final scale = drawingScale(Math.max(100, maxU - minU), Math.max(100, maxV - minV));
    final view = Viewport("roof-face", 'Face ${face.index} developed slope / dimensions in mm', 16, 43, scale,
      {left: minU, bottom: minV, right: maxU, top: maxV}, {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    paper.marks.push(Label(210, 19, '${spec.label} / Face ${face.index} (${number(face.pitchDeg)}° slope)', 5.5,
      Sheet.dark));
    paper.marks.push(Label(210, 28,
      '${faceMembers.length} owned members / ${number(face.length)} x ${number(face.width)} mm developed / '
      + 'Area ${number(face.area / 1e6)} m² / ${rf.preset.profile}', 3.2, Sheet.accent));
    paper.marks.push(Label(210, 35,
      'U along eave / V up slope / See ${rf.id}-schedule for full end-cut angles and machining holes', 3.0,
      Sheet.dark));
    view.marks.push(Polygon([for (p in face.localPolygon) {x: view.px(p.u), y: view.py(p.v)}], "#f5efdd", 0.25));
    for (opening in face.openings) {
      view.rect(opening.minU, opening.minV, opening.maxU, opening.maxV, "#ffffff", 0.25);
      view.label(view.px(opening.centerU), view.py(opening.centerV), "#" + opening.id + " / clear", 2.8,
        Math.max(12, opening.width() / scale), cutInk);
    }
    for (m in borderJoints) {
      final a = face.toLocal(m.start);
      final b = face.toLocal(m.end);
      view.marks.push(Line(view.px(a.x), view.py(a.y), view.px(b.x), view.py(b.y), ghostInk, 0.55));
    }
    final memberIds:Map<String, Bool> = [];
    for (m in faceMembers) {
      memberIds.set(m.id, true);
      final a = face.toLocal(m.start);
      final b = face.toLocal(m.end);
      view.marks.push(Line(view.px(a.x), view.py(a.y), view.px(b.x), view.py(b.y),
        roofMemberInk(m), roofMemberStroke(m)));
      final mx = view.px((a.x + b.x) / 2);
      final my = view.py((a.y + b.y) / 2);
      final mark = m.toMemberSchedule().member.mark();
      if (Math.abs(a.x - b.x) < Math.abs(a.y - b.y)) {
        final room = Math.abs(b.y - a.y) / scale;
        if (room >= 12) view.marks.push(VerticalLabel(mx + 1.8, my, mark, 2.0, Sheet.dark));
      } else {
        view.label(mx, my - 1.6, mark, 2.1, Math.max(8, Math.abs(b.x - a.x) / scale));
      }
    }
    for (conn in rf.connections) {
      if (!memberIds.exists(conn.firstMember) && !memberIds.exists(conn.secondMember)) continue;
      final local = face.toLocal(conn.point);
      final px = view.px(local.x);
      final py = view.py(local.y);
      view.marks.push(Line(px - 0.9, py, px + 0.9, py, cutInk, 0.35));
      view.marks.push(Line(px, py - 0.9, px, py + 0.9, cutInk, 0.35));
    }
    dimension(view, 0, face.length, view.py(minV) + 10);
    depthDimension(view, maxU, maxV - minV);
    return paper;
  }

  static function generalRoofDormerSheet(project:String, rf:GeneralRoofFraming, dormer:DormerFrame):Sheet {
    final id = rf.id + "-dormer-" + dormer.id;
    final spec = rf.roof.spec;
    final paper = Sheet(id, project, spec.label + " / Dormer #" + dormer.id, id.toUpperCase(), "A3", false);
    final face = rf.topology.face(dormer.faceIndex);
    final members = rf.membersForOpening(dormer.id);
    var minU = Math.POSITIVE_INFINITY;
    var maxU = Math.NEGATIVE_INFINITY;
    var minV = Math.POSITIVE_INFINITY;
    var maxV = Math.NEGATIVE_INFINITY;
    var minZ = Math.POSITIVE_INFINITY;
    var maxZ = Math.NEGATIVE_INFINITY;
    for (m in members) {
      for (pt in [m.start, m.end]) {
        final local = face.toLocal(pt);
        minU = Math.min(minU, local.x);
        maxU = Math.max(maxU, local.x);
        minV = Math.min(minV, local.y);
        maxV = Math.max(maxV, local.y);
        minZ = Math.min(minZ, pt.z);
        maxZ = Math.max(maxZ, pt.z);
      }
    }
    if (!minU.isFinite()) {
      minU = 0;
      maxU = 1000;
      minV = 0;
      maxV = 1000;
      minZ = 0;
      maxZ = 1000;
    }
    final frontW = Math.max(100, maxU - minU);
    final sideW = Math.max(100, maxV - minV);
    final rise = Math.max(100, maxZ - minZ);
    final frontScale = Math.ceil(Math.max(5, Math.max(frontW / 145, rise / 70)));
    final sideScale = Math.ceil(Math.max(5, Math.max(sideW / 145, rise / 70)));
    final frontView = Viewport("dormer-front", "Front elevation (U-Z) / mm", 16, 40, frontScale,
      {left: minU, bottom: minZ, right: maxU, top: maxZ}, {extraRight: 18, extraBottom: 12});
    final sideView = Viewport("dormer-side", "Cheek elevation (V-Z) / mm", 212, 40, sideScale,
      {left: minV, bottom: minZ, right: maxV, top: maxZ}, {extraRight: 18, extraBottom: 12});
    paper.views.push(frontView);
    paper.views.push(sideView);
    paper.marks.push(Label(210, 19, '${spec.label} / Dormer #${dormer.id} framing detail', 5.5, Sheet.dark));
    paper.marks.push(Label(210, 28,
      'Host face F${dormer.faceIndex} / ${members.length} members / ${rf.preset.profile} / '
      + '${dormer.cheekMembers.length} cheek, ${dormer.frontMembers.length} front, ${dormer.roofMembers.length} roof',
      3.2, Sheet.accent));
    for (m in members) {
      final a = face.toLocal(m.start);
      final b = face.toLocal(m.end);
      final ink = roofMemberInk(m);
      final stroke = roofMemberStroke(m);
      frontView.marks.push(Line(frontView.px(a.x), frontView.py(m.start.z), frontView.px(b.x), frontView.py(m.end.z),
        ink, stroke));
      sideView.marks.push(Line(sideView.px(a.y), sideView.py(m.start.z), sideView.px(b.y), sideView.py(m.end.z),
        ink, stroke));
    }
    final top = Math.max(frontView.y + frontView.height, sideView.y + sideView.height) + 12;
    paper.marks.push(Label(210, top,
      'Trimmers: ${dormer.trimmers.length}   /   Headers: ${dormer.headers.length}   /   '
      + 'Cheek members: ${dormer.cheekMembers.length}   /   Front wall: ${dormer.frontMembers.length}   /   '
      + 'Dormer roof: ${dormer.roofMembers.length}', 3.4, Sheet.dark));
    final cols = [44, 132, 206, 250, 294, 344, 384];
    final maxRows = Math.max(0, Math.floor((254 - (top + 16)) / 8)).toInt();
    final shown = Math.min(members.length, maxRows).toInt();
    if (shown > 0) {
      function row(y:Float, cells:Array<String>, ink:String):Void {
        for (i in 0...cells.length) paper.marks.push(Label(cols[i], y, cells[i], 2.7, ink));
        paper.marks.push(Line(18, y + 3.2, 402, y + 3.2, ghostInk, 0.14));
      }
      row(top + 9, ["Mark", "Member ID", "Role", "Cut mm", "Start cut", "End cut", "Holes"], Sheet.accent);
      for (i in 0...shown) {
        final m = members[i];
        row(top + 17 + i * 8, [
          m.toMemberSchedule().member.mark(),
          m.id,
          m.role,
          number(m.length),
          formatEndCut(m.startCut),
          formatEndCut(m.endCut),
          '${m.operations.length}'
        ], Sheet.dark);
      }
      if (shown < members.length) {
        paper.marks.push(Label(210, 260,
          'Showing $shown of ${members.length} dormer members. See ${rf.id}-schedule sheets for complete cut list.',
          2.9, Sheet.accent));
      }
    }
    return paper;
  }

  static function generalRoofSchedule(project:String, rf:GeneralRoofFraming, members:Array<RoofFrameMember>, page:Int,
      totalPages:Int):Sheet {
    final id = rf.id + "-schedule-" + page;
    final spec = rf.roof.spec;
    final paper = Sheet(id, project, spec.label + " / Cut schedule " + page + " of " + totalPages,
      id.toUpperCase(), "A3", false);
    paper.marks.push(Label(210, 20, '${spec.label} / General roof cut schedule ($page / $totalPages)', 5.5,
      Sheet.dark));
    paper.marks.push(Label(210, 30,
      '${rf.id} / ${rf.preset.profile} / ${rf.members.length} total members / ${rf.connections.length} fixings / mm',
      3.3, Sheet.accent));
    final cols = [46, 134, 212, 254, 290, 332, 372, 396];
    function row(y:Float, cells:Array<String>, ink:String):Void {
      for (i in 0...cells.length) paper.marks.push(Label(cols[i], y, cells[i], 2.7, ink));
      paper.marks.push(Line(18, y + 3.5, 404, y + 3.5, ghostInk, 0.15));
    }
    row(44, ["Mark", "Member ID", "Role", "Profile", "Cut mm", "Start cut", "End cut", "Holes"], Sheet.accent);
    for (i in 0...members.length) {
      final m = members[i];
      row(54 + i * 9.5, [
        m.toMemberSchedule().member.mark(),
        m.id,
        m.role,
        m.profile,
        number(m.length),
        formatEndCut(m.startCut),
        formatEndCut(m.endCut),
        '${m.operations.length}'
      ], Sheet.dark);
    }
    paper.marks.push(Label(210, 254,
      "End cuts show plumb / bevel degrees. Verify compound mitre angles, bearings and fixings before fabrication.",
      3.1, cutInk));
    return paper;
  }

  static function dowelDetail(project:String, pins:Array<ConcreteJoint>, page:Int):Sheet {
    final id = "dowels-" + page;
    final paper = Sheet(id, project, "Concrete joints", id.toUpperCase(), "A3", false);
    paper.marks.push(Label(210, 20, "Beam and column dowels / world coordinates in mm", 6, Sheet.dark));
    paper.marks.push(Label(90, 52, "Joint section along drill axis / 1:2", 3.6, Sheet.accent));
    final cx = 90;
    final cy = 115;
    final depth = ConcreteJoint.drill / 2;
    final half = ConcreteJoint.embed / 2;
    for (side in [-1, 1]) {
      final y = cy + side * ConcreteJoint.hole / 4;
      paper.marks.push(Line(cx - depth, y, cx + depth, y, Sheet.dark, 0.5));
      paper.marks.push(Line(cx, y, cx, cy + side * 36, Sheet.dark, 0.5));
      final x = cx + side * depth;
      paper.marks.push(Line(x, cy - 5, x, cy + 5, Sheet.dark, 0.5));
    }
    paper.marks.push(Line(cx - half, cy, cx + half, cy, cutInk, ConcreteJoint.diameter / 2));
    paper.marks.push(Label(cx, 166, ConcreteJoint.label, 3.8, Sheet.dark));
    paper.marks.push(Label(cx, 179, "Bore " + ConcreteJoint.hole + " / depth " + ConcreteJoint.drill + " each face",
      3.5, Sheet.accent));
    paper.marks.push(Label(cx, 192, "Embed " + ConcreteJoint.embed + " each side", 3.5, Sheet.accent));
    final columns = [213, 279, 314, 349, 384];
    for (i in 0...5) paper.marks.push(Label(columns[i], 47, ["Dowel ID", "Axis", "X", "Y", "Z"][i], 3.7, Sheet.accent));
    for (i in 0...pins.length) {
      final p = pins[i];
      final values = [p.id, p.axis.toUpperCase(), number(p.x), number(p.y), number(p.z)];
      for (j in 0...5) paper.marks.push(Label(columns[j], 61 + 13 * i, values[j], 3.1, Sheet.dark));
    }
    paper.marks.push(Label(210, 233,
      "See dowels.csv for both concrete targets. The origin of each dowel is the contact face.", 3.4, Sheet.accent));
    paper.marks.push(Label(210, 246,
      "Design study only. Verify loads, reinforcement, anchoring system and installation sequence before fabrication.",
      3.3, cutInk));
    return paper;
  }

  static function anchorDetail(project:String, anchors:Array<BaseAnchor>, page:Int):Sheet {
    final first = anchors[0];
    final wall = first.run.wall;
    final id = wall.id + "-base-" + page;
    final paper = Sheet(id, project, wall.label + " / Base connections", id.toUpperCase(), "A3", false);
    final system = SteelFraming.preset(wall);
    final concrete = first.concrete();
    final cx = 107.0;
    final cy = 115.0;
    final half = system.web / 2;
    final start = wall.vertical ? wall.bottom() : wall.left();
    function line(x:Float, y:Float, u:Float, v:Float, color:String, width:Float):Void
      paper.marks.push(Line(cx + x, cy + y, cx + u, cy + v, color, width));
    paper.marks.push(Label(210, 20, wall.label + " / " + (concrete ? "Foundation anchorage" : "Wall to steel floor"), 6,
      Sheet.dark));
    paper.marks.push(Label(210, 32, "Wall #" + wall.id + "  /  " + first.description() + "  /  mm", 3.7, Sheet.accent));
    paper.marks.push(Label(cx, 54, "First connection / section 1:1", 3.6, Sheet.dark));
    final offset = wall.vertical ? wall.x - first.x : first.y - wall.y;
    line(-half, -1, half, -1, Sheet.dark, 1);
    for (x in [-half, half]) line(x, -1, x, -system.flange, Sheet.dark, 1);
    if (concrete) {
      line(-half - 10, 0, offset - 6, 0, Sheet.accent, 0.5);
      line(offset + 6, 0, half + 10, 0, Sheet.accent, 0.5);
      for (x in [offset - 6, offset + 6]) line(x, 0, x, BaseAnchor.drillDepth, Sheet.accent, 0.35);
      line(offset - 6, 90, offset + 6, 90, Sheet.accent, 0.35);
      line(offset, -1, offset, first.lower, cutInk, first.diameter());
      line(offset - 12, -2.5, offset + 12, -2.5, cutInk, 2);
      line(offset - 9, -7.5, offset + 9, -7.5, cutInk, 8);
    } else {
      line(offset - 13, 1, offset + 13, 1, Sheet.accent, first.lower);
      line(offset, -3, offset, 3, cutInk, first.diameter());
      for (y in [-first.upper - 0.75, first.lower + 0.75]) line(offset - 4.5, y, offset + 4.5, y, cutInk, 1.5);
    }
    paper.marks.push(Label(cx, 220, concrete ? "12 bore / 90 deep / 80 embed" : "5.1 hole through both steel sheets",
      3.6, Sheet.accent));
    paper.marks.push(Label(298, 54, "Positions along wall from low " + (wall.vertical ? "Y" : "X") + " end", 3.6,
      Sheet.dark));
    paper.marks.push(Label(298, 66, "Along / transverse / supporting panel and part", 3.3, Sheet.accent));
    for (i in 0...anchors.length) {
      final a = anchors[i];
      paper.marks.push(Label(298, 80 + 13 * i, number((wall.vertical ? a.y : a.x) - start) + "  /  "
        + number(wall.vertical ? wall.x - a.x : a.y - wall.y) + "  /  " + a.supportId + " / " + a.target, 3.3,
        Sheet.dark));
    }
    paper.marks.push(Label(210, 236, "Positive transverse direction is " + (wall.vertical ? "west" : "north")
      + ". See anchors.csv for world coordinates and fastener IDs.", 3.4, Sheet.accent));
    paper.marks.push(Label(210, 248,
      "Design study only. Verify loads, substrate, edge distances, reinforcement and fastener selection before fabrication.",
      3.2, cutInk));
    return paper;
  }

  static function tieDetail(project:String, unit:RoofCassette, seat:EaveBearing):Sheet {
    final id = unit.id + "-tie-" + seat.wall.id;
    final paper = Sheet(id, project, seat.wall.label + " / Uplift ties", id.toUpperCase(), "A3", false);
    final tie = seat.tie;
    final foot = tie.points[1];
    final system = SteelFraming.track(seat.wall);
    final c = unit.normal.z;
    final s = unit.y.z;
    final tip = tie.points[4];
    final rise = (tip.y - foot.y) * s + (tip.z - foot.z) * c - EaveBearing.drop;
    final scale = Math.max(1, Math.ceil(Math.max(rise / 85, (unit.roof.spec.thickness * s + 90) / 220)));
    final cx = 114.0;
    final cy = 135.0;
    function point(y:Float, z:Float):{x:Float, y:Float} return {
      x: cx + (seat.high ? -1 : 1) * ((y - foot.y) * c - (z - foot.z) * s) / scale,
      y: cy + (EaveBearing.drop - (y - foot.y) * s - (z - foot.z) * c) / scale
    };
    paper.marks.push(Label(210, 21, seat.wall.label + " / Uplift tie UT", 6, Sheet.dark));
    paper.marks.push(Label(210, 32, unit.id + "   /   Section 1:" + scale + "   /   mm   /   Exterior to left", 3.5,
      Sheet.accent));
    final right = cx + system.web / scale;
    paper.marks.push(Line(cx, cy, right, cy, Sheet.dark, 0.6));
    for (x in [cx, right]) paper.marks.push(Line(x, cy, x, cy + system.flange / scale, Sheet.dark, 0.5));
    final a = point(seat.row, 0);
    final b = point(seat.row + SteelPreset.DEFAULT.web, 0);
    paper.marks.push(Line(a.x, a.y, b.x, b.y, Sheet.accent, 0.6));
    paper.marks.push(Polygon([for (v in tie.points) point(v.y, v.z)], trackInk, 0.25));
    for (r in unit.rivets) {
      if (r.id.contains("/uplift-tie/" + seat.wall.id + "/")
        && r.x < seat.tieStations[0] + EaveBearing.tieWidth) {
        final left = point(r.y - 5 * r.dy, r.z - 5 * r.dz);
        final end = point(r.y + 5 * r.dy, r.z + 5 * r.dz);
        paper.marks.push(Line(left.x, left.y, end.x, end.y, cutInk, 0.65));
      }
    }
    paper.marks.push(Label(65, cy + 10, "Top track flange", 3.2, Sheet.dark));
    paper.marks.push(Label(318, 87, "Lower chord web", 3.2, Sheet.accent));
    paper.marks.push(Label(210, 188,
      seat.tieStations.length + " ties / " + EaveBearing.tieWidth + " x " + number(tie.blank)
      + " nominal strip / " + unit.joint.gauge + " steel / " + number(tie.fold) + " degree inside fold", 3.5,
      Sheet.dark));
    paper.marks.push(Label(210, 198, EaveBearing.drop
      + " below wall top / Two 4.8 rivets in 5.1 holes per tie / See machining.csv for hole centres", 3.3, Sheet.dark));
    paper.marks.push(Label(210, 209, "UT starts along eave from local origin / wall #" + seat.wall.id, 3.3,
      Sheet.accent));
    for (i in 0...(Math.min(4, Math.ceil(seat.tieStations.length / 12))).toInt()) {
      paper.marks.push(Label(210, 217 + 7 * i,
        [for (x in seat.tieStations.slice(i * 12, i * 12 + 12)) number(x)].join("   /   "), 3, Sheet.dark));
    }
    paper.marks.push(Label(210, 248,
      "Design detail only. Check track anchorage, wall finishes, wind loads, spacing and tooling before fabrication.",
      3.2, cutInk));
    return paper;
  }

  static function eaveDetail(project:String, unit:RoofCassette, seat:EaveBearing):Sheet {
    final id = unit.id + "-eave-" + seat.wall.id;
    final paper = Sheet(id, project, seat.wall.label + " / Eave bearing", id.toUpperCase(), "A3", false);
    final spec = unit.roof.spec;
    final piece = seat.section;
    final c = unit.normal.z;
    final s = unit.y.z;
    final web = SteelFraming.track(seat.wall).web;
    final foot = piece.points[0];
    final top = piece.points[6];
    final rise = (top.y - foot.y) * s + (top.z - foot.z) * c;
    final scale = Math.max(1, Math.ceil(rise / 87));
    final cx = 180.0;
    final cy = 141.0;
    function point(y:Float, z:Float):{x:Float, y:Float} return {
      x: cx + ((y - foot.y) * c - (z - foot.z) * s - 20) / scale,
      y: cy - ((y - foot.y) * s + (z - foot.z) * c) / scale
    };
    paper.marks.push(Label(210, 21, seat.wall.label + " / Eave bearing ES", 6, Sheet.dark));
    paper.marks.push(Label(210, 32, unit.id + "   /   " + spec.pitch + "% pitch   /   Section 1:" + scale + "   /   mm",
      3.5, Sheet.accent));
    final left = cx - web / (2 * scale);
    final right = cx + web / (2 * scale);
    paper.marks.push(Line(left, cy, right, cy, Sheet.dark, 0.6));
    for (x in [left, right]) paper.marks.push(Line(x, cy, x, cy + 41 / scale, Sheet.dark, 0.5));
    final a = point(seat.row, 0);
    final b = point(seat.row + SteelPreset.DEFAULT.web, 0);
    paper.marks.push(Line(a.x, a.y, b.x, b.y, Sheet.accent, 0.6));
    paper.marks.push(Polygon([for (v in piece.points) point(v.y, v.z)], trackInk, 0.25));
    paper.marks.push(Label(75, cy + 9, "Wall top track / #" + seat.wall.id, 3.5, Sheet.dark));
    paper.marks.push(Label(79, cy - 24, "ES / " + unit.joint.gauge + " mm steel", 3.5, Sheet.accent));
    paper.marks.push(Label(346, 55, "Lower chord", 3.5, Sheet.accent));
    paper.marks.push(Label(210, 195, seat.stations.length + " seats / 40 x " + number(piece.blank)
      + " nominal strip / 40 foot / 90 and " + number(90 + unit.joint.angle) + " degree inside angles", 3.6,
      Sheet.dark));
    paper.marks.push(Label(210, 205, "Cassette lift " + number(unit.lift) + " / Bearing row starts " + number(seat.row)
      + " up slope / Seat starts along eave from local origin", 3.3, Sheet.dark));
    for (i in 0...Math.ceil(seat.stations.length / 12)) {
      paper.marks.push(Label(210, 215 + 7 * i,
        [for (x in seat.stations.slice(i * 12, i * 12 + 12)) number(x)].join("   /   "), 3, Sheet.dark));
    }
    for (r in unit.rivets) {
      if (r.id.contains("/eave-seat/" + seat.wall.id + "/")
        && r.x < seat.stations[0] + EaveBearing.clipLength) {
        final p1 = point(r.y - 4 * r.dy, r.z - 4 * r.dz);
        final p2 = point(r.y + 4 * r.dy, r.z + 4 * r.dz);
        paper.marks.push(Line(p1.x, p1.y, p2.x, p2.y, cutInk, 0.6));
      }
    }
    paper.marks.push(Label(210, 239,
      "Two 4.8 mm rivets per seat / 5.1 mm holes through foot and upper leg into matching webs", 3.3, Sheet.accent));
    paper.marks.push(Label(210, 250,
      "Design detail only. Verify loads, bearing, fasteners and bend allowances before fabrication.", 3.2, cutInk));
    return paper;
  }

  static function ridgeDetail(project:String, unit:RoofCassette):Sheet {
    final spec = unit.roof.spec;
    final joint = unit.joint;
    final id = spec.id + "-ridge";
    final paper = Sheet(id, project, spec.label + " / Ridge section", id.toUpperCase(), "A3", false);
    final c = unit.normal.z;
    final s = unit.y.z;
    final half = joint.setback * c + joint.leg * s + 20;
    final down = joint.setback * s + joint.leg * c + 10;
    final scale = Math.ceil(Math.max(1, Math.max(half / 165, down / 93)));
    final cx = 210.0;
    final cy = 54.0;
    paper.marks.push(Label(cx, 21, "Ridge connection / " + spec.pitch + "% pitch", 6, Sheet.dark));
    paper.marks.push(Label(cx, 31, "Section across ridge   1:" + scale + "   /   mm   /   one RT and one RC per face",
      3.2, Sheet.accent));
    paper.marks.push(Line(cx, cy - 10, cx, cy + down / scale, ghostInk, 0.16));
    for (side in [-1, 1]) {
      function point(y:Float, z:Float):{x:Float, y:Float} return {
        x: cx + side * (c * y - s * z) / scale,
        y: cy - (s * y + c * z) / scale
      };
      for (piece in [joint.track, joint.plate]) {
        paper.marks.push(Polygon([for (v in piece.points) point(v.y, v.z)], piece == joint.track ? trackInk : cutInk,
          0.18));
      }
      for (pin in unit.rivets) {
        final seamPin = pin.id.endsWith("/seam/1");
        if (!(pin.id.endsWith("/return/1") || (seamPin && side == 1))) continue;
        final y = pin.y - unit.width;
        final z = pin.z - spec.thickness;
        final a = point(y - 4 * pin.dy, z - 4 * pin.dz);
        final b = point(y + 4 * pin.dy, z + 4 * pin.dz);
        paper.marks.push(Line(a.x, a.y, b.x, b.y, cutInk, 0.6));
      }
      final seat = point(-joint.setback, 0);
      final edge = point(-joint.setback - 18, 0);
      final foot = point(-joint.setback, -joint.leg);
      paper.marks.push(Line(seat.x, seat.y, edge.x, edge.y, Sheet.dark, 0.5));
      paper.marks.push(Line(seat.x, seat.y, foot.x, foot.y, Sheet.dark, 0.5));
      paper.marks.push(Label((cx + seat.x) / 2, seat.y - 9, "RT", 3, Sheet.accent));
    }
    paper.marks.push(Label(cx, 165, "RT   Folded track   /   RC   Plumb closure pair at centre", 4, Sheet.dark));
    paper.marks.push(Label(cx, 178, "End joist setback along slope   " + number(joint.setback)
      + (spec.cassetteCover == null ? "   /   EPS setback   " + number(joint.epsTrim) : "   /   Separate covering")
      + "   /   Steel gauge   " + joint.gauge, 3.5, Sheet.dark));
    paper.marks.push(Label(cx, 190, "RT   " + number(unit.length) + " x " + number(joint.track.blank)
      + " nominal strip   /   90 degree fold   /   " + joint.leg + " return against upper chord", 3.5, Sheet.dark));
    paper.marks.push(Label(cx, 202, "RC   " + number(unit.length) + " x " + joint.leg
      + " plate   /   plumb faces meet at ridge", 3.5, Sheet.dark));
    paper.marks.push(Label(cx, 214, "RT plumb fold " + number(joint.track.fold) + " degrees inside / RC top bevel "
      + number(joint.angle) + " degrees from square", 3.5, Sheet.dark));
    final returns = unit.rivets.count(r -> r.id.contains("/fastener/return/"));
    final seam = unit.rivets.count(r -> r.id.contains("/fastener/seam/"));
    paper.marks.push(Label(cx, 224, returns + " RT to chord rivets per side / " + seam
      + " through RT / RC / RC / RT / 4.8 mm rivets in 5.1 mm holes", 3.3, Sheet.accent));
    paper.marks.push(Label(cx, 231,
      "Seam grip 6 mm through four sheets. See matching hole IDs and stations in machining.csv.", 3.1, cutInk));
    paper.marks.push(Label(cx, 239,
      "Design detail only. Verify fasteners, bearing, bend allowances and capacity before fabrication.", 3.2, cutInk));
    return paper;
  }

  static function cassettePlan(project:String, label:String, unit:RoofCassette):Sheet {
    final paper = Sheet(unit.id, project, label, unit.id.toUpperCase(), "A3", false);
    final scale = drawingScale(unit.length, unit.width);
    final view = Viewport("cassette", "Developed face / mm", 16, 43, scale,
      {left: 0, bottom: 0, right: unit.length, top: unit.width}, {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    paper.marks.push(Label(210, 19, label + " / " + unit.roof.spec.pitch + "% pitch", 5, Sheet.dark));
    final cover = unit.roof.spec.cassetteCover;
    if (cover != null) {
      paper.marks.push(Label(210, 28, cover.label + " / " + number(cover.thickness) + " mm cover / "
        + unit.roof.spec.ventGap + " mm air gap", 3.2, Sheet.accent));
      if (unit.neighbor != 0) {
        paper.marks.push(Label(210, 35, "RT + RC along ridge / End joist setback "
          + number(unit.joint.setback) + " mm along slope", 3, cutInk));
      }
    } else if (unit.neighbor == 0) {
      paper.marks.push(Label(210, 28, "Mono pitch / Low eave below / High eave above / Full slope EPS", 3.2,
        Sheet.accent));
    } else {
      paper.marks.push(Label(210, 28, "Rakes left and right / Eave below / Ridge to cassette " + unit.neighbor
        + " / " + number(unit.joint.epsTrim) + " mm EPS setback", 3.2, Sheet.accent));
      paper.marks.push(Label(210, 35,
        "RT + RC along ridge / End joist setback " + number(unit.joint.setback) + " mm along slope", 3, cutInk));
    }
    for (p in unit.panels) {
      view.rect(p.x, p.y, p.x + p.length, p.y + p.width, "#f5efdd");
      final cx = view.px(p.x + p.length / 2);
      final cy = view.py(p.y + p.width / 2);
      view.label(cx, cy, 'EPS ${p.index} / ${number(p.length)} x ${number(p.width)}', 3, p.length / scale - 2);
      view.label(cx, cy + 5, '${number(p.low)} to ${number(p.high)} mm', 2.7, p.length / scale - 2);
    }
    for (cut in unit.cuts) {
      view.label(view.px((cut.left + cut.right) / 2), view.py((cut.low + cut.high) / 2), "#" + cut.id + " / clear", 3,
        (cut.right - cut.left) / scale);
    }
    for (e in unit.schedule) {
      if (e.member.role == "opening-header") {
        final c = e.member.component;
        view.rect(c.along, c.offset - c.depth / 2, c.along + c.width, c.offset + c.depth / 2, cutInk);
        view.marks.push(VerticalLabel(view.px(e.member.centerX()), view.py(c.offset), e.member.mark(), 2.3,
          Sheet.dark));
      }
    }
    for (e in unit.schedule) {
      if (e.member.role == "transverse-strap") {
        final c = e.member.component;
        view.rect(c.along, c.offset - c.depth / 2, c.along + c.width, c.offset + c.depth / 2, trackInk);
        view.marks.push(VerticalLabel(view.px(c.along) - 1.5, view.py(c.offset), e.member.mark(), 2.3, Sheet.dark));
      }
    }
    for (e in unit.schedule) {
      if (e.member.role == "bottom-track") {
        final c = e.member.component;
        final y = view.py(c.offset);
        view.marks.push(Line(view.px(c.along), y, view.px(c.along + c.width), y, Sheet.accent, 0.3));
        view.label(view.px(e.member.centerX()), y - 1.6, e.member.mark() + " / Y " + number(c.offset - c.depth / 2),
          2.3, c.width / scale);
      }
    }
    for (r in unit.rivets) {
      final px = view.px(r.x);
      final py = view.py(r.y);
      view.marks.push(Line(px - 1, py, px + 1, py, cutInk, 0.35));
      view.marks.push(Line(px, py - 1, px, py + 1, cutInk, 0.35));
    }
    dimension(view, 0, unit.length, view.py(0) + 10);
    depthDimension(view, unit.length, unit.width);
    return paper;
  }

  static function floorPlan(project:String, floor:ResolvedFraming.ResolvedFloorFraming,
      bearings:Array<FrameBearing>):Sheet {
    final panel = floor.panel;
    final paper = Sheet(panel.id, project, floor.storey.label + " / " + panel.space.label,
      panel.id.toUpperCase(), "A3", false);
    final width = panel.across();
    final depth = panel.span();
    final scale = drawingScale(width, depth);
    final ceiling = panel.ceiling;
    final view = Viewport("framing",
      ceiling == null ? "Steel floor plan / dimensions in mm" : "Ceiling plan / dimensions in mm", 15, 39,
      scale, {left: 0, bottom: 0, right: width, top: depth}, {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    paper.marks.push(Label(210, 21, ceiling == null ? "LGS floor framing plan" : "LGS ceiling framing plan", 6,
      Sheet.dark));
    paper.marks.push(Label(210, 29, panel.floorProfile + (panel.turned ? " / X span" : "") + " / Joist spacing "
      + panel.joistSpacing + " mm", 3.2, Sheet.accent));
    if (ceiling != null) {
      paper.marks.push(Label(210, 35,
        'Frame underside +${ceiling.elevation} mm / ${ceiling.lining} / insulation ${ceiling.insulation} mm', 3,
        Sheet.dark));
    }
    function supports():Void {
      if (bearings.length > 0) {
        final notes:Array<String> = [];
        for (a in bearings) {
          final x = view.px(panel.localX(a.x - panel.part.x, a.y - panel.part.y));
          final y = view.py(panel.localY(a.x - panel.part.x, a.y - panel.part.y));
          view.marks.push(Line(x - 1.6, y, x + 1.6, y, cutInk, 0.45));
          view.marks.push(Line(x, y - 1.6, x, y + 1.6, cutInk, 0.45));
          final note = a.spec.rim + " / " + a.spec.mode + " #" + a.spec.target;
          if (!notes.contains(note)) notes.push(note);
        }
        paper.marks.push(Label(210, 24.8,
          notes.join("    ") + "    /    " + bearings.length + " fixings in anchors.csv", 2.5, cutInk));
      }
      if (floor.foundations.length == 0) return;
      final gap = floor.foundations[0].gap;
      paper.marks.push(Label(210, 35, panel.floorFoundation + " mm concrete / " + floor.foundations.length
        + " anchors / " + gap + " mm stand-off / Drill 12 x 90 mm / See anchors.csv", 3, cutInk));
      for (a in floor.foundations) {
        final x = view.px(panel.localX(a.x, a.y));
        final y = view.py(panel.localY(a.x, a.y));
        view.marks.push(Line(x - 1.6, y - 1.6, x + 1.6, y + 1.6, cutInk, 0.45));
        view.marks.push(Line(x - 1.6, y + 1.6, x + 1.6, y - 1.6, cutInk, 0.45));
      }
    }
    if (panel.latticePattern != "") {
      for (entry in floor.schedule) {
        if (entry.member.role == "bottom-track") {
          final item = entry.member.component;
          final y = item.offset - item.depth / 2;
          view.rect(0, y, width, y + item.depth, trackInk);
          view.label(view.px(width / 2), view.py(item.offset), entry.member.mark().split("-")[0] + "   Y " + number(y),
            2.5, width / scale);
        }
      }
      supports();
      dimension(view, 0, width, view.py(0) + 10);
      depthDimension(view, width, depth);
      return paper;
    }
    var last = 0.0;
    for (entry in floor.schedule) {
      final item = entry.member.component;
      final joist = entry.member.role == "joist";
      view.rect(item.along, item.base, item.along + item.width, item.base + item.height, joist ? studInk : trackInk);
      if (joist && item.along > last) {
        dimension(view, last, item.along, view.py(0) + 7);
        last = item.along;
      }
    }
    for (entry in floor.schedule) annotate(view, entry);
    supports();
    dimension(view, 0, width, view.py(0) + 15);
    depthDimension(view, width, depth);
    final top = view.y + view.height + 12;
    if (top + 8 * (floor.schedule.length + 1) < 258) {
      final cols = [62, 134, 206, 268, 326, 374];
      function row(y:Float, cells:Array<String>, ink:String):Void {
        for (i in 0...cells.length) paper.marks.push(Label(cols[i], y, cells[i], 2.9, ink));
        paper.marks.push(Line(28, y + 3.5, 396, y + 3.5, ghostInk, 0.14));
      }
      paper.marks.push(Label(210, top, "Floor framing cut schedule / mm", 3.6, Sheet.accent));
      row(top + 8, ["Mark", "Member", "Profile", "Cut length", "X", "Y"], Sheet.accent);
      for (i in 0...floor.schedule.length) {
        final m = floor.schedule[i].member;
        row(top + 16 + i * 8, [
          m.mark(),
          m.component.label,
          m.profile,
          number(m.length),
          number(m.component.along),
          number(m.component.base)
        ], Sheet.dark);
      }
    }
    return paper;
  }

  static function latticeElevation(project:String, floor:ResolvedFraming.ResolvedFloorFraming):Sheet {
    final panel = floor.panel;
    return trussSheet(project, {
      label: floor.storey.label + " / " + panel.space.label,
      host: panel.id,
      span: panel.part.width,
      depth: panel.thickness,
      pattern: panel.latticePattern,
      profile: panel.floorProfile,
      spacing: panel.braceSpacing
    }, floor.schedule);
  }

  static function trussSheet(project:String, spec:TrussSheetSpec, schedule:Array<MemberSchedule>):Sheet {
    final label = spec.label;
    final host = spec.host;
    final span = spec.span;
    final depth = spec.depth;
    final pattern = spec.pattern;
    final profile = spec.profile;
    final spacing = spec.spacing;
    final panel = spec.panel ?? "lattice/start";
    final id = host + "-truss";
    final paper = Sheet(id, project, label, id.toUpperCase(), "A3", false);
    final entries = schedule.filter(e -> e.member.panel == panel);
    final hasHeaders = panel.startsWith("lattice/short/") || schedule.exists(e -> e.member.role == "opening-header");
    var below = hasHeaders ? SteelPreset.DEFAULT.flange : 0.0;
    for (entry in entries) {
      final m = entry.member;
      below = Math.max(below, m.extentZ() / 2 - m.centerZ());
    }
    final scale = drawingScale(span, depth + below);
    final view = Viewport("elevation", "Typical lattice joist / dimensions in mm",
      (420 - Math.max(55, span / scale + 35)) / 2, 44, scale, {left: 0, bottom: -below, right: span, top: depth},
      {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    paper.marks.push(Label(210, 19, pattern + " lattice joist / " + profile, 6, Sheet.dark));
    paper.marks.push(Label(210, 28, "Brace pitch " + spacing + " mm / Allow "
      + Math.ceil(below) + " mm clearance below the lower chord" + (hasHeaders ? " including opening headers" : ""),
      3.2, cutInk));
    paper.marks.push(Label(210, 35, panel == "lattice/start"
      ? "Full rows only. Replace LSTART with the row mark. Chamfer both brace ends."
      : panel + " / Local X from cut end / See machining.csv for header holes", 3, Sheet.accent));
    for (entry in entries) {
      final m = entry.member;
      final c = m.component;
      if (m.braceRise == 0) {
        view.rect(c.along, c.base, c.along + c.width, c.base + c.height, m.role == "stud" ? studInk : trackInk);
        annotate(view, entry);
      } else {
        final run = m.braceRun();
        final dx = c.width * m.braceRise / m.length;
        final dz = -c.width * run / m.length;
        function point(x:Float, z:Float):{x:Float, y:Float} return {x: view.px(c.along + x), y: view.py(c.base + z)};
        view.marks.push(Polygon([point(0, 0), point(run, m.braceRise), point(run + dx, m.braceRise + dz),
          point(dx, dz)], studInk, 0.18));
        view.label(view.px(m.centerX()), view.py(m.centerZ()) - 6, m.mark().split("-").pop() ?? "", 2.5,
          run / view.scale);
      }
    }
    for (entry in entries) {
      if (entry.member.role.endsWith("-track")) {
        for (op in entry.operations) {
          final bore = op.bore;
          if (bore == null || !bore.id.contains("/brace/")) continue;
          final x = view.px(op.station);
          final y = view.py(entry.member.centerZ() + bore.z);
          view.marks.push(Line(x - 1, y, x + 1, y, cutInk, 0.4));
          view.marks.push(Line(x, y - 1, x, y + 1, cutInk, 0.4));
        }
      }
    }
    dimension(view, 0, span, view.py(-below) + 12);
    depthDimension(view, span, depth);
    final top = view.y + view.height + 13;
    if (top + 9 * (entries.length + 1) < 260) {
      final cols = [66, 122, 184, 245, 304, 355];
      function row(y:Float, cells:Array<String>, ink:String):Void {
        for (i in 0...cells.length) paper.marks.push(Label(cols[i], y, cells[i], 3.2, ink));
        paper.marks.push(Line(32, y + 4, 388, y + 4, ghostInk, 0.15));
      }
      paper.marks.push(Label(210, top, "Cut schedule per joist / mm", 4, Sheet.accent));
      row(top + 9, ["Mark", "Member", "Cut length", "X", "Z", "Rise"], Sheet.accent);
      for (i in 0...entries.length) {
        final m = entries[i].member;
        row(top + 18 + i * 9, [
          m.mark(),
          m.component.label,
          number(m.length),
          number(m.component.along),
          number(m.component.base),
          m.braceRise == 0 ? "-" : number(m.braceRise)
        ], Sheet.dark);
      }
    }
    return paper;
  }

  static function drawingScale(width:Float, height:Float):Int {
    final minimum = Math.max(width / 353, height / 166);
    return [10, 15, 20, 25, 30, 40, 50, 75, 100].find(value -> value >= minimum)
      ?? Math.ceil(minimum / 25) * 25;
  }

  static function elevation(project:String, storey:Storey, wall:Wall, schedule:Array<MemberSchedule>,
      junctions:Array<WallJunction>):Sheet {
    final paper = Sheet(wall.id, project, storey.label + " / " + wall.label, wall.id.toUpperCase(), "A3", false);
    var left = 0.0;
    var right = wall.span();
    var height = 0.0;
    var rightHeight:Float = storey.clearHeight;
    for (entry in schedule) {
      final item = entry.member.component;
      left = Math.min(left, item.along);
      right = Math.max(right, item.along + item.width);
      final member = entry.member;
      if (member.role == "top-track") {
        rightHeight = member.elevation + item.width * member.trackSlope;
        height = Math.max(height, Math.max(member.elevation, rightHeight));
      }
    }
    height = Math.max(height, storey.clearHeight);
    final scale = drawingScale(right - left, height);
    final view = Viewport("framing", "Steel framing elevation / member marks scoped to this wall", 15, 39,
      scale, {left: left, bottom: 0, right: right, top: height}, {extraRight: 23, extraBottom: 18});
    paper.views.push(view);
    paper.marks.push(Label(210, 21, "LGS fabrication elevation", 6, Sheet.dark));
    final rule = wall.fastening ?? materia.bim.core.WallFastening.defaults;
    final stud = SteelFraming.preset(wall);
    final rail = SteelFraming.track(wall);
    final system = stud.profile + (rail.profile == stud.profile ? "" : " + " + rail.profile);
    paper.marks.push(Label(210, 29, system + ' / ${rule.rivet} / Max pitch ${rule.pitch}'
      + ' / Ends ${rule.endDistance} / Edge ${rule.edgeDistance} mm / Flange ${rule.flangeSide} Y / Row head ${rule.rowSide}',
      3.2, Sheet.accent));

    for (opening in wall.openings) {
      final start = opening.along - wall.startTrim;
      final end = start + opening.width;
      final top = opening.sill + opening.height;
      view.rect(start, opening.sill, end, top, "#ffffff", 0.16);
      final x = (view.px(start) + view.px(end)) / 2;
      final y = (view.py(top) + view.py(opening.sill)) / 2;
      final width = (end - start) / scale - 2;
      view.label(x, y - 2.4, opening.label + (opening.steelReinforced ? " / reinforced" : ""), 2.8, width, ghostInk);
      view.label(x, y + 2.5, '${opening.width} x ${opening.height}'
        + (opening.sill > 0 ? ' / sill ${opening.sill}' : ""), 2.5, width, ghostInk);
    }
    for (entry in schedule) {
      final item = entry.member.component;
      final member = entry.member;
      final start = item.along;
      final finish = start + item.width;
      function point(x:Float, z:Float):{x:Float, y:Float} return {x: view.px(x), y: view.py(z)};
      final line = member.strap;
      if (line != null) {
        final half = line.width / 2;
        final end = member.length;
        final path:WallStraps.StrapLine = line;
        function corner(s:Float, d:Float):{x:Float, y:Float} return point(path.along(s, d), path.height(s, d));
        view.marks.push(Polygon([corner(0, -half), corner(end, -half), corner(end, half), corner(0, half)],
          item.offset > 0 ? "#93caca" : "#eab678", 0.18));
        for (op in entry.operations) {
          final p = corner(op.station, 0);
          view.marks.push(Line(p.x - 1, p.y, p.x + 1, p.y, Sheet.dark, 0.5));
          view.marks.push(Line(p.x, p.y - 1, p.x, p.y + 1, Sheet.dark, 0.5));
        }
        final p = corner(end * 0.3, 0);
        view.label(p.x, p.y - 3, member.mark() + " " + (item.offset > 0 ? "+Y" : "-Y") + " " + member.profile, 2.7, 55,
          Sheet.dark);
      } else if (member.trackSlope != 0) {
        view.marks.push(Polygon([
          point(start, member.trackBottomAt(start)), point(finish, member.trackBottomAt(finish)),
          point(finish, member.elevation + member.trackSlope * item.width), point(start, member.elevation)
        ], trackInk, 0.18));
      } else if (member.headSlope != 0) {
        final tip = item.base + item.height;
        view.marks.push(Polygon([
          point(start, item.base), point(finish, item.base),
          point(finish, tip + Math.min(0, member.headSlope * item.width)),
          point(start, tip - Math.max(0, member.headSlope * item.width))
        ], studInk, 0.18));
      } else {
        view.rect(start, item.base, finish, item.base + item.height, member.role == "stud" ? studInk : trackInk);
      }
    }
    for (entry in schedule) {
      if (entry.member.strap == null) annotate(view, entry);
    }
    for (node in junctions) {
      if (node.kind != Tee && node.kind != Cross) continue;
      final station = (wall.vertical ? node.y - wall.y : node.x - wall.x) - wall.startTrim;
      if (station <= 0 || station >= wall.span()) continue;
      final branch = node.contacts.find(contact -> contact.wall.vertical != wall.vertical);
      if (branch == null) continue;
      final x = view.px(station);
      view.marks.push(Line(x, 0, x, view.py(height), Sheet.accent, 0.3));
      final label = (node.kind == Cross ? "Cross " : "Tee ") + branch.wall.id.toUpperCase() + " at "
        + number(station - left);
      view.label(x, -2.6, label, 2.7, Math.min(60, Math.min(x, view.width - x) * 2), Sheet.accent);
    }

    final floor = view.py(0);
    final dimensions = [left, right];
    final seam = wall.panelBreak;
    if (seam != null) {
      final at = seam.along - wall.startTrim;
      final x = view.px(at);
      final track = schedule.find(entry -> entry.member.role == "top-track"
        && at >= entry.member.component.along && at <= entry.member.component.along + entry.member.component.width);
      final seamTop = view.py(track == null ? height : track.member.elevation
        + (at - track.member.component.along) * track.member.trackSlope);
      for (i in 0...Math.ceil((floor - seamTop) / 5)) {
        final y = seamTop + i * 5;
        view.marks.push(Line(x, y, x, Math.min(floor, y + 2.8), Sheet.accent, 0.3));
      }
      view.label(view.px((left + at) / 2), -2.6, "Panel " + wall.id + "/start", 2.7, (at - left) / scale);
      view.label(view.px((at + right) / 2), -2.6, "Panel " + seam.id, 2.7, (right - at) / scale);
      dimensions.push(at);
    }
    for (opening in wall.openings) {
      dimensions.push(opening.along - wall.startTrim);
      dimensions.push(opening.along - wall.startTrim + opening.width);
    }
    dimensions.sort((a, b) -> std.Comparison.compare(a, b));
    for (i in 1...dimensions.length) {
      if (dimensions[i] > dimensions[i - 1])
        dimension(view, dimensions[i - 1], dimensions[i], floor + 7);
    }
    dimension(view, left, right, floor + 15);

    depthDimension(view, right, rightHeight);
    final notes = view.height - 19;
    view.label(view.width / 2, notes, "+ service hole    x chamfer    | connection operation", 2.8, view.width - 6,
      cutInk);
    view.label(view.width / 2, notes + 5,
      "Crosses mark flush rivets, bars mark panel seams and chevrons mark wall joints. See machining.csv.",
      2.6, view.width - 6, ghostInk);
    return paper;
  }

  static function depthDimension(view:Viewport, right:Float, rightHeight:Float):Void {
    final floor = view.py(0);
    final east = view.px(right) + 10;
    final top = view.py(rightHeight);
    view.marks.push(Line(east, top, east, floor, ghostInk, 0.22));
    for (y in [top, floor]) {
      view.marks.push(Line(view.px(right) + 1, y, east + 3, y, ghostInk, 0.18));
      view.marks.push(Line(east - 1, y + 1, east + 1, y - 1, ghostInk, 0.22));
    }
    view.marks.push(VerticalLabel(east + 4, (top + floor) / 2, number(rightHeight), 2.7, Sheet.dark));
  }

  static function annotate(view:Viewport, entry:MemberSchedule):Void {
    final item = entry.member.component;
    if (entry.member.role == "block-clip") {
      for (op in entry.operations) {
        final x = view.px(entry.member.centerX() + (op.bore?.x ?? 0));
        final y = view.py(entry.member.centerZ() + (op.bore?.z ?? 0));
        view.marks.push(Line(x - 0.8, y, x + 0.8, y, cutInk, 0.5));
      }
      return;
    }
    final stud = entry.member.role == "stud" || entry.member.role == "joist";
    final x = view.px(item.along + item.width / 2);
    final member = entry.member;
    final y = member.trackSlope == 0 ? view.py(item.base + item.height / 2)
      : view.py(member.trackBottomAt(item.along + item.width / 2) + item.height * member.trackFactor() / 2);
    for (op in entry.operations) {
      if (op.station < 0 || op.station > entry.member.length) continue;
      final px = stud ? x : view.px(member.flangeX(op.station));
      final py = stud ? view.py(member.elevation + op.station) : view.py(member.flangeZ(op.station) + op.flangeLift());
      if (op.kind == ConnectionHole && op.bore != null && op.bore.id.contains("/fastener/opening/")) {
        final u = stud ? view.px(member.centerX() + op.bore.x) : px;
        final v = stud ? py : view.py(member.centerZ() + op.bore.z);
        view.marks.push(Line(u - 0.8, v, u + 0.8, v, cutInk, 0.4));
        view.marks.push(Line(u, v - 0.8, u, v + 0.8, cutInk, 0.4));
        continue;
      }
      if (stud && op.kind == ConnectionHole && op.bore != null) {
        final offset = op.bore?.x ?? 0;
        final junction = op.bore.id.contains("/fastener/tee/") || op.bore.id.contains("/fastener/corner/")
          || op.bore.id.contains("/fastener/cross/") || op.bore.id.contains("/fastener/splice/");
        if (junction) {
          final at = view.px(member.centerX() + offset);
          view.marks.push(Line(at - 1.3, py - 0.8, at, py + 0.8, cutInk, 0.4));
          view.marks.push(Line(at, py + 0.8, at + 1.3, py - 0.8, cutInk, 0.4));
        } else if (offset > 0 && !op.bore.id.contains("/fastener/block/")) {
          final seam = view.px(member.centerX() + offset);
          view.marks.push(Line(seam - 2, py, seam + 2, py, cutInk, 0.5));
        }
        continue;
      }
      if (op.kind == FlangeDimple && op.bore != null) {
        if (!stud) {
          view.marks.push(Line(px - 1, py - 1, px + 1, py + 1, cutInk, 0.35));
          view.marks.push(Line(px - 1, py + 1, px + 1, py - 1, cutInk, 0.35));
        }
        continue;
      }
      final cross = op.kind == ServiceHole || op.kind == Chamfer;
      final size = cross ? 1.15 : 0.55;
      if (op.kind == Chamfer) {
        view.marks.push(Line(px - size, py - size, px + size, py + size, cutInk, 0.28));
        view.marks.push(Line(px - size, py + size, px + size, py - size, cutInk, 0.28));
      } else {
        view.marks.push(Line(px, py - size, px, py + size, cutInk, cross ? 0.28 : 0.16));
        if (cross) view.marks.push(Line(px - size, py, px + size, py, cutInk, 0.28));
      }
    }
    final mark = entry.member.lattice ? entry.member.mark().split("-")[1] : entry.member.mark();
    if (stud) {
      final size = Math.min(2.4, item.height / view.scale / (mark.codePointCount() * 0.62));
      view.marks.push(VerticalLabel(entry.member.lattice ? x : x + 2.4, y, mark, Math.max(1.7, size), Sheet.dark));
    } else {
      final flipped = entry.member.flipped;
      final room = item.width / view.scale;
      final label = member.trackSlope == 0
        ? mark : mark + " / " + number(Math.atan(member.trackSlope) * 180 / Math.PI) + "°";
      view.marks.push(Label(x, y + (flipped ? 3.9 : -3.9), label,
        Math.max(1.7, Math.min(2.5, room / (label.codePointCount() * 0.62))),
        Sheet.dark));
    }
  }

  static function dimension(view:Viewport, start:Float, end:Float, y:Float):Void {
    final x = view.px(start);
    final right = view.px(end);
    view.marks.push(Line(x, y, right, y, ghostInk, 0.22));
    for (at in [x, right]) view.marks.push(Line(at - 1, y + 1, at + 1, y - 1, ghostInk, 0.22));
    view.label((x + right) / 2, y - 2.6, number(end - start), 2.7, right - x - 2);
  }

  static function number(value:Float):String return '${Math.ffloor(value * 1000 + 0.5) / 1000}';
}
