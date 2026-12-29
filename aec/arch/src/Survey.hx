package materia.arch;

import geokit.SurveyFrame;
import std.document.StructureEdit;
import std.json.Json;
import materia.terrain.GradeFootprint;
import materia.terrain.Terrain;
import materia.terrain.Terrain.SurveyPoint;
import materia.terrain.Terrain.Vertex;

class Survey {
  internal static function resolve(input:BuildingInput):Result<Null<Terrain>, String> {
    if (input.terrain.length == 0) return Ok(null);
    if (input.terrain.length != 1) return Err("Only one existing terrain is supported");
    final site = input.terrain[0];
    if (site.importDXF.length + site.importLandXML.length > 1) return Err("Use one survey import per terrain");
    for (recipe in site.importLandXML) _ = try Plan.identity(recipe.header);
    for (recipe in site.importDXF) _ = try DxfSurvey.validate(recipe);
    final checks:Map<String, Bool> = [];
    for (check in site.benchmark) {
      _ = try Plan.identity(check.header);
      final name = check.header.labels[0];
      if (checks.exists(name)) return Err("Duplicate survey benchmark " + name);
      checks.set(name, true);
    }
    final frame = SurveyFrame(site.originE.amount, site.originN.amount, site.datum.amount, site.gridAngle);
    final points:Array<SurveyPoint> = [];
    for (p in site.surveyPoint) {
      points.push(SurveyPoint(try Plan.identity(p.header), p.header.labels[0],
        p.easting.amount, p.northing.amount, p.elevation.amount));
    }
    return Ok(try Terrain.create(try Plan.identity(site.header), frame, points, site.interval.amount, {
      connectivity: site.faces,
      boundary: site.siteBoundary,
      breaklines: site.breaklines,
      parcel: try parcel(site.parcel),
      placement: SurveyFrame(site.buildingX.amount, site.buildingY.amount, 0, site.buildingAngle),
      exclusions: site.surveyExclusions
    }));
  }

  static function point(id:String, label:String, e:Float, n:Float, z:Float, code:String = ""):String
    return 'surveyPoint ${Json.print(Text(label))} #$id { easting = ${e}mm northing = ${n}mm elevation = ${z}mm'
      + (code == "" ? "" : " code = " + Json.print(Text(code))) + " }";

  static function insert(plan:Plan, body:String):Result<Plan, String> {
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], body)]));
  }

  // Survey files use decimal metres. Reject partial numbers and unsupported precision.
  internal static function decimal(raw:String, line:Int):Result<Float, String> {
    final s = raw.trim();
    var dots = 0;
    var digits = 0;
    var first = true;
    for (c in s.codePoints()) {
      if (first && (c == "-".code || c == "+".code)) {
        first = false;
        continue;
      }
      first = false;
      if (c == ".".code && dots == 0) {
        dots++;
        continue;
      }
      if (c < "0".code || c > "9".code) return Err('Invalid coordinate on line $line');
      digits++;
    }
    if (digits == 0) return Err('Missing coordinate on line $line');
    final value = Float.parse(s).unwrapOr(Math.NaN);
    if (!value.isFinite()) return Err('Invalid coordinate on line $line');
    return Ok(value);
  }

  internal static function mm(raw:String, line:Int, scale:Float):Result<Float, String> {
    final value = (try decimal(raw, line)) * scale;
    if (!value.isFinite() || Math.abs(value) > 1e11
      || (scale != 304.8 && Math.abs(value - Math.fround(value)) > 0.0001)) {
      return Err('Use decimal coordinates to millimetre precision on line $line');
    }
    return Ok(Math.fround(value));
  }

  /** Local site coordinates of the building origin, degrees counterclockwise,
      and absolute elevation of the lowest finished floor. One undoable edit. */
  public static function place(plan:Plan, ?x:Float, ?y:Float, ?angle:Float, ?floor:Float):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Create or import a terrain first");
    final id = site.id;
    var doc = plan.binding.document;
    function write(name:String, value:Float):Result<Bool, String> {
      final rotation = name == "buildingAngle";
      if (!value.isFinite()) return Err("Enter a finite placement value");
      if (!rotation && Math.fround(value) != value) return Err("Use whole millimetres for placement");
      final block = doc.byId(id);
      if (block == null) return Err("Missing terrain");
      final field = block.field(name);
      if (field != null) {
        switch field.expression {
          case Decimal(_, _), Negative(Decimal(_, _)):
          default: return Err("Edit the placement formula in Code");
        }
      }
      return switch doc.setField(block, name, '${value}' + (rotation ? "" : "mm")) {
        case Ok(next): doc = next;
          Ok(true);
        case Err(_): Err("Cannot update " + name);
      };
    }
    if (x != null && x != site.placement.easting) _ = try write("buildingX", x);
    if (y != null && y != site.placement.northing) _ = try write("buildingY", y);
    if (angle != null && angle != site.placement.degrees) _ = try write("buildingAngle", angle);
    if (floor != null && floor != site.frame.datum + plan.levels[0].elevation)
      _ = try write("datum", floor - plan.levels[0].elevation);
    return doc == plan.binding.document ? Ok(plan) : plan.reload(doc.source);
  }

  static function parcel(text:String):Result<Null<materia.terrain.Parcel>, String> {
    if (text.trim() == "") return Ok(null);
    final points:Array<Vertex> = [];
    final distances:Array<Float> = [];
    for (token in text.trim().split(" ")) {
      if (token != "") {
        final values = token.split(",");
        if (values.length < 2 || values.length > 3) return Err("Use x,y or x,y,setback in local millimetres");
        final i = points.length + 1;
        points.push(Vertex(try mm(values[0], i, 1), try mm(values[1], i, 1), 0));
        distances.push(values.length == 3 ? try mm(values[2], i, 1) : 0.0);
      }
    }
    return Ok(try materia.terrain.Parcel.create(points, distances));
  }

  /** Drop intermediate survey samples so a straight frontage has one setback. */
  public static function propertyOutline(site:Terrain):Array<Vertex> {
    final path = [for (i in site.boundary) site.vertices[i]];
    final points:Array<Vertex> = [];
    for (i in 0...path.length) {
      final a = path[(i + path.length - 1) % path.length];
      final b = path[i];
      final c = path[(i + 1) % path.length];
      final dx = c.x - a.x;
      final dy = c.y - a.y;
      if (Math.abs(dx * (b.y - a.y) - dy * (b.x - a.x)) > 0.001 * Math.sqrt(dx * dx + dy * dy))
        points.push(b);
    }
    return points;
  }

  public static function setParcel(plan:Plan, points:Array<Vertex>, edge:Int = -1,
      distance:Float = 0):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a terrain");
    final block = plan.binding.document.byId(site.id);
    if (block == null || edge < -1 || edge >= points.length) return Err("Select a property edge");
    final field = block.field("parcel");
    if (field != null) {
      switch field.expression {
        case Text(_):
        default: return Err("Edit the parcel expression in Code");
      }
    }
    final old = site.parcel;
    final tokens:Array<String> = [];
    function same(a:Vertex, b:Vertex):Bool return a.x == b.x && a.y == b.y;
    for (i in 0...points.length) {
      final a = points[i];
      final b = points[(i + 1) % points.length];
      var d = 0.0;
      if (i == edge) d = distance;
      else if (old != null) {
        for (j in 0...old.boundary.edges.length) {
          final e = old.boundary.edges[j];
          if ((same(a, e.a) && same(b, e.b)) || (same(a, e.b) && same(b, e.a))) {
            d = old.setbacks[j];
            break;
          }
        }
      }
      final pose = site.placement;
      tokens.push(Math.fround(pose.east(a.x, a.y)) + "," + Math.fround(pose.north(a.x, a.y)) + "," + d);
    }
    return switch plan.binding.document.setField(block, "parcel", Json.print(Text(tokens.join(" ")))) {
      case Ok(doc): plan.reload(doc.source);
      case Err(_): Err("Cannot write the property line");
    };
  }

  public static function footprint(text:String):Result<Null<GradeFootprint>, String> {
    if (text.trim() == "") return Ok(null);
    final modes:Array<String> = [];
    final rings:Array<Array<Vertex>> = [];
    for (part in text.split(";")) {
      final ring:Array<Vertex> = [];
      for (pair in part.trim().split(" ")) {
        if (pair != "") {
          final token = pair.split(":");
          if (token.length > 2 || (token.length == 2 && token[1] == "")) return Err("Invalid platform edge treatment");
          modes.push(token.length == 2 ? token[1] : "");
          final xy = token[0].split(",");
          if (xy.length != 2) return Err("Use local x,y pairs in millimetres for platformRings");
          ring.push(Vertex(try mm(xy[0], rings.length + 1, 1), try mm(xy[1], rings.length + 1, 1), 0));
        }
      }
      rings.push(ring);
    }
    final shape = GradeFootprint(rings, modes);
    _ = try shape.validate();
    return Ok(shape);
  }

  public static function addPlatform(plan:Plan, label:String, level:Float, points:Array<Vertex>):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a terrain");
    final source = plan.binding.value.terrain[0];
    if (!source.gradeSite || !source.boundedGrade) return Err("Enable grading and limit it to a platform first");
    final parent = plan.binding.document.byId(site.id);
    if (parent == null || label.trim() == "" || !level.isFinite()) return Err("Enter a platform name and grade");
    final id = Authoring.allocator(plan)();
    final shape = GradeFootprint([points]);
    _ = try shape.validate();
    final body = 'platform ' + Json.print(Text(label.trim())) + ' #' + id + ' { gradeLevel = ' + Math.fround(level)
      + 'mm platformRings = '
      + Json.print(Text(ringsText(shape))) + ' }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(parent, body)]));
  }

  static function outline(plan:Plan, id:String):Result<Null<GradeFootprint>, String> {
    final source = plan.binding.value.terrain[0];
    if (id == "") return footprint(source.platformRings);
    final pad = source.platform.find(p -> p.header.id == id);
    if (pad == null) return Err("Select a grading platform");
    return footprint(pad.platformRings);
  }

  public static function setPlatformRing(plan:Plan, index:Int, points:Array<Vertex>,
      platformId:String = ""):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a terrain");
    final shape = try outline(plan, platformId);
    final rings = shape?.rings?.copy() ?? [];
    if (index < 0 || index > rings.length) return Err("Select a platform or exclusion");
    if (points.length == 0) {
      if (index >= rings.length) return Err("Select a ring to remove");
      if (index == 0 && rings.length > 1) return Err("Remove the exclusions before restoring a rectangle");
      rings.splice(index, 1);
    } else if (index == rings.length) rings.push(points);
    else rings[index] = points;
    // Retain overrides only on surviving segments, even if a ring is
    // reversed or an earlier exclusion has been deleted.
    final updated = GradeFootprint(rings);
    if (shape != null) {
      function same(a:Vertex, b:Vertex):Bool return a.x == b.x && a.y == b.y;
      for (i in 0...updated.edges.length) {
        final e = updated.edges[i];
        for (j in 0...shape.edges.length) {
          final old = shape.edges[j];
          if ((same(old.a, e.a) && same(old.b, e.b)) || (same(old.b, e.a) && same(old.a, e.b))) {
            updated.treatments[i] = shape.treatments[j];
            break;
          }
        }
      }
    }
    return writeRings(plan, platformId == "" ? site.id : platformId, updated);
  }

  public static function setPlatformEdge(plan:Plan, index:Int, mode:String, wholeRing:Bool = false,
      platformId:String = ""):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a terrain");
    final shape = try outline(plan, platformId);
    if (shape == null || index < 0 || index >= shape.edges.length) return Err("Select a polygon edge");
    if ((switch mode {
      case "" | "vertical" | "batter" | "retained": false;
      default: true;
    })) {
      return Err("Invalid platform edge treatment");
    }
    for (i in 0...shape.edges.length) {
      if (i == index || (wholeRing && shape.owners[i] == shape.owners[index]))
        shape.treatments[i] = mode;
    }
    return writeRings(plan, platformId == "" ? site.id : platformId, shape);
  }

  static function writeRings(plan:Plan, id:String, shape:GradeFootprint):Result<Plan, String> {
    return Authoring.foundationOption(plan, id, "platformRings", Text(ringsText(shape)));
  }

  static function ringsText(shape:GradeFootprint):String {
    final rows:Array<String> = [];
    var i = 0;
    for (ring in shape.rings) {
      final tokens:Array<String> = [];
      for (p in ring) {
        final mode = shape.treatments[i++];
        tokens.push(p.x + "," + p.y + (mode == "" ? "" : ":" + mode));
      }
      rows.push(tokens.join(" "));
    }
    return rows.join("; ");
  }

  public static function importText(plan:Plan, text:String):Result<Plan, String> {
    final data = try SurveyImport.read(plan, text, "");
    if (data.columns.length > 4) return Err("Review the survey column mapping before import");
    return prepare(data);
  }

  internal static function sourceScale(data:SurveyImport):Result<Float, String> {
    final scale = switch data.units {
      case "m": 1000.0;
      case "mm": 1.0;
      case "cm": 10.0;
      case "ft": 304.8;
      default: return Err("Select survey units");
    };
    final map = data.mapping;
    for (i in 0...5) {
      final col = map[i];
      if (col < 0 && (i == 0 || i == 4)) continue;
      if (col < 0 || col >= data.columns.length
        || map.indexOf(col) != i) {
        return Err("Choose distinct columns for each field");
      }
    }
    return Ok(scale);
  }

  public static function prepare(data:SurveyImport):Result<Plan, String> {
    if (data.controlsOnly) return Err("Control points cannot replace the survey");
    data.warnings.truncate(0);
    data.skipped = 0;
    _ = try data.checkSelection();
    _ = try data.mapDrawing();
    final plan = data.before;
    final scale = try sourceScale(data);
    final map = data.mapping;
    final fresh = Authoring.allocator(plan);
    final old = plan.building.terrain;
    final rows:Array<SurveyPoint> = [];
    final existing:Map<String, SurveyPoint> = [];
    if (old != null) {
      for (p in old.points) {
        if (existing.exists(p.label)) return Err("Use unique survey point names before reimporting");
        existing.set(p.label, p);
      }
    }
    final labels:Map<String, Bool> = [];
    var e0 = Math.POSITIVE_INFINITY;
    var n0 = e0;
    var z0 = e0;
    var e1 = -e0;
    var n1 = -e0;
    var z1 = -e0;
    final positions:Map<String, Bool> = [];
    final codes:Map<String, String> = [];
    final refs:Map<String, String> = [];
    var added = 0;
    var changed = 0;
    final prior:Map<String, String> = [];
    if (old != null) {
      for (p in plan.binding.value.terrain[0].surveyPoint) prior.set(p.header.labels[0], p.code);
    }
    for (i in 0...data.rows.length) {
      final fields = data.rows[i];
      final line = data.lines[i];
      final label = map[0] < 0 ? "P" + (i + 1) : fields[map[0]];
      final e = try mm(fields[map[1]], line, scale);
      final n = try mm(fields[map[2]], line, scale);
      final z = try mm(fields[map[3]], line, scale);
      final key = e + "," + n;
      if (label == "") return Err('Missing point ID on row $line');
      if (labels.exists(label) || positions.exists(key)) {
        if (!data.skipDuplicates || data.faces.length > 0) return Err('Duplicate ID or position on row $line');
        data.skipped++;
        continue;
      }
      labels.set(label, true);
      positions.set(key, true);
      codes.set(label, map[4] < 0 ? (prior.get(label) ?? "") : fields[map[4]]);
      e0 = Math.min(e0, e);
      n0 = Math.min(n0, n);
      z0 = Math.min(z0, z);
      e1 = Math.max(e1, e);
      n1 = Math.max(n1, n);
      z1 = Math.max(z1, z);
      final previous = existing.get(label);
      final id = previous?.id ?? fresh();
      if (previous == null) added++;
      else if (previous.easting != e || previous.northing != n || previous.elevation != z
        || prior.get(label) != codes.get(label)) {
        changed++;
      }
      refs.set(label, id);
      rows.push(SurveyPoint(id, label, e, n, z));
    }
    if (rows.length < 3) return Err("Import at least three survey points");
    final removed = old == null ? 0 : old.points.length + added - rows.length;
    data.status = '$added added · $changed changed · $removed removed · ${data.skipped} skipped';
    final ids:Array<String> = [];
    for (ref in data.faces) {
      final id = refs.get(ref);
      if (id == null) return Err('Unknown LandXML point $ref');
      ids.push(id);
    }
    final faces = ids.join(" ");
    function pathIds(pathLabels:Array<String>):Result<String, String> {
      final result:Array<String> = [];
      for (label in pathLabels) {
        final id = refs.get(label);
        if (id == null) return Err('Missing survey line point $label');
        result.push(id);
      }
      return Ok(result.join(" "));
    }
    final boundary = try pathIds(data.boundary);
    final paths:Array<String> = [];
    for (line in data.breaklines) paths.push(try pathIds(line));
    final breaks = paths.join("; ");
    if (boundary != "") data.status += " · 1 boundary";
    if (paths.length > 0) data.status += " · " + paths.length + " breaklines";
    final holes:Array<String> = [];
    for (ring in data.exclusions) holes.push(try pathIds(ring));
    final exclusions = holes.join("; ");
    if (holes.length > 0) data.status += " · " + holes.length + " exclusions";
    if (data.hidden > 0) data.status += " · " + data.hidden + " hidden triangles";
    final linked = data.drawing != null || data.surface != null;
    if (old != null) {
      final source = plan.binding.value.terrain[0];
      for (check in source.benchmark) {
        final label = check.header.labels[0];
        final p = rows.find(row -> row.label == label);
        if (p == null) {
          data.warnings.push("Benchmark " + label + " is missing");
        }
        else {
          final dx = p.easting - check.easting.amount;
          final dy = p.northing - check.northing.amount;
          final dz = p.elevation - check.elevation.amount;
          if (dx != 0 || dy != 0 || dz != 0)
            data.warnings.push("Benchmark " + label + " moved · E " + dx + " mm · N " + dy + " mm · Z " + dz + " mm");
        }
      }
      if (data.crs != source.crs) return Err("Reproject to the existing site coordinate system first");
      // Preserve the project frame, survey ID and every matched point ID.
      final parent = plan.binding.document.byId(old.id);
      if (parent == null) return Err("Missing survey");
      final edits:Array<StructureEdit> = [];
      final dxf = source.importDXF.length == 0 ? null : source.importDXF[0];
      final land = source.importLandXML.length == 0 ? null : source.importLandXML[0];
      final previous:Null<std.schema.BlockHeader> = dxf != null ? dxf.header : land?.header;
      if (previous != null) {
        final block = plan.binding.document.byId(try Plan.identity(previous));
        if (block == null) return Err("Missing survey source");
        edits.push(Delete(block));
        final file = data.drawing?.file ?? data.file;
        if (!linked) {
          data.warnings.push("Replacing this survey will remove the " + (land == null ? "DXF" : "LandXML")
            + " mapping");
        }
        else if (previous.labels[0] != file) data.warnings.push("Replacing " + previous.labels[0] + " with " + file);
        if (land != null && data.surface != null && land.units != data.units)
          data.warnings.push("Source units changed from " + land.units + " to " + data.units);
        if (land != null && data.surface != null && land.surface != data.surface.name)
          data.warnings.push("Switching from " + land.surface + " to " + data.surface.name);
      }
      if (linked && previous == null) edits.push(Insert(parent, data.declaration(fresh())));
      for (p in rows) {
        if (!existing.exists(p.label)) {
          edits.push(Insert(parent,
            point(p.id, p.label, p.easting, p.northing, p.elevation, codes.get(p.label) ?? "")));
        }
      }
      for (p in old.points) {
        if (!labels.exists(p.label)) {
          final block = plan.binding.document.byId(p.id);
          if (block != null) edits.push(Delete(block));
        }
      }
      var updated = try plan.binding.restructure(edits);
      if (linked && previous != null) {
        final terrain = updated.document.byId(old.id);
        if (terrain == null) return Err("Missing survey");
        updated = try updated.restructure([Insert(terrain, data.declaration(try Plan.identity(previous)))]);
      }
      final current:Array<{field:std.document.Field, value:std.expression.Value}> = [];
      for (p in rows) {
        if (existing.exists(p.label)) {
          final block = updated.document.byId(p.id);
          if (block == null) return Err("Missing survey point");
          for (name in ["easting", "northing", "elevation"]) {
            final field = block.field(name);
            if (field == null) return Err("Missing survey coordinate");
            current.push({
              field: field,
              value: Number(if (name == "easting") p.easting else if (name == "northing") p.northing else p.elevation,
                "length")
            });
          }
        }
      }
      final edited = try updated.edit(current);
      var doc = edited.document;
      function set(id:String, name:String, value:String):Result<Bool, String> {
        final block = doc.byId(id);
        if (block == null) return Err("Missing survey block");
        final field = block.field(name);
        if (field != null) {
          switch field.expression {
            case Text(_):
            default: return Err("Edit the survey formula in Code");
          }
        }
        switch doc.setField(block, name, Json.print(Text(value))) {
          case Ok(next): doc = next;
          case Err(_): return Err("Cannot update " + name);
        }
        return Ok(true);
      }
      final replaceBoundary = (dxf?.mappedBoundary ?? land?.mappedBoundary ?? false);
      final replaceLines = (dxf?.mappedBreaklines ?? land?.mappedBreaklines ?? false);
      if ((boundary != "" || replaceBoundary) && boundary != source.siteBoundary) {
        _ = try set(old.id, "siteBoundary",
          boundary);
      }
      if ((breaks != "" || replaceLines) && breaks != source.breaklines) _ = try set(old.id, "breaklines", breaks);
      if ((land != null || exclusions != "") && source.surveyExclusions != exclusions) {
        _ = try set(old.id,
          "surveyExclusions", exclusions);
      }
      if (source.faces != faces) _ = try set(old.id, "faces", faces);
      for (p in rows) {
        if (existing.exists(p.label) && prior.get(p.label) != codes.get(p.label))
          _ = try set(p.id, "code", codes.get(p.label) ?? "");
      }
      return doc == edited.document ? plan.resolveBinding(edited) : plan.reload(doc.source);
    }
    final b = PlanDrawing.bounds(plan.levels, plan.building.columns);
    final control = rows.find(p -> p.label == data.anchor);
    if (data.anchor != "" && control == null) return Err("Choose a valid origin point");
    var degrees = 0.0;
    if (data.axis != "") {
      final direction = rows.find(p -> p.label == data.axis);
      if (control == null || direction == null
        || direction.id == control.id) {
        return Err("Pick a second control point for local X");
      }
      degrees = Math.atan2(direction.northing - control.northing, direction.easting - control.easting) * 180 / Math.PI;
    }
    final frame = control != null ? SurveyFrame(control.easting, control.northing, control.elevation, degrees)
      : SurveyFrame(Math.fround((e0 + e1 - b.west - b.east) / 2),
      Math.fround((n0 + n1 - b.south - b.north) / 2), Math.fround((z0 + z1) / 2) - plan.levels[0].elevation, 0);
    final interval = 500.0;
    final metadata = (degrees == 0 ? "" : " gridAngle = " + degrees)
      + (data.crs == "" ? "" : " crs = " + Json.print(Text(data.crs)))
      + (boundary == "" ? "" : " siteBoundary = " + Json.print(Text(boundary)))
      + (breaks == "" ? "" : " breaklines = " + Json.print(Text(breaks)))
      + (exclusions == "" ? "" : " surveyExclusions = " + Json.print(Text(exclusions)))
      + (faces == "" ? "" : " faces = " + Json.print(Text(faces)));
    final body =
      'terrain "Survey" #${fresh()} {$metadata\n  originE = ${frame.easting}mm originN = ${frame.northing}mm datum = ${frame.datum}mm interval = ${interval}mm\n  '
      + (!linked ? "" : data.declaration(fresh()) + "\n  ")
      + [for (p in rows) point(p.id, p.label, p.easting, p.northing, p.elevation,
      codes.get(p.label) ?? "")].join("\n  ") + "\n}";
    return insert(plan, body);
  }

  /** -1 replaces the boundary, other indices edit or append breaklines or exclusion rings.
      Empty paths remove the specified feature. References use stable HXON IDs. */
  public static function setPath(plan:Plan, index:Int, ids:Array<String>, exclusion:Bool = false):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a terrain");
    final block = plan.binding.document.byId(site.id);
    final lines = exclusion ? site.exclusions : site.breaklines;
    if (block == null || index < (exclusion ? 0 : -1) || index > lines.length) return Err("Select a survey path");
    final name = if (exclusion) "surveyExclusions" else if (index == -1) "siteBoundary" else "breaklines";
    final old = block.field(name);
    if (old != null) {
      switch old.expression {
        case Text(_):
        default: return Err("Edit the path expression in Code");
      }
    }
    var value = ids.join(" ");
    if (index >= 0) {
      final source = plan.binding.value.terrain[0];
      final paths =
        [for (s in (exclusion ? source.surveyExclusions : source.breaklines).split(";")) if (s.trim() != "") s.trim()];
      if (ids.length == 0) {
        if (index >= paths.length) return Err("Select a survey path to remove");
        paths.splice(index, 1);
      } else if (index == paths.length) paths.push(value);
      else paths[index] = value;
      value = paths.join("; ");
    }
    return switch plan.binding.document.setField(block, name, Json.print(Text(value))) {
      case Ok(doc): plan.reload(doc.source);
      case Err(_): Err("Cannot write the survey path");
    };
  }

  public static function flat(plan:Plan):Result<Plan, String> {
    if (plan.building.terrain != null) return Err("A survey already exists");
    final b = PlanDrawing.bounds(plan.levels, plan.building.columns);
    final fresh = Authoring.allocator(plan);
    final id = fresh();
    final rows = [for (x in [b.west - 2000.0, b.east + 2000.0]) for (y in [b.south - 2000.0, b.north + 2000.0])
      point(fresh(), (x < b.west ? "W" : "E") + (y < b.south ? "S" : "N"), x, y, plan.levels[0].elevation - 300.0)];
    return insert(plan,
      'terrain "Site" #$id { originE = 0mm originN = 0mm datum = 0mm interval = 500mm\n  ' + rows.join("\n  ") + "\n}");
  }

  public static function add(plan:Plan, x:Int, y:Int):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Create or import a terrain first");
    final parent = plan.binding.document.byId(site.id);
    if (parent == null) return Err("Missing terrain");
    final id = Authoring.allocator(plan)();
    final body = point(id, "Point " + id, Math.fround(site.frame.east(x, y)), Math.fround(site.frame.north(x, y)),
      Math.fround(site.elevationAt(x, y) ?? site.frame.datum));
    return plan.resolveBinding(try plan.binding.restructure([Insert(parent, body)]));
  }

  public static function benchmark(plan:Plan, id:String, enabled:Bool):Result<Plan, String> {
    final site = plan.building.terrain;
    if (site == null) return Err("Select a survey");
    final p = site.points.find(v -> v.id == id);
    final parent = plan.binding.document.byId(site.id);
    if (p == null || parent == null) return Err("Select a survey point");
    final check = plan.binding.value.terrain[0].benchmark.find(b -> b.header.labels[0] == p.label);
    if (enabled == (check != null)) return Ok(plan);
    if (check != null) {
      final block = plan.binding.document.byId(try Plan.identity(check.header));
      if (block == null) return Err("Missing benchmark");
      return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
    }
    final text =
      'benchmark ${Json.print(Text(p.label))} #${Authoring.allocator(plan)()} { easting = ${p.easting}mm northing = ${p.northing}mm elevation = ${p.elevation}mm }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(parent, text)]));
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "surveyPoint" && block.kind != "platform" && block.kind != "terrain"))
      return Err("Select a survey point or terrain");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
