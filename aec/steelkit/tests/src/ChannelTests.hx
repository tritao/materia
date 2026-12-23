import std.test.Expect;
import steelkit.Channel;
import steelkit.ChannelCatalog;
import steelkit.SteelGrade;

@:test function propertiesAndCatalogIsolation():Void {
  final list = ChannelCatalog.freecad.all();
  Expect.equal(list.length, 7);
  final s = list[0];
  Expect.equal(s.stockKg(1000), 2.2137);
  Expect.equal(s.properties().area, 273.0);
  final custom = new Channel("U", 100, 30, 0, 2, new SteelGrade("Example", 7800, 350), "Demo", "001");
  final p = custom.properties();
  Expect.equal(p.area, 312.0);
  Expect.equal(Math.abs(p.centroidX - (200 + 112 * 16) / 312) < 0.00001, true);
  Expect.equal(Math.abs(p.ix - (30 * 100 * 100 * 100 - 28 * 96 * 96 * 96) / 12) < 0.00001, true);
  Expect.equal(custom.grossKg(1000), 2.4336);
  final catalog = new ChannelCatalog([custom]);
  Expect.equal(catalog.find("U")?.product ?? "", "001");
  Expect.equal(ChannelCatalog.freecad.find("U") == null, true);
  list.pop();
  Expect.equal(ChannelCatalog.freecad.all().length, 7);
}

@:test function rejectInvalidChannelsAndDuplicateProducts():Void {
  final s = new Channel("Example", 100, 30, 10, 2);
  var failures = 0;
  try {
    new ChannelCatalog([s, s]);
  } catch (e:Exception) if (e.message.contains("Duplicate channel")) failures++;
  for (lip in [-1, 1, 50]) {
    try {
      new Channel("Example", 100, 30, lip, 2);
    } catch (e:Exception) if (e.message.contains("Invalid channel")) failures++;
  }
  Expect.equal(failures, 4);
}
