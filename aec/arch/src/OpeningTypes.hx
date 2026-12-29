package materia.arch;

import materia.arch.BuildingOpeningInput.DoorTypeInput;
import materia.arch.BuildingOpeningInput.WindowTypeInput;
import materia.arch.TypeLibrary.TypeFamily;
import materia.bim.core.Opening;
import materia.component.ComponentContract.ParameterHints;
import materia.component.ComponentContract;
import std.collections.ReadonlyArray;
import std.document.Block;
import std.expression.Value;
import std.json.Json;
import std.schema.Binding;
import std.schema.Schema;

/** HXON evaluates shared properties as ordinary dependencies. Position,
    handing and opening percentage stay on the individual opening. */
class OpeningTypes {
  static final families:ReadonlyArray<TypeFamily> = [TypeFamily("doorType", "door"),
    TypeFamily("windowType", "window")];

  static function family(kind:String):TypeFamily {
    for (item in families) {
      if (item.instance == kind || item.definition == kind) return item;
    }
    throw Exception("Unknown opening family " + kind);
  }

  public static function library(plan:Plan):TypeLibrary return TypeLibrary(plan, families.copy());

  /** The values that the building schema allows for a field, or an empty array when any text will do. */
  public static function choices(kind:String, name:String):Array<String>
    return schema().fieldRule(kind, name)?.values?.copy() ?? [];

  /** The embedded building schema; one that does not parse is a bug in the kit. */
  internal static function schema():Schema return switch Plan.schema() {
    case Ok(parsed): parsed;
    case Err(error): throw Exception('Invalid building schema: $error');
  };

  public static function parameters(kind:String):ComponentContract {
    final spec = family(kind);
    return ComponentContract(spec, schema(), unit, key -> switch key {
      case "mullions", "transoms": ParameterHints([], 0, 6);
      default: ParameterHints(choices(kind, key));
    });
  }

  public static function properties(kind:String):Array<String>
    return family(kind).properties(schema());

  public static function shared(kind:String, name:String):Bool
    return (kind == "door" || kind == "window" || kind == "doorType" || kind == "windowType")
      && family(kind).contains(schema(), name);

  internal static function contextualDefault(schema:Schema, block:Block, name:String):Null<std.expression.Expression> {
    if (block.kind != "door" && block.kind != "window") return null;
    return family(block.kind).inherited(schema, block, name, (kind, id) -> [kind, "id_" + id]);
  }

  internal static function contract(base:Result<Schema, String>):Result<Schema, String> {
    final schema = try base;
    for (item in families) _ = try item.check(schema);
    return Ok(schema.withDefaults((block, name) -> contextualDefault(schema, block, name)));
  }

  internal static function contractWithDefaults(base:Schema,
      kitDefaults:Map<String, Map<String, std.expression.Expression>>):Schema {
    return base.withDefaults((block, name) -> {
      final inherited = contextualDefault(base, block, name);
      if (inherited != null) return inherited;
      return kitDefaults.get(block.kind)?.get(name);
    });
  }

  public static function define(plan:Plan, kind:String, label:String, width:Int, height:Int,
      sill:Int = 0):Result<Plan, String> {
    if (kind != "door" && kind != "window") return Err("Choose a door or window");
    if (label.trim() == "") return Err("Enter a type name");
    if (width <= 0 || height <= 0 || sill < 0) return Err("Use positive dimensions and a nonnegative sill");
    final id = Authoring.allocator(plan)();
    final extra = kind == "window" ? ' sill = ${sill}mm' : "";
    final text = kind + "Type " + Json.print(Text(label.trim()))
      + ' #$id { width = ${width}mm height = ${height}mm$extra }';
    return plan.resolveBinding(try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]),
      plan.idHighWater);
  }

  /** Change all literal dimensions and the name in one validated transaction. */
  public static function update(plan:Plan, id:String, label:String, width:Int, height:Int,
      sill:Int = 0):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "doorType" && block.kind != "windowType")) return Err("Choose an opening type");
    if (label.trim() == "") return Err("Enter a type name");
    if (width <= 0 || height <= 0 || sill < 0) return Err("Use positive dimensions and a nonnegative sill");
    final edits:Array<{field:std.document.Field, value:Value}> = [];
    for (name in dimensions(block.kind == "doorType" ? "door" : "window")) {
      final mm = if (name == "width") width else if (name == "height") height else sill;
      final field = block.field(name);
      if (field == null) return Err("Missing dimension " + name);
      switch plan.binding.model.resolve(Plan.path(block) + "." + name) {
        case Ok(Number(n, _)) if (n == mm): continue;
        default:
      }
      switch field.expression {
        case Decimal(_, _), Negative(Decimal(_, _)): edits.push({field: field, value: Number(mm, "length")});
        default: return Err('Edit the $name expression in HXON');
      }
    }
    var binding = try plan.binding.edit(edits);
    if (label.trim() != block.labels[0]) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing opening type");
      binding = try binding.restructure([Rename(target, 0, label.trim())]);
    }
    return binding == plan.binding ? Ok(plan) : plan.edited(binding);
  }

  public static function dimensions(kind:String):Array<String>
    return kind == "window" ? ["width", "height", "sill"] : ["width", "height"];

  public static function typeId(block:Block):String {
    if (block.kind != "door" && block.kind != "window") return "";
    return switch family(block.kind).reference(block) {
      case Ok(id): id;
      case Err(_): "";
    };
  }

  static function checked(model:Opening):Result<Opening, String> {
    final error = model.specificationProblem();
    if (error != null) return Err('$error on ${model.kind} type #${model.id}');
    if (model.sill < 0) return Err('Negative sill on window type #${model.id}');
    return Ok(model);
  }

  static function doorModel(d:DoorTypeInput, ?materials:materia.bim.core.OpeningMaterials):Result<Opening, String> {
    final id = try Plan.identity(d.header);
    final trim = materia.bim.core.DoorTrim(d.interiorCasing, d.exteriorCasing, try Plan.mm(d.casingWidth, id, true),
      try Plan.mm(d.casingDepth, id, true), d.casingFinish, d.threshold, try Plan.mm(d.thresholdThickness, id, true),
      try Plan.mm(d.thresholdRecess, id), d.thresholdFinish);
    return checked(Opening(id, d.header.labels[0], "door", 0, try Plan.mm(d.width, id, true),
      try Plan.mm(d.height, id, true), 0, try Plan.mm(d.frameWidth, id), operation: d.operation,
      frameFinish: d.frameFinish,
      handle: d.handle, frameDepth: try Plan.mm(d.frameDepth, id), framePosition: d.framePosition,
      setback: try Plan.mm(d.setback, id), lintelHeight: try Plan.mm(d.lintelHeight, id),
      lintelBearing: try Plan.mm(d.lintelBearing, id), trim:, materials:,
      shadeProjection: try Plan.mm(d.shadeProjection, id), panelThickness: try Plan.mm(d.panelThickness, id)));
  }

  static function windowModel(w:WindowTypeInput, ?materials:materia.bim.core.OpeningMaterials):Result<Opening, String> {
    final id = try Plan.identity(w.header);
    return checked(Opening(id, w.header.labels[0], "window", 0, try Plan.mm(w.width, id, true),
      try Plan.mm(w.height, id, true), try Plan.mm(w.sill, id), try Plan.mm(w.frameWidth, id),
      w.mullions, w.transoms, w.operation, frameFinish: w.frameFinish, frameDepth: try Plan.mm(w.frameDepth, id),
      framePosition: w.framePosition, setback: try Plan.mm(w.setback, id),
      lintelHeight: try Plan.mm(w.lintelHeight, id),
      lintelBearing: try Plan.mm(w.lintelBearing, id), sillThickness: try Plan.mm(w.sillThickness, id),
      sillProjection: try Plan.mm(w.sillProjection, id), materials:,
      shadeProjection: try Plan.mm(w.shadeProjection, id), panelThickness: try Plan.mm(w.panelThickness, id)));
  }

  /** A host-independent specimen, including types without placed instances. */
  public static function prototype(plan:Plan, id:String):Result<Opening, String> {
    final input = plan.binding.value;
    final links = try MaterialLibrary.resolve(input);
    for (d in input.doorType) {
      if (d.header.id == id) {
        return doorModel(d,
          MaterialLibrary.openingMaterials(links, d.frameMaterial, d.panelMaterial, d.trimMaterial, d.casingMaterial,
          d.thresholdMaterial));
      }
    }
    for (w in input.windowType) {
      if (w.header.id == id) {
        return windowModel(w,
          MaterialLibrary.openingMaterials(links, w.frameMaterial, w.panelMaterial, w.trimMaterial));
      }
    }
    return Err("Missing opening type");
  }

  /** Bind only the complete proposal. Intermediate combinations may be invalid. */
  public static function configure(plan:Plan, id:String, label:String,
      changes:Map<String, Value>):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || (block.kind != "doorType" && block.kind != "windowType")) return Err("Choose an opening type");
    if (label.trim() == "") return Err("Enter a type name");
    final doc = try parameters(block.kind).edit(plan.binding.document, id, changes);
    var binding = doc == plan.binding.document ? plan.binding : try plan.binding.rebind(doc);
    if (block.labels[0] != label.trim()) {
      final target = binding.document.byId(id);
      if (target == null) return Err("Missing opening type");
      binding = try binding.restructure([Rename(target, 0, label.trim())]);
    }
    return binding == plan.binding ? Ok(plan) : plan.edited(binding);
  }

  internal static function validate(binding:Binding<BuildingInput>):Result<Void, String> {
    for (spec in binding.value.doorType) _ = try doorModel(spec);
    for (spec in binding.value.windowType) _ = try windowModel(spec);
    // The type has to be a literal ID. The schema checks that it names a type of the right kind.
    function check(block:Block):Result<Void, String> {
      _ = try family(block.kind).reference(block);
      return Ok();
    }
    for (root in binding.document.roots[0].children) {
      if (root.kind == "wall") {
        for (child in root.children) {
          if (child.kind == "door" || child.kind == "window") _ = try check(child);
        }
      }
      if (root.kind == "level") {
        for (room in root.children) {
          if (room.kind == "polygonRoom") {
            for (corner in room.children) {
              for (child in corner.children) _ = try check(child);
            }
          }
        }
      }
      if (root.kind == "level") {
        for (part in root.children) {
          if (part.kind == "partition" || part.kind == "space") {
            for (child in part.children) {
              if (child.kind == "door" || child.kind == "window") _ = try check(child);
            }
          }
        }
      }
    }
    return Ok();
  }

  static function opening(plan:Plan, id:String):Result<Block, String> {
    final block = plan.binding.document.byId(id);
    return block != null && (block.kind == "door" || block.kind == "window") ? Ok(block) : Err("Select an opening");
  }

  static function unit(dimension:String):Null<String> return dimension == "length" ? "mm" : null;

  static function value(plan:Plan, block:Block, name:String):Result<String, String>
    return TypeFamily.encode(try plan.binding.model.resolve(Plan.path(block) + "." + name), unit);

  internal static function copyProperties(plan:Plan, id:String):Result<String, String> {
    final block = try opening(plan, id);
    final fields:Array<String> = [];
    final type = typeId(block);
    if (type != "") fields.push("type = " + Json.print(Text(type)));
    for (name in properties(block.kind)) {
      if (block.field(name) != null) {
        final text = try value(plan, block, name);
        fields.push(name + " = " + text);
      }
    }
    return Ok(fields.join(" "));
  }

  public static function assign(plan:Plan, id:String, type:String):Result<Plan, String> {
    final block = try opening(plan, id);
    final doc = try family(block.kind).assign(try Plan.schema(), plan.binding.document, id, type,
      name -> value(plan, block, name));
    if (doc == plan.binding.document) return Ok(plan);
    return plan.edited(try plan.binding.rebind(doc));
  }

  public static function create(plan:Plan, id:String, label:String):Result<Plan, String> {
    final block = try opening(plan, id);
    if (label.trim() == "") return Err("Enter a type name");
    if (typeId(block) != "") return Err("Detach the opening before creating a type");
    final type = Authoring.allocator(plan)();
    final fields:Array<String> = [];
    for (name in properties(block.kind)) fields.push(name + " = " + (try value(plan, block, name)));
    final text = block.kind + "Type " + Json.print(Text(label.trim())) + " #" + type + " { " + fields.join(" ") + " }";
    final binding = try plan.binding.restructure([Insert(plan.binding.document.roots[0], text)]);
    return assign(try plan.resolveBinding(binding, plan.idHighWater), id, type);
  }

  public static function setProperty(plan:Plan, id:String, name:String, value:Null<Value>):Result<Plan, String> {
    final block = plan.binding.document.byId(id);
    if (block == null || !shared(block.kind, name)) return Err("Choose a shared opening property");
    final contract = parameters(block.kind);
    final doc = value == null ? try contract.reset(plan.binding.document, id, name)
      : try contract.edit(plan.binding.document, id, [name => value]);
    if (doc == plan.binding.document) return Ok(plan);
    return plan.edited(try plan.binding.rebind(doc));
  }

  public static function overrideProperty(plan:Plan, id:String, name:String, enabled:Bool):Result<Plan, String> {
    final block = try opening(plan, id);
    if (typeId(block) == "" || !shared(block.kind, name)) return Err("Choose a typed property");
    if (enabled == (block.field(name) != null)) return Ok(plan);
    final current = try plan.binding.model.resolve(Plan.path(block) + "." + name);
    return setProperty(plan, id, name, enabled ? current : null);
  }

  public static function overrideDimension(plan:Plan, id:String, name:String, mm:Null<Int>):Result<Plan, String> {
    final block = try opening(plan, id);
    if (typeId(block) == "" || !dimensions(block.kind).contains(name)) return Err("Choose a typed dimension");
    return setProperty(plan, id, name, mm == null ? null : Number(mm, "length"));
  }
}
