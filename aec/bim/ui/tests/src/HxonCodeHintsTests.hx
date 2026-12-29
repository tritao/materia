package materia.bim.ui.tests;

import haxeon.ui.hxon.HxonCodeState;
import materia.arch.Plan;
import materia.arch.WindowBlueprint.WindowBlueprintParams;
import materia.bim.ui.HxonCodePanel;
import materia.building.SiteDocument;
import materia.project.authoring.ComponentAssembly;
import materia.project.drawing.MechanicalDrawingDocument;
import materia.project.scene.RepositoryFiles;
import materia.supply.SupplyCatalog;
import std.document.DocumentVariant;
import std.document.ImportResolver;
import std.fs.Files;
import std.fs.Path;
import std.schema.HxonCodeHints;
import std.schema.HxonCodeIndex;
import std.schema.Schema;

/** What the Code panel says about HXON text, and what it offers at the caret via `std.schema.HxonAssist`. */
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

  static function check(ok:Bool, reason:String):Void if (!ok) throw Exception(reason);

  static function has(text:String, part:String):Void check(text.contains(part), 'Expected "$part" in "$text"');

  static function schema() return Plan.schema().unwrap();

  static function hints(source:String, applied:Bool = true, ?variant:DocumentVariant):HxonCodeHints
    return HxonCodeHints(HxonCodeIndex(source, schema()), schema(),
      applied ? HxonCodeHints.bind(Plan.load(source).unwrap().binding) : null, variant);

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
      ?? throw Exception('Nothing to say about "$text"');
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
    // A comment has no hint.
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

  /** Unapplied drafts get schema-backed `HxonAssist` hover on valid drafts and scan fallback on broken drafts. */
  static function drafts():Void {
    final validDraft = hints(HOUSE, false).hover(at(HOUSE, "face")) ?? throw Exception("Missing draft hint");
    has(validDraft.title, 'face = "south"');
    has(validDraft.detail, "one of east");
    final broken = HOUSE + '\n  wall "Broken" #b2 {\n    face = ';
    final brokenHint = hints(broken, false).hover(at(broken, "face", "#b2"))
      ?? throw Exception("Missing broken-draft hint");
    check(brokenHint.title == "wall.face", brokenHint.title);
    has(brokenHint.detail, "one of east");
  }

  /** A composed document names the file that a value is from. */
  static function variants():Void {
    final option = 'variant "Tall" { base = "house.hxon" set "a2" { ceilingHeight = 2.8m } }';
    final variant = DocumentVariant.load("plans/tall.hxon",
      path -> Ok(path.endsWith("tall.hxon") ? option : HOUSE)).unwrap() ?? throw Exception("Missing variant");
    final text = variant.source;
    has(hover("ceilingHeight = 2.8m", variant:, source: text).detail, "set in tall.hxon");
    has(hover("width = 4m", "#a2", variant, text).detail, "set in house.hxon");
    has(hover("space", "#10", variant, text).detail, "of house.hxon)");
    // An edit that is not saved yet will go to the variant's own file.
    final edited = text.replace("depth = 3m", "depth = 3.5m");
    has(hover("depth = 3.5m", variant:, source: edited).detail, "set in tall.hxon");
  }

  /** The labels offered at the `|` in `text` using `state` (or default Building `HxonCodeState`). */
  static function offered(text:String, ?state:HxonCodeState):Array<String> {
    final split = text.splitOnce("|");
    final source = text.replace("|", "");
    final code = state ?? HxonCodeState(schema());
    final found = code.complete(source, split == null ? 0 : split.before.codePointCount());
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

  /** `#id.field` completion, hover, and go-to-definition via `HxonCodeState` + `std.schema.HxonAssist`. */
  static function referenceFields():Void {
    final code = HxonCodeState(schema());
    final withRef = HOUSE.replace("depth = space.id_a2.depth", "depth = #a2.depth");
    final fieldsAtDot = offered(HOUSE.replace("depth = space.id_a2.depth", "depth = #a2.|"), code);
    check(fieldsAtDot.contains("width") && fieldsAtDot.contains("depth") && fieldsAtDot.contains("ceilingHeight"),
      'Expected space fields after #a2., got $fieldsAtDot');
    final narrowed = offered(HOUSE.replace("depth = space.id_a2.depth", "depth = #a2.ceilingH|"), code);
    check(narrowed.join(",") == "ceilingHeight", 'Expected ceilingHeight after #a2.ceilingH, got $narrowed');

    final refHover = code.hoverAt(withRef, at(withRef, "depth", "#a2."))
      ?? throw Exception("Missing hover on #a2.depth");
    has(refHover.title, "depth = 3m");
    has(refHover.detail, "length");

    final refDef = code.definitionAt(withRef, at(withRef, "depth", "#a2."))
      ?? throw Exception("Missing definition on #a2.depth");
    check(!refDef.imported && refDef.blockId == "a2" && refDef.line == HxonCodeState.lineAtOffset(withRef,
      at(withRef, "depth = 3m")), 'Unexpected #a2.depth definition: line=${refDef.line}');
  }

  /** Cross-file `import "..."` completion, hover, and definition on `housing-t2.hxon`. */
  static function importedSymbols():Void {
    final path = RepositoryFiles.resolve("aec/framing/examples/housing-t2.hxon").replace("\\", "/");
    final source = Files.readText(path).unwrap();
    final resolver:ImportResolver = target -> Files.readText(Path.of(target)).mapErr(e -> '$e');
    final code = HxonCodeState(schema(), resolver, path);

    // Cross-file `#id` completion for window types (#fe3 from casa-patio-lgs.hxon) and rooms (#a1 from t2-plan).
    final prefix = source.splitOnceLast("}")?.before ?? source;
    final winDraft = prefix + '  wall "Check" #w_chk { owner = #a1 face = "north" window "W" #w_1 { type = | } }\n}';
    final winSplit = winDraft.splitOnce("|");
    final winComp = code.complete(winDraft.replace("|", ""), winSplit == null ? 0 : winSplit.before.codePointCount())
      ?? throw Exception("Missing imported windowType completions");
    final fe3Item = winComp.items.find(item -> item.text == "#fe3")
      ?? throw Exception("Expected imported #fe3 in windowType completions");
    check(fe3Item.doc == "casa-patio-lgs.hxon", 'Expected casa-patio-lgs.hxon doc, got ${fe3Item.doc}');

    final ownerChoices = offered(prefix + '  wall "Check" #w_chk { owner = | }\n}', code);
    check(ownerChoices.exists(label -> label.startsWith("#a1")),
      'Expected imported #a1 space in owner completions: $ownerChoices');

    // Cross-file `#id.field` completion on imported `#fe3`.
    final fe3Fields = offered(prefix + '  wall "Check" #w_chk { owner = #a1 face = "north" along = #fe3.| }\n}',
      code);
    check(fe3Fields.contains("width") && fe3Fields.contains("height") && fe3Fields.contains("sill"),
      'Expected imported #fe3 windowType fields, got $fe3Fields');

    // Cross-file hover on imported `#c2` in `exterior = #c2`.
    final c2Hover = code.hoverAt(source, at(source, "#c2"))
      ?? throw Exception("Missing hover on imported #c2");
    has(c2Hover.title, "#c2");
    has(c2Hover.title, "Ctrl-click");
    has(c2Hover.detail, "casa-patio-lgs.hxon");

    // Cross-file go-to-definition on `#c2` and on `import "..."`.
    final c2Def = code.definitionAt(source, at(source, "#c2"))
      ?? throw Exception("Missing definition on imported #c2");
    check(c2Def.imported && c2Def.blockId == "c2" && c2Def.file.endsWith("casa-patio-lgs.hxon") && c2Def.line > 10,
      'Unexpected #c2 definition: ${c2Def.file}:${c2Def.line}');

    final impDef = code.definitionAt(source, at(source, "casa-patio-lgs.hxon"))
      ?? throw Exception("Missing definition on import directive");
    check(impDef.imported && impDef.file.endsWith("casa-patio-lgs.hxon") && impDef.line == 1,
      'Unexpected import definition: ${impDef.file}:${impDef.line}');
  }

  /** Range bounds (`min`/`max`/unit) hover/completion and multi-schema `HxonCodeState` support. */
  static function rangeBoundsAndMultiSchema():Void {
    // 1. `@:Range` min/max/unit bounds from `WindowBlueprintParams`.
    final winSchema = Schema.fromType<WindowBlueprintParams>("window").unwrap();
    final winCode = HxonCodeState(winSchema);
    final winSrc = 'window {\n  width = 1200mm\n  operation = "fixed"\n}';
    final widthHover = winCode.hoverAt(winSrc, at(winSrc, "width = 1200mm"))
      ?? throw Exception("Missing hover on ranged width");
    has(widthHover.title, "width = 1200mm");
    has(widthHover.detail, "[0.4m..3.6m]");
    has(widthHover.detail, "Nominal rough opening width");

    final winFieldComp = winCode.complete("window {\n  \n}", "window {\n  ".codePointCount())
      ?? throw Exception("Missing window field completions");
    final widthItem = winFieldComp.items.find(item -> item.label == "width")
      ?? throw Exception("Missing width completion");
    has(widthItem.detail ?? "", "[0.4m..3.6m]");
    check(offered('window {\n  operation = |\n}', winCode).join(",") == "fixed,sliding,casement,tilt-and-turn",
      "Wrong window operation choices");

    // 2. `Site` schema (`materia.building.SiteDocument.schema()`).
    final siteCode = HxonCodeState(SiteDocument.schema().unwrap());
    final siteSrc =
      'Site "Plot" #s1 {\n  terrain "Ground" #t1 {\n    platform "Pad" #p1 {\n      edge = "batter"\n    }\n  }\n}';
    final siteChildren = offered('Site "Plot" #s1 {\n  |\n}', siteCode);
    check(siteChildren.contains("terrain { }") && siteChildren.contains("building { }")
      && siteChildren.contains("access { }"), 'Wrong Site child blocks: $siteChildren');
    check(offered(siteSrc.replace('edge = "batter"', 'edge = |'), siteCode).join(",") == "vertical,batter,retained",
      "Wrong Site platform.edge choices");
    final edgeHover = siteCode.hoverAt(siteSrc, at(siteSrc, 'edge = "batter"'))
      ?? throw Exception("Missing hover on Site platform.edge");
    has(edgeHover.detail, "one of vertical, batter, retained");

    // 3. `SupplyCatalog` schema (`materia.supply.SupplyCatalog.schema()`).
    final supplyCode = HxonCodeState(SupplyCatalog.schema().unwrap());
    final supplySrc = 'SupplyCatalog "PT" #cat1 {\n'
      + '  supplier "Iberia" #sup_pt { country = "PT" }\n'
      + '  shipment "Box 40" #ship_1 { freight = 2000 volume = 60 mass = 20000 date = "2026-01-01" basis = "FOB" }\n'
      + '  part "Boards" #pt1 {\n'
      + '    product "OSB" #pr1 {\n'
      + '      unit = "m2"\n'
      + '      offer "OSB 15mm" #o1 {\n'
      + '        supplier = #sup_pt\n'
      + '      }\n'
      + '    }\n'
      + '  }\n'
      + '}';
    check(offered(supplySrc.replace("supplier = #sup_pt", "supplier = |"), supplyCode).join(",") == "#sup_pt Iberia",
      "SupplyCatalog offer.supplier should filter to supplier blocks");
    check(offered(supplySrc.replace("supplier = #sup_pt", "supplier = #sup_pt\n        shipment = |"), supplyCode)
      .join(",") == "#ship_1 Box 40", "SupplyCatalog offer.shipment should filter to shipment blocks");
    final supHover = supplyCode.hoverAt(supplySrc, at(supplySrc, "#sup_pt", "supplier ="))
      ?? throw Exception("Missing hover on SupplyCatalog #sup_pt");
    has(supHover.title, "supplier Iberia  #sup_pt");

    // 4. `ComponentAssembly` schema (including `@:rename("package")`!).
    final asmCode = HxonCodeState(ComponentAssembly.schema());
    check(offered('assembly "Cell" #a1 {\n  length_unit = |\n}', asmCode).join(",") == "mm,cm,m,in,ft",
      "Wrong ComponentAssembly length_unit choices");
    final useFields = offered('assembly "Cell" #a1 {\n  use "motor" {\n    |\n  }\n}', asmCode);
    check(useFields.contains("component") && useFields.contains("package") && useFields.contains("version"),
      'Expected @:rename("package") field in ComponentAssembly use completions: $useFields');

    // 5. `MechanicalDrawingDocument` schema (`.drawing.hxon`, including `@:rename` snake_case fields & child blocks).
    final drawCode = HxonCodeState(MechanicalDrawingDocument.schema());
    check(offered('drawing "M101" {\n  format = |\n}', drawCode).join(",") == "A0,A1,A2,A3,A4,A5",
      "Wrong MechanicalDrawingDocument format choices");
    final drawMembers = offered('drawing "M101" {\n  |\n}', drawCode);
    check(drawMembers.contains("section_axis") && drawMembers.contains("hidden_lines")
      && drawMembers.contains("auto_balloons") && drawMembers.contains("drawn_by")
      && drawMembers.contains("assoc_dim { }") && drawMembers.contains("diameter_dim { }")
      && drawMembers.contains("detail { }"),
      'Expected snake_case fields and child blocks in .drawing.hxon completions: $drawMembers');
    final gdtFields = offered('drawing "M101" {\n  gdt #g1 {\n    |\n  }\n}', drawCode);
    check(gdtFields.contains("datum_a") && gdtFields.contains("target_x") && gdtFields.contains("symbol"),
      'Expected @:rename fields in .drawing.hxon gdt completions: $gdtFields');
  }

  /** A lock's target is text in the schema, yet the Code panel follows it as a reference. */
  static function lockTargets():Void {
    final source = 'lock "width" #k1 { target = /* the door */ "d1" length = 1m }\nnote "d1" #n1 { target = "d1" }';
    final index = HxonCodeIndex(source, schema());
    check(HxonCodePanel.lockTarget(index, at(source, '"d1"', "the door")) == "d1", "A lock's target names no block");
    check(HxonCodePanel.lockTarget(index, at(source, '"width"')) == null, "A lock's label is a target");
    check(HxonCodePanel.lockTarget(index, at(source, "length")) == null, "Another field of a lock is a target");
    check(HxonCodePanel.lockTarget(index, at(source, '"d1"', "note")) == null, "Another block's text is a target");
  }

  public static function run():Void {
    lockTargets();
    fields();
    blocks();
    references();
    drafts();
    variants();
    completion();
    referenceFields();
    importedSymbols();
    rangeBoundsAndMultiSchema();
  }
}

@:test function hxonCodeHints():Void HxonCodeHintsTests.run();
