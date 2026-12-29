import materia.arch.BoardSchedule;
import materia.arch.FloorMeasure.FloorSpan;
import materia.arch.Plan;
import materia.codes.pt.ClearFloor;
import materia.codes.pt.Rule.RuleResult;
import std.document.DocumentVariant;
import std.test.Expect;

function loadHouseSource(name:String):String {
  #if wasm
  final embedded:Map<String, String> = [
    "housing-t2.hxon" => Embed.text("../../../framing/examples/housing-t2.hxon"),
    "housing-t3.hxon" => Embed.text("../../../framing/examples/housing-t3.hxon"),
    "kits/casa-patio-t2-plan.hxon" => Embed.text("../../../framing/examples/kits/casa-patio-t2-plan.hxon"),
    "../../arch/examples/kits/casa-patio-lgs.hxon"
      => Embed.text("../../../arch/examples/kits/casa-patio-lgs.hxon")
  ];
  return DocumentVariant.open(name, path -> {
    final text = embedded.get(path);
    return text == null ? Err('Missing embedded $path') : Ok(text);
  }).unwrap();
  #else
  return DocumentVariant.open('../../framing/examples/$name').unwrap();
  #end
}

function loadT2Source():String return loadHouseSource("housing-t2.hxon");

function house(text:String):Plan return Plan.load(text).unwrap();

function changed(source:String, from:String, to:String):String {
  Expect.that(source.contains(from));
  return source.replace(from, to);
}

function rows(text:String, rule:String):Array<RuleResult>
  return RuleResult.all(house(text)).unwrap().filter(r -> r.rule.startsWith(rule));

@:test function openFindingsAreKnown():Void {
  final source = loadT2Source();
  final open = RuleResult.all(house(source)).unwrap().filter(r -> r.status != Pass);
  Expect.equal([for (r in open) '${r.rule}: ${r.subject}: ${r.status}'].join("\n"),
    "Espaço para equipamento ativo no ATI: ATI: A VERIFICAR");
}

@:test function voltageDropFollowsTheLoad():Void {
  // Extend lighting circuit c01 with a long run so voltage drop exceeds 3% at default load (10 A)
  // while passing at explicit load = 4 A.
  final base = loadT2Source();
  final split = base.splitOnceLast("}") ?? throw Exception("Expected closing brace");
  final extra =
    '
  servicePoint "Long run bend" #pt_long { space = #a1 x = 500mm y = 500mm height = 2800mm }
  servicePoint "Long run east" #pt_far { space = #a6 x = 3500mm y = 4000mm height = 2800mm }
  servicePoint "Long run west" #pt_back { space = #a2 x = 200mm y = 4000mm height = 2800mm }
  servicePoint "Long light end" #pt_end { device = "light" circuit = "01" space = #a6 x = 3400mm y = 3900mm height = 2800mm }
  serviceRun "Lighting long run" #sr_long { system = "electrical" diameter = 20mm path = [#db, #pt_long, #pt_far, #pt_back, #pt_end] }
';
  final longHouse = (split.before + extra
    + "}\n").replace('circuit "Lighting" #c01 {\n    code = "01"\n    type = "lighting"\n    group = "A"',
    'circuit "Lighting" #c01 {\n    code = "01"\n    type = "lighting"\n    group = "A"\n    load = 4');
  final board = BoardSchedule.resolve(house(longHouse)).unwrap() ?? throw Exception("Missing board");
  Expect.that(board.circuits[0].farthest > 30);
  final full = rows(changed(longHouse, 'group = "A"\n    load = 4', 'group = "A"'), "Queda de tensão");
  Expect.equal([for (r in full) if (r.status == Fail) r.subject].join(", "), "01 Lighting");
}

@:test function loadedCablesShareNoConduit():Void {
  final source = loadT2Source();
  final cables = rows(source, "Corrente admissível");
  Expect.equal(cables.length, 4);
  Expect.that(cables.exists(r -> r.found.contains("sozinho")));
}

@:test function telecomNeedsItsOutletsAndEntries():Void {
  final source = loadT2Source();
  final bare = changed(source, 'device = "roof-entry"', 'device = "outlet"');
  Expect.equal(rows(bare, "Conduta da cobertura")[0].status, Fail);
  final shallow = changed(source, "depth = 130mm", "depth = 100mm");
  Expect.equal(rows(shallow, "Espaço para equipamento")[0].status, Fail);
}

@:test function entranceDoorNeedsItsClearWidth():Void {
  final source = loadT2Source();
  final narrow = changed(source, 'doorType "Entry" #de1 {\n    width = 1000mm',
    'doorType "Entry" #de1 {\n    width = 900mm');
  Expect.equal(rows(narrow, "Largura útil").filter(r -> r.subject == "Entry")[0].status, Fail);
}

@:test function longRoomNeedsWindowsAtBothEnds():Void {
  final source = loadT2Source();
  final beforeWin = source.splitOnce('      window "East" #w_liv_e');
  final afterWin = beforeWin?.after?.splitOnce("      }\n");
  Expect.that(beforeWin != null && beforeWin.before != "" && afterWin != null);
  final dark = (beforeWin?.before ?? "") + (afterWin?.after ?? "");
  Expect.equal(rows(dark, "Forma do compartimento").filter(r -> r.subject == "Living + kitchen")[0].status, Review);
}

@:test function threeBedroomsNeedASecondBathroom():Void {
  final t2 = loadT2Source();
  final t3 = loadHouseSource("housing-t3.hxon");
  final rule = "Instalações sanitárias separadas";
  Expect.equal(rows(t2, rule).length, 0);
  Expect.equal(rows(t3, rule)[0].status, Pass);
  final wcSplit = t3.splitOnce('space "WC" #a8 {');
  final noSecondBath = wcSplit == null ? t3
    : wcSplit.before + 'space "WC" #a8 {' + wcSplit.after.replace('use = "bath"', 'use = "storage"');
  Expect.that(noSecondBath != t3);
  Expect.equal(rows(noSecondBath, rule)[0].status, Fail);
  // The second one may be too small for a wheelchair while the first is not.
  Expect.equal([for (r in rows(t3, "Rotação de 360° na instalação")) '${r.subject}: ${r.status}'].join(", "),
    "Bathroom: CUMPRE");
}

@:test function circlesNeedOpenFloor():Void {
  final room = FloorSpan(0, 2000, 0, 2000);
  Expect.that(ClearFloor([room], []).holds(2000));
  Expect.that(!ClearFloor([room], []).holds(2010));
  Expect.that(!ClearFloor([room], [FloorSpan(900, 1100, 900, 1100)]).holds(1200));
  // Two spans that touch are one floor.
  final joined = ClearFloor([room, FloorSpan(2000, 4000, 0, 2000)], [FloorSpan(0, 900, 0, 2000)]);
  Expect.that(joined.holds(2000));
  // A corner post leaves room for a circle beside it.
  Expect.that(ClearFloor([room], [FloorSpan(0, 300, 0, 300)]).holds(1900));
}

@:test function leastHomeAreasSkipBuildingsWithoutAHome():Void {
  final empty = loadT2Source().replace('use = "bedroom"', 'use = "storage"')
    .replace('use = "kitchen"', 'use = "storage"');
  final undeclared = empty.replace('use = "living"', 'use = "storage"');
  Expect.equal(rows(undeclared, "Área da sala")[0].status, Fail);
  final workplace = empty.replace('use = "living"', 'use = "industrial"');
  Expect.equal(rows(workplace, "Área da sala").length, 0);
  Expect.equal(rows(workplace, "Área bruta").length, 0);
  Expect.that(rows(workplace, "Pé-direito livre").length > 0);
}
