package tests;

import app.editor.blueprint.HxonSchemaInspector;
import app.editor.blueprint.HxonSchemaInspector.HxonSchemaFieldPolicy;
import archkit.Plan;
import haxeon.ui.core.Command.CommandContext;
import haxeon.ui.editing.EditorDocument;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyDescriptor;
import haxeon.ui.properties.PropertyDescriptor.PropertyEditResult;
import haxeon.ui.properties.PropertyInspector;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.properties.PropertyValue.PropertyType;
import std.Exception;
import std.document.Block;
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
    for (item in list) {
      if (item.id.endsWith(suffix)) return item;
    }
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

    // Reusable renderer produces a valid PropertyInspector instance
    final view:PropertyInspector = HxonSchemaInspector.render(descriptors, label: "Panel");
    check(view != null, "render returns a PropertyInspector view");
  }

  static function testPolicyHooksAndAnyType():Void {
    final anySchema =
      Schema.parse('schema "PartLike" {
  block "PartLike" {
    labels = 1
    children = ["material", "param"]
  }
  block "material" {
    labels = 1
    field "grade" { type = "String" default = "standard" }
  }
  block "param" {
    labels = 1
    field "value" { type = "Any" required = false description = "Dynamic typed parameter." }
    field "spacing" { type = "quantity:length" default = 400mm }
    field "finish" { type = "Null<reference:material>" required = false }
  }
}')
      .unwrap();
    final ctx = Units.metricMm();
    final doc =
      Document.parse('PartLike "Root" #r0 {
  material "Oak" #m1 { grade = "finish" }
  material "Steel" #m2 { grade = "structural" }
  param "Reach" #p1 { value = 60mm spacing = 450mm finish = #m1 }
  param "Flag" #p2 { value = true }
  param "Label" #p3 { value = "front" }
}')
      .unwrap();
    final keyFn = (b:Block) -> b.kind + ".id_" + (b.id ?? "");
    final model = anySchema.validate(doc, ctx, keyFn).unwrap();

    final p1 = doc.byId("p1") ?? throw new Exception("Missing #p1");
    final policy = new HxonSchemaFieldPolicy(anySchema, doc, model, ctx, keyFn,
      (_, _, _, _) -> PropertyEditResult.Applied) {fieldOrder = (_, _) -> [
        "finish",
        "spacing",
        "value"
      ],
      descriptorIdFor = (b, name, _) -> "custom." + (b.id ?? "") + "." + name,
      descriptionFor = (_, name, _, _, _, base) -> name == "spacing" ? ((base ?? "") + " [custom]") : base,
      unitFor = (_, name, _) -> name == "spacing" ? "" : null,
      noneLabelFor = (_, _, _) -> "No material",
      referenceFilter = (_, _, _, c) -> switch c.field("grade")?.expression {
        case Text("finish"): true;
        default: false;
      },
        referenceLabelFor = (_, _, _, c) -> (c.labels[0]) + " (filtered)"};

    final descriptors = HxonSchemaInspector.blockDescriptors(p1, policy);
    check(descriptors.length == 3, "emitted all 3 fields");
    check([for (d in descriptors) d.id].join(",") == "custom.p1.finish,custom.p1.spacing,custom.p1.value",
      "fieldOrder and descriptorIdFor applied: " + [for (d in descriptors) d.id].join(","));

    // Filtered reference picker with custom none & candidate labels
    final finish = descriptors[0];
    check([for (o in finish.options) o.key].join(",") == "none,m1",
      "referenceFilter excluded #m2: " + [for (o in finish.options) o.key].join(","));
    check(finish.options[0].label == "No material", "noneLabelFor applied: " + finish.options[0].label);
    check(finish.options[1].label == "Oak (filtered)", "referenceLabelFor applied: " + finish.options[1].label);

    // unitFor returning "" omits unit suffix; descriptionFor augments caption
    final spacing = descriptors[1];
    check(spacing.unit == null, "unitFor returning empty string suppresses unit suffix");
    check((spacing.description ?? "").contains("[custom]"), "descriptionFor applied: " + (spacing.description ?? ""));

    // type = "Any" infers Float + mm unit for Number(_, "length"), Bool for Boolean, Text for Text
    final lengthParam = descriptors[2];
    check(lengthParam.type == PropertyType.Float && lengthParam.unit == "mm"
      && PropertyValue.same(lengthParam.readValue(), PropertyValue.Float(60.0)),
      "Any length value maps to Float with mm unit");

    final p2 = doc.byId("p2") ?? throw new Exception("Missing #p2");
    final boolParam = HxonSchemaInspector.singleField(p2, "value", policy) ?? throw new Exception("Missing #p2.value");
    check(boolParam.type == PropertyType.Bool && PropertyValue.same(boolParam.readValue(), PropertyValue.Bool(true)),
      "Any Bool value maps to Bool via singleField");

    final p3 = doc.byId("p3") ?? throw new Exception("Missing #p3");
    final textParam = HxonSchemaInspector.singleField(p3, "value", policy) ?? throw new Exception("Missing #p3.value");
    check(textParam.type == PropertyType.Text
      && PropertyValue.same(textParam.readValue(), PropertyValue.Text("front")),
      "Any Text value maps to Text via singleField");

    // readOnlyRow helper
    final note = HxonSchemaInspector.readOnlyRow("derived.area", "Area", "12 m²", "Measurements", "Net usable area");
    check(note.readOnly && note.category == "Measurements" && note.description == "Net usable area"
      && PropertyValue.same(note.readValue(), PropertyValue.Text("12 m²")),
      "readOnlyRow creates read-only text descriptor");
  }

  static function testAdoptedBuildingSchemaFields():Void {
    final source =
      'Building "House" #1 {
  exterior = #e0 partition = #e0
  defaults wall { steelRoofHead = true studSpacing = 600mm }
  defaults space { floorFinish = #e2 }
  assembly "Wall" #e0 {
    steelAssembly = "ExteriorWithEPS60"
    steelCore = 153mm
    steelPreset = "C150S41"
    steelTrack = "U153S41"
  }
  assembly "Tiles" #e2 { layer "Tile" #e21 { thickness = 10mm } }
  doorType "Entry" #dt1 { width = 900mm height = 2100mm }
  doorType "Service" #dt2 { width = 800mm height = 2100mm }
  wall "North" #w1 {
    owner = #a1 face = "north"
    steelPreset = "C150S41"
    steelRoofHead = false
    studSpacing = 450mm
  }
  wall "South" #w2 {
    owner = #a1 face = "south"
    steelRoofHead = false
    door "Front" #d1 { along = 2m width = 900mm height = 2100mm type = #dt1 }
  }
  terrain "Site" #t0 {
    originE = 0mm originN = 0mm datum = 0mm interval = 500mm
    importDXF "Survey.dxf" #dx1 {
      units = "m"
      dxfLayer "MARKS" { role = "points" }
      dxfLayer "NOTES" { role = "ignore" }
    }
    surveyPoint "P1" #sp1 { easting = 0m northing = 0m elevation = 0mm }
    surveyPoint "P2" #sp2 { easting = 10m northing = 0m elevation = 0mm }
    surveyPoint "P3" #sp3 { easting = 0m northing = 10m elevation = 0mm }
  }
  level "Ground" #10 {
    elevation = 0mm height = 3m slab = 200mm
    space "Kitchen" #a1 { use = "kitchen" x = 0m y = 0m width = 6m depth = 4m }
  }
  roof "Roof" #rf1 { level = #10 form = "gable" ridge = "y" pitch = 20 overhang = 300mm thickness = 200mm }
}';
    var plan = Plan.load(source, framingkit.authoring.FramingAuthoring.extension()).unwrap();
    function blockKey(b:Block):String return plan.binding.key(b) ?? plan.binding.path(b);
    function resetField(b:Block, name:String):Void {
      final field = b.field(name);
      if (field == null) return;
      final nextDoc = plan.binding.document.removeField(field).unwrap();
      final nextBinding = plan.binding.rebind(nextDoc).unwrap();
      plan = plan.edited(nextBinding).unwrap();
    }

    // 1. FramingInspector wall fields (fieldOrder + descriptorIdFor + provenance + reset-to-default)
    final wall = plan.binding.document.byId("w1") ?? throw new Exception("Missing #w1");
    final framingPolicy = new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model,
      plan.binding.context, blockKey, (_, _, _, _) -> PropertyEditResult.Applied) {referencePickers = false,
      fieldOrder = (_, _) -> ["steelPreset", "steelTrack", "steelRoofHead"],
      includeField = (_, name, _) -> name == "steelPreset" || name == "steelTrack" || name == "steelRoofHead",
      descriptorIdFor = (_, name, _) -> switch name {
        case "steelPreset": "steel.preset";
        case "steelTrack": "steel.track";
        default: "steel.roofHead";
      },
        categoryFor = (_, _, _) -> "Steel framing",
        onReset = (b, name, _) -> resetField(b, name)};
    final framingProps = HxonSchemaInspector.blockDescriptors(wall, framingPolicy);
    check([for (p in framingProps) p.id].join(",") == "steel.preset,steel.track,steel.roofHead",
      "FramingInspector field order & IDs preserved");
    final roofHead = framingProps[2];
    check(PropertyValue.same(roofHead.readValue(), PropertyValue.Bool(false)), "reads explicit steelRoofHead=false");
    check((roofHead.description ?? "").contains("Overrides defaults wall"),
      "steelRoofHead surfaces defaults wall provenance: " + (roofHead.description ?? ""));
    check(roofHead.reset != null, "explicit steelRoofHead exposes reset");
    if (roofHead.reset != null) roofHead.reset();
    final wallAfterReset = plan.binding.document.byId("w1") ?? throw new Exception("Missing #w1 after reset");
    final roofHeadAfter = HxonSchemaInspector.singleField(wallAfterReset, "steelRoofHead",
      new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model, plan.binding.context,
      blockKey, (_, _, _, _) -> PropertyEditResult.Applied)) ?? throw new Exception("Missing steelRoofHead");
    check(PropertyValue.same(roofHeadAfter.readValue(), PropertyValue.Bool(true)),
      "resetting steelRoofHead restores defaults wall=true");
    check((roofHeadAfter.description ?? "").contains("Inherited from defaults wall"),
      "post-reset provenance reports defaults wall");

    // 2. LgsWorkbench studSpacing (unitFor="" avoids duplicate (mm), preserves provenance & reset)
    final spacingPolicy = new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model,
      plan.binding.context, blockKey, (_, _, _, _) -> PropertyEditResult.Applied) {
        descriptorIdFor = (_, _, _) -> "lgs.spacing",
        categoryFor = (_, _, _) -> "LGS layout",
        labelFor = (_, _, _, _, isFormula) -> "Spacing (mm)" + (isFormula ? " (fx)" : ""),
        unitFor = (_, _, _) -> "",
        onReset = (b, name, _) -> resetField(b, name)
      };
    final spacingProp = HxonSchemaInspector.singleField(wallAfterReset, "studSpacing", spacingPolicy)
      ?? throw new Exception("Missing studSpacing");
    check(spacingProp.id == "lgs.spacing" && spacingProp.label == "Spacing (mm)" && spacingProp.unit == null,
      "LGS studSpacing keeps exact label without duplicate unit");
    check((spacingProp.description ?? "").contains("Overrides defaults wall"),
      "LGS studSpacing surfaces defaults wall provenance");
    if (spacingProp.reset != null) spacingProp.reset();
    final wallAfterSpacing = plan.binding.document.byId("w1") ?? throw new Exception("Missing #w1");
    final spacingRestored = HxonSchemaInspector.singleField(wallAfterSpacing, "studSpacing",
      new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model, plan.binding.context,
      blockKey, (_, _, _, _) -> PropertyEditResult.Applied)) ?? throw new Exception("Missing studSpacing");
    check(PropertyValue.same(spacingRestored.readValue(), PropertyValue.Float(600.0)),
      "resetting studSpacing restores defaults wall=600mm");

    // 3. OpeningTypeInspector referenceOptions for doorType
    final door = plan.binding.document.byId("d1") ?? throw new Exception("Missing #d1");
    final doorTypeSpec = plan.binding.schema.fieldRule("door", "type") ?? throw new Exception("Missing door.type spec");
    final doorTypeOpts = HxonSchemaInspector.referenceOptions(plan.binding.document, door, doorTypeSpec, "doorType");
    check([for (o in doorTypeOpts) o.key].join(",") == "none,dt1,dt2",
      "doorType referenceOptions collects doorType blocks: " + [for (o in doorTypeOpts) o.key].join(","));

    // 4. ArchitectureInspector surface picker (filtered reference:assembly + inherited defaults space)
    final space = plan.binding.document.byId("a1") ?? throw new Exception("Missing #a1");
    final surfacePolicy = new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model,
      plan.binding.context, blockKey, (_, _, _, _) -> PropertyEditResult.Applied) {
        descriptorIdFor = (_, _, _) -> "finish.a1",
        categoryFor = (_, _, _) -> "Floor finish",
        noneLabelFor = (_, _, _) -> "No finish",
        referenceFilter = (_, _, _, c) -> c.id == "e2",
        referenceLabelFor = (_, _, _, c) -> c.labels[0] + " · 10 mm"
      };
    final floorFinish = HxonSchemaInspector.singleField(space, "floorFinish", surfacePolicy)
      ?? throw new Exception("Missing floorFinish");
    check(floorFinish.id == "finish.a1" && [for (o in floorFinish.options) o.key].join(",") == "none,e2",
      "surface picker filters assemblies cleanly");
    check(floorFinish.options[0].label == "No finish" && floorFinish.options[1].label == "Tiles · 10 mm",
      "surface picker applies noneLabelFor and referenceLabelFor");
    check((floorFinish.description ?? "").contains("Inherited from defaults space"),
      "surface picker inherits defaults space provenance");

    // 5. TerrainInspector dxfLayer.role (block without #id + schema values = [...])
    final dxf = plan.binding.document.byId("dx1") ?? throw new Exception("Missing #dx1");
    final dxfLayer = dxf.children.find(c -> c.kind == "dxfLayer" && c.labels[0] == "MARKS")
      ?? throw new Exception("Missing MARKS dxfLayer");
    final dxfPolicy = new HxonSchemaFieldPolicy(plan.binding.schema, plan.binding.document, plan.binding.model,
      plan.binding.context, blockKey, (_, _, _, _) -> PropertyEditResult.Applied) {
        descriptorIdFor = (_, _, _) -> "survey.dxf.0",
        categoryFor = (_, _, _) -> "DXF reimport",
        labelFor = (_, _, _, _, isFormula) -> "MARKS" + (isFormula ? " (fx)" : "")
      };
    final dxfRole = HxonSchemaInspector.singleField(dxfLayer, "role", dxfPolicy)
      ?? throw new Exception("Missing dxfLayer.role");
    check(dxfRole.id == "survey.dxf.0" && dxfRole.type == PropertyType.Enum,
      "dxfLayer.role maps to Enum without #id");
    check([for (o in dxfRole.options) o.key].join(",") == "ignore,points,boundary,breaklines,contours",
      "dxfLayer.role uses building schema values list");
    check(PropertyValue.same(dxfRole.readValue(), PropertyValue.Enum("points")), "reads dxfLayer.role='points'");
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
    testPolicyHooksAndAnyType();
    testBuildingSchemaProvenanceAndReset();
    testAdoptedBuildingSchemaFields();
  }
}
