package archkit;

import std.json.Json;
import std.text.StringBuilder;

class XmlElement {
  public final name:String;
  public final attrs:Map<String, String> = [];
  public final children:Array<XmlElement> = [];
  public var text = "";

  public function new(name:String) this.name = name;
  public function localName():String {
    final colon = name.indexOf(":");
    return colon < 0 ? name : name.substr(colon + 1);
  }
  public function get(key:String):Null<String> return attrs.get(key);
  public function elements(local:String):Array<XmlElement>
    return [for (child in children) if (child.localName() == local) child];

  public static function parse(source:String):XmlElement {
    var pos = 0;
    final len = source.length;
    function skipWs():Void {
      while (pos < len) {
        final c = source.charCodeAt(pos);
        if (c == " ".code || c == "\t".code || c == "\r".code || c == "\n".code) pos++;
        else break;
      }
    }
    function unescape(s:String):String
      return s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", '"').replace("&apos;", "'").replace("&amp;",
        "&");
    function isNameChar(c:Int):Bool
      return (c >= "a".code && c <= "z".code) || (c >= "A".code && c <= "Z".code)
        || (c >= "0".code && c <= "9".code) || c == "_".code || c == "-".code || c == ":".code || c == ".".code;
    function readName():String {
      final start = pos;
      while (pos < len && isNameChar(source.charCodeAt(pos))) pos++;
      if (pos == start) throw new Exception("Expected XML name");
      return source.substr(start, pos - start);
    }
    function readAttrValue():String {
      skipWs();
      if (pos >= len) throw new Exception("Expected XML attribute quote");
      final quote = source.charCodeAt(pos++);
      if (quote != '"'.code && quote != "'".code) throw new Exception("Expected XML attribute quote");
      final start = pos;
      while (pos < len && source.charCodeAt(pos) != quote) pos++;
      if (pos >= len) throw new Exception("Unterminated XML attribute value");
      final val = unescape(source.substr(start, pos - start));
      pos++;
      return val;
    }
    function skipMarkup():Void {
      while (true) {
        skipWs();
        if (pos + 4 <= len && source.substr(pos, 4) == "<!--") {
          final end = source.indexOf("-->", pos + 4);
          if (end < 0) throw new Exception("Unterminated XML comment");
          pos = end + 3;
        } else if (pos + 2 <= len && source.substr(pos, 2) == "<?") {
          final end = source.indexOf("?>", pos + 2);
          if (end < 0) throw new Exception("Unterminated XML instruction");
          pos = end + 2;
        } else if (pos + 2 <= len && source.substr(pos, 2) == "<!") {
          final end = source.indexOf(">", pos + 2);
          if (end < 0) throw new Exception("Unterminated XML declaration");
          pos = end + 1;
        } else break;
      }
    }
    function parseElement():XmlElement {
      if (pos >= len || source.charCodeAt(pos) != "<".code) throw new Exception("Expected '<'");
      pos++;
      final tag = readName();
      final node = new XmlElement(tag);
      while (true) {
        skipWs();
        if (pos >= len) throw new Exception("Unexpected end of XML element");
        if (pos + 2 <= len && source.substr(pos, 2) == "/>") {
          pos += 2;
          return node;
        }
        if (source.charCodeAt(pos) == ">".code) {
          pos++;
          break;
        }
        final attr = readName();
        skipWs();
        if (pos >= len || source.charCodeAt(pos++) != "=".code) throw new Exception("Expected '='");
        node.attrs.set(attr, readAttrValue());
      }
      final buf = new StringBuilder();
      while (pos < len) {
        if (source.charCodeAt(pos) == "<".code) {
          if (pos + 2 <= len && source.substr(pos, 2) == "</") {
            pos += 2;
            final close = readName();
            skipWs();
            if (close != tag || pos >= len || source.charCodeAt(pos++) != ">".code)
              throw new Exception("Mismatched XML closing tag");
            node.text = unescape(buf.toString());
            return node;
          }
          if (pos + 4 <= len && source.substr(pos, 4) == "<!--") {
            final end = source.indexOf("-->", pos + 4);
            if (end < 0) throw new Exception("Unterminated XML comment");
            pos = end + 3;
            continue;
          }
          if (pos + 9 <= len && source.substr(pos, 9) == "<![CDATA[") {
            final end = source.indexOf("]]>", pos + 9);
            if (end < 0) throw new Exception("Unterminated XML CDATA");
            buf.append(source.substr(pos + 9, end - (pos + 9)));
            pos = end + 3;
            continue;
          }
          if (pos + 2 <= len && source.substr(pos, 2) == "<?") {
            final end = source.indexOf("?>", pos + 2);
            if (end < 0) throw new Exception("Unterminated XML instruction");
            pos = end + 2;
            continue;
          }
          node.children.push(parseElement());
        } else {
          buf.appendChar(source.charCodeAt(pos++));
        }
      }
      throw new Exception("Unclosed XML element");
    }
    skipMarkup();
    return parseElement();
  }
}

struct LandSurface {
  public final name:String;
  public final count:Int;
  public final range:String;
  public final node:XmlElement;
  public final definition:XmlElement;
}

/** Import settings and immutable source rows. Only the reviewed plan is committed. */
class SurveyImport implements std.Observable {
  public final before:Plan;
  public final columns:Array<String> = [];
  public final rows:Array<Array<String>> = [];
  public final lines:Array<Int> = [];
  public final faces:Array<String> = [];
  public final boundary:Array<String> = [];
  public final breaklines:Array<Array<String>> = [];
  public var drawing(default, null):Null<DxfSurvey>;
  public final exclusions:Array<Array<String>> = [];
  public final surfaces:Array<LandSurface> = [];
  public var surface(default, null):Null<LandSurface>;
  public var hidden(default, null) = 0;
  public var declaredUnits(default, null) = "";
  public var file(default, null) = "";
  var selectionError = "";
  public final warnings:Array<String> = [];
  internal final paths:Array<{outer:Bool, hole:Bool, vertices:Array<Array<String>>}> = [];
  public var mapping = [-1, 0, 1, 2, -1];
  public var units = "m";
  public var crs = "";
  public var axis = "";
  public var anchor = "";
  public var skipDuplicates = false;
  public var skipped = 0;
  public var format = "Table";
  public var header = false;
  public var status = "";
  public var controlsOnly(default, null) = false;
  public var check:Null<SurveyCheck>;
  public var candidate:Null<Plan>;
  public var error = "";

  function new(plan:Plan) {
    before = plan;
    if (plan.binding.value.terrain.length > 0) crs = plan.binding.value.terrain[0].crs;
  }

  public static function read(plan:Plan, text:String, path:String,
      controlsOnly:Bool = false):Result<SurveyImport, String> {
    final data = new SurveyImport(plan);
    final source = text.replace("\uFEFF", "");
    final name = path.toLowerCase();
    data.controlsOnly = controlsOnly;
    if (controlsOnly && (name.endsWith(".dxf") || name.endsWith(".xml") || name.endsWith(".landxml")))
      return Err("Choose a CSV, TXT or XYZ control table");
    if (name.endsWith(".dxf")) {
      data.format = "DXF";
      final site = plan.binding.value.terrain;
      final saved = site.length == 0 || site[0].importDXF.length == 0 ? null : site[0].importDXF[0];
      final drawing = new DxfSurvey(path, saved);
      if (saved != null) {
        data.units = saved.units;
        data.skipDuplicates = saved.skipDuplicates;
      }
      data.fixed();
      data.drawing = drawing;
      _ = try drawing.parse(source, saved != null);
      // Even an empty initial selection can be corrected in the preview.
      switch data.mapDrawing() {
        case Err(problem): data.error = problem;
        case Ok(_):
      }
      return Ok(data);
    } else if (name.endsWith(".xml") || name.endsWith(".landxml")) {
      data.format = "LandXML";
      data.file = path.replace("\\", "/").split("/").pop() ?? "";
      try {
        _ = try data.land(XmlElement.parse(source));
      } catch (_:Exception) return Err("Invalid LandXML document");
      if (data.surfaces.length > 0) return Ok(data);
    } else {
      var line = 0;
      for (raw in source.split("\n")) {
        line++;
        final s = raw.trim();
        if (s == "" || s.startsWith("#")) continue;
        final row = s.contains(",") ? s.split(",") : s.contains(";") ? s.split(";") : words(s);
        if (data.columns.length == 0) {
          if (row.length < 3 || row.length > 64) return Err("Expected 3 to 64 survey columns");
          final names = [for (v in row) v.trim().toLowerCase()];
          function find(keys:Array<String>):Int {
            for (i in 0...names.length) if (keys.contains(names[i])) return i;
            return -1;
          }
          final east = find(["x", "e", "east", "easting"]), north = find(["y", "n", "north", "northing"]);
          final z = find(["z", "h", "height", "elev", "elevation", "altitude"]);
          data.header = east >= 0 && north >= 0 && z >= 0;
          for (i in 0...row.length) data.columns.push(data.header ? row[i].trim() : "Col " + (i + 1));
          if (data.header) {
            data.mapping = [
              find(["id", "name", "point", "pointid"]),
              east,
              north,
              z,
              find(["code", "description", "desc"])
            ];
            continue;
          }
          if (row.length >= 4) data.mapping = [0, 1, 2, 3, row.length == 5 ? 4 : -1];
        }
        if (row.length != data.columns.length) return Err('Inconsistent column count on line $line');
        data.rows.push([for (v in row) v.trim()]);
        data.lines.push(line);
        if (data.rows.length > 2000) return Err("Import at most 2000 survey points");
      }
    }
    if (data.paths.length > 0) _ = try data.linkPaths();
    if (controlsOnly && data.rows.length == 0) return Err("Supply at least one control point");
    if (!controlsOnly && data.rows.length < 3 || data.rows.length > 2000) return Err("Supply 3 to 2000 survey points");
    return Ok(data);
  }

  static function words(s:String):Array<String>
    return [for (v in s.replace("\t", " ").replace("\r", " ").replace("\n", " ").split(" ")) if (v != "") v];

  function fixed():Void {
    mapping = [0, 1, 2, 3, 4];
    for (name in ["ID", "East", "North", "Height", "Code"]) columns.push(name);
  }

  // Share measured vertices between polylines, even when a file uses
  // different precision for spot heights and the same XYZ in linework.
  function linkPaths():Result<Bool, String> {
    final known:Map<String, String> = [];
    function key(row:Array<String>, line:Int):Result<String, String> {
      final coordinates:Array<Float> = [];
      for (i in 1...4) coordinates.push(try Survey.decimal(row[i], line));
      return Ok(coordinates.join(","));
    }
    for (i in 0...rows.length) known.set(try key(rows[i], lines[i]), rows[i][0]);
    for (path in paths) {
      final refs:Array<String> = [];
      for (row in path.vertices) {
        final position = try key(row, rows.length + 1);
        var label = known.get(position);
        if (label == null) {
          if (faces.length > 0) return Err("Survey line vertex is missing from the supplied LandXML mesh");
          if (rows.length >= 2000) return Err("Import at most 2000 survey points");
          label = row[0];
          known.set(position, label);
          rows.push(row);
          lines.push(rows.length);
        }
        if (!path.outer && refs.length > 0 && refs[refs.length - 1] == label && refs.length > 2
          && refs[0] == label) continue;
        refs.push(label);
      }
      if (refs.length < (path.outer || path.hole ? 3 : 2)) return Err("Incomplete survey line");
      if (path.hole) exclusions.push(refs);
      else if (path.outer) {
        if (boundary.length != 0) return Err("Import one outer site boundary at a time");
        for (ref in refs) boundary.push(ref);
      } else breaklines.push(refs);
    }
    return Ok(true);
  }

  internal function mapDrawing():Result<Bool, String> {
    final source = drawing;
    if (source == null) return Ok(true);
    rows.truncate(0);
    lines.truncate(0);
    boundary.truncate(0);
    breaklines.truncate(0);
    paths.truncate(0);
    _ = try source.map(this);
    if (paths.length > 0) _ = try linkPaths();
    if (rows.length < 3 || rows.length > 2000) return Err("Map layers containing 3 to 2000 survey points");
    return Ok(true);
  }

  function land(root:XmlElement):Result<Bool, String> {
    fixed();
    if (root.localName() != "LandXML") return Err("Expected a LandXML document");
    for (group in root.elements("Units")) for (unit in group.children) {
      units = switch unit.get("linearUnit") {
        case "meter": "m";
        case "millimeter": "mm";
        case "centimeter": "cm";
        case "foot": "ft";
        default: return Err("Unsupported LandXML linear unit");
      }
      declaredUnits = units;
    }
    final sites = before.binding.value.terrain;
    final saved = sites.length == 0 || sites[0].importLandXML.length == 0 ? null : sites[0].importLandXML[0];
    final names:Map<String, Bool> = [];
    for (group in root.elements("Surfaces")) for (node in group.elements("Surface")) {
      final defs = node.elements("Definition");
      if (defs.length == 0) continue;
      if (defs.length > 1) return Err("Use one definition per LandXML surface");
      final name = (node.get("name") ?? "").trim();
      if (names.exists(name)) return Err("LandXML surface names must be unique");
      names.set(name, true);
      var count = 0, low = Math.POSITIVE_INFINITY, high = -low;
      for (points in defs[0].elements("Pnts")) for (p in points.elements("P")) {
        final xyz = words(p.text);
        count++;
        if (xyz.length != 3) continue;
        final z = Float.parse(xyz[2]).unwrapOr(Math.NaN);
        if (z.isFinite()) {
          low = Math.min(low, z);
          high = Math.max(high, z);
        }
      }
      surfaces.push(new LandSurface(name, count, low.isFinite() ? low + " … " + high : "Unavailable", node, defs[0]));
    }
    if (surfaces.length == 0) {
      if (saved != null) return Err("The replacement has no LandXML surfaces");
      return readPoints(root, false);
    }
    if (surfaces.length > 1 && names.exists("")) return Err("Name each LandXML surface before importing");
    if (saved != null && declaredUnits == "") units = saved.units;
    if (saved != null || surfaces.length == 1) {
      chooseSurface(saved == null ? surfaces[0].name : saved.surface);
      if (surfaces.length == 1 && surface != null && selectionError != "") return Err(selectionError);
    } else selectionError = "Choose a LandXML surface";
    return Ok(true);
  }

  public function chooseSurface(name:String):Void {
    surface = surfaces.find(s -> s.name == name);
    anchor = "";
    axis = "";
    candidate = null;
    rows.truncate(0);
    lines.truncate(0);
    paths.truncate(0);
    boundary.truncate(0);
    exclusions.truncate(0);
    breaklines.truncate(0);
    faces.truncate(0);
    hidden = 0;
    final choice = surface;
    selectionError = choice == null
      ? "Missing saved surface " + name + ". Choose a replacement." : switch readSurface(choice) {
        case Ok(_): "";
        case Err(problem): problem;
      };
    error = selectionError;
  }

  internal function checkSelection():Result<Bool, String>
    return selectionError == "" ? Ok(true) : Err(selectionError);

  function readSurface(choice:LandSurface):Result<Bool, String> {
    for (source in choice.node.elements("SourceData")) for (outer in [true, false])
      for (container in source.elements(outer ? "Boundaries" : "Breaklines"))
      for (line in container.elements(outer ? "Boundary" : "Breakline")) {
      final kind = outer ? line.get("bndType") : "breakline";
      if (outer && kind != "outer" && kind != "hide") return Err("Use outer or hide survey boundaries");
      final lists = line.elements("PntList3D");
      if (lists.length != 1) return Err("Supply one PntList3D for each LandXML survey line");
      final values = words(lists[0].text);
      if (values.length % 3 != 0) return Err("Incomplete LandXML survey coordinates");
      final vertices:Array<Array<String>> = [];
      for (i in 0...(values.length / 3).toInt())
        vertices.push([
          "L" + paths.length + "V" + i,
          values[3 * i + 1],
          values[3 * i],
          values[3 * i + 2],
          outer ? "BOUNDARY" : "BREAKLINE"
        ]);
      paths.push({outer: outer, hole: kind == "hide", vertices: vertices});
    }
    _ = try readPoints(choice.definition, true);
    if (paths.length > 0) _ = try linkPaths();
    if (rows.length < 3 || rows.length > 2000) return Err("Supply 3 to 2000 visible survey points");
    return Ok(true);
  }

  function readPoints(parent:XmlElement, tin:Bool):Result<Bool, String> {
    final visible:Map<String, Bool> = [];
    final omitted:Map<String, Bool> = [];
    if (tin) for (group in parent.elements("Faces")) for (f in group.elements("F")) {
      final ids = words(f.text);
      if (ids.length != 3
        || faces.length / 3 + hidden >= 4000) return Err("Expected up to 4000 triangular LandXML faces");
      final ignore = f.get("i") == "1" || f.get("i") == "true";
      if (ignore) hidden++;
      for (id in ids) {
        if (ignore) omitted.set(id, true);
        else {
          visible.set(id, true);
          faces.push(id);
        }
      }
    }
    // Never let an empty visible mesh fall back to automatic triangulation.
    if (hidden > 0 && faces.length == 0) return Err("The selected surface has no visible triangles");
    for (group in parent.elements(tin ? "Pnts" : "CgPoints"))
      for (p in group.elements(tin ? "P" : "CgPoint")) {
        final xyz = words(p.text);
        final id = p.get(tin ? "id" : "name");
        if (id == null || xyz.length != 3) return Err("Expected named LandXML points with north, east and elevation");
        if (omitted.exists(id) && !visible.exists(id)) continue;
        rows.push([id, xyz[1], xyz[0], xyz[2], p.get("code") ?? ""]);
        lines.push(rows.length);
      }
    return Ok(true);
  }

  internal function declaration(id:String):String {
    final choice = surface;
    if (choice == null) return drawing == null ? "" : drawing.declaration(this, id);
    return "importLandXML " + Json.print(Text(file)) + " #" + id + " { surface = " + Json.print(Text(choice.name))
      + " units = " + Json.print(Text(units)) + (boundary.length > 0 ? " mappedBoundary = true" : "")
      + (breaklines.length > 0 ? " mappedBreaklines = true" : "") + " }";
  }

  public function refresh():Void {
    candidate = null;
    error = "";
    skipped = 0;
    status = "";
    check = null;
    if (controlsOnly) {
      switch SurveyCheck.compare(this) {
        case Ok(report): check = report;
        case Err(problem): error = problem;
      }
      return;
    }
    switch Survey.prepare(this) {
      case Ok(plan): candidate = plan;
      case Err(problem): error = problem;
    }
  }
}
