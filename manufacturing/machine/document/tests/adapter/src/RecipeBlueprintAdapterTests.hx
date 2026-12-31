package materia.machine.document;

import materia.cad.authoring.CadPartFormatProvider;
import materia.cad.parametric.BlueprintCompiler;
import materia.component.Blueprint;
import materia.component.ComponentDescriptor;
import materia.component.ComponentRegistry;
import materia.machine.assembly.MotorPlate;
import materia.machine.blueprints.XyzStageBlueprint;
import materia.machine.component.ComponentParameter;
import materia.machine.component.ComponentParameterType;
import materia.machine.component.ComponentRegistry as RecipeRegistry;
import materia.machine.component.ComponentRecipeSupport as P;
import materia.machine.component.ComponentValue;
import materia.machine.document.RecipeBlueprintAdapter;
import materia.machine.standard.FlatWasher;
import materia.machine.standard.HexBolt;
import materia.machine.motion.transmission.SpurGear;
import materia.project.authoring.ComponentAssembly;
import std.expression.Value;
import std.test.Expect;
import std.test.TestCase;
import std.test.TestRun;

function datumPose(port:Null<BlueprintPort>):Null<BlueprintPose> {
  if (port == null) return null;
  return switch port.anchor {
    case DatumFrame(pose): pose;
    default: null;
  };
}

function facetText(bp:Blueprint, facetKind:String, field:String):Null<String> {
  final facet = bp.facet(facetKind);
  if (facet == null) return null;
  return switch facet.fields.get(field) {
    case Text(s): s;
    default: null;
  };
}

function facetBool(bp:Blueprint, facetKind:String, field:String):Null<Bool> {
  final facet = bp.facet(facetKind);
  if (facet == null) return null;
  return switch facet.fields.get(field) {
    case Boolean(b): b;
    default: null;
  };
}

@:test function parameterMappingCoversAllLegacyParameterKinds():Void {
  final lenSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.length("thickness", 6.0));
  Expect.equal(lenSpec.type, "quantity:length");
  Expect.equal(lenSpec.unit ?? "", "mm");
  Expect.that(lenSpec.hints.minimum == 0.0);
  Expect.that(lenSpec.defaultValue != null && lenSpec.defaultValue.match(Number(6.0, "length")));
  Expect.that(!lenSpec.required);

  final radAngle = RecipeBlueprintAdapter.parameterToInputSpec(ComponentParameter("pressureAngle", Angle,
    Number(Math.PI / 9.0), "rad", 14.5 * Math.PI / 180.0, 25.0 * Math.PI / 180.0));
  Expect.equal(radAngle.type, "quantity:angle");
  Expect.equal(radAngle.unit ?? "", "deg");
  Expect.that(radAngle.hints.minimum != null && Math.abs(radAngle.hints.minimum - 14.5) < 1e-6);
  Expect.that(radAngle.hints.maximum != null && Math.abs(radAngle.hints.maximum - 25.0) < 1e-6);
  switch radAngle.defaultValue {
    case Number(deg, dim):
      Expect.equal(dim, "angle");
      Expect.that(Math.abs(deg - 20.0) < 1e-6);
    default:
      Expect.that(false);
  }

  final scalarSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.scalar("ratio", 1.5, 0.5, 4.0));
  Expect.equal(scalarSpec.type, "Float");
  Expect.that(scalarSpec.hints.minimum == 0.5 && scalarSpec.hints.maximum == 4.0);

  final countSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.count("teeth", 20));
  Expect.equal(countSpec.type, "Int");
  Expect.that(countSpec.defaultValue != null && countSpec.defaultValue.match(Number(20.0, "")));

  final boolSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.flag("chamfered", true));
  Expect.equal(boolSpec.type, "Bool");
  Expect.that(boolSpec.defaultValue != null && boolSpec.defaultValue.match(Boolean(true)));

  final reqTextSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.requiredText("source"));
  Expect.equal(reqTextSpec.type, "String");
  Expect.that(reqTextSpec.required);
  Expect.that(reqTextSpec.defaultValue == null);

  final optLenSpec = RecipeBlueprintAdapter.parameterToInputSpec(P.optionalLength("offset"));
  Expect.equal(optLenSpec.type, "Null<quantity:length>");
  Expect.equal(optLenSpec.unit ?? "", "mm");
  Expect.that(!optLenSpec.required);
  Expect.that(optLenSpec.defaultValue != null && optLenSpec.defaultValue.match(Nil));
}

@:test function wrapsFlatWasherHexBoltAndMotorPlateRecipes():Void {
  // 1. FlatWasher: catalog parameter, editable material, Buy(ISO 7089), 3 connectors
  final washerDesc = RecipeBlueprintAdapter.wrap(FlatWasher.recipeType());
  Expect.equal(washerDesc.id, "machinekit.standard.flat-washer");
  Expect.that(washerDesc.sourceKind.match(Code));
  final sizeSpec = washerDesc.input("size");
  Expect.that(sizeSpec != null && sizeSpec.hints.catalog && sizeSpec.hints.choices.contains("M8"));
  Expect.that(washerDesc.input("material") != null);

  final m8Washer = washerDesc.build(["size" => Text("M8")]).unwrap();
  Expect.equal(m8Washer.componentId, "machinekit.standard.flat-washer");
  Expect.equal(m8Washer.hash().byteLength(), 64);
  Expect.equal(m8Washer.hash(), washerDesc.build(["size" => Text("M8")]).unwrap().hash());
  Expect.that(m8Washer.hash() != washerDesc.build(["size" => Text("M6")]).unwrap().hash());

  final backPose = datumPose(m8Washer.port("back"));
  Expect.that(backPose != null && backPose.isValid());
  if (backPose != null) Expect.equal(backPose.oz, 1.6);
  Expect.equal(facetText(m8Washer, "machinekit.purchasing", "policy") ?? "", "buy");
  Expect.equal(facetText(m8Washer, "machinekit.purchasing", "standard") ?? "", "ISO 7089");
  Expect.equal(facetText(m8Washer, "machinekit.purchasing", "partNumber") ?? "", "ISO7089-M8");
  Expect.equal(facetText(m8Washer, "materialkit.material", "id") ?? "", "machined-steel");
  Expect.equal(facetText(m8Washer, "materialkit.material", "spec") ?? "", "steel");
  Expect.that(facetBool(m8Washer, "materialkit.material", "editable") == true);
  Expect.equal(facetText(m8Washer, "machinekit.engineering-metadata", "source") ?? "", "ISO 7089");
  Expect.that(washerDesc.contract("washerType", "washer").isOk());

  // 2. HexBolt: catalog + length + propertyClass, non-editable derived material, head/tip connectors
  final boltDesc = RecipeBlueprintAdapter.wrap(HexBolt.recipeType());
  Expect.equal(boltDesc.id, "machinekit.standard.hex-bolt");
  Expect.that(boltDesc.input("material") == null);
  final boltBp = boltDesc.build([
    "size" => Text("M6"),
    "length" => Number(25.0, "length"),
    "propertyClass" => Text("10.9")
  ]).unwrap();
  final tipPose = datumPose(boltBp.port("tip"));
  Expect.that(tipPose != null && tipPose.isValid());
  if (tipPose != null) Expect.equal(tipPose.oz, -25.0);
  Expect.equal(facetText(boltBp, "machinekit.purchasing", "partNumber") ?? "", "ISO4017-M6x25-10.9");
  Expect.equal(facetText(boltBp, "machinekit.purchasing", "standard") ?? "", "ISO 4017");
  Expect.that(facetBool(boltBp, "materialkit.material", "editable") == false);

  // 3. MotorPlate: Make("CNC machining") via ProcurementIntent, dynamic bolt connectors, cross-field check
  final plateDesc = RecipeBlueprintAdapter.wrap(MotorPlate.recipeType());
  Expect.equal(plateDesc.id, "machinekit.assembly.motor-plate");
  final plateBp = plateDesc.build(["thickness" => Number(8.0, "length"), "margin" => Number(12.0, "length")]).unwrap();
  final motorPose = datumPose(plateBp.port("motor"));
  final bolt1Pose = datumPose(plateBp.port("bolt1"));
  Expect.that(motorPose != null && motorPose.isValid() && motorPose.oz == 0.0);
  Expect.that(bolt1Pose != null && bolt1Pose.isValid() && bolt1Pose.oz == 8.0);
  Expect.equal(facetText(plateBp, "machinekit.purchasing", "policy") ?? "", "make");
  Expect.equal(facetText(plateBp, "machinekit.purchasing", "process") ?? "", "CNC machining");
  Expect.equal(facetText(plateBp, "materialkit.material", "spec") ?? "", "aluminium 6061");
  switch plateBp.body {
    case Part(Features(features)):
      Expect.equal(features.length, 1);
      Expect.equal(features[0].kind, "machinekit.recipe");
    default:
      Expect.that(false);
  }

  // Invalid cross-field combination returns Err cleanly instead of throwing
  final badPlate = plateDesc.build(["profileSystem" => Text("None"), "railSpacing" => Number(40.0, "length")]);
  Expect.that(badPlate.isErr());

  // 4. SpurGear: radian Angle parameter converts seamlessly to/from canonical HXON degrees
  final gearDesc = RecipeBlueprintAdapter.wrap(SpurGear.recipeType());
  final gearBp = gearDesc.build(["teeth" => Number(24.0, ""), "pressureAngle" => Number(20.0, "angle")]).unwrap();
  Expect.equal(facetText(gearBp, "machinekit.purchasing", "policy") ?? "", "make");
  Expect.equal(gearBp.hash(),
    gearDesc.build(["teeth" => Number(24.0, ""), "pressureAngle" => Number(20.0, "angle")]).unwrap().hash());
}

/** The solid volume of a wrapped recipe, compiled with the built-in recipes as its external solids. */
function compiledVolume(blueprint:Blueprint):Float {
  final provider = RecipeBlueprintAdapter.externalSolidProvider();
  final compiled = BlueprintCompiler.compile(blueprint, externalFeature: provider).unwrap();
  defer compiled.close();
  return compiled.part.volume();
}

@:test function externalSolidProviderCompilesWrappedRecipesToSolids():Void {
  final washer = RecipeBlueprintAdapter.wrap(FlatWasher.recipeType()).build(["size" => Text("M8")]).unwrap();
  // ISO 7089 M8: 16 mm outside, 8.4 mm bore, 1.6 mm thick.
  final washerVolume = Math.PI / 4.0 * (16.0 * 16.0 - 8.4 * 8.4) * 1.6;
  Expect.that(Math.abs(compiledVolume(washer) - washerVolume) < washerVolume * 0.01);

  final bolt = RecipeBlueprintAdapter.wrap(HexBolt.recipeType());
  final shortBolt = compiledVolume(bolt.build(["size" => Text("M6"), "length" => Number(16.0, "length")]).unwrap());
  final longBolt = compiledVolume(bolt.build(["size" => Text("M6"), "length" => Number(40.0, "length")]).unwrap());
  Expect.that(shortBolt > 0.0);
  Expect.that(longBolt > shortBolt);

  // The radian angle parameter reaches the recipe through the degrees the blueprint carries.
  final gear = RecipeBlueprintAdapter.wrap(SpurGear.recipeType());
  Expect.that(compiledVolume(gear.build(["teeth" => Number(24.0, "")]).unwrap()) > 0.0);
}

@:test function wrappedRecipesNeedAProviderThatKnowsThem():Void {
  final washer = RecipeBlueprintAdapter.wrap(FlatWasher.recipeType()).build(["size" => Text("M8")]).unwrap();
  switch BlueprintCompiler.compile(washer) {
    case Ok(compiled):
      compiled.close();
      Expect.that(false);
    case Err(message): Expect.that(message.contains("machinekit.recipe"));
  }
  final empty = RecipeBlueprintAdapter.externalSolidProvider(RecipeRegistry());
  switch BlueprintCompiler.compile(washer, externalFeature: empty) {
    case Ok(compiled):
      compiled.close();
      Expect.that(false);
    case Err(message): Expect.that(message.contains("machinekit.recipe"));
  }
}

@:test function externalSolidsMixWithGraphFeatures():Void {
  final washer = RecipeBlueprintAdapter.wrap(FlatWasher.recipeType()).build(["size" => Text("M8")]).unwrap();
  final recipe = switch washer.body {
    case Part(Features(features)): features[0];
    default: throw Exception("A wrapped recipe has a feature body");
  };
  // A 20 x 20 x 1.6 mm block that the washer is cut from keeps the rest of its volume.
  final pocketed = Blueprint("test.washer-pocket", "1.0.0", Blueprint.featuresBody([
    BlueprintFeature("block", "box", [
      "width" => Number(20.0, "length"),
      "depth" => Number(20.0, "length"),
      "height" => Number(1.6, "length")
    ]),
    recipe,
    BlueprintFeature("pocket", "cut", ["target" => Text("block"), "tool" => Text("recipe")])
  ]), [], [], []);
  Expect.that(Math.abs(compiledVolume(pocketed) + compiledVolume(washer) - 640.0) < 0.5);
}

function requireBlueprint(eval:EvaluatedAssembly, id:String):Blueprint {
  final bp = eval.blueprint(id);
  if (bp == null) throw Exception('Missing blueprint for #$id');
  return bp;
}

@:test function wrappedLegacyRecipesWorkInsideFixedGrammarComponentAssembly():Void {
  final registry = ComponentRegistry(CadPartFormatProvider());
  registry.register(XyzStageBlueprint.descriptor()).unwrap();
  for (desc in RecipeBlueprintAdapter.wrapAll([MotorPlate.recipeType(), FlatWasher.recipeType(),
    HexBolt.recipeType()])) {
    registry.register(desc).unwrap();
  }

  var source = 'assembly "Mixed Legacy And Blueprint Cell" {\n  length_unit = "mm"\n}\n';
  source = ComponentAssembly.insertComponent(source, registry, XyzStageBlueprint.ID, "Stage",
    InsertComponentOptions("stage")).unwrap().source;
  source = ComponentAssembly.insertComponent(source, registry, "machinekit.assembly.motor-plate", "Adapter Plate",
    InsertComponentOptions("plate", null, null, null, null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    ["thickness" => Number(6.0, "length")])).unwrap().source;
  source = ComponentAssembly.insertComponent(source, registry, "machinekit.standard.hex-bolt", "Clamp Bolt",
    InsertComponentOptions("bolt", null, null, null, null, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
    ["size" => Text("M5"), "length" => Number(16.0, "length")])).unwrap().source;

  final closing = source.splitOnceLast("}");
  Expect.that(closing != null);
  if (closing != null) {
    source = closing.before
      + '  mate "PlateToStage" #m1 { from = "stage.tool_head" to = "plate.motor" }\n'
      + '  mate "BoltToPlate" #m2 { from = "plate.bolt1" to = "bolt.head" }\n}\n';
  }

  final eval = ComponentAssembly.open(source, registry).unwrap();
  Expect.that(!eval.hasErrors());
  Expect.equal(eval.resolved.length, 3);
  Expect.equal(eval.mates.length, 2);

  final plateBefore = requireBlueprint(eval, "plate");
  final hashBefore = plateBefore.hash();

  final edited = ComponentAssembly.setInput(source, "plate", "thickness", Number(10.0, "length")).unwrap();
  final reopened = ComponentAssembly.open(edited, registry).unwrap();
  Expect.that(!reopened.hasErrors());
  final plateAfter = requireBlueprint(reopened, "plate");
  final bolt1 = datumPose(plateAfter.port("bolt1"));
  Expect.that(bolt1 != null && bolt1.oz == 10.0);
  Expect.that(plateAfter.hash() != hashBefore);
}

function main():Int {
  return TestRun.run([
    TestCase("parameterMappingCoversAllLegacyParameterKinds", parameterMappingCoversAllLegacyParameterKinds),
    TestCase("wrapsFlatWasherHexBoltAndMotorPlateRecipes", wrapsFlatWasherHexBoltAndMotorPlateRecipes),
    TestCase("wrappedLegacyRecipesWorkInsideFixedGrammarComponentAssembly",
      wrappedLegacyRecipesWorkInsideFixedGrammarComponentAssembly),
    TestCase("externalSolidProviderCompilesWrappedRecipesToSolids",
      externalSolidProviderCompilesWrappedRecipesToSolids),
    TestCase("wrappedRecipesNeedAProviderThatKnowsThem", wrappedRecipesNeedAProviderThatKnowsThem),
    TestCase("externalSolidsMixWithGraphFeatures", externalSolidsMixWithGraphFeatures)
  ]);
}
