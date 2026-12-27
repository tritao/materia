import cadkit.parametric.Document;
import cadkit.parametric.DocumentCodec;
import cadkit.parametric.InstanceElement;
import machinekit.assembly.MotorPlate;
import machinekit.authoring.RecipeContract;
import machinekit.authoring.RecipeDocument;
import machinekit.component.ComponentRecipeSupport;
import machinekit.component.ComponentValues;
import machinekit.document.MachineKitDocuments;
import machinekit.document.MachineKitRecipes;
import machinekit.motion.NemaStepper;

/** Exercise the existing recipe and CAD document without a second parameter resolver. */
class MotorPlateAuthoring {
  static function check(ok:Bool, message:String):Void {
    if (!ok) throw new Exception(message);
  }

  static function verifyPlate(instance:InstanceElement, thickness:Float):Void {
    final recipe = MotorPlate.recipeType();
    final expected = recipe.create(new ComponentValues().setNumber("thickness", thickness));
    final actual = MachineKitRecipes.component(instance);
    check(instance.resolved("thickness") == thickness, "Wrong effective thickness");
    check(actual.designation == expected.designation && actual.materialSpec() == expected.materialSpec(),
      "Recipe metadata diverged");
    check(recipe.bomKey(actual.values()) == recipe.bomKey(expected.values()), "Recipe BOM key diverged");
    check(instance.connector("bolt1").location.plane.origin.z == thickness, "Bolt face did not follow thickness");
    check(instance.connector("motor").location.plane.origin.z == 0, "Mount datum moved");
  }

  // These two input kinds do not occur on the plate. Exercise them separately
  // so a future inspector cannot silently flatten them to numbers and choices.
  static function inputKinds():Void {
    final length = ComponentRecipeSupport.optionalLength("offset");
    final missing = ComponentRecipeSupport.resolve([length]);
    final zero = ComponentRecipeSupport.resolve([length], new ComponentValues().setNumber("offset", 0));
    check(switch missing.get("offset") {
      case Unset: true;
      default: false;
    }, "Missing optional length should be unset");
    check(switch zero.get("offset") {
      case Number(n): n == 0;
      default: false;
    }, "Explicit zero lost in raw values");
    check(zero.optionalNumber("offset") == null, "Revisit the audit if optionalNumber changes its zero convention");

    final catalog = NemaStepper.variantCatalog();
    final designation = ComponentRecipeSupport.catalog("model", catalog, "17HS19-1684S1");
    check(switch designation.type {
      case CatalogDesignation(index): index == catalog && index.metadata("17HS19-1684S1") != null;
      default: false;
    }, "Catalog provenance unavailable");
    var rejected = false;
    try designation.validate(Token("unknown-model")) catch (_:Exception) rejected = true;
    check(rejected, "Unknown catalog designation accepted");
  }

  static function occurrence(doc:Document, id:String):InstanceElement {
    for (element in doc.allElements()) {
      if (element.kind == "instance") {
        final instance = cast(element, InstanceElement);
        final property = instance.property("machinekit.occurrence");
        if (property != null && property.value == id) return instance;
      }
    }
    throw new Exception("Missing occurrence " + id);
  }

  static function additionalContracts():Void {
    function twoParts(type:machinekit.component.ComponentType):RecipeDocument {
      final source =
        'components "${type.id}" { version = ${type.generatorVersion}
        componentType "Standard" #a {}
        component "Part" #b { type = "a" }
      }';
      return RecipeDocument.load(RecipeContract.compile(type).unwrap(), source).unwrap();
    }
    final bolt = twoParts(machinekit.standard.HexFlangeBolt.recipeType());
    final size = bolt.inspect("b", "size").unwrap();
    check(size.spec.hints.catalog && size.spec.hints.choices.contains("M6") && size.value.match(Text("M6")),
      "Catalog designation flattened to a choice");
    check(bolt.edit("a", ["size" => Text("absent")]).isErr(), "Unknown bolt size accepted");

    final finger = twoParts(machinekit.robotics.ParallelGripperFinger.recipeType());
    check(finger.inspect("b", "fingerWidth").unwrap().value.match(Nil), "Missing optional default");
    final zero = finger.edit("b", ["fingerWidth" => Number(0, "length")]).unwrap();
    check(zero.inspect("b", "fingerWidth").unwrap().value.match(Number(0, "length")), "Zero flattened to null");
    final explicit = zero.edit("b", ["fingerWidth" => Nil]).unwrap();
    final restored = RecipeDocument.load(explicit.binding, explicit.document.source).unwrap();
    check(restored.inspect("b", "fingerWidth").unwrap().canReset, "Lost explicit null");
    final reset = restored.reset("b", "fingerWidth").unwrap();
    check(reset.inspect("b", "fingerWidth").unwrap().source.match(Inherited("a")), "Missing inherited null");
  }

  static function authoredPlates():Void {
    final recipe = MotorPlate.recipeType();
    final binding = RecipeContract.compile(recipe).unwrap();
    final source = Embed.text("../motor-plates.hxon");
    final original = RecipeDocument.load(binding, source).unwrap();
    check(original.inspect("a1", "thickness").unwrap().source.match(SchemaDefault), "Expected recipe default");
    check(original.inspect("c1", "margin").unwrap().formula, "Inherited formula not reported");
    check(original.inspect("c1", "motor").unwrap().spec.hints.choices.contains("17HS19-1684S1"),
      "Missing motor choice");
    check(original.inspect("c1", "detail").isErr(), "CAD detail leaked into mechanical configuration");
    check(original.edit("a1", ["margin" => Number(20, "length")]).isErr(), "Overwrote formula");
    check(original.edit("a1", ["railSpacing" => Number(30, "length")]).isErr(), "Invalid profile published");
    check(original.edit("a1", ["thickness" => Number(0, "length")]).isErr(), "Zero thickness accepted");
    check(original.edit("a1", ["thickness" => Number(8, "")]).isErr(), "Unitless thickness accepted");
    check(RecipeDocument.load(binding, source.replace("version = 1", "version = 2")).isErr(),
      "Version mismatch accepted");
    check(RecipeDocument.load(binding, source.replace('type = "a1"', 'type = "ff"')).isErr(),
      "Dangling reference accepted");

    final plain = RecipeDocument.load(binding, source.replace("5mm + 5mm", "10mm")).unwrap();
    final mounting:Map<String, std.expression.Value> = [
      "profileSystem" => Text("TSLOT-30-SLOT8"), "railSpacing" => Number(90, "length"),
      "alongPitch" => Number(40, "length"), "profileHoleDiameter" => Number(6, "length")
    ];
    check(plain.edit("a1", mounting).isErr(), "Profile should not fit a plate with the default margin");
    mounting.set("margin", Number(35, "length"));
    final mounted = plain.edit("a1", mounting).unwrap();
    check(mounted.values("c1").unwrap().number("railSpacing") == 90, "Coupled edit was not atomic");
    final formula = RecipeDocument.load(binding, source.replace('margin = 5mm + 5mm',
      'margin = 5mm + 5mm thickness = 4mm + 4mm')).unwrap();
    check(formula.values("c1").unwrap().number("thickness") == 8
      && formula.reset("a1", "thickness").isErr(), "Formula was reset as a literal");
    final pinnedType = original.edit("a1", ["thickness" => Number(6, "length")]).unwrap();
    final reloaded = RecipeDocument.load(binding, pinnedType.document.source).unwrap();
    check(reloaded.inspect("a1", "thickness").unwrap().source.match(Authored), "Lost equal type pin");
    check(reloaded.reset("a1", "thickness").unwrap().inspect("a1", "thickness").unwrap().source.match(SchemaDefault),
      "Type reset failed");
    final pinned = reloaded.edit("c2", ["thickness" => Number(6, "length")]).unwrap();
    final changed = pinned.edit("a1", ["thickness" => Number(8, "length")]).unwrap();
    final next = RecipeDocument.load(binding, changed.document.source).unwrap();
    check(next.document.source.contains("margin = 5mm + 5mm"), "Changed unrelated expression");
    check(next.inspect("c1", "thickness").unwrap().source.match(Inherited("a1")), "Lost shared link");
    check(next.inspect("c2", "thickness").unwrap().canReset, "Lost explicit local override");
    final cad = next.project().unwrap();
    defer cad.close();
    final left = occurrence(cad, "c1"), right = occurrence(cad, "c2");
    verifyPlate(left, 8);
    verifyPlate(right, 6);
    check(left.shape().volume() > right.shape().volume(), "Thickness did not change volume");
    check(MachineKitDocuments.bom(cad).lines().length == 2, "Expected two authored BOM lines");

    // A regenerated export must ignore mutations made to a previous CAD copy.
    right.setOverride("thickness", 7);
    check(next.values("c2").unwrap().number("thickness") == 6, "CAD changed the HXON source");
    final restored = next.project().unwrap();
    defer restored.close();
    verifyPlate(occurrence(restored, "c2"), 6);
    check(MachineKitDocuments.bom(restored).lines().length == 2, "Regeneration changed BOM identity");

    final reset = next.reset("c2", "thickness").unwrap();
    final reopened = RecipeDocument.load(binding, reset.document.source).unwrap();
    check(!reopened.inspect("c2", "thickness").unwrap().canReset, "Reset resurrected a local field");
    final rebuilt = reopened.project().unwrap();
    defer rebuilt.close();
    verifyPlate(occurrence(rebuilt, "c2"), 8);
    check(MachineKitDocuments.bom(rebuilt).lines().length == 1, "Reset did not merge BOM lines");
    check(original.document.source == source && next.values("c2").unwrap().number("thickness") == 6,
      "Candidate mutated an earlier snapshot");
    println("HXON MotorPlate projection passed");
  }

  static function verifyStack(doc:Document, lower:Float, upper:Float):Void {
    final base = occurrence(doc, "c1");
    final top = occurrence(doc, "c2");
    final pose = doc.worldPlacement(base).location.plane;
    check(Math.abs(pose.origin.x - 100) < 1e-6 && Math.abs(pose.origin.y + 20) < 1e-6
      && Math.abs(pose.origin.z - 3) < 1e-6 && Math.abs(pose.xDirection.y - 1) < 1e-6, "Lost root pose");
    final bolt = base.connector("bolt1").location.plane.origin;
    final motor = top.connector("motor").location.plane.origin;
    check(Math.abs(bolt.x - motor.x) < 1e-6 && Math.abs(bolt.y - motor.y) < 1e-6
      && Math.abs(bolt.z - motor.z) < 1e-6 && Math.abs(motor.z - (3 + lower)) < 1e-6, "Mate lost alignment");
    check(Math.abs(top.connector("bolt1").location.plane.origin.z - (3 + lower + upper)) < 1e-6,
      "Dependent geometry did not move");
    var rebuilt = false;
    for (element in doc.allElements()) {
      if (element.property("cadkit.assembly.kind")?.value == "root") {
        final assembly = machinekit.document.MachineAssemblyDocuments.rebuildAssembly(element);
        final solved = assembly.solvedPoses().get("c2") ?? throw new Exception("Missing reconstructed member");
        check(Math.abs(solved.x - motor.x) < 1e-6 && Math.abs(solved.y - motor.y) < 1e-6
          && Math.abs(solved.z - motor.z) < 1e-6, "CAD and reconstructed assembly disagree");
        rebuilt = true;
      }
    }
    check(rebuilt, "Missing assembly root");
    final relations = doc.allRelationships();
    check(relations.length == 1 && relations[0].sourceElement() == base && relations[0].targetElement() == top,
      "Lost assembly joint endpoints");
    function joint(key:String):String {
      final field = relations[0].property("cadkit.assembly." + key) ?? throw new Exception("Missing " + key);
      return cast(field.value, String);
    }
    check(joint("id") == "d1" && joint("type") == "fixed" && joint("parentConnector") == "bolt1"
      && joint("childConnector") == "motor", "Lost mate identity or connectors");
    final lines = MachineKitDocuments.bom(doc).lines();
    check(lines.length == (lower == upper ? 1 : 2) && base.shape().volume() > 0 && top.shape().volume() > 0,
      "Lost stack solids or BOM grouping");
  }

  static function plateStack():Void {
    final binding = RecipeContract.compile(MotorPlate.recipeType()).unwrap();
    final source = Embed.text("../plate-stack.hxon");
    final initial = RecipeDocument.load(binding, source).unwrap();
    check(RecipeDocument.load(binding, source.replace('"bolt1"', '"missing"')).isErr(), "Unknown connector accepted");
    check(RecipeDocument.load(binding, source.replace('child = "c2"', 'child = "ff"')).isErr(),
      "Unknown member accepted");
    check(RecipeDocument.load(binding, source.replace('member = "c1"', 'member = "c2"')).isErr(),
      "Driven placement accepted");
    check(RecipeDocument.load(binding, source.replace("90deg", "90mm")).isErr(), "Invalid angle accepted");
    final duplicate = source.replace("fixedMate #d1", 'placement #b2 { member = "c1" } fixedMate #d1');
    check(RecipeDocument.load(binding, duplicate).isErr(), "Duplicate placement accepted");
    final cycle = source.replace('placement #b1 { member = "c1" x = 10cm y = -20mm z = 3mm yaw = 90deg }',
      'fixedMate #d2 { parent = "c2" parentConnector = "bolt1" child = "c1" childConnector = "motor" }');
    check(RecipeDocument.load(binding, cycle).isErr(), "Cyclic constraints accepted");
    check(initial.makeUnique("c2", "a1", "Duplicate").isErr(), "Reused type ID");
    final unique = initial.makeUnique("c2", "a2", "Independent").unwrap();
    check(unique.inspect("c2", "margin").unwrap().formula
      && unique.inspect("c2", "thickness").unwrap().source.match(Inherited("a2")),
      "Unique member lost its authored type");
    final changed = unique.edit("a1", ["thickness" => Number(8, "length")]).unwrap();
    scoped var scratch = std.fs.TempDir.create("recipe-stack-").unwrap();
    final path:String = scratch.path.join("assembly.hxon");
    final cache:String = scratch.path.join("generated.json");
    std.fs.Files.writeText(path, changed.document.source).unwrap();
    {
      final before = initial.project().unwrap();
      defer before.close();
      verifyStack(before, 6, 6);
      final cad = changed.project().unwrap();
      defer cad.close();
      verifyStack(cad, 8, 6);
      std.fs.Files.writeText(cache, DocumentCodec.encode(cad)).unwrap();
    }
    std.fs.Files.delete(cache).unwrap();
    check(std.fs.Files.metadata(cache).isErr(), "CAD cache still present");
    final fresh = RecipeDocument.load(RecipeContract.compile(MotorPlate.recipeType()).unwrap(),
      std.fs.Files.readText(path).unwrap()).unwrap();
    final restored = fresh.project().unwrap();
    defer restored.close();
    verifyStack(restored, 8, 6);
    println("HXON fixed assembly regenerated after cache deletion");
  }

  public static function main():Void {
    machinekit.robotics.RoboticsComponents.registerDefault();
    additionalContracts();
    plateStack();
    MotorMountAuthoring.run();
    ValidationPipeline.run();
    authoredPlates();
    inputKinds();
    final type = MotorPlate.recipeType();
    final defaults = type.defaults();
    check(defaults.token("motor") == "17HS19-1684S1" && defaults.number("thickness") == 6, "Catalog baseline");
    check(defaults.token("profileSystem") == "None" && defaults.number("railSpacing") == 0, "Profile baseline");
    check(type.declaredInputs().length == 7 && type.parameters().length == 8
      && defaults.token("material") == "aluminium 6061", "Unexpected editable material contract");
    check(switch type.parameters()[0].type {
      case Choice(options): options.contains(defaults.token("motor"));
      default: false;
    }, "Motor input should expose a choice");
    final invalid = type.resolve(new ComponentValues().setNumber("railSpacing", 30));
    var rejected = false;
    try type.create(invalid) catch (_:Exception) rejected = true;
    check(rejected, "Profile dimensions without a profile must fail at construction");

    final doc = new Document();
    defer doc.close();
    final definition = MachineKitDocuments.define(doc, type);
    final first = doc.createInstance("Left", definition);
    final second = doc.createInstance("Right", definition);
    final beforeInspection = DocumentCodec.encode(doc);
    verifyPlate(first, 6);
    check(DocumentCodec.encode(doc) == beforeInspection, "Inspection changed the serialized document");
    final volume = first.shape().volume();
    check(volume > 0 && MachineKitDocuments.bom(doc).lines().length == 1, "Identical plates should group");
    second.setOverride("thickness", 6);
    check(first.overrideValue("thickness") == null && second.overrideValue("thickness") == 6,
      "Equal-valued override lost its provenance");
    definition.setUserEditedDefault("thickness", 8);
    verifyPlate(first, 8);
    verifyPlate(second, 6);
    check(first.shape().volume() > volume && second.shape().volume() == volume, "Wrong solid regenerated");
    check(MachineKitDocuments.bom(doc).lines().length == 2, "Different plates grouped together");

    final saved = DocumentCodec.encode(doc);
    final loaded = MachineKitRecipes.decode(saved);
    defer loaded.close();
    final left = cast(loaded.element(first.id), InstanceElement);
    final right = cast(loaded.element(second.id), InstanceElement);
    verifyPlate(left, 8);
    verifyPlate(right, 6);
    check(left.definitionId.value == right.definitionId.value && right.overrideValue("thickness") == 6,
      "Shared definition or override lost on reopen");
    check(loaded.definition(left.definitionId).input("thickness").editedByUser,
      "Edited definition default lost its provenance");
    check(type.defaults().number("thickness") == 6, "CAD definition changed recipe default");
    right.removeOverride("thickness");
    verifyPlate(right, 8);
    check(MachineKitDocuments.bom(loaded).lines().length == 1, "Reset did not merge BOM lines");
    check(loaded.undo() && right.overrideValue("thickness") == 6, "Undo lost the local thickness");
    println("MotorPlate authoring baseline passed");
  }
}
