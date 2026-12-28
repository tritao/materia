package machinekit.component;

import machinekit.component.ComponentParameterType.Angle;
import machinekit.component.ComponentParameterType.Choice;
import machinekit.component.ComponentParameterType.Count;
import machinekit.component.ComponentParameterType.Length;
import machinekit.component.ComponentParameterType.Scalar;
import machinekit.component.ComponentValue.Boolean;
import machinekit.component.ComponentValue.Integer;
import machinekit.component.ComponentValue.Number;
import machinekit.component.ComponentValue.Token;
import machinekit.component.ComponentValue.Unset;
import materialkit.MaterialLibrary;
import std.collections.ReadonlyArray;
import std.thread.ThreadLocal;

/** Optional configuration for a `ComponentType` recipe. */
typedef ComponentTypeOptions = {
  ?materialInDesignation:Bool,
  ?bomExcludedInputs:Array<String>,
  ?materialEditable:Bool,
  ?metadataInputs:ComponentValues
}

/** Stable recipe for one kind of single part. */
class ComponentType {
  @:processWide("lock-free monotonic sequence counter via AtomicInt")
  static final nextToken = std.thread.AtomicInt(1);
  /** Only for in-memory caches. Different providers can implement the same saved recipe ID. */
  public final cacheIdentity:Int;
  public private(set) var manufacturingFamily:Null<ComponentFamily>;

  /** False when a typed mechanical input already determines the material. */
  public final materialEditable:Bool;

  /** The inputs as declared, without the material input the generator's default material adds. */
  final declared:Array<ComponentParameter>;
  /** Every input, the material one included; settled on first use (`settle`). */
  var inputs:Array<ComponentParameter> {
    get return settle().inputs;
  }
  final build:(ComponentValues) -> MachineComponent;
  /** The generator before the material input is applied: what material these inputs give by themselves. */
  final naturalBuild:(ComponentValues) -> MachineComponent;
  /** The material the generator gives at the default inputs; settled on first use (`settle`). */
  var defaultMaterial:String {
    get return settle().material;
  }
  final baseline:ComponentValues;
  var settled:Null<{inputs:Array<ComponentParameter>, material:String}> = null;
  final materialInDesignation:Bool;
  final bomExcludedInputs:Array<String>;
  public private(set) var generatorVersion:Int = 1;
  var numberFor:Null<(ComponentValues) -> String>;
  var purchaseKeyFor:Null<(ComponentValues) -> String>;
  var procurementFor:Null<(ComponentValues) -> Procurement>;
  var requirementsFor:Null<(ComponentValues) -> Array<machinekit.component.Procurement.ProcurementRequirement>>;

  /**
   * Mass properties already computed for a component of a recipe, by its `MachineComponent.geometryKey` (which names the
   * recipe). They come from cutting and integrating real solids, and each machine compile builds new component instances,
   * so a per-instance cache never hit across compiles. `MassProperties` never changes, so one value is shared by every such
   * component.
   */
  @:processWide("bounded thread-safe process-wide memo cache")
  public static final masses:machinekit.cache.Memo<MassProperties> =
    machinekit.cache.Memo<MassProperties>("component-masses", 8192);

  /** The recipes whose default part the calling thread is building, outermost first; null before its first. */
  @:threadScoped("per-thread state via ThreadLocal")
  static final settling = ThreadLocal<Array<ComponentType>>();

  public function new(public final id:String,
      inputs:ReadonlyArray<ComponentParameter>,
      build:(ComponentValues) -> MachineComponent,
      final keepDesignation:Bool = false,
      ?options:ComponentTypeOptions) {
    if (id == null || id == "" || inputs == null || build == null) throw "Incomplete component type";
    cacheIdentity = nextToken.fetchAdd(1);
    final editable = options?.materialEditable ?? true;
    this.materialEditable = editable;
    this.materialInDesignation = options?.materialInDesignation ?? false;
    final excluded = options?.bomExcludedInputs;
    this.bomExcludedInputs = excluded == null ? [] : excluded.copy();
    final seen:Map<String, Bool> = [];
    for (input in inputs) {
      if (seen.exists(input.name)) throw 'Duplicate component input "${input.name}"';
      seen.set(input.name, true);
    }
    baseline = ComponentValues();
    final metadataInputs = options?.metadataInputs;
    // Required inputs can have a representative metadata instance without becoming defaults.
    for (input in inputs) {
      final sample = metadataInputs?.get(input.name);
      baseline.set(input.name, sample ?? input.defaultValue);
    }
    final sourceBuild = build;
    declared = inputs.copy();
    if (!editable && seen.exists("material")) throw 'Derived material on "$id" cannot also be an input';
    naturalBuild = sourceBuild;
    this.build = values -> {
      final component = sourceBuild(values);
      // A material left at the recipe's default keeps the model's own: a catalogue row's product material.
      if (editable
        && values.token("material") != defaultMaterial) {
        component.setMaterial(values.token("material"));
      }
      return component;
    };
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
  public function declaredInputs():ReadonlyArray<ComponentParameter> return declared;

  /**
   * The default material and the full input list, from one part built at the default inputs. Built on first use rather
   * than with the recipe, so making a recipe never makes a part. Threads that ask first at the same time each build it, and
   * the first to finish decides; only a build that asks for its own recipe's inputs, on its own thread, is refused.
   */
  function settle():{inputs:Array<ComponentParameter>, material:String} {
    final known = settled;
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
      material = naturalBuild(baseline).materialSpec();
    }
    final all = declared.copy(), named = seenIndex(all, "material");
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
    final raced = settled;
    if (raced != null) return raced;
    final result = {inputs: all, material: material};
    settled = result;
    return result;
  }

  /** Declare the catalogue or drawing identity for this recipe. */
  public function numbered(number:(ComponentValues) -> String):ComponentType {
    if (number == null || numberFor != null) throw 'Part number already defined for "$id"';
    numberFor = number;
    return this;
  }

  /** Increment when the generator changes geometry without an input change. */
  public function versioned(version:Int):ComponentType {
    if (version < 1) throw 'Invalid geometry generator version for "$id"';
    generatorVersion = version;
    return this;
  }

  /** Declare a purchase configuration when placement inputs differ from the purchased item. */
  public function purchaseKeyed(key:(ComponentValues) -> String):ComponentType {
    if (key == null || purchaseKeyFor != null) throw 'Purchase key already defined for "$id"';
    purchaseKeyFor = key;
    return this;
  }

  /** Declare the procurement decision next to the recipe's identity. */
  public function procured(intent:(ComponentValues) -> Procurement):ComponentType {
    if (intent == null || procurementFor != null) throw 'Procurement already defined for "$id"';
    procurementFor = intent;
    return this;
  }

  /** Declare the numeric inputs or ratings used to select an assumed purchase. */
  public function requiring(terms:(ComponentValues) -> Array<machinekit.component.Procurement.ProcurementRequirement>):ComponentType {
    if (terms == null || requirementsFor != null) throw 'Requirements already defined for "$id"';
    requirementsFor = terms;
    return this;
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

  public function procurement(values:ComponentValues):Null<Procurement> return procurementFor == null
    ? null : procurementFor(resolve(values));
  public function requirements(values:ComponentValues):Array<machinekit.component.Procurement.ProcurementRequirement> return requirementsFor
    == null
    ? [] : requirementsFor(resolve(values));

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

  public function attachFamily(family:ComponentFamily):Void {
    if (family.recipe != this || manufacturingFamily != null) throw "Recipe already belongs to a manufacturing family";
    manufacturingFamily = family;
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

  public function key(values:ComponentValues):String return keyFor(values, false);

  /** BOM identity omits recipe inputs that only place or route a physical part. */
  public function bomKey(values:ComponentValues):String return purchaseKeyFor == null
    ? keyFor(values, true) : id + "|" + purchaseKeyFor(resolve(values));

  function keyFor(values:ComponentValues, bom:Bool):String {
    final parts:Array<String> = [];
    for (input in inputs) {
      if (bom && bomExcludedInputs.contains(input.name)) continue;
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
    if (numberFor != null) {
      var number = numberFor(resolve(valuesOf(component)));
      if (!materialInDesignation && component.materialSpec() != naturalMaterial(component))
        number += "-" + MaterialLibrary.fromSpec(component.materialSpec()).toUpperCase();
      return number;
    }
    return (keepDesignation && (materialInDesignation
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
    return naturalBuild(resolve(inputs)).materialSpec();
  }

  static function seenIndex(inputs:Array<ComponentParameter>, name:String):Int {
    for (i in 0...inputs.length) {
      if (inputs[i].name == name) return i;
    }
    return -1;
  }
}
