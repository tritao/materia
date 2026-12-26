package tests;

import app.editor.HxonSchemaInspector;
import app.editor.HxonSchemaInspector.HxonSchemaFieldPolicy;
import archkit.Plan;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.Exception;
import std.document.Document;
import std.expression.Units;
import std.expression.Value;
import std.schema.Schema;

/** Unit tests for the reusable `std.schema`-driven `HxonSchemaInspector`. */
class HxonSchemaInspectorTests {
  static final TEST_SCHEMA =
    'schema "Widget" {
  block "Widget" {
    labels = 1
    children = ["material", "layer", "panel"]
  }
  block "material" {
    labels = 1
  }
  block "layer" {
    labels = 1
  }
  block "panel" {
    labels = 1
    field "width" {
      type = "quantity:length"
      default = 800mm
      description = "Clear panel width."
    }
    field "count" {
      type = "Int"
      default = 2
      description = "Bay count."
    }
    field "ratio" {
      type = "Float"
      default = 1.5
    }
    field "insulated" {
      type = "Bool"
      default = false
    }
    field "note" {
      type = "String"
      default = ""
    }
    field "face" {
      type = "String"
      values = ["", "north", "east", "south", "west"]
      default = ""
      description = "Cardinal facing."
    }
    field "finish" {
      type = "Null<reference:material>"
      required = false
      description = "Surface material block."
    }
  }
}';

  static final TEST_DOC =
    'Widget "Root" #r0 {
  defaults panel { width = 1200mm insulated = true }
  material "Oak" #m1 { }
  material "Steel" #m2 { }
  layer "Core" #l1 { }
  panel "Explicit" #p1 {
    width = 1500mm
    count = 4
    ratio = 2.25
    face = "east"
    finish = #m1
    note = "Front"
  }
  panel "Defaults" #p2 {
    width = 500mm + 400mm
  }
}';

  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function findBySuffix(list:Array<PropertyDescriptor>, suffix:String):PropertyDescriptor {
    for (item in list) if (item.id.endsWith(suffix)) return item;
    throw new Exception("Missing descriptor ending with " + suffix);
  }

  static function testSchemaControlMapping():Void {
    final schema = Schema.parse(TEST_SCHEMA).unwrap();
    final ctx = Units.metricMm();
    final doc = Document.parse(TEST_DOC).unwrap();
    final model = schema.validate(doc, ctx, b -> b.kind + ".id_" + (b.id ?? "")).unwrap();

    final p1 = doc.byId("p1") ?? throw new Exception("Missing #p1");
    var lastCommitField = "";
    var lastCommitValue:Null<Value> = null;
    var lastResetField = "";

    final policy = new HxonSchemaFieldPolicy(schema, doc, model, ctx, b -> b.kind + ".id_" + (b.id ?? ""),
      (_, name, rule, value) -> {
        lastCommitField = name;
        lastCommitValue = HxonSchemaInspector.toExpressionValue(rule, value);
        return PropertyEditResult.Applied;
      });
    policy.onReset = (_, name, _) -> lastResetField = name;

    final descriptors = HxonSchemaInspector.blockDescriptors(p1, policy);

    // quantity:length -> Float with mm unit and description + overrides-defaults provenance
    final width = findBySuffix(descriptors, ".width");
    check(width.type == PropertyType.Float, "quantity:length maps to Float");
    check(width.unit == "mm", "quantity:length resolves mm unit, got " + width.unit);
    check(width.step == 10.0, "quantity:length defaults to 10mm step");
    check(PropertyValue.same(width.readValue(), PropertyValue.Float(1500.0)), "reads 1500mm");
    final widthDesc = width.description ?? "";
    check(widthDesc.contains("Clear panel width."), "includes schema description: " + widthDesc);
    check(widthDesc.contains("Overrides defaults panel"), "reports defaults override: " + widthDesc);
    check(width.modified != null && width.modified(), "explicit field over default is marked modified");
    check(width.reset != null && width.defaultValue != null, "explicit optional field exposes reset");
    if (width.reset != null) width.reset();
    check(lastResetField == "width", "reset invokes onReset callback");

    // values = [...] -> choice dropdown with "" mapped to "none"
    final face = findBySuffix(descriptors, ".face");
    check(face.type == PropertyType.Enum, "values rule maps to Enum");
    check([for (o in face.options) o.key].join(",") == "none,north,east,south,west",
      "dropdown preserves schema order and maps empty string to none");
    check(PropertyValue.same(face.readValue(), PropertyValue.Enum("east")), "reads current choice");
    check((face.description ?? "").contains("Cardinal facing."), "dropdown carries schema description");

    // reference:KIND -> kind-filtered block picker (only material blocks, not layer #l1!)
    final finish = findBySuffix(descriptors, ".finish");
    check(finish.type == PropertyType.Enum, "reference:material maps to Enum picker");
    final refKeys = [for (o in finish.options) o.key].join(",");
    check(refKeys == "none,m1,m2", "reference picker filters strictly by kind: " + refKeys);
    check(finish.options[1].label == "Oak #m1", "reference label formats name + #id: " + finish.options[1].label);
    check(PropertyValue.same(finish.readValue(), PropertyValue.Enum("m1")), "reads referenced block id");

    // Bool (inherited from defaults panel!), Int, Float, String
    final insulated = findBySuffix(descriptors, ".insulated");
    check(insulated.type == PropertyType.Bool, "Bool maps to Bool");
    check(PropertyValue.same(insulated.readValue(), PropertyValue.Bool(true)), "reads defaults Bool value");
    check(insulated.label.contains("(defaults)"), "defaults provenance subtle label: " + insulated.label);
    check((insulated.description ?? "").contains("Inherited from defaults panel"),
      "defaults provenance description: " + (insulated.description ?? ""));
    check(insulated.reset == null, "non-explicit field does not show reset");

    final count = findBySuffix(descriptors, ".count");
    check(count.type == PropertyType.Int && PropertyValue.same(count.readValue(), PropertyValue.Int(4)),
      "Int maps to Int");

    final ratio = findBySuffix(descriptors, ".ratio");
    check(ratio.type == PropertyType.Float && PropertyValue.same(ratio.readValue(), PropertyValue.Float(2.25)),
      "Float maps to Float");

    final note = findBySuffix(descriptors, ".note");
    check(note.type == PropertyType.Text && PropertyValue.same(note.readValue(), PropertyValue.Text("Front")),
      "String maps to Text");

    // Verify commit round-trip through PropertyBinding
    final ed = new EditorDocument("hxon-schema-inspector-test");
    final widthBinding = new PropertyBinding(width, new CommandContext(ed));
    check(widthBinding.apply(PropertyValue.Float(1800.0)).isApplied(), "width commit applied");
    check(lastCommitField == "width", "committed width");
    final committedWidth = lastCommitValue;
    check(committedWidth != null && committedWidth.match(Number(1800.0, "length")), "preserves length dimension");

    final finishBinding = new PropertyBinding(finish, new CommandContext(ed));
    check(finishBinding.apply(PropertyValue.Enum("none")).isApplied(), "clearing optional ref applied");
    final clearedRef = lastCommitValue;
    check(clearedRef != null && clearedRef.match(Nil), "none on reference converts to Nil");

    // Formula & schema-default provenance on #p2
    final p2 = doc.byId("p2") ?? throw new Exception("Missing #p2");
    final p2Descriptors = HxonSchemaInspector.blockDescriptors(p2, policy);
    final formulaWidth = findBySuffix(p2Descriptors, ".width");
    check(formulaWidth.readOnly, "formula field is read-only");
    check(formulaWidth.label.contains("(fx)"), "formula field gets (fx) indicator");
    check((formulaWidth.description ?? "").contains("Formula"), "formula provenance in description");
    final defaultCount = findBySuffix(p2Descriptors, ".count");
    check(defaultCount.label.contains("(default)"), "schema default indicator: " + defaultCount.label);
    check((defaultCount.description ?? "").contains("Schema default"),
      "schema default provenance: " + (defaultCount.description ?? ""));

    // Reusable renderer produces a valid PropertyInspector View
    final view = HxonSchemaInspector.render(descriptors, label: "Panel");
    check(view != null, "render returns a PropertyInspector view");
  }

  static function testBuildingSchemaProvenanceAndReset():Void {
    final source =
      'Building "House" #1 {
  exterior = #e0 partition = #e0
  defaults space { use = "room" }
  assembly "Wall" #e0 { layer "Core" #e01 { thickness = 200mm } }
  assembly "Tiles" #e2 { layer "Tile" #e21 { thickness = 10mm } }
  level "Ground" #10 {
    elevation = 0mm height = 3m slab = 200mm
    space "Kitchen" #a1 { use = "kitchen" x = 0m y = 0m width = 4m depth = 3m floorFinish = #e2 }
  }
}';
    var plan = Plan.load(source).unwrap();
    final schema = Plan.schema().unwrap();
    function buildSpaceDescriptors():Array<PropertyDescriptor> {
      final block = plan.binding.document.byId("a1") ?? throw new Exception("Missing #a1");
      final policy = new HxonSchemaFieldPolicy(schema, plan.binding.document, plan.binding.model, plan.binding.context,
        b -> b.kind + ".id_" + (b.id ?? ""), (_, _, _, _) -> PropertyEditResult.Applied) {onReset = (b, name, _) -> {
          final field = b.field(name);
          if (field == null) return;
          final nextDoc = plan.binding.document.removeField(field).unwrap();
          final nextBinding = plan.binding.rebind(nextDoc).unwrap();
          plan = plan.edited(nextBinding).unwrap();
        }
      };
      return HxonSchemaInspector.blockDescriptors(block, policy);
    }

    final props = buildSpaceDescriptors();
    final useProp = findBySuffix(props, ".use");
    check((useProp.description ?? "").contains("Overrides defaults space"),
      "Building schema surfaces defaults provenance: " + (useProp.description ?? ""));
    check(useProp.reset != null, "Building schema exposes reset for explicit optional field");
    final floorFinish = findBySuffix(props, ".floorFinish");
    check(floorFinish.type == PropertyType.Enum, "reference:assembly maps to kind-filtered picker");
    check([for (o in floorFinish.options) o.key].join(",") == "none,e0,e2",
      "assembly picker lists only assembly blocks: " + [for (o in floorFinish.options) o.key].join(","));
    if (useProp.reset != null) useProp.reset();
    final afterProps = buildSpaceDescriptors();
    final afterUse = findBySuffix(afterProps, ".use");
    check(PropertyValue.same(afterUse.readValue(), PropertyValue.Text("room"))
      || PropertyValue.same(afterUse.readValue(), PropertyValue.Enum("room")),
      "resetting space.use restores defaults space value 'room'");
    check((afterUse.description ?? "").contains("Inherited from defaults space"),
      "after reset, provenance shows defaults space: " + (afterUse.description ?? ""));
  }

  public static function run():Void {
    testSchemaControlMapping();
    testBuildingSchemaProvenanceAndReset();
  }
}
