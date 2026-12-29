import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphBounds;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.cad.ir.PartFeatureSemantics;
import materia.component.Blueprint.PartBodySource;
import std.json.Json;
import std.test.Expect;

function near(a:Float, b:Float):Bool return Math.abs(a - b) <= 1e-6;

function part(features:String):String return 'part "Test" #p { length_unit = "mm"\n$features\n}';

function lower(source:String, allBodies:Bool = true, ?bodyName:String):Null<FeatureGraphProgramData>
  return FeatureGraphLowerer.lowerPartProgram(PartBodySource.HxonSource("parts/test", source, Map(), bodyName),
    {allBodies: allBodies}).unwrap();

function program(source:String, allBodies:Bool = true, ?bodyName:String):FeatureGraphProgramData
  return lower(source, allBodies, bodyName) ?? throw Exception("expected a lowered program");

function bodyNames(prog:FeatureGraphProgramData):Array<String> {
  final names = [for (name in prog.bodyOutputs.keys()) name];
  names.sort((a, b) -> std.Comparison.compare(a, b));
  return names;
}

function output(prog:FeatureGraphProgramData, name:String):Int
  return prog.bodyOutputs.get(name) ?? throw Exception('no body $name');

function bounds(source:String, ?bodyName:String):FeatureGraphBounds
  return FeatureGraphProgram.estimateBounds(program(source, false, bodyName)) ?? throw Exception("no bounds");

final BLANK = 'block "Blank" #blank { x = 80mm y = 50mm z = 30mm }';

@:test function singleBodyPartsHaveOneMainBodyAndTheSameWireFormat():Void {
  final prog = program(part('$BLANK\nhole "Bore" #bore { target = #blank diameter = 6mm }'));
  Expect.equal(bodyNames(prog).join(","), "main");
  Expect.equal(output(prog, "main"), prog.outputOpIndex);
  Expect.that(prog.bodyMetadata.get("main")?.export == true);
  Expect.that(!Json.print(FeatureGraphProgram.toJson(prog)).contains('"bodies"'));

  // One unnamed solid fused into another is still one body.
  final fused =
    program(part('$BLANK\ncylinder "Boss" #boss { radius = 5mm to = 40mm }
    boolean "Join" #join { operation = "fuse" first = #blank second = #boss }'));
  Expect.equal(bodyNames(fused).join(","), "main");
  // Two unnamed solids are not a part.
  Expect.that(lower(part('$BLANK\ncylinder "Boss" #boss { radius = 5mm to = 40mm }')) == null);
}

@:test function namedBodiesKeepIndependentHistories():Void {
  final source =
    part('
    block "Base" #b { x = 80mm y = 50mm z = 10mm body = "base" material = "aluminum-6061" }
    cylinder "Pin" #c { radius = 5mm from = 20mm to = 60mm body = "pin" }
    hole "Bore" #h { diameter = 6mm x = 20mm body = "base" }
    chamfer "Lead" #ch { distance = 1mm edge_position = "max" edge_axis = [0, 0, 1] body = "pin" }
    hole "Second" #h2 { target = #h diameter = 4mm x = -20mm }');
  final prog = program(source);
  Expect.equal(bodyNames(prog).join(","), "base,pin");
  Expect.equal(prog.ops[output(prog, "base")].tag, "hxon-h2");
  Expect.equal(prog.ops[output(prog, "pin")].tag, "hxon-ch");
  // The hole that names only a body starts from that body's solid.
  Expect.that(prog.ops[prog.idToOpIndex.get("h") ?? -1].target == prog.idToOpIndex.get("b"));
  Expect.that(prog.bodyMetadata.get("base")?.material == "aluminum-6061");
  Expect.that(prog.bodyMetadata.get("pin")?.material == null);
  // The whole part is both bodies.
  Expect.equal(prog.outputOpIndex, -1);
  Expect.that(near(bounds(source).maxZ, 60.0) && near(bounds(source).minZ, 0.0));

  final pin = program(source, false, "pin");
  Expect.equal(bodyNames(pin).join(","), "pin");
  Expect.equal(pin.ops.length, 2);
  Expect.equal(pin.outputOpIndex, 1);
  Expect.equal(pin.ops[1].tag, "hxon-ch");
  Expect.that(near(bounds(source, "pin").minZ, 20.0));

  final missing = FeatureGraphLowerer.lowerPartProgram(PartBodySource.HxonSource("p", source, Map(), "lid"));
  Expect.that(missing.match(Err(_)));
  if (missing is Err(reason)) Expect.that(reason.contains("base, pin"));
}

@:test function modifyingAFeatureOfAnotherBodyIsRejected():Void {
  Expect.that(lower(part('
    block "Base" #b { x = 80mm y = 50mm z = 10mm body = "base" }
    cylinder "Pin" #c { radius = 5mm from = 20mm to = 60mm body = "pin" }
    hole "Bore" #h { target = #b diameter = 6mm body = "pin" }'))
    == null);
  Expect.that(lower(part('$BLANK\nhole "Bore" #h { diameter = 6mm body = "lid" }')) == null);
  // Two separate solids cannot share a name.
  Expect.that(lower(part('$BLANK
    block "A" #a { x = 9mm y = 9mm z = 9mm body = "tool" }
    cylinder "B" #c { radius = 2mm to = 9mm body = "tool" }'))
    == null);
}

@:test function bodyBlocksGroupFeaturesAndDescribeBodies():Void {
  final source =
    part('
    body "base" #bb { material = "steel-304"
      block "Base" #b { x = 80mm y = 50mm z = 10mm }
      hole "Bore" #h { diameter = 6mm } }
    body "jig" #bj { export = false }
    cylinder "Jig" #j { radius = 5mm from = 20mm to = 60mm body = "jig" }');
  final prog = program(source);
  Expect.equal(bodyNames(prog).join(","), "base,jig");
  Expect.that(prog.bodyMetadata.get("base")?.material == "steel-304");
  Expect.that(prog.bodyMetadata.get("jig")?.export == false);
  Expect.equal(prog.exportedBodies().join(","), "base");
  Expect.that(Json.print(FeatureGraphProgram.toJson(prog)).contains('"bodies"'));
  // Properties of a body that never appears are a misspelling.
  Expect.that(lower(part('$BLANK\nbody "ld" #l { material = "steel-304" }')) == null);
}

@:test function splitKeepsBothHalvesFromOneInput():Void {
  final source =
    part('$BLANK
    split "Parting" #cut { origin = [0, 0, 20] keep = "both" body = "base" secondary_body = "lid" }
    hole "Base bore" #hb { target = #cut diameter = 5mm x = 25mm body = "lid" }
    hole "Lid bore" #hl { diameter = 8mm face_position = "min" body = "base" }');
  final prog = program(source);
  final splits = [for (op in prog.ops) if (op.opcode == FeatureGraphOpCode.SPLIT) op];
  Expect.equal(splits.length, 2);
  Expect.equal(splits[0].target, splits[1].target);
  Expect.equal(splits[0].flags, FeatureGraphOpCode.SPLIT_FLAG_KEEP_POSITIVE);
  Expect.equal(splits[1].flags, FeatureGraphOpCode.SPLIT_FLAG_KEEP_NEGATIVE);
  Expect.that(splits[0].tag != splits[1].tag);
  Expect.equal(bodyNames(prog).join(","), "base,lid");
  // `#cut` with the second body means the negative half.
  Expect.equal(prog.ops[output(prog, "lid")].target, 2);
  Expect.equal(prog.ops[output(prog, "base")].target, 1);
  Expect.that(near(bounds(source, "base").minZ, 20.0) && near(bounds(source, "base").maxZ, 30.0));
  Expect.that(near(bounds(source, "lid").minZ, 0.0) && near(bounds(source, "lid").maxZ, 20.0));

  final named = program(part('$BLANK\nsplit "Parting" #cut { origin = [0, 0, 20] keep = "both" }'));
  Expect.equal(bodyNames(named).join(","), "main,main_2");
  Expect.equal(program(part('$BLANK\nsplit "S" #s { origin = [0, 0, 20] keep = "negative" }')).ops.length, 2);

  Expect.that(lower(part('$BLANK
    split "S" #s { origin = [0, 0, 20] keep = "both" secondary_body = "main" }'))
    == null);
  Expect.that(lower(part('$BLANK\nsplit "S" #s { origin = [0, 0, 20] secondary_body = "lid" }')) == null);
}

function combined(operation:String, keep:Bool, extra:String = ""):String
  return part('$extra
    block "Base" #b { x = 80mm y = 50mm z = 10mm body = "base" }
    cylinder "Boss" #c { radius = 5mm from = 5mm to = 20mm body = "boss" }
    cylinder "Post" #d { radius = 3mm from = 5mm to = 30mm origin_x = 20mm body = "post" }
    combine "Join" #j { operation = "$operation" target = "base" tools = ["boss", "post"] keep_tools = $keep }');

@:test function combineUsesOrKeepsItsTools():Void {
  for (entry in [
    {name: "union", opcode: FeatureGraphOpCode.FUSE},
    {name: "subtract", opcode: FeatureGraphOpCode.CUT},
    {name: "intersect", opcode: FeatureGraphOpCode.COMMON}
  ]) {
    final used = program(combined(entry.name, false));
    Expect.equal([for (op in used.ops) if (op.opcode == entry.opcode) op].length, 2);
    Expect.equal(bodyNames(used).join(","), "base");
    Expect.equal(output(used, "base"), used.ops.length - 1);
    Expect.equal(used.ops[used.ops.length - 1].tag, "hxon-j");
    Expect.equal(used.outputOpIndex, used.ops.length - 1);

    final kept = program(combined(entry.name, true));
    Expect.equal(kept.ops.length, used.ops.length);
    Expect.equal(bodyNames(kept).join(","), "base,boss,post");
    Expect.equal(kept.ops[output(kept, "boss")].opcode, FeatureGraphOpCode.CYLINDER);

    // As one part, a kept tool is still there although the combine took it.
    final whole = program(combined(entry.name, true), false);
    Expect.equal(whole.outputOpIndex, -1);
    for (name in bodyNames(whole)) Expect.that(!whole.consumed.exists(output(whole, name)));
  }
  Expect.that(near(bounds(combined("subtract", true)).maxZ, 30.0));
  Expect.that(near(bounds(combined("subtract", false)).maxZ, 10.0));
}

@:test function combineRejectsUnusableBodies():Void {
  function bad(fields:String):Void
    Expect.that(lower(part('$BLANK\ncylinder "C" #c { radius = 3mm to = 9mm body = "pin" }
      combine "J" #j { $fields }'))
      == null);
  bad('target = "main" tools = []');
  bad('target = "main" tools = ["main"]');
  bad('target = "main" tools = ["pin", "pin"]');
  bad('target = "main" tools = ["lid"]');
  bad('target = "lid" tools = ["pin"]');
  Expect.that(PartFeatureSemantics.resolveCombineTools("a", [" b ", "c"]).unwrap().join(",") == "b,c");
}

@:test function unexportedBodiesStayOutOfThePart():Void {
  final hidden = 'body "boss" #x1 { export = false }';
  final all = program(combined("subtract", true, hidden));
  Expect.equal(bodyNames(all).join(","), "base,boss,post");
  Expect.equal(all.exportedBodies().join(","), "post,base");
  final whole = program(combined("subtract", true, hidden), false);
  Expect.equal(bodyNames(whole).join(","), "base,post");

  // A construction body nothing else needs leaves no op behind.
  final source =
    part('
    block "Base" #b { x = 80mm y = 50mm z = 10mm body = "base" }
    cylinder "Jig" #c { radius = 5mm from = 5mm to = 90mm body = "jig" export = false }');
  final exported = program(source, false);
  Expect.equal(exported.ops.length, 1);
  Expect.equal(exported.outputOpIndex, 0);
  Expect.that(near(bounds(source).maxZ, 10.0));
  Expect.equal(program(source).ops.length, 2);
  Expect.that(near(bounds(source, "jig").maxZ, 90.0));
  Expect.that(lower(part('block "Base" #b { x = 8mm y = 5mm z = 1mm body = "a" export = false }
    cylinder "Jig" #c { radius = 5mm to = 9mm body = "jig" export = false }'),
    false) == null);
}

@:test function explicitOutputSelectsOneBody():Void {
  final source =
    'part "Test" #p { output = #b
    block "Base" #b { x = 80mm y = 50mm z = 10mm body = "base" }
    cylinder "Pin" #c { radius = 5mm from = 20mm to = 60mm body = "pin" } }';
  Expect.that(near(bounds(source).maxZ, 10.0));
  Expect.equal(bodyNames(program(source)).join(","), "base,pin");
}
