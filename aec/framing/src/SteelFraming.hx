package materia.framing;

import materia.bim.core.Storey;
import materia.bim.core.Wall;
import materia.bim.core.WallContribution;
import materia.bim.core.WallContribution.WallComponent;
import materia.bim.core.WallNetwork;
import std.text.StringBuilder;

struct CutMember {
  public final component:WallComponent;
  public final profile:String;
  public final length:Float;
  public final role:String;
  public final elevation:Float;
  public final flipped:Bool;
  public final panel:String = "";
  public final bayEnd:String = "";
  public final trackSlope:Float = 0;
  public final headSlope:Float = 0;
  /** A lattice uses an X/Z elevation at component.offset along Y. */
  public final lattice:Bool = false;
  public final braceRise:Float = 0;
  public final sheetPiece:Null<SheetPiece> = null;
  public final strap:Null<WallStraps.StrapLine> = null;

  public function braceRun():Float return Math.sqrt(length * length - braceRise * braceRise);
  public function centerX():Float return component.along + (braceRise == 0 ? component.width
    : braceRun() + component.width * braceRise / length) / 2;
  public function centerZ():Float return component.base + (braceRise == 0 ? component.height
    : braceRise - component.width * braceRun() / length) / 2;
  public function extentX():Float return braceRise == 0 ? component.width
    : braceRun() + component.width * Math.abs(braceRise) / length;
  public function extentZ():Float return braceRise == 0 ? component.height
    : Math.abs(braceRise) + component.width * braceRun() / length;

  public function trackFactor():Float return Math.sqrt(1 + trackSlope * trackSlope);

  /** Mid-flange drilling line. A raking track is placed about its web datum. */
  public function flangeStation(x:Float):Float
    return (x - component.along) * trackFactor() - trackSlope * component.height / 2;

  public function flangeX(station:Float):Float
    return component.along + (station + trackSlope * component.height / 2) / trackFactor();

  public function flangeZ(station:Float):Float return trackSlope == 0 ? centerZ()
    : elevation + (station * trackSlope - component.height / 2) / trackFactor();

  public function trackBottomAt(x:Float):Float return trackSlope == 0 ? component.base
    : elevation + trackSlope * (x - component.along) - component.height * trackFactor();

  /** Globally unique physical piece ID across storeys and hosts. */
  public function pieceId(storey:String, host:String):String
    return PieceIdentity.steelMember(storey, host, component.id);

  /** Shop marks are scoped to a framing host and follow component identity through edits. */
  public function mark():String {
    final parts = component.id.split("/");
    final labels:Array<String> = [];
    var i = 0;
    while (i < parts.length) {
      final token = parts[i++];
      labels.push(switch token {
        case "block": "B" + parts[i++];
        case "clip-left": "CL";
        case "clip-right": "CR";
        case "wall-strap": "WS";
        case "transverse-strap": "TS";
        case "opening-header": "OH";
        case "eave-seat": "ES";
        case "uplift-tie": "UT";
        case "ridge-track": "RT";
        case "ridge-closure": "RC";
        case "end-start": "S0";
        case "end-end": "SE";
        case "king-start": "KL";
        case "king-end": "KR";
        case "jack-start": "JL";
        case "jack-end": "JR";
        case "header-seat": "HS";
        case "sill-cap": "SC";
        case "jamb-start": "JL";
        case "backing": "BS";
        case "panel-break" | "panel-right": "P";
        case "left-end": "L";
        case "right-end": "R";
        case "ridge-left": "RL";
        case "ridge-right": "RR";
        case "jamb-end": "JR";
        case "header": "H";
        case "sill": "SI";
        case "top-track": "TT";
        case "bottom-track" | "bottom-track-end": "BT";
        case "above": "A";
        case "below": "B";
        case "lattice": "L" + parts[i++].toUpperCase();
        case "brace": "D" + parts[i++];
        case "post": "V" + parts[i++].toUpperCase();
        case "joist": "J" + parts[i++].toUpperCase();
        case "rim": "RT" + parts[i++].toUpperCase();
        case "stud":
          final slot = parts[i++];
          "S" + (slot == "end" ? "E" : slot);
        default: token.toUpperCase();
      });
    }
    return labels.join("-");
  }

}

private struct StudAnchor {
  public final along:Float;
  public final id:String;
  public final label:String;
  public final flipped:Bool;
}

private typedef MemberPlacement = {
  final x:Float;
  final z:Float;
  final length:Float;
  final role:String;
  final flipped:Bool;
  final ?bayEnd:String;
}

private typedef WallFrameLayout = {
  extensionStart:Float,
  span:Float,
  height:Float,
  seam:Null<materia.bim.core.WallPanelBreak>,
  boundary:Float,
  ridge:Null<Float>,
  ridgeAtPanelBreak:Bool
}

private class WallFrameBuilder {
  final extensionStart:Float;
  final span:Float;
  final height:Float;
  final seam:Null<materia.bim.core.WallPanelBreak>;
  final boundary:Float;
  final ridge:Null<Float>;
  final ridgeAtPanelBreak:Bool;
  final flange:Float;
  final thickness:Float;
  final spacing:Float;
  final seamId:String;
  final split:Bool;
  final liner:Float;
  final openings:Array<materia.bim.core.Opening>;
  public var parts:Array<CutMember> = [];

  public function new(final wall:Wall, final system:SteelPreset, final rail:SteelPreset, layout:WallFrameLayout) {
    this.extensionStart = layout.extensionStart;
    this.span = layout.span;
    this.height = layout.height;
    this.seam = layout.seam;
    this.boundary = layout.boundary;
    this.ridge = layout.ridge;
    this.ridgeAtPanelBreak = layout.ridgeAtPanelBreak;
    this.flange = system.flange;
    this.thickness = system.thickness;
    this.spacing = wall.studSpacing;
    this.seamId = seam?.id ?? "";
    this.split = seamId != "";
    this.liner = wall.assembly.openingLiner?.thickness ?? 0;
    this.openings = [for (o in wall.openings) o.framingCut()];
    this.openings.sort((a, b) -> std.Comparison.compare(a.along, b.along));
  }

  function panelAt(x:Float):String return if (!split) "" else if (x < boundary) wall.id + "/start" else seamId;

  function append(id:String, label:String, placement:MemberPlacement):Void {
    final length = placement.length;
    if (length <= 0) return;
    final role = placement.role;
    final flipped = placement.flipped;
    final x = placement.x;
    final z = placement.z;
    final horizontal = role != "stud";
    final lower = horizontal && flipped ? z - flange : z;
    final stock = horizontal ? rail : system;
    final section = materia.bim.core.WallContribution.WallSection(stock.thickness, stock.lip, horizontal, flipped);
    final component = WallComponent(id, label, x - extensionStart, lower, horizontal ? length : flange,
      horizontal ? flange : length, stock.web, section);
    parts.push(CutMember(component, stock.profile, length, role, z, flipped, panelAt(x), placement.bayEnd ?? ""));
  }

  function panelMember(id:String, label:String, x:Float, z:Float, length:Float, role:String, flipped:Bool):Void {
    if (split && (role == "top-track" || role == "bottom-track") && x < boundary && x + length > boundary
      && !(role == "top-track" && ridgeAtPanelBreak)) {
      append(id, label, {x: x, z: z, length: boundary - x, role: role, flipped: flipped});
      append(id + "/panel-right/" + seamId, label, {
        x: boundary,
        z: z,
        length: x + length - boundary,
        role: role,
        flipped: flipped
      });
    } else {
      append(id, label, {x: x, z: z, length: length, role: role, flipped: flipped});
    }
  }

  function member(id:String, label:String, x:Float, z:Float, length:Float, role:String, flipped:Bool):Void {
    final cut = ridgeAtPanelBreak ? boundary : ridge;
    if (role == "top-track" && cut != null) {
      panelMember(id, label, x, z, cut - x, role, flipped);
      panelMember(id + "/ridge", label, cut, z, x + length - cut, role, flipped);
    } else {
      panelMember(id, label, x, z, length, role, flipped);
    }
  }

  public function addOpeningsAndTracks():{anchors:Array<StudAnchor>, jackTops:Map<String, Float>} {
    final anchors = [StudAnchor(0, "end-start", "End stud", false)];
    final jackTops:Map<String, Float> = [];
    var floorStart = 0.0;
    for (opening in openings) {
      final left = opening.along - wall.startTrim + extensionStart - liner;
      final right = left + opening.width + 2 * liner;
      final top = opening.sill + opening.height + liner;
      final reinforced = opening.steelReinforced;
      final jamb = reinforced ? 2 * flange : flange;
      final reserve = flange + jamb;
      if (seam != null && boundary >= left - reserve && boundary <= right + reserve)
        throw Exception('Panel break #${seam.id} overlaps the framing clearance of opening #${opening.id}');
      if (ridge != null && (Math.abs(ridge - left) <= reserve || Math.abs(ridge - right) <= reserve))
        throw Exception('Opening #${opening.id} needs more clearance between its jambs and the roof ridge');
      if (left - jamb < anchors[anchors.length - 1].along + flange || right + jamb > span - flange
        || top + flange > height - thickness
        || (opening.cutBase() > 0 && opening.cutBase() - liner < flange + thickness)) {
        throw Exception('Opening #${opening.id} has insufficient edge clearance for ${SteelFraming.ID}');
      }
      final id = opening.id;
      final trackLength = opening.width + 2 * (flange + liner);
      if (reinforced) {
        if (top + 3 * flange + 10 > height || (opening.cutBase() > 0 && opening.cutBase() - liner < 3 * flange + 10))
          throw Exception('Opening #$id needs clearance for doubled tracks and cripple ends');
        anchors.push(StudAnchor(left - 2 * flange, id + "/king-start", "Start king stud", true));
        anchors.push(StudAnchor(left - flange, id + "/jack-start", "Start jack stud", false));
        anchors.push(StudAnchor(right, id + "/jack-end", "End jack stud", true));
        anchors.push(StudAnchor(right + flange, id + "/king-end", "End king stud", false));
        final joint = top + flange;
        jackTops.set(id + "/jack-start", joint - thickness);
        jackTops.set(id + "/jack-end", joint - thickness);
        member(id + "/header-seat", "Header bearing channel", left - flange, joint, trackLength, "header-seat", true);
        member(id + "/header", "Upper header channel", left - flange, joint, trackLength, "header", false);
      } else {
        anchors.push(StudAnchor(left - flange, id + "/jamb-start", "Start jamb", true));
        anchors.push(StudAnchor(right, id + "/jamb-end", "End jamb", false));
        member(id + "/header", "Header", left - flange, top, trackLength, "header", false);
      }
      if (opening.cutBase() > 0) {
        final level = opening.cutBase() - liner - (reinforced ? flange : 0);
        member(id + "/sill", "Sill", left - flange, level, trackLength, "sill", true);
        if (reinforced) {
          member(id + "/sill-cap", "Upper sill channel", left + 4, level, right - left - 8, "sill-cap",
            false);
        }
      } else {
        member(id + "/bottom-track", "Bottom track", floorStart, 0, left - floorStart, "bottom-track", false);
        floorStart = right;
      }
    }
    member("bottom-track-end", "Bottom track", floorStart, 0, span - floorStart, "bottom-track", false);
    member("top-track", "Top track", 0, height, span, "top-track", true);
    anchors.push(StudAnchor(span - flange, "end-end", "End stud", true));
    if (seam != null) {
      anchors.push(StudAnchor(boundary - flange, 'panel-break/${seam.id}/left-end', "Panel end stud", true));
      anchors.push(StudAnchor(boundary, 'panel-break/${seam.id}/right-end', "Panel start stud", false));
    }
    if (ridge != null && !ridgeAtPanelBreak) {
      anchors.push(StudAnchor(ridge - flange, "ridge-left", "Ridge stud", true));
      anchors.push(StudAnchor(ridge, "ridge-right", "Ridge stud", false));
    }
    if (split || ridge != null) anchors.sort((a, b) -> std.Comparison.compare(a.along, b.along));
    return {anchors: anchors, jackTops: jackTops};
  }

  function addStud(anchor:StudAnchor, bayEnd:String, jackTops:Map<String, Float>):Void {
    final jack = jackTops.get(anchor.id);
    if (jack != null) {
      append(anchor.id, anchor.label, {
        x: anchor.along,
        z: thickness,
        length: jack - thickness,
        role: "stud",
        flipped: anchor.flipped,
        bayEnd: bayEnd
      });
      return;
    }
    for (opening in openings) {
      final left = opening.along - wall.startTrim + extensionStart - liner;
      if (anchor.along <= left || anchor.along >= left + opening.width + 2 * liner) continue;
      final top = opening.sill + opening.height + liner;
      if (opening.cutBase() > 0) {
        member(anchor.id + "/below", "Cripple below opening", anchor.along, thickness,
          opening.cutBase() - liner - 2 * thickness - (opening.steelReinforced ? flange : 0), "stud", anchor.flipped);
      }
      final clearance = if (opening.steelReinforced) flange
        + thickness else if (opening.cutBase() == 0) 2 * thickness else thickness;
      final studCut = opening.cutBase() == 0 && !opening.steelReinforced ? top + liner : top;
      member(anchor.id + "/above", "Cripple above opening", anchor.along, studCut + clearance,
        height - studCut - clearance - thickness
        - (opening.cutBase() == 0 && !opening.steelReinforced ? thickness : 0), "stud", anchor.flipped);
      return;
    }
    append(anchor.id, anchor.label, {
      x: anchor.along,
      z: thickness,
      length: height - 2 * thickness,
      role: "stud",
      flipped: anchor.flipped,
      bayEnd: bayEnd
    });
  }

  public function addStuds(anchors:Array<StudAnchor>, jackTops:Map<String, Float>):Void {
    for (i in 0...anchors.length) {
      final first = anchors[i];
      addStud(first, "", jackTops);
      if (i + 1 == anchors.length) break;
      final next = anchors[i + 1];
      final distance = next.along - first.along;
      SteelFraming.intermediate(distance, spacing, flange, (offset,
        slot) -> addStud(StudAnchor(first.along + offset, first.id + "/stud/" + slot, "Stud", false), next.id,
        jackTops));
    }
  }

  function checkPlacement(label:String, x:Float, occupied:Array<CutMember>):Void {
    final finish = x + flange;
    if (x < 0 || finish > span)
      throw Exception('$label extends beyond the steel frame on wall #${wall.id}');
    if (split && x < boundary && finish > boundary)
      throw Exception('$label crosses the panel break on wall #${wall.id}');
    for (opening in openings) {
      final left = opening.along - wall.startTrim + extensionStart - liner;
      if (x < left + opening.width + 2 * liner && finish > left)
        throw Exception('$label crosses opening #${opening.id}');
    }
    for (piece in occupied) {
      if (piece.role == "stud") {
        final start = piece.component.along + extensionStart;
        if (x < start + piece.component.width && finish > start)
          throw Exception('$label overlaps ${piece.component.id} on wall #${wall.id}');
      }
    }
  }

  public function applyStudOverrides():Void {
    if (wall.studOverrides.length == 0) return;
    final targets:Map<String, CutMember> = [];
    for (change in wall.studOverrides) {
      final chosen = change.spacing;
      if (chosen != null && chosen != spacing)
        throw Exception('Stale stud override #${change.id}: it was set at $chosen mm stud spacing and wall #${wall.id} now uses $spacing mm');
      final target = parts.find(piece -> piece.component.id == change.member);
      if (target == null || target.bayEnd != change.bayEnd)
        throw Exception('Stale stud override #${change.id}: choose a current intermediate stud and its bay end on wall #${wall.id}');
      if (target.bayEnd == "")
        throw Exception('Stud override #${change.id} requires a full-height intermediate stud');
      if (targets.exists(change.member))
        throw Exception('More than one stud override targets ${change.member} on wall #${wall.id}');
      targets.set(change.member, target);
    }
    final occupied = parts.filter(piece -> !targets.exists(piece.component.id));
    final moved:Map<String, CutMember> = [];
    for (change in wall.studOverrides) {
      final along = change.along;
      if (along == null) continue;
      final target = targets.get(change.member) ?? throw Exception("Missing stud override target");
      final x = along - wall.startTrim + extensionStart;
      final label = 'Stud override #${change.id}';
      if (panelAt(x) != target.panel) throw Exception('$label must stay in panel ${target.panel}');
      checkPlacement(label, x, occupied);
      final component = target.component.with(along: x - extensionStart);
      final replacement = target.with(component:);
      moved.set(change.member, replacement);
      occupied.push(replacement);
    }
    parts = [for (piece in parts) if (!targets.exists(piece.component.id) || moved.exists(piece.component.id))
      moved.get(piece.component.id) ?? piece];
  }

  public function addBackingStuds():Void {
    for (backing in wall.backingStuds) {
      final x = backing.along - wall.startTrim + extensionStart;
      checkPlacement('Backing stud #${backing.id}', x, parts);
      member('backing/${backing.id}', backing.label, x, thickness, height - 2 * thickness, "stud", backing.flipped);
    }
  }

  public function addJunctionStuds(network:WallNetwork):Void {
    for (node in network.along(wall.id)) {
      if ((node.kind != Tee && node.kind != Cross)
        || !node.contacts.exists(c -> c.wall.id == wall.id && c.through())) {
        continue;
      }
      final branches = node.contacts.filter(c -> !c.through() && c.wall.vertical != wall.vertical
        && c.wall.assembly.wallContribution == SteelFraming.ID);
      if (branches.length == 0) continue;
      final branch = branches[0];
      final center = (wall.vertical ? node.y - wall.bottom() : node.x - wall.left());
      var limit = SteelFraming.preset(branch.wall).web / 2 - Math.max(12, branch.wall.fastening?.edgeDistance ?? 8);
      for (other in branches) {
        limit = Math.min(limit,
          SteelFraming.preset(other.wall).web / 2 - Math.max(12, other.wall.fastening?.edgeDistance ?? 8));
      }
      if (parts.exists(m -> m.role == "stud" && Math.abs(m.centerX() - center) <= limit
        && m.component.base == thickness && m.length == height - 2 * thickness)) {
        continue;
      }
      // Try the centre first, then either side of the branch web. Leave
      // room for the 5% lip-notch overrun on adjacent studs.
      for (k in 0...2 * Math.floor(limit) + 1) {
        final x = center + extensionStart - flange / 2 + (k % 2 == 0 ? 1 : -1) * Math.ceil(k / 2);
        if (x < 0 || x + flange > span || (split && x < boundary && x + flange > boundary)) continue;
        if (openings.exists(o -> x < o.along - wall.startTrim + extensionStart + o.width + liner
          && x + flange > o.along - wall.startTrim + extensionStart - liner)) {
          continue;
        }
        if (parts.exists(m -> m.role == "stud"
          && Math.abs(m.centerX() + extensionStart - x - flange / 2) < flange * 1.05)) {
          continue;
        }
        member("tee/" + branch.wall.id, "Tee backing stud", x, thickness, height - 2 * thickness, "stud", false);
        break;
      }
    }
  }
}

/** FreeCAD's C+C chamfered framing layout for straight, non-load-bearing walls. */
class SteelFraming implements WallContribution {
  public static inline final ID = "lgs-90";
  public static function preset(wall:Wall):SteelPreset
    return selectStud(wall.id, wall.assembly, wall.steelPreset, wall.steelTrack);

  static function selectStud(id:String, assembly:materia.bim.core.Assembly, key:String, trackName:String):SteelPreset {
    final core = assembly.coreThickness;
    final guide = SteelPreset.catalog().find(p -> !p.lipped()
      && (trackName != "" ? p.profile == trackName : core == p.web));
    final selected = if (key == "" && guide == null && core == 0) SteelPreset.DEFAULT else SteelPreset.studs()
      .find(p -> (if (key != "") p.profile == key else if (guide != null) SteelPreset.compatible(p,
      guide) else p.web == core));
    if (selected == null) throw Exception('Unknown steel framing preset "$key" on wall #${id}');
    if (assembly.wallContribution != ID)
      throw Exception('Steel framing settings on wall #${id} need the $ID contribution');
    if (core != 0 && core != selected.web
      && !SteelPreset.catalog().any(p -> p.web == core && SteelPreset.compatible(selected, p))) {
      throw Exception('Wall #${id} needs a ${selected.web} mm steel core for ${selected.profile}');
    }
    return selected;
  }

  public static function track(wall:Wall):SteelPreset
    return selectTrack(wall.id, wall.assembly, wall.steelPreset, wall.steelTrack);

  public static function selectTrack(id:String, assembly:materia.bim.core.Assembly, profile:String,
      trackName:String):SteelPreset {
    final stud = selectStud(id, assembly, profile, trackName);
    final core = assembly.coreThickness;
    final matching = SteelPreset.catalog().find(p -> p.web == core && SteelPreset.compatible(stud, p));
    final key = trackName != "" ? trackName : matching?.profile ?? stud.profile;
    final section = SteelPreset.catalog().find(s -> s.profile == key);
    if (section == null || !SteelPreset.compatible(stud, section))
      throw Exception('Incompatible stud ${stud.profile} and track "$key" on wall #${id}');
    if ((core > 0 && section.web != core) || section.web > assembly.thickness)
      throw Exception('Wall #${id} is too small for ${section.profile} framing or has a different core depth');
    return section;
  }

  /** Keep a full flange clearance at the far anchor and split an oversized last bay. */
  public static function intermediate(distance:Float, spacing:Float, flange:Float, add:(Float, String) -> Void):Void {
    final slots = Math.floor(distance / spacing) + (distance % spacing >= 2 * flange ? 1 : 0);
    for (slot in 1...slots) add(slot * spacing, '${slot}');
    final last = slots > 1 ? (slots - 1) * spacing : 0;
    if (distance - last > spacing) add((distance + last) / 2, "end");
  }

  public function new() {}

  public function resolve(wall:Wall, storey:Storey):Array<WallComponent>
    return [for (member in members(wall, storey)) member.component];

  public static function frameExtensions(wall:Wall, storey:Storey, network:Null<WallNetwork>):{start:Float, end:Float} {
    var start = 0.0, end = 0.0;
    if (wall.startTrim == 0 && wall.endTrim == 0) return {start: start, end: end};
    final nodes = (network ?? storey.wallNetwork()).along(wall.id);
    for (node in nodes) {
      if (node.kind != Tee && node.kind != Corner && node.kind != Cross) continue;
      if (node.kind != Corner && wall.vertical == node.hostVertical()) continue;
      final along = wall.vertical ? node.y - wall.y : node.x - wall.x;
      if (along != 0 && along != wall.length) continue;
      var core = 0.0;
      for (peer in node.contacts) {
        if (peer.wall.vertical != wall.vertical && peer.wall.assembly.wallContribution == ID)
          // Enclose the host track as well as its studs. A nested U track
          // projects past the stud face at both the sill and the head.
          core = Math.max(core, track(peer.wall).web / 2);
      }
      if (core == 0) continue;
      final trim = along == 0 ? wall.startTrim : wall.endTrim;
      // Corner framing meets the peer's steel face even when its finish is
      // described by a legacy layer assembly. Only the envelope uses that trim.
      final extension = if (node.kind != Corner) Math.max(0, trim - core) else trim - (if (trim < 0) -core else core);
      if (along == 0) start = extension;
      else end = extension;
    }
    return {start: start, end: end};
  }

  public static function members(wall:Wall, storey:Storey, ?network:WallNetwork, ?head:SteelRoofHead,
      junctions:Bool = false):Array<CutMember> {
    if (wall.assembly.wallContribution != ID && wall.steelPreset == "") return [];
    final system = preset(wall);
    final rail = track(wall);
    final web = system.web;
    final flange = system.flange;
    final thickness = system.thickness;
    final spacing = wall.studSpacing;
    if (spacing < 2 * flange) throw Exception('Stud spacing on #${wall.id} must allow two flanges');
    final extension = frameExtensions(wall, storey, network);
    final span = wall.span() + extension.start + extension.end;
    final roofRidge = head?.ridge;
    final height = if (head == null) 1.0 * storey.clearHeight else if (roofRidge != null) head.ridgeHeight
      else Math.max(head.at(-extension.start), head.at(span - extension.start));
    if (span < 2 * flange || height < 2 * flange || wall.assembly.thickness < web)
      throw Exception('Wall #${wall.id} is too small for ${system.profile} framing');

    final seam = wall.panelBreak;
    final seamId = seam?.id ?? "";
    final split = seamId != "";
    final boundary = seam == null ? span : seam.along - wall.startTrim + extension.start;
    if (seam != null && (boundary < 2 * flange || span - boundary < 2 * flange))
      throw Exception('Panel break #${seam.id} leaves insufficient steel panel length on wall #${wall.id}');

    final ridge = roofRidge == null ? null : roofRidge + extension.start;
    final ridgeAtPanelBreak = ridge != null && split && Math.abs(ridge - boundary) < 0.000001;
    if (ridge != null && (ridge < 2 * flange || span - ridge < 2 * flange))
      throw Exception('Roof ridge leaves insufficient end clearance on wall #${wall.id}');
    if (ridge != null && split && !ridgeAtPanelBreak && Math.abs(ridge - boundary) < 2 * flange)
      throw Exception('Panel break #$seamId is too close to the roof ridge on wall #${wall.id}');

    final builder = WallFrameBuilder(wall, system, rail, {
      extensionStart: extension.start,
      span: span,
      height: height,
      seam: seam,
      boundary: boundary,
      ridge: ridge,
      ridgeAtPanelBreak: ridgeAtPanelBreak
    });
    final layout = builder.addOpeningsAndTracks();
    builder.addStuds(layout.anchors, layout.jackTops);
    builder.applyStudOverrides();
    builder.addBackingStuds();
    // Keep individual shop-panel generation independent of assembly hardware.
    if (junctions && network != null) builder.addJunctionStuds(network);
    final parts = builder.parts;
    return (head == null
      || (head.slope == 0 && head.ridge == null)) ? parts : [for (piece in parts) head.fit(piece, thickness, wall)];
  }

  static function shopColumns(building:materia.bim.core.Building):Bool
    return building.storeys.exists(l -> l.horizontalPanels().exists(p -> p.turned || p.frameCuts.length > 0));

  static function shopFields(panel:Null<materia.bim.core.Slab>, member:CutMember):String
    return if (panel == null) ",," else (if (panel.turned) ",x," else ",y,") + quote(member.component.label);

  public static function cutList(building:materia.bim.core.Building, ?resolved:ResolvedFraming):String {
    if (resolved == null && ResolvedFraming.connected(building))
      return cutList(building, ResolvedFraming(building));
    resolved?.requireSnapshot(building);
    final csv = StringBuilder();
    final ridge = ResolvedFraming.connected(building);
    final shop = shopColumns(building);
    csv.append("storey,wall,member,profile,length_mm" + (shop ? ",joist_axis,frame_detail" : "") + ",mark,panel,bay_end"
      + (ridge ? ",strip_width_mm,edge_bevel_deg,fold_inside_deg" : "") + "\n");
    function row(storey:String, host:String, member:CutMember, ?panel:materia.bim.core.Slab):Void
      csv.append('${quote(storey)},${quote(host)},${quote(member.component.id)},${member.profile},${member.length}'
        + (shop ? shopFields(panel, member) : "")
        + ',${quote(member.mark())},${quote(member.panel)},${quote(member.bayEnd)}'
        + ridgeColumns(member, ridge) + "\n");
    if (resolved == null) {
      for (storey in building.storeys) {
        for (wall in storey.walls) {
          for (member in members(wall, storey,
            head: SteelRoofHead.resolve(building, wall, storey))) {
            row(storey.id, wall.id, member);
          }
        }
      }
      for (floor in ResolvedFraming.resolveFloors(building)) {
        for (entry in floor.schedule) row(floor.storey.id, floor.panel.id, entry.member, floor.panel);
      }
      for (unit in ResolvedFraming.resolveCassettes(building)) {
        for (entry in unit.schedule) row(unit.roof.spec.level, unit.id, entry.member);
      }
      for (roofFrame in ResolvedFraming.resolveGeneralRoofs(building)) {
        for (m in roofFrame.members) row(roofFrame.roof.spec.level, roofFrame.id, m.toMemberSchedule().member);
      }
    } else {
      for (host in resolved.hosts()) {
        final panel = host.floorPanel();
        for (entry in host.schedule) row(host.level, host.id, entry.member, panel);
      }
    }
    return csv.toString();
  }

  public static function machining(wall:Wall, storey:Storey,
      ?network:WallNetwork, ?head:SteelRoofHead, junctions:Bool = false):Array<FramingMachining.MemberSchedule> {
    if (wall.assembly.wallContribution != ID && wall.steelPreset == "" && wall.machining == null) return [];
    final system = preset(wall);
    final schedule = FramingMachining.resolve(members(wall, storey, network, head, junctions), system.flange,
      system.thickness);
    final program = wall.machining;
    if (program != null) FramingMachining.applyAuthored(schedule, wall, program, system.flange);
    return schedule;
  }

  static function ridgeColumns(member:CutMember, enabled:Bool):String {
    final piece = member.sheetPiece;
    return if (!enabled) "" else if (piece == null) ",,," else ',${piece.blank},${piece.bevel},${piece.fold}';
  }

  public static function formingOperation(member:CutMember):String {
    if (member.role == "block-clip") return "FOLD_CLIP";
    if (member.strap != null || member.role == "transverse-strap") return "CUT_STRIP";
    if (member.role == "eave-seat") return "FOLD_SEAT";
    if (member.role == "ridge-track" || member.role == "uplift-tie") return "FOLD_FLANGE";
    return member.sheetPiece != null ? "EDGE_BEVEL" : "";
  }

  public static function machiningSchedule(building:materia.bim.core.Building, ?resolved:ResolvedFraming):String {
    resolved?.requireSnapshot(building);
    final csv = StringBuilder();
    final lattice = LatticeJoist.present(building)
      || building.storeys.exists(l -> l.walls.exists(w -> w.bracing?.active() == true));
    if (resolved == null && ResolvedFraming.connected(building))
      return machiningSchedule(building, ResolvedFraming(building));
    final ridge = ResolvedFraming.connected(building);
    final shop = shopColumns(building);
    csv.append("storey,wall,member,profile,role,length_mm,along_mm,elevation_mm,flipped,operation,station_mm,"
      + "operation_length_mm,diameter_mm,step_mm,lead_mm,reversed" + (shop ? ",joist_axis,frame_detail" : "")
      + ",mark,panel,bay_end,track_angle_deg,head_angle_deg"
      + (lattice ? ",offset_y_mm,brace_run_mm,brace_rise_mm" : "") + (ridge
      ? ",strip_width_mm,edge_bevel_deg,fold_inside_deg,fastener,bore_y_mm,bore_z_mm,axis_y,axis_z,seat_diameter_mm,seat_depth_mm,bore_x_mm,axis_x"
      : "") + "\n");
    function row(storey:String, host:String, entry:FramingMachining.MemberSchedule, ?panel:materia.bim.core.Slab):Void {
      final member = entry.member;
      final line = member.strap;
      final origin = line?.x ?? member.component.along;
      final prefix = '${quote(storey)},${quote(host)},${quote(member.component.id)},${member.profile}'
        + ',${member.role},${member.length},$origin,${member.elevation},${member.flipped}';
      final shopCol = if (!shop) "" else {
        final sf = shopFields(panel, member);
        (sf.isEmpty() ? "" : sf.slice(sf.indexAfter(sf.startIndex()))) + ",";
      };
      final reference = shopCol + quote(member.mark()) + ","
        + quote(member.panel) + "," + quote(member.bayEnd)
        + ',${Math.atan(member.trackSlope) * 180 / Math.PI},${Math.atan(member.headSlope) * 180 / Math.PI}'
        + (if (!lattice) "" else if (line != null)
        ',${member.component.offset},${line.dx*member.length},${line.dz*member.length}' else if (!member.lattice) ",,,"
        else "," + member.component.offset
        + (if (member.braceRise == 0) ",," else ',${member.braceRun()},${member.braceRise}')) + ridgeColumns(member,
        ridge);
      final empty = ridge ? ",,,,,,,,," : "";
      final forming = formingOperation(member);
      if (forming != "") csv.append(prefix + ',$forming,0,${member.length},,,,,${reference}${empty}\n');
      else if (entry.operations.length == 0) csv.append(prefix + ',,,,,,,,$reference$empty\n');
      for (op in entry.operations) {
        final kind:String = op.kind;
        final b = op.bore;
        final bore = if (b == null) empty else ',${quote(b.id)},${b.y},${b.z},${b.dy},${b.dz}'
          + (if (b.seat == 0) ",," else ',${2*b.seatRadius},${Math.abs(b.seat)}') + ',${b.x},${b.dx}';
        csv.append(prefix + ',$kind,${op.station},${number(op.length)},${number(op.diameter)},'
          + '${number(op.step)},${number(op.lead)},${op.reversed},$reference$bore\n');
      }
    }
    if (resolved == null) {
      for (storey in building.storeys) {
        for (wall in storey.walls) {
          for (entry in machining(wall, storey,
            head: SteelRoofHead.resolve(building, wall, storey))) {
            row(storey.id, wall.id, entry);
          }
        }
      }
      for (floor in ResolvedFraming.resolveFloors(building)) {
        for (entry in floor.schedule) row(floor.storey.id, floor.panel.id, entry, floor.panel);
      }
      for (unit in ResolvedFraming.resolveCassettes(building)) {
        for (entry in unit.schedule) row(unit.roof.spec.level, unit.id, entry);
      }
      for (roofFrame in ResolvedFraming.resolveGeneralRoofs(building)) {
        for (m in roofFrame.members) row(roofFrame.roof.spec.level, roofFrame.id, m.toMemberSchedule());
      }
    } else {
      for (host in resolved.hosts()) {
        final panel = host.floorPanel();
        for (entry in host.schedule) row(host.level, host.id, entry, panel);
      }
    }
    return csv.toString();
  }

  static function number(value:Null<Float>):String return value == null ? "" : '${value}';

  internal static function quote(value:String):String return '"' + value.replace('"', '""') + '"';
}
