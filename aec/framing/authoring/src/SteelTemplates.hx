package materia.framing.authoring;

import materia.arch.AssemblyEdit;
import materia.arch.Authoring;
import materia.arch.Plan;
import materia.arch.SteelSystem;
import materia.bim.core.Wall;
import materia.bim.core.WallBracing;
import materia.bim.core.WallFastening;
import materia.framing.SteelFraming;
import std.document.Document;
import std.document.StructureEdit;
import std.json.Json;

/** A template is a named HXON assembly. Its ID is the link shared by all users. */
class SteelTemplates {

  static function quote(value:String):String return Json.print(Text(value));

  public static function list(plan:Plan):Array<{id:String, name:String}> {
    final systems:Array<{id:String, name:String}> = [];
    for (a in plan.binding.value.assembly) {
      if (a.steelPreset != "")
        systems.push({id: a.header.id ?? "", name: a.header.labels[0]});
    }
    return systems;
  }

  /** Add project-owned examples without changing any wall or replacing an existing name. */
  public static function addStarters(plan:Plan):Result<Plan, String> {
    final fresh = Authoring.allocator(plan);
    final root = plan.binding.document.roots[0];
    final changes:Array<StructureEdit> = [];
    function add(name:String, spec:String):Void {
      if (!plan.binding.value.assembly.exists(a -> a.header.labels[0].toLowerCase() == name.toLowerCase()))
        changes.push(Insert(root, 'assembly ${quote(name)} #${fresh()} { $spec }'));
    }
    add("Interior 90 / gypsum",
      'steelAssembly = "InteriorGypsumBothSides" steelCore = 90mm steelPreset = "C90S41" studSpacing = 600mm steelRivet = "R40" steelPitch = 500mm');
    add("Exterior 153 / EPS",
      'steelAssembly = "ExteriorWithEPS60" steelCore = 153mm steelPreset = "C150S41" steelTrack = "U153S41" studSpacing = 450mm');
    if (changes.length == 0) return Err("Both starter assembly names are already in use.");
    return FramingPipeline.resolve(try plan.binding.restructure(changes), extensions: plan.extensions);
  }

  public static function capture(plan:Plan, wall:Wall, label:String):Result<Plan, String> {
    final name = label.trim();
    if (name == "") return Err("Enter a system name");
    if (plan.binding.value.assembly.exists(a -> a.header.labels[0].toLowerCase() == name.toLowerCase()))
      return Err("Choose a unique assembly name");
    final a = plan.binding.value.assembly.find(a -> a.header.id == wall.assembly.id);
    if (a == null || wall.assembly.wallContribution != SteelFraming.ID)
      return Err("Select a framed wall to save its system");
    final fresh = Authoring.allocator(plan);
    final id = fresh();
    final f = wall.fastening ?? WallFastening.defaults;
    final b = wall.bracing ?? WallBracing.defaults;
    final rows = [
      'assembly ${quote(name)} #$id {',
      '  steelPreset = ${quote(SteelFraming.preset(wall).profile)} studSpacing = ${wall.studSpacing}mm',
      '  steelTrack = ${quote(wall.steelTrack)}',
      '  steelRivet = ${quote(f.rivet)} steelPitch = ${f.pitch}mm steelEndDistance = ${f.endDistance}mm steelEdgeDistance = ${f.edgeDistance}mm',
      '  steelFlangeSide = ${quote(f.flangeSide)} steelRowSide = ${quote(f.rowSide)}',
      '  steelBrace = ${quote(b.pattern)} steelBraceWidth = ${b.width}mm steelBraceGauge = ${b.gauge}mm',
      '  steelBridgeHeight = ${b.bridge}mm steelBlockHeight = ${b.blockHeight}mm steelBlockSpacing = ${b.blockSpacing}mm'
    ];
    if (a.steelAssembly != "") {
      rows.push('  steelAssembly = ${quote(a.steelAssembly)} steelCore = ${wall.assembly.coreThickness}mm');
    } else {
      rows.push('  wallContribution = ${quote(SteelFraming.ID)}');
    }
    for (l in a.layer) {
      final material = l.material == "" ? "" : ' material = ${quote(l.material)}';
      final face = l.face == "" ? "" : ' face = ${quote(l.face)}';
      rows.push('  layer ${quote(l.header.labels[0])} #${fresh()} { thickness = ${l.thickness.amount}mm$material$face }');
    }
    rows.push("}");
    return FramingPipeline.resolve(try
      plan.binding.restructure([Insert(plan.binding.document.roots[0], rows.join("\n"))]), extensions: plan.extensions);
  }

  static function literal(doc:Document, key:String, name:String):Result<Void, String> {
    final block = doc.byId(key);
    if (block == null) return Err("Missing framing target");
    final field = block.field(name);
    if (field != null) {
      switch field.expression {
        case Text(_), Reference(_), Nil, Decimal(_, _):
        default: return Err('Edit the $name formula on #$key in HXON');
      }
    }
    return Ok();
  }

  /** Stage all replacements before solving, including switches between different core depths. */
  public static function apply(plan:Plan, ids:Array<String>, system:String):Result<Plan, String> {
    final assignments = Map<String, String>();
    for (id in ids) assignments.set(id, system);
    return assign(plan, assignments, true);
  }

  /** Materialize implicit boundaries in one transaction. Explicit template application
      resets wall fields, while automatic layout retains local design decisions. */
  internal static function assign(plan:Plan, assignments:Map<String, String>, reset:Bool):Result<Plan, String> {
    final systems = list(plan);
    final fresh = Authoring.allocator(plan);
    final root = plan.binding.document.roots[0];
    final inserts:Array<StructureEdit> = [];
    final targets:Array<{key:String, system:String}> = [];
    var count = 0;
    for (level in plan.levels) {
      for (wall in level.walls) {
        final system = assignments.get(wall.id);
        if (system == null) continue;
        if (!systems.exists(s -> s.id == system)) return Err('Choose a framing system for #${wall.id}');
        count++;
        final block = plan.wallBlock(wall.id);
        if (block == null) {
          if (wall.independent()) return Err('Missing partition #${wall.id}');
          inserts.push(Insert(root, AssemblyEdit.boundaryText(wall, fresh(), system)));
        } else {
          final key = block.id;
          if (key == null) return Err("Missing wall definition");
          targets.push({key: key, system: system});
        }
      }
    }
    if (count == 0) return Err("Choose walls and a framing system");
    if (count != [for (id in assignments.keys()) id].length) return Err("A selected wall is missing");
    var doc = inserts.length == 0 ? plan.binding.document : (try plan.binding.restructure(inserts)).document;
    final replacements:Array<{field:std.document.Field, text:String}> = [];
    for (target in targets) {
      final key = target.key;
      _ = try literal(doc, key, "assembly");
      if (reset) {
        for (name in SteelSystem.fields) {
          final field = doc.byId(key)?.field(name);
          if (field == null) continue;
          _ = try literal(doc, key, name);
          doc = switch doc.removeField(field) {
            case Ok(updated): updated;
            case Err(problem): return Err(problem.message);
          };
        }
      }
      final block = doc.byId(key) ?? throw Exception("Missing framing target");
      if (block.field("assembly") == null) {
        doc = switch doc.setField(block, "assembly", quote(target.system)) {
          case Ok(updated): updated;
          case Err(problem): return Err(problem.message);
        };
      }
    }
    for (target in targets) {
      final field = doc.byId(target.key)?.field("assembly");
      if (field == null) return Err("Missing assembly assignment");
      replacements.push({field: field, text: quote(target.system)});
    }
    return switch doc.edit(replacements) {
      case Ok(updated): SteelEdit.keepsStuds(plan, try FramingPipeline.load(updated.source, plan.extensions));
      case Err(problem): Err(problem.message);
    };
  }

  public static function spacing(plan:Plan, id:String, mm:Int):Result<Plan, String> {
    if (mm <= 0) return Err("Enter positive spacing in mm");
    var current = plan;
    if (!list(plan).exists(s -> s.id == id)) {
      if (!plan.levels.exists(l -> l.walls.exists(w -> w.id == id && w.assembly.wallContribution == SteelFraming.ID)))
        return Err("Choose a steel wall or system");
      if (plan.wallBlock(id) == null) current = try AssemblyEdit.defineBoundary(plan, id);
    }
    final block = current.wallBlock(id);
    if (block == null || block.id == null) return Err("Missing framing target");
    _ = try literal(current.binding.document, block.id, "studSpacing");
    return switch current.binding.document.setField(block, "studSpacing", mm + "mm") {
      case Ok(doc): SteelEdit.keepsStuds(plan, try FramingPipeline.load(doc.source, plan.extensions));
      case Err(problem): Err(problem.message);
    };
  }
}
