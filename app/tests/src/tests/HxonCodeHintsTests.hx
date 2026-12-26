package tests;

import app.HxonCodeHints;
import app.HxonCodeIndex;
import archkit.Plan;
import projectkit.authoring.DocumentVariant;

/** What the Code panel says about HXON text, and what it offers at the caret. */
class HxonCodeHintsTests {
  /** The accent makes byte and codepoint offsets differ. */
  static final HOUSE =
    '// Café
Building "House" #1 {
  exterior = #e0 partition = "e0"
  defaults space { ceilingHeight = 2.4m }
  assembly "Wall" #e0 { layer "Block" #e01 { thickness = 200mm } }
  assembly "Tiles" #e2 { layer "Tile" #e21 { thickness = 10mm } }
  doorType "Entry" #e4 { width = 1m height = 2m handle = "pull" }
  level "Ground" #10 {
    elevation = 0m height = 3m
    space "Hall" #a1 { use = "hall" width = 4m depth = space.id_a2.depth floorFinish = #e2 }
    space "Study" #a2 { use = "study" x = 4m width = 4m depth = 3m ceilingHeight = 2.6m }
  }
  wall "South" #b1 { owner = #a1 face = "south" assembly = #e0 door "Entry" #d1 { along = 1m type = #e4 } }
}';

  static function check(ok:Bool, reason:String):Void if (!ok) throw new Exception(reason);

  static function has(text:String, part:String):Void check(text.contains(part), 'Expected "$part" in "$text"');

  static function schema() return Plan.schema().unwrap();

  static function hints(source:String, applied:Bool = true, ?variant:DocumentVariant):HxonCodeHints
    return new HxonCodeHints(new HxonCodeIndex(source, schema()), schema(),
      applied ? Plan.load(source).unwrap().binding : null, variant);

  /** The offset inside the first `text` after `from`, in codepoints. */
  static function at(source:String, text:String, from:String = ""):Int {
    final fromIdx = from == "" ? source.startIndex() : source.find(from);
    final start = fromIdx == null ? null : source.find(text, fromIdx);
    check(start != null, 'Missing "$text"');
    return start == null ? 0 : source.slice(source.startIndex(), start).codePointCount();
  }

  static function hover(text:String, from:String = "", ?variant:DocumentVariant, ?source:String):HxonHint {
    final document = source ?? HOUSE;
    return hints(document, variant:).hover(at(document, text, from))
      ?? throw new Exception('Nothing to say about "$text"');
  }

  static function fields():Void {
    final set = hover("ceilingHeight = 2.6m");
    has(set.title, "ceilingHeight = 2.6m");
    has(set.detail, "set here");
    has(set.detail, "instead of 2.4m from defaults space");
    has(set.detail, "length");
    has(hover("depth", "#a1").title, "depth = space.id_a2.depth → 3");
    has(hover("ceilingHeight", "defaults").detail, "default for every space");
    has(hover('"south"').detail, "one of east, west, north, south");
    // A value that a formula or the text only mentions is not explained as a field.
    check(hints(HOUSE).hover(0) == null, "A comment has a hint");
  }

  static function blocks():Void {
    final hall = hover("space", 'height = 3m');
    has(hall.title, 'space Hall  #a1');
    has(hall.detail, "ceilingHeight = 2.4m (defaults space, line 4)");
    has(hall.detail, "(schema default)");
    has(hover("door ").detail, 'handle = "pull" (from doorType #e4)');
    has(hover("#a2", "level").title, "space Study");
  }

  static function references():Void {
    final tiles = hover("#e2", "floorFinish");
    has(tiles.title, "assembly Tiles  #e2");
    has(tiles.title, "Ctrl-click");
    has(hover("#e4", "along").detail, "width = 1m  ·  height = 2m");
    has(hover('"e0"').title, "assembly Wall");
    final missing = HOUSE.replace("floorFinish = #e2", "floorFinish = #nope");
    check(hints(missing, false).hover(at(missing, "#nope"))?.title == "Unresolved reference #nope",
      "A missing block has no message");
  }

  /** Text that is not applied yet has no values, but the schema still explains its fields. */
  static function drafts():Void {
    final hint = hints(HOUSE, false).hover(at(HOUSE, "face")) ?? throw new Exception("Missing hint");
    check(hint.title == "wall.face", hint.title);
    has(hint.detail, "one of east");
    check(hints(HOUSE, false).hover(at(HOUSE, "space", "height = 3m"))?.detail == "", "A draft has values");
  }

  /** A composed document names the file that a value is from. */
  static function variants():Void {
    final option = 'variant "Tall" { base = "house.hxon" set "a2" { ceilingHeight = 2.8m } }';
    final variant = DocumentVariant.load("plans/tall.hxon",
      path -> Ok(path.endsWith("tall.hxon") ? option : HOUSE)).unwrap() ?? throw new Exception("Missing variant");
    final text = variant.source;
    has(hover("ceilingHeight = 2.8m", variant:, source: text).detail, "set in tall.hxon");
    has(hover("width = 4m", "#a2", variant, text).detail, "set in house.hxon");
    has(hover("space", "#10", variant, text).detail, "of house.hxon)");
    // An edit that is not saved yet will go to the variant's own file.
    final edited = text.replace("depth = 3m", "depth = 3.5m");
    has(hover("depth = 3.5m", variant:, source: edited).detail, "set in tall.hxon");
  }

  /** The labels offered at the `|` in `text`. */
  static function offered(text:String):Array<String> {
    final split = text.splitOnce("|");
    final source = text.replace("|", "");
    final found = hints(source, false).complete(split == null ? 0 : split.before.codePointCount());
    return found == null ? [] : found.items.map(item -> item.label);
  }

  static function completion():Void {
    function inWall(text:String):Array<String>
      return offered((HOUSE.splitOnceLast("}")?.before ?? HOUSE) + '  wall "New" #n1 { $text }\n}');
    check(inWall("face = |").join(",") == "east,west,north,south", "Wrong values: " + inWall("face = |"));
    check(inWall('face = "s|').join(",") == "south", "What is typed does not narrow the values");
    check(inWall('face = "south"|').join(",") == "east,west,north", "A complete value cannot be changed");
    check(inWall("assembly = |").join(",") == "#e0 Wall,#e2 Tiles", "Wrong references: " + inWall("assembly = |"));
    check(inWall("owner = #a|").join(",") == "#a1 Hall,#a2 Study", "Wrong rooms: " + inWall("owner = #a|"));
    final parts = inWall('face = "south" |');
    check(parts.contains("owner") && parts.contains("door { }") && !parts.contains("face"), 'Wrong parts: $parts');
    check(inWall("ow|").join(",") == "owner", "What is typed does not narrow the fields");
    for (text in ["// fa|", 'wall "Other" |', "along = 3 + |", "along = 3|"])
      check(inWall(text).length == 0, 'Something is offered after $text');
    check(offered(HOUSE.replace("defaults space", "defaults sp|")).contains("space"), "No kinds after defaults");
    final purlins = offered(HOUSE.replace("  wall ", "  purlins { walls = [#b1, |] }\n  wall "));
    check(purlins.join(",") == "#b1 South", 'Wrong list items: $purlins');
  }

  public static function run():Void {
    fields();
    blocks();
    references();
    drafts();
    variants();
    completion();
  }
}
