package materia.framing;

import materia.bim.core.Building;
import materia.bim.core.Layer;
import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallNetwork;
import materia.bim.core.WallNetwork.WallJunction;
import std.text.StringBuilder;

struct SheathingPiece {
  public final component:WallComponent;
  public final material:String;
  public final thickness:Float;
  public final face:String;

  public final rise:Float = 0;
  public final source:Null<Layer> = null;
  /** Closes an open strip that a workshop layer leaves for the site. */
  public final closing:Bool = false;

  /** Globally unique physical piece ID across storeys and hosts. */
  public function pieceId(storey:String, host:String):String return PieceIdentity.board(storey, host, component.id);

  /** Corner returns cross the joint between two walls, so they always wait for the site. */
  public function inWorkshop():Bool
    return source != null && source.workshop && !closing && face != "wrap-face" && face != "wrap-return";

  public function area():Float return component.width * (component.height - Math.abs(rise) / 2) * component.depth
    / thickness;

  /** Elevation outline relative to the bounding box centre, counterclockwise. */
  public function outline():Array<Array<Float>> {
    final x = component.width / 2;
    final z = component.height / 2;
    final pts = [[-x, -z], [x, -z]];
    if (component.height + Math.min(0, rise) > 0.000001) pts.push([x, z + Math.min(0, rise)]);
    if (component.height - Math.max(0, rise) > 0.000001) pts.push([-x, z - Math.max(0, rise)]);
    return pts;
  }
}

private typedef CornerWrap = {
  final start:Bool;
  final overlap:Float;
  final offset:Float;
  final edge:Float;
}

private typedef EndPanelSpan = {
  final start:Bool;
  final role:String;
  final low:Float;
  final high:Float;
}

private struct SheetCutout {
  public final start:Float;
  public final end:Float;
  public final bottom:Float;
  public final top:Float;
}

/** Rectangular stock panels with FreeCAD's opening bands and minimum end width. */
class WallSheathing {
  public static function pieces(wall:Wall, storey:Storey, ?network:WallNetwork,
      ?head:SteelRoofHead):Array<SheathingPiece> {
    final result = faces(wall, storey, network, head);
    final cavity = wall.assembly.cavity;
    if (cavity != null) {
      WallInfill.append(result, wall, cavity, heightAtPeak(wall, storey, head),
        SteelFraming.members(wall, storey, network, head, true),
        joints(wall, cavity, (network ?? storey.wallNetwork()).along(wall.id)), head);
    }
    return result;
  }

  public static function heightAtPeak(wall:Wall, storey:Storey, ?head:SteelRoofHead):Float
    return head == null ? 1.0 * storey.clearHeight
      : Math.max(head.ridgeHeight, Math.max(head.start, head.at(wall.span())));

  /** Stations where a workshop layer stops. Inside, that includes every place where another wall is fixed. */
  public static function joints(wall:Wall, layer:Layer, junctions:Array<WallJunction>):Array<Float> {
    final result:Array<Float> = [];
    if (!layer.workshop) return result;
    final seam = wall.panelBreak;
    if (seam != null) result.push(seam.along - wall.startTrim);
    final exterior = layer.face == "exterior";
    for (i => node in junctions) {
      final end = i == 0 || i == junctions.length - 1;
      // Outside, walls in line meet edge to edge. A corner is closed by its wrap and a branch stays inside.
      if (node.kind == FreeEnd || (exterior && (!end || node.kind == Corner))) continue;
      // The through wall at a corner runs past the steel it is fixed to.
      final station = (wall.vertical ? node.y - wall.y : node.x - wall.x) - wall.startTrim;
      result.push(Math.max(0, Math.min(wall.span(), station)));
    }
    return result;
  }

  public static function faces(wall:Wall, storey:Storey, ?network:WallNetwork,
      ?head:SteelRoofHead):Array<SheathingPiece> {
    final result:Array<SheathingPiece> = [];
    final assembly = wall.assembly;
    final core = assembly.coreThickness;
    if (core == 0) return result;
    final height = heightAtPeak(wall, storey, head);
    final junctions = (network ?? storey.wallNetwork()).along(wall.id);
    final startNode = junctions[0];
    final endNode = junctions[junctions.length - 1];
    final wrapStart = ownsWrap(wall, startNode, true);
    final wrapEnd = ownsWrap(wall, endNode, false);
    // FreeCAD's strip width is measured from its asymmetric wall frame datum.
    final wrap = (wall.independent()
      && wall.exteriorPositive) ? wall.faceDepth(true) + core / 2 : assembly.exteriorFinish;
    final width = Math.min(wrap, wall.span() / (wrapStart && wrapEnd ? 2 : 1));
    final startWrap = wrapStart ? width : 0.0;
    final endWrap = wrapEnd ? width : 0.0;
    final exteriorNotches = teeNotches(wall, junctions, height, true);
    final interiorNotches = teeNotches(wall, junctions, height, false);
    final bands:Array<Float> = [0, height];
    var row = height - 2400.0;
    while (row > 0) {
      bands.push(row);
      row -= 2400;
    }
    final openings = [for (o in wall.openings) o.framingCut()];
    openings.sort((a, b) -> std.Comparison.compare(a.along, b.along));
    final clearOpenings = [for (opening in openings) SheetCutout(opening.along - wall.startTrim,
      opening.along - wall.startTrim + opening.width, opening.cutBase(), opening.sill + opening.height)];
    for (opening in openings) {
      bands.push(opening.cutBase());
      bands.push(opening.sill + opening.height);
    }
    bands.sort((a, b) -> std.Comparison.compare(a, b));

    var inside = core / 2;
    var outside = core / 2;
    final interiorCuts = clearOpenings.concat(interiorNotches);
    interiorCuts.sort((a, b) -> std.Comparison.compare(a.start, b.start));
    final exteriorCuts = clearOpenings.concat(exteriorNotches);
    exteriorCuts.sort((a, b) -> std.Comparison.compare(a.start, b.start));
    for (layer in assembly.layers) {
      if (layer.face == "") continue;
      final exterior = layer.face == "exterior";
      final inset = exterior ? outside : inside;
      final sign = exterior == wall.exteriorPositive ? 1 : -1;
      final offset = sign * (inset + layer.thickness / 2);
      if (exterior) {
        final prior = outside - core / 2;
        final edge = wall.exteriorPositive ? -core / 2 + prior : -wall.faceDepth(false) + prior;
        if (startWrap > 0) {
          cornerPieces(result, wall, layer, height, {
            start: true,
            overlap: startWrap,
            offset: offset,
            edge: edge
          });
        }
        if (endWrap > 0) {
          cornerPieces(result, wall, layer, height, {
            start: false,
            overlap: endWrap,
            offset: offset,
            edge: edge
          });
        }
        outside += layer.thickness;
      }
      else {
        inside += layer.thickness;
      }

      final cuts = exterior ? exteriorCuts : interiorCuts;
      // Room walls extend to the outer face of the peer. Stop the inner lining at its core.
      final trim = if (exterior) 0.0 else if (wall.independent()) -width else core;
      final left = startWrap > 0 ? startWrap + trim : 0.0;
      final right = wall.span() - (endWrap > 0 ? endWrap + trim : 0.0);
      final joints = joints(wall, layer, junctions);
      final stops:Array<Float> = [];
      for (x in joints) {
        if (layer.jointSetback == 0) {
          stops.push(x);
        }
        else {
          stops.push(x - layer.jointSetback);
          stops.push(x + layer.jointSetback);
        }
      }
      stops.sort((a, b) -> std.Comparison.compare(a, b));
      final rows = bands.copy();
      for (z in [layer.workshopBase, layer.workshopTop]) {
        if (z > 0 && z < height) rows.push(z);
      }
      rows.sort((a, b) -> std.Comparison.compare(a, b));
      for (band in 0...rows.length - 1) {
        final bottom = rows[band];
        final top = rows[band + 1];
        if (top <= bottom) continue;
        var start = left;
        function boards(end:Float):Void {
          final length = end - start;
          final closing = layer.waits(joints, (start + end) / 2, (bottom + top) / 2);
          if (length <= 0) return;
          final full = Math.floor(length / 1200);
          final remainder = length - full * 1200;
          final count = full + (remainder > 0.000001 ? 1 : 0);
          final balance = full > 0 && remainder > 0.000001 && remainder < 300;
          for (panel in 0...count) {
            final panelWidth = if (panel == count - 1) end - start else if (balance) length / count else 1200;
            final id = PieceIdentity.boardComponentId(layer.id, start, bottom, panelWidth, top - bottom);
            final component = WallComponent(id, layer.material + " " + layer.face, start, bottom,
              panelWidth, top - bottom, layer.thickness, offset:);
            result.push(SheathingPiece(component, layer.material, layer.thickness, layer.face, source: layer,
              closing:));
            start += panelWidth;
          }
        }
        function span(end:Float):Void {
          for (x in stops) {
            if (x > start && x < end) boards(x);
          }
          boards(end);
        }
        for (cut in cuts) {
          if (cut.bottom >= top || cut.top <= bottom) continue;
          span(Math.min(cut.start, right));
          start = Math.max(start, cut.end);
        }
        span(right);
      }
    }
    final liner = assembly.openingLiner;
    if (liner != null) {
      final copies = liner.material == "Gypsum" && liner.thickness == 25 ? 2 : 1;
      final thickness = liner.thickness / copies;
      final liningMaterial = liner.material;
      for (opening in openings) {
        for (copy in 0...copies) {
          final prior = copy * thickness;
          final left = opening.along - wall.startTrim - prior - thickness;
          final right = opening.along - wall.startTrim + opening.width + prior;
          final top = opening.sill + opening.height + prior;
          final bottom = opening.cutBase() > 0 ? opening.cutBase() - prior : 0.0;
          function reveal(side:String, along:Float, base:Float, rWidth:Float, rHeight:Float):Void {
            final id = 'sheathing/${opening.id}/$side' + (copy == 0 ? "" : "/outer");
            final component = WallComponent(id, liningMaterial + " lining " + side, along, base, rWidth, rHeight,
              core);
            result.push(SheathingPiece(component, liningMaterial, thickness, "opening", source: liner));
          }
          reveal("head", left, top, right - left + thickness, thickness);
          if (opening.cutBase() > 0)
            reveal("sill", left, bottom - thickness, right - left + thickness, thickness);
          reveal("start", left, bottom, thickness, top - bottom);
          reveal("end", right, bottom, thickness, top - bottom);
        }
      }
    }
    if (startNode.kind == FreeEnd) caps(result, wall, height, true);
    if (endNode.kind == FreeEnd) caps(result, wall, height, false);
    final fitted:Array<SheathingPiece> = [];
    if (head != null) {
      for (piece in result) clip(fitted, piece, head);
    }
    return head == null ? result : fitted;
  }

  /** Split at the ridge and sheet-edge intersections so each cut has a single straight top. */
  public static function clip(out:Array<SheathingPiece>, piece:SheathingPiece, head:SteelRoofHead,
      inset:Float = 0):Void {
    final c = piece.component;
    final left = c.along;
    final end = left + c.width;
    final ridge = head.ridge;
    final edges = [left, end];
    if (ridge != null && ridge > left && ridge < end) edges.insert(1, ridge);
    final layer = piece.source;
    final fieldPiece = layer != null
      && (piece.face == "interior" || piece.face == "exterior" || piece.face == "cavity");
    var index = 0;
    for (i in 1...edges.length) {
      final a = edges[i - 1];
      final b = edges[i];
      final slope = (head.at(b) - head.at(a)) / (b - a);
      final start = head.at(a) - inset * Math.sqrt(1 + slope * slope) - c.base;
      final cuts = [a, b];
      if (Math.abs(slope) > 0.000001) {
        for (h in [0.0, c.height]) {
          final x = a + (h - start) / slope;
          if (x > a && x < b) cuts.push(x);
        }
      }
      cuts.sort((u, v) -> std.Comparison.compare(u, v));
      function at(x:Float):Float return Math.max(0, Math.min(c.height, start + slope * (x - a)));
      for (j in 1...cuts.length) {
        final x = cuts[j - 1];
        final y = cuts[j];
        final low = at(x);
        final high = at(y);
        final height = Math.max(low, high);
        if (height < 0.000001 || y - x < 0.000001) continue;
        final rise = high - low;
        final id = if (fieldPiece && layer != null) PieceIdentity.boardComponentId(layer.id, x, c.base, y - x, height,
          rise) else if (index == 0) c.id else c.id + "/x" + PieceIdentity.coord(x);
        index++;
        final part = c.with(id:, along: x, width: y - x, height:);
        out.push(piece.with(component: part, rise:));
      }
    }
  }

  static function ownsWrap(wall:Wall, node:WallJunction, start:Bool):Bool {
    // The horizontal through run owns the finished corner in ArchKit's butt topology.
    if (wall.vertical || node.kind != Corner || wall.assembly.exteriorFinish <= wall.assembly.interiorFinish)
      return false;
    final peer = node.contacts.find(contact -> contact.wall.vertical);
    return peer != null && peer.wall.assembly.exteriorFinish > peer.wall.assembly.interiorFinish
      && wall.exteriorPositive != (peer.along == 0) && peer.wall.exteriorPositive == start;
  }

  static function teeNotches(wall:Wall, junctions:Array<WallJunction>, height:Float, exterior:Bool):Array<SheetCutout> {
    final cuts:Array<SheetCutout> = [];
    for (node in junctions) {
      if ((node.kind != Tee && node.kind != Cross) || wall.vertical != node.hostVertical()) continue;
      final station = (wall.vertical ? node.y - wall.y : node.x - wall.x) - wall.startTrim;
      for (branch in node.contacts) {
        if (branch.wall.vertical == wall.vertical || branch.through()
          || branch.wall.assembly.wallContribution != SteelFraming.ID) {
          continue;
        }
        final positive = (branch.along == 0) != wall.vertical;
        if ((positive == wall.exteriorPositive) != exterior) continue;
        final half = SteelFraming.preset(branch.wall).web / 2;
        cuts.push(SheetCutout(station - half, station + half, 0, height));
      }
    }
    return cuts;
  }

  static function caps(result:Array<SheathingPiece>, wall:Wall, height:Float, start:Bool):Void {
    final layers = wall.assembly.layers;
    final inside = layers.find(layer -> layer.face == "interior" && layer.material != "Polyethylene");
    final outside = layers[layers.length - 1];
    if (inside == null || outside.face != "exterior") return;
    if (inside.material == outside.material && inside.thickness == outside.thickness) {
      endPanel(result, wall, inside, height, {
        start: start,
        role: "cap",
        low: -wall.faceDepth(false),
        high: wall.faceDepth(true)
      });
      return;
    }
    final core = wall.assembly.coreThickness;
    final interiorAtPositive = !wall.exteriorPositive;
    final negative = interiorAtPositive ? outside : inside;
    final positive = interiorAtPositive ? inside : outside;
    endPanel(result, wall, negative, height, {start: start, role: "cap", low: -wall.faceDepth(false), high: core / 2});
    endPanel(result, wall, positive, height, {start: start, role: "cap", low: -core / 2, high: wall.faceDepth(true)});
  }

  static function cornerPieces(result:Array<SheathingPiece>, wall:Wall, layer:Layer, height:Float,
      wrap:CornerWrap):Void {
    final start = wrap.start;
    final overlap = wrap.overlap;
    final offset = wrap.offset;
    final edge = wrap.edge;
    final side = start ? "start" : "end";
    var along = start ? 0.0 : wall.span() - overlap;
    var width = overlap;
    if (wall.independent()) {
      // Preserve the FreeCAD baseline convention for standalone partitions.
      endPanel(result, wall, layer, height,
        {start: start, role: "wrap-return", low: edge, high: edge + layer.thickness});
    } else {
      // Turn each layer at its own outside plane, ending at the butt wall's start.
      final outer = Math.abs(offset) + layer.thickness / 2;
      width = outer - wall.assembly.coreThickness / 2;
      final inset = overlap - width;
      if (start) along = inset;
      final inner = outer - layer.thickness;
      final opposite = wall.faceDepth(!wall.exteriorPositive);
      final x = start ? inset : wall.span() - inset - layer.thickness;
      final centre = (wall.exteriorPositive ? 1 : -1) * (inner - opposite) / 2;
      final turn = WallComponent('sheathing/wrap-return/$side/${layer.id}', layer.material + " wrap-return",
        x, 0, layer.thickness, height, inner + opposite, offset: centre);
      result.push(SheathingPiece(turn, layer.material, layer.thickness, "wrap-return", source: layer));
    }
    final component = WallComponent('sheathing/wrap-face/$side/${layer.id}', layer.material + " corner face",
      along, 0, width, height, layer.thickness, offset:);
    result.push(SheathingPiece(component, layer.material, layer.thickness, "wrap-face", source: layer));
  }

  static function endPanel(result:Array<SheathingPiece>, wall:Wall, layer:Layer, height:Float,
      span:EndPanelSpan):Void {
    final side = span.start ? "start" : "end";
    final along = span.start ? -layer.thickness : wall.span();
    final component = WallComponent('sheathing/${span.role}/$side/${layer.id}', layer.material + " " + span.role,
      along, 0, layer.thickness, height, span.high - span.low, offset: (span.low + span.high) / 2);
    result.push(SheathingPiece(component, layer.material, layer.thickness, span.role, source: layer));
  }

  /** Net installed quantities grouped by wall, material and nominal section or thickness. */
  public static function takeoff(building:Building, ?resolved:ResolvedFraming):String {
    if (resolved == null && ResolvedFraming.connected(building))
      return takeoff(building, ResolvedFraming(building));
    resolved?.requireSnapshot(building);
    final csv = StringBuilder();
    final stock = LatticeJoist.present(building) || BaseAnchor.present(building)
      || building.storeys.exists(l -> l.ceilings.length > 0 || l.slabs.exists(p -> p.floorFoundation > 0));
    function hardware(level:String, host:String, pins:Array<ConnectionPattern.Rivet>):Void {
      final totals:Map<String, Int> = [];
      for (pin in pins) {
        final spec = 'Rivet ${pin.spec().diameter} mm grip ${round(pin.grip())} mm'
          + (if (pin.spacer > 0) ' flush with ${round(pin.spacer)} mm spacer' else if (pin.recessed) " flush" else "")
          + (pin.junctionShim > 0
          ? ' with ${round(pin.junctionShim)} mm junction spacer OD ${round(2*pin.spec().headRadius)} mm' : "");
        totals.set(spec, (totals.get(spec) ?? 0) + 1);
      }
      final specs = [for (spec in totals.keys()) spec];
      specs.sort((a, b) -> std.Comparison.compare(a, b));
      for (spec in specs) {
        csv.append('${SteelFraming.quote(level)},${SteelFraming.quote(host)},Fastener,$spec,'
          + '${totals.get(spec)},0,0,0' + (stock ? ",," : "") + "\n");
      }
    }
    function generalRoofHardware(level:String, host:String,
        connections:Array<GeneralRoofFraming.RoofConnection>):Void {
      final totals:Map<String, Int> = [];
      for (conn in connections) {
        final spec = 'Rivet ${ConnectionPattern.diameter} mm grip ${round(conn.grip)} mm';
        totals.set(spec, (totals.get(spec) ?? 0) + 1);
      }
      final specs = [for (spec in totals.keys()) spec];
      specs.sort((a, b) -> std.Comparison.compare(a, b));
      for (spec in specs) {
        csv.append('${SteelFraming.quote(level)},${SteelFraming.quote(host)},Fastener,$spec,'
          + '${totals.get(spec)},0,0,0' + (stock ? ",," : "") + "\n");
      }
    }
    csv.append("storey,wall,material,specification,pieces,length_m,area_m2,volume_m3" + (stock ? ",sku,stock_kg" : "")
      + "\n");
    function row(storey:String, host:String, members:Array<SteelFraming.CutMember>,
        sheathing:Array<SheathingPiece>):Void {
      final quantities:Map<String, {count:Int, length:Float, area:Float, volume:Float}> = [];
      function tally(key:String, length:Float, area:Float, volume:Float):Void {
        final old = quantities.get(key) ?? {
          count: 0, length: 0.0, area: 0.0, volume: 0.0
        };
        quantities.set(key, {
          count: old.count + 1,
          length: old.length + length,
          area: old.area + area,
          volume: old.volume + volume
        });
      }
      for (member in members) {
        final c = member.component;
        final section = c.section;
        final blank = member.role == "blocking" && section != null
          ? c.depth + 2 * (c.height + section.lip - 2 * section.thickness) : (member.sheetPiece?.blank ?? 0);
        final area = blank * member.length;
        final volume = area * (section?.thickness ?? 0);
        tally("Steel," + member.profile, member.length / 1000, area / 1e6, volume / 1e9);
      }
      for (piece in sheathing) {
        final area = piece.area();
        final name = piece.material;
        final material = name.contains(",") || name.contains('"') || name.contains("\n") || name.contains("\r")
          ? SteelFraming.quote(name) : name;
        tally(material + "," + piece.thickness + " mm", 0, area / 1e6, area * piece.thickness / 1e9);
      }
      final keys = [for (key in quantities.keys()) key];
      keys.sort((a, b) -> std.Comparison.compare(a, b));
      for (key in keys) {
        final item = quantities.get(key);
        final system = stock ? SteelPreset.catalog().find(p -> key == "Steel," + p.profile) : null;
        final extra = if (system == null)(if (stock) ",," else "")
          else ',${system.sku()},${round(system.stockKg(item.length * 1000))}';
        csv.append('${SteelFraming.quote(storey)},${SteelFraming.quote(host)},$key,${item.count},'
          + '${round(item.length)},${round(item.area)},${round(item.volume)}$extra\n');
      }
    }
    function emitFloor(floor:ResolvedFraming.ResolvedFloorFraming):Void {
      row(floor.storey.id, floor.panel.id, floor.schedule.map(entry -> entry.member), floor.finishes);
      if (floor.foundations.length > 0) {
        final p = floor.panel;
        final n = floor.foundations.length;
        final prefix = SteelFraming.quote(floor.storey.id) + "," + SteelFraming.quote(p.id) + ",";
        final area = 1.0 * p.part.width * p.part.depth;
        final net = area * p.floorFoundation - n * Math.PI * Math.pow(BaseAnchor.bit / 2, 2) * BaseAnchor.drillDepth;
        csv.append(prefix
          + 'Concrete,Floor foundation ${p.floorFoundation} mm,1,0,${round(area/1e6)},${round(net/1e9)},,\n');
        csv.append(prefix + 'Fastener,${floor.foundations[0].description()},$n,0,0,0,,\n');
      }
      if (resolved != null) {
        final fixings = resolved.bearings.filter(a -> a.spec.frame == floor.panel.id);
        final labels:Array<String> = [];
        for (a in fixings) {
          if (!labels.contains(a.description())) labels.push(a.description());
        }
        for (label in labels) {
          final count = fixings.count(a -> a.description() == label);
          csv.append(SteelFraming.quote(floor.storey.id) + "," + SteelFraming.quote(floor.panel.id)
            + ',Fastener,$label,$count,0,0,0,,\n');
        }
      }
      hardware(floor.storey.id, floor.panel.id, floor.rivets);
    }
    function emitCassette(unit:RoofCassette):Void {
      row(unit.roof.spec.level, unit.id, [for (e in unit.schedule) if (e.member.sheetPiece == null) e.member], []);
      for (entry in unit.schedule) {
        final m = entry.member;
        final piece = m.sheetPiece;
        if (piece == null) continue;
        final holes = entry.operations.count(op -> op.bore != null);
        final removed = holes * Math.PI * Math.pow(ConnectionPattern.hole / 2, 2) * unit.joint.gauge;
        final stockVolume = m.length * piece.blank * unit.joint.gauge / 1e9;
        csv.append('${SteelFraming.quote(unit.roof.spec.level)},${SteelFraming.quote(unit.id)},Steel,${m.profile},'
          + '1,${round(m.length/1000)},0,${round((piece.area*m.length-removed)/1e9)},,${round(stockVolume*7850)}\n');
      }
      hardware(unit.roof.spec.level, unit.id, unit.rivets);
      if (unit.roof.spec.cassetteCover != null) {
        for (part in unit.roof.trim) {
          if (part.covering) {
            final area = unit.length * unit.width;
            csv.append('${SteelFraming.quote(unit.roof.spec.level)},${SteelFraming.quote(unit.id)},${SteelFraming.quote(part.layer.material)},'
              + '${part.layer.thickness} mm,1,0,${round(area/1e6)},${round(area*part.layer.thickness/1e9)},,\n');
          }
        }
        return;
      }
      var area = 0.0;
      var volume = 0.0;
      for (panel in unit.panels) {
        area += panel.area();
        volume += panel.volume();
      }
      csv.append('${SteelFraming.quote(unit.roof.spec.level)},${SteelFraming.quote(unit.id)},EPS,Tapered 15 mm/m,'
        + '${unit.panels.length},0,${round(area / 1e6)},${round(volume / 1e9)},,\n');
    }
    function emitGeneralRoof(roofFrame:GeneralRoofFraming):Void {
      row(roofFrame.roof.spec.level, roofFrame.id, [for (m in roofFrame.members) m.toMemberSchedule().member], []);
      generalRoofHardware(roofFrame.roof.spec.level, roofFrame.id, roofFrame.connections);
    }
    if (resolved == null) {
      for (storey in building.storeys) {
        final network = storey.walls.exists(wall -> wall.assembly.coreThickness > 0) ? storey.wallNetwork() : null;
        for (wall in storey.walls) {
          row(storey.id, wall.id,
            SteelFraming.members(wall, storey, network, SteelRoofHead.resolve(building, wall, storey)),
            pieces(wall, storey, network, SteelRoofHead.resolve(building, wall, storey)));
        }
      }
      for (floor in ResolvedFraming.resolveFloors(building)) emitFloor(floor);
      for (unit in ResolvedFraming.resolveCassettes(building)) emitCassette(unit);
      for (roofFrame in ResolvedFraming.resolveGeneralRoofs(building)) emitGeneralRoof(roofFrame);
    } else {
      for (host in resolved.hosts()) {
        switch host.source {
          case WallHost(wall):
            row(wall.storey.id, wall.wall.id, wall.schedule.map(entry -> entry.member), wall.sheathing);
          case FloorHost(floor):
            emitFloor(floor);
          case CassetteHost(unit):
            emitCassette(unit);
          case GeneralRoofHost(roofFrame):
            emitGeneralRoof(roofFrame);
        }
      }
    }
    if (resolved != null && resolved.dowels.length > 0) {
      final pins = resolved.dowels;
      function dowels(level:String, id:String):Void {
        final n = pins.count(p -> p.host == id);
        if (n > 0)
          csv.append('${SteelFraming.quote(level)},${SteelFraming.quote(id)},Fastener,${ConcreteJoint.label},$n,0,0,0,,\n');
      }
      for (b in building.beams) dowels(b.spec.level, b.spec.id);
      for (c in building.columns) dowels(c.base, c.id);
    }
    if (resolved != null) {
      for (run in resolved.walls) {
        hardware(run.storey.id, run.wall.id, run.rivets);
        final anchors = resolved.anchors.filter(a -> a.run.wall.id == run.wall.id);
        if (anchors.length == 0) continue;
        csv.append('${SteelFraming.quote(run.storey.id)},${SteelFraming.quote(run.wall.id)},Fastener,'
          + '${anchors[0].description()},${anchors.length},0,0,0,,\n');
      }
    }
    for (item in RoomCourse.resolve(building)) {
      final material = SteelFraming.quote(item.course.layer.material);
      csv.append(SteelFraming.quote(item.level) + "," + SteelFraming.quote(item.id()) + ',' + material + ','
        + item.thickness() + ' mm,1,' + round(item.length() / 1000) + ',' + round(item.area() / 1e6) + ','
        + round(item.course.volume / 1e9) + (stock ? ",," : "") + "\n");
    }
    final raft = building.raft;
    if (raft != null) {
      csv.append(SteelFraming.quote(raft.spec.level) + "," + SteelFraming.quote(raft.id) + ',Concrete,Raft gross,1,0,'
        + round(raft.area / 1e6) + ',' + round(raft.volume() / 1e9) + (stock ? ",," : "") + "\n");
    }
    return csv.toString();
  }

  static function round(value:Float):Float return Math.ffloor(value * 1e9 + 0.5) / 1e9;
}
