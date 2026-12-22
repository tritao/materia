package steelkit;

/** An isolated set of products. Names are unique within each catalog. */
class ChannelCatalog {
  final entries:Array<Channel>;
  final index:Map<String,Channel> = [];

  public function new(sections:Array<Channel>) {
    entries = sections.copy();
    for (s in entries) {
      if (index.exists(s.profile)) throw new Exception('Duplicate channel ${s.profile}');
      index.set(s.profile,s);
    }
  }

  public function all():Array<Channel> return entries.copy();
  public function find(name:String):Null<Channel> return index.get(name);

  /** Dimensions transcribed from FreeCAD-LightSteelFraming Settings.py at 48e841d. */
  public static final freecad = new ChannelCatalog([
    new Channel("C90S41",90,41,8,1.5),
    new Channel("C150S41",150,41,8,0.8382),
    new Channel("C90S41-0.838",90,41,8,0.8382),
    new Channel("C200S70-2.0",200,70,20,2),
    new Channel("C250S75-2.5",250,75,20,2.5),
    new Channel("C250S75-3.0",250,75,20,3),
    new Channel("U153S41",153,41,0,0.8382)
  ]);
}
