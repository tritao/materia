package tests;

import app.Main.ReferenceEditorApp;
import app.blueprint.RecipeProject;
import app.blueprint.RecipeScene;
import app.blueprint.SubassemblyEdit;
import app.project.ProjectDocumentSession;
import haxeon.ui.FontCollection;
import machinekit.authoring.RecipeDocument;
import projectkit.authoring.ProjectFiles;
import std.document.Document;
import std.fs.Files;
import std.fs.TempDir;

class NestedAssemblyTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw new Exception(message);

  static function near(a:Float, b:Float, message:String):Void check(Math.abs(a - b) < 1e-5,
    message + ": " + a + " != " + b);

  static function assembly(body:String):String return 'assembly "Fixture" {\n  version = 1\n  $body\n}\n';

  static function link(id:String, document:String):String
    return 'linkedAssembly "Sub $id" #$id { document = "$document" }\n';

  static function load(source:String, parts:Map<String, String>):Result<RecipeDocument, String>
    return RecipeDocument.loadRegistered(Document.parse(source).unwrap(), parts);

  static function rejects(source:String, parts:Map<String, String>, reason:String):Void {
    switch load(source, parts) {
      case Ok(_): throw new Exception("Accepted: " + reason);
      case Err(message): check(message.contains(reason), 'Expected "$reason" in: $message');
    }
  }

  static function paths(view:app.blueprint.RecipeProject.RecipeProjection):String
    return [for (entry in (view.assembly ?? throw new Exception("No view")).occurrences()) entry.path].join(" ");

  static function composition(pair:String, lug:String):Void {
    final middle = assembly(link("ab1", "c1") + 'placement #d1 { member = "ab1" z = 30mm yaw = 90deg }');
    final top = assembly(link("e1", "f1") + link("e2", "f1") + 'linkedPart "Loose" #c1 { document = "b1" }\n'
      + 'placement #d1 { member = "e2" x = 200mm yaw = 90deg }');
    final project = new RecipeProject("nested", load(top, ["b1" => lug, "c1" => pair, "f1" => middle]).unwrap());
    defer project.close();
    final view = project.current;
    check(paths(view) == "e1/ab1/c1 e1/ab1/c2 e2/ab1/c1 e2/ab1/c2 c1", "Wrong paths: " + paths(view));
    function at(id:String, x:Float, y:Float, z:Float):Void {
      final origin = view.placementOrigin(id);
      near(origin[0], x, id + " x");
      near(origin[1], y, id + " y");
      near(origin[2], z, id + " z");
    }
    at("e1/ab1/c1", 0, -50, 30);
    at("e1/ab1/c2", 0, 50, 30);
    // The outer quarter turn composes with the inner one.
    at("e2/ab1/c1", 250, 0, 30);
    at("e2/ab1/c2", 150, 0, 30);
    at("c1", 0, 0, 0);
    final x = view.placementPose("e2/ab1/c1").location.plane.xDirection;
    near(x.x, -1, "composed rotation");
    near(view.volume("e2/ab1/c1"), view.volume("c1"), "shared geometry");
    check(view.lines().length == 0, "Containers or linked leaves were purchased");
    final entry = (view.assembly ?? throw new Exception("No view")).occurrence("e2/ab1/c2");
    check(entry.occurrenceId == "e2/ab1/c2" && entry.source.id == "e2" && entry.source.kind == "linkedAssembly"
      && entry.part == "b1", "Wrong ownership");
    check(view.memberOf(RecipeScene.objectId("e2/ab1/c2")) == "e2/ab1/c2", "Selection lost its path");
    check(RecipeScene.prepare(view, 1).records.length == 5, "Missing scene occurrences");
    check(view.source.placementValue("e2", "x") == null, "Container became draggable");

    // The local child comes first in the source. Its parent's turn and the enclosing turn both apply.
    final mounted =
      assembly('linkedPart "Tool" #c1 { document = "b1" }
      linkedPart "Base" #c2 { document = "b1" }
      placement #d1 { member = "c1" parent = "c2" x = 10mm }
      placement #d2 { member = "c2" x = 30mm yaw = 90deg }');
    final fixture = new RecipeProject("mounted", load(top, ["b1" => lug, "c1" => mounted, "f1" => middle]).unwrap());
    defer fixture.close();
    final tool = fixture.current.placementOrigin("e1/ab1/c1");
    near(tool[0], -10, "nested attachment x");
    near(tool[1], 30, "nested attachment y");
    near(tool[2], 30, "nested attachment z");
  }

  /** Nesting adds no purchases to the hardware around it. */
  static function purchases(pair:String, lug:String, motor:String):Void {
    function lines(source:RecipeDocument):String {
      final project = new RecipeProject("bom", source);
      defer project.close();
      return [for (line in project.current.lines()) line.partNumber + " x" + line.quantity].join(", ");
    }
    final alone = lines(load(motor, []).unwrap());
    final nested = load(motor.replace("version = 1\n", "version = 1\n  " + link("ee1", "c1") + link("ee2", "c1")),
      ["b1" => lug, "c1" => pair]).unwrap();
    check(alone != "" && lines(nested) == alone, "Nesting changed purchases");
  }

  static function rejections(pair:String, lug:String):Void {
    final top = assembly(link("e1", "f1"));
    function with(nested:String):Map<String, String> return ["b1" => lug, "c1" => pair, "f1" => nested];
    rejects(top, with(assembly(link("ab1", "f1"))), "cycle through documents #f1 → #f1");
    final mutual = with(assembly(link("ab1", "f2")));
    mutual.set("f2", assembly(link("ac1", "f1")));
    rejects(top, mutual, "cycle through documents #f1 → #f2 → #f1");
    rejects(top, ["b1" => lug], "unknown project document #f1");
    rejects(top, ["f1" => assembly('linkedPart "Gone" #c1 { document = "b9" }')], "unknown project part #b9");
    rejects(top, with(assembly('linkedPart "A" #c1 { document = "b1" }\n'
      + 'faceMate #f1 { parent = "c1" child = "c1" axis = "z" side = "max" }')), 'unsupported "faceMate" block');
    rejects(top, with(assembly('linkedPart "A" #c1 { document = "b1" }\nplacement #d1 { member = "ff" x = 1mm }')),
      "placement of unknown member #ff");
    final duplicate = assembly('linkedPart "A" #c1 { document = "b1" }\n'
      + 'placement #d1 { member = "c1" x = 0mm }\nplacement #d2 { member = "c1" y = 1mm }');
    rejects(duplicate, ["b1" => lug], "Duplicate placement for #c1");
    rejects(top, with(duplicate), "document #f1: duplicate placement for #c1");
    rejects(top, with('assembly "Empty" { version = 1 contract = "machinekit.recipe" }'), "no linked parts");
    // Each level links the next twice; the bound stops it long before all leaves exist.
    final wide = with(assembly(link("ab1", "w1") + link("ab2", "w1")));
    for (i in 1...12) {
      wide.set("w" + i,
        i == 11 ? pair : assembly(link("ab1", "w" + (i + 1)) + link("ab2", "w" + (i + 1))));
    }
    rejects(top, wide, "expansion exceeds 1000 occurrences");
    final deep = with(assembly(link("ab1", "w1")));
    for (i in 1...20) deep.set("w" + i, assembly(link("ab1", "w" + (i + 1))));
    deep.set("w20", pair);
    rejects(top, deep, "deeper than 16 levels");
    final relation = top.replace("version = 1\n", 'version = 1\n  linkedPart "B" #c2 { document = "b1" }\n');
    rejects(relation.replace("\n}", '\n  faceMate #f1 { parent = "e1" child = "c2" axis = "z" side = "max" }\n}'),
      with(pair), "Invalid face mate");
    rejects(relation.replace("\n}",
      '\n  fixedMate #f1 { parent = "e1" parentConnector = "a" child = "c2" childConnector = "b" }\n}'), with(pair),
      "placement only");
  }

  static function hosts(pair:String, lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/nested.project.hxon";
    final manifestText = Embed.text("../../../../nested-parts.project.hxon")
      .replace("app/examples/lug-rows.assembly.hxon", "rows.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon");
    final rows = Embed.text("../../../examples/lug-rows.assembly.hxon").replace("\n}",
      '\n  linkedPart "Loose" #c9 { document = "b1" }\n}');
    Files.writeText(manifest, manifestText).unwrap();
    Files.writeText(directory + "/rows.hxon", rows).unwrap();
    Files.writeText(directory + "/pair.hxon", pair).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();

    final session = new ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(manifest), "Nested project did not open");
    final opened = session.mechanical ?? throw new Exception("Missing projection");
    check(session.scene.records().length == 5 && session.canSaveAssembly(), "Wrong nested scene");
    session.scene.select("recipe:e2/c1");
    check(opened.current.memberOf(session.scene.selectedId) == "e2/c1", "Wrong selected path");
    near(opened.current.placementOrigin("e2/c1")[0], 50, "rotated row x");
    near(opened.current.placementOrigin("e2/c1")[1], 40, "rotated row y");
    final source = opened.current.source;
    check(opened.apply(source, source.setPlacement("c9", "z", 25)).unwrap(), "Direct part edit failed");
    session.save();
    check(Files.readText(directory + "/rows.hxon").unwrap() == opened.current.source.document.source
      && Files.readText(directory + "/pair.hxon").unwrap() == pair, "Save wrote the wrong owner");
    check(session.tryOpenDesign(manifest), "Reopen failed");
    final reopened = session.mechanical ?? throw new Exception("Missing reopened projection");
    near(reopened.current.placementOrigin("c9")[2], 25, "saved placement");
    near(reopened.current.placementOrigin("e1/c2")[1], -40, "nested placement after reopen");

    // Failures in a linked document leave the accepted assembly in place.
    function refused(nested:String, reason:String):Void {
      Files.writeText(directory + "/pair.hxon", nested).unwrap();
      var message = "";
      try session.tryOpenDesign(manifest) catch (error:Exception) message = '$error';
      check(message.contains(reason), 'Expected "$reason" in: $message');
      check(session.mechanical == reopened && !reopened.current.isClosed(), "Rejected links replaced the assembly");
    }
    refused(assembly(link("ab1", "c1")), "assembly cycle #a1 → #c1 → #c1");
    refused(assembly(link("ab1", "a1")), "assembly cycle #a1 → #c1 → #a1");
    refused(assembly(link("ab1", "ff")), "unknown document #ff");
    refused(assembly(link("ab1", "b1")), "expected an assembly for #b1");
    refused(assembly('linkedPart "A" #c1 { document = "a1" }'), "expected a part for #a1");
    Files.writeText(directory + "/pair.hxon", pair).unwrap();

    final files = ProjectFiles.open(std.fs.Path.of(manifest)).unwrap();
    final top = files.byId("a1") ?? throw new Exception("Missing root");
    check(top.parts.exists("c1") && top.parts.exists("b1"), "Missing transitive snapshots");
  }

  /** Saving a linked assembly in its own tab rebuilds the open parent. */
  static function savedChild(pair:String, lug:String):Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/nested.project.hxon";
    Files.writeText(manifest, Embed.text("../../../../nested-parts.project.hxon")
      .replace("app/examples/lug-rows.assembly.hxon", "rows.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(directory + "/rows.hxon", Embed.text("../../../examples/lug-rows.assembly.hxon")).unwrap();
    Files.writeText(directory + "/pair.hxon", pair).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = new ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    editor.documents.requestOpenPath(manifest);
    final parent = editor.session;
    final project = parent.designProject ?? throw new Exception("Missing project");
    final link = project.links.find(candidate -> candidate.id == "c1") ?? throw new Exception("Missing pair link");
    editor.openProjectLink(project, link);
    final child = editor.session;
    final opened = child.mechanical ?? throw new Exception("Missing linked assembly");
    final source = opened.current.source;
    check(opened.apply(source, source.setPlacement("c1", "x", -70)).unwrap(), "Child edit failed");
    near((parent.mechanical ?? throw new Exception("Lost parent")).current.placementOrigin("e1/c1")[0], -50,
      "Unsaved child leaked into the parent");
    editor.documents.save();
    check(editor.documents.error == null && !child.isDirty(), "Child save failed");
    near((parent.mechanical ?? throw new Exception("Lost parent")).current.placementOrigin("e1/c1")[0], -70,
      "Parent did not refresh");

    // Each child change should reach both instances of the pair together, and only on Save.
    final part = project.links.find(candidate -> candidate.id == "b1") ?? throw new Exception("Missing part link");
    final added = SubassemblyEdit.insertPart(child, opened, opened.current.source, part).unwrap();
    function checkParent(present:Bool):Void {
      final current = (parent.mechanical ?? throw new Exception("Lost parent")).current;
      final assembly = current.assembly ?? throw new Exception("Missing parent assembly");
      check(assembly.partQuantity(part.id) == (present ? 6 : 4), "Wrong quantity after child edit");
      for (row in ["e1", "e2"]) {
        check((parent.scene.object(RecipeScene.objectId(row + "/" + added)) != null) == present,
          "Stale occurrence in " + row);
      }
    }
    checkParent(false);
    editor.documents.save();
    checkParent(true);
    check(SubassemblyEdit.removePart(child, opened, opened.current.source, added).unwrap(), "Remove inserted part");
    checkParent(true);
    editor.documents.save();
    checkParent(false);
    check(child.document.undo(), "Undo saved removal");
    editor.documents.save();
    checkParent(true);
    check(Files.readText(directory + "/lug.part.hxon").unwrap() == lug, "Part file changed with its occurrences");
  }

  static function combined(pair:String, lug:String):Void {
    final parts = ["b1" => lug, "c1" => pair];
    final body = link("e1", "c1") + link("e2", "c1")
      + 'linkedPart "Seed" #c1 { document = "b1" }\n'
      + 'linearPattern "Row" #f1 { seed = "c1" count = 4 dy = 60mm suppress = [2] }';
    final project = new RecipeProject("mixed paths", load(assembly(body), parts).unwrap());
    defer project.close();
    final view = project.current;
    final published = view.assembly ?? throw new Exception("Missing assembly view");
    AssemblyViewTests.verify(view);
    check(published.relations.dependsOn("e1/c1").length == 0 && published.relations.usedBy("e1/c1").length == 0,
      "A nested leaf inherited relations from a matching root ID");
    check(published.partQuantity("b1") == 7 && published.partQuantity("c1") == 0
      && view.lines().length == 0, "Incorrect linked quantities or purchases");
    final records = RecipeScene.prepare(view, 1).records;
    check(records.length == 7 && view.memberOf("recipe:f1/2") == null, "Duplicate or suppressed records");
    for (path in ["e1/c1", "e2/c1", "c1", "f1/1", "f1/3"]) {
      final id = RecipeScene.objectId(path);
      check(records.exists(record -> record.id == id) && view.memberOf(id) == path
        && published.occurrence(path).source.id == path.split("/")[0], "Lost path or owner " + path);
    }
    rejects(assembly(body.replace('seed = "c1"', 'seed = "e1/c1"')), parts, "not a linked part");
  }

  public static function run():Void {
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    composition(pair, lug);
    combined(pair, lug);
    purchases(pair, lug, Embed.text("../../../templates/motor.assembly.hxon"));
    rejections(pair, lug);
    hosts(pair, lug);
    savedChild(pair, lug);
  }
}
