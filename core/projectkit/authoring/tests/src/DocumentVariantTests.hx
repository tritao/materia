import projectkit.authoring.DocumentVariant;
import std.document.Document;
import std.test.Expect;

final base =
  'part "Lug" #1 {
  size = 10mm
  body "Core" #2 { length = size * 2 note = "a \\"b\\"" }
  group "Holes" #3 { hole "Left" #4 { x = 1mm } hole "Right" #5 { x = 9mm } }
}';

function change(text:String):Result<String, String>
  return DocumentVariant.compose('variant "Long" { base = "lug.part.hxon" $text }', base);

function rejects(text:String, reason:String):Void switch change(text) {
  case Ok(_): Expect.that(false);
  case Err(error): Expect.that(error.contains(reason));
}

@:test function variantChangesOnlyItsTargets():Void {
  final text =
    change('
    set "1" { size = 12mm }
    set "2" { length = size * 3 width = 4mm }
    replace { hole "Middle" #4 { x = 5mm } }
    add "3" { hole "Extra" #6 { x = 7mm } }
    remove "5" {}')
    .unwrap();
  final doc = Document.parse(text).unwrap();
  Expect.equal(doc.roots[0].labels[0], "Lug · Long");
  final group = doc.byId("3") ?? throw new Exception("Missing group");
  // Replacement keeps the place, additions go last.
  Expect.equal([for (c in group.children) c.labels[0]].join(","), "Middle,Extra");
  Expect.that(text.contains("size = 12mm") && text.contains("length = size * 3") && text.contains("width = 4mm"));
  Expect.that(text.contains('note = "a \\"b\\""'));
}

@:test function staleOrAmbiguousChangesStop():Void {
  rejects('set "9" { x = 1mm }', "The base has no such block");
  rejects('remove "9" {}', "The base has no such block");
  rejects('remove "5" {} set "5" { x = 1mm }', "The base has no such block");
  rejects('replace { hole "New" #9 { x = 1mm } }', "The base has no such block");
  rejects('replace { body "New" #4 { } }', "must keep the kind");
  rejects('add "3" { hole "Copy" #4 { x = 1mm } }', "4");
  rejects('set "2" { length = 1mm } set "2" { length = 2mm }', "set twice");
  rejects('remove "1" {}', "root block");
  rejects('move "4" {}', "Unknown change");
}

@:test function variantNamesOneCompleteBase():Void {
  Expect.that(DocumentVariant.baseOf(base).unwrap() == null);
  Expect.equal(DocumentVariant.baseOf('variant "A" { base = "lug.part.hxon" }').unwrap() ?? "", "lug.part.hxon");
  Expect.that(DocumentVariant.baseOf('variant "A" { base = "../lug.part.hxon" }').isErr());
  Expect.that(DocumentVariant.baseOf('variant "A" { }').isErr());
  final nested = 'variant "B" { base = "a.hxon" }';
  Expect.that(DocumentVariant.compose(nested, nested).isErr());
}
