package materia.bim.geometry;

import materia.bim.core.Building;

/** Geometry inputs in millimetres. Labels and finish names never invalidate a mesh. */
class GeometryIndex {
  final prototypes = Map<String, String>();
  final keys = Map<String, String>();

  public function new(snapshot:Building) {
    for (pad in snapshot.pads) keys.set(pad.id, pad.key());
    final raft = snapshot.raft;
    if (raft != null) keys.set(raft.id, raft.key());
    final strip = snapshot.foundation;
    if (strip != null) keys.set(strip.id, strip.key());
    for (s in snapshot.stairs) {
      for (group in s.groups) {
        final key = "stair:" + s.shapeKey() + group;
        prototypes.set(s.spec.id + group, key);
        keys.set(s.spec.id + group, '$key:${s.spec.x}:${s.spec.y}:${s.bottom}');
      }
    }
    for (r in snapshot.roofs) {
      for (part in r.trim) keys.set(part.id, part.key());
      final section = "roof:" + r.shapeKey();
      prototypes.set(r.spec.id, section);
      keys.set(r.spec.id, '$section:${r.west}:${r.south}:${r.low}');
    }
    for (b in snapshot.beams) {
      final section = 'beam:${b.sizeX()}:${b.sizeY()}:${b.spec.depth}';
      prototypes.set(b.spec.id, section);
      keys.set(b.spec.id, '$section:${b.left}:${b.south}:${b.bottom}');
    }
    for (c in snapshot.columns) {
      final section = 'column:${c.width}:${c.depth}:${c.height}';
      prototypes.set(c.id, section);
      keys.set(c.id, '$section:${c.x}:${c.y}:${c.bottom}');
    }
    for (level in snapshot.storeys) {
      for (part in snapshot.polygonParts(level)) {
        final key = part.key();
        keys.set(part.id, key);
        for (o in part.openings) keys.set(o.id, key + ":" + o.id);
      }
      final z = level.elevation;
      for (panel in level.slabs) {
        final s = panel.part;
        final courses = [for (part in panel.layers) part.layer.thickness].join("|");
        final section = 'slab:${s.width}:${s.depth}:${panel.thickness}:$courses' + panel.pocketKey();
        prototypes.set(panel.id, section);
        keys.set(panel.id, '$section:${s.x}:${s.y}:$z');
      }
      for (w in level.walls) {
        final head = materia.bim.core.Roof.headFor(snapshot, w);
        final depths = [for (part in materia.bim.core.WallLayer.ordered(w)) part.layer.thickness].join("/");
        final attachment = (head?.key ?? "") + ":" + depths;
        if (w.openings.length == 0) {
          prototypes.set(w.id,
            'wall:${w.vertical}:${w.assembly.thickness}:${w.span()}:${level.clearHeight}:$attachment');
        }
        final placement = '${w.left()}:${w.bottom()}:$z:${w.vertical}:${w.assembly.thickness}:${w.exteriorPositive}';
        final parts = ['wall:$placement:${w.span()}:${level.clearHeight}:$attachment'];
        for (o in w.openings) {
          final cut = '${o.along-w.startTrim}:${o.sill}:${o.width}:${o.height}:${o.cutKey()}';
          final insert = '${o.kind}:$placement:$cut:${o.frame()}:${o.layoutKey(w.assembly.thickness)}';
          keys.set(o.id, insert);
          keys.set(o.id + ":derived:frame", insert);
          if (o.lintelHeight > 0 || o.sillThickness > 0)
            keys.set(o.id + ":derived:trim", '$placement:$cut:${o.sillProjection}:${o.inside}');
          if (o.trim != null) {
            if (o.trim.cased()) keys.set(o.id + ":derived:casing", insert);
            if (o.trim.threshold != "none") keys.set(o.id + ":derived:threshold", insert);
          }
          parts.push(cut);
        }
        keys.set(w.id, parts.join("|"));
      }
    }
  }

  /** Identical local solids after centering. Hosts with cuts and opening inserts stay unique. */
  public function prototype(id:String):Null<String> return prototypes.get(id);

  public function same(previous:GeometryIndex, id:String):Bool
    return keys.exists(id) && keys.get(id) == previous.keys.get(id);
}
