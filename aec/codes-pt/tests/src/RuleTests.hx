import archkit.BoardSchedule;
import archkit.FloorMeasure.FloorSpan;
import archkit.Plan;
import codes.pt.ClearFloor;
import codes.pt.Rule.RuleResult;
import projectkit.authoring.DocumentVariant;
import std.test.Expect;

final source = Embed.text("../../../framingkit/examples/housing-t2-m3.hxon");

function house(text:String):Plan return Plan.load(text).unwrap();

function changed(from:String, to:String):String {
  Expect.that(source.contains(from));
  return source.replace(from, to);
}

function rows(text:String, rule:String):Array<RuleResult>
  return RuleResult.all(house(text)).unwrap().filter(r -> r.rule.startsWith(rule));

@:test function openFindingsAreKnown():Void {
  final open = RuleResult.all(house(source)).unwrap().filter(r -> r.status != Pass);
  Expect.equal([for (r in open) '${r.rule}: ${r.subject}: ${r.status}'].join("\n"),
    "Espaço para equipamento ativo no ATI: Telecom cabinet: A VERIFICAR");
}

@:test function voltageDropFollowsTheLoad():Void {
  final board = BoardSchedule.resolve(house(source)).unwrap() ?? throw new Exception("Missing board");
  Expect.that(board.circuits[1].farthest > 35);
  final full = rows(changed('group = "B"\n    load = 4', 'group = "B"'), "Queda de tensão");
  Expect.equal([for (r in full) if (r.status == Fail) r.subject].join(", "), "02 Bedroom and wet room lights");
}

@:test function loadedCablesShareNoConduit():Void {
  final cables = rows(source, "Corrente admissível");
  Expect.equal(cables.length, 15);
  Expect.that(cables.exists(r -> r.found.contains("sozinho")));
}

@:test function telecomNeedsItsOutletsAndEntries():Void {
  final bare = changed('device = "roof-entry"', 'device = "outlet"');
  Expect.equal(rows(bare, "Conduta da cobertura")[0].status, Fail);
  final shallow = changed("depth = 130mm", "depth = 100mm");
  Expect.equal(rows(shallow, "Espaço para equipamento")[0].status, Fail);
}

@:test function entranceDoorNeedsItsClearWidth():Void {
  final narrow = changed('"Entry" #de1 {\n    width = 1000mm', '"Entry" #de1 {\n    width = 900mm');
  Expect.equal(rows(narrow, "Largura útil").filter(r -> r.subject == "Entry")[0].status, Fail);
}

@:test function longRoomNeedsWindowsAtBothEnds():Void {
  final beforeWin = source.splitOnce('    window "Living east" #d9');
  final afterWin = beforeWin == null ? null : beforeWin.after.splitOnce("    }\n");
  Expect.that(beforeWin != null && beforeWin.before != "" && afterWin != null);
  final dark = (beforeWin?.before ?? "") + (afterWin?.after ?? "");
  Expect.equal(rows(dark, "Forma do compartimento").filter(r -> r.subject == "Living + kitchen")[0].status, Review);
}

@:test function threeBedroomsNeedASecondBathroom():Void {
  final change = Embed.text("../../../framingkit/examples/housing-t3.hxon");
  final larger = DocumentVariant.compose(change, source).unwrap(), rule = "Instalações sanitárias separadas";
  Expect.equal(rows(source, rule).length, 0);
  Expect.equal(rows(larger, rule)[0].status, Pass);
  Expect.equal(rows(larger.replace('ceilingHeight = 2650mm\n      use = "bath"',
    'ceilingHeight = 2650mm\n      use = "storage"'), rule)[0].status, Fail);
  // The second one may be too small for a wheelchair while the first is not.
  Expect.equal([for (r in rows(larger, "Rotação de 360° na instalação")) '${r.subject}: ${r.status}'].join(", "),
    "Bathroom: CUMPRE");
}

@:test function circlesNeedOpenFloor():Void {
  final room = new FloorSpan(0, 2000, 0, 2000);
  Expect.that(new ClearFloor([room], []).holds(2000));
  Expect.that(!new ClearFloor([room], []).holds(2010));
  Expect.that(!new ClearFloor([room], [new FloorSpan(900, 1100, 900, 1100)]).holds(1200));
  // Two spans that touch are one floor.
  final joined = new ClearFloor([room, new FloorSpan(2000, 4000, 0, 2000)], [new FloorSpan(0, 900, 0, 2000)]);
  Expect.that(joined.holds(2000));
  // A corner post leaves room for a circle beside it.
  Expect.that(new ClearFloor([room], [new FloorSpan(0, 300, 0, 300)]).holds(1900));
}
