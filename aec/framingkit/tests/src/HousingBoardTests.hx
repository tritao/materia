import deliverykit.HousingBoards;
import framingkit.WallBoardLayout;
import framingkit.WallBoardLayout.WallBoardBlank;
import std.test.Expect;
import framingkit.authoring.FramingPipeline;

@:test function boardGapsAndLengthsConstrainPurchase():Void {
  final blanks = [new WallBoardBlank("a", 1200, 1200, 1440000), new WallBoardBlank("b", 1200, 1200, 1440000)];
  Expect.that(WallBoardLayout.pack(blanks, 1199, 3000, 0).isErr());
  Expect.that(WallBoardLayout.pack(blanks, 1200, 3000, -1).isErr());
  Expect.equal(WallBoardLayout.pack(blanks, 1200, 2400, 3).unwrap().used.length, 2);
  Expect.equal(WallBoardLayout.mixed(blanks, 1200, 2400, 3000, 0).unwrap().stockLength(0, 2400), 2400.0);
  Expect.equal(WallBoardLayout.mixed(blanks, 1200, 2400, 3000, 3).unwrap().stockLength(0, 2400), 3000.0);
}

@:test function w1BoardsConserveAreasAndKeepCutsSeparate():Void {
  final plan = FramingPipeline.load(Embed.text("../../examples/housing-t2-w1.hxon")).unwrap();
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
    final x = Float.parse(f[9]).unwrapOr(Math.NaN), y = Float.parse(f[10]).unwrapOr(Math.NaN);
    final w = Float.parse(f[11]).unwrapOr(Math.NaN), h = Float.parse(f[12]).unwrapOr(Math.NaN);
    Expect.that(x >= 0 && y >= 0 && x + w <= 1200.000001 && y + h <= Float.parse(f[7]).unwrapOr(Math.NaN) + 1e-6);
    final cuts = sheets.get(key) ?? [];
    for (c in cuts) Expect.that(x >= c[2] + 2.99999 || y >= c[3] + 2.99999 || c[0] >= x + w + 2.99999
      || c[1] >= y + h + 2.99999);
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
