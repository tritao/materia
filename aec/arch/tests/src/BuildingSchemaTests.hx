import materia.arch.BuildingInput;
import materia.arch.Plan;
import std.schema.Schema;
import std.schema.StructSchema;
import std.test.Expect;

@:test function buildingSchemaMatchesCheckedInExportWithZeroDrift():Void {
  final derived = BuildingInput.buildingSchema().unwrap();
  final planSchema = Plan.schema().unwrap();
  final exported = Schema.exportHxon(derived);
  final checkedIn = Embed.text("../../schemas/building.schema.hxon");
  final parsed = Schema.parse(checkedIn).unwrap();

  Expect.equal(derived.root, "Building");
  Expect.equal(planSchema.root, "Building");
  Expect.equal(derived.kinds().length, parsed.kinds().length);
  for (kind in derived.kinds()) {
    final a = derived.rule(kind);
    final b = parsed.rule(kind);
    Expect.that(a != null && b != null, 'Missing block $kind');
    if (a == null || b == null) continue;
    Expect.that(a.labels == b.labels, 'labels on $kind: ${a.labels} vs ${b.labels}');
    final ac = a.children.copy();
    final bc = b.children.copy();
    std.Comparison.sort(ac);
    std.Comparison.sort(bc);
    Expect.that(ac.join(",") == bc.join(","), 'children on $kind: ${ac.join(",")} vs ${bc.join(",")}');
    var aCount = 0;
    for (_ in a.fields.keys()) aCount++;
    var bCount = 0;
    for (_ in b.fields.keys()) bCount++;
    Expect.that(aCount == bCount, 'field count on $kind: $aCount vs $bCount');
    for (name => fa in a.fields) {
      final fb = b.fields.get(name);
      Expect.that(fb != null, 'Missing field $kind.$name');
      if (fb == null) continue;
      Expect.that(fa.type == fb.type, 'type on $kind.$name: ${fa.type} vs ${fb.type}');
      Expect.that(fa.required == fb.required, 'required on $kind.$name: ${fa.required} vs ${fb.required}');
      final da = fa.fallback == null ? "" : StructSchema.formatExpression(fa.fallback);
      final db = fb.fallback == null ? "" : StructSchema.formatExpression(fb.fallback);
      Expect.that(da == db, 'default on $kind.$name: $da vs $db');
      final va = fa.values?.join(",") ?? "";
      final vb = fb.values?.join(",") ?? "";
      Expect.that(va == vb, 'values on $kind.$name: $va vs $vb');
      final ra = Schema.referenceKind(fa.type) ?? "none";
      final rb = Schema.referenceKind(fb.type) ?? "none";
      Expect.that(ra == rb, 'reference on $kind.$name: $ra vs $rb');
      final dsa = fa.description ?? "";
      final dsb = fb.description ?? "";
      Expect.that(dsa == dsb, 'description on $kind.$name: $dsa vs $dsb');
    }
  }
  Expect.equal(exported, checkedIn);
}
