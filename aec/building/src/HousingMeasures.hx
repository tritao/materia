package materia.building;

import materia.arch.Plan;
import materia.arch.ServiceLayout;
import materia.arch.ServiceReview;
import materia.bim.core.Building;
import materia.framing.FramingMachining.MemberSchedule;
import materia.framing.ResolvedFraming;
import materia.framing.RoofPanelLayout;
import materia.framing.RoomCourse;
import materia.framing.SteelPreset;
import materia.framing.authoring.FramingAuthoring;
import materia.supply.SupplyAccounting.QuantityBasis;

/** Snapshot of a building's geometry, framing, enclosure, fitout, and service takeoffs. No live plan references. */
class HousingMeasures {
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

  /** Whether a building represents a framed residential dwelling eligible for the Pataias housing rate sheet. */
  public static function isResidential(building:Building):Bool {
    var hasLivingOrBedroom = false;
    var hasSteelWall = false;
    for (level in building.storeys) {
      for (space in level.spaces) {
        if (space.use == "living" || space.use == "bedroom") hasLivingOrBedroom = true;
      }
      for (wall in level.walls) {
        if (wall.assembly.coreThickness > 0) hasSteelWall = true;
      }
    }
    final hasFoundation = building.raft != null || building.foundation != null || building.pads.length > 0;
    return hasLivingOrBedroom && hasSteelWall && hasFoundation && building.roofs.length > 0;
  }

  function add(key:String, n:Float):Void {
    if (!values.exists(key)) keys.push(key);
    values.set(key, get(key) + n);
  }

  function new() {}

  public static function read(plan:Plan, ?resolved:ResolvedFraming):Result<HousingMeasures, String> {
    final m = HousingMeasures();
    final b = plan.building;
    m.add("grid_m2", plan.areaM2());
    m.add("usable_m2", plan.usableAreaM2());
    final raft = b.raft;
    if (raft != null) {
      m.add("raft_m3", raft.volume() / 1e9);
      m.add("raft_m2", raft.area / 1e6);
      m.add("raft_mat_m3", raft.area * raft.spec.thickness / 1e9);
      m.add("raft_edge_m2", raft.edgeArea / 1e6);
      m.add("raft_edge_m3", raft.edgeArea * raft.spec.edgeDrop / 1e9);
    }
    var concreteM3 = 0.0;
    for (part in BuildingBudget.measureConcrete(b)) concreteM3 += part.volumeM3;
    if (concreteM3 > 1e-6) m.add("concrete_m3", concreteM3);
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
    final frame = resolved ?? ResolvedFraming(b);
    final profiles = SteelPreset.catalog();
    final sizes:Map<String, Bool> = [];
    final patterns:Map<String, Bool> = [];
    function steel(entries:Array<MemberSchedule>, key:String, gauge:Float):Result<Bool, String> {
      for (entry in entries) {
        final part = entry.member;
        final sheet = part.sheetPiece;
        var kg = 0.0;
        if (sheet != null) {
          kg = part.length * sheet.blank * gauge * 7850 / 1e9;
        }
        else {
          final section = part.component.section;
          final profile:Null<steelkit.Channel> = if (part.role == "blocking" && section != null)
            steelkit.Channel(part.profile, part.component.depth, part.component.height, section.lip,
            section.thickness) else profiles.find(p -> p.profile == part.profile)
            ?? (if (section == null) null else steelkit.Channel(part.profile, part.component.depth,
            part.component.height, section.lip,
            section.thickness));
          if (profile == null) return Err("Missing section mass for " + part.profile);
          kg = profile.stockKg(part.length);
          m.add("channel_m", part.length / 1000);
        }
        m.add(key, kg);
        m.add("steel_kg", kg);
        m.add("members", 1);
        final forming = materia.framing.SteelFraming.formingOperation(part);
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
      for (opening in run.wall.openings) {
        if (opening.steelReinforced) m.add("reinforced_openings", 1);
      }
      m.add("rivets", run.rivets.length);
      for (piece in run.sheathing) {
        final sourceId = piece.source?.id ?? "";
        final area = piece.area() / 1e6;
        switch sourceId {
          case "cb2", "cb6":
            m.add("board_m2", area);
          case "cb3":
            if (piece.thickness != 80 && piece.thickness != 140) return Err("Unpriced EPS thickness");
            m.add("eps_m2", area);
            m.add(piece.thickness == 80 ? "eps_80_m2" : "eps_140_m2", area);
          case "cb4":
            m.add("render_m2", area);
          case "cb5", "ca3":
            final exterior = sourceId == "cb5";
            if (piece.thickness != 80 && !(exterior && piece.thickness == 140)) return Err("Unpriced cavity thickness");
            m.add("cavity_m2", area);
            m.add(exterior && piece.thickness == 80 ? "exterior_fill_80_m2" : "standard_fill_m2", area);
          case "ca1", "ca2", "ca4", "cb1":
            m.add("lining_m2", area);
          default:
            switch piece.face {
              case "cavity":
                m.add("cavity_m2", area);
                m.add("standard_fill_m2", area);
              case "interior":
                m.add("lining_m2", area);
              case "opening":
                final lowerMat = piece.material.toLowerCase();
                final isInterior = lowerMat.contains("gypsum") || lowerMat.contains("plaster");
                m.add(isInterior ? "lining_m2" : "board_m2", area);
              default:
                m.add("board_m2", area);
            }
        }
      }
    }
    // Capture the wall schedule before floor and roof members enter the shared counts.
    for (key in ["members", "operations", "rivets", "distinct_patterns", "distinct_blanks", "over_6m"])
      m.add("wall_" + key, m.get(key));
    for (floor in frame.floors) {
      final ops = m.get("operations");
      _ = try steel(floor.schedule, "floor_steel_kg", 0);
      m.add("floor_operations", m.get("operations") - ops);
      m.add("floor_members", floor.schedule.length);
      m.add("floor_rivets", floor.rivets.length);
      m.add("rivets", floor.rivets.length);
    }
    m.add("anchors", frame.anchors.length);
    final extWallM2 = BuildingBudget.exteriorWallAreaM2(b);
    if (extWallM2 > 1e-6) m.add("ext_wall_m2", extWallM2);

    final catalogPanels = RoofPanelLayout.catalog();
    final roofLayouts:Map<String, RoofPanelLayout> = [];
    final roofProducts:Map<String, materia.framing.RoofPanelLayout.PanelProduct> = [];
    for (roof in b.roofs) {
      final cover = roof.spec.cassetteCover ?? roof.spec.assembly;
      final product = cover == null ? null
        : catalogPanels.find(p -> cover.layers.length == 1 && cover.layers[0].material == p.material);
      if (product != null) {
        roofProducts.set(roof.spec.id, product);
        final hasFramedCover = roof.spec.cassetteCover != null
          && (frame.cassettes.exists(u -> u.roof.spec.id == roof.spec.id)
          || frame.purlins.exists(p -> p.roof.spec.id == roof.spec.id));
        if (hasFramedCover) roofLayouts.set(roof.spec.id, RoofPanelLayout(product));
      }
    }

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
      final layout = roofLayouts.get(unit.roof.spec.id);
      if (layout != null) _ = try layout.add(unit, RoofPanelLayout.supports(unit));
    }
    for (roofFrame in frame.generalRoofs) {
      final ops = m.get("operations");
      final sched = [for (rm in roofFrame.members) rm.toMemberSchedule()];
      _ = try steel(sched, "roof_kg", 0);
      m.add("roof_operations", m.get("operations") - ops);
      m.add("roof_members", sched.length);
    }
    for (purlins in frame.purlins) {
      m.add("purlin_bay_mm", purlins.bay);
      for (part in purlins.parts) {
        switch part.role {
          case "purlin": m.add("purlin_kg", part.kg());
            m.add("purlin_m", part.length / 1000);
          case "carrier": m.add("ceiling_carrier_m", part.length / 1000);
          default: m.add("roof_beam_kg", part.kg());
        }
      }
      m.add("ridge_m", purlins.faces[0].length / 1000);
      final layout = roofLayouts.get(purlins.roof.spec.id);
      for (face in purlins.faces) {
        m.add("roof_rows", purlins.rows.length);
        m.add("rake_m", 2 * face.width / 1000);
        if (layout != null) _ = try layout.add(face, purlins.rows);
      }
    }
    for (roof in b.roofs) {
      final cover = roof.spec.cassetteCover;
      var roofAreaM2 = 0.0;
      for (part in roof.trim) {
        if (cover != null && part.covering && part.layer.id == cover.layers[cover.layers.length - 1].id)
          roofAreaM2 += part.panels.area * roof.spec.slopeFactor() / 1e6;
        if (part.id.endsWith(":derived:fascia") || part.id.endsWith(":derived:soffit")) {
          m.add(part.id.endsWith(":derived:fascia") ? "fascia_m2" : "soffit_m2",
            part.volume() / part.layer.thickness / 1e6);
        }
        if (part.layer.id == "de8") m.add("roof_rim_m2", part.volume() / part.layer.thickness / 1e6);
        for (run in part.runs) {
          m.add("gutter_m", (run.end - run.start) / 1000);
          if (run.outlet != null) m.add("downpipes", 1);
        }
      }
      if (roofAreaM2 <= 1e-6 && roof.netSurfaceM2 > 1e-6) roofAreaM2 = roof.netSurfaceM2;
      if (roofAreaM2 > 1e-6) m.add("roof_m2", roofAreaM2);
      final layout = roofLayouts.get(roof.spec.id);
      final product = roofProducts.get(roof.spec.id);
      if (layout != null) {
        if (Math.abs(layout.net - roofAreaM2) > 0.00001) return Err("Panel layout differs from roof area");
        if (m.panels == null) m.panels = layout;
        m.add("panel_count", layout.pieces.length);
        m.add("panel_m2", layout.net);
        m.add("panel_order_m2", layout.ordered);
        m.add("panel_" + layout.product.thickness + "_m2", layout.ordered);
        m.add("panel_order_kg", layout.ordered * layout.product.kgM2);
        m.add("panel_lap_m2", layout.endLaps);
        m.add("panel_trim_m2", layout.ordered - layout.net - layout.endLaps);
        m.add("panel_seam_m", layout.sideSeams);
      } else if (product != null && roofAreaM2 > 1e-6) {
        m.add("panel_m2", roofAreaM2);
        m.add("panel_order_m2", roofAreaM2);
        m.add("panel_" + product.thickness + "_m2", roofAreaM2);
        m.add("panel_order_kg", roofAreaM2 * product.kgM2);
      } else if (roofAreaM2 > 1e-6) {
        m.add("built_up_m2", roofAreaM2);
      }
    }

    final seenFloors:Map<String, Bool> = [];
    final seenCeilings:Map<String, Bool> = [];
    var genericFloorM2 = 0.0;
    var genericCeilingM2 = 0.0;
    for (item in RoomCourse.resolve(b)) {
      if (item.role == "floor-finish" && !seenFloors.exists(item.part.id)) {
        seenFloors.set(item.part.id, true);
        genericFloorM2 += item.area() / 1e6;
      } else if (item.role == "room-ceiling" && !seenCeilings.exists(item.part.id)) {
        seenCeilings.set(item.part.id, true);
        genericCeilingM2 += item.area() / 1e6;
      }
      switch item.course.layer.id {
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
    }
    if (m.get("floor_m2") <= 1e-6 && genericFloorM2 > 1e-6) m.add("floor_m2", genericFloorM2);
    if (m.get("ceiling_m2") <= 1e-6 && genericCeilingM2 > 1e-6) m.add("ceiling_m2", genericCeilingM2);
    if (m.get("lining_m2") <= 1e-6) {
      var finishLiningM2 = 0.0;
      for (finish in b.wallFinishes) {
        if (finish.area > 0) finishLiningM2 += finish.area / 1e6;
      }
      if (finishLiningM2 > 1e-6) m.add("lining_m2", finishLiningM2);
    }

    for (level in b.storeys) {
      for (deck in level.decks) m.add("terrace_m2", deck.areaM2());
      for (wall in level.walls) {
        for (o in wall.openings) {
          if (o.kind == "window") {
            m.add("window_m2", o.width * 1.0 * o.height / 1e6);
            m.add("window_glass_m2", HousingOpenings.glassM2(o));
            m.add("window_panes", o.paneCount());
            m.add("windows_" + o.operation.replace("-", "_"), 1);
            m.add("window_sills_m", o.sillThickness > 0 ? o.width / 1000 : 0);
          }
          else {
            m.add(wall.neighbor == "" ? "external_doors" : "internal_doors", 1);
          }
          if (o.shadeProjection > 0) {
            m.add("shades", 1);
            m.add("shade_m2", o.width * 1.0 * o.shadeProjection / 1e6);
            m.add("shade_m", o.width / 1000);
          }
        }
      }
    }
    final fit = HousingFitout(b);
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
    final services = try ServiceLayout.resolve(plan, plan.framing ?? FramingAuthoring.extension());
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
    final review = ServiceReview(services);
    m.add("shared_containment_m", review.shared);
    m.add("peak_circuit_groups", review.peak);
    m.add("longest_board_path_m", review.longest);
    for (length in review.circuitMetres) m.add("circuit_routes_m", length);
    m.add("water_m", m.get("cold_m") + m.get("hot_m"));
    m.add("member_ratio", m.get("members") / 1027);
    for (p in plan.binding.value.servicePoint) {
      if (p.device != "") m.add("devices", 1);
    }
    return Ok(m);
  }
}
