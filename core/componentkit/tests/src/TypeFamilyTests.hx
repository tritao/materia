import componentkit.TypeFamily;
import componentkit.TypeIndex;
import std.document.Document;
import std.schema.Schema;
import std.test.Expect;

@:test function switchFamily():Void {
  final contract =
    'schema "Board" {
    block "Board" { children = ["preset","switch"] }
    block "preset" { field "enabled" { type = "Bool" } }
    block "switch" {
      field "presetId" { type = "String" default = "" }
      field "enabled" { type = "Bool" }
    }
  }';
  final family = new TypeFamily("preset", "switch", "presetId");
  final schema = Schema.parse(contract).unwrap();
  Expect.that(family.check(schema).isOk());
  Expect.that(family.check(Schema.parse(contract.replace('block "preset" { field "enabled" { type = "Bool"',
    'block "preset" { field "enabled" { type = "Int"')).unwrap()).isErr());
  final doc =
    Document.parse('Board #a1 {
    preset "Off" #a2 { enabled = false }
    switch "LED" #a3 { enabled = true }
  }')
    .unwrap();
  final linked = family.assign(schema, doc, "a3", "a2", _ -> Err("No read expected")).unwrap();
  Expect.that(linked.byId("a3")?.field("enabled") == null);
  final contextual = schema.withDefaults((block, name) -> family.inherited(schema, block, name, (kind, id) -> [
    kind,
    "id_" + id
  ]));
  function evaluated(candidate:Document):Bool {
    final model = contextual.validate(candidate, new std.expression.Context(),
      block -> block.kind + ".id_" + block.id).unwrap();
    return switch model.resolve("switch.id_a3.enabled").unwrap() {
      case Boolean(value): value;
      default: throw new Exception("Expected a switch state");
    };
  }
  Expect.that(!evaluated(linked));
  final local = family.set(schema, linked, "a3", "enabled", Boolean(true), _ -> null).unwrap();
  Expect.that(evaluated(local));
  final index = new TypeIndex(local.roots[0], [family]);
  Expect.equal(index.entries[0].users.length, 1);
  final reset = family.set(schema, local, "a3", "enabled", null, _ -> null).unwrap();
  Expect.that(!evaluated(reset));
  final detached = family.assign(schema, reset, "a3", "", _ -> Ok("false")).unwrap();
  Expect.that(detached.byId("a3")?.field("presetId") == null);
  Expect.that(detached.byId("a3")?.field("enabled") != null);
  Expect.that(!doc.source.contains("presetId"));
}

@:test function optionalNullIsAnOverride():Void {
  final family = new TypeFamily("preset", "part");
  final schema =
    Schema.parse('schema "parts" {
    block "parts" { children = ["preset","part"] }
    block "preset" { field "offset" { type = "Null<quantity:length>" default = null } }
    block "part" { field "type" { type = "String" } field "offset" { type = "Null<quantity:length>" } }
  }')
    .unwrap();
  final contract = new componentkit.ComponentContract(family,
    schema.withDefaults((block, key) -> family.inherited(schema, block, key, (kind, id) -> [
      kind,
      "id_" + id
    ])), _ -> "mm",
    _ -> new componentkit.ComponentContract.ParameterHints());
  final original = Document.parse('parts { preset #a { offset = 4mm } part #b { type = "a" } }').unwrap();
  final ctx = new std.expression.Context();
  ctx.units.set("mm", {factor: 1.0, dimension: "length"});
  function state(doc:Document) {
    final model = contract.schema.validate(doc, ctx, componentkit.ComponentContract.path).unwrap();
    return contract.inspect(doc, model, "b", "offset").unwrap();
  }
  final pinned = contract.edit(original, "b", ["offset" => Nil]).unwrap();
  Expect.that(state(pinned).value.match(Nil) && state(pinned).canReset);
  final zero = contract.edit(pinned, "b", ["offset" => Number(0, "length")]).unwrap();
  Expect.that(state(zero).value.match(Number(0, "length")));
  final reset = contract.reset(zero, "b", "offset").unwrap();
  Expect.that(state(reset).source.match(Inherited("a")) && state(reset).value.match(Number(4, "length")));
  Expect.that(state(contract.reset(reset, "a", "offset").unwrap()).value.match(Nil));
}

@:test function uniqueTypePreservesFormulaAndPin():Void {
  final family = new TypeFamily("preset", "part");
  final schema =
    Schema.parse('schema "parts" {
    block "parts" { children = ["preset","part"] }
    block "preset" { labels = 1 field "size" { type = "Int" } }
    block "part" { field "type" { type = "String" } field "size" { type = "Int" } }
  }')
    .unwrap();
  final contract = new componentkit.ComponentContract(family, schema, _ -> null,
    _ -> new componentkit.ComponentContract.ParameterHints());
  final original = Document.parse('parts { preset "É" #a { size = 2 + 3 } part #b { type = "a" size = 5 } }').unwrap();
  final unique = contract.makeUnique(original, "b", "c", "Copy").unwrap();
  final model = schema.validate(unique, new std.expression.Context(), componentkit.ComponentContract.path).unwrap();
  Expect.that(contract.inspect(unique, model, "c", "size").unwrap().formula);
  Expect.that(contract.inspect(unique, model, "b", "size").unwrap().source.match(Authored));
  Expect.that(unique.byId("b")?.field("type")?.expression.match(Text("c")) == true);
  Expect.that(original.byId("c") == null && contract.makeUnique(original, "b", "c {}", "Bad").isErr());
}
