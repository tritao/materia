package materia.arch;

import materia.material.MaterialDef;
import materia.material.MaterialProperties;
import materia.material.MaterialRef;
import std.document.StructureEdit;
import std.expression.Value;
import std.json.Json;

/**
 * The materials of one architectural plan: resolves the references its layers, openings and roofs make, and edits the
 * `material` blocks they name. It holds no catalogue; built-in materials come from `materia.material.MaterialLibrary`.
 *
 * Material references are explicit. Matching an existing layer label never links it.
 */
class MaterialLibrary {
  static function quote(value:String):String return Json.print(Text(value));

  public static function rgb(color:String):Result<Int, String> {
    final error = "Use a color such as #B75E42";
    final bytes = color.utf8Bytes();
    if (bytes.length != 7 || bytes.get(0) != "#".code) return Err(error);
    var result = 0;
    for (i in 1...7) {
      final c = bytes.get(i);
      final digit = if (c >= "0".code && c <= "9".code) c - "0".code
        else if (c >= "a".code && c <= "f".code) c - "a".code + 10
        else if (c >= "A".code && c <= "F".code) c - "A".code + 10
        else -1;
      if (digit < 0) return Err(error);
      result = 16 * result + digit;
    }
    return Ok(result);
  }

  public static function reference(plan:Plan, value:String):MaterialRef
    return MaterialRef.resolve(value, plan.binding.value.material.exists(m -> m.header.id == value));

  internal static function openingMaterials(links:Map<String, {definition:MaterialDef, ref:MaterialRef}>,
      frame:String, panel:String, trim:String, casing:String = "",
      threshold:String = ""):Null<materia.bim.core.OpeningMaterials> {
    if (frame == "" && panel == "" && trim == "" && casing == "" && threshold == "") return null;
    return materia.bim.core.OpeningMaterials(links.get(frame)?.definition, links.get(panel)?.definition,
      links.get(trim)?.definition, links.get(casing)?.definition, links.get(threshold)?.definition);
  }

  static function openingLinks(input:BuildingInput):Array<String> {
    final result:Array<String> = [];
    function add(frame:String, panel:String, trim:String, casing:String = "", threshold:String = ""):Void {
      for (value in [frame, panel, trim, casing, threshold]) {
        if (value != "") result.push(value);
      }
    }
    for (d in input.doorType) {
      add(d.frameMaterial, d.panelMaterial, d.trimMaterial, d.casingMaterial,
        d.thresholdMaterial);
    }
    for (w in input.windowType) add(w.frameMaterial, w.panelMaterial, w.trimMaterial, "", "");
    function host(doors:Array<materia.arch.BuildingOpeningInput.DoorInput>,
        windows:Array<materia.arch.BuildingOpeningInput.WindowInput>):Void {
      for (d in doors) add(d.frameMaterial, d.panelMaterial, d.trimMaterial, d.casingMaterial, d.thresholdMaterial);
      for (w in windows) add(w.frameMaterial, w.panelMaterial, w.trimMaterial, "", "");
    }
    for (wall in input.wall) host(wall.door, wall.window);
    for (level in input.level) {
      for (wall in level.partition) host(wall.door, wall.window);
      for (s in level.space) host(s.door, s.window);
    }
    return result;
  }

  internal static function resolve(input:BuildingInput):Result<Map<String, {definition:MaterialDef,
    ref:MaterialRef}>, String> {
    final local = Map<String, MaterialDef>();
    for (item in input.material) {
      final id = try Plan.identity(item.header);
      local.set(id, try MaterialProperties.basic(id, item.header.labels[0], try rgb(item.color), item.density));
    }
    final catalog = Map<String, MaterialDef>();
    final links = Map<String, {definition:MaterialDef, ref:MaterialRef}>();
    function resolveLink(value:String, owner:String):Result<Bool, String> {
      if (value == "" || links.exists(value)) return Ok(false);
      final ref = MaterialRef.resolve(value, local.exists(value));
      if (ref.origin == Catalog && !catalog.keys().hasNext()) {
        for (entry in materia.material.MaterialLibrary.all()) catalog.set(entry.id, entry);
      }
      final definition = (ref.origin == Project ? local : catalog).get(ref.id);
      if (definition == null) return Err('Unknown material #$value on $owner');
      links.set(value, {definition: definition, ref: ref});
      return Ok(true);
    }
    for (value in openingLinks(input)) _ = try resolveLink(value, "opening or opening type");
    for (assembly in input.assembly) {
      for (layer in assembly.layer)
        _ = try resolveLink(layer.material, 'layer #${layer.header.id}');
    }
    for (roof in input.roof) {
      for (p in roof.penetration) {
        for (value in [p.bodyMaterial, p.flashingMaterial])
          _ = try resolveLink(value, "roof penetration");
      }
      for (d in roof.dormer) {
        for (value in [d.wallMaterial, d.roofMaterial, d.frameMaterial, d.glassMaterial])
          _ = try resolveLink(value, "dormer");
      }
      for (s in roof.skylight) {
        _ = try resolveLink(s.frameMaterial, "skylight frame");
        _ = try resolveLink(s.glassMaterial, "skylight glazing");
      }
      _ = try resolveLink(roof.gutterMaterial, 'gutter #${roof.header.id}');
      _ = try resolveLink(roof.downpipeMaterial, 'downpipe #${roof.header.id}');
      _ = try resolveLink(roof.parapetMaterial, 'parapet #${roof.header.id}');
      _ = try resolveLink(roof.fasciaMaterial, 'fascia #${roof.header.id}');
      _ = try resolveLink(roof.soffitMaterial, 'soffit #${roof.header.id}');
    }
    return Ok(links);
  }

  public static function users(plan:Plan, id:String):Int {
    final key = reference(plan, id).key();
    var count = 0;
    for (value in openingLinks(plan.binding.value)) {
      if (reference(plan, value).key() == key) count++;
    }
    for (a in plan.binding.value.assembly) {
      for (layer in a.layer) {
        if (layer.material != "" && reference(plan, layer.material).key() == key) count++;
      }
    }
    for (roof in plan.binding.value.roof) {
      for (p in roof.penetration) {
        for (value in [p.bodyMaterial, p.flashingMaterial]) {
          if (value != "" && reference(plan, value).key() == key) count++;
        }
      }
    }
    for (roof in plan.binding.value.roof) {
      for (d in roof.dormer) {
        for (value in [d.wallMaterial, d.roofMaterial, d.frameMaterial, d.glassMaterial]) {
          if (value != "" && reference(plan, value).key() == key) count++;
        }
      }
    }
    for (roof in plan.binding.value.roof) {
      for (s in roof.skylight) {
        for (value in [s.frameMaterial, s.glassMaterial]) {
          if (value != "" && reference(plan, value).key() == key) count++;
        }
      }
    }
    for (roof in plan.binding.value.roof) {
      for (value in [
        roof.parapetMaterial,
        roof.fasciaMaterial,
        roof.soffitMaterial,
        roof.gutterMaterial,
        roof.downpipeMaterial
      ]) {
        if (value != "" && reference(plan, value).key() == key) count++;
      }
    }
    return count;
  }

  public static function save(plan:Plan, id:String, label:String, color:String, density:Float):Result<Plan, String> {
    final name = label.trim();
    if (name == "") return Err("Enter a material name");
    if (!Math.isFinite(density) || density <= 0) return Err("Enter a positive density in kg/m³");
    _ = try rgb(color);
    final doc = plan.binding.document;
    if (id == "") {
      final key = Authoring.allocator(plan)();
      final text = 'material ${quote(name)} #$key { color = ${quote(color)} density = $density }';
      return plan.resolveBinding(try plan.binding.restructure([Insert(doc.roots[0], text)]));
    }
    final block = doc.byId(id);
    final old = plan.binding.value.material.find(item -> item.header.id == id);
    if (block == null || old == null) return Err("Choose a material");
    final changes:Array<{field:std.document.Field, value:Value}> = [];
    if (old.color != color) {
      final field = block.field("color");
      if (field == null) return Err("Missing material color");
      switch field.expression {
        case Text(_): changes.push({field: field, value: Text(color)});
        default: return Err("Edit the color expression in HXON");
      }
    }
    if (old.density != density) {
      final field = block.field("density");
      if (field == null) return Err("Missing material density");
      switch field.expression {
        case Decimal(_, _): changes.push({field: field, value: Number(density, "")});
        default: return Err("Edit the density expression in HXON");
      }
    }
    if (changes.length == 0 && name == block.labels[0]) return Ok(plan);
    var binding = try plan.binding.edit(changes);
    if (name != block.labels[0]) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing material");
      binding = try binding.restructure([Rename(target, 0, name)]);
    }
    return plan.resolveBinding(binding);
  }

  public static function assign(plan:Plan, layer:String, id:String):Result<Plan, String> {
    final doc = plan.binding.document;
    final block = doc.byId(layer);
    if (block == null || block.kind != "layer") return Err("Choose a layer");
    final field = block.field("material");
    if (field != null) {
      switch field.expression {
        case Text(_):
        default: return Err("Edit the material expression in HXON");
      }
    }
    return switch doc.setField(block, "material", quote(id == "" ? "" : reference(plan, id).key())) {
      case Err(problem): Err(problem.message);
      case Ok(next): plan.reload(next.source);
    };
  }

  public static function remove(plan:Plan, id:String):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || block.kind != "material") return Err("Choose a material");
    if (users(plan, id) > 0) return Err("Unlink this material from all users first");
    return plan.resolveBinding(try plan.binding.restructure([Delete(block)]));
  }
}
