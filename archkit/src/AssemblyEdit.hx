package archkit;

import std.json.Json;
import std.expression.Value;
import std.document.StructureEdit;
import std.document.Block;

/** Assembly and layer IDs survive renames and reordering. Resolve the whole
    building before publishing a change to any of the shared users. */
class AssemblyEdit {
  static function quote(s:String):String return Json.print(Text(s));

  public static function slabLevel(plan:Plan, target:String):String {
    for (level in plan.levels) if (level.slabs.exists(p -> p.id == target) || level.polygons.exists(r -> r.id == target)) return level.id;
    return "";
  }

  public static function current(plan:Plan, target:String):String {
    for (level in plan.levels) for (room in level.polygons)
      if (room.id == target) return room.parts[0].assembly?.id ?? "";
    for (level in plan.levels) for (panel in level.slabs)
      if (panel.id == target) return panel.assembly?.id ?? "";
    for (r in plan.building.roofs) if (r.spec.id == target) return r.spec.assembly?.id ?? "";
    for (level in plan.levels) for (w in level.walls) if (w.id == target) return w.assembly.id;
    return "";
  }

  public static function users(plan:Plan, id:String):Int {
    var count = 0;
    for (level in plan.binding.value.level) if (level.slabAssembly == id) count++;
    for (r in plan.building.roofs) if (r.spec.assembly?.id == id) count++;
    for (level in plan.levels) for (w in level.walls) if (w.assembly.id == id) count++;
    return count;
  }

  static function assembly(plan:Plan, id:String):Result<Block,String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "assembly") return Err("Choose an assembly");
    if (block.children.length == 0) return Err("This assembly has no editable layers");
    return Ok(block);
  }

  static function layer(id:String, material:String, mm:Int):Result<String,String> {
    if (material.trim() == "" || mm <= 0) return Err("Enter a material and a positive thickness in mm");
    return Ok('layer ${quote(material.trim())} #$id { thickness = ${mm}mm }');
  }

  public static function create(plan:Plan, name:String, material:String, mm:Int):Result<Plan,String> {
    if (name.trim() == "") return Err("Enter an assembly name");
    final fresh = Authoring.allocator(plan);
    final id = fresh();
    final first = try layer(fresh(),material,mm);
    final text = 'assembly ${quote(name.trim())} #$id {\n  $first\n}';
    return Plan.resolve(try plan.binding.restructure([Insert(plan.binding.document.roots[0],text)]));
  }

  public static function rename(plan:Plan, id:String, name:String):Result<Plan,String> {
    final block = try assembly(plan,id);
    if (name.trim() == "") return Err("Enter an assembly name");
    return Plan.resolve(try plan.binding.restructure([Rename(block,0,name.trim())]));
  }

  public static function add(plan:Plan, id:String, material:String, mm:Int):Result<Plan,String> {
    final block = try assembly(plan,id);
    final text = try layer(Authoring.allocator(plan)(),material,mm);
    return Plan.resolve(try plan.binding.restructure([Insert(block,text)]));
  }

  public static function edit(plan:Plan, id:String, material:String, mm:Int):Result<Plan,String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "layer") return Err("Choose a layer");
    final field = block.field("thickness");
    if (field == null || material.trim() == "" || mm <= 0) return Err("Enter a material and a positive thickness in mm");
    var binding = plan.binding;
    final value = binding.model.resolve("layer.id_" + id + ".thickness");
    switch value {
      case Err(_): return Err("Cannot resolve layer thickness");
      case Ok(Number(n, _)) if (n == mm):
      default:
        switch field.expression {
          case Decimal(_, _): binding = try binding.edit([{field:field,value:Number(mm,"length")}]);
          default: return Err("Edit the thickness expression in HXD");
        }
    }
    if (block.labels[0] != material.trim()) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing layer");
      binding = try binding.restructure([Rename(target,0,material.trim())]);
    }
    return Plan.resolve(binding);
  }

  public static function move(plan:Plan, id:String, child:String, step:Int):Result<Plan,String> {
    final parent = try assembly(plan,id);
    final layers = parent.children.copy();
    final item = layers.find(b -> b.id == child);
    if (item == null || (step != -1 && step != 1)) return Err("Choose a layer and direction");
    final i = layers.indexOf(item), j = i + step;
    if (j < 0 || j >= layers.length) return Err("Layer already at the end");
    layers[i] = layers[j];
    layers[j] = item;
    // Move appends in transaction order. Keep the unchanged prefix verbatim.
    return Plan.resolve(try plan.binding.restructure([for (k in i.min(j)...layers.length) Move(layers[k],parent)]));
  }

  public static function remove(plan:Plan, id:String, child:String):Result<Plan,String> {
    final parent = try assembly(plan,id);
    final item = parent.children.find(b -> b.id == child);
    if (item == null || parent.children.length == 1) return Err("An assembly needs at least one layer");
    return Plan.resolve(try plan.binding.restructure([Delete(item)]));
  }

  public static function assign(plan:Plan, target:String, id:String):Result<Plan,String> {
    final doc = plan.binding.document;
    _ = try assembly(plan,id);
    final level = slabLevel(plan,target);
    final block = level == "" ? plan.wallBlock(target) : doc.byId(level);
    if (block != null && (level != "" || block.kind == "wall" || block.kind == "partition" || block.kind == "roof")) {
      final name = level == "" ? "assembly" : "slabAssembly";
      final previous = level != "" && block.field("slab") != null ? "slab"
        : block.kind == "roof" && block.field("thickness") != null ? "thickness" : name;
      final field = block.field(previous);
      if (field != null) switch field.expression {
        case Text(_), Decimal(_, _):
        default: return Err("Edit the driving expression in HXD");
      }
      return switch doc.setField(block,name,quote(id),field == null ? null : previous) {
        case Err(problem): Err(problem.message);
        case Ok(changed): Plan.load(changed.source);
      };
    }
    return defineBoundary(plan,target,id);
  }

  /** An omitted assembly keeps the boundary linked to the building default. */
  public static function defineBoundary(plan:Plan,target:String,id:String = ""):Result<Plan,String> {
    final doc = plan.binding.document;
    if (plan.wallBlock(target) != null) return Err("This wall already has a definition");
    final assignment = id == "" ? "" : " assembly = " + quote(id);
    for (level in plan.levels) for (w in level.walls) if (w.id == target && !w.independent()) {
      final key = Authoring.allocator(plan)();
      final other = w.neighbor == "" ? "" : " neighbor = " + quote(w.neighbor);
      final text = 'wall ${quote(w.label)} #$key { owner = ${quote(w.owner)} face = ${quote(w.face)}$other span = ${quote(WallIdentity.selector(w))}$assignment }';
      return Plan.resolve(try plan.binding.restructure([Insert(doc.roots[0],text)]));
    }
    return Err("Select a wall, roof or floor");
  }
}
