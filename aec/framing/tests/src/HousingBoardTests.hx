import materia.building.delivery.HousingBoards;
import materia.framing.WallBoardLayout;
import materia.framing.WallBoardLayout.WallBoardBlank;
import materia.framing.authoring.FramingPipeline;
import materia.mep.MepAuthoring;
import std.test.Expect;

@:test function boardGapsAndLengthsConstrainPurchase():Void {
  final blanks = [WallBoardBlank("a", 1200, 1200, 1440000), WallBoardBlank("b", 1200, 1200, 1440000)];
  Expect.that(WallBoardLayout.pack(blanks, 1199, 3000, 0).isErr());
  Expect.that(WallBoardLayout.pack(blanks, 1200, 3000, -1).isErr());
  Expect.equal(WallBoardLayout.pack(blanks, 1200, 2400, 3).unwrap().used.length, 2);
  Expect.equal(WallBoardLayout.mixed(blanks, 1200, 2400, 3000, 0).unwrap().stockLength(0, 2400), 2400.0);
  Expect.equal(WallBoardLayout.mixed(blanks, 1200, 2400, 3000, 3).unwrap().stockLength(0, 2400), 3000.0);
}

@:test function w1BoardsConserveAreasAndKeepCutsSeparate():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-w1.hxon"),
    extensions: MepAuthoring.extensions()).unwrap();
  final rows = HousingBoards.csv(plan).unwrap().trim().split("\n");
  rows.shift();
  Expect.equal(rows.length, 824);
  final sheets:Map<String, Array<Array<Float>>> = [];
  final marks:Map<String, Bool> = [];
  final areas:Map<String, Float> = [];
  for (row in rows) {
    final f = row.split(",");
    final key = f.slice(0, 6).join("/");
    final mark = f[0] + "/" + f[8];
    Expect.that(!marks.exists(mark));
    marks.set(mark, true);
    final batch = f[0] + f[1];
    areas.set(batch, (areas.get(batch) ?? 0) + Float.parse(f[13]).unwrapOr(Math.NaN));
    final x = Float.parse(f[9]).unwrapOr(Math.NaN);
    final y = Float.parse(f[10]).unwrapOr(Math.NaN);
    final w = Float.parse(f[11]).unwrapOr(Math.NaN);
    final h = Float.parse(f[12]).unwrapOr(Math.NaN);
    Expect.that(x >= 0 && y >= 0 && x + w <= 1200.000001 && y + h <= Float.parse(f[7]).unwrapOr(Math.NaN) + 1e-6);
    final cuts = sheets.get(key) ?? [];
    for (c in cuts) {
      Expect.that(x >= c[2] + 2.99999 || y >= c[3] + 2.99999 || c[0] >= x + w + 2.99999
        || c[1] >= y + h + 2.99999);
    }
    cuts.push([x, y, x + w, y + h]);
    sheets.set(key, cuts);
  }
  Expect.equal([for (k in sheets.keys()) if (k.startsWith("pooled/")) k].length, 111);
  Expect.equal([for (k in sheets.keys()) if (k.startsWith("wall/")) k].length, 140);
  for (batch in ["wall", "pooled"]) {
    Expect.that(Math.abs((areas.get(batch + "lining") ?? 0) - 221.3814552) < 1e-6);
    Expect.that(Math.abs((areas.get(batch + "sheathing") ?? 0) - 118.3735272) < 1e-6);
  }
}

@:test function tallWallsStackCleanlyAbove3000mmAndConserveArea():Void {
  // Single 3300 mm tall strip and 6000 mm tall strip stack vertically into courses <= sheet length.
  final tall = [
    WallBoardBlank("tall-3300", 140.5, 3300, 140.5 * 3300),
    WallBoardBlank("tall-6000", 1200, 6000, 1200 * 6000)
  ];
  final packed = WallBoardLayout.pack(tall, 1200, 3000, 3).unwrap();
  Expect.equal(packed.cuts.length, 4);
  var packedNet = 0.0;
  for (c in packed.cuts) {
    Expect.that(c.blank.height <= 3000 + 1e-6);
    Expect.that(c.y + c.blank.height <= 3000 + 1e-6);
    packedNet += c.blank.net;
  }
  Expect.that(Math.abs(packedNet - (140.5 * 3300 + 1200 * 6000)) < 1e-4);

  final mixed = WallBoardLayout.mixed(tall, 1200, 2400, 3000, 3).unwrap();
  var mixedNet = 0.0;
  for (c in mixed.cuts) {
    Expect.that(c.blank.height <= 3000 + 1e-6);
    Expect.that(c.y + c.blank.height <= mixed.stockLength(c.sheet, 2400) + 1e-6);
    mixedNet += c.blank.net;
  }
  Expect.that(Math.abs(mixedNet - (140.5 * 3300 + 1200 * 6000)) < 1e-4);

  // Casa Serra Ground storey (3300 mm clear height) produces a complete, non-overlapping wall-boards.csv.
  final serra = FramingPipeline.loadFile("../examples/housing-two-storey-hip.hxon",
    extensions: MepAuthoring.extensions()).unwrap();
  final rows = HousingBoards.csv(serra).unwrap().trim().split("\n");
  rows.shift();
  Expect.that(rows.length > 400);
  var hasGround = false;
  var hasUpper = false;
  var hasStacked = false;
  final sheets:Map<String, Array<Array<Float>>> = [];
  final marks:Map<String, Bool> = [];
  for (row in rows) {
    final f = row.split(",");
    final key = f.slice(0, 6).join("/");
    final mark = f[0] + "/" + f[8];
    Expect.that(!marks.exists(mark), 'Duplicate mark $mark');
    marks.set(mark, true);
    if (f[8].startsWith("10/")) hasGround = true;
    if (f[8].startsWith("20/")) hasUpper = true;
    if (f[8].contains("#")) hasStacked = true;
    final x = Float.parse(f[9]).unwrapOr(Math.NaN);
    final y = Float.parse(f[10]).unwrapOr(Math.NaN);
    final w = Float.parse(f[11]).unwrapOr(Math.NaN);
    final h = Float.parse(f[12]).unwrapOr(Math.NaN);
    final stockLen = Float.parse(f[7]).unwrapOr(Math.NaN);
    Expect.that(x >= 0 && y >= 0 && x + w <= 1200.000001 && y + h <= stockLen + 1e-6);
    final cuts = sheets.get(key) ?? [];
    for (c in cuts) {
      Expect.that(x >= c[2] + 2.99999 || y >= c[3] + 2.99999 || c[0] >= x + w + 2.99999
        || c[1] >= y + h + 2.99999);
    }
    cuts.push([x, y, x + w, y + h]);
    sheets.set(key, cuts);
  }
  Expect.that(hasGround && hasUpper, "Casa Serra wall-boards.csv must cover both Ground and Upper storeys");
  Expect.that(hasStacked, "Casa Serra 3300 mm Ground walls must emit stacked board courses");
}
