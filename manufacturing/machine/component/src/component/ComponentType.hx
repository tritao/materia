package materia.machine.component;

import materia.machine.component.ComponentParameterType.Angle;
import materia.machine.component.ComponentParameterType.Choice;
import materia.machine.component.ComponentParameterType.Count;
import materia.machine.component.ComponentParameterType.Length;
import materia.machine.component.ComponentParameterType.Scalar;
import materia.machine.component.ComponentValue.Boolean;
import materia.machine.component.ComponentValue.ComponentValue;
import materia.machine.component.ComponentValue.Integer;
import materia.machine.component.ComponentValue.Number;
import materia.machine.component.ComponentValue.Token;
import materia.machine.component.ComponentValue.Unset;
import materia.machine.component.Procurement.ProcurementRequirement;
import materia.material.MaterialLibrary;
import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;
import std.thread.Once;
import std.thread.ThreadLocal;

/** Optional configuration for a `ComponentType` recipe. */
typedef ComponentTypeOptions = {
  ?materialInDesignation:Bool,
  ?bomExcludedInputs:ReadonlyArray<String>,
  ?materialEditable:Bool,
  ?metadataInputs:ComponentValues,
  /** The values `key` and `bomKey` name a part by, from its resolved ones: a digest in place of a long payload, say. */
  ?identityValues:(ComponentValues) -> ComponentValues
}

/** What a recipe declares besides its inputs and generator (`ComponentType.numbered` and the like). */
private struct RecipeTerms {
  public final generatorVersion:Int = 1;
  public final numberFor:Null<(ComponentValues) -> String> = null;
  public final purchaseKeyFor:Null<(ComponentValues) -> String> = null;
  public final procurementFor:Null<(ComponentValues) -> Procurement> = null;
  public final requirementsFor:Null<(ComponentValues) -> Array<ProcurementRequirement>> = null;
  public final family:Null<ComponentFamily> = null;
}

/** What the part built at a recipe's default inputs decides. */
private typedef SettledInputs = {
  /** Every input, the material one included. */
  final inputs:ReadonlyArray<ComponentParameter>;
  /** The material the generator gives at the default inputs. */
  final material:String;
}

/** The inputs and generator of a recipe, which every recipe made from it by declaring more terms shares. */
private class RecipeSource {
  @:processWide("lock-free monotonic sequence counter via AtomicInt")
  static final nextToken = std.thread.AtomicInt(1);

  /** The recipes whose default part the calling thread is building, outermost first; null before its first. */
  @:threadScoped("per-thread state via ThreadLocal")
  static final settling = ThreadLocal<Array<RecipeSource>>();

  public final cacheIdentity:Int = nextToken.fetchAdd(1);
  public final materialEditable:Bool;
  public final materialInDesignation:Bool;
  public final bomExcludedInputs:ReadonlyArray<String>;
  public final identityValues:Null<(ComponentValues) -> ComponentValues>;
  /** The inputs as declared, without the material input the generator's default material adds. */
  public final declared:ReadonlyArray<ComponentParameter>;
  final baseline:ReadonlyMap<String, ComponentValue>;
  final settled = Once<SettledInputs>();

  public function new(final id:String,
      inputs:ReadonlyArray<ComponentParameter>,
      public final naturalBuild:(ComponentValues) -> MachineComponent,
      ?options:ComponentTypeOptions) {
    materialEditable = options?.materialEditable ?? true;
    materialInDesignation = options?.materialInDesignation ?? false;
    bomExcludedInputs = options?.bomExcludedInputs?.copy() ?? [];
    identityValues = options?.identityValues;
    final seen:Map<String, Bool> = [];
    for (input in inputs) {
      if (seen.exists(input.name)) throw 'Duplicate component input "${input.name}"';
      seen.set(input.name, true);
    }
    if (!materialEditable && seen.exists("material")) throw 'Derived material on "$id" cannot also be an input';
    declared = inputs.copy();
    final metadataInputs = options?.metadataInputs;
    final samples:Map<String, ComponentValue> = [];
    // Required inputs can have a representative metadata instance without becoming defaults.
    for (input in inputs) samples.set(input.name, metadataInputs?.get(input.name) ?? input.defaultValue);
    baseline = samples;
  }

  /**
   * The default material and the full input list, from one part built at the default inputs. Built on first use rather
   * than with the recipe, so making a recipe never makes a part. Threads that ask first at the same time each build it, and
   * the first to finish decides; only a build that asks for its own recipe's inputs, on its own thread, is refused.
   */
  public function settle():SettledInputs {
    final known = settled.getOrNull();
    if (known != null) return known;
    var building = settling.value;
    if (building == null) {
      building = [];
      settling.value = building;
    }
    if (building.contains(this))
      throw 'Component type "$id": building its default part asked for the full input list, which that part decides';
    building.push(this);
    var material:String;
    {
      defer building.pop();
      final values = ComponentValues();
      for (name => value in baseline) values.set(name, value);
      material = naturalBuild(values).materialSpec();
    }
    final all = declared.copy();
    final named = all.findIndex(input -> input.name == "material");
    if (materialEditable
      && named < 0) {
      all.push(ComponentParameter("material", Choice(MaterialLibrary.specs()), Token(material)));
    }
    else if (materialEditable) {
      final given = switch all[named].defaultValue {
        case Token(spec):
          spec;
        default:
          "";
      };
      if (given != material) throw 'Component type "$id" material default differs from its generator';
    }
    // The part is built outside `settled`, whose lock would make a second thread wait for the first one's build.
    return settled.get(() -> {inputs: all, material: material});
  }
}

/** A recipe made from another by declaring one more term. */
private class RecipeDerivation {
  public function new(public final source:RecipeSource, public final terms:RecipeTerms) {}
}

/**
 * Stable recipe for one kind of single part. A recipe never changes once made, so any number of threads can share one:
 * `numbered`, `procured` and the like each answer a new recipe with the term added, and leave this one as it was.
 */
final class ComponentType implements MustUse {
  /**
   * Only for in-memory caches. Different providers can implement the same saved recipe ID. Recipes that differ only in the
   * terms declared on them build the same parts, and share one.
   */
  public final cacheIdentity:Int;
  /** The family whose manufacturing variants this recipe makes, if any (`inFamily`). */
  public final manufacturingFamily:Null<ComponentFamily>;
  /** False when a typed mechanical input already determines the material. */
  public final materialEditable:Bool;
  public final generatorVersion:Int;

  final source:RecipeSource;
  final terms:RecipeTerms;
  /** Every input, the material one included; settled on first use (`RecipeSource.settle`). */
  var inputs:ReadonlyArray<ComponentParameter> {
    get return source.settle().inputs;
  }
  /** The material the generator gives at the default inputs; settled on first use (`RecipeSource.settle`). */
  var defaultMaterial:String {
    get return source.settle().material;
  }

  /**
   * Mass properties already computed for a component of a recipe, by its `MachineComponent.geometryKey` (which names the
   * recipe). They come from cutting and integrating real solids, and each machine compile builds new component instances,
   * so a per-instance cache never hit across compiles. `MassProperties` never changes, so one value is shared by every such
   * component.
   */
  @:processWide("bounded thread-safe process-wide memo cache")
  public static final masses:materia.machine.cache.Memo<MassProperties> =
    materia.machine.cache.Memo<MassProperties>("component-masses", 8192);

  public function new(public final id:String,
      inputs:ReadonlyArray<ComponentParameter>,
      build:(ComponentValues) -> MachineComponent,
      final keepDesignation:Bool = false,
      ?options:ComponentTypeOptions,
      ?derivation:RecipeDerivation) {
    if (id == null || id == "" || inputs == null || build == null) throw "Incomplete component type";
    source = derivation?.source ?? RecipeSource(id, inputs, build, options);
    terms = derivation?.terms ?? RecipeTerms();
    cacheIdentity = source.cacheIdentity;
    materialEditable = source.materialEditable;
    manufacturingFamily = terms.family;
    generatorVersion = terms.generatorVersion;
  }

  /** This recipe with `terms` in place of its own; both build the same parts. */
  function declaring(terms:RecipeTerms):ComponentType
    return ComponentType(id, source.declared, source.naturalBuild, keepDesignation, null,
      RecipeDerivation(source, terms));

  function build(values:ComponentValues):MachineComponent {
    final component = source.naturalBuild(values);
    // A material left at the recipe's default keeps the model's own: a catalogue row's product material.
    if (materialEditable
      && values.token("material") != defaultMaterial) {
      component.setMaterial(values.token("material"));
    }
    return component;
  }

  /**
   * Whether `create()` with no values makes a part: false when an input has no default (a cast insert's role comes from the
   * source part it is cast for), so such a recipe is only made from given values.
   */
  public function hasDefaultPart():Bool {
    for (parameter in parameters()) {
      if (parameter.defaultValue.match(Unset)) {
        return false;
      }
    }
    return true;
  }

  public function parameters():ReadonlyArray<ComponentParameter> return inputs;

  /**
   * The inputs as declared, without the material input: what a part's own construction may read. They never build a part,
   * so a part that asks for its recipe while being built (its recording declares these inputs) does not build itself again.
   */
  public function declaredInputs():ReadonlyArray<ComponentParameter> return source.declared;

  /** Declare the catalogue or drawing identity for this recipe. */
  public function numbered(number:(ComponentValues) -> String):ComponentType {
    if (number == null || terms.numberFor != null) throw 'Part number already defined for "$id"';
    return declaring(terms.with(numberFor: number));
  }

  /** Increment when the generator changes geometry without an input change. */
  public function versioned(version:Int):ComponentType {
    if (version < 1) throw 'Invalid geometry generator version for "$id"';
    return declaring(terms.with(generatorVersion: version));
  }

  /** Declare a purchase configuration when placement inputs differ from the purchased item. */
  public function purchaseKeyed(key:(ComponentValues) -> String):ComponentType {
    if (key == null || terms.purchaseKeyFor != null) throw 'Purchase key already defined for "$id"';
    return declaring(terms.with(purchaseKeyFor: key));
  }

  /** Declare the procurement decision next to the recipe's identity. */
  public function procured(intent:(ComponentValues) -> Procurement):ComponentType {
    if (intent == null || terms.procurementFor != null) throw 'Procurement already defined for "$id"';
    return declaring(terms.with(procurementFor: intent));
  }

  /** Declare the numeric inputs or ratings used to select an assumed purchase. */
  public function requiring(requirements:(ComponentValues) -> Array<ProcurementRequirement>):ComponentType {
    if (requirements == null || terms.requirementsFor != null) throw 'Requirements already defined for "$id"';
    return declaring(terms.with(requirementsFor: requirements));
  }

  /** Select the recipe's explicit numeric requirements and their bounds. */
  public function requiringInputs(nominal:Array<String>, ?minimum:Array<String>, ?maximum:Array<String>):ComponentType {
    final selected:Array<{parameter:ComponentParameter, bound:String}> = [];
    final seen:Map<String, Bool> = [];
    function append(names:Null<Array<String>>, bound:String):Void {
      if (names == null) return;
      for (name in names) {
        if (seen.exists(name)) throw 'Duplicate requirement input "$name" for "$id"';
        seen.set(name, true);
        var found:Null<ComponentParameter> = null;
        for (parameter in inputs) {
          if (parameter.name == name) found = parameter;
        }
        if (found == null) throw 'Unknown requirement input "$name" for "$id"';
        switch found.type {
          case Scalar | Length | Angle | Count:
          case Choice(_) | Bool if (bound == "nominal"):
          default: throw 'Requirement input "$name" has an unsupported type or bound';
        }
        selected.push({parameter: found, bound: bound});
      }
    }
    append(nominal, "nominal");
    append(minimum, "min");
    append(maximum, "max");
    if (selected.length == 0) throw 'No requirement inputs declared for "$id"';
    return requiring(v -> [for (selection in selected) {
      final parameter = selection.parameter;
      final unit = parameter.unit ?? "count";
      switch v.get(parameter.name) {
        case Token(value): Procurement.ProcurementCodec.choice(parameter.name, value);
        case Boolean(value): Procurement.ProcurementCodec.choice(parameter.name, value ? "true" : "false");
        case Number(value):
          switch selection.bound {
            case "min": Procurement.ProcurementCodec.requirement(parameter.name, unit, value);
            case "max": Procurement.ProcurementCodec.requirement(parameter.name, unit, null, value);
            default: Procurement.ProcurementCodec.requirement(parameter.name, unit, null, null, value);
          }
        case Integer(value):
          switch selection.bound {
            case "min": Procurement.ProcurementCodec.requirement(parameter.name, unit, value);
            case "max": Procurement.ProcurementCodec.requirement(parameter.name, unit, null, value);
            default: Procurement.ProcurementCodec.requirement(parameter.name, unit, null, null, value);
          }
        default: throw 'Missing requirement input "${parameter.name}"';
      }
    }]);
  }

  public function procurement(values:ComponentValues):Null<Procurement> {
    final intent = terms.procurementFor;
    return intent == null ? null : intent(resolve(values));
  }

  public function requirements(values:ComponentValues):Array<ProcurementRequirement> {
    final required = terms.requirementsFor;
    return required == null ? [] : required(resolve(values));
  }

  public function label():String {
    final parts = id.split(".");
    final last = parts.length == 0 ? id : parts[parts.length - 1];
    final words = last.split("-").join(" ");
    if (words == "") return "";
    final second = words.indexAfter(words.startIndex());
    return words.slice(words.startIndex(), second).toUpperCase() + words.slice(second);
  }

  public function matches(component:MachineComponent):Bool return component.componentType() == this;

  public function defaults():ComponentValues return resolve(null);

  public function resolve(?overrides:ComponentValues):ComponentValues return ComponentRecipeSupport.resolve(inputs,
    overrides,
    false);

  /** This recipe as `family`'s own: `create` checks and locks the material of the variant it makes. */
  internal function inFamily(family:ComponentFamily):ComponentType {
    if (manufacturingFamily != null) throw "Recipe already belongs to a manufacturing family";
    return declaring(terms.with(family:));
  }

  public function create(?values:ComponentValues):MachineComponent {
    final resolved = resolve(values);
    final component = build(resolved);
    if (manufacturingFamily != null) {
      final variant = manufacturingFamily.variant(resolved.token(manufacturingFamily.variantParameter));
      if (component.materialSpec() != variant.material) throw "Component material differs from manufacturing variant";
      component.lockManufacturingMaterial(variant.material);
    }
    return component;
  }

  public function valuesOf(component:MachineComponent):ComponentValues {
    if (!matches(component)) throw 'Component is not type "$id"';
    return component.values();
  }

  public function key(values:ComponentValues):String return keyFor(identity(values), false);

  /** BOM identity omits recipe inputs that only place or route a physical part. */
  public function bomKey(values:ComponentValues):String {
    final named = identity(values);
    final purchased = terms.purchaseKeyFor;
    return purchased == null ? keyFor(named, true) : id + "|" + purchased(resolve(named));
  }

  function identity(values:ComponentValues):ComponentValues {
    final named = source.identityValues;
    return named == null ? values : named(resolve(values));
  }

  function keyFor(values:ComponentValues, bom:Bool):String {
    final parts:Array<String> = [];
    for (input in inputs) {
      if (bom && source.bomExcludedInputs.contains(input.name)) continue;
      var value = values?.get(input.name);
      if (value == null) value = input.defaultValue;
      if (input.name == "material" && switch value {
        case Token(spec):
          spec == defaultMaterial;
        default:
          false;
      }) {
        continue;
      }
      final text = switch value {
        case Unset:
          "unset";
        case Number(number):
          ComponentNumberKey.encode(number);
        case Integer(integer):
          '$integer';
        case Boolean(flag):
          flag ? "true" : "false";
        case Token(token):
          token;
        case null:
          throw 'Missing component input "${input.name}"';
      };
      parts.push('${input.name}:${text.byteLength()}:$text');
    }
    return id + "|" + parts.join("|");
  }

  /** Keep authored numbers stable and distinguish an independently edited material. */
  public function partNumber(component:MachineComponent):String {
    final numbered = terms.numberFor;
    if (numbered != null) {
      var number = numbered(resolve(valuesOf(component)));
      if (!source.materialInDesignation && component.materialSpec() != naturalMaterial(component))
        number += "-" + MaterialLibrary.fromSpec(component.materialSpec()).toUpperCase();
      return number;
    }
    return (keepDesignation && (source.materialInDesignation
      || component.materialSpec() == naturalMaterial(component))) ? component.designation : key(valuesOf(component));
  }

  function naturalMaterial(component:MachineComponent):String {
    if (component.materialSpec() == defaultMaterial) return defaultMaterial;
    final values = valuesOf(component);
    final inputs = ComponentValues();
    for (name in values.names()) {
      if (name != "material") {
        final val = values.get(name);
        if (val != null) inputs.set(name, val);
      }
    }
    return source.naturalBuild(resolve(inputs)).materialSpec();
  }
}
