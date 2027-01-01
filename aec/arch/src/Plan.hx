package materia.arch;

import materia.bim.core.Building;
import materia.bim.core.Space;
import materia.bim.core.Storey;

import materia.arch.BuildingOpeningInput.DoorInput;
import materia.arch.BuildingRoomInput.LevelInput;
import materia.arch.BuildingRoomInput.SpaceInput;
import materia.arch.ComponentHost.PlacedComponent;
import materia.arch.FramingExtension.FramingDefaults;
import std.document.Block;
import std.document.Document;
import std.document.ImportResolver;
import std.expression.Context;
import std.expression.Expression;
import std.fs.Files;
import std.fs.Path;
import std.json.Json;
import std.schema.Binding;
import std.schema.BlockHeader;
import std.schema.Hxon;
import std.schema.Quantity;
import std.schema.Schema;
import std.thread.Once;

/** A validated spatial snapshot. Keep the prior plan until a replacement succeeds. */
class Plan {
  var constraintIndex:Null<ConstraintIndex>;

  public function constraints():ConstraintIndex {
    if (constraintIndex == null) constraintIndex = ConstraintIndex(this);
    return constraintIndex;
  }

  final checks = Map<String, PlanWarnings>();

  public function warnings(level:Storey):PlanWarnings {
    final cached = checks.get(level.id);
    if (cached != null) return cached;
    final result = PlanWarnings(this, level);
    checks.set(level.id, result);
    return result;
  }

  final labels = Map<String, RoomNames>();

  public function roomLabel(level:Storey, room:Space):String {
    var names = labels.get(level.id);
    if (names == null) {
      names = RoomNames(level);
      labels.set(level.id, names);
    }
    return names.label(room);
  }

  final roomNumbers = Map<String, String>();

  /** The source number is optional. Stable ID fallbacks belong to schedules only. */
  public function roomNumber(id:String):String return roomNumbers.get(id) ?? "";

  public function roomTag(id:String, label:String):String {
    final number = roomNumber(id);
    return number == "" ? label : number + " - " + label;
  }

  final wallBounds = Map<String, WallBounds>();
  final roomMeasures = Map<String, FloorMeasure>();
  final enclosureMeasures = Map<Enclosure, FloorMeasure>();

  public function roomMeasure(level:Storey, room:Space):FloorMeasure {
    final cached = roomMeasures.get(room.id);
    if (cached != null) return cached;
    var bounds = wallBounds.get(level.id);
    if (bounds == null) {
      bounds = WallBounds(level.walls);
      wallBounds.set(level.id, bounds);
    }
    final stairs = building.stairs;
    final obstacles = stairs.length == 0 ? null : [for (s in stairs)
      if (s.bottomRoom == room.id || s.topRoom == room.id) for (p in s.parts(level.id)) p];
    final result = FloorMeasure.fromWalls(room, bounds.near(room), obstacles);
    roomMeasures.set(room.id, result);
    return result;
  }

  public function enclosureMeasure(level:Storey, face:Enclosure):FloorMeasure {
    final cached = enclosureMeasures.get(face);
    if (cached != null) return cached;
    final result = FloorMeasure.enclosure(level, face);
    enclosureMeasures.set(face, result);
    return result;
  }

  public function usableAreaM2():Float {
    var total = 0.0;
    for (level in levels) {
      for (polygon in level.polygons) total += polygon.usableM2;
    }
    for (level in levels) {
      for (room in level.spaces) total += roomMeasure(level, room).areaM2;
    }
    return total;
  }

  final detected = Map<Int, Array<Enclosure>>();

  public function enclosures(index:Int):Array<Enclosure> {
    final cached = detected.get(index);
    if (cached != null) return cached;
    final faces = Enclosure.detect(levels[index]);
    detected.set(index, faces);
    return faces;
  }

  public function followsWalls(id:String):Bool return binding.document.byId(id)?.kind == "room";

  final overrides = Map<String, String>();

  /** Resolve the editable HXON block for a physical wall, including generated spans. */
  public function wallBlock(id:String):Null<Block> return binding.document.byId(overrides.get(id) ?? id);

  public final dimensions:DimensionFormat;
  public final marks:OpeningMarks;
  public function openingTag(id:String):String return marks.labels.get(id) ?? "";

  final lengthLocks:Map<String, Float> = [];
  public function lengthLock(corner:String):Float return lengthLocks.get(corner) ?? 0.0;

  final angleLocks:Map<String, Float> = [];
  public function angleLock(corner:String):Float return angleLocks.get(corner) ?? 0.0;

  final doors:Map<String, DoorInput> = [];
  public function door(id:String):Null<DoorInput> return doors.get(id);

  internal var cachedServiceRoutes:Null<ServiceLayout.ServiceRoutes>;
  internal var cachedServiceExt:Null<MepExtension>;

  /** Optional explicit structural framing extension attached to this plan snapshot. */
  public final framing:Null<FramingExtension>;
  /** The MEP router among `extensions`. Without one, declared circuits and pipes stay straight runs. */
  public final mep:Null<MepExtension>;
  /** Additional open building extensions (validation, service clashes, custom viewports). */
  public final extensions:Array<BuildingExtension>;
  public final idHighWater:Int;
  public var levels:Array<Storey> {
    get return building.storeys;
  }
  public var id:String {
    get return building.id;
  }
  public var label:String {
    get return building.label;
  }

  public function component(id:String):Null<PlacedComponent> return components.find(c -> c.id == id);

  function new(public final building:Building, public final binding:Binding<BuildingInput>,
      public final components:Array<PlacedComponent>,
      minIdSerial:Int = 0, ?framing:FramingExtension, ?extensions:Array<BuildingExtension>) {
    final resolvedFraming = resolveFraming(framing, extensions);
    this.framing = resolvedFraming;
    this.extensions = normalizeExtensions(resolvedFraming, extensions);
    mep = findMep(this.extensions);
    idHighWater = IdAllocator.maxSerial(binding.document).max(minIdSerial);
    dimensions = DimensionFormat(binding.value);
    marks = OpeningMarks(building, binding.value);
    for (input in binding.value.level) {
      for (s in input.space) roomNumbers.set(s.header.id ?? "", s.number.trim());
      for (r in input.room) roomNumbers.set(r.header.id ?? "", r.number.trim());
    }
    for (level in binding.value.level) {
      for (room in level.polygonRoom) {
        for (c in room.corner) {
          if (c.lengthLock.amount != 0) lengthLocks.set(c.header.id ?? "", c.lengthLock.amount);
          if (c.angleLock != 0) angleLocks.set(c.header.id ?? "", c.angleLock);
          for (d in c.door) {
            if (d.header.id != null) doors.set(d.header.id, d);
          }
        }
      }
    }
    for (level in binding.value.level) {
      for (wall in level.partition) {
        for (d in wall.door) {
          final key = d.header.id;
          if (key != null) doors.set(key, d);
        }
      }
      for (s in level.space) {
        for (d in s.door) {
          final key = d.header.id;
          if (key != null) doors.set(key, d);
        }
      }
    }
    for (wall in binding.value.wall) {
      final blockId = wall.header.id;
      if (wall.span != "" && blockId != null)
        overrides.set(WallIdentity.generated(wall.owner, wall.face, wall.neighbor ?? "", wall.span), blockId);
      for (d in wall.door) {
        final key = d.header.id;
        if (key != null) doors.set(key, d);
      }
    }
  }

  internal static function path(block:Block):String {
    final id = block.id;
    return id == null ? "missing_" + block.start : block.kind + ".id_" + id;
  }

  static final contract = Once<Schema>();

  public static function schema():Result<Schema, String>
    return contract.getOrTry(() -> OpeningTypes.contract(BuildingInput.buildingSchema()));

  /** Whether a field of a block names another block. Such a field has no empty value, so clearing it writes `null`. */
  internal static function refers(kind:String, name:String):Bool
    return Schema.referenceKind((OpeningTypes.schema()).fieldRule(kind, name)?.type ?? "") != null;

  /** Write a text field. An empty text clears a reference, also one that a scope or the base of a variant supplies. */
  internal static function setText(doc:Document, block:Block, name:String, value:String,
      hasDefault:Bool = false):Result<Document, String> {
    if (value != "" || !refers(block.kind, name))
      return doc.setField(block, name, Json.print(Text(value))).mapErr(problem -> problem.message);
    if (block.field(name) == null && block.inherited(name) == null && !hasDefault) return Ok(doc);
    return doc.setField(block, name, "null").mapErr(problem -> problem.message);
  }

  public static function load(source:String, ?framing:FramingExtension,
      ?extensions:Array<BuildingExtension>):Result<Plan, String>
    return resolve(try bindSource(source), 0, framing, extensions);

  /** Load an HXON building source along with any `import`ed kit files supplied by `resolve`. */
  public static function loadWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = "", ?framing:FramingExtension, ?extensions:Array<BuildingExtension>):Result<Plan, String>
    return resolve(try bindWithImports(source, resolveImport, sourcePath), 0, framing, extensions);

  /** Load an HXON building file from disk, resolving relative `import` directives against its directory. */
  public static function loadFile(path:String, ?framing:FramingExtension,
      ?extensions:Array<BuildingExtension>):Result<Plan, String> {
    final normalized = path.replace("\\", "/");
    final text = try Files.readText(Path.of(normalized)).mapErr(e -> 'Cannot read "$path": $e');
    return loadWithImports(text, target -> Files.readText(Path.of(target)).mapErr(e -> '$e'), normalized, framing,
      extensions);
  }

  /** Re-resolves this plan with an explicit `FramingExtension` (or null for pure `materia.arch`). */
  public function withFraming(nextFraming:Null<FramingExtension>):Result<Plan, String>
    return framing == nextFraming ? Ok(this) : Plan.resolve(binding, idHighWater, nextFraming, extensions);

  /** Re-resolves this plan with an explicit list of open `BuildingExtension`s. */
  public function withExtensions(nextExtensions:Array<BuildingExtension>):Result<Plan, String>
    return Plan.resolve(binding, idHighWater, framing, nextExtensions);

  internal function resolveBinding(next:Binding<BuildingInput>, minIdSerial:Int = 0):Result<Plan, String>
    return Plan.resolve(next, minIdSerial, framing, extensions);

  internal function reload(source:String):Result<Plan, String>
    return Plan.load(source, framing, extensions);

  static function expressionContext():Context {
    final ctx = Context();
    ctx.units.set("mm", {factor: 1.0, dimension: "length"});
    ctx.units.set("cm", {factor: 10.0, dimension: "length"});
    ctx.units.set("m", {factor: 1000.0, dimension: "length"});
    ctx.units.set("deg", {factor: 1.0, dimension: "angle"});
    ctx.units.set("rad", {factor: 180.0 / Math.PI, dimension: "angle"});
    return ctx;
  }

  static function importedDefaults(doc:Document):Map<String, Map<String, Expression>> {
    final defaults:Map<String, Map<String, Expression>> = [];
    for (i in 1...doc.files.length) {
      for (rule in doc.files[i].defaultBlocks()) {
        var fields = defaults.get(rule.kind);
        if (fields == null) {
          fields = [];
          defaults.set(rule.kind, fields);
        }
        // Directly imported files (earlier index) take precedence over transitive dependencies.
        for (field in rule.fields) {
          if (!fields.exists(field.name)) fields.set(field.name, field.expression);
        }
      }
    }
    return defaults;
  }

  internal static function bindDocument(doc:Document):Result<Binding<BuildingInput>, String> {
    final base = try schema();
    final kitDefaults = importedDefaults(doc);
    final schema = kitDefaults.keys().hasNext() ? OpeningTypes.contractWithDefaults(base, kitDefaults) : base;
    return Hxon.bindDocument<BuildingInput>(doc, schema, expressionContext(), path);
  }

  internal static function bindSource(source:String):Result<Binding<BuildingInput>, String> {
    final doc = switch Document.parse(source) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    return bindDocument(doc);
  }

  internal static function bindWithImports(source:String, escaping resolveImport:ImportResolver,
      sourcePath:String = ""):Result<Binding<BuildingInput>, String> {
    final doc = switch Document.parseWithImports(source, resolveImport, sourcePath) {
      case Ok(parsed): parsed;
      case Err(problem): return Err(problem.describe(source));
    };
    return bindDocument(doc);
  }

  public static function identity(header:BlockHeader):Result<String, String> {
    final label = header.labels[0];
    if (label.trim() == "") return Err('Empty ${header.kind} label');
    final id = header.id;
    if (id == null) return Err('${header.kind} "$label" requires an explicit ID');
    return Ok(id);
  }

  public static function mm(q:Quantity, key:String, positive:Bool = false):Result<Int, String> {
    final n = q.amount;
    if (q.dimension != "length" || !n.isFinite() || n < -2147483648.0 || n > 2147483647.0
      || (n - n.round()).abs() > 0.000001) {
      return Err('$key must fit the whole-millimetre grid');
    }
    final value = n.round().toInt();
    if (positive && value <= 0) return Err('$key must be positive');
    return Ok(value);
  }

  static function space(input:SpaceInput):Result<Space, String> {
    final id = try identity(input.header);
    if (input.use.trim() == "") return Err('Space #$id requires a use');
    final x = try mm(input.x, '#$id.x');
    final y = try mm(input.y, '#$id.y');
    final width = try mm(input.width, '#$id.width', true);
    final depth = try mm(input.depth, '#$id.depth', true);
    if (x > 2147483647 - width || y > 2147483647 - depth) return Err('Space #$id exceeds the coordinate range');
    final parts:Array<materia.bim.core.FootprintPart> = [];
    for (p in input.part) {
      final key = try identity(p.header);
      parts.push(materia.bim.core.FootprintPart(key, try mm(p.x, key), try mm(p.y, key),
        try mm(p.width, key, true), try mm(p.depth, key, true)));
    }
    final room = Space(id, input.header.labels[0], input.use, {x: x, y: y, width: width, depth: depth}, parts);
    try room.validateFootprint();
    return Ok(room);
  }

  static function level(input:LevelInput, assembly:Null<materia.bim.core.Assembly>,
      reuse:Null<SpaceProjection>, ?framing:FramingExtension):Result<Layout, String> {
    final id = try identity(input.header);
    final elevation = try mm(input.elevation, '#$id.elevation');
    final height = try mm(input.height, '#$id.height', true);
    if (elevation > 2147483647 - height) return Err('Level #$id exceeds the coordinate range');
    if ((input.floorVoid.length > 0 || input.floorSupport.length > 0 || input.joistAxis == "x")
      && (input.floorProfile == "" || input.latticePattern != "")) {
      return Err('Floor openings, support lines and span controls require solid-web joists at #$id');
    }
    final spacing = try mm(input.joistSpacing, '#$id.joistSpacing', true);
    final depth = try mm(input.latticeDepth, '#$id.latticeDepth', true);
    final pitch = try mm(input.braceSpacing, '#$id.braceSpacing', true);
    if (input.latticePattern != "" && !FramingDefaults.isLatticePattern(input.latticePattern, framing))
      return Err('Unknown lattice pattern at #$id');
    final foundation = try mm(input.floorFoundation, '#$id.floorFoundation');
    if (foundation != 0 && (input.floorProfile == "" || foundation < FramingDefaults.floorBaseMinDepth(framing)))
      return Err('Floor foundation at #$id requires steel framing and at least 110 mm of concrete');
    var slab = assembly?.thickness?.toInt() ?? try mm(input.slab, "#" + id + ".slab");
    if (input.floorProfile != "") {
      final system = FramingDefaults.floorProfile(input.floorProfile, framing);
      if (system == null) return Err('Unknown floor profile "${input.floorProfile}" at #$id');
      if (assembly != null || slab != 0) return Err('Floor framing replaces the slab or slab assembly at #$id');
      if (spacing < 2 * system.flange) return Err('Joist spacing too small at #$id');
      slab = input.latticePattern == "" ? (system.web).toInt() : depth;
    }
    if (slab < 0 || elevation < -2147483648.0 + slab + foundation + ((foundation > 0
      && input.latticePattern != "") ? FramingDefaults.floorAnchorClearance(framing) : 0)) {
      return Err("Invalid slab at #" + id);
    }
    final existing = reuse?.unchanged?.get(id);
    if (existing != null) {
      return Ok(Layout(id, existing.label, elevation, height, slab, assembly,
        input.floorProfile, spacing,
        input.latticePattern, depth, pitch, foundation,
        input.room, input.partition, existing.spaces, existing.boundaries));
    }
    final spaces:Array<Space>= [];
    for (item in input.space) {
      final previous = reuse?.spaces?.get(try identity(item.header));
      spaces.push(previous ?? (try space(item)));
    }
    reuse?.retain(id, spaces);
    final boundaries = try Topology.resolve(id, spaces, reuse);
    return Ok(Layout(id, input.header.labels[0], elevation, height, slab, assembly, input.floorProfile, spacing,
      input.latticePattern, depth, pitch, foundation, input.room, input.partition, spaces, boundaries));
  }

  public static function resolve(binding:Binding<BuildingInput>, minIdSerial:Int = 0,
      ?framing:FramingExtension, ?extensions:Array<BuildingExtension>):Result<Plan, String>
    return PlanTransaction.validate(try provisional(binding, minIdSerial, framing, extensions));

  static function resolveFraming(framing:Null<FramingExtension>,
      extensions:Null<Array<BuildingExtension>>):Null<FramingExtension> {
    if (framing != null) return framing;
    if (extensions != null) {
      for (ext in extensions) {
        if (ext is FramingExtension) return ext;
      }
    }
    return null;
  }

  static function findMep(extensions:Array<BuildingExtension>):Null<MepExtension> {
    for (ext in extensions) {
      if (ext is MepExtension) return ext;
    }
    return null;
  }

  static function normalizeExtensions(framing:Null<FramingExtension>,
      extensions:Null<Array<BuildingExtension>>):Array<BuildingExtension> {
    final out:Array<BuildingExtension> = [];
    if (framing != null) out.push(framing);
    if (extensions != null) {
      for (ext in extensions) {
        if (!out.contains(ext)) out.push(ext);
      }
    }
    return out;
  }

  /** Only for intermediate geometry inside an atomic dimension edit. */
  internal static function provisional(binding:Binding<BuildingInput>, minIdSerial:Int = 0,
      ?framing:FramingExtension, ?extensions:Array<BuildingExtension>):Result<Plan, String> {
    final resolvedFraming = resolveFraming(framing, extensions);
    final building = try structure(binding, null, null, null, resolvedFraming);
    final components = try ComponentHost.resolve(building, binding.value);
    return Ok(Plan(building, binding, components, minIdSerial, resolvedFraming, extensions));
  }

  // Reuse the validated structure when no source correction is needed.
  // After a write, resolve again so expressions see the corrected offsets.
  function proposed(next:Binding<BuildingInput>):Result<Plan, String> {
    if (!OpeningConstraints.active(this) && !OpeningAlignment.active(next.value))
      return provisional(next, idHighWater, framing, extensions);
    final solver = OpeningConstraints(this, next);
    final building = try structure(next, null, null, solver, framing);
    final corrected = try solver.apply();
    if (corrected == next) {
      final components = try ComponentHost.resolve(building, next.value);
      return Ok(Plan(building, next, components, idHighWater, framing, extensions));
    }
    return provisional(corrected, idHighWater, framing, extensions);
  }

  internal function prepareWallEdit(next:Binding<BuildingInput>, level:String):Result<Binding<BuildingInput>, String> {
    if (!OpeningConstraints.active(this)) return Ok(next);
    final solver = OpeningConstraints(this, next);
    _ = try structure(next, level, null, solver, framing);
    return solver.apply();
  }

  internal function editSpaces(changes:Array<{field:std.document.Field,
    value:std.expression.Value}>):Result<Plan, String> {
    if (OpeningConstraints.active(this)) return proposed(try binding.edit(changes));
    final reuse = SpaceProjection(this);
    final next = try binding.editProjected(changes, reuse.project);
    if (!reuse.applied) return provisional(next, idHighWater, framing, extensions);
    final building = try structure(next, null, reuse, null, framing);
    final components = try ComponentHost.resolve(building, next.value);
    final candidate = Plan(building, next, components, idHighWater, framing, extensions);
    for (storey in reuse.unchanged) {
      for (room in storey.spaces) {
        final cached = roomMeasures.get(room.id);
        if (cached != null) candidate.roomMeasures.set(room.id, cached);
      }
    }
    return Ok(candidate);
  }

  /** A wall transaction can defer room assignment on the storey being edited. */
  internal static function structure(binding:Binding<BuildingInput>, ?deferRooms:String, ?reuse:SpaceProjection,
      ?solver:OpeningConstraints, ?framing:FramingExtension):Result<Building, String> {
    if (!binding.value.northAngle.isFinite() || Math.abs(binding.value.northAngle) > 360)
      return Err("Choose a northAngle between -360 and 360 degrees");
    if ((switch binding.value.dimensionUnit {
      case "mm" | "cm" | "m": false;
      default: true;
    })) {
      return Err("Choose mm, cm or m for dimensionUnit");
    }
    if (binding.value.dimensionPrecision < -1 || binding.value.dimensionPrecision > 3)
      return Err("Choose -1 for automatic dimension precision or 0 to 3 decimal places");
    if ((switch binding.value.dimensionMarker {
      case "tick" | "arrow" | "dot": false;
      default: true;
    })) {
      return Err("Choose tick, arrow or dot for dimensionMarker");
    }
    final textHeight = binding.value.dimensionTextHeight.amount;
    if (textHeight != 2.5 && textHeight != 3.0 && textHeight != 3.5)
      return Err("Choose 2.5mm, 3mm or 3.5mm for dimensionTextHeight");
    _ = try OpeningTypes.validate(binding);
    final id = try identity(binding.value.header);
    for (r in binding.value.roof) {
      if (r.assembly != null) {
        final key = try identity(r.header);
        if (binding.document.byId(key)?.field("thickness") != null)
          return Err('Roof #$key takes its thickness from assembly #${r.assembly}. Remove the thickness field.');
      }
    }
    final levels:Array<Layout>= [];
    final links = try MaterialLibrary.resolve(binding.value);
    final assemblies = try Construction.resolveAssemblies(binding.value, links, reuse, framing);
    for (input in binding.value.level) {
      final assembly = assemblies.get(input.slabAssembly ?? "");
      if (assembly != null) {
        final key = try identity(input.header);
        if (binding.document.byId(key)?.field("slab") != null)
          return Err('Level #$key cannot specify both slab and slabAssembly');
      }
      levels.push(try level(input, assembly, reuse, framing));
    }
    if (levels.length == 0) return Err('Building #$id needs at least one level');
    levels.sort((a, b) -> std.Comparison.compare(a.elevation, b.elevation));
    for (i in 1...levels.length) {
      final lower = levels[i - 1];
      final upper = levels[i];
      if (lower.elevation + lower.height > upper.elevation) return Err('Levels #${lower.id} and #${upper.id} overlap');
    }
    return Construction.build(id, binding.value, binding.document, levels, assemblies, links, {
      deferRooms: deferRooms,
      reuse: reuse,
      solver: solver,
      framing: framing
    });
  }

  public function lockWallLength(id:String, locked:Bool):Result<Plan, String>
    return lockDimension(id, locked, true);

  public function lockWallAngle(id:String, locked:Bool):Result<Plan, String>
    return lockDimension(id, locked, false);

  function lockDimension(id:String, locked:Bool, length:Bool):Result<Plan, String> {
    final name = length ? "lengthLock" : "angleLock";
    for (level in levels) {
      for (room in level.polygons) {
        for (wall in room.parts) {
          if (!wall.floor && wall.id == id) {
            final key = wall.start.id;
            if (((length ? lengthLock(key) : angleLock(key)) != 0) == locked) return Ok(this);
            final doc = binding.document;
            final block = doc.byId(key);
            if (block == null) return Err('Unknown corner #$key');
            final field = block.field(name);
            if (field != null) {
              switch field.expression {
                case Decimal(_, _):
                default: return Err("Edit the dimension lock formula in Code");
              }
            }
            final change = if (locked) doc.setField(block, name,
              (if (length) Math.round(wall.length()) + "mm" else '${new PolygonAngle(room,wall).shown()}'))
              else if (field == null) Ok(doc) else doc.removeField(field);
            return switch change {
              case Ok(next): Plan.resolve(try binding.rebind(next), idHighWater, framing, extensions);
              case Err(_): Err('Cannot change dimension lock on #$key');
            };
          }
        }
      }
    }
    return Err('Unknown polygon wall #$id');
  }

  /** Length runs between authored corners, even when a junction splits the wall. */
  public function setWallLength(id:String, mm:Float):Result<Plan, String> {
    if (!mm.isFinite() || mm < 1 || mm > 2147483647 || mm != Math.round(mm))
      return Err("Enter a positive whole number of millimetres");
    for (level in levels) {
      for (room in level.polygons) {
        for (wall in room.parts) {
          if (!wall.floor && wall.id == id) {
            if (Math.round(wall.length()) == mm) return Ok(this);
            if (lengthLock(wall.start.id) != 0) return Err("Unlock the length before changing it");
            final next = try PolygonEdit.resize(this, level.polygons, PolygonAngle(room, wall), mm);
            for (storey in next.levels) {
              for (r in storey.polygons) {
                if (r.id == room.id) {
                  for (w in r.parts) {
                    if (w.id == id && w.start.x == wall.start.x && w.start.y == wall.start.y
                      && w.end.id == wall.end.id && Math.round(w.length()) == mm) {
                      return Ok(next);
                    }
                  }
                }
              }
            }
            return Err("The connected walls cannot keep this length and starting corner");
          }
        }
      }
    }
    return Err('Unknown polygon wall #$id');
  }

  /** Set the selected wall's interior angle at its starting corner. */
  public function setWallAngle(id:String, degrees:Float):Result<Plan, String> {
    if (!degrees.isFinite() || degrees <= 0 || degrees >= 360 || degrees == 180)
      return Err("Choose an interior angle between 0° and 360° excluding 180°");
    for (level in levels) {
      for (room in level.polygons) {
        for (wall in room.parts) {
          if (!wall.floor && wall.id == id) {
            final angle = PolygonAngle(room, wall);
            if (angle.shown() == degrees || Math.abs(angle.degrees - degrees) < 0.000001) return Ok(this);
            if (angleLock(wall.start.id) != 0) return Err("Unlock the start angle before changing it");
            final next = try PolygonEdit.rotate(this, level.polygons, angle, degrees);
            for (storey in next.levels) {
              for (r in storey.polygons) {
                if (r.id == room.id) {
                  for (w in r.parts) {
                    if (w.id == id && w.start.x == wall.start.x && w.start.y == wall.start.y
                      && Math.abs(PolygonAngle(r, w).degrees - degrees) < 0.05) {
                      return Ok(next);
                    }
                  }
                }
              }
            }
            return Err("The connected walls cannot keep this angle");
          }
        }
      }
    }
    return Err('Unknown polygon wall #$id');
  }

  /** Move both coordinates against one snapshot so no intermediate shape is published. */
  public function movePolygonCorner(id:String, x:Float, y:Float):Result<Plan, String> {
    for (level in levels) {
      for (room in level.polygons) {
        for (p in room.corners) {
          if (p.id == id) {
            if (x == p.x && y == p.y) return Ok(this);
            return PolygonEdit.move(this, level.polygons, id, "drag", x, y);
          }
        }
      }
    }
    return Err('Unknown corner #$id');
  }

  /** Change a literal length by persistent block ID. Formula edits go through the driving field. */
  public function setLength(id:String, name:String, mm:Float):Result<Plan, String> {
    if (name == "along") {
      final reason = constraints().positionConflict(id);
      if (reason != null) return Err(reason);
    }
    final field = binding.document.byId(id)?.field(name);
    if (field == null) return Err('Unknown authored field #$id.$name');
    final edits:Array<{field:std.document.Field, value:std.expression.Value}> = [{
      field: field,
      value: Number(mm, "length")
    }];
    for (level in levels) {
      if (level.polygons.length > 0) {
        if ((name == "x" || name == "y") && level.polygons.exists(room -> room.corners.exists(p -> p.id == id)))
          return PolygonEdit.move(this, level.polygons, id, name, mm);
        if (name == "thickness" && level.polygons.exists(room -> room.id == id)) {
          for (other in level.polygons) {
            if (other.id != id) {
              final linked = binding.document.byId(other.id)?.field(name);
              if (linked == null) return Err("Set all polygon thicknesses in Code first");
              edits.push({field: linked, value: Number(mm, "length")});
            }
          }
        }
      }
    }
    return edited(try binding.edit(edits));
  }

  /** Scalar edits may propagate authored alignments. Loading source always validates strictly. */
  public function edited(next:Binding<BuildingInput>):Result<Plan, String>
    return PlanTransaction.aligned(this, try proposed(next));

  public function areaM2():Float return building.areaM2();
}
