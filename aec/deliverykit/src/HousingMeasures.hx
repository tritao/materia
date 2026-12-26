package deliverykit;

import archkit.Plan;
import archkit.ServiceLayout;
import archkit.ServiceReview;
import framingkit.FramingMachining.MemberSchedule;
import framingkit.ResolvedFraming;
import framingkit.RoofPanelLayout;
import framingkit.RoomCourse;
import framingkit.SteelPreset;
import supplykit.SupplyAccounting.QuantityBasis;

/** Snapshot of the Casa Pátio assembly specification. No live plan references. */
class HousingMeasures {
  static function __init__():Void framingkit.authoring.FramingAuthoring.register();
  public private(set) var panels:Null<RoofPanelLayout>;
  final values:Map<String, Float> = [];
  public final keys:Array<String> = [];
  public function get(key:String):Float return values.get(key) ?? 0.0;

  /** Measurement basis of one named measure so net and ordered quantities stay distinct. */
  public static function basis(key:String):QuantityBasis return switch key {
    case "fixed": QuantityBasis.Lot;
    case "panel_order_m2", "panel_60_m2", "panel_80_m2", "panel_100_m2", "panel_order_kg": QuantityBasis.Ordered;
    default: QuantityBasis.Net;
  }

  function add(key:String, n:Float):Void {
    if (!values.exists(key)) keys.push(key);
    values.set(key, get(key) + n);
  }

  function new() {}

  public static function read(plan:Plan):Result<HousingMeasures, String> {
    final m = new HousingMeasures(), b = plan.building;
    final raft = b.raft;
    if (raft == null || b.storeys.length != 1 || b.roofs.length != 1 || b.roofs[0].spec.cassetteCover == null)
      return Err("Pataias prices require one storey, a raft and a covered steel roof");
    m.add("grid_m2", plan.areaM2());
    m.add("usable_m2", plan.usableAreaM2());
    m.add("raft_m3", raft.volume() / 1e9);
    m.add("raft_m2", raft.area / 1e6);
    m.add("raft_mat_m3", raft.area * raft.spec.thickness / 1e9);
    m.add("raft_edge_m2", raft.edgeArea / 1e6);
    m.add("raft_edge_m3", raft.edgeArea * raft.spec.edgeDrop / 1e9);
    final works = b.earthworks;
    if (works != null) {
      final stages = works.stages;
      if (stages != null) {
        m.add("excavation_m2", works.excavationAreaM2);
        m.add("excavation_m3", stages.excavationM3);
        m.add("formation_fill_m3", stages.formationFillM3);
        m.add("backfill_m3", stages.backfillM3);
        m.add("soil_balance_m3", works.balanceM3());
        m.add("outside_survey_m2", works.outsideM2);
      }
    }
    final frame = new ResolvedFraming(b);
    final profiles = SteelPreset.catalog();
    final sizes:Map<String, Bool> = [], patterns:Map<String, Bool> = [];
    function steel(entries:Array<MemberSchedule>, key:String, gauge:Float):Result<Bool, String> {
      for (entry in entries) {
        final part = entry.member, sheet = part.sheetPiece;
        var kg = 0.0;
        if (sheet != null) kg = part.length * sheet.blank * gauge * 7850 / 1e9;
        else {
          final profile = profiles.find(p -> p.profile == part.profile);
          if (profile == null) return Err("Missing section mass for " + part.profile);
          kg = profile.stockKg(part.length);
          m.add("channel_m", part.length / 1000);
        }
        m.add(key, kg);
        m.add("steel_kg", kg);
        m.add("members", 1);
        final forming = framingkit.SteelFraming.formingOperation(part);
        m.add("operations", entry.operations.length + (forming == "" ? 0 : 1));
        if (part.length > 6000) m.add("over_6m", 1);
        final size = part.profile + "/" + Math.fround(part.length * 1000) + "/" + (sheet?.blank ?? 0);
        final ops = [for (op in entry.operations)
          '${op.kind}/${op.station}/${op.length}/${op.diameter}/${op.lead}/${op.step}/${op.reversed}/${op.bore?.key()}'];
        ops.sort((cu, cv) -> std.Comparison.compare(cu, cv));
        final pattern = '$size/$forming/${part.trackSlope}/${part.headSlope}/${part.braceRise}/' + ops.join(";");
        if (!patterns.exists(pattern)) {
          patterns.set(pattern, true);
          m.add("distinct_patterns", 1);
        }
        if (!sizes.exists(size)) {
          sizes.set(size, true);
          m.add("distinct_blanks", 1);
        }
      }
      return Ok(true);
    }
    final wallProfiles:Map<String, Bool> = [];
    for (run in frame.walls) {
      final side = run.wall.neighbor == "" ? "exterior" : "partition";
      final before = m.get("wall_kg");
      _ = try steel(run.schedule, "wall_kg", 0);
      m.add(side + "_kg", m.get("wall_kg") - before);
      m.add(side + "_members", run.schedule.length);
      for (entry in run.schedule) {
        final profile = entry.member.profile;
        if (!wallProfiles.exists(profile)) {
          wallProfiles.set(profile, true);
          m.add("wall_profiles", 1);
        }
      }
      for (opening in run.wall.openings) if (opening.steelReinforced) m.add("reinforced_openings", 1);
      m.add("rivets", run.rivets.length);
      for (piece in run.sheathing) {
        final key = switch piece.source?.id {
          case "cb2", "cb6": "board_m2";
          case "cb3": "eps_m2";
          case "cb4": "render_m2";
          case "cb5", "ca3": "cavity_m2";
          case "ca1", "ca2", "ca4", "cb1": "lining_m2";
          default: return Err("Unpriced wall layer " + piece.material);
        }
        final area = piece.area() / 1e6;
        m.add(key, area);
        if (key == "eps_m2") {
          if (piece.thickness != 80 && piece.thickness != 140) return Err("Unpriced EPS thickness");
          m.add(piece.thickness == 80 ? "eps_80_m2" : "eps_140_m2", area);
        }
        if (key == "cavity_m2") {
          final exterior = piece.source?.id == "cb5";
          if (piece.thickness != 80 && !(exterior && piece.thickness == 140)) return Err("Unpriced cavity thickness");
          m.add(exterior && piece.thickness == 80 ? "exterior_fill_80_m2" : "standard_fill_m2", area);
        }
      }
    }
    // Capture the wall schedule before roof members enter the shared counts.
    for (key in ["members", "operations", "rivets", "distinct_patterns", "distinct_blanks", "over_6m"])
      m.add("wall_" + key, m.get(key));
    m.add("anchors", frame.anchors.length);
    final roof = b.roofs[0], cover = roof.spec.cassetteCover;
    if (cover == null || (frame.cassettes.length == 0 && frame.purlins.length == 0)) return Err("Missing roof steel");
    final product = RoofPanelLayout.catalog().find(p -> cover.layers.length == 1
      && cover.layers[0].material == p.material);
    final layout = product == null ? null : new RoofPanelLayout(product);
    if (layout == null && (cover.layers.length != 3 || cover.layers[0].id != "da2"
      || cover.layers[1].id != "da3" || cover.layers[2].id != "da4"))
      return Err("Unknown roof cover. Choose the Pataias layered cover or a catalogue panel.");
    for (unit in frame.cassettes) {
      final ops = m.get("operations");
      _ = try steel(unit.schedule, "roof_kg", unit.joint.gauge);
      m.add("roof_operations", m.get("operations") - ops);
      m.add("roof_members", unit.schedule.length);
      m.add("roof_rivets", unit.rivets.length);
      m.add("rivets", unit.rivets.length);
      m.add("roof_rows", RoofPanelLayout.supports(unit).length);
      m.add("rake_m", 2 * unit.width / 1000);
      if (unit.neighbor == 0) m.add("high_edge_m", unit.length / 1000);
      else if (unit.index < unit.neighbor) m.add("ridge_m", unit.length / 1000);
      if (layout != null) _ = try layout.add(unit, RoofPanelLayout.supports(unit));
    }
    for (purlins in frame.purlins) {
      m.add("purlin_bay_mm", purlins.bay);
      for (part in purlins.parts) switch part.role {
        case "purlin": m.add("purlin_kg", part.kg());
          m.add("purlin_m", part.length / 1000);
        case "carrier": m.add("ceiling_carrier_m", part.length / 1000);
        default: m.add("roof_beam_kg", part.kg());
      }
      m.add("ridge_m", purlins.faces[0].length / 1000);
      for (face in purlins.faces) {
        m.add("roof_rows", purlins.rows.length);
        m.add("rake_m", 2 * face.width / 1000);
        if (layout != null) _ = try layout.add(face, purlins.rows);
      }
    }
    for (part in roof.trim) {
      if (part.covering && part.layer.id == cover.layers[cover.layers.length - 1].id)
        m.add("roof_m2", part.panels.area * roof.spec.slopeFactor() / 1e6);
      if (part.id.endsWith(":derived:fascia") || part.id.endsWith(":derived:soffit"))
        m.add(part.id.endsWith(":derived:fascia") ? "fascia_m2" : "soffit_m2",
          part.volume() / part.layer.thickness / 1e6);
      if (part.layer.id == "de8") m.add("roof_rim_m2", part.volume() / part.layer.thickness / 1e6);
      for (run in part.runs) {
        m.add("gutter_m", (run.end - run.start) / 1000);
        if (run.outlet != null) m.add("downpipes", 1);
      }
    }
    if (layout == null) m.add("built_up_m2", m.get("roof_m2"));
    else {
      if (Math.abs(layout.net - m.get("roof_m2")) > 0.00001) return Err("Panel layout differs from roof area");
      m.panels = layout;
      m.add("panel_count", layout.pieces.length);
      m.add("panel_m2", layout.net);
      m.add("panel_order_m2", layout.ordered);
      m.add("panel_" + layout.product.thickness + "_m2", layout.ordered);
      m.add("panel_order_kg", layout.ordered * layout.product.kgM2);
      m.add("panel_lap_m2", layout.endLaps);
      m.add("panel_trim_m2", layout.ordered - layout.net - layout.endLaps);
      m.add("panel_seam_m", layout.sideSeams);
    }
    for (item in RoomCourse.resolve(b)) switch item.course.layer.id {
      case "aa2": m.add("floor_m2", item.area() / 1e6);
      case "aa3": m.add("floor_insulation_m3", item.course.volume / 1e9);
      case "aa4": m.add("screed_m3", item.course.volume / 1e9);
      case "aa5": m.add("tile_adhesive_m3", item.course.volume / 1e9);
      case "aa6": m.add("tile_m2", item.area() / 1e6);
      case "aa8":
        m.add("skirting_m", item.length() / 1000);
        m.add("skirting_m2", item.area() / 1e6);
      case "aa10": m.add("cable_skirting_m", item.length() / 1000);
      case "dd3":
        m.add("raft_edge_insulation_m2", item.area() / 1e6);
        m.add("raft_edge_insulation_m", item.length() / 1000);
      case "da6": m.add("ceiling_m2", item.area() / 1e6);
      default:
    }
    for (level in b.storeys) {
      for (deck in level.decks) m.add("terrace_m2", deck.areaM2());
      for (wall in level.walls) for (o in wall.openings) {
        if (o.kind == "window") {
          m.add("window_m2", o.width * 1.0 * o.height / 1e6);
          m.add("window_glass_m2", HousingOpenings.glassM2(o));
          m.add("window_panes", o.paneCount());
          m.add("windows_" + o.operation.replace("-", "_"), 1);
          m.add("window_sills_m", o.sillThickness > 0 ? o.width / 1000 : 0);
        }
          else m.add(wall.neighbor == "" ? "external_doors" : "internal_doors", 1);
        if (o.shadeProjection > 0) {
          m.add("shades", 1);
          m.add("shade_m2", o.width * 1.0 * o.shadeProjection / 1e6);
          m.add("shade_m", o.width / 1000);
        }
      }
    }
    final fit = new HousingFitout(b);
    for (f in fit.fixtures) {
      final r = f.bounds;
      if (f.standard()) m.add("storage_bases_600", 1);
      if (f.role == "sink") m.add("sink_bay_mm", Math.max(r.width, r.depth));
      if (f.role == "shower" || f.role == "basin") m.add(f.role + "_footprint_m2", r.width * 1.0 * r.depth / 1e6);
    }
    if (fit.fixtures.exists(f -> f.role == "corner") && fit.tops.length == 0) m.add("worktop_review", 1);
    for (top in fit.tops) {
      m.add("worktop_m", Math.max(top.width, top.depth) / 1000);
      m.add("worktop_m2", top.width * 1.0 * top.depth / 1e6);
    }
    final services = try ServiceLayout.resolve(plan);
    final chambers:Array<String> = [];
    for (segment in services) {
      m.add(ServiceLayout.inSkirting(b, segment) ? "skirting_routes_m" : segment.system + "_m",
        segment.length() / 1000);
      // Every terminal ends exactly one segment.
      switch segment.b.device {
        case "socket", "light", "switch", "appliance": m.add("electrical_terminals", 1);
        case "outlet", "main-outlet": m.add("telecom_outlets", 1);
        default:
      }
      if (segment.system != "rain") continue;
      // A drop starts at an open gully. Each buried run ends at an access chamber.
      if (segment.vertical()) m.add("rain_gullies", 1);
      else if (!chambers.contains(segment.b.id)) chambers.push(segment.b.id);
    }
    // Several runs may leave the one cabinet that telecom routes need.
    if (services.exists(s -> s.a.device == "cabinet")) m.add("telecom_cabinets", 1);
    m.add("rain_chambers", chambers.length);
    final review = new ServiceReview(services);
    m.add("shared_containment_m", review.shared);
    m.add("peak_circuit_groups", review.peak);
    m.add("longest_board_path_m", review.longest);
    for (length in review.circuitMetres) m.add("circuit_routes_m", length);
    m.add("water_m", m.get("cold_m") + m.get("hot_m"));
    m.add("member_ratio", m.get("members") / 1027);
    for (p in plan.binding.value.servicePoint) if (p.device != "") m.add("devices", 1);
    for (key in [
      "grid_m2",
      "wall_kg",
      "board_m2",
      "eps_m2",
      "lining_m2",
      "roof_m2",
      "floor_m2",
      "tile_m2",
      "ceiling_m2"
    ])
      if (m.get(key) <= 0) return Err("Missing Pataias quantity " + key);
    return Ok(m);
  }
}
