package archkit;

import bimkit.core.Wall;
import bimkit.core.WallBracing;
import bimkit.core.WallFastening;
import framingkit.SteelFraming;
import std.document.Document;
import std.document.StructureEdit;
import std.json.Json;

/** A template is a named HXD assembly. Its ID is the link shared by all users. */
class SteelTemplates {
  static function quote(value:String):String return Json.print(Text(value));

  public static function list(plan:Plan):Array<{id:String, name:String}> {
    final systems:Array<{id:String, name:String}> = [];
    for (a in plan.binding.value.assembly) if (a.steelPreset != "")
      systems.push({id: a.header.id ?? "", name: a.header.labels[0]});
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
    return Plan.resolve(try plan.binding.restructure(changes));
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
      for (l in a.layer) {
        final material = l.material == "" ? "" : ' material = ${quote(l.material)}';
        rows.push('  layer ${quote(l.header.labels[0])} #${fresh()} { thickness = ${l.thickness.amount}mm$material }');
      }
    }
    rows.push("}");
    return Plan.resolve(try plan.binding.restructure([Insert(plan.binding.document.roots[0], rows.join("\n"))]));
  }

  static function literal(doc:Document, key:String, name:String):Result<Void, String> {
    final block = doc.byId(key);
    if (block == null) return Err("Missing framing target");
    final field = block.field(name);
    if (field != null) switch field.expression {
      case Text(_), Decimal(_, _):
      default: return Err('Edit the $name formula on #$key in HXD');
    }
    return Ok();
  }

  /** Stage all replacements before solving, including switches between different core depths. */
  public static function apply(plan:Plan, ids:Array<String>, system:String):Result<Plan, String> {
    if (ids.length == 0 || !list(plan).exists(s -> s.id == system)) return Err("Choose walls and a framing system");
    var current = plan;
    final targets:Array<String> = [];
    for (id in ids) {
      if (!current.levels.exists(l -> l.walls.exists(w -> w.id == id))) return Err('Missing wall #$id');
      if (current.wallBlock(id) == null) current = try AssemblyEdit.defineBoundary(current, id);
      final key = current.wallBlock(id)?.id;
      if (key == null) return Err("Missing wall definition");
      if (!targets.contains(key)) targets.push(key);
    }
    var doc = current.binding.document;
    for (key in targets) {
      _ = try literal(doc, key, "assembly");
      for (name in SteelSystem.fields) {
        final field = doc.byId(key)?.field(name);
        if (field == null) continue;
        _ = try literal(doc, key, name);
        doc = switch doc.removeField(field) {
          case Ok(updated): updated;
          case Err(problem): return Err(problem.message);
        };
      }
      final block = doc.byId(key) ?? throw new Exception("Missing framing target");
      doc = switch doc.setField(block, "assembly", quote(system)) {
        case Ok(updated): updated;
        case Err(problem): return Err(problem.message);
      };
    }
    return Plan.load(doc.source);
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
      case Ok(doc): Plan.load(doc.source);
      case Err(problem): Err(problem.message);
    };
  }
}
