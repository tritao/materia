package archkit;

/** Import settings and immutable source rows. Only the reviewed plan is committed. */
class SurveyImport implements std.Observable {
  public final before:Plan;
  public final columns:Array<String> = [];
  public final rows:Array<Array<String>> = [];
  public final lines:Array<Int> = [];
  public final faces:Array<String> = [];
  public final boundary:Array<String> = [];
  public final breaklines:Array<Array<String>> = [];
  final paths:Array<{outer:Bool,vertices:Array<Array<String>>}> = [];
  public var mapping = [-1,0,1,2,-1];
  public var units = "m";
  public var crs = "";
  public var axis = "";
  public var anchor = "";
  public var skipDuplicates = false;
  public var skipped = 0;
  public var format = "Table";
  public var header = false;
  public var status = "";
  public var candidate:Null<Plan>;
  public var error = "";

  function new(plan:Plan) {
    before = plan;
    if (plan.binding.value.terrain.length > 0) crs = plan.binding.value.terrain[0].crs;
  }

  public static function read(plan:Plan,text:String,path:String):Result<SurveyImport,String> {
    final data = new SurveyImport(plan);
    final source = text.replace("\uFEFF","");
    final name = path.toLowerCase();
    if (name.endsWith(".dxf")) {
      data.format = "DXF";
      _ = try data.dxf(source);
    } else if (name.endsWith(".xml") || name.endsWith(".landxml")) {
      data.format = "LandXML";
      try {
        _ = try data.land(Xml.parse(source));
      } catch (_:Exception) return Err("Invalid LandXML document");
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
          final east = find(["x","e","east","easting"]), north = find(["y","n","north","northing"]);
          final z = find(["z","h","height","elev","elevation","altitude"]);
          data.header = east >= 0 && north >= 0 && z >= 0;
          for (i in 0...row.length) data.columns.push(data.header ? row[i].trim() : "Col "+(i+1));
          if (data.header) {
            data.mapping = [find(["id","name","point","pointid"]),east,north,z,find(["code","description","desc"])];
            continue;
          }
          if (row.length >= 4) data.mapping = [0,1,2,3,row.length == 5 ? 4 : -1];
        }
        if (row.length != data.columns.length) return Err('Inconsistent column count on line $line');
        data.rows.push([for (v in row) v.trim()]);
        data.lines.push(line);
        if (data.rows.length > 2000) return Err("Import at most 2000 survey points");
      }
    }
    if (data.paths.length > 0) _ = try data.linkPaths();
    if (data.rows.length < 3 || data.rows.length > 2000) return Err("Supply 3 to 2000 survey points");
    return Ok(data);
  }

  static function words(s:String):Array<String>
    return [for (v in s.replace("\t"," ").replace("\r"," ").replace("\n"," ").split(" ")) if (v != "") v];

  function fixed():Void {
    mapping = [0,1,2,3,4];
    for (name in ["ID","East","North","Height","Code"]) columns.push(name);
  }

  // Share measured vertices between polylines, even when a file uses
  // different precision for spot heights and the same XYZ in linework.
  function linkPaths():Result<Bool,String> {
    final known:Map<String,String> = [];
    function key(row:Array<String>,line:Int):Result<String,String> {
      final coordinates:Array<Float> = [];
      for (i in 1...4) coordinates.push(try Survey.decimal(row[i],line));
      return Ok(coordinates.join(","));
    }
    for (i in 0...rows.length) known.set(try key(rows[i],lines[i]),rows[i][0]);
    for (path in paths) {
      final refs:Array<String> = [];
      for (row in path.vertices) {
        final position = try key(row,rows.length+1);
        var label = known.get(position);
        if (label == null) {
          if (faces.length > 0) return Err("Survey line vertex is missing from the supplied LandXML mesh");
          label = row[0];
          known.set(position,label);
          rows.push(row);
          lines.push(rows.length);
        }
        refs.push(label);
      }
      if (refs.length < (path.outer ? 3 : 2)) return Err("Incomplete survey line");
      if (path.outer) {
        if (boundary.length != 0) return Err("Import one outer site boundary at a time");
        for (ref in refs) boundary.push(ref);
      } else breaklines.push(refs);
    }
    return Ok(true);
  }

  function dxf(text:String):Result<Bool,String> {
    fixed();
    final list = text.trim().split("\n");
    if (list.length%2 != 0) return Err("Expected ASCII DXF group pairs");
    var section = "", kind = "", start = 0;
    var fields:Map<String,String> = [];
    var active = false;
    var layer = "";
    var vertices:Array<Array<String>> = [];
    for (i in 0...(list.length/2).toInt()) {
      final key = list[2*i].trim(), value = list[2*i+1].trim();
      if (key == "0") {
        if (section == "ENTITIES" && kind == "POLYLINE" && fields.get("67") != "1") {
          layer = (fields.get("8") ?? "").toUpperCase();
          active = layer == "BOUNDARY" || layer == "BREAKLINE";
          if (active) {
            final flags = Int.parse(fields.get("70") ?? "0").unwrapOr(0);
            if ((flags & 94) != 8 || ((flags & 1) != 0) != (layer == "BOUNDARY"))
              return Err("Use a closed 3D POLYLINE on BOUNDARY or an open one on BREAKLINE");
            vertices = [];
            paths.push({outer:layer == "BOUNDARY",vertices:vertices});
          }
        }
        if (active && kind == "SEQEND") active = false;
        if (active && kind != "POLYLINE" && kind != "VERTEX") return Err("Incomplete 3D survey polyline");
        if (active && kind == "VERTEX") {
          if (!fields.exists("10") || !fields.exists("20") || !fields.exists("30"))
            return Err('Missing DXF vertex coordinates at line $start');
          vertices.push([fields.get("5") ?? "V"+start,fields.get("10") ?? "",fields.get("20") ?? "",fields.get("30") ?? "",layer]);
        }
        if (section == "ENTITIES" && kind == "POINT" && fields.get("67") != "1") {
          if (!fields.exists("10") || !fields.exists("20") || !fields.exists("30"))
            return Err('Missing DXF point coordinates at line $start');
          rows.push([fields.get("5") ?? "P"+(rows.length+1),fields.get("10") ?? "",fields.get("20") ?? "",
            fields.get("30") ?? "",fields.get("8") ?? ""]);
          lines.push(start);
        }
        kind = value;
        if (kind == "ENDSEC") section = "";
        start = 2*i+1;
        fields = [];
      } else if (kind == "SECTION" && key == "2") section = value;
      else fields.set(key,value);
    }
    if (active || kind != "EOF") return Err("Incomplete ASCII DXF");
    return Ok(true);
  }

  function land(doc:Xml):Result<Bool,String> {
    fixed();
    final root = doc.firstElement();
    if (root == null || root.nodeName.split(":").pop() != "LandXML") return Err("Expected a LandXML document");
    function children(node:Xml,name:String):Array<Xml>
      return [for (child in node.elements()) if (child.nodeName.split(":").pop() == name) child];
    for (group in children(root,"Units")) for (unit in group.elements()) {
      units = switch unit.get("linearUnit") {
        case "meter": "m";
        case "millimeter": "mm";
        case "centimeter": "cm";
        case "foot": "ft";
        default: return Err("Unsupported LandXML linear unit");
      }
    }
    final sets:Array<Xml> = [];
    for (group in children(root,"Surfaces")) for (surface in children(group,"Surface")) {
      for (def in children(surface,"Definition")) sets.push(def);
      for (source in children(surface,"SourceData")) for (outer in [true,false])
        for (container in children(source,outer ? "Boundaries" : "Breaklines"))
          for (line in children(container,outer ? "Boundary" : "Breakline")) {
            if (outer && line.get("bndType") != "outer") return Err("Only outer LandXML boundaries are supported");
            final lists = children(line,"PntList3D");
            if (lists.length != 1) return Err("Supply one PntList3D for each LandXML survey line");
            final values = words(lists[0].firstChild()?.nodeValue ?? "");
            if (values.length%3 != 0) return Err("Incomplete LandXML survey coordinates");
            final vertices:Array<Array<String>> = [];
            for (i in 0...(values.length/3).toInt())
              vertices.push(["L"+paths.length+"V"+i,values[3*i+1],values[3*i],values[3*i+2],outer ? "BOUNDARY" : "BREAKLINE"]);
            paths.push({outer:outer,vertices:vertices});
          }
    }
    if (sets.length > 1) return Err("Export one LandXML surface at a time");
    final surface = sets.length == 1;
    final parent = surface ? sets[0] : root;
    for (group in children(parent,surface ? "Pnts" : "CgPoints"))
      for (p in children(group,surface ? "P" : "CgPoint")) {
        final xyz = words(p.firstChild()?.nodeValue ?? "");
        final id = p.get(surface ? "id" : "name");
        if (id == null || xyz.length != 3) return Err("Expected named LandXML points with north, east and elevation");
        rows.push([id,xyz[1],xyz[0],xyz[2],p.get("code") ?? ""]);
        lines.push(rows.length);
      }
    for (group in children(parent,"Faces")) for (f in children(group,"F")) {
      if (f.get("i") == "1") return Err("Export a surface without hidden faces");
      final ids = words(f.firstChild()?.nodeValue ?? "");
      if (ids.length != 3 || faces.length >= 12000) return Err("Expected up to 4000 triangular LandXML faces");
      for (id in ids) faces.push(id);
    }
    return Ok(true);
  }

  public function refresh():Void {
    candidate = null;
    error = "";
    skipped = 0;
    status = "";
    switch Survey.prepare(this) {
      case Ok(plan): candidate = plan;
      case Err(problem): error = problem;
    }
  }
}
