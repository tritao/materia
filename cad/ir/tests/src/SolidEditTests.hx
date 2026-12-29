import materia.cad.ir.FeatureGraphLowerer;
import materia.cad.ir.FeatureGraphProgram;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphOpCode;
import materia.cad.ir.FeatureGraphProgram.FeatureGraphProgramData;
import materia.component.Blueprint.BlueprintFeature;
import std.expression.Units;
import std.expression.Value;
import std.test.Expect;

function lowered(features:String):FeatureGraphProgramData
  return FeatureGraphLowerer.lowerHxonPart('part "P" #p {\n$features\n}').unwrap() ?? throw 'not lowered: $features';

function close(a:Float, b:Float):Bool return Math.abs(a - b) < 1e-6;

final BLOCK =
  '  block "Blank" #b1 { x = 40mm y = 20mm z = 10mm }
  cylinder "Boss" #c1 { radius = 4mm from = 5mm to = 15mm }
  boolean "Both" #u1 { operation = "fuse" first = "b1" second = "c1" }
';

@:test function deleteFaceLowersEveryWayToChooseFaces():Void {
  final named =
    lowered(BLOCK + '  delete_face "Off" #d1 { source = "u1" faces = ["hxon-c1:cyl.top"] face_indices = [2, 5] }');
  final op = named.ops[3];
  Expect.equal(op.opcode, FeatureGraphOpCode.DELETE_FACE);
  Expect.equal(op.target, 2);
  Expect.equal(op.flags, 0);
  Expect.equal([for (field in op.tagFields) field].join("|"), "hxon-c1:cyl.top|2|5");

  final made = lowered(BLOCK + '  delete_face "Off" #d1 { source = "u1" feature = "c1" }').ops[3];
  Expect.equal(made.tagFields.length, 1);
  Expect.that(made.tagFields[0].endsWith("c1:"));

  final selected = lowered(BLOCK + '  delete_face "Off" #d1 { source = "u1" select = "boss" radius = 4mm }').ops[3];
  Expect.equal(selected.flags, FeatureGraphOpCode.FACE_SELECT_BOSS);
  Expect.equal(selected.tagFields.length, 0);
  Expect.that(close(selected.p0, 4.0));
}

@:test function offsetFaceLowersWithItsDistance():Void {
  final op =
    lowered(BLOCK + '  offset_face "Out" #o1 { source = "u1" select = "hole" radius = 2mm distance = -1.5mm }').ops[3];
  Expect.equal(op.opcode, FeatureGraphOpCode.OFFSET_FACE);
  Expect.equal(op.flags, FeatureGraphOpCode.FACE_SELECT_HOLE);
  Expect.that(close(op.p0, -1.5));
  Expect.that(close(op.p1, 2.0));

  final grown =
    lowered('  block "Blank" #b1 { x = 40mm y = 20mm z = 10mm }
  offset_face "Out" #o1 { source = "b1" select = "top" distance = 3mm }');
  final bounds = FeatureGraphProgram.estimateBounds(grown) ?? throw "no bounds";
  Expect.that(bounds.maxZ - bounds.minZ >= 13.0 - 1e-6);
}

@:test function faceEditsRefuseUnclearChoices():Void {
  function refused(kind:String, fields:Map<String, Value>):Bool {
    fields.set("source", Text("a"));
    return !FeatureGraphProgram.fromFeatures([
      BlueprintFeature("a", "box",
        ["x" => Units.lengthMm(1.0), "y" => Units.lengthMm(1.0), "z" => Units.lengthMm(1.0)]),
      BlueprintFeature("b", kind, fields)
    ]).isOk();
  }
  Expect.that(refused("delete_face", Map()));
  Expect.that(refused("delete_face", ["select" => Text("top"), "faces" => List([Text("1")])]));
  Expect.that(refused("delete_face", ["select" => Text("sideways")]));
  Expect.that(refused("delete_face", ["select" => Text("top"), "radius" => Units.lengthMm(2.0)]));
  Expect.that(refused("offset_face", ["select" => Text("top")]));
  Expect.that(refused("offset_face", ["select" => Text("top"), "distance" => Units.lengthMm(0.0)]));
  Expect.that(refused("fillet", ["mode" => Text("full_round")]));
  Expect.that(refused("fillet", ["mode" => Text("full_round"), "faces" => List([Text("1"), Text("2")])]));
  Expect.that(!refused("offset_face", ["select" => Text("top"), "distance" => Units.lengthMm(1.0)]));
}

@:test function variableFilletLowersItsRadiusLaw():Void {
  final program =
    lowered('  block "Blank" #b1 { x = 40mm y = 20mm z = 10mm }
  fillet "Ease" #f1 {
    source = "b1" radius_start = 2mm radius_end = 6mm edge_axis = [0, 0, 1] edge_position = "max"
    stop { at = 0.25 radius = 3mm }
  }');
  final op = program.ops[1];
  Expect.equal(op.opcode, FeatureGraphOpCode.FILLET);
  Expect.that((op.flags & FeatureGraphOpCode.FILLET_FLAG_VARIABLE) != 0);
  Expect.that(close(op.p0, 0.0));
  Expect.equal(op.profileLoopCount, 1);
  Expect.equal(program.profileLoopCounts[op.profileLoopOffset], 3);
  Expect.equal([for (value in program.profileXy) value].join(","), [0.0, 2.0, 0.25, 3.0, 1.0, 6.0].join(","));
}

@:test function fullRoundFilletLowersItsFaces():Void {
  final op =
    lowered('  block "Rib" #b1 { x = 40mm y = 6mm z = 20mm }
  fillet "Crown" #f1 { source = "b1" mode = "full_round" center_face = "4" side_faces = ["2", "3"] }')
    .ops[1];
  Expect.equal(op.opcode, FeatureGraphOpCode.FILLET);
  Expect.equal(op.flags, FeatureGraphOpCode.FILLET_FLAG_FULL_ROUND);
  Expect.equal([for (field in op.tagFields) field].join("|"), "4|2|3");
}

@:test function spineLoftLowersItsPath():Void {
  final program = FeatureGraphProgram.fromFeatures([
    BlueprintFeature("duct", "loft", [
      "sections" => List([
        for (z in [0.0, 40.0]) Record([
          "shape" => Text("circle"),
          "radius" => Units.lengthMm(5.0),
          "z" => Units.lengthMm(z)
        ])
      ]),
      "path" => List([
        for (point in [[0.0, 0.0], [12.0, 20.0], [0.0, 40.0]])
          List([Units.lengthMm(point[0]), Units.lengthMm(0.0), Units.lengthMm(point[1])])
      ])
    ])
  ]).unwrap();
  final op = program.ops[0];
  Expect.equal(op.opcode, FeatureGraphOpCode.LOFT);
  Expect.equal(op.flags, FeatureGraphOpCode.FLAG_LOFT_SPINE);
  Expect.that(close(op.p0, 0.0) && close(op.p1, 3.0));
  Expect.equal(program.pathXyz.length, 9);
  final bounds = FeatureGraphProgram.estimateBounds(program) ?? throw "no bounds";
  Expect.that(bounds.maxX >= 17.0 - 1e-6);
}
