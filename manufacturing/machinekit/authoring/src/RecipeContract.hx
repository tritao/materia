package machinekit.authoring;

import componentkit.ComponentContract;
import componentkit.ComponentContract.ParameterHints;
import componentkit.TypeFamily;
import machinekit.assembly.AssemblyValidation;
import machinekit.component.ComponentParameter;
import machinekit.component.ComponentParameterType;
import machinekit.component.ComponentType;
import machinekit.component.ComponentValue;
import materia.project.Patterns;
import std.expression.Value;
import std.json.Json;
import std.schema.Schema;

struct RecipeFamily {
  public final recipe:ComponentType;
  public final contract:ComponentContract;
}

/** One schema and evaluator for the host's allowlist. Each recipe owns
    a distinct pair of type and occurrence rules and its own parameter hints. */
class RecipeContract {
  static final validAlias = Patterns.compile("[a-zA-Z_][a-zA-Z0-9_]*");
  public final schema:Schema;
  public final mixed:Bool;
  public final validation:AssemblyValidation;
  internal final partSources:Map<String, String>;
  /** Set for contracts built from the registry, which may gain registered recipes during an edit. */
  internal var resolveRecipe:Null<String->Null<ComponentType>>;
  var extended:Null<RecipeContract>;
  final recipes:Map<String, ComponentType> = [];
  var linkable = false;
  final families:Map<String, RecipeFamily> = [];

  function new(schema:Schema, mixed:Bool, validation:Null<AssemblyValidation>, ?parts:Map<String, String>) {
    partSources = parts == null ? [] : parts.copy();
    this.validation = validation ?? new AssemblyValidation();
    this.schema = schema;
    this.mixed = mixed;
  }

  /** Single-recipe accessors for existing callers. A mixed document must
      select its recipe by block kind or persistent member ID. */
  public var recipe:ComponentType {
    get return single().recipe;
  }
  public var contract:ComponentContract {
    get return single().contract;
  }

  function single():RecipeFamily {
    if (mixed) throw new Exception("Select a recipe family for an assembly");
    return families.get("component") ?? throw new Exception("Missing component contract");
  }

  public function family(kind:String):Null<RecipeFamily> return families.get(kind);

  /** The alias already bound to generator `recipeId`, or null. */
  internal function aliasOf(recipeId:String):Null<String> {
    final names = [for (name => recipe in recipes) if (recipe.id == recipeId) name];
    names.sort((a, b) -> std.Comparison.compare(a, b));
    return names.length == 0 ? null : names[0];
  }

  /** A registry contract with one more recipe; this contract is unchanged. */
  internal function withRecipe(alias:String, recipe:ComponentType):Result<RecipeContract, String> {
    final resolve = resolveRecipe;
    if (!mixed || resolve == null || recipes.exists(alias)) return Err("This recipe contract cannot add " + alias);
    if (resolve(recipe.id) != recipe) return Err("Unavailable assembly recipe " + recipe.id);
    return extend(alias, recipe, resolve);
  }

  /** Add a family the host approves by passing it, which the earlier allowlist need not contain. */
  internal function withFamily(alias:String, recipe:ComponentType):Result<RecipeContract, String> {
    if (!mixed || recipes.exists(alias)) return Err("This recipe contract cannot add " + alias);
    final previous = resolveRecipe;
    return extend(alias, recipe, id -> id == recipe.id ? recipe : previous == null ? null : previous(id));
  }

  function extend(alias:String, recipe:ComponentType,
      resolve:String->Null<ComponentType>):Result<RecipeContract, String> {
    final next = recipes.copy();
    next.set(alias, recipe);
    final result = try compileAssembly(next, validation, linkable ? partSources : null);
    result.resolveRecipe = resolve;
    result.extended = this;
    return Ok(result);
  }

  /** A registry contract over a new set of linked documents; this contract is unchanged. */
  internal function withParts(parts:Null<Map<String, String>>):Result<RecipeContract, String> {
    if (!mixed || resolveRecipe == null) return Err("This recipe contract cannot change its linked documents");
    final result = try compileAssembly(recipes, validation, parts);
    result.resolveRecipe = resolveRecipe;
    result.extended = this;
    return Ok(result);
  }

  /** Whether an edit under this contract may replace a snapshot under `base`, or the reverse through history. */
  public function derivesFrom(base:RecipeContract):Bool
    return this == base || (extended != null && extended.derivesFrom(base));

  public function isMember(kind:String):Bool {
    final entry = family(kind);
    return entry != null && entry.contract.family.instance == kind;
  }

  static function unit(dimension:String):Null<String> return switch dimension {
    case "length": "mm";
    case "angle": "deg";
    default: null;
  };

  static function scalar(type:ComponentParameterType):ComponentParameterType return switch type {
    case Optional(inner): inner;
    default: type;
  };

  static function fieldType(p:ComponentParameter):Result<String, String> {
    final name = switch scalar(p.type) {
      case Length if (p.unit == "mm"): "quantity:length";
      case Angle if (p.unit == "deg"): "quantity:angle";
      case Scalar: "Float";
      case Count: "Int";
      case Bool: "Bool";
      case Text, Choice(_), CatalogDesignation(_): "String";
      default: return Err('Unsupported parameter type or unit for ${p.name}');
    };
    return Ok(p.type.match(Optional(_)) ? 'Null<$name>' : name);
  }

  static function hints(p:ComponentParameter):ParameterHints {
    final type = scalar(p.type);
    final choices = switch type {
      case Choice(options): options.copy();
      case CatalogDesignation(index): index.designations().copy();
      default: [];
    };
    return new ParameterHints(choices, p.minimum, p.maximum, type.match(CatalogDesignation(_)));
  }

  static function fallback(p:ComponentParameter):Value return switch p.defaultValue {
    case Unset: Nil;
    case Token(text): Text(text);
    case Integer(n): Number(n, "");
    case Boolean(b): Boolean(b);
    case Number(n): Number(n, switch scalar(p.type) {
        case Length: "length";
        case Angle: "angle";
        default: "";
      });
  };

  /** Decode only after schema validation. MachineKit still checks ranges,
      catalog membership and cross-field engineering restrictions. */
  internal static function decode(p:ComponentParameter, value:Value):Result<ComponentValue, String> {
    return switch value {
      case Nil: Ok(Unset);
      case Boolean(b): Ok(Boolean(b));
      case Text(text): Ok(Token(text));
      case Number(n, _) if (scalar(p.type).match(Count)): Ok(Integer(n.toInt()));
      case Number(n, _): Ok(Number(n));
      default: Err('Expected scalar for ${p.name}');
    };
  }

  public static function compile(recipe:ComponentType, ?validation:AssemblyValidation):Result<RecipeContract, String>
    return build(["component" => recipe], false, validation);

  /** Aliases are host-defined HXON identifiers. A document must pin each used
      alias to its generator ID and version before any recipe runs. */
  public static function compileAssembly(recipes:Map<String, ComponentType>,
      ?validation:AssemblyValidation, ?parts:Map<String, String>):Result<RecipeContract, String>
    return build(recipes, true, validation, parts);

  static function declarations(recipe:ComponentType, family:TypeFamily):Result<String, String> {
    final fields:Array<String> = [];
    for (p in recipe.parameters()) {
      if (p.name == family.field) return Err('Reserved component field ${p.name}');
      final name = Json.print(Text(p.name));
      final type = try fieldType(p);
      final defaultField = if (p.defaultValue.match(Unset) && !p.type.match(Optional(_))) ""
        else " default = " + (try TypeFamily.encode(fallback(p), unit));
      fields.push('field $name { type = "$type"$defaultField }');
    }
    final body = fields.join("\n");
    return Ok('block "${family.definition}" { labels = 1 $body }
      block "${family.instance}" { labels = 1 field "type" { type = "String" } $body }');
  }

  static function build(recipes:Map<String, ComponentType>, mixed:Bool,
      validation:Null<AssemblyValidation>, ?parts:Map<String, String>):Result<RecipeContract, String> {
    final names = [for (name in recipes.keys()) name];
    if (names.length == 0 && parts == null) return Err("Missing recipes");
    names.sort((a, b) -> std.Comparison.compare(a, b));
    final root = mixed ? "assembly" : "components";
    final children = ["placement", "fixedMate"];
    final rules:Array<String> = [];
    if (mixed) {
      if (parts != null) {
        children.push("linkedPart");
        children.push("linkedAssembly");
        children.push("faceMate");
        children.push("coaxialMate");
        children.push("prismaticJoint");
        children.push(OccurrencePattern.LINEAR);
        children.push(OccurrencePattern.CIRCULAR);
        for (rule in OccurrencePattern.schemaRules()) rules.push(rule);
        children.push("revoluteJoint");
        rules.push('block "revoluteJoint" {
          labels = 0
          field "mate" { type = "String" }
          field "angle" { type = "quantity:angle" default = 0deg }
          field "lower" { type = "quantity:angle" required = false }
          field "upper" { type = "quantity:angle" required = false }
        }');
        rules.push('block "prismaticJoint" {
          labels = 0
          field "mate" { type = "String" }
          field "position" { type = "quantity:length" default = 0mm }
          field "lower" { type = "quantity:length" required = false }
          field "upper" { type = "quantity:length" required = false }
        }');
        rules.push('block "coaxialMate" {
          labels = 0
          field "parent" { type = "String" }
          field "child" { type = "String" }
          field "axis" { type = "String" }
          field "parentFace" { type = "String" }
          field "childFace" { type = "String" }
          field "entrySide" { type = "String" default = "positive" }
          field "parentEnd" { type = "String" default = "entry" }
          field "childEnd" { type = "String" default = "leading" }
          field "offset" { type = "quantity:length" required = false }
          field "twist" { type = "quantity:angle" required = false }
        }');
        rules.push('block "faceMate" {
          labels = 0
          field "parent" { type = "String" }
          field "child" { type = "String" }
          field "axis" { type = "String" }
          field "side" { type = "String" }
          field "gap" { type = "quantity:length" default = 0mm }
        }');
        rules.push('block "linkedPart" {
          labels = 1
          field "document" { type = "String" }
          field "suppressed" { type = "Bool" default = false }
        }');
        rules.push('block "linkedAssembly" { labels = 1 field "document" { type = "String" } }');
      }
      children.push("recipe");
      rules.push('block "recipe" { labels = 2 field "version" { type = "Int" } }');
    }
    final specs = new Map<String, TypeFamily>();
    final selected = new Map<String, ComponentType>();
    for (name in names) {
      if (!validAlias.matchesWhole(name)) return Err("Invalid recipe alias " + name);
      final family = new TypeFamily(name + "Type", name);
      for (kind in [family.instance, family.definition]) {
        if (kind == root || children.contains(kind)) return Err("Conflicting recipe alias " + name);
        children.push(kind);
      }
      final recipe = recipes.get(name) ?? throw new Exception("Missing recipe");
      if (selected.exists(recipe.id) && selected.get(recipe.id) != recipe)
        return Err("Conflicting assembly recipe " + recipe.id);
      selected.set(recipe.id, recipe);
      specs.set(name, family);
      rules.push(try declarations(recipe, family));
    }
    final allowed = [for (kind in children) Json.print(Text(kind))].join(",");
    final schema = try
      Schema.parse('schema "$root" {
      block "$root" {
        labels = 1
        children = [$allowed]
        field "contract" { type = "String" required = false }
        field "version" { type = "Int" }
      }
      block "placement" {
        labels = 0
        field "member" { type = "String" }
        field "parent" { type = "String" required = false }
        field "x" { type = "quantity:length" default = 0mm }
        field "y" { type = "quantity:length" default = 0mm }
        field "z" { type = "quantity:length" default = 0mm }
        field "roll" { type = "quantity:angle" default = 0deg }
        field "pitch" { type = "quantity:angle" default = 0deg }
        field "yaw" { type = "quantity:angle" default = 0deg }
      }
      block "fixedMate" {
        labels = 0
        field "parent" { type = "String" }
        field "parentConnector" { type = "String" }
        field "child" { type = "String" }
        field "childConnector" { type = "String" }
      }
      ${rules.join("\n")}
    }');
    final contextual = schema.withDefaults((block, key) -> {
      final family = specs.get(block.kind);
      return family == null ? null : family.inherited(schema, block, key, (kind, id) -> [kind, "id_" + id]);
    });
    final result = new RecipeContract(contextual, mixed, validation, parts);
    for (name in names) {
      final family = specs.get(name) ?? throw new Exception("Missing family");
      _ = try family.check(schema);
      final recipe = recipes.get(name) ?? throw new Exception("Missing recipe");
      final metadata = [for (p in recipe.parameters()) p.name => hints(p)];
      final entry = new RecipeFamily(recipe, new ComponentContract(family, contextual, unit,
        key -> metadata.get(key) ?? new ParameterHints()));
      result.families.set(family.instance, entry);
      result.families.set(family.definition, entry);
      result.recipes.set(family.instance, recipe);
    }
    result.linkable = parts != null;
    return Ok(result);
  }
}
