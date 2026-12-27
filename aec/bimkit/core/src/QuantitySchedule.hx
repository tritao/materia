package bimkit.core;

import bimkit.core.QuantityQuery.ElementCategory;
import materialkit.MaterialProperties;
import materialkit.MaterialRef;

struct QuantityOption {
  public final id:String;
  public final label:String;
}

private typedef Contribution = {
  level:String, category:ElementCategory, assembly:String, element:String,
  key:String, name:String, material:String,
  lengthM:Float, netLayerM2:Float, projected:Float, roofSurfaceM2:Float, volumeM3:Float, massKg:Null<Float>
}

/** All areas count each layer. Roof-only areas exclude walls and floors.
    `lengthM` adds every measured run. `skirtingM` and `raftEdgeM` are its two parts,
    and `raftEdgeM` counts each layer around the raft. */
struct QuantityRow {
  public final key:String;
  public final name:String;
  public final material:String;
  public final elements:Array<String>;
  public final netLayerM2:Float;
  public final roofProjectedM2:Float;
  public final roofSurfaceM2:Float;
  public final volumeM3:Float;
  public final knownKg:Float;
  public final complete:Bool;
  public final lengthM:Float = 0;
  public final skirtingM:Float = 0;
  public final raftEdgeM:Float = 0;
}

class QuantitySummary {
  public final rows:Array<QuantityRow>;
  public final total:QuantityRow;

  internal function new(rows:Array<QuantityRow>, total:QuantityRow) {
    this.rows = rows;
    this.total = total;
  }
}

private class Accumulator {
  final elements:Array<String> = [];
  final seen:Map<String, Bool> = [];
  var length = 0.0;
  var skirting = 0.0;
  var raftEdge = 0.0;
  var net = 0.0;
  var projected = 0.0;
  var surface = 0.0;
  var volume = 0.0;
  var known = 0.0;
  var complete = true;
  final first:Null<Contribution>;

  public function new(?item:Contribution) first = item;

  public function add(item:Contribution):Void {
    if (!seen.exists(item.element)) {
      seen.set(item.element, true);
      elements.push(item.element);
    }
    length += item.lengthM;
    switch item.category {
      case Skirting: skirting += item.lengthM;
      case Foundations: raftEdge += item.lengthM;
      default:
    }
    net += item.netLayerM2;
    projected += item.projected;
    surface += item.roofSurfaceM2;
    volume += item.volumeM3;
    final kg = item.massKg;
    if (kg == null) complete = false;
    else known += kg;
  }

  public function finish():QuantityRow
    return new QuantityRow(first?.key ?? "", first?.name ?? "Total", first?.material ?? "", elements,
      net, projected, surface, volume, known, complete, length, skirting, raftEdge);
}

/** Net layer area is volume divided by thickness. The geometric roof surface
    is measured separately and never used to inflate vertical layer volumes. */
class QuantitySchedule {
  public final levels:Array<QuantityOption>;
  public final categories:Array<ElementCategory>;
  public final assemblies:Array<QuantityOption>;
  public final materials:Array<QuantityOption>;
  final items:Array<Contribution> = [];

  public function new(building:Building) {
    final types:Array<ElementCategory> = [];
    final groups:Array<QuantityOption> = [];
    final choices:Array<QuantityOption> = [];
    final groupIds:Map<String, Bool> = [];
    final materialIds:Map<String, Bool> = [];

    function add(level:String, category:ElementCategory, id:String, assembly:Null<Assembly>, layer:Null<Layer>,
        thickness:Float, volume:Float, surface:Float, trim:Bool = false, ?planArea:Float, lengthM:Float = 0):Void {
      final def = layer?.definition;
      final key = layer != null && def != null ? new MaterialRef(layer.origin, def.id).key()
        : layer == null ? "plain:" + '${category}' : "layer:" + layer.id;
      final name = def?.name ?? layer?.material ?? ("Plain " + '${category}');
      final group = assembly?.id ?? ":plain";
      if (!types.contains(category)) types.push(category);
      if (!groupIds.exists(group)) {
        groups.push(new QuantityOption(group, assembly?.label ?? "No assembly"));
        groupIds.set(group, true);
      }
      if (!materialIds.exists(key)) {
        choices.push(new QuantityOption(key, name));
        materialIds.set(key, true);
      }
      final kg = def == null || !Math.isFinite(def.physical.density) || def.physical.density <= 0
        ? null : MaterialProperties.massKg(def, volume);
      items.push({
        level: level,
        category: category,
        assembly: group,
        element: id,
        key: key,
        name: name,
        material: def?.id ?? "",
        lengthM: lengthM,
        netLayerM2: (category == Foundations && planArea != null ? planArea : volume / thickness) / 1e6,
        projected: category == Roofs && !trim ? (planArea ?? volume / thickness) / 1e6 : 0,
        roofSurfaceM2: surface,
        volumeM3: volume / 1e9,
        massKg: kg
      });
    }

    function panel(level:String, category:ElementCategory, id:String, assembly:Null<Assembly>, parts:Array<PanelLayer>,
        thickness:Float, volume:Float, surface:Float):Void {
      if (parts.length == 0) add(level, category, id, assembly, null, thickness, volume, surface);
      for (part in parts) add(level, category, id, assembly, part.layer, part.layer.thickness, part.volume, surface);
    }

    final raft = building.raft;
    if (raft != null) {
      add(raft.spec.level, Foundations, raft.id, null,
        new Layer("strip:concrete", "Concrete", raft.spec.thickness),
        raft.spec.thickness, raft.volume(), 0, false, raft.area);
    }
    if (raft != null) {
      for (p in building.raftEdge) {
        add(raft.spec.level, Foundations, building.raftEdge[0].id,
          p.assembly,
          p.assembly == null ? null : p.assembly.layers[0], p.depth, p.volume(), 0, false, null, p.length() / 1000);
      }
    }
    for (pad in building.pads) {
      final s = pad.column.pad;
      if (s == null) continue;
      for (part in pad.parts) {
        final thickness = part.bottom >= pad.bottom + s.thickness ? s.pedestal : s.thickness;
        add(pad.column.base, Foundations, pad.id, null, new Layer("strip:concrete", "Concrete", thickness),
          thickness, part.volume(), 0);
      }
    }
    final strip = building.foundation;
    if (strip != null) {
      add(strip.spec.level, Foundations, strip.id, null,
        new Layer("strip:concrete", "Concrete", strip.spec.depth),
        strip.spec.depth, strip.volume(), 0, false, strip.area);
    }
    for (level in building.storeys) {
      for (wall in level.walls) {
        final head = Roof.headFor(building, wall);
        for (part in WallLayer.ordered(wall)) {
          add(level.id, Walls, wall.id, wall.assembly, part.layer, part.layer.thickness,
            part.volume(wall, level.clearHeight, head), 0);
        }
      }
      for (room in level.polygons) {
        final floor = room.parts[0];
        panel(level.id, Slabs, floor.id, floor.assembly, floor.layers(), floor.height, floor.volume(), 0);
      }
      for (deck in level.decks) {
        for (p in deck.parts) {
          if (deck.framed() && p.id.contains(":derived:guard-")) {
            final glass = p.id.contains(":derived:guard-glass-");
            final size = glass ? 12 : p.id.contains(":derived:guard-bar-") ? 16 : 40;
            final material = new Layer(glass ? "deck:glass" : "deck:metal", glass ? "Guard glass" : "Guard metal",
              size);
            add(level.id, Decks, p.id, null, material, size, p.volume(), 0);
          } else {
            panel(level.id, Decks, p.id, p.assembly, p.layers(), p.height, p.volume(), 0);
          }
        }
      }
      function finish(id:String):Void {
        final parts = building.floorFinishes.get(id);
        if (parts != null) {
          for (p in parts)
            panel(level.id, Finishes, parts[0].id, p.assembly, p.layers(), p.height, p.volume(), 0);
        }
        final lining = building.wallFinishes.get(id);
        if (lining != null && lining.parts.length > 0) {
          for (layer in lining.assembly.layers) {
            add(level.id, WallFinishes, lining.parts[0].id, lining.assembly, layer, layer.thickness,
              lining.area * layer.thickness, 0);
          }
        }
        final trim = building.skirtings.get(id);
        if (trim != null) {
          for (p in trim) {
            add(level.id, Skirting, trim[0].id, p.assembly, p.assembly == null ? null : p.assembly.layers[0], p.depth,
              p.volume(), 0, false, null, p.length() / 1000);
          }
        }
        final ceiling = building.roomCeilings.get(id);
        if (ceiling != null) {
          for (p in ceiling)
            panel(level.id, Ceilings, ceiling[0].id, p.assembly, p.layers(), p.height, p.volume(), 0);
        }
      }
      for (room in level.spaces) finish(room.id);
      for (room in level.polygons) finish(room.id);
      // Framed panels are spatial hosts. Their physical steel is scheduled by FramingKit.
      for (s in level.slabs) {
        if (s.floorProfile == "") {
          panel(level.id, Slabs, s.id, s.assembly, s.layers, s.thickness,
            s.volume(), 0);
        }
      }
    }
    for (r in building.roofs) {
      if (!r.spec.framed()) {
        panel(r.spec.level, Roofs, r.spec.id, r.spec.assembly,
          r.layers, r.spec.thickness, r.volume(), r.netSurfaceM2);
      }
    }
    for (r in building.roofs) {
      for (part in r.trim) {
        if (part.covering) {
          add(r.spec.level, Roofs, r.spec.id, r.spec.cassetteCover, part.layer, part.layer.thickness,
            part.volume(), part.panels.area * r.spec.slopeFactor() / 1e6, false, part.panels.area);
          continue;
        }
        final d = r.spec.dormers.find(d -> part.id == d.id + ":derived:roof");
        final slope = d == null || d.form == "flat" ? 0.0 : d.pitch / 100;
        var projected = part.panels.area;
        for (w in part.wedges) projected += w.top.area;
        if (d != null && projected == 0) projected = d.width * 1.0 * d.depth;
        final surface = d == null ? 0.0 : projected * Math.sqrt(1 + slope * slope) / 1e6;
        add(r.spec.level, Roofs, r.spec.id, null, part.layer, part.layer.thickness, part.volume(), surface, d == null,
          projected);
      }
    }
    levels = [for (l in building.storeys) new QuantityOption(l.id, l.label)];
    categories = types;
    assemblies = groups;
    materials = choices;
  }

  public function summarize(?query:QuantityQuery):QuantitySummary {
    final q = query ?? new QuantityQuery();
    final rows:Array<Accumulator> = [];
    final total = new Accumulator();
    final index:Map<String, Accumulator> = [];
    for (item in items) {
      if ((q.level != "" && item.level != q.level) || (q.category != null && item.category != q.category)
        || (q.assembly != "" && item.assembly != q.assembly) || (q.material != "" && item.key != q.material)) {
        continue;
      }
      var row = index.get(item.key);
      if (row == null) {
        row = new Accumulator(item);
        index.set(item.key, row);
        rows.push(row);
      }
      row.add(item);
      total.add(item);
    }
    return new QuantitySummary([for (row in rows) row.finish()], total.finish());
  }
}
