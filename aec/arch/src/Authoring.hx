package materia.arch;

import materia.bim.core.FootprintPart;
import std.collections.ReadonlyArray;
import std.document.StructureEdit;
import std.json.Json;

typedef StairAuthorSpec = {
  x:Int,
  y:Int,
  direction:String,
  run:Int,
  width:Int,
  ?risers:Int,
  ?headroom:Int,
  ?layout:String,
  ?winders:Int,
  ?stringerWidth:Int,
  ?railHeight:Int,
  ?railing:materia.bim.core.Stair.RailingSpec
}

typedef RoomAuthorOptions = {
  ?label:String,
  ?use:String
}

typedef WallSegment = {
  x:Int,
  y:Int,
  ex:Int,
  ey:Int
}

private typedef SpaceRect = {
  final x:Int;
  final y:Int;
  final width:Int;
  final depth:Int;
}

/** Structural edits build one validated snapshot. Keep the original plan for undo. */
class Authoring {
  public static function template(name:String):Result<Plan, String> {
    return switch name {
      case "Empty": Plan.load(Embed.text("../examples/empty.hxon"));
      case "Apartment": Plan.load(Embed.text("../examples/apartment.hxon"));
      case "House": Plan.load(Embed.text("../examples/house.hxon"));
      default: Err("Unknown building template");
    };
  }

  static function quote(s:String):String return Json.print(Text(s));

  // Reserve monotonic, never-reused IDs for the whole batch before HXON binds any new blocks.
  public static function allocator(plan:Plan):() -> String
    return IdAllocator.reserve(plan.binding.document, plan.idHighWater);

  internal static function reserve(document:std.document.Document, minSerial:Int = 0):() -> String
    return IdAllocator.reserve(document, minSerial);

  static function apply(plan:Plan, changes:Array<StructureEdit>):Result<Plan, String>
    return OpeningMarks.preserve(plan,
      try plan.resolveBinding(try plan.binding.restructure(changes), plan.idHighWater));

  public static function polygonRoom(plan:Plan, level:String, points:Array<{x:Int, y:Int}>):Result<Plan, String> {
    final parent = plan.binding.document.byId(level);
    if (parent == null || parent.kind != "level") return Err("Choose a level");
    final fresh = allocator(plan);
    final id = fresh();
    final rows = [for (i in 0...points.length)
      'corner "Wall ${i+1}" #${fresh()} { x = ${points[i].x}mm y = ${points[i].y}mm }'];
    final existing = plan.levels.find(l -> l.id == level);
    final depth = existing == null || existing.polygons.length == 0 ? 200.0 : existing.polygons[0].parts[1].depth;
    final text = 'polygonRoom "Room" #$id { thickness = ${depth}mm\n' + rows.join("\n") + '\n}';
    return apply(plan, [Insert(parent, text)]);
  }

  internal static function finishText(floor:Null<String>, ceiling:Null<String>, height:Float, skirting:Null<String>,
      board:Float, wall:Null<String>):String {
    var text = floor == null ? "" : " floorFinish = " + quote(floor);
    if (ceiling != null) text += " ceilingAssembly = " + quote(ceiling);
    if (height != 0) text += " ceilingHeight = " + height + "mm";
    if (skirting != null) text += " skirtingAssembly = " + quote(skirting);
    if (wall != null) text += " wallFinish = " + quote(wall);
    if (board != 100) text += " skirtingHeight = " + board + "mm";
    return text;
  }

  static function finishOf(plan:Plan, room:String, sameLevel:Bool = false):String {
    final block = plan.binding.document.byId(room);
    function keep(name:String):Bool {
      if (block == null) return true;
      if (block.field(name) != null) return true;
      if (sameLevel) return false;
      final scope = block.inheritedFrom(name);
      if (scope == null) return false;
      // Preserve defaults scoped to a level when duplicating onto another level.
      final doc = plan.binding.document;
      if (doc.roots.length > 0 && doc.roots[0].defaults.contains(scope)) return false;
      return !doc.files[0].defaultBlocks().contains(scope);
    }
    for (level in plan.binding.value.level) {
      for (s in level.space) {
        if (s.header.id == room) {
          return finishText(keep("floorFinish") ? s.floorFinish : null,
            keep("ceilingAssembly") ? s.ceilingAssembly : null,
            keep("ceilingHeight") ? s.ceilingHeight.amount : 0.0,
            keep("skirtingAssembly") ? s.skirtingAssembly : null,
            keep("skirtingHeight") ? s.skirtingHeight.amount : 100.0,
            keep("wallFinish") ? s.wallFinish : null);
        }
      }
    }
    return "";
  }

  static function spaceText(id:String, label:String, use:String, rect:SpaceRect, finish:String = ""):String
    return 'space ${quote(label)} #$id {\n  use = ${quote(use)}${finish}\n  x = ${rect.x}mm\n  y = ${rect.y}mm\n  width = ${rect.width}mm\n  depth = ${rect.depth}mm\n}';

  static function partText(id:String, label:String, p:FootprintPart):String
    return 'part ${quote(label)} #$id { x = ${p.x}mm y = ${p.y}mm width = ${p.width}mm depth = ${p.depth}mm }';

  public static function stair(plan:Plan, index:Int, spec:StairAuthorSpec):Result<Plan, String> {
    final x = spec.x;
    final y = spec.y;
    final direction = spec.direction;
    final run = spec.run;
    final width = spec.width;
    final risers = spec.risers ?? 0;
    final headroom = spec.headroom ?? 2000;
    final layout = spec.layout ?? "straight";
    final winders = spec.winders ?? 0;
    final stringerWidth = spec.stringerWidth ?? 0;
    final railHeight = spec.railHeight ?? 0;
    final railing = spec.railing;
    if (index < 0 || index + 1 >= plan.levels.length) return Err("Add a storey above before drawing stairs");
    final id = allocator(plan)();
    final base = plan.levels[index].id;
    final top = plan.levels[index + 1].id;
    final options = railing == null ? ""
      : ' railSides = ${quote(railing.railSides)} railMaterial = ${quote(railing.railMaterial)} infill = ${quote(railing.infill)} autoGuard = ${railing.autoGuard} guardHeight = ${railing.guardHeight}mm railThickness = ${railing.railThickness}mm infillSpacing = ${railing.infillSpacing}mm infillThickness = ${railing.infillThickness}mm postSpacing = 900mm';
    final text =
      'stair "Stair $id" #$id { base = "$base" top = "$top" x = ${x}mm y = ${y}mm direction = ${quote(direction)} run = ${run}mm width = ${width}mm layout = ${quote(layout)} winders = $winders balanced = ${winders > 0} stringerWidth = ${stringerWidth}mm railHeight = ${railHeight}mm risers = $risers headroom = ${headroom}mm$options }';
    return apply(plan, [Insert(plan.binding.document.roots[0], text)]);
  }

  public static function stairOption(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "stair") return Err("Select a stair");
    return option(plan, id, name, scalar);
  }

  public static function isDoorTrim(name:String):Bool
    return (switch name {
      case "interiorCasing" | "exteriorCasing" | "casingWidth" | "casingDepth" | "casingFinish" | "threshold"
        | "thresholdThickness" | "thresholdRecess" | "thresholdFinish": true;
      default: false;
    });

  public static function isOpeningDetail(name:String):Bool
    return (switch name {
      case "bracketPitch" | "installationGap" | "steelReinforced" | "shadeProjection" | "panelThickness" | "frameDepth"
        | "framePosition" | "setback" | "lintelHeight" | "lintelBearing" | "sillThickness" | "sillProjection": true;
      default: false;
    });

  public static function openingOption(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    final kind = plan.binding.document.byId(id)?.kind;
    if (kind != null && OpeningTypes.shared(kind, name)) return OpeningTypes.setProperty(plan, id, name, scalar);
    if (name == "mark" && (kind == "door" || kind == "window")) {
      switch scalar {
        case Text(value): return OpeningMarks.customize(plan, id, value);
        default: return Err("Enter a text mark");
      }
    }
    if (isOpeningDetail(name)
      && (kind == "window" || (kind == "door" && name != "sillThickness" && name != "sillProjection"))) {
      return option(plan, id, name, scalar);
    }
    if ((kind == "window" && (name == "mullions" || name == "transoms" || name == "openingMode" || name == "hinge"))
      || (kind == "door" && (name == "handle" || isDoorTrim(name)))
      || ((kind == "window" || kind == "door")
      && (name == "frameFinish" || name == "frameWidth" || name == "operation" || name == "openPercent"))) {
      return option(plan, id, name, scalar);
    }
    return Err("Select a door or window frame setting");
  }

  public static function penetrationOption(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "penetration"
      || (switch name {
        case "bodyMaterial" | "flashingMaterial" | "depth": false;
        default: true;
      })) {
      return Err("Select a penetration setting");
    }
    return option(plan, id, name, value);
  }

  public static function dormerJoin(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "dormer" || (name != "junction" && name != "overhang"))
      return Err("Select a dormer junction or overhang");
    return option(plan, id, name, value);
  }

  public static function dormerMaterial(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "dormer"
      || (switch name {
        case "wallMaterial" | "roofMaterial" | "frameMaterial" | "glassMaterial": false;
        default: true;
      })) {
      return Err("Select a dormer material");
    }
    return option(plan, id, name, value);
  }

  public static function skylightOption(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "skylight"
      || (switch name {
        case "frameWidth" | "frameMaterial" | "glassMaterial": false;
        default: true;
      })) {
      return Err("Select a skylight option");
    }
    return option(plan, id, name, value);
  }

  public static function isRoofTrim(name:String):Bool
    return (switch name {
      case "parapet" | "parapetHeight" | "parapetThickness" | "parapetMaterial" | "parapetOpen" | "fascia"
        | "fasciaDrop" | "fasciaThickness" | "fasciaMaterial" | "soffit" | "soffitThickness" | "soffitMaterial"
        | "rimInset" | "gutter" | "scupperEdge" | "gutterWidth" | "gutterDepth" | "gutterMaterial" | "downpipe"
        | "downpipeSize" | "downpipeInset" | "downpipeGap" | "downpipeMaterial": true;
      default: false;
    });

  public static function roofTrim(plan:Plan, id:String, name:String, scalar:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "roof" || !isRoofTrim(name)) return Err("Select a roof edge setting");
    return option(plan, id, name, scalar);
  }

  public static function cassetteOption(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "roof"
      || (name != "cassettePattern" && name != "cassetteSpacing" && name != "ventGap")) {
      return Err("Select a roof cassette setting");
    }
    return option(plan, id, name, scalar);
  }

  public static final bracingFields:ReadonlyArray<String> = [
    "steelBrace",
    "steelBraceWidth",
    "steelBraceGauge",
    "steelBridgeHeight",
    "steelBlockHeight",
    "steelBlockSpacing"
  ];
  public static final fasteningFields:ReadonlyArray<String> = [
    "steelRivet",
    "steelPitch",
    "steelEndDistance",
    "steelEdgeDistance",
    "steelFlangeSide",
    "steelRowSide"
  ];

  public static function fastening(plan:Plan, id:String, name:String, value:std.expression.Value):Result<Plan, String> {
    if (!fasteningFields.contains(name) && !bracingFields.contains(name)) return Err("Select a wall fastening setting");
    return option(plan, id, name, value);
  }

  public static function isEarthworkOption(name:String):Bool
    return (switch name {
      case "showRunoff" | "drainOutlets" | "drainChannels" | "cutChannels" | "channelWidth" | "channelDepth"
        | "channelBatter" | "earthworkStage" | "excavate" | "clearance" | "gradeSite" | "gradeLevel" | "boundedGrade"
        | "platformX" | "platformY" | "platformRings" | "platformWidth" | "platformDepth" | "slopeX" | "slopeY"
        | "platformEdge" | "platformBatter" | "wallThickness" | "wallBase" | "wallBaseThickness" | "wallToe"
        | "wallHeel" | "pitBatter": true;
      default: false;
    });

  public static function isStripOption(name:String):Bool
    return (switch name {
      case "stripWidth" | "stripDepth" | "stripStepAxis" | "stripStepRun" | "stripStepRise" | "stripEmbedment": true;
      default: false;
    });

  public static function isRaftOption(name:String):Bool
    return (switch name {
      case "raftThickness" | "raftProjection" | "raftEdgeWidth" | "raftEdgeDrop" | "raftExposure": true;
      default: false;
    });

  public static function isPadOption(name:String):Bool
    return (switch name {
      case "pad" | "padWidth" | "padDepth" | "padThickness" | "pedestalHeight": true;
      default: false;
    });

  public static function setBearing(plan:Plan, line:BearingPlan, mode:String):Result<Plan, String> {
    if ((switch mode {
      case "auto" | "yes" | "no": false;
      default: true;
    })) {
      return Err("Choose a bearing mode");
    }
    final level = plan.levels[0];
    final span = line.span;
    if (span != null) {
      if (!level.polygons.exists(room -> room.supports.exists(s -> s.owner.id == span.owner.id && s.peer == span.peer
        && s.owner.bearingSpans == span.owner.bearingSpans))) {
        return Err("Select a current ground floor span");
      }
      if (span.peer != "") {
        final values = span.owner.bearingSpans.split(",").filter(v -> v != "" && !v.startsWith(span.peer + ":"));
        if (mode != "auto") values.push(span.peer + ":" + mode);
        return option(plan, line.id, "bearingSpans", Text(values.join(",")));
      }
    } else {
      final w = level.walls.find(w -> w.id == line.id);
      if (w == null) return Err("Choose a ground floor wall");
      final block = plan.wallBlock(line.id);
      if (block == null) return wallOverride(plan, w, allocator(plan)(), 'bearing = "$mode"');
      return foundationOption(plan, block.id ?? line.id, "bearing", Text(mode));
    }
    return foundationOption(plan, line.id, "bearing", Text(mode));
  }

  public static function foundationOption(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    final kind = plan.binding.document.byId(id)?.kind;
    if ((kind == "terrain" || kind == "platform") && isEarthworkOption(name)) return option(plan, id, name, value);
    if ((kind == "level" && (isRaftOption(name) || isStripOption(name) || name == "padFootings"))
      || (kind == "column" && isPadOption(name))
      || ((kind == "wall" || kind == "partition" || kind == "corner") && name == "bearing")) {
      return option(plan, id, name,
        value);
    }
    return Err("Select a foundation setting");
  }

  public static function steelBase(plan:Plan, id:String, mode:std.expression.Value):Result<Plan, String>
    return option(plan, id, "steelBase", mode);

  public static function isFloorOption(name:String):Bool
    return (switch name {
      case "floorProfile" | "joistAxis" | "joistSpacing" | "latticePattern" | "latticeDepth" | "braceSpacing"
        | "floorFoundation": true;
      default: false;
    });

  public static function floorOption(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "level" || !isFloorOption(name))
      return Err("Select a floor framing setting");
    return option(plan, id, name, scalar);
  }

  public static function ceilingOption(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "ceiling") return Err("Select a ceiling");
    return option(plan, id, name, value);
  }

  /**
   * Sets one scalar property of the block `id`. An authored literal is replaced, an omitted schema default is added to
   * the block, and a formula is refused, because a literal must not shadow it.
   */
  public static function setProperty(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err("Select the object again");
    if ((try Plan.schema()).rule(block.kind)?.fields?.get(name) == null)
      return Err('A ${block.kind} has no property $name');
    return option(plan, id, name, scalar);
  }

  internal static function option(plan:Plan, id:String, name:String,
      scalar:std.expression.Value):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err("Missing block");
    final field = block.field(name);
    if (field != null) {
      switch field.expression {
        case Text(_), Reference(_), Boolean(_), Nil, Decimal(_, _), Negative(Decimal(_, _)):
        default: return Err("Edit the formula in Source");
      }
    }
    if (scalar.match(Text("")) && Plan.refers(block.kind, name)) {
      final hasDefault = plan.binding.fieldProvenance(block, name) != null;
      final next = try Plan.setText(plan.binding.document, block, name, "", hasDefault);
      return next == plan.binding.document ? Ok(plan) : plan.edited(try plan.binding.rebind(next));
    }
    if (field != null) {
      return plan.edited(try plan.binding.edit([{field: field, value: scalar}]));
    }
    final value = switch scalar {
      case Text(text): quote(text);
      case Boolean(b): '${b}';
      case Number(n, unit): '${n}' + (unit == "length" ? "mm" : "");
      default: return Err("Unsupported option value");
    };
    return insertField(plan, block, name, value);
  }

  /**
   * Adds `name = value` after the last authored field, or after the opening brace of a block without any. Document
   * offsets count bytes, not characters.
   */
  static function insertField(plan:Plan, block:std.document.Block, name:String, value:String):Result<Plan, String> {
    if (block.file != plan.binding.document.files[0]) {
      final doc = switch plan.binding.document.setField(block, name, value) {
        case Ok(next): next;
        case Err(problem): return Err(problem.describe(plan.binding.document.source));
      };
      return plan.edited(try plan.binding.rebind(doc));
    }
    final bytes = std.bytes.Bytes.ofString(plan.binding.document.source);
    final count = block.fields.length;
    final at = count > 0 ? block.fields[count - 1].end : bodyStart(bytes, block.start);
    final nextSource = bytes.getString(0, at) + ' $name = $value' + bytes.getString(at, bytes.length - at);
    return plan.resolveBinding(try plan.binding.rebindSource(nextSource), plan.idHighWater);
  }

  /** The offset after the opening brace of the block at `start`. A brace inside a quoted label does not count. */
  static function bodyStart(bytes:std.bytes.Bytes, start:Int):Int {
    var at = start;
    var quoted = false;
    while (at < bytes.length) {
      final c = bytes.get(at++);
      if (c == '"'.code) quoted = !quoted;
      else if (quoted && c == "\\".code) at++;
      else if (!quoted && c == "{".code) return at;
    }
    return at;
  }

  public static function beam(plan:Plan, level:String, start:String, end:String, width:Int,
      depth:Int):Result<Plan, String> {
    final id = allocator(plan)();
    final text =
      'beam "Beam $id" #$id { level = ${quote(level)} start = ${quote(start)} end = ${quote(end)} width = ${width}mm depth = ${depth}mm }';
    return apply(plan, [Insert(plan.binding.document.roots[0], text)]);
  }

  public static function column(plan:Plan, base:String, top:String, x:Int, y:Int, width:Int,
      depth:Int):Result<Plan, String> {
    final id = allocator(plan)();
    final text =
      'column "Column $id" #$id { base = ${quote(base)} top = ${quote(top)} x = ${x}mm y = ${y}mm width = ${width}mm depth = ${depth}mm }';
    return apply(plan, [Insert(plan.binding.document.roots[0], text)]);
  }

  public static function extend(plan:Plan, roomId:String, x:Int, y:Int, width:Int, depth:Int):Result<Plan, String> {
    final parent = plan.binding.document.byId(roomId);
    if (parent == null || parent.kind != "space") return Err("Select a room to extend");
    final id = allocator(plan)();
    final text = partText(id, "Extension", FootprintPart(id, x, y, width, depth));
    return apply(plan, [Insert(parent, text)]);
  }

  public static function room(plan:Plan, levelId:String, x:Int, y:Int, width:Int, depth:Int,
      ?options:RoomAuthorOptions):Result<Plan, String> {
    final label = options?.label;
    final use = options?.use ?? "room";
    final parent = plan.binding.document.byId(levelId);
    if (parent == null || parent.kind != "level") return Err("Select a storey");
    final id = allocator(plan)();
    final level = plan.levels.find(l -> l.id == levelId);
    if (level == null) return Err("Missing storey");
    final text = spaceText(id, label ?? RoomNames(level).next(), use, {x: x, y: y, width: width, depth: depth});
    return apply(plan, [Insert(parent, text)]);
  }

  internal static function roomText(id:String, label:String, use:String, x:Int, y:Int, finish:String = ""):String
    return 'room ${quote(label)} #$id { use = ${quote(use)}${finish} x = ${x}mm y = ${y}mm }';

  public static function promote(plan:Plan, levelId:String, x:Int, y:Int, label:String,
      use:String = "room"):Result<Plan, String> {
    final parent = plan.binding.document.byId(levelId);
    if (parent == null || parent.kind != "level") return Err("Select a storey");
    if (label.trim() == "") return Err("Enter a room name");
    return apply(plan, [Insert(parent, roomText(allocator(plan)(), label.trim(), use, x, y))]);
  }

  internal static function wallText(id:String, label:String, x:Int, y:Int, ex:Int, ey:Int, assembly:String):String
    return 'partition ${quote(label)} #$id {\n  startX = ${x}mm startY = ${y}mm\n  endX = ${ex}mm endY = ${ey}mm\n  assembly = ${quote(assembly)}';

  /** Draw a wall and reconcile any named rooms it divides. */
  public static function wall(plan:Plan, levelId:String, segment:WallSegment,
      assembly:String, ?label:String):Result<Plan, String> {
    final parent = plan.binding.document.byId(levelId);
    if (parent == null || parent.kind != "level") return Err("Select a storey");
    final id = allocator(plan)();
    final text = wallText(id, label ?? ("Wall " + id), segment.x, segment.y, segment.ex, segment.ey, assembly);
    return PlanTransaction.restructure(plan, levelId, try plan.binding.restructure([Insert(parent, text + "\n}")]));
  }

  /** Split an explicit rectangle or span a named enclosure with an independent divider. */
  public static function partition(plan:Plan, id:String, vertical:Bool, at:Int, ?through:Int):Result<Plan, String> {
    for (level in plan.levels) {
      for (s in level.spaces) {
        if (s.id == id) {
          if (plan.followsWalls(id)) {
            final part = s.labelPart;
            final origin = through
              ?? (if (vertical) part.y + (part.depth / 2).toInt() else part.x + (part.width / 2).toInt());
            final span = PlanDrawing.divider(level, vertical, at, origin);
            if (span == null || !s.parts.exists(p -> p.contains(vertical ? at : origin, vertical ? origin : at)))
              return Err("Start inside the room");
            final assembly = plan.binding.value.partition;
            if (assembly == null) return Err("Set a partition assembly or draw a wall");
            final next = try wall(plan, level.id, {
              x: vertical ? at : span.low,
              y: vertical ? span.low : at,
              ex: vertical ? at : span.high,
              ey: vertical ? span.high : at
            }, assembly);
            final updated = next.levels.find(l -> l.id == level.id);
            if (updated == null || updated.spaces.length <= level.spaces.length)
              return Err("Partition must divide the room");
            return Ok(next);
          }
          if (s.parts.length > 1) return Err("Partition requires a rectangular room");
          final name = vertical ? "width" : "depth";
          final low = vertical ? s.x : s.y;
          final high = vertical ? s.east() : s.north();
          if (at <= low || at >= high) return Err("Partition must cross the room interior");
          final field = plan.binding.document.byId(id)?.field(name);
          if (field == null) return Err("Missing room dimension");
          final binding = try plan.binding.edit([{field: field, value: Number(at - low, "length")}]);
          final parent = binding.document.byId(level.id);
          if (parent == null) return Err("Missing storey");
          final key = allocator(plan)();
          final text = spaceText(key, RoomNames(level).next(), s.use, {
            x: vertical ? at : s.x,
            y: vertical ? s.y : at,
            width: vertical ? high - at : s.width,
            depth: vertical ? s.depth : high - at
          }, finishOf(plan, s.id, true));
          final next = try plan.resolveBinding(try binding.restructure([Insert(parent, text)]), plan.idHighWater);
          return preserveOutline(plan, next);
        }
      }
    }
    return Err("Select a room to split");
  }

  static function preserveOutline(plan:Plan, candidate:Plan):Result<Plan, String> {
    for (l in plan.levels) {
      final next = candidate.levels.find(s -> s.id == l.id);
      if (next == null || !Topology.sameFootprint(l.boundaries, next.boundaries))
        return Err("This edit would move a dependent room outside the footprint");
    }
    return Ok(candidate);
  }

  public static function merge(plan:Plan, id:String):Result<Plan, String> {
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == id && w.independent()) {
          if (w.openings.length > 0) return Err("Remove openings on the partition first");
          final candidate = try remove(plan, id);
          final updated = candidate.levels.find(l -> l.id == level.id);
          if (updated == null || updated.spaces.length >= level.spaces.length)
            return Err("Select a divider between named rooms");
          return Ok(candidate);
        }
      }
    }
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == id && w.neighbor != "") {
          final a = level.spaces.find(s -> s.id == w.owner);
          final b = level.spaces.find(s -> s.id == w.neighbor);
          if (a == null || b == null) return Err("Missing adjacent room");
          if (b.furniture.length > 0 || (a.furniture.length > 0 && (b.x < a.x || b.y < a.y)))
            return Err("Move furniture before merging these rooms");
          final rectangle = a.parts.length == 1 && b.parts.length == 1
            && (w.vertical ? a.y == b.y && a.depth == b.depth : a.x == b.x && a.width == b.width);
          if (w.openings.length > 0) return Err("Remove openings on the partition first");
          final removed = plan.binding.document.byId(b.id);
          if (removed == null) return Err("Missing room");
          final changes:Array<StructureEdit> = [Delete(removed)];
          final explicit = plan.wallBlock(w.id);
          if (explicit != null) changes.push(Delete(explicit));
          if (!rectangle) {
            final parent = plan.binding.document.byId(a.id);
            if (parent == null) return Err("Missing room");
            final fresh = allocator(plan);
            for (part in b.parts) {
              final source = plan.binding.document.byId(part.id);
              if (source == null) return Err("Missing footprint part");
              for (field in source.fields) {
                switch field.expression {
                  case Decimal(_, _), Negative(Decimal(_, _)), Text(_), Reference(_), Nil:
                  default: return Err("Merge would discard an expression in #" + part.id);
                }
              }
              changes.push(Insert(parent, partText(fresh(), source.labels[0], part)));
            }
            return preserveOutline(plan, try apply(plan, changes));
          }
          final binding = try plan.binding.restructure(changes);
          final field = binding.document.byId(a.id)?.field(w.vertical ? "width" : "depth");
          if (field == null) return Err("Missing room dimension");
          final size = w.vertical ? a.width * 1.0 + b.width : a.depth * 1.0 + b.depth;
          final next = try plan.resolveBinding(try binding.edit([{field: field, value: Number(size, "length")}]),
            plan.idHighWater);
          return preserveOutline(plan, next);
        }
      }
    }
    return Err("Select an interior wall to merge rooms");
  }

  /** Move the start jamb and change the width in one edit so the far jamb stays fixed. */
  public static function resizeOpeningStart(plan:Plan, cut:materia.bim.core.Opening, delta:Float):Result<Plan, String> {
    final block = plan.binding.document.byId(cut.id);
    final along = block?.field("along");
    final width = block?.field("width");
    if (along == null || width == null) return Err("Missing opening dimensions");
    final next = try plan.binding.edit([
      {field: along, value: Number(cut.along + delta, "length")},
      {field: width, value: Number(cut.width - delta, "length")}
    ]);
    return plan.edited(next);
  }

  public static function flipDoor(plan:Plan, id:String, hinge:Bool):Result<Plan, String> {
    final door = plan.door(id);
    final block = plan.binding.document.byId(id);
    if (door == null || block == null) return Err("Select a door");
    final name = hinge ? "hinge" : "swing";
    final value = if (hinge)(if (door.hinge == "start") "end" else "start") else if (door.swing == "in") "out"
      else "in";
    final field = block.field(name);
    if (field != null) return plan.edited(try plan.binding.edit([{field: field, value: Text(value)}]));
    return insertField(plan, block, name, quote(value));
  }

  static function wallOverride(plan:Plan, w:materia.bim.core.Wall, id:String, content:String):Result<Plan, String>
    return apply(plan, [Insert(plan.binding.document.roots[0], overrideText(w, id, content))]);

  static function overrideText(w:materia.bim.core.Wall, id:String, content:String):String {
    final other = w.neighbor == "" ? "" : ' neighbor = "${w.neighbor}"';
    final wall =
      'wall ${quote(w.label)} #${id} {\n  owner = "${w.owner}" face = "${w.face}"$other span = "${WallIdentity.selector(w)}"\n  $content\n}';
    return wall;
  }

  public static function fitSteelToRoof(plan:Plan, wall:materia.bim.core.Wall, enabled:Bool):Result<Plan, String> {
    final block = plan.wallBlock(wall.id);
    if (block == null) return wallOverride(plan, wall, allocator(plan)(), 'steelRoofHead = $enabled');
    final field = block.field("steelRoofHead");
    if (field != null) {
      switch field.expression {
        case Boolean(_):
        default: return Err("Edit the roof fitting expression in Source");
      }
      return plan.edited(try plan.binding.edit([{field: field, value: Boolean(enabled)}]));
    }
    return insertField(plan, block, "steelRoofHead", '$enabled');
  }

  /** Move the start jamb and change the width in one edit so the far jamb stays fixed. */
  public static function opening(plan:Plan, wallId:String, kind:String, along:Int, width:Int, height:Int,
      sill:Int = 0):Result<Plan, String> {
    if (kind != "door" && kind != "window") return Err("Choose door or window");
    return insertOpenings(plan, wallId, OpeningSpec(kind, "", "Individual", width, height, sill), along, 1);
  }

  public static function openingArray(plan:Plan, wallId:String, spec:OpeningSpec, count:Int):Result<Plan, String> {
    if (count < 2) return Err("An opening array needs at least two members");
    _ = try spec.check(plan);
    return insertOpenings(plan, wallId, spec, 0, count);
  }

  internal static function insertOpenings(plan:Plan, wallId:String, spec:OpeningSpec, along:Int,
      count:Int):Result<Plan, String> {
    for (level in plan.levels) {
      for (room in level.polygons) {
        for (part in room.parts) {
          if (part.id == wallId
            && !part.floor) {
            if (count != 1) return Err("Place one opening at a time on polygon walls");
            final block = plan.binding.document.byId(part.start.id);
            if (block == null) return Err("Missing corner");
            final fields = if (spec.typeId == "") 'width = ${spec.width}mm height = ${spec.height}mm'
              + (if (spec.kind == "window") ' sill = ${spec.sill}mm' else "") else "type = " + quote(spec.typeId);
            final id = allocator(plan)();
            final label = spec.kind == "door" ? "Door" : "Window";
            return apply(plan, [Insert(block, '${spec.kind} "$label" #$id { along = ${along}mm $fields }')]);
          }
        }
      }
    }
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == wallId) {
          final offsets = count == 1 ? [along] : try OpeningArray.preview(level, wall, spec, count);
          final fresh = allocator(plan);
          final label = spec.kind == "door" ? "Door" : "Window";
          final fields = if (spec.typeId == "") 'width = ${spec.width}mm height = ${spec.height}mm'
            + (if (spec.kind == "window") ' sill = ${spec.sill}mm' else "") else "type = " + quote(spec.typeId);
          final ids = [for (_ in offsets) fresh()];
          final edits:Array<StructureEdit> = [];
          if (count > 1) {
            final parent = plan.binding.document.byId(level.id);
            if (parent == null) return Err("Missing storey");
            edits.push(Insert(parent, OpeningArray.text(fresh(), ids)));
          }
          final host = plan.wallBlock(wallId);
          final cuts = [for (i in 0...count) '${spec.kind} "$label" #${ids[i]} { along = ${offsets[i]}mm $fields }'];
          if (host == null) {
            edits.push(Insert(plan.binding.document.roots[0],
              overrideText(wall, fresh(), cuts.join("\n  "))));
          }
          else {
            for (cut in cuts) edits.push(Insert(host, cut));
          }
          return apply(plan, edits);
        }
      }
    }
    return Err("Select a wall");
  }

  public static function deck(plan:Plan, wallId:String, kind:String, centre:Float):Result<Plan, String> {
    if (kind != "balcony" && kind != "terrace") return Err("Choose balcony or terrace");
    for (level in plan.levels) {
      for (wall in level.walls) {
        if (wall.id == wallId && !wall.independent()
          && wall.neighbor == "") {
          final balcony = kind == "balcony";
          final width = Math.min(wall.length, balcony ? 3200 : 4500);
          final along = Math.round(Math.max(0, Math.min(wall.length - width, centre - width / 2)));
          final fresh = allocator(plan);
          final name = balcony ? "Balcony" : "Terrace";
          final text =
            'deck "$name" #${fresh()} { kind = "$kind" along = ${along}mm width = ${width}mm depth = ${balcony ? 1500 : 2500}mm }';
          final host = plan.wallBlock(wall.id);
          if (host == null) return wallOverride(plan, wall, fresh(), text);
          return apply(plan, [Insert(host, text)]);
        }
      }
    }
    return Err("Choose a straight exterior room wall");
  }

  public static function deckOption(plan:Plan, id:String, name:String,
      value:std.expression.Value):Result<Plan, String> {
    if (plan.binding.document.byId(id)?.kind != "deck") return Err("Select a balcony or terrace");
    return option(plan, id, name, value);
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null) return Err("Select a room, column, beam, independent wall, opening or storey");
    final changes:Array<StructureEdit> = [Delete(block)];
    if (block.kind == "partition" || block.kind == "space") {
      for (input in plan.binding.value.level) {
        final level = plan.levels.find(l -> l.id == input.header.id);
        if (level == null) continue;
        for (item in input.dimension) {
          if (level.walls.exists(w -> w.id == item.target && (w.id == id || w.owner == id || w.neighbor == id))) {
            final pin = plan.binding.document.byId(try Plan.identity(item.header));
            if (pin != null) changes.push(Delete(pin));
          }
        }
      }
    }
    final rooms:Array<String> = [];
    switch block.kind {
      case "space": rooms.push(id);
      case "level":
        if (plan.levels.length == 1) return Err("Keep at least one storey");
        for (c in block.children) {
          if (c.id != null) rooms.push(c.id);
        }
      case "partition":
        for (level in plan.levels) {
          if (level.walls.exists(w -> w.id == id)) {
            return OpeningMarks.preserve(plan,
              try PlanTransaction.restructure(plan, level.id, try plan.binding.restructure(changes)));
          }
        }
        return Err("Missing wall");
      case "deck", "door", "window", "part", "furniture", "room", "column", "beam", "stair", "polygonRoom", "corner",
        "servicePoint", "serviceBox", "component", "use":
      default: return Err("Select a room, column, beam, independent wall, opening or storey");
    }
    for (w in plan.binding.value.wall) {
      if (rooms.contains(w.owner) || rooms.contains(w.neighbor ?? "")) {
        final key = try Plan.identity(w.header);
        final wall = plan.binding.document.byId(key);
        if (wall != null) changes.push(Delete(wall));
      }
    }
    return apply(plan, changes);
  }

  /** Copy resolved dimensions into an independent storey, including explicit wall overrides. */
  public static function storey(plan:Plan, sourceId:String, duplicate:Bool):Result<Plan, String> {
    final source = plan.levels.find(l -> l.id == sourceId);
    if (source == null) return Err("Select a storey");
    final top = plan.levels[plan.levels.length - 1];
    final elevation = top.elevation + top.height;
    final fresh = allocator(plan);
    final root = plan.binding.document.roots[0];
    final key = fresh();
    final label = "Level " + (plan.levels.length + 1);
    final spec = plan.binding.value.level.find(l -> l.header.id == sourceId);
    if (spec == null) return Err("Missing level data");
    final floor = if (spec.floorProfile != "")
      'floorProfile = "${spec.floorProfile}"\n  joistSpacing = ${(try Plan.mm(spec.joistSpacing, "joistSpacing"))}mm'
      + '\n  latticePattern = "${spec.latticePattern}" latticeDepth = ${(try Plan.mm(spec.latticeDepth, "latticeDepth"))}mm'
      + ' braceSpacing = ${(try Plan.mm(spec.braceSpacing, "braceSpacing"))}mm' else if (spec.slabAssembly == null)
      "slab = " + (try Plan.mm(spec.slab, "slab")) + "mm" else 'slabAssembly = "${spec.slabAssembly}"';
    var text = 'level "$label" #$key {\n  elevation = ${elevation}mm\n  height = ${source.height}mm\n  $floor';
    final ids:Map<String, String> = [];
    function copiedId(old:String):String {
      final id = fresh();
      ids.set(old, id);
      return id;
    }
    function copyOpenings(doors:Array<materia.arch.BuildingOpeningInput.DoorInput>,
        windows:Array<materia.arch.BuildingOpeningInput.WindowInput>):Result<String, String> {
      var copy = "";
      for (d in doors) {
        final properties = try OpeningTypes.copyProperties(plan, d.header.id ?? "");
        final facePart = d.face == "" ? "" : 'face = "${d.face}" ';
        final posPart = d.fromEnd != null ? 'fromEnd = ${d.fromEnd.amount}mm'
          : 'along = ${d.along?.amount ?? 0.0}mm';
        copy +=
          '\n  door ${quote(d.header.labels[0])} #${copiedId(d.header.id ?? "")} { $facePart$posPart $properties hinge = "${d.hinge}" swing = "${d.swing}" bracketPitch = ${d.bracketPitch.amount}mm installationGap = ${d.installationGap.amount}mm fitted = "${d.fitted}" steelReinforced = ${d.steelReinforced} openPercent = ${d.openPercent} }';
      }
      for (o in windows) {
        final properties = try OpeningTypes.copyProperties(plan, o.header.id ?? "");
        final facePart = o.face == "" ? "" : 'face = "${o.face}" ';
        final posPart = o.fromEnd != null ? 'fromEnd = ${o.fromEnd.amount}mm'
          : 'along = ${o.along?.amount ?? 0.0}mm';
        copy +=
          '\n  window ${quote(o.header.labels[0])} #${copiedId(o.header.id ?? "")} { $facePart$posPart $properties hinge = "${o.hinge}" openingMode = "${o.openingMode}" bracketPitch = ${o.bracketPitch.amount}mm installationGap = ${o.installationGap.amount}mm fitted = "${o.fitted}" steelReinforced = ${o.steelReinforced} openPercent = ${o.openPercent} }';
      }
      return Ok(copy);
    }
    if (duplicate) {
      for (r in spec.room) {
        final id = fresh();
        ids.set(try Plan.identity(r.header), id);
        text += "\n  " + roomText(id, r.header.labels[0], r.use, try Plan.mm(r.x, key), try Plan.mm(r.y, key),
          finishText(r.floorFinish, r.ceilingAssembly, r.ceilingHeight.amount, r.skirtingAssembly,
          r.skirtingHeight.amount, r.wallFinish));
      }
    }
    if (duplicate) {
      for (s in source.spaces) {
        if (!plan.followsWalls(s.id)) {
          final id = fresh();
          ids.set(s.id, id);
          final primary = s.parts[0];
          var room = spaceText(id, s.label, s.use,
            {x: primary.x, y: primary.y, width: primary.width, depth: primary.depth}, finishOf(plan, s.id));
          final sInput = spec.space.find(item -> item.header.id == s.id);
          if (s.parts.length > 1 || s.furniture.length > 0
            || (sInput != null && (sInput.door.length > 0 || sInput.window.length > 0))) {
            room = room.slice(room.startIndex(), room.indexBefore(room.endIndex()));
            for (i in 1...s.parts.length) {
              final part = s.parts[i];
              final partId = fresh();
              ids.set(part.id, partId);
              final block = plan.binding.document.byId(part.id);
              if (block == null) return Err("Missing footprint part");
              room += "  " + partText(partId, block.labels[0], part) + "\n";
            }
            for (item in s.furniture) {
              final b = item.bounds;
              final role = item.role == "" ? "" : ' role = ${quote(item.role)}';
              room +=
                '  furniture ${quote(item.label)} #${fresh()} { x = ${b.x-primary.x}mm y = ${b.y-primary.y}mm width = ${b.width}mm depth = ${b.depth}mm$role }\n';
            }
            if (sInput != null && (sInput.door.length > 0 || sInput.window.length > 0)) {
              final spaceOpenings = try copyOpenings(sInput.door, sInput.window);
              room += (spaceOpenings.isEmpty()
                ? "" : spaceOpenings.slice(spaceOpenings.indexAfter(spaceOpenings.startIndex())))
                + "\n";
            }
            room += "}";
          }
          text += "\n  " + room.replace("\n", "\n  ");
        }
      }
    }
    if (duplicate) {
      for (lock in spec.lock) {
        if (lock.target == "") {
          final owner = ids.get(lock.room ?? "");
          if (owner == null) return Err("Missing locked room");
          text += "\n  " + DimensionLock.text(fresh(), owner, lock.header.labels[0], lock.length.amount);
        }
      }
    }
    if (duplicate) {
      for (room in spec.polygonRoom) {
        for (c in room.corner) _ = copiedId(try Plan.identity(c.header));
      }
    }
    function spanText(value:String):String {
      if (value == "") return "";
      final entries = [for (v in value.split(",")) {
        final pair = v.split(":");
        (ids.get(pair[0]) ?? pair[0]) + ":" + pair[1];
      }];
      return " bearingSpans = " + quote(entries.join(","));
    }
    if (duplicate) {
      for (room in spec.polygonRoom) {
        text +=
          '\n  polygonRoom ${quote(room.header.labels[0])} #${fresh()} { thickness = ${room.thickness.amount}mm${finishText(room.floorFinish,room.ceilingAssembly,room.ceilingHeight.amount,room.skirtingAssembly,room.skirtingHeight.amount, room.wallFinish)}';
        for (c in room.corner) {
          final openings = try copyOpenings(c.door, c.window);
          text +=
            '\n    corner ${quote(c.header.labels[0])} #${ids.get(c.header.id ?? "")} { x = ${c.x.amount}mm y = ${c.y.amount}mm${c.lengthLock.amount == 0 ? "" : " lengthLock = "+c.lengthLock.amount+"mm"}${c.angleLock == 0 ? "" : " angleLock = "+c.angleLock}${c.bearing == "auto" ? "" : ' bearing = "${c.bearing}"'}${spanText(c.bearingSpans)}$openings }';
        }
        text += "\n  }";
      }
    }
    if (duplicate) {
      for (p in spec.partition) {
        final wallId = copiedId(p.header.id ?? "");
        final openings = try copyOpenings(p.door, p.window);
        final wall = wallText(wallId, p.header.labels[0], try Plan.mm(p.startX, key),
          try Plan.mm(p.startY, key),
          try Plan.mm(p.endX, key), try Plan.mm(p.endY, key),
          p.assembly) + (p.bearing == "auto" ? "" : ' bearing = "${p.bearing}"') + openings + "\n}";
        text += "\n  " + wall.replace("\n", "\n  ");
      }
    }
    final changes:Array<StructureEdit> = [];
    for (w in plan.binding.value.wall) {
      if (ids.exists(w.owner)) {
        final name = quote(w.header.labels[0]);
        var copy = 'wall $name #${copiedId(w.header.id ?? "")} {\n  owner = "${ids.get(w.owner)}" face = "${w.face}"';
        final neighbor = w.neighbor;
        if (neighbor != null) copy += ' neighbor = "${ids.get(neighbor)}"';
        if (w.span != "") copy += ' span = "${WallIdentity.remap(w.span, ids)}"';
        if (w.bearing != "auto") copy += ' bearing = "${w.bearing}"';
        if (w.open) copy += " open = true";
        if (w.assembly != null) copy += ' assembly = "${w.assembly}"';
        copy += try copyOpenings(w.door, w.window);
        for (d in w.deck) {
          copy += '\n  deck ${quote(d.header.labels[0])} #${fresh()} { kind = ${quote(d.kind)}'
            + ' along = ${d.along.amount}mm width = ${d.width.amount}mm depth = ${d.depth.amount}mm'
            + ' wallGap = ${d.wallGap.amount}mm outwardFall = ${d.outwardFall.amount}mm jointWidth = ${d.jointWidth.amount}mm'
            + ' thickness = ${d.thickness.amount}mm drop = ${d.drop.amount}mm${d.surface == null ? "" : ' surface = "${d.surface}"'}'
            + ' guard = ${quote(d.guard)} guardHeight = ${d.guardHeight.amount}mm guardThickness = ${d.guardThickness.amount}mm postSpacing = ${d.postSpacing.amount}mm }';
        }
        changes.push(Insert(root, copy + "\n}"));
      }
    }
    if (duplicate) {
      for (link in spec.wallDistance) {
        final target = ids.get(link.target);
        final driver = ids.get(link.driver);
        if (target == null || driver == null) return Err("Missing wall dimension reference");
        text += "\n  " + WallDistance.text(fresh(), target, driver, link.header.labels[0], link.offset.amount);
      }
    }
    if (duplicate) {
      for (link in spec.openingAlign) {
        final copy = ids.get(link.target);
        if (copy == null) return Err("Missing aligned opening");
        text += "\n  " + OpeningAlignment.text(fresh(), copy, ids.get(link.driver) ?? link.driver,
          link.header.labels[0],
          link.driverSide, link.offset.amount);
      }
    }
    if (duplicate) {
      for (group in spec.openingArray) {
        final members:Array<String> = [];
        for (id in group.members) {
          final copy = ids.get(id);
          if (copy == null) return Err("Missing array member");
          members.push(copy);
        }
        text += "\n  " + OpeningArray.text(fresh(), members);
      }
    }
    if (duplicate) {
      for (lock in spec.lock) {
        if (lock.target != "") {
          final target = ids.get(lock.target) ?? WallIdentity.remap(lock.target, ids);
          text += "\n  " + DimensionLock.featureText(fresh(), target, lock.header.labels[0], lock.length.amount);
        }
      }
    }
    final levelEdit:Array<StructureEdit> = [Insert(root, text + "\n}")];
    return apply(plan, levelEdit.concat(changes));
  }
}
