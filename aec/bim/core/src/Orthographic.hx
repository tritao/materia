package materia.bim.core;

import materia.bim.core.Boundary.Face;
import materia.bim.core.Section.SectionFace;
import materia.bim.core.Section.SectionKind;

enum Projection {
  Cut(horizontal:Bool, position:Float);
  Exterior(from:Face);
}

private typedef OpeningBand = {
  final l:Float;
  final r:Float;
  final a:Float;
  final b:Float;
  final start:Float;
  final end:Float;
}

private typedef PrismSpec = {
  final base:Float;
  final flat:Bool;
  final vertical:Bool;
  final profile:Array<Roof.ProfilePoint>;
  final startDepth:Float;
  final endDepth:Float;
}

private typedef BoxBounds = {
  final x:Float;
  final y:Float;
  final east:Float;
  final north:Float;
  final low:Float;
  final high:Float;
}

private typedef ProjectedRect = {
  final l:Float;
  final r:Float;
  final low:Float;
  final high:Float;
  final depth:Float;
}

/** Projected faces in paint order. A null outline denotes a rectangle. */
class Orthographic {
  final layers:Array<{face:SectionFace, depth:Float, order:Int}> = [];
  final alongX:Bool;
  final offset:Float;
  final exterior:Bool;
  final reverse:Bool;
  final fromHigh:Bool;
  public final faces:Array<SectionFace> = [];
  public final proposed:Array<{u:Float, z:Float, endU:Float, endZ:Float}> = [];
  public final channelConflicts:Array<{path:Array<materia.terrain.Terrain.Vertex>, message:String, concrete:Bool}> = [];
  public final ground:Array<{u:Float, z:Float, endU:Float, endZ:Float}> = [];
  public private(set) var left:Float = 0;
  public private(set) var right:Float = 0;
  public private(set) var bottom:Float = 0;
  public private(set) var top:Float = 0;

  public function new(building:Building, projection:Projection) {
    final side:Null<Face> = switch projection {
      case Exterior(value): value;
      case Cut(_, _): null;
    }
    alongX = switch projection {
      case Cut(horizontal, _): horizontal;
      case Exterior(value): value == South || value == North;
    }
    offset = switch projection {
      case Cut(_, position): position;
      case Exterior(_): 0.0;
    }
    exterior = side != null;
    reverse = side == North || side == West;
    fromHigh = side == North || side == East;
    bottom = building.storeys[0].elevation;
    top = bottom;
    if (!exterior) {
      addPads(building);
      if (building.foundation != null) addStripFoundation(building.foundation);
      if (building.raft != null) addRaftFoundation(building.raft);
    }
    for (level in building.storeys) addStorey(building, level);
    for (s in building.stairs) {
      for (p in s.pieces) {
        prism(s.spec.id, Flight, {
          base: s.bottom,
          flat: p.horizontal,
          vertical: p.vertical,
          profile: p.path,
          startDepth: p.low,
          endDepth: p.high
        });
      }
    }
    for (b in building.beams) {
      box(b.spec.id, Girder, {
        x: b.left,
        y: b.south,
        east: b.left + b.sizeX(),
        north: b.south + b.sizeY(),
        low: b.bottom,
        high: b.bottom + b.spec.depth
      });
    }
    for (c in building.columns) {
      box(c.id, Post, {
        x: c.left(),
        y: c.south(),
        east: c.left() + c.width,
        north: c.south() + c.depth,
        low: c.bottom,
        high: c.bottom * 1.0 + c.height
      });
    }
    for (r in building.roofs) addRoof(r);
    finalizeBoundsAndSite(building);
  }

  function spans(parts:Array<StripFoundation.StripRect>):Array<{left:Float, right:Float}> {
    final result:Array<{left:Float, right:Float}> = [];
    // The sweep emits rectangles in west-to-east, then south-to-north order.
    // Merge contiguous cuts so the decomposition never draws false joints.
    var start = 0.0, end = 0.0;
    for (p in parts) {
      if (alongX ? offset < p.south || offset >= p.north : offset < p.west || offset >= p.east) continue;
      final a = alongX ? p.west : p.south;
      if (start == end || a > end) {
        if (start < end) result.push({left: start, right: end});
        start = a;
      }
      end = alongX ? p.east : p.north;
    }
    if (start < end) result.push({left: start, right: end});
    return result;
  }

  function polygonHits(path:Array<PolygonRoom.Corner>, id:String, kind:SectionKind, low:Float,
      high:Float):Array<Float> {
    final hits:Array<Float> = [];
    var a = path[path.length - 1];
    for (b in path) {
      final u = alongX ? a.x : a.y;
      final v = alongX ? b.x : b.y;
      final p = alongX ? a.y : a.x;
      final q = alongX ? b.y : b.x;
      if (exterior) {
        project(id, kind, {
          l: Math.min(u, v),
          r: Math.max(u, v),
          low: low,
          high: high,
          depth: (fromHigh ? -1 : 1) * (p + q) / 2
        });
      } else if ((p > offset) != (q > offset)) hits.push(u + (offset - p) * (v - u) / (q - p));
      a = b;
    }
    hits.sort((u, v) -> std.Comparison.compare(u, v));
    return hits;
  }

  function addPads(building:Building):Void {
    for (pad in building.pads) {
      for (p in pad.parts) {
        if (p.path == null) {
          box(pad.id, Floor, {
            x: p.west,
            y: p.south,
            east: p.east,
            north: p.north,
            low: p.bottom,
            high: p.top
          });
        }
        else {
          final hits = polygonHits(p.path, pad.id, Floor, p.bottom, p.top);
          if (hits.length == 2 && hits[1] > hits[0]) add(pad.id, Floor, hits[0], hits[1], p.bottom, p.top);
        }
      }
    }
  }

  function addStripFoundation(strip:StripFoundation):Void {
    final cuts:Array<{left:Float, right:Float, base:Float}> = [];
    for (pour in strip.pours) {
      final hits = polygonHits(pour.path, strip.id, Floor, pour.base, strip.top);
      var j = 1;
      while (j < hits.length) {
        if (hits[j] > hits[j - 1]) cuts.push({left: hits[j - 1], right: hits[j], base: pour.base});
        j += 2;
      }
    }
    for (p in strip.boxes) {
      if (alongX ? offset < p.south || offset >= p.north : offset < p.west || offset >= p.east) continue;
      cuts.push({left: alongX ? p.west : p.south, right: alongX ? p.east : p.north, base: p.bottom});
    }
    cuts.sort((a, b) -> std.Comparison.compare(a.left, b.left));
    var i = 0;
    while (i < cuts.length) {
      final first = cuts[i++];
      var end = first.right;
      var base = first.base;
      var low = base;
      final path:Array<Roof.ProfilePoint> = [{u: first.left, z: strip.top}, {u: first.left, z: base}];
      while (i < cuts.length && Math.abs(cuts[i].left - end) < 0.000001) {
        final next = cuts[i++];
        if (next.base != base) {
          path.push({u: end, z: base});
          base = next.base;
          low = Math.min(low, base);
          path.push({u: end, z: base});
        }
        end = next.right;
      }
      if (path.length == 2) {
        add(strip.id, Floor, first.left, end, base, strip.top);
      }
      else {
        path.push({u: end, z: base});
        path.push({u: end, z: strip.top});
        faces.push(SectionFace(strip.id, Floor, first.left, end, low, strip.top, path));
      }
    }
  }

  function addRaftFoundation(raft:RaftFoundation):Void {
    final seat = raft.top - raft.spec.thickness;
    final mat = raft.polygon;
    final edges = mat == null || mat.rim == null ? spans(raft.edges) : PolygonMat.section(mat.rim, alongX, offset);
    final deck = mat == null ? spans(raft.footprint) : PolygonMat.section(mat.deck, alongX, offset);
    for (run in deck) {
      // Trace the underside in one path so the downstand has no joint line.
      final path:Array<Roof.ProfilePoint> = [{u: run.left, z: raft.top}];
      var cursor = run.left;
      for (edge in edges) {
        if (edge.right <= run.left || edge.left >= run.right) continue;
        if (cursor < edge.left) {
          path.push({u: cursor, z: seat});
          path.push({u: edge.left, z: seat});
        }
        path.push({u: edge.left, z: raft.bottom});
        path.push({u: edge.right, z: raft.bottom});
        cursor = edge.right;
      }
      if (cursor < run.right) {
        path.push({u: cursor, z: seat});
        path.push({u: run.right, z: seat});
      }
      path.push({u: run.right, z: raft.top});
      faces.push(SectionFace(raft.id, Floor, run.left, run.right, cursor == run.left ? seat : raft.bottom,
        raft.top, path));
    }
  }

  function addStorey(building:Building, level:Storey):Void {
    final z = level.elevation;
    bottom = Math.min(bottom, z);
    top = Math.max(top, z * 1.0 + level.height);
    addPolygonParts(building, level);
    addSlabs(level, z);
    addWalls(building, level, z);
  }

  function addSlopingPart(part:PolygonRoom.PolygonPart, kind:SectionKind, low:Float):Void {
    // A rectangular outdoor course has parallel, pitched upper and lower faces.
    final a = part.path[0];
    final b = part.path[2];
    final l = alongX ? a.x : a.y;
    final r = alongX ? b.x : b.y;
    final near = alongX ? a.y : a.x;
    final far = alongX ? b.y : b.x;
    if (!exterior && (offset < near || offset >= far)) return;
    function rise(u:Float, v:Float):Float return alongX ? part.rise(u, v) : part.rise(v, u);
    function course(leftVal:Float, rightVal:Float, height:Float, depth:Float, layer:Null<Layer>, index:Int):Void {
      final x = reverse ? -r : l;
      final y = reverse ? -l : r;
      final from = reverse ? rightVal : leftVal;
      final to = reverse ? leftVal : rightVal;
      final face = SectionFace(part.id, kind, x, y, Math.min(from, to), Math.max(from, to) + height,
        [{u: x, z: from}, {u: y, z: to}, {u: y, z: to + height}, {u: x, z: from + height}], layer, index);
      if (exterior) layers.push({face: face, depth: depth, order: layers.length});
      else faces.push(face);
      bottom = Math.min(bottom, face.bottom);
      top = Math.max(top, face.top);
    }
    if (exterior) {
      final depth = fromHigh ? far : near;
      final lower = Math.min(rise(l, near), rise(l, far));
      final extra = Math.abs(rise(l, near) - rise(l, far));
      course(low + lower, low + lower + rise(r, depth) - rise(l, depth), part.height + extra,
        fromHigh ? -depth : depth, null, 0);
    } else {
      final leftVal = low + rise(l, offset);
      final rightVal = low + rise(r, offset);
      final courses = part.layers();
      if (courses.length == 0) course(leftVal, rightVal, part.height, 0, null, 0);
      for (j in 0...courses.length) {
        final c = courses[j];
        course(leftVal + c.offset, rightVal + c.offset, c.layer.thickness, 0, c.layer, j);
      }
    }
  }

  function addPolygonOpeningBand(part:PolygonRoom.PolygonPart, o:Opening, first:Int, sill:Float,
      band:OpeningBand, fill:Null<SectionKind>):Void {
    final path = [for (p in [
      [band.l, band.a],
      [band.r, band.a],
      [band.r, band.b],
      [band.l, band.b]
    ]) part.point(o.along + p[0], p[1] - part.depth / 2)];
    final cuts:Array<Float> = [];
    var prev = path[3];
    for (p in path) {
      final x = alongX ? prev.x : prev.y;
      final y = alongX ? prev.y : prev.x;
      final u = alongX ? p.x : p.y;
      final v = alongX ? p.y : p.x;
      if ((y > offset) != (v > offset)) cuts.push(x + (offset - y) * (u - x) / (v - y));
      prev = p;
    }
    if (cuts.length != 2) return;
    final cutLeft = Math.min(cuts[0], cuts[1]);
    final cutRight = Math.max(cuts[0], cuts[1]);
    if (fill == null) subtract(first, true, cutLeft, cutRight, sill + band.start, sill + band.end);
    else add(o.id, fill, cutLeft, cutRight, sill + band.start, sill + band.end);
  }

  function addPolygonParts(building:Building, level:Storey):Void {
    for (part in building.polygonParts(level)) {
      final first = faces.length;
      final low = part.bottom;
      final high = low + part.height;
      final kind = part.floor ? Floor : WallBody;
      if (part.sloping()) {
        addSlopingPart(part, kind, low);
        continue;
      }
      final hits = polygonHits(part.path, part.id, kind, low, high);
      final courses = part.assembly?.layers ?? [];
      var i = 1;
      while (i < hits.length) {
        if (courses.length == 0) add(part.id, kind, hits[i - 1], hits[i], low, high);
        else if (hits[i - 1] < hits[i]) {
          var base = low;
          for (j in 0...courses.length) {
            final layer = courses[j];
            faces.push(SectionFace(part.id, kind, hits[i - 1], hits[i], base, base + layer.thickness, null, layer,
              j));
            base += layer.thickness;
          }
        }
        i += 2;
      }
      for (o in part.openings) {
        final sill = low + o.sill;
        if (exterior) {
          final normal = alongX ? part.ux() : -part.uy();
          if (Math.abs(normal) < 1e-8) continue;
          final faceSide = (normal > 0) == fromHigh ? part.depth / 2 : -part.depth / 2;
          final a = part.point(o.along, faceSide);
          final b = part.point(o.along + o.width, faceSide);
          final u = alongX ? a.x : a.y;
          final v = alongX ? b.x : b.y;
          final depth = fromHigh ? -Math.max(alongX ? a.y : a.x, alongX ? b.y : b.x)
            : Math.min(alongX ? a.y : a.x, alongX ? b.y : b.x);
          project(o.id, o.kind == "door" ? Door : Window, {
            l: Math.min(u, v),
            r: Math.max(u, v),
            low: sill,
            high: sill + o.height,
            depth: depth
          });
        } else {
          addPolygonOpeningBand(part, o, first, sill, {
            l: 0,
            r: o.width,
            a: 0,
            b: part.depth,
            start: -o.cutBelow(),
            end: o.height
          }, null);
          if (o.lintelHeight > 0) {
            addPolygonOpeningBand(part, o, first, sill, {
              l: -o.bearing(),
              r: o.width + o.bearing(),
              a: 0,
              b: part.depth,
              start: o.height,
              end: o.height + o.lintelHeight
            }, null);
          }
          insertPieces(o, part.depth, (k, l, r, a, b, pz, h) -> addPolygonOpeningBand(part, o, first, sill, {
            l: l,
            r: r,
            a: a,
            b: b,
            start: pz,
            end: h
          }, k));
        }
      }
    }
  }

  function addSlabs(level:Storey, z:Float):Void {
    for (slab in level.slabs) {
      final firstSlab = faces.length;
      final p = slab.part;
      if (exterior || slab.layers.length == 0) {
        box(slab.id, Floor, {
          x: p.x,
          y: p.y,
          east: p.east(),
          north: p.north(),
          low: z - slab.thickness,
          high: z
        });
      } else if (alongX ? offset >= p.y && offset < p.north() : offset >= p.x && offset < p.east()) {
        for (i in 0...slab.layers.length) {
          final part = slab.layers[i];
          final low = z - slab.thickness + part.offset;
          faces.push(SectionFace(slab.id, Floor, alongX ? p.x : p.y, alongX ? p.east() : p.north(),
            low, low + part.layer.thickness, null, part.layer, i));
        }
      }
      if (!exterior) {
        for (cut in slab.pockets) {
          final x = p.x + cut.x;
          final y = p.y + cut.y;
          if (alongX ? offset >= y && offset < y + cut.depth : offset >= x && offset < x + cut.width)
            subtract(firstSlab, true, alongX ? x : y, alongX ? x + cut.width : y + cut.depth, z - cut.drop, z);
        }
      }
    }
  }

  function addWalls(building:Building, level:Storey, z:Float):Void {
    for (w in level.walls) {
      final first = faces.length;
      final head = Roof.headFor(building, w);
      // Keep the entire exterior silhouette together. Only opening cuts
      // require rectangle subtraction before the upper profile is added.
      if (head != null && (exterior || w.openings.length == 0)) {
        wallProfile(w, head, z);
      } else {
        box(w.id, WallBody, {
          x: w.left(),
          y: w.bottom(),
          east: w.right(),
          north: w.top(),
          low: z,
          high: z + level.clearHeight
        });
      }
      if (exterior && alongX == w.vertical) continue;
      if (!exterior && first == faces.length) continue;
      for (opening in w.openings) {
        final start = (w.vertical ? w.y : w.x) * 1.0 + opening.along;
        final end = start + opening.width;
        final sill = z * 1.0 + opening.sill;
        if (exterior) {
          // Door and glazing symbols occupy the host's outer plane.
          final depth = if (fromHigh) -(if (alongX) w.top() else w.right()) else if (alongX) w.bottom() else w.left();
          project(opening.id, opening.kind == "door" ? Door : Window, {
            l: start,
            r: end,
            low: sill,
            high: sill + opening.height,
            depth: depth
          });
          continue;
        }
        final gap = opening.installationGap;
        subtract(first, alongX != w.vertical, start - gap, end + gap, sill - opening.cutBelow() - gap,
          sill + opening.height + gap);
        if (opening.lintelHeight > 0) {
          subtract(first, alongX != w.vertical,
            start - opening.bearing(), end + opening.bearing(), sill + opening.height,
            sill + opening.height + opening.lintelHeight);
        }
      }
      if (!exterior && head != null && w.openings.length > 0) wallProfile(w, head, head.base);
      if (!exterior && (w.assembly.layers.length > 1 || w.assembly.layers[0].definition != null))
        wallLayers(w, first, head);
      for (opening in w.openings) joinery(w, opening, z);
    }
  }

  function addRoof(r:Roof):Void {
    cover(r);
    for (part in r.trim) {
      for (s in part.sleeves) sleeve(r.owner(part), s, part.layer);
    }
    for (part in r.trim) {
      for (p in part.prisms) {
        prism(r.owner(part), Cover, {
          base: 0,
          flat: false,
          vertical: p.vertical,
          profile: p.path,
          startDepth: p.start,
          endDepth: p.end
        }, part.layer);
      }
    }
    for (part in r.trim) {
      for (w in part.wedges) {
        final lowProfiles = w.bottom.profiles(alongX, exterior ? null : offset, !exterior, fromHigh);
        final highProfiles = w.top.profiles(alongX, exterior ? null : offset);
        if (lowProfiles.length == 0 || highProfiles.length == 0) continue;
        final basePath = lowProfiles[0].copy();
        final upper = highProfiles[0];
        upper.reverse();
        for (p in upper) basePath.push(p);
        var l = Math.POSITIVE_INFINITY;
        var h = Math.NEGATIVE_INFINITY;
        var lo = l;
        var hi = h;
        var depth = l;
        for (v in w.bottom.faces[0]) depth = Math.min(depth, (alongX ? v.y : v.x) * (fromHigh ? -1 : 1));
        final path = [for (p in basePath) reverse ? {u: -p.u, z: p.z} : p];
        for (p in path) {
          l = Math.min(l, p.u);
          h = Math.max(h, p.u);
          lo = Math.min(lo, p.z);
          hi = Math.max(hi, p.z);
        }
        final face = SectionFace(r.owner(part), Cover, l, h, lo, hi, path, part.layer, 1);
        if (exterior) layers.push({face: face, depth: depth, order: layers.length});
        else faces.push(face);
      }
    }
    for (part in r.trim) {
      for (face in part.panels.faces) {
        final section = RoofPanels([face]);
        var depth = Math.POSITIVE_INFINITY;
        for (p in face) depth = Math.min(depth, (alongX ? p.y : p.x) * (fromHigh ? -1 : 1));
        for (path in section.profiles(alongX, exterior ? null : offset)) {
          final l = path[0].u;
          final h = path[path.length - 1].u;
          final rawOutline = Roof.band(path, 0, part.height);
          var lo = rawOutline[0].z;
          var hi = lo;
          final outline = [for (p in rawOutline) reverse ? {u: -p.u, z: p.z} : p];
          for (p in outline) {
            lo = Math.min(lo, p.z);
            hi = Math.max(hi, p.z);
          }
          final f = SectionFace(r.owner(part), Cover, reverse ? -h : l, reverse ? -l : h, lo, hi, outline,
            part.layer, 1);
          if (exterior) layers.push({face: f, depth: depth, order: layers.length});
          else faces.push(f);
        }
      }
    }
  }

  function finalizeBoundsAndSite(building:Building):Void {
    if (exterior) {
      layers.sort((a, b) -> if (a.depth > b.depth) -1 else if (a.depth < b.depth) 1 else a.order - b.order);
      for (layer in layers) faces.push(layer.face);
      layers.splice(0, layers.length);
    }
    if (faces.length > 0) {
      left = faces[0].left;
      right = faces[0].right;
      for (f in faces) {
        left = Math.min(left, f.left);
        right = Math.max(right, f.right);
        bottom = Math.min(bottom, f.bottom);
        top = Math.max(top, f.top);
      }
    }
    if (!exterior) {
      for (issue in building.drainageIssues) {
        for (piece in issue.volumes) {
          final path = piece.section(alongX, offset);
          if (path.length > 0) {
            channelConflicts.push({
              path: path,
              message: issue.message,
              concrete: issue.kind == "channelFoundation"
            });
          }
        }
      }
    }
    final work = building.earthworks;
    if (!exterior && work != null && building.terrain != null)
      retainingFaces(building.terrain.id + ":derived:retaining", work.wallSection(alongX, offset));
    if (!exterior && work != null) {
      for (s in work.section(alongX, offset)) {
        proposed.push({u: alongX ? s.a.x : s.a.y, z: s.a.z, endU: alongX ? s.b.x : s.b.y, endZ: s.b.z});
        bottom = Math.min(bottom, Math.min(s.a.z, s.b.z));
        top = Math.max(top, Math.max(s.a.z, s.b.z));
      }
    }
    final terrain = building.terrain;
    if (!exterior && terrain != null) {
      for (s in terrain.section(alongX, offset)) {
        final u = alongX ? s.a.x : s.a.y;
        final endU = alongX ? s.b.x : s.b.y;
        if (faces.length == 0 && ground.length == 0) {
          left = u;
          right = u;
        }
        ground.push({u: u, z: s.a.z, endU: endU, endZ: s.b.z});
        left = Math.min(left, Math.min(u, endU));
        right = Math.max(right, Math.max(u, endU));
        bottom = Math.min(bottom, Math.min(s.a.z, s.b.z));
        top = Math.max(top, Math.max(s.a.z, s.b.z));
      }
    }
  }

  // Stitch the triangles crossed by the section into selectable stem profiles.
  function retainingFaces(id:String, segments:Array<materia.terrain.Terrain.Segment>):Void {
    function projectPoint(p:materia.terrain.Terrain.Vertex):Roof.ProfilePoint return {u: alongX ? p.x : p.y, z: p.z};
    function near(a:Roof.ProfilePoint, b:Roof.ProfilePoint):Bool
      return Math.abs(a.u - b.u) < 0.0001 && Math.abs(a.z - b.z) < 0.0001;
    while (segments.length > 0) {
      final first = segments[segments.length - 1];
      segments.pop();
      final path = [projectPoint(first.a), projectPoint(first.b)];
      while (!near(path[0], path[path.length - 1])) {
        final tip = path[path.length - 1];
        var found = false;
        for (i in 0...segments.length) {
          final a = projectPoint(segments[i].a);
          final b = projectPoint(segments[i].b);
          if (!near(tip, a) && !near(tip, b)) continue;
          path.push(near(tip, a) ? b : a);
          segments.splice(i, 1);
          found = true;
          break;
        }
        if (!found) break;
      }
      if (path.length < 4 || !near(path[0], path[path.length - 1])) continue;
      path.pop();
      var l = path[0].u;
      var r = l;
      var lo = path[0].z;
      var hi = lo;
      for (p in path) {
        l = Math.min(l, p.u);
        r = Math.max(r, p.u);
        lo = Math.min(lo, p.z);
        hi = Math.max(hi, p.z);
      }
      faces.push(SectionFace(id, WallBody, l, r, lo, hi, path, null, 1));
      left = Math.min(left, l);
      right = Math.max(right, r);
      bottom = Math.min(bottom, lo);
      top = Math.max(top, hi);
    }
  }

  /** Slice a prism across its polygon, or retain its outline for a parallel cut. */
  function sleeve(id:String, s:RoofPenetration.RoofSleeve, layer:Layer):Void {
    final centre = alongX ? s.x : s.y;
    final depth = alongX ? s.y : s.x;
    final plane = exterior ? depth : offset;
    final half = s.span(alongX, plane, false);
    if (half <= 0) return;
    final bore = exterior ? 0.0 : s.span(alongX, plane, true);
    function edge(u:Float):Roof.ProfilePoint
      return {u: reverse ? -u : u, z: alongX ? s.z(u, plane) : s.z(plane, u)};
    function face(l:Float, h:Float):Void {
      final a = edge(l);
      final b = edge(h);
      final f = SectionFace(id, Cover, Math.min(a.u, b.u), Math.max(a.u, b.u),
        Math.min(a.z, b.z), Math.max(a.z, b.z) + s.height, Roof.band([a, b], 0, s.height), layer, 1);
      if (exterior) {
        layers.push({
          face: f,
          depth: (fromHigh ? -depth : depth) - (alongX ? s.depth : s.width) / 2,
          order: layers.length
        });
      }
      else {
        faces.push(f);
      }
    }
    if (bore == 0) {
      face(centre - half, centre + half);
    }
    else {
      face(centre - half, centre - bore);
      face(centre + bore, centre + half);
    }
  }

  function prism(id:String, kind:SectionKind, spec:PrismSpec, ?layer:Layer):Void {
    final base = spec.base;
    final flat = spec.flat;
    final vertical = spec.vertical;
    final profile = spec.profile;
    final startDepth = spec.startDepth;
    final endDepth = spec.endDepth;
    final parallel = !flat && alongX != vertical;
    final swap = flat && !alongX;
    var l = Math.POSITIVE_INFINITY;
    var h = Math.NEGATIVE_INFINITY;
    var low = l;
    var high = h;
    for (point in profile) {
      final u = swap ? point.z : point.u;
      final z = swap ? point.u : point.z;
      l = Math.min(l, u);
      h = Math.max(h, u);
      low = Math.min(low, z);
      high = Math.max(high, z);
    }
    if (parallel) {
      if (!exterior && (offset < startDepth || offset >= endDepth)) return;
      final path = [for (v in profile) {u: reverse ? -v.u : v.u, z: base + v.z}];
      final face = SectionFace(id, kind, reverse ? -h : l, reverse ? -l : h, base + low, base + high, path, layer);
      if (exterior) layers.push({face: face, depth: fromHigh ? -endDepth : startDepth, order: layers.length});
      else faces.push(face);
      return;
    }
    if (exterior) {
      if (flat) {
        project(id, kind, {l: l, r: h, low: base + startDepth, high: base + endDepth, depth: fromHigh ? -high : low});
      } else {
        project(id, kind, {
          l: startDepth,
          r: endDepth,
          low: base + low,
          high: base + high,
          depth: fromHigh ? -h : l
        }, layer);
      }
      return;
    }
    final hits:Array<Float> = [];
    var a = profile[profile.length - 1];
    final cutU = !flat || swap;
    for (b in profile) {
      final x = cutU ? a.u : a.z;
      final y = cutU ? b.u : b.z;
      if ((x > offset) != (y > offset)) {
        final start = cutU ? a.z : a.u;
        final end = cutU ? b.z : b.u;
        hits.push(start + (end - start) * (offset - x) / (y - x));
      }
      a = b;
    }
    hits.sort((x, y) -> std.Comparison.compare(x, y));
    for (i in 0...Math.floor(hits.length / 2)) {
      if (flat) add(id, kind, hits[2 * i], hits[2 * i + 1], base + startDepth, base + endDepth);
      else add(id, kind, startDepth, endDepth, base + hits[2 * i], base + hits[2 * i + 1], layer);
    }
  }

  function subtract(first:Int, parallel:Bool, start:Float, end:Float, bottom:Float, top:Float):Void {
    if (!parallel && (offset < start || offset >= end)) return;
    var i = faces.length;
    while (i > first) {
      final f = faces[--i];
      final l = parallel ? Math.max(f.left, start) : f.left;
      final r = parallel ? Math.min(f.right, end) : f.right;
      final low = Math.max(bottom, f.bottom);
      final high = Math.min(top, f.top);
      if (l >= r || low >= high) continue;
      faces.splice(i, 1);
      function keep(a:Float, b:Float, c:Float, d:Float):Void {
        if (a < b && c < d) faces.push(SectionFace(f.id, f.kind, a, b, c, d, null, f.layer, f.layerIndex));
      }
      keep(f.left, l, f.bottom, f.top);
      keep(r, f.right, f.bottom, f.top);
      keep(l, r, f.bottom, low);
      keep(l, r, high, f.top);
    }
  }

  /** Add the insert after slicing the host layers. Local Y points north or west. */
  function joinery(w:Wall, o:Opening, elevation:Float):Void {
    final t = w.assembly.thickness;
    final z = elevation + o.sill;
    final start = (w.vertical ? w.y : w.x) * 1.0 + o.along;
    function piece(kind:SectionKind, l:Float, r:Float, a:Float, b:Float, low:Float, high:Float):Void {
      if (w.vertical) {
        box(o.id, kind, {
          x: w.right() - b,
          y: start + l,
          east: w.right() - a,
          north: start + r,
          low: z + low,
          high: z + high
        });
      } else {
        box(o.id, kind, {
          x: start + l,
          y: w.bottom() + a,
          east: start + r,
          north: w.bottom() + b,
          low: z + low,
          high: z + high
        });
      }
    }
    insertPieces(o, t, piece);
  }

  function insertPieces(o:Opening, t:Float,
      piece:(SectionKind, Float, Float, Float, Float, Float, Float) -> Void):Void {
    final d = o.depthIn(t);
    final y = o.frameStart(t);
    final trim = o.trim;
    if (trim != null) {
      final pieces = trim.casing(o, t);
      if (trim.threshold != "none") pieces.push(trim.strip(o, t));
      for (p in pieces) piece(WallBody, p.x, p.x + p.width, p.y, p.y + p.depth, p.z, p.z + p.height);
    }
    if (o.shadeProjection > 0) {
      final start = o.inside == 1 ? -o.shadeProjection : t;
      piece(WallBody, 0, o.width, start, start + o.shadeProjection, o.height, o.height + o.shadeHeight());
    }
    if (o.sillThickness > 0) {
      piece(WallBody, 0, o.width, o.inside == 1 ? -o.sillProjection : 0,
        t + (o.inside == 1 ? 0 : o.sillProjection), -o.sillThickness, 0);
    }
    if (o.lintelHeight > 0) {
      piece(Girder, -o.bearing(), o.width + o.bearing(), 0, t, o.height,
        o.height + o.lintelHeight);
    }
    if (exterior) return;
    final f = o.frame();
    final h = o.height - f;
    final door = o.kind == "door";
    final bottom = door ? o.thresholdRise() * 1.0 : f;
    for (x in o.uprights()) piece(WallBody, x, x + f, y, y + d, o.thresholdRise(), o.height);
    piece(WallBody, f, o.width - f, y, y + d, h, o.height);
    if (!door) piece(WallBody, f, o.width - f, y, y + d, 0, f);
    final pane = o.panelDepth(d);
    if (o.sliding()) {
      for (i in 0...2) {
        final x = o.trackStart(i);
        final centre = y + d * (i == 0 ? 0.25 : 0.75);
        piece(door ? Door : Window, x, x + o.clearWidth() / 2, centre - pane / 2, centre + pane / 2, bottom, h);
      }
    } else if (door) {
      piece(Door, f, o.width - f, y + (d - pane) / 2, y + (d + pane) / 2, bottom, h);
    }
    else {
      final centre = o.hinged() ? y + d / 2 + o.inside * (d - o.sashDepth(d)) / 2 : y + d / 2;
      final cols = o.hinged() ? 1 : o.mullions + 1;
      final rows = o.hinged() ? 1 : o.transoms + 1;
      for (col in 0...cols) {
        final x = f + col * (o.width - f) / cols;
        final end = (col + 1) * (o.width - f) / cols;
        for (row in 0...rows) {
          final low = f + row * h / rows;
          final high = (row + 1) * h / rows;
          if (row > 0) piece(WallBody, x, end, y, y + d, low - f, low);
          piece(Window, x, end, centre - pane / 2, centre + pane / 2, low, high);
        }
      }
    }
  }

  /** Subdivide only the surviving section faces so openings keep their reveals. */
  function wallLayers(w:Wall, first:Int, head:Null<WallHead>):Void {
    final parts = WallLayer.ordered(w);
    final transverse = alongX == w.vertical;
    final host = faces.splice(first, faces.length - first);
    for (i in 0...parts.length) {
      final part = parts[i];
      final start = part.low(w);
      final end = start + part.layer.thickness;
      if (!transverse && (offset < start || offset >= end)) continue;
      for (face in host) {
        final l = transverse ? Math.max(face.left, start) : face.left;
        final r = transverse ? Math.min(face.right, end) : face.right;
        if (l >= r) continue;
        var outline = face.outline;
        var top = face.top;
        if (transverse && outline != null && head != null) {
          final path = WallHead.trim(head.section(alongX, offset), l, r);
          top = face.bottom;
          outline = [{u: l, z: face.bottom}];
          for (p in path) {
            top = Math.max(top, p.z);
            outline.push(p);
          }
          if (top <= face.bottom) continue;
          outline.push({u: r, z: face.bottom});
        }
        faces.push(SectionFace(w.id, WallBody, l, r, face.bottom, top, outline, part.layer, i));
      }
    }
  }

  function wallProfile(w:Wall, head:WallHead, bottomZ:Float):Void {
    final near = alongX ? w.bottom() : w.left();
    final far = alongX ? w.top() : w.right();
    if (!exterior && (offset < near || offset >= far)) return;
    final path = if (exterior)(if (alongX) head.x else head.y) else head.section(alongX, offset);
    final l = path[0].u;
    final h = path[path.length - 1].u;
    var high = head.base;
    final outline:Array<Roof.ProfilePoint> = [{u: reverse ? -l : l, z: bottomZ}];
    for (p in path) {
      high = Math.max(high, p.z);
      outline.push({u: reverse ? -p.u : p.u, z: p.z});
    }
    if (high <= bottomZ) return;
    outline.push({u: reverse ? -h : h, z: bottomZ});
    final face = SectionFace(w.id, WallBody, reverse ? -h : l, reverse ? -l : h, bottomZ, high, outline);
    if (exterior) layers.push({face: face, depth: fromHigh ? -far : near, order: layers.length});
    else faces.push(face);
  }

  function cover(r:Roof):Void {
    final near = alongX ? r.south : r.west;
    final far = alongX ? r.north : r.east;
    if (!exterior && (offset < near || offset >= far)) return;
    if (!exterior && (r.layers.length > 0 || r.openings.length > 0)) {
      var paths = r.surface.sections(alongX, offset);
      for (cut in r.openings) paths = cut.cut(paths, alongX, offset);
      for (path in paths) {
        final l = path[0].u;
        final h = path[path.length - 1].u;
        if (r.layers.length == 0) {
          final outline = Roof.band(path, 0, r.spec.thickness);
          var lo = outline[0].z;
          var hi = lo;
          for (point in outline) {
            lo = Math.min(lo, point.z);
            hi = Math.max(hi, point.z);
          }
          faces.push(SectionFace(r.spec.id, Cover, l, h, lo, hi, outline));
        }
        for (i in 0...r.layers.length) {
          final part = r.layers[i];
          final outline = Roof.band(path, part.offset, part.layer.thickness);
          var lo = outline[0].z;
          var hi = lo;
          for (p in outline) {
            lo = Math.min(lo, p.z);
            hi = Math.max(hi, p.z);
          }
          faces.push(SectionFace(r.spec.id, Cover, l, h, lo, hi, outline, part.layer, i));
        }
      }
      return;
    }
    final panels = r.panels;
    if (panels != null) {
      final upper = panels.profiles(alongX, exterior ? null : offset);
      final lower = exterior ? panels.profiles(alongX, null, false, fromHigh) : upper;
      for (i in 0...upper.length) {
        final path = upper[i];
        final l = path[0].u;
        final h = path[path.length - 1].u;
        final outline = [for (p in lower[i]) {u: reverse ? -p.u : p.u, z: p.z}];
        var j = path.length;
        while (j > 0) {
          final p = path[--j];
          outline.push({u: reverse ? -p.u : p.u, z: p.z + r.spec.thickness});
        }
        var lo = outline[0].z;
        var hi = lo;
        for (p in outline) {
          lo = Math.min(lo, p.z);
          hi = Math.max(hi, p.z);
        }
        final face = SectionFace(r.spec.id, Cover, reverse ? -h : l, reverse ? -l : h, lo, hi, outline);
        if (exterior) layers.push({face: face, depth: fromHigh ? -far : near, order: layers.length});
        else faces.push(face);
      }
      return;
    }
    final l = alongX ? r.west : r.south;
    final h = alongX ? r.east : r.north;
    var low = r.low;
    var high = r.peak();
    var outline:Null<Array<Roof.ProfilePoint>> = null;
    if (!exterior) {
      final path = r.section(alongX, offset);
      if (path.length == 0) return;
      low = path[0].z;
      high = path[0].z;
      for (p in path) {
        low = Math.min(low, p.z);
        high = Math.max(high, p.z);
      }
      outline = path;
    } else if (r.spec.form == "hip") {
      // The near eave hides the underside. The centre cut traces the skyline.
      final path:Array<Roof.ProfilePoint> = [{u: l, z: low}, {u: h, z: low}];
      final skyline = r.surface.section(alongX, (near + far) / 2);
      skyline.reverse();
      for (p in skyline) path.push({u: p.u, z: p.z + r.spec.thickness});
      outline = path;
    } else if (alongX != r.alongX() && r.rise > 0) outline = r.profile();
    if (outline != null && reverse) outline = [for (p in outline) {u: -p.u, z: p.z}];
    final face = SectionFace(r.spec.id, Cover, reverse ? -h : l, reverse ? -l : h, low, high, outline);
    if (exterior) layers.push({face: face, depth: fromHigh ? -far : near, order: layers.length});
    else faces.push(face);
  }

  function box(id:String, kind:SectionKind, bounds:BoxBounds):Void {
    final x = bounds.x;
    final y = bounds.y;
    final east = bounds.east;
    final north = bounds.north;
    final low = bounds.low;
    final high = bounds.high;
    if (exterior) {
      final depth = if (fromHigh) -(if (alongX) north else east) else if (alongX) y else x;
      project(id, kind, {l: alongX ? x : y, r: alongX ? east : north, low: low, high: high, depth: depth});
    } else if (alongX) {
      if (offset >= y && offset < north) add(id, kind, x, east, low, high);
    } else if (offset >= x && offset < east) add(id, kind, y, north, low, high);
  }

  function project(id:String, kind:SectionKind, rect:ProjectedRect, ?layer:Layer):Void {
    if (rect.l >= rect.r || rect.low >= rect.high) return;
    final face = SectionFace(id, kind, reverse ? -rect.r : rect.l, reverse ? -rect.l : rect.r, rect.low, rect.high,
      null, layer);
    layers.push({face: face, depth: rect.depth, order: layers.length});
  }

  function add(id:String, kind:SectionKind, l:Float, r:Float, low:Float, high:Float, ?layer:Layer):Void {
    if (l < r && low < high) faces.push(SectionFace(id, kind, l, r, low, high, null, layer));
  }

  /** Match paint order where continuous columns pass through intermediate slabs. */
  public function pick(at:Float, z:Float):Null<String> {
    var i = faces.length;
    while (i > 0) {
      final f = faces[--i];
      if (f.contains(at, z)) return f.id;
    }
    return null;
  }
}
