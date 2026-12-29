package materia.arch;

import materia.arch.FramingExtension.FramingDefaults;
import std.document.Block;
import std.document.StructureEdit;
import std.expression.Value;
import std.json.Json;

/** Assembly and layer IDs survive renames and reordering. Resolve the whole
    building before publishing a change to any of the shared users. */
class AssemblyEdit {
  static function quote(s:String):String return Json.print(Text(s));

  public static function slabLevel(plan:Plan, target:String):String {
    for (level in plan.levels) {
      if (level.slabs.exists(p -> p.id == target)
        || level.polygons.exists(r -> r.id == target)) {
        return level.id;
      }
    }
    return "";
  }

  public static function current(plan:Plan, target:String):String {
    for (level in plan.levels) {
      for (room in level.polygons) {
        if (room.id == target) return room.parts[0].assembly?.id ?? "";
      }
    }
    for (level in plan.levels) {
      for (panel in level.slabs) {
        if (panel.id == target) return panel.assembly?.id ?? "";
      }
    }
    for (r in plan.building.roofs) {
      if (r.spec.id == target) {
        return r.spec.cassetteCover?.id ?? r.spec.assembly?.id
          ?? "";
      }
    }
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == target) return w.assembly.id;
      }
    }
    return "";
  }

  public static function users(plan:Plan, id:String):Int {
    var count = 0;
    for (level in plan.binding.value.level) {
      if (level.slabAssembly == id) count++;
      if (level.raftEdgeAssembly == id) count++;
      for (room in level.space) {
        if (room.wallFinish == id) count++;
        if (room.floorFinish == id) count++;
        if (room.ceilingAssembly == id) count++;
        if (room.skirtingAssembly == id) count++;
      }
      for (room in level.room) {
        if (room.wallFinish == id) count++;
        if (room.floorFinish == id) count++;
        if (room.ceilingAssembly == id) count++;
        if (room.skirtingAssembly == id) count++;
      }
      for (room in level.polygonRoom) {
        if (room.wallFinish == id) count++;
        if (room.floorFinish == id) count++;
        if (room.ceilingAssembly == id) count++;
        if (room.skirtingAssembly == id) count++;
      }
    }
    for (w in plan.binding.value.wall) {
      for (deck in w.deck) {
        if (deck.surface == id) count++;
      }
    }
    for (r in plan.binding.value.roof) {
      if (r.rimAssembly == id) count++;
    }
    for (r in plan.building.roofs) {
      if (r.spec.assembly?.id == id || r.spec.cassetteCover?.id == id) count++;
    }
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.assembly.id == id) count++;
      }
    }
    return count;
  }

  static function assembly(plan:Plan, id:String):Result<Block, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "assembly") return Err("Choose an assembly");
    if (block.children.length == 0) return Err("This assembly has no editable layers");
    return Ok(block);
  }

  /** Expand a stock wall in one transaction so shared wall links stay intact. */
  public static function customize(plan:Plan, id:String, ?framing:FramingExtension):Result<Plan, String> {
    final a = plan.binding.value.assembly.find(item -> item.header.id == id);
    final field = plan.binding.document.byId(id)?.field("steelAssembly");
    if (a == null || field == null) return Err("Choose a steel preset");
    switch field.expression {
      case Text(_):
      default: return Err("Edit the assembly formula in HXON");
    }
    final ext = framing ?? plan.framing;
    if (ext == null) return Err("Steel assembly customization requires a structural framing extension");
    final stock = try ext.resolveSteelAssembly(id, a.header.labels[0], a.steelAssembly, a.steelCore.amount);
    final binding = try plan.binding.edit([{field: field, value: Text(FramingDefaults.CUSTOM_STEEL_ASSEMBLY)}]);
    final parent = binding.document.byId(id);
    if (parent == null) return Err("Missing assembly");
    final fresh = Authoring.allocator(plan);
    final target:Block = parent;
    final changes:Array<StructureEdit> = [];
    function append(part:materia.bim.core.Layer):Result<Void, String> {
      final text = try layer(fresh(), part.material, part.thickness, part.face);
      changes.push(Insert(target, text));
      return Ok();
    }
    for (part in stock.layers) {
      if (part.face != "") try append(part);
    }
    if (stock.cavity != null) try append(stock.cavity);
    if (stock.openingLiner != null) try append(stock.openingLiner);
    return Plan.resolve(try binding.restructure(changes), plan.idHighWater, ext);
  }

  static function layer(id:String, material:String, mm:Float, face:String = ""):Result<String, String> {
    if (material.trim() == "" || mm <= 0) return Err("Enter a material and a positive thickness in mm");
    if (!mm.isFinite()) return Err("Invalid thickness");
    final role = face == "" ? "" : ' face = ${quote(face)}';
    return Ok('layer ${quote(material.trim())} #$id { thickness = ${mm}mm$role }');
  }

  public static function create(plan:Plan, name:String, material:String, mm:Int):Result<Plan, String> {
    if (name.trim() == "") return Err("Enter an assembly name");
    final fresh = Authoring.allocator(plan);
    final id = fresh();
    final first = try layer(fresh(), material, mm);
    final text = 'assembly ${quote(name.trim())} #$id {\n  $first\n}';
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]));
  }

  public static function rename(plan:Plan, id:String, name:String):Result<Plan, String> {
    final block = try assembly(plan, id);
    if (name.trim() == "") return Err("Enter an assembly name");
    return plan.resolveBinding(try plan.binding.restructure([Rename(block, 0, name.trim())]));
  }

  public static function add(plan:Plan, id:String, material:String, mm:Float, face:String = ""):Result<Plan, String> {
    final block = try assembly(plan, id);
    final text = try layer(Authoring.allocator(plan)(), material, mm, face);
    return plan.resolveBinding(try plan.binding.restructure([Insert(block, text)]));
  }

  public static function edit(plan:Plan, id:String, material:String, mm:Float, face:String = ""):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "layer") return Err("Choose a layer");
    final field = block.field("thickness");
    if (field == null || material.trim() == "" || !mm.isFinite()
      || mm <= 0) {
      return Err("Enter a material and a positive thickness in mm");
    }
    var binding = plan.binding;
    final value = binding.model.resolve("layer.id_" + id + ".thickness");
    switch value {
      case Err(_): return Err("Cannot resolve layer thickness");
      case Ok(Number(n, _)) if (n == mm):
      default:
        switch field.expression {
          case Decimal(_, _): binding = try binding.edit([{field: field, value: Number(mm, "length")}]);
          default: return Err("Edit the thickness expression in HXON");
        }
    }
    if (face != "") {
      final role = binding.document.byId(id)?.field("face");
      if (role == null) return Err("Missing layer face");
      switch role.expression {
        case Text(currentFace) if (currentFace == face):
        case Text(_): binding = try binding.edit([{field: role, value: Text(face)}]);
        default: return Err("Edit the face formula in HXON");
      }
    }
    if (block.labels[0] != material.trim()) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing layer");
      binding = try binding.restructure([Rename(target, 0, material.trim())]);
    }
    return plan.resolveBinding(binding);
  }

  public static function move(plan:Plan, id:String, child:String, step:Int):Result<Plan, String> {
    final parent = try assembly(plan, id);
    final layers = parent.children.copy();
    final item = layers.find(b -> b.id == child);
    if (item == null || (step != -1 && step != 1)) return Err("Choose a layer and direction");
    final i = layers.indexOf(item);
    final j = i + step;
    if (j < 0 || j >= layers.length) return Err("Layer already at the end");
    layers[i] = layers[j];
    layers[j] = item;
    // Move appends in transaction order. Keep the unchanged prefix verbatim.
    return plan.resolveBinding(try
      plan.binding.restructure([for (k in i.min(j)...layers.length) Move(layers[k], parent)]));
  }

  public static function remove(plan:Plan, id:String, child:String):Result<Plan, String> {
    final parent = try assembly(plan, id);
    final item = parent.children.find(b -> b.id == child);
    if (item == null || parent.children.length == 1) return Err("An assembly needs at least one layer");
    return plan.resolveBinding(try plan.binding.restructure([Delete(item)]));
  }

  public static function ceilingHeight(plan:Plan, room:String, mm:Float):Result<Plan, String>
    return roomHeight(plan, room, mm, false);

  public static function roomHeight(plan:Plan, room:String, mm:Float, skirting:Bool):Result<Plan, String> {
    final doc = plan.binding.document;
    final block = doc.byId(room);
    final name = skirting ? "skirtingHeight" : "ceilingHeight";
    if (block == null || !(skirting ? plan.building.skirtings : plan.building.roomCeilings).exists(room))
      return Err("Choose a room assembly first");
    if (skirting && mm <= 0) return Err("Enter a positive skirting height");
    if (!mm.isFinite() || mm < 0 || mm > 2147483647
      || Math.round(mm) != mm) {
      return Err("Enter whole millimetres or zero for automatic height");
    }
    final field = block.field(name);
    if (field != null) {
      switch field.expression {
        case Decimal(_, _):
        default: return Err("Edit the height formula in Code");
      }
    }
    return switch doc.setField(block, name, Math.round(mm) + "mm") {
      case Ok(next): plan.reload(next.source);
      case Err(_): Err("Cannot update the height");
    };
  }

  public static function assignFinish(plan:Plan, room:String, id:String, ceiling:Bool = false):Result<Plan, String>
    return roomAssembly(plan, room, id, ceiling ? "ceilingAssembly" : "floorFinish");

  public static function roomAssembly(plan:Plan, room:String, id:String, name:String):Result<Plan, String> {
    if ((switch name {
      case "floorFinish" | "wallFinish" | "ceilingAssembly" | "skirtingAssembly": false;
      default: true;
    })) {
      return Err("Unknown room assembly");
    }
    final doc = plan.binding.document;
    final block = doc.byId(room);
    if (block == null || (switch block.kind {
      case "space" | "room" | "polygonRoom": false;
      default: true;
    })) {
      return Err("Select a room");
    }
    if (id != "") _ = try assembly(plan, id);
    final field = block.field(name);
    if (field != null) {
      switch field.expression {
        case Text(_), Reference(_), Nil:
        default: return Err("Edit the assembly formula in Code");
      }
    }
    return plan.reload((try Plan.setText(doc, block, name, id)).source);
  }

  public static function assign(plan:Plan, target:String, id:String):Result<Plan, String> {
    final doc = plan.binding.document;
    _ = try assembly(plan, id);
    final level = slabLevel(plan, target);
    final block = level == "" ? plan.wallBlock(target) : doc.byId(level);
    if (block != null && (level != "" || block.kind == "wall" || block.kind == "partition" || block.kind == "roof")) {
      final cassette = plan.building.roofs.exists(r -> r.spec.id == target && r.spec.cassettePattern != "");
      final name = if (cassette) "cassetteCover" else if (level == "") "assembly" else "slabAssembly";
      final previous = if (level != "" && block.field("slab") != null) "slab"
        else if (!cassette && block.kind == "roof" && block.field("thickness") != null) "thickness" else name;
      final field = block.field(previous);
      if (field != null) {
        switch field.expression {
          case Text(_), Reference(_), Nil, Decimal(_, _):
          default: return Err("Edit the driving expression in HXON");
        }
      }
      return switch doc.setField(block, name, quote(id), field == null ? null : previous) {
        case Err(problem): Err(problem.message);
        case Ok(changed): plan.reload(changed.source);
      };
    }
    return defineBoundary(plan, target, id);
  }

  public static function boundaryText(w:materia.bim.core.Wall, key:String, id:String):String {
    final assignment = id == "" ? "" : " assembly = " + quote(id);
    final other = w.neighbor == "" ? "" : " neighbor = " + quote(w.neighbor);
    return 'wall ${quote(w.label)} #$key { owner = ${quote(w.owner)} face = ${quote(w.face)}$other span = ${quote(WallIdentity.selector(w))}$assignment }';
  }

  /** An omitted assembly keeps the boundary linked to the building default. */
  public static function defineBoundary(plan:Plan, target:String, id:String = ""):Result<Plan, String> {
    final doc = plan.binding.document;
    if (plan.wallBlock(target) != null) return Err("This wall already has a definition");
    for (level in plan.levels) {
      for (w in level.walls) {
        if (w.id == target && !w.independent()) {
          final text = boundaryText(w, Authoring.allocator(plan)(), id);
          return plan.resolveBinding(try plan.binding.restructure([Insert(doc.roots[0], text)]));
        }
      }
    }
    return Err("Select a wall, roof or floor");
  }
}
