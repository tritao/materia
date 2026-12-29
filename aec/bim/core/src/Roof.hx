package materia.bim.core;

/** Pitch is rise per 100 horizontal units. Thickness is measured vertically. */
struct RoofSpec {
  public final id:String;
  public final label:String;
  public final level:String;
  public final form:String;
  public final ridge:String;
  public final pitch:Int;
  public final thickness:Int;
  public final overhang:Int;
  public final gables:Null<Array<RoofEnd.GableSpec>> = null;
  public final slopes:Null<Array<RoofEnd.SlopeSpec>> = null;
  public final eaves:Null<Array<RoofEnd.EaveSpec>> = null;
  public final assembly:Null<Assembly> = null;
  public final cassettePattern:String = "";
  public final cassetteSpacing:Int = 600;
  public final trim:Null<RoofTrim.TrimSpec> = null;
  public final skylights:Array<Skylight> = [];
  public final dormers:Array<Dormer> = [];
  public final penetrations:Array<RoofPenetration> = [];
  /** Separate from the cassette structure. All three distances are normal to the slope. */
  public final cassetteCover:Null<Assembly> = null;
  public final ventGap:Int = 0;
  public final seatClearance:Float = 0;
  /** Replaces cassettes. The roof thickness is then the purlin depth. */
  public final purlins:Null<PurlinSpec> = null;

  /** Steel members resolved by the framing kit replace the solid roof body. */
  public function framed():Bool return cassettePattern != "" || purlins != null;

  public function slopeFactor():Float return Math.sqrt(1 + (pitch / 100) * (pitch / 100));
  public function frameTop():Float return cassetteCover == null
    ? thickness : (thickness + seatClearance) * slopeFactor();
  public function finishedDepth():Float return frameTop() + (ventGap + (cassetteCover?.thickness ?? 0)) * slopeFactor();
}

typedef RoofLayer = PanelLayer;

typedef ProfilePoint = {u:Float, z:Float}

/** A panel with vertical thickness above a shared planar subdivision. */
struct Roof {
  public final spec:RoofSpec;
  public final west:Float;
  public final south:Float;
  public final east:Float;
  public final north:Float;
  public final low:Float;
  public final rise:Float;
  public final surface:RoofSurface;
  public final panels:Null<RoofPanels>;
  public final perimeters:Array<Perimeter>;
  public final ends:Array<RoofEnd>;
  public final layers:Array<RoofLayer>;
  public final heads:Map<String, WallHead>;
  public final trim:Array<RoofTrim>;
  public final openings:Array<RoofOpening>;
  public final netArea:Float;

  public function owner(part:RoofTrim):String {
    for (o in openings) {
      if (part.id == o.id || part.id.startsWith(o.id + ":derived:")) return o.id;
    }
    return spec.id;
  }
  public final netSurfaceM2:Float;

  public static function headFor(building:Building, wall:Wall):Null<WallHead> {
    for (roof in building.roofs) {
      final head = roof.heads.get(wall.id);
      if (head != null) return head;
    }
    return null;
  }

  public function alongX():Bool return spec.form == "hip" ? east - west >= north - south : spec.ridge == "x";
  public function start():Float return alongX() ? south : west;
  public function end():Float return alongX() ? north : east;
  /** Y of the placement origin; X and Z are `west` and `low`. The profile sweep of a roof
      with its ridge along Y starts at the north edge and travels south. */
  public function originY():Float return panels != null || spec.form == "hip" || alongX() ? south : north;
  /** Elevation at the midpoint of an editable perimeter span. */
  public function endHeight(edge:RoofEnd):Float {
    if (spec.form == "flat") return low + spec.thickness;
    if (spec.form == "hip" && edge.gableId == null) return low + spec.thickness;
    // A gable can cross several panels. Interpolate the actual perimeter
    // instead of assuming that its highest point is in the middle.
    final u = (edge.start + edge.end) / 2;
    for (segment in surface.edges) {
      if (segment.kind == Perimeter) {
        final a = surface.vertices[segment.a];
        final b = surface.vertices[segment.b];
        if ((edge.horizontal ? a.y : a.x) != edge.at || (edge.horizontal ? b.y : b.x) != edge.at) continue;
        final l = edge.horizontal ? a.x : a.y;
        final r = edge.horizontal ? b.x : b.y;
        if (l != r && u >= Math.min(l, r) && u <= Math.max(l, r))
          return a.z + (b.z - a.z) * (u - l) / (r - l) + spec.finishedDepth();
      }
    }
    return low + spec.finishedDepth();
  }

  public function peak():Float return low + rise + spec.finishedDepth();
  public function volume():Float return netArea * spec.thickness;
  public function shapeKey():String
    return [
      spec.form,
      alongX() ? "x" : "y",
      '${spec.pitch}',
      '${spec.thickness}',
      '${east - west}',
      '${north - south}',
      panels?.key(west, south, low) ?? "",
      [for (s in openings) s.round ? "circle," + (s.x - west) + "," + (s.y - south) + "," + s.width
        : [for (p in s.polygon())(p.x - west) + "," + (p.y - south)].join(";")].join("/"),
      [for (part in layers) part.layer.id + "=" + part.layer.thickness].join(",")
    ].join(":");

  /** Underside on the cross-section through the centre of the roof. */
  public function underside(u:Float):Float {
    final paths = surface.sections(!alongX(), alongX() ? (west + east) / 2 : (south + north) / 2);
    for (points in paths) {
      for (i in 1...points.length) {
        final a = points[i - 1];
        final b = points[i];
        if (u >= a.u && u <= b.u) return a.z + (b.z - a.z) * ((u - a.u) / (b.u - a.u));
      }
    }
    throw Exception("Outside roof span");
  }

  public function profile():Array<ProfilePoint>
    return section(!alongX(), alongX() ? (west + east) / 2 : (south + north) / 2);

  public function section(horizontal:Bool, offset:Float):Array<ProfilePoint>
    return band(surface.section(horizontal, offset), spec.seatClearance * spec.slopeFactor(),
      spec.cassetteCover == null ? spec.thickness : spec.thickness * spec.slopeFactor());

  /** CAD sweeps and drawing cuts share the exact same layer interfaces. */
  public static function band(path:Array<ProfilePoint>, offset:Float, thickness:Float):Array<ProfilePoint> {
    final points = [for (p in path) {u: p.u, z: p.z + offset}];
    var i = path.length;
    while (i > 0) {
      final p = path[--i];
      points.push({u: p.u, z: p.z + (offset + thickness)});
    }
    return points;
  }

  static function validateSpec(s:RoofSpec):Result<Void, String> {
    if (s.ridge != "x" && s.ridge != "y") return Err("Roof ridge must be x or y");
    if (s.thickness <= 0 || s.overhang < 0) return Err("Roof needs positive thickness and non-negative overhang");
    final cover = s.cassetteCover;
    if (s.purlins != null && (cover == null || s.form != "gable" || s.cassettePattern != ""))
      return Err('Purlins on roof #${s.id} need a gable form, a cassetteCover and no cassettePattern');
    if (s.ventGap < 0 || (s.ventGap != 0 && cover == null))
      return Err('Roof #${s.id} needs a cassette cover and a non-negative ventilation gap');
    if (cover != null) {
      if (!s.framed() || s.assembly != null || cover.wallContribution != "" || cover.layers.length == 0)
        return Err('Roof #${s.id} needs a plain covering assembly and a separate cassette depth');
      if ((s.form != "gable" && s.form != "mono") || s.skylights.length > 0 || s.penetrations.length > 0
        || s.dormers.length > 0) {
        return Err('Cassette covering requires an uninterrupted rectangular gable or mono roof');
      }
    }
    switch s.form {
      case "flat": if (s.pitch != 0) return Err("Flat roof pitch must be zero");
      case "mono": if (s.pitch == 0) return Err("Mono roof needs nonzero pitch");
      case "gable", "hip": if (s.pitch <= 0) return Err("Gable and hip roofs need positive pitch");
      default: return Err("Roof form must be flat, mono, gable or hip");
    }
    return Ok();
  }

  static function levelBounds(s:RoofSpec, level:Storey, columns:Array<Column>,
      loops:Array<Perimeter>):Result<{
        x:Float,
        y:Float,
        right:Float,
        top:Float
      }, String> {
    var x = Math.POSITIVE_INFINITY, y = Math.POSITIVE_INFINITY;
    var right = Math.NEGATIVE_INFINITY, top = Math.NEGATIVE_INFINITY;
    function include(a:Float, b:Float, c:Float, d:Float):Void {
      x = Math.min(x, a);
      y = Math.min(y, b);
      right = Math.max(right, c);
      top = Math.max(top, d);
    }
    for (loop in loops) {
      for (p in loop.points) include(p.x, p.y, p.x, p.y);
    }
    // Direct BIMKit clients may supply spaces without a boundary graph.
    if (loops.length == 0) {
      for (space in level.spaces) include(space.x, space.y, space.east(), space.north());
    }
    for (w in level.walls) include(w.left(), w.bottom(), w.right(), w.top());
    for (c in columns) {
      if (c.crosses(level)) include(c.left(), c.south(), c.left() + c.width, c.south() + c.depth);
    }
    if (!(right > x && top > y)) return Err('Roof #${s.id} needs a non-empty level footprint');
    return Ok({x: x, y: y, right: right, top: top});
  }

  static function resolveGeometry(s:RoofSpec, level:Storey, loops:Array<Perimeter>,
      bounds:{x:Float, y:Float, right:Float, top:Float}):Result<{
        west:Float,
        south:Float,
        east:Float,
        north:Float,
        low:Float,
        rise:Float,
        panels:Null<RoofPanels>,
        ends:Array<RoofEnd>
      }, String> {
    final slope = Math.abs(s.pitch) / 100;
    final run = (if (s.form == "hip") Math.min(bounds.top - bounds.y, bounds.right - bounds.x) else if (s.ridge == "x")
      bounds.top - bounds.y else bounds.right - bounds.x) + 2.0 * s.overhang;
    final slopes:Array<RoofEnd.SlopeSpec> = s.form == "hip" ? s.slopes ?? [] : [];
    for (edge in slopes) {
      if (edge.pitch <= 0) return Err("Edge pitch must be positive");
    }
    final plate = level.elevation * 1.0 + level.clearHeight;
    var low = plate - slope * s.overhang;
    var rise = run * slope / (s.form == "gable" || s.form == "hip" ? 2 : 1);
    var west = bounds.x - s.overhang, south = bounds.y - s.overhang;
    var east = bounds.right + s.overhang, north = bounds.top + s.overhang;
    var panels:Null<RoofPanels> = null;
    var ends:Array<RoofEnd> = [];
    final eaves:Array<RoofEnd.EaveSpec> = s.eaves ?? [];
    final overrides:Array<RoofEnd.GableSpec> = s.form == "hip" ? s.gables ?? [] : [];
    if (eaves.length > 0 || slopes.length > 0 || overrides.length > 0 || loops.length > 0
      || (loops.length == 0 && (level.spaces.length > 1 || level.spaces.exists(space -> space.parts.length > 1)))) {
      var footprint = RoofFootprint(level, s.overhang);
      ends = try footprint.ends(level, overrides, slopes, eaves);
      if (eaves.length > 0) {
        footprint = try footprint.adjusted(level, ends);
        west = footprint.west();
        east = footprint.east();
        south = footprint.south();
        north = footprint.north();
      }
      // Keep eaves level and every active slope above the wall plate.
      for (end in ends) {
        if (end.gableId != null) continue;
        if (s.form != "hip") {
          if (end.horizontal != (s.ridge == "x")) continue;
          final lower = end.face == "south" || end.face == "west";
          if (s.form == "mono" && lower != (s.pitch > 0)) continue;
        }
        final rate = end.slope == null ? slope : (end.slope?.pitch ?? s.pitch) / 100;
        low = Math.max(low, plate - rate * (end.eave?.overhang ?? s.overhang));
      }
      if (eaves.length > 0 || slopes.length > 0 || overrides.length > 0 || !footprint.rectangular()) {
        final built = RoofPanels(footprint.panels(s, low, ends));
        if (built.faces.length == 0 || Math.abs(built.area - footprint.area) > Math.max(0.001, footprint.area * 1e-12))
          return Err("Keep at least one sloping edge on each roof wing");
        panels = built;
        rise = built.peak - low;
        if (built.peak + s.thickness > 2147483647.0) return Err("Roof peak exceeds elevation range");
      }
    }
    if (low <= level.elevation || low + rise + s.thickness > 2147483647.0)
      return Err('Roof #${s.id} exceeds the storey base or elevation range');
    return Ok({west: west, south: south, east: east, north: north, low: low, rise: rise, panels: panels, ends: ends});
  }

  static function resolveWallHeads(surface:RoofSurface, level:Storey, panels:Null<RoofPanels>, low:Float,
      rise:Float):Map<String, WallHead> {
    final heads = Map<String, WallHead>();
    // A cut through a highest point yields each axis' full upper envelope.
    final summit = surface.vertices.find(p -> Math.abs(p.z - (low + rise)) < 1e-6);
    if (rise > 0 && summit != null) {
      for (wall in level.walls) {
        if (!wall.independent() && wall.neighbor == "") {
          final head = WallHead(surface, wall, level, summit.x, summit.y, panels);
          if (head.volume > 0) heads.set(wall.id, head);
        }
      }
    }
    return heads;
  }

  static function resolveOpeningsAndTrim(s:RoofSpec, level:Storey, levels:Array<Storey>, surface:RoofSurface,
      geom:{
        west:Float,
        south:Float,
        east:Float,
        north:Float,
        low:Float,
        ends:Array<RoofEnd>
      },
      site:{
        ground:Null<materia.terrain.Earthworks>,
        flow:Null<materia.terrain.Drainage>,
        exposure:Int,
        initialArea:Float,
        initialSurface:Float
      }):Result<{
        trim:Array<RoofTrim>,
        openings:Array<RoofOpening>,
        area:Float,
        netSurface:Float
      }, String> {
    var area = site.initialArea;
    var netSurface = site.initialSurface;
    final trim = try RoofTrim.resolve(s, level, surface, {
      low: geom.low,
      west: geom.west,
      south: geom.south,
      east: geom.east,
      north: geom.north
    });
    final drainage = s.trim?.drainage;
    if (drainage != null) {
      final pieces = try drainage.build({
        spec: s,
        surface: surface,
        low: geom.low,
        level: level,
        levels: levels,
        ends: geom.ends,
        ground: site.ground,
        flow: site.flow,
        exposure: site.exposure
      });
      for (piece in pieces) trim.push(piece);
    }
    final openings:Array<RoofOpening> = [];
    if (s.cassettePattern != "" && (s.dormers.length > 0 || s.penetrations.exists(p -> p.round())))
      return Err("Framing cassettes support rectangular skylights and penetrations only");
    function register(cut:RoofOpening, host:RoofOpening.HostPlane):Result<Void, String> {
      try cut.validate(surface);
      for (other in openings) {
        if (cut.overlaps(other))
          return Err("Leave space between roof openings");
      }
      openings.push(cut);
      area -= cut.area();
      netSurface -= cut.area() * Math.sqrt(1 + host.dx * host.dx + host.dy * host.dy) / 1e6;
      return Ok();
    }
    for (light in s.skylights) {
      final host = try RoofOpening.plane(surface, light.x, light.y);
      try register(light.opening(), host);
      try light.build(host, s.thickness, trim);
    }
    for (d in s.dormers) {
      final host = try RoofOpening.plane(surface, d.x, d.y);
      final cut = try d.resolveOpening(host, surface, s.thickness);
      try register(cut, host);
      try d.build(host, s.thickness, trim, cut);
    }
    for (p in s.penetrations) {
      final host = try RoofOpening.plane(surface, p.x, p.y);
      try register(try p.opening(), host);
      try p.build(host, s.thickness, trim);
    }
    final parapet = s.trim?.parapet;
    if (parapet != null) {
      if (s.form != "flat") return Err("Disable the parapet before choosing a pitched roof");
      final runs = trim.find(part -> part.runs.length > 0)?.runs ?? [];
      trim.push(try parapet.build(s.id, surface, geom.low + s.thickness, openings, runs, drainage));
    }
    return Ok({trim: trim, openings: openings, area: area, netSurface: netSurface});
  }

  internal static function resolve(s:RoofSpec, levels:Array<Storey>, columns:Array<Column>,
      ?ground:materia.terrain.Earthworks, ?flow:materia.terrain.Drainage, exposure:Int = 0):Result<Roof, String> {
    final level = levels.find(l -> l.id == s.level);
    if (level == null) return Err('Roof #${s.id} needs an existing level');
    try validateSpec(s);
    final loops = try level.perimeters();
    final bounds = try levelBounds(s, level, columns, loops);
    final geom = try resolveGeometry(s, level, loops, bounds);
    final surface = geom.panels == null
      ? RoofSurface.rectangle(s, geom.west, geom.south, geom.east, geom.north, geom.low, geom.rise)
      : RoofSurface.polygon(geom.panels);
    final heads = resolveWallHeads(surface, level, geom.panels, geom.low, geom.rise);
    final initialArea = geom.panels?.area ?? ((geom.east - geom.west) * (geom.north - geom.south));
    final initialSurface = surface.surfaceAreaM2();
    if (s.cassetteCover != null && (surface.faces.length != (s.form == "gable" ? 2 : 1)
      || surface.faces.exists(f -> f.length != 4) || geom.low + geom.rise + s.finishedDepth() > 2147483647.0)) {
      return Err('Invalid cassette covering extent on roof #${s.id}');
    }
    final details = try resolveOpeningsAndTrim(s, level, levels, surface, geom, {
      ground: ground,
      flow: flow,
      exposure: exposure,
      initialArea: initialArea,
      initialSurface: initialSurface
    });
    final layers = PanelLayer.resolve(s.assembly, details.area);
    return Ok(Roof(s, geom.west, geom.south, geom.east, geom.north, geom.low, geom.rise, surface, geom.panels,
      loops, geom.ends, layers, heads, details.trim, details.openings, details.area, details.netSurface));
  }
}
