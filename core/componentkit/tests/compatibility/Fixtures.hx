/**
 * SDK compatibility probe fixture suite staged by `core/componentkit/compatibility/check.sh`.
 *
 * This file is intentionally outside `core/componentkit/tests/haxeon.toml`'s `sourceRoots` (`["src"]`).
 * `check.sh` copies it into a disposable `$work/tests/src/Fixtures.hx` alongside the four embedded
 * fixtures in `$work/tests/`:
 * - `aec/archkit/examples/window-hosts.hxon`
 * - `aec/archkit/schemas/building.schema.hxon`
 * - `manufacturing/machinekit/tests/authoring/motor-mount.hxon`
 * - `$bt/libs/document-procedural/examples/boxes.bt` (external Beartooth sibling checkout)
 */
import componentkit.ComponentContract;
import componentkit.TypeFamily;
import std.document.Document;
import std.expression.Units;
import std.schema.BlockHeader;
import std.schema.HxonSession;
import std.schema.Quantity;
import std.schema.Schema;
import std.test.Expect;

@:test function windowPin():Void {
  final source = Embed.text("../window-hosts.hxon");
  final doc = Document.parse(source).unwrap();
  Expect.that(Schema.parse(Embed.text("../building.schema.hxon")).isOk());
  final inherited = doc.byId("d1") ?? throw Exception("Missing window");
  final pinned = doc.byId("d2") ?? throw Exception("Missing pinned window");
  Expect.that(inherited.field("width") == null && pinned.field("width") != null);
  final studio = doc.byId("e3") ?? throw Exception("Missing type");
  final edited = doc.setField(studio, "width", "1700mm").unwrap();
  Expect.that(edited.source != source);
  Expect.equal(edited.source, source.replace("width = 1600mm height", "width = 1700mm height"));
}

@:test function motorFormula():Void {
  final source = Embed.text("../motor-mount.hxon");
  final doc = Document.parse(source).unwrap();
  final plate = doc.byId("a2") ?? throw Exception("Missing plate type");
  Expect.that(source.contains("thickness = 6mm") && source.contains("plate.id_c2.thickness + 4mm"));
  Expect.equal(doc.setField(plate, "thickness", "8mm").unwrap().source,
    source.replace("thickness = 6mm", "thickness = 8mm"));
}

// Syntax and source preservation only. Beartooth owns procedural evaluation.
@:test function proceduralBoxes():Void {
  final source = Embed.text("../boxes.bt");
  final doc = Document.parse(source).unwrap();
  final left = doc.byId("a002") ?? throw Exception("Missing left box");
  final params = left.children.find(b -> b.kind == "parameters") ?? throw Exception("Missing parameters");
  final width = params.field("x") ?? throw Exception("Missing width");
  final edited = doc.edit([{field: width, text: "4"}]).unwrap();
  Expect.that(edited.source != source);
  Expect.equal(edited.source, source.replace("x = 1 //", "x = 4 //"));
  Expect.that(edited.source.contains('x = "2 + 1"'));
}

struct WindowTypeFixture {
  public final header:BlockHeader;
  public final width:Quantity;
}
struct WindowFixture {
  public final header:BlockHeader;
  public final type:String;
  public final width:Quantity;
}
struct BuildingFixture {
  public final header:BlockHeader;
  public final windowType:Array<WindowTypeFixture>;
  public final window:Array<WindowFixture>;
}

@:test function sessionAndComponentOrigins():Void {
  final family = TypeFamily("windowType", "window");
  final schema =
    Schema.parse('schema "Building" {
    block "Building" { children = ["windowType","window"] }
    block "windowType" { labels = 1 field "width" { type = "quantity:length" } }
    block "window" { labels = 1 field "type" { type = "String" } field "width" { type = "quantity:length" } }
  }')
    .unwrap();
  final bound = schema.withDefaults((block, key) -> family.inherited(schema, block, key, (kind, id) -> [
    kind,
    "id_" + id
  ]));
  final contract = ComponentContract(family, bound, _ -> "mm",
    _ -> componentkit.ComponentContract.ParameterHints());
  final source = 'Building #1 { windowType "Studio" #e3 { width = 1600mm } window "Light" #d1 { type = "e3" } }';
  final session = HxonSession.open<BuildingFixture>(source, bound, Units.metricMm(), ComponentContract.path).unwrap();
  defer session.dispose();
  function width() {
    final binding = session.document.binding;
    return contract.inspect(binding.document, binding.model, "d1", "width").unwrap();
  }
  Expect.that(width().source.match(Inherited("e3")));
  final row = session.inspectorRow("d1", "width") ?? throw Exception("Missing width row");
  Expect.that(!row.isSet && !row.isEditableLiteral);
  Expect.that(session.setFieldExpression("d1", "width", "1600mm").isOk());
  Expect.that(width().source.match(Authored) && width().canReset);
  Expect.that(session.undo().unwrap() && session.document.source == source);
  Expect.that(width().source.match(Inherited("e3")));
  Expect.that(session.redo().unwrap() && width().canReset);
}
