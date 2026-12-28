package steelkit;

import std.collections.ReadonlyArray;
import std.collections.ReadonlyMap;

/** An isolated set of products. Names are unique within each catalog. */
class ChannelCatalog {
  final entries:ReadonlyArray<Channel>;
  final index:ReadonlyMap<String, Channel>;

  public function new(sections:Array<Channel>) {
    final copied = sections.copy();
    final map:Map<String, Channel> = [];
    for (s in copied) {
      if (map.exists(s.profile)) throw Exception('Duplicate channel ${s.profile}');
      map.set(s.profile, s);
    }
    entries = copied;
    index = map;
  }

  public function all():ReadonlyArray<Channel> return entries;
  public function find(name:String):Null<Channel> return index.get(name);

  /** FERMAC Light Steel Framing catalog p. 3, https://fermac.pt/download/Catalogo.pdf.
      Nominal dimensions only. Grade and coating depend on the order. */
  public static final fermac = ChannelCatalog([
    Channel("FERMAC-LSF01", 93, 43, 0, 1.5, {manufacturer: "FERMAC", product: "LSF01"}),
    Channel("FERMAC-LSF02", 90, 43, 15, 1.5, {manufacturer: "FERMAC", product: "LSF02"}),
    Channel("FERMAC-LSF03", 153, 43, 0, 1.5, {manufacturer: "FERMAC", product: "LSF03"}),
    Channel("FERMAC-LSF04", 150, 43, 15, 1.5, {manufacturer: "FERMAC", product: "LSF04"})
  ]);

  /** Dimensions transcribed from FreeCAD-LightSteelFraming Settings.py at 48e841d. */
  public static final freecad = ChannelCatalog([
    Channel("C90S41", 90, 41, 8, 1.5),
    Channel("C150S41", 150, 41, 8, 0.8382),
    Channel("C90S41-0.838", 90, 41, 8, 0.8382),
    Channel("C200S70-2.0", 200, 70, 20, 2),
    Channel("C250S75-2.5", 250, 75, 20, 2.5),
    Channel("C250S75-3.0", 250, 75, 20, 3),
    Channel("U153S41", 153, 41, 0, 0.8382)
  ]);
}
