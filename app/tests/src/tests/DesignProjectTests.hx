package tests;

import app.Main.ReferenceEditorApp;
import haxeon.ui.FontCollection;
import haxeon.ui.LayoutFrame;
import haxeon.ui.core.UiEvent.UiEventKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import machinekit.recipe.ui.RecipeHostSurface.RecipeSessionState;
import projectkit.authoring.ProjectFiles;
import std.expression.Units;
import std.fs.Files;
import std.fs.TempDir;

class DesignProjectTests {
  static function check(ok:Bool, message:String):Void if (!ok) throw Exception(message);

  static function axialOffsets(source:machinekit.authoring.RecipeDocument, lug:String):Void {
    final initial = source.setTwist(source.coaxialMates()[0], 45).unwrap().setPlacement("c2", "pitch", 30).unwrap()
      .setPlacement("c2", "roll", 20).unwrap().setPlacement("c1", "z", 27).unwrap();
    final project = machinekit.recipe.ui.RecipeProject("offset", initial);
    defer project.close();
    function change(value:Null<Float>):Void {
      final view = project.current;
      final doc = view.source;
      check(project.apply(doc, doc.setOffset(doc.coaxialMates()[0], value, view.placementPose("c1"))).unwrap(),
        "Axial offset edit failed");
    }
    function distance(view:machinekit.recipe.ui.RecipeProject.RecipeProjection, mm:Float):Void {
      final parent = view.placementPose("c2").location.plane;
      final child = view.placementPose("c1").location.plane;
      final delta = child.origin.subtract(parent.origin);
      check(delta.subtract(parent.normal.scale(mm)).length() < 1e-5,
        "Incorrect inclined displacement " + delta.length());
      check(Math.abs(parent.xDirection.dot(child.xDirection) - Math.sqrt(0.5)) < 1e-6, "Offset changed twist");
    }
    change(0);
    distance(project.current, 12);
    check(project.current.source.placementValue("c1", "z") == null, "Travel remained editable");
    project.document.undo();
    check(project.current.source.placementValue("c1", "z") == 27, "Undo lost travel");
    change(-4);
    distance(project.current, 8);
    change(2);
    distance(project.current, 14);
    final locked = project.current.source;
    function choose(key:String, value:String):Void {
      final doc = project.current.source;
      check(project.apply(doc, doc.setInsertion(doc.coaxialMates()[0], key, value)).unwrap(), "Failed to edit " + key);
    }
    choose("entrySide", "negative");
    distance(project.current, -2);
    check(project.current.placementPose("c1").location.plane.normal
      .dot(project.current.placementPose("c2").location.plane.normal) < -0.999999, "Fastener did not reverse");
    project.document.undo();
    distance(project.current, 14);
    project.document.redo();
    distance(project.current, -2);
    change(-4);
    distance(project.current, 4);
    change(2);
    choose("parentEnd", "exit");
    distance(project.current, 10);
    choose("childEnd", "trailing");
    distance(project.current, 22);
    final reversed = project.current.source;
    final parsed = machinekit.authoring.RecipeDocument.loadRegistered(std.document.Document
      .parse(reversed.document.source).unwrap(), ["b1" => lug.replace("amount = 12mm", "amount = 24mm")]).unwrap();
    final restored = machinekit.recipe.ui.RecipeProject("opposite", parsed);
    defer restored.close();
    distance(restored.current, 46);
    final freed = reversed.releaseCoaxial(reversed.coaxialMates()[0], project.current.placementPose("c1")).unwrap();
    final loose = machinekit.recipe.ui.RecipeProject("reverse-release", freed);
    defer loose.close();
    distance(loose.current, 22);
    check(loose.current.placementPose("c1").location.plane.normal
      .dot(project.current.placementPose("c1").location.plane.normal) > 0.999999, "Release flipped fastener");
    choose("entrySide", "positive");
    distance(project.current, -10);
    choose("parentEnd", "entry");
    distance(project.current, 2);
    choose("childEnd", "leading");
    distance(project.current, 14);
    if (locked.setInsertion(locked.coaxialMates()[0], "parentEnd", "leading") is Ok(_))
      throw Exception("Invalid parent end accepted");
    final formula = machinekit.authoring.RecipeDocument.loadRegistered(std.document.Document
      .parse(locked.document.source.replace("offset = 2mm", "offset = 1mm + 1mm")).unwrap(),
      ["b1" => lug.replace("amount = 12mm", "amount = 24mm")]).unwrap();
    check(!formula.editableOffset(formula.coaxialMates()[0]), "Editable offset formula");
    final reopened = machinekit.recipe.ui.RecipeProject("resized", formula);
    defer reopened.close();
    distance(reopened.current, 26);
    final released = locked.releaseCoaxial(locked.coaxialMates()[0], project.current.placementPose("c1")).unwrap();
    final detached = machinekit.recipe.ui.RecipeProject("detached", released);
    defer detached.close();
    distance(detached.current, 14);
    change(null);
    distance(project.current, 14);
    check(project.current.source.placementValue("c1", "z") != null, "Free travel remained locked");
    final driven = source.constrainFace("c1", "c2", "z", 1, 2).unwrap();
    check(!driven.editableOffset(driven.coaxialMates()[0]), "Face gap can be overridden");
    if (driven.setOffset(driven.coaxialMates()[0], 3, project.current.placementPose("c1")) is Ok(_))
      throw Exception("Overwrote face gap");
  }

  static function twistMates(source:machinekit.authoring.RecipeDocument, lug:String):Void {
    final base = source.setPlacement("c2", "yaw", 30).unwrap().setPlacement("c1", "yaw", -20).unwrap();
    final mate = base.coaxialMates()[0];
    final project = machinekit.recipe.ui.RecipeProject("twist", base);
    defer project.close();
    function checkAngle(angle:Float):Void {
      final x = project.current.placementPose("c1").location.plane.xDirection;
      final rad = angle * Math.PI / 180;
      check(Math.abs(x.x - Math.cos(rad)) < 1e-7 && Math.abs(x.y - Math.sin(rad)) < 1e-7, "Wrong twist at " + angle);
    }
    checkAngle(-20);
    check(project.apply(base, base.setTwist(mate, 0)).unwrap(), "Zero lock rejected");
    checkAngle(30);
    final locked = project.current.source;
    check(locked.placementValue("c1", "yaw") == null, "Twist allowed competing yaw");
    check(project.apply(locked, locked.setTwist(locked.coaxialMates()[0], -90)).unwrap(), "Negative twist rejected");
    checkAngle(-60);
    final edited = project.current.source;
    if (edited.setTwist(edited.coaxialMates()[0], Math.NaN) is Ok(_))
      throw Exception("Accepted non-finite twist");
    final formula = machinekit.authoring.RecipeDocument.loadRegistered(std.document.Document
      .parse(edited.document.source.replace("-90deg", "-45deg * 2")).unwrap(), ["b1" => lug]).unwrap();
    check(!formula.editableTwist(formula.coaxialMates()[0]), "Editable twist formula");
    final reopened = machinekit.recipe.ui.RecipeProject("reopened", formula.setPlacement("c2", "yaw", 90).unwrap());
    defer reopened.close();
    check(Math.abs(reopened.current.placementPose("c1").location.plane.xDirection.x - 1) < 1e-7,
      "Twist did not follow parent");
    check(project.apply(edited, edited.setTwist(edited.coaxialMates()[0], null)).unwrap(), "Free twist failed");
    checkAngle(-20);
    project.document.undo();
    checkAngle(-60);
    check(project.apply(edited,
      edited.releaseCoaxial(edited.coaxialMates()[0], project.current.placementPose("c1"))).unwrap(),
      "Release twisted mate failed");
    checkAngle(-60);
    final tilted = edited.setPlacement("c2", "pitch", 30).unwrap().setPlacement("c1", "z", 10).unwrap();
    final sloped = machinekit.recipe.ui.RecipeProject("twisted slope", tilted);
    defer sloped.close();
    final parent = sloped.current.placementPose("c2").location.plane;
    final child = sloped.current.placementPose("c1").location.plane;
    check(child.normal.dot(parent.normal) > 0.999999 && child.xDirection.dot(parent.yDirection) < -0.999999
      && Math.abs(child.origin.z - 10) < 1e-7
      && child.origin.subtract(parent.origin).cross(parent.normal).length() < 1e-7,
      "Inclined twist changed alignment or depth");
  }

  /** Saving an assembly variant edits its active layer. A part variant follows edits to its base. */
  static function linkedVariants():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/demo.project.hxon";
    final assembly = directory + "/offset.hxon";
    final base = directory + "/pair.hxon";
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final wide = 'variant "Wide" { base = "lug.part.hxon" set "42" { length = 9mm } }';
    Files.writeText(base, pair).unwrap();
    Files.writeText(directory + "/lug.part.hxon", lug).unwrap();
    Files.writeText(directory + "/wide.part.hxon", wide).unwrap();
    Files.writeText(assembly, 'variant "Offset" { base = "pair.hxon" set "d1" { x = -65mm } }').unwrap();
    Files.writeText(manifest,
      'project "Demo" {
      version = 1
      root = "a1"
      document "Offset" #a1 { kind = "assembly" source = "offset.hxon" }
      document "Wide" #b1 { kind = "part" source = "wide.part.hxon" }
      document "Base" #b2 { kind = "part" source = "lug.part.hxon" }
      document "Pair" #a2 { kind = "assembly" source = "pair.hxon" }
    }')
      .unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    editor.documents.requestOpenPath(manifest);
    final tab = editor.session;
    final project = tab.designProject ?? throw Exception("Variant project failed: " + editor.documents.error);
    function current():machinekit.recipe.ui.RecipeProject return tab.mechanical ?? throw Exception("Missing variant");
    function move(x:Float):Void {
      final owner = current();
      final before = owner.current.source;
      check(owner.apply(before, before.setPlacement("c1", "x", x)).unwrap(), "Variant placement refused");
    }
    check(current().current.placementOrigin("c1")[0] == -65, "Missing variant override");
    for (x in [-70, -75]) {
      move(x);
      tab.save();
      check(!tab.isDirty() && Files.readText(base).unwrap() == pair
        && Files.readText(assembly).unwrap().startsWith("variant "), "Overwrote variant or base");
    }
    check(tab.tryOpenDesign(manifest) && current().current.placementOrigin("c1")[0] == -75, "Lost variant on reopen");
    final original = current();
    final volume = original.current.volume("c1");
    editor.openProjectLink(project, project.links[2]);
    final part = editor.session.scene.part ?? throw Exception("Missing base part");
    check(part.edit("b1", "amount", Units.lengthMm(24), part.revision).unwrap(), "Base edit refused");
    editor.documents.save();
    check(original.current.isClosed() && Math.abs(current().current.volume("c1") - volume * 2) < 0.01
      && current().current.placementOrigin("c1")[0] == -75, "Base change failed to refresh variant");
    move(-80);
    final pending = current();
    check(part.edit("b1", "amount", Units.lengthMm(18), part.revision).unwrap(), "Second base edit");
    editor.documents.save();
    check(tab.isDirty() && tab.assemblyRefreshError != null && pending == current()
      && pending.current.placementOrigin("c1")[0] == -80, "Refresh discarded pending placement");

    function shows(factor:Float, x:Float, message:String):Void {
      final view = current().current;
      check(!tab.isDirty() && tab.assemblyRefreshError == null && !view.isClosed()
        && Math.abs(view.volume("c1") - volume * factor) < 0.01 && view.placementOrigin("c1")[0] == x,
        '$message: ${tab.assemblyRefreshError}');
    }
    function savePart(mm:Float):Void {
      editor.switchTab(1);
      check(part.edit("b1", "amount", Units.lengthMm(mm), part.revision).unwrap(), "Part edit refused");
      editor.documents.save();
      check(editor.documents.error == null, "Part save failed: " + editor.documents.error);
    }
    final frame = LayoutFrame(1320, 900);
    function step(command:String):Void {
      editor.switchTab(0);
      editor.commands.execute(command);
      editor.submit(frame);
    }
    tab.save();
    shows(1.5, -80, "Save did not retry the refresh");
    check(pending.current.isClosed(), "Retry kept the old projection");

    // Several saves while dirty, then undo to the saved state.
    move(-85);
    savePart(30);
    savePart(36);
    check(tab.isDirty() && current().current.placementOrigin("c1")[0] == -85, "Repeated saves lost an edit");
    step("editor.undo");
    shows(3, -80, "Undo did not retry the refresh");

    // Undo leaves the saved state, and redo returns to it.
    move(-85);
    tab.save();
    step("editor.undo");
    savePart(24);
    check(tab.isDirty() && tab.document.canRedo && tab.assemblyRefreshError != null, "Refresh dropped the redo entry");
    step("editor.redo");
    shows(2, -85, "Redo did not retry the refresh");

    // A part that no longer builds does not stop the save, and the last good geometry stays.
    final lugPath = directory + "/lug.part.hxon";
    function breakPart():String {
      final text = Files.readText(lugPath).unwrap();
      Files.writeText(lugPath, text.replace('source = "a1"', 'source = "missing"')).unwrap();
      return text;
    }
    move(-90);
    savePart(18);
    var good = breakPart();
    final last = current();
    tab.save();
    check(!tab.isDirty() && tab.assemblyRefreshError != null && current() == last && !last.current.isClosed()
      && Files.readText(assembly).unwrap().contains("-90mm"), "A failed retry lost the save or the geometry");
    Files.writeText(lugPath, good).unwrap();
    savePart(30);
    shows(2.5, -90, "Repaired part did not recover");

    // Both the base and the part are pending. An unrelated edit of the assembly file still stops the retry.
    editor.openProjectLink(project, project.links[3]);
    final baseTab = editor.session;
    function saveBase(x:Float):Void {
      final owner = baseTab.mechanical ?? throw Exception("Missing base assembly");
      final before = owner.current.source;
      check(owner.apply(before, before.setPlacement("c2", "x", x)).unwrap(), "Base placement refused");
      baseTab.save();
    }
    good = breakPart();
    saveBase(60);
    check(tab.assemblyRefreshError != null && current().current.placementOrigin("c2")[0] == 50,
      "Broken part refreshed");
    final kept = Files.readText(assembly).unwrap();
    final noted = kept + "\n// external note\n";
    Files.writeText(assembly, noted).unwrap();
    Files.writeText(lugPath, good).unwrap();
    final shown = current();
    savePart(24);
    check(tab.assemblyRefreshError?.contains("changed on disk") == true && current() == shown && refused(tab)
      && Files.readText(assembly).unwrap() == noted, "Retry accepted an unrelated external edit");
    Files.writeText(assembly, kept).unwrap();
    savePart(18);
    shows(1.5, -90, "Two pending files did not refresh together");
    check(current().current.placementOrigin("c2")[0] == 60, "Refresh missed the saved base");

    // An open pattern edit is not unsaved source, but a refresh would drop it.
    final draft = machinekit.recipe.ui.PatternDraft.create(tab, "linearPattern", "c1", "recipe:c1");
    tab.patternDraft = draft;
    savePart(24);
    check(!tab.isDirty() && tab.patternDraft == draft && draft.live(tab) && tab.assemblyRefreshError != null,
      "Refresh dropped a pattern draft");
    draft.cancel();
    tab.patternDraft = null;
    tab.save();
    shows(2, -90, "Closing the draft did not allow a refresh");

    move(-95);
    final savedBase = Files.readText(base).unwrap();
    final external = Files.readText(assembly).unwrap() + "\n// external note\n";
    Files.writeText(assembly, external).unwrap();
    var conflict = false;
    try tab.save() catch (_:Exception) conflict = true;
    check(conflict && tab.isDirty() && Files.readText(assembly).unwrap() == external
      && Files.readText(base).unwrap() == savedBase && Files.readText(directory + "/wide.part.hxon").unwrap() == wide,
      "A stale variant save changed a source file");
  }

  /** Pitch a real bore, drag along its projected axis, then compare the preview with the committed pose. */
  static function tiltedInsertion(session:app.project.ProjectDocumentSession, bore:Int):Void {
    final project = session.mechanical ?? throw Exception("No linked projection");
    final original = project.current.source;
    final camera = app.core.ui.PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 0.65);
    camera.setOrthographic(true);
    camera.setTarget(0, 0, 0, 0.3);
    var preview:Null<simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual> = null;
    final handles = machinekit.recipe.ui.RecipeHandles(session, project,
      value -> preview = value == null ? null : value[0]);
    defer handles.dispose();
    function near(value:Float, expected:Float, what:String):Void
      check(Math.abs(value - expected) < 1e-5, '$what: $value vs $expected');
    function drag(z:Float, change:Float):Void {
      function point(at:Float) return camera.project((50 + at / Math.sqrt(3)) / 1000, 0, at / 1000, 800, 600)
        ?? throw Exception("Missing travel projection");
      final start = z + 80 * camera.pixelSizeAt(camera.distance, 600) * 1000 * Math.sqrt(3) / 2;
      final grip = point(start);
      final end = point(start + change);
      check(handles.begin(camera, 800, 600, grip.x, grip.y), "Missing inclined travel handle");
      handles.move(end.x - grip.x, end.y - grip.y);
    }
    // End choices, signed offsets and twist must be solved before any history entry is installed.
    final angled = original.setPlacement("c2", "pitch", 30).unwrap().setPlacement("c2", "roll", 20).unwrap();
    check(project.apply(original, Ok(angled)).unwrap(), "Cannot incline parent for offsets");
    final mount = machinekit.recipe.ui.PartInsertion.begin(session, project,
      machinekit.recipe.ui.SubassemblyEdit.parts(session)[0]).unwrap();
    session.insertion = mount;
    final fixed = project.current.cylinder("recipe:c2", bore);
    final moving = mount.cylinders.find(item -> item.pick.name == fixed.name)
      ?? throw Exception("Missing cylinder for offset");
    check(mount.alignCylinder(fixed, moving.pick).unwrap(), "Missing inclined mate");
    final parentPlane = project.current.placementPose("c2").location.plane;
    function distance(mm:Float):Void {
      final point = parentPlane.origin.add(parentPlane.normal.scale(mm));
      near(mount.pose[0], point.x, "Offset X");
      near(mount.pose[1], point.y, "Offset Y");
      near(mount.pose[2], point.z, "Offset Z");
    }
    mount.setTwist(45).unwrap();
    mount.setOffset(0).unwrap();
    distance(12);
    check(!mount.free(2), "Zero offset did not lock travel");
    mount.setOffset(-4).unwrap();
    distance(8);
    mount.setOffset(null).unwrap();
    distance(8);
    check(mount.free(2), "Free travel not restored");
    mount.place(2, 27);
    mount.setTwist(-15).unwrap();
    near(mount.pose[2], 27, "Twist lost dragged travel");
    mount.setTwist(45).unwrap();
    mount.setOffset(2).unwrap();
    mount.setInsertion("entrySide", "negative").unwrap();
    distance(-2);
    mount.setInsertion("parentEnd", "exit").unwrap();
    mount.setInsertion("childEnd", "trailing").unwrap();
    distance(22);
    final stable = mount.pendingMate;
    check(mount.setInsertion("parentEnd", "leading").isErr() && mount.setOffset(Math.NaN).isErr()
      && mount.setTwist(Math.NaN).isErr() && mount.pendingMate == stable && project.current.source == angled,
      "Rejected edits changed the preview or history");
    distance(22);
    final displayed = mount.transform();
    final placed = mount.commit(session).unwrap();
    final mate = project.current.source.coaxialMates()[0];
    final finalPlane = project.current.placementPose(placed).location.plane;
    check(mate.offset == 2 && mate.twist == 45 && mate.insertion.entrySide == "negative"
      && mate.insertion.parentEnd == "exit" && mate.insertion.childEnd == "trailing", "Lost insertion settings");
    for (column => vector in [finalPlane.xDirection, finalPlane.yDirection, finalPlane.normal, finalPlane.origin]) {
      final unit = column == 3 ? 0.001 : 1.0;
      for (row => value in [vector.x, vector.y, vector.z])
        near(displayed.element(column * 4 + row), value * unit, "Tilted preview differs from accepted pose");
    }
    near(finalPlane.normal.dot(parentPlane.normal), -1, "Entry side");
    near(finalPlane.xDirection.dot(parentPlane.xDirection), Math.sqrt(0.5), "Twist");
    near(finalPlane.origin.subtract(parentPlane.origin).length(), 22, "Committed offset");
    check(session.document.undo() && project.current.source == angled && session.document.undo()
      && project.current.source == original, "Mount settings added extra undo entries");
    // Travel dragged after the solve must survive a later discrete edit and reach the committed assembly.
    final moved = machinekit.recipe.ui.PartInsertion.begin(session, project,
      machinekit.recipe.ui.SubassemblyEdit.parts(session)[0]).unwrap();
    session.insertion = moved;
    final upright = project.current.cylinder("recipe:c2", bore);
    final slider = moved.cylinders.find(item -> item.pick.name == upright.name)
      ?? throw Exception("Missing cylinder for travel");
    check(moved.alignCylinder(upright, slider.pick).unwrap(), "Missing upright mate");
    moved.setInsertion("entrySide", "negative").unwrap();
    moved.place(2, 27);
    moved.setTwist(45).unwrap();
    final kept = moved.commit(session).unwrap();
    final slid = project.current.source.coaxialMates()[0];
    near(project.current.placementOrigin(kept)[2], 27, "Committed free travel");
    check(slid.offset == null && slid.twist == 45 && slid.insertion.entrySide == "negative",
      "Lost mate options after travel");
    check(session.document.undo() && project.current.source == original, "Slid insertion was not one undo");
    for (angle in [30, 90]) {
      check(project.apply(original, original.setPlacement("c2", "pitch", angle)).unwrap(), "Cannot incline parent");
      final draft = machinekit.recipe.ui.PartInsertion.begin(session, project,
        machinekit.recipe.ui.SubassemblyEdit.parts(session)[0]).unwrap();
      session.insertion = draft;
      final parent = project.current.cylinder("recipe:c2", bore);
      final child = draft.cylinders.find(item -> item.pick.name == parent.name)
        ?? throw Exception("Missing insertion cylinder");
      final tool = machinekit.recipe.ui.MatePickTool.forInsertion(session, draft, child.pick);
      tool.pick("recipe:c2", bore);
      check(tool.finished, "Tilted mate failed: " + tool.message);
      final box = draft.corners();
      final height = Math.abs(box[4][0] - box[0][0]);
      near(height, angle == 30 ? 6 : 12, "Preview failed to rotate");
      if (angle == 30) {
        drag(0, 10);
        near(draft.pose[0], 50 + 10 / Math.sqrt(3), "Preview left the bore");
        near(draft.pose[2], 10, "Travel coordinate");
        handles.finish(false);
        near(draft.pose[0], 50, "Cancelled move left a transverse offset");
        drag(0, 10);
        handles.finish(true);
      } else {
        check(draft.free(0) && !draft.free(2), "Horizontal axis did not switch to X travel");
        draft.place(0, 25);
        draft.releaseCylinder();
        near(Math.abs(draft.pitch), 90, "Release lost the horizontal orientation");
      }
      final sample = machinekit.recipe.ui.InterferenceResults.PlacementInterference(project.current).insertion(draft);
      final id = draft.commit(session).unwrap();
      final accepted = session.checkInterference();
      check(sample.complete() && accepted.complete() && sample.interfering.length == accepted.interfering.length,
        "Tilted insertion disagrees with final interference");
      if (angle == 30) {
        check(sample.interfering.length == 1, "Expected partial overlap on inclined bore");
        near(sample.interfering[0].volume, accepted.interfering[0].volume, "Tilted insertion volume");
      }
      final solved = project.current.placementPose(id).location.plane;
      near(Math.abs(solved.normal.x), angle == 30 ? 0.5 : 1.0, "Committed normal");
      near(solved.origin.x, draft.pose[0], "Committed X");
      near(solved.origin.z, draft.pose[2], "Committed Z");
      if (angle == 30) {
        session.scene.select(machinekit.recipe.ui.RecipeScene.objectId(id));
        final item = session.scene.object(session.scene.selectedId) ?? throw Exception("Missing placed part");
        drag(10, 5);
        final pose = preview ?? throw Exception("Missing placed travel preview");
        near(pose.position[0] - item.x, 0.005 / Math.sqrt(3), "Placed transverse preview");
        handles.preparePreview();
        check(RecipeSessionState.placementReport(session)?.clear() == true, "Inclined slide did not clear the bore");
        handles.finish(true);
        near(project.current.placementOrigin(id)[0], 50 + 15 / Math.sqrt(3), "Placed transverse motion");
        check(session.document.undo(), "Could not undo travel");
      } else {
        check(project.current.source.coaxialMates().length == 0, "Released mate was committed");
      }
      check(session.document.undo() && session.document.undo() && project.current.source == original
        && !session.isDirty(), "Tilted insertion changed history");
    }
  }

  static function linkedParts():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final path = directory + "/pair.project.hxon";
    final assembly = directory + "/pair.hxon";
    final part = directory + "/lug.part.hxon";
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon");
    Files.writeText(path, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(part, lug).unwrap();
    Files.writeText(assembly, pair).unwrap();
    final session = app.project.ProjectDocumentSession(false);
    defer session.dispose();
    check(session.tryOpenDesign(path), "Linked assembly did not open");
    final first = session.mechanical ?? throw Exception("No linked projection");
    final records = session.scene.records();
    check(records.length == 2 && Math.abs(records[1].x - records[0].x - 0.1) < 0.00001, "Placement mismatch");
    final volume = first.current.volume("c1");
    check(volume > 0 && Math.abs(first.current.volume("c2") - volume) < 0.001, "Part instance mismatch");
    final camera = app.core.ui.PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 0.65);
    camera.setOrthographic(true);
    var preview:Null<simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual> = null;
    final handles = machinekit.recipe.ui.RecipeHandles(session, first, pose -> preview = pose == null ? null : pose[0]);
    session.scene.select("recipe:c1");
    camera.setTarget(0, 0, 0, 0.3);
    final right = records[1];
    function screen(x:Float, y:Float, z:Float) return camera.project(x, y, z, 800,
      600) ?? throw Exception("Missing snap projection");
    function pick(x:Float, y:Float, z:Float) {
      final point = screen(x, y, z);
      return machinekit.recipe.ui.PlacementGizmo.PlacementSnap.pick(session.scene, camera, {
        width: 800,
        height: 600,
        moving: "recipe:c1",
        x: point.x,
        y: point.y
      });
    }
    check(pick(records[0].x, 0, 0.012) == null, "Moving part snapped to itself");
    final face = pick(0.008, 0, 0.012);
    check(face != null && face.kind == "Face" && Math.abs(face.point[2] - 0.012) < 0.00001, "Missing face snap");
    final edge = pick(-0.01, 0, 0.012);
    check(edge != null && edge.kind == "Edge" && Math.abs(edge.point[0] + 0.01) < 0.00001,
      "Missing edge snap: " + edge?.kind);
    final centre = pick(right.x, right.y, right.z);
    check(centre != null && centre.kind == "Centre", "Missing centre snap");
    final atBore = screen(0.05, 0.008, 0.008);
    final bore = machinekit.recipe.ui.PlacementGizmo.PlacementSnap.pick(session.scene, camera, {
      width: 800,
      height: 600,
      moving: "recipe:c1",
      x: atBore.x,
      y: atBore.y,
      faceOnly: true
    }) ?? throw Exception("Missing cylinder");
    tiltedInsertion(session, bore.face);
    session.scene.select("recipe:c1");
    // An uncommitted occurrence has no scene node to hide. Align at a nonzero pose, then mate it.
    final insertion = machinekit.recipe.ui.PartInsertion.begin(session, first,
      machinekit.recipe.ui.SubassemblyEdit.parts(session)[0]).unwrap();
    session.insertion = insertion;
    final fixedBore = first.current.cylinder("recipe:c2", bore.face);
    final movingBore = insertion.cylinders.find(entry -> entry.pick.name == fixedBore.name)
      ?? throw Exception("Draft did not expose the named bore");
    function pickCylinder():machinekit.recipe.ui.MatePickTool return machinekit.recipe.ui.MatePickTool
      .forInsertion(session,
      insertion, movingBore.pick);
    final sliding = pickCylinder();
    sliding.pick("recipe:c2", bore.face);
    check(sliding.finished && insertion.free(2) && !insertion.free(0) && !insertion.free(1),
      "Missing free travel: " + sliding.message);
    insertion.place(2, 5);
    insertion.place(0, -9);
    check(insertion.pose[2] == 5 && Math.abs(insertion.pose[0] - 50) < 1e-5, "Draft slid across the cylinder");
    insertion.releaseCylinder();
    insertion.place(0, 0);
    insertion.place(3, 30);
    camera.setAngle(-1.05, 0.65);
    function sideMate():Bool {
      final grip = screen(0, 90 * camera.pixelSizeAt(camera.distance, 600), 0.005);
      final side = screen(0.020, -0.020, 0.006);
      check(handles.begin(camera, 800, 600, grip.x, grip.y) && handles.typeValue(UiKey.P), "Missing insertion Y arrow");
      handles.move(side.x - grip.x, side.y - grip.y);
      final valid = handles.canAccept();
      handles.finish(true);
      return valid;
    }
    check(!sideMate() && insertion.free(1) && insertion.pose[1] == 0,
      "A rotated bounding box supplied a nonexistent flat face");
    insertion.place(3, 0);
    check(sideMate() && !insertion.free(1) && !insertion.free(3) && Math.abs(insertion.pose[1] + 40) < 1e-5,
      "Horizontal mate lost its signed support or allowed rotation");
    insertion.place(3, 30);
    check(insertion.pose[3] == 0, "Rotated through a pending mate");
    final conflict = pickCylinder();
    conflict.pick("recipe:c2", bore.face);
    check(!conflict.finished && insertion.concentric == null && !insertion.free(1)
      && Math.abs(insertion.pose[1] + 40) < 1e-5, "Concentric mate replaced a transverse face driver");
    insertion.release(1);
    insertion.place(1, 0);
    insertion.place(3, 30);
    camera.setAngle(-Math.PI / 2, 0.65);
    function alignDraft(key:UiKey):Void {
      final grip = screen(0, 0, insertion.pose[2] / 1000 + 90 * camera.pixelSizeAt(camera.distance, 600));
      final target = screen(0.008, 0, 0.012);
      check(handles.begin(camera, 800, 600, grip.x, grip.y) && handles.typeValue(key), "Missing insertion alignment");
      handles.move(target.x - grip.x, target.y - grip.y);
      check(handles.canAccept(), "Draft could not pick the top face");
    }
    alignDraft(UiKey.G);
    handles.finish(true);
    check(insertion.free(2) && Math.abs(insertion.pose[2] - 12) < 1e-5, "Draft alignment constrained the part");
    alignDraft(UiKey.P);
    handles.typeValue(UiKey.Value3);
    handles.finish(false);
    check(insertion.free(2) && Math.abs(insertion.pose[2] - 12) < 1e-5, "Cancelled mate changed the preview");
    alignDraft(UiKey.P);
    handles.typeValue(UiKey.Value2);
    handles.finish(true);
    check(!insertion.free(2) && insertion.free(3) && Math.abs(insertion.pose[2] - 14) < 1e-5
      && !session.isDirty() && !session.document.canUndo, "Pending mate position or history");
    insertion.release(2);
    check(insertion.free(2) && Math.abs(insertion.pose[2] - 14) < 1e-5, "Release moved the draft");
    alignDraft(UiKey.P);
    handles.typeValue(UiKey.Value2);
    handles.finish(true);
    final concentric = pickCylinder();
    concentric.pick("recipe:c2", face?.face ?? -1);
    check(!concentric.finished && insertion.concentric == null, "Accepted a plane as a parent cylinder");
    concentric.pick("recipe:c2", bore.face);
    check(concentric.finished && insertion.concentric?.member == "c2" && !insertion.free(0)
      && !insertion.free(1) && !insertion.free(2) && !insertion.free(3)
      && Math.abs(insertion.pose[0] - 50) < 1e-5 && Math.abs(insertion.pose[2] - 14) < 1e-5
      && !session.document.canUndo && !session.isDirty(), "Draft concentric mate failed: " + concentric.message);
    check(insertion.setOffset(1).isErr() && !insertion.free(2) && insertion.pendingMate?.offset == null,
      "Offset replaced a pending face mate");
    insertion.releaseCylinder();
    check(insertion.free(0) && insertion.free(1) && !insertion.free(2) && insertion.free(3)
      && Math.abs(insertion.pose[0] - 50) < 1e-5, "Releasing the cylinder changed pose or lost a face mate");
    insertion.place(0, -25);
    final again = pickCylinder();
    again.pick("recipe:c2", bore.face);
    check(again.finished, "Could not reattach the cylinder: " + again.message);
    insertion.release(2);
    insertion.place(2, 19);
    insertion.setTwist(15).unwrap();
    check(insertion.free(2) && Math.abs(insertion.pose[2] - 19) < 1e-5,
      "A released face drove travel again after a mate edit");
    insertion.releaseCylinder();
    insertion.place(0, 0);
    insertion.place(3, 30);
    alignDraft(UiKey.P);
    handles.typeValue(UiKey.Value2);
    handles.finish(true);
    check(insertion.alignCylinder(fixedBore, movingBore.pick).unwrap(), "Cannot restore the cylinder after release");
    final placed = insertion.commit(session).unwrap();
    final authored = first.current.source;
    check(authored.coaxialMates().length == 1 && authored.coaxialMates()[0].child == placed
      && authored.coaxialMates()[0].parentFace == fixedBore.name && authored.placementValue(placed, "x") == null
      && Math.abs(first.current.placementOrigin(placed)[0] - 50) < 1e-5, "Concentric mate lost on insertion");
    check(authored.faceMates().length == 1 && authored.faceMates()[0].parent == "c2"
      && authored.faceMates()[0].child == placed && authored.placementValue(placed, "z") == null
      && authored.placementValue(placed, "yaw") == 30 && Math.abs(first.current.placementOrigin(placed)[2] - 14) < 1e-5,
      "Committed insertion differs from preview");
    check(session.document.undo() && !session.document.canUndo && !session.isDirty()
      && session.document.redo() && first.current.source == authored && session.document.undo(),
      "Mated insertion history");
    session.scene.select("recipe:c1");
    final pending = machinekit.recipe.ui.MatePickTool(session);
    pending.pick("recipe:c2", bore.face);
    final original = first.current.source;
    check(first.apply(original, original.setPlacement("c1", "x", -40)).unwrap() && first.document.undo(),
      "Could not undo a placement between picks");
    pending.pick("recipe:c1", bore.face);
    check(!pending.finished && pending.message.contains("Restart") && first.current.source == original
      && first.document.canRedo, "A stale cylinder pick changed the assembly or its history");
    final tool = machinekit.recipe.ui.MatePickTool(session);
    tool.pick("recipe:c2", face?.face ?? -1);
    check(!tool.finished && tool.message.contains("cylindrical"), "Accepted plane as cylinder");
    tool.pick("recipe:c2", bore.face);
    tool.pick("recipe:c2", bore.face);
    check(!tool.finished && tool.message.contains("different linked part"), "Accepted two picks on one occurrence");
    tool.pick("recipe:c1", bore.face);
    check(tool.finished, "Coaxial picks: " + tool.message);
    final coax = first.current.source;
    // Both bores coincide. Moving the parent alone would falsely report clearance.
    session.scene.select("recipe:c2");
    var shown:Array<simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual> = [];
    final groupHandles = machinekit.recipe.ui.RecipeHandles(session, first, poses -> shown = poses ?? []);
    final parentGrip = screen(0.05 + 90 * camera.pixelSizeAt(camera.distance, 600), 0, 0);
    check(groupHandles.begin(camera, 800, 600, parentGrip.x, parentGrip.y), "Missing parent handle");
    for (key in [UiKey.Minus, UiKey.Value5, UiKey.Value0]) groupHandles.typeValue(key);
    std.time.Clock.sleep(0.12);
    groupHandles.preparePreview();
    final group = RecipeSessionState.placementReport(session) ?? throw Exception("No settled placement report");
    check(group.complete() && group.checkedPairs == 1 && group.interfering.length == 1
      && Math.abs(group.interfering[0].volume - volume) < 0.01, "Missing moving pair overlap");
    for (id in ["c1", "c2"]) {
      final visual = shown.find(item -> item.id == "recipe:" + id) ?? throw Exception("Missing preview for " + id);
      final item = session.scene.object(visual.id) ?? throw Exception("Missing preview geometry");
      check(Math.abs(visual.position[0] - item.x + 0.1) < 1e-7
        && first.current.placementOrigin(id)[0] > 49.99, "Group preview moved the accepted assembly");
    }
    groupHandles.preparePreview();
    check(RecipeSessionState.placementReport(session) == group, "Repeated a settled group solve");
    groupHandles.finish(false);
    groupHandles.dispose();
    check(shown.length == 0 && RecipeSessionState.placementReport(session) == null && first.current.source == coax,
      "Cancelling left a group preview or changed the recipe");
    session.scene.select("recipe:c1");
    twistMates(coax, lug);
    axialOffsets(coax, lug);
    final origin = first.current.placementOrigin("c1");
    check(coax.coaxialMates().length == 1 && coax.placementValue("c1", "x") == null
      && coax.placementValue("c1", "y") == null && coax.placementValue("c1", "z") == 0
      && Math.abs(origin[0] - 50) < 0.00001, "Wrong concentric placement");
    final free = coax.releaseCoaxial(coax.coaxialMates()[0], first.current.placementPose("c1")).unwrap();
    check(Math.abs((free.placementValue("c1", "x") ?? 0) - 50) < 0.00001 && free.coaxialMates().length == 0,
      "Release lost pose");
    if (coax.constrainFace("c1", "c2", "x", 1, 0) is Ok(_)) throw Exception("Overwrote transverse driver");
    final stale = coax.document.source.replace(coax.coaxialMates()[0].parentFace, "missing");
    final broken = machinekit.authoring.RecipeDocument.loadRegistered(std.document.Document.parse(stale).unwrap(),
      ["b1" => lug]).unwrap();
    switch broken.project() {
      case Ok(cad): cad.close();
        throw Exception("Rebound a missing cylinder");
      case Err(reason): check(reason.contains("Missing or ambiguous cylinder"), "Unexpected cylinder error: " + reason);
    }
    final tilted = coax.setPlacement("c2", "pitch", 30).unwrap().setPlacement("c1", "z", 10).unwrap();
    final sloped = machinekit.recipe.ui.RecipeProject("sloped", tilted);
    defer sloped.close();
    final pose = sloped.current.placementPose("c1");
    check(Math.abs(pose.location.plane.normal.x - 0.5) < 1e-7
      && Math.abs(pose.location.plane.origin.x - 50 - 10 / Math.sqrt(3)) < 1e-6,
      "Inclined mate lost direction or travel");
    final detached = tilted.releaseCoaxial(tilted.coaxialMates()[0], pose).unwrap();
    check(Math.abs((detached.placementValue("c1", "pitch") ?? 0) - 30) < 1e-6, "Release lost inclination");
    switch sloped.apply(tilted, tilted.setPlacement("c2", "pitch", 90)) {
      case Ok(_): throw Exception("Retained a perpendicular travel axis");
      case Err(_): check(sloped.current.source == tilted, "Rejected tilt changed assembly");
    }
    // Picking a horizontal parent must choose X travel even when the child starts upright.
    final horizontal = free.setPlacement("c2", "pitch", 90).unwrap().setPlacement("c2", "y", 12).unwrap();
    final cross = machinekit.recipe.ui.RecipeProject("horizontal", horizontal);
    defer cross.close();
    final parentPick = cross.current.cylinder("recipe:c2", bore.face);
    final movingPick = cross.current.cylinder("recipe:c1", bore.face);
    check(parentPick.axis == "x" && movingPick.axis == "z", "Missing perpendicular picks");
    check(cross.apply(horizontal, horizontal.constrainCylinders(parentPick, movingPick)).unwrap(),
      "Perpendicular mate failed");
    final turned = cross.current.placementPose("c1");
    final transverse = cross.current.source;
    check(Math.abs(Math.abs(turned.location.plane.normal.x) - 1) < 1e-7
      && Math.abs(turned.location.plane.origin.y - 12) < 1e-6 && transverse.placementValue("c1", "x") != null,
      "Horizontal travel or alignment lost");
    check(cross.apply(transverse, transverse.releaseCoaxial(transverse.coaxialMates()[0], turned)).unwrap(),
      "Release at pitch pole failed");
    check(cross.current.placementPose("c1").location.plane.normal.dot(turned.location.plane.normal) > 0.999999,
      "Release flipped horizontal cylinder");
    final combined = coax.constrainFace("c1", "c2", "z", 1, 2.5).unwrap().setPlacement("c2", "y", 20).unwrap();
    final resized =
      machinekit.authoring.RecipeDocument.loadRegistered(std.document.Document.parse(combined.document.source).unwrap(),
      ["b1" => lug.replace("amount = 12mm", "amount = 24mm").replace("length = 8mm", "length = 9mm")]).unwrap();
    final roundtrip = machinekit.recipe.ui.RecipeProject("coax", resized);
    defer roundtrip.close();
    final stacked = roundtrip.current.placementOrigin("c1");
    check(Math.abs(stacked[0] - 50) < 0.00001 && Math.abs(stacked[1] - 20) < 0.00001
      && Math.abs(stacked[2] - 26.5) < 0.00001,
      "Resize lost concentric or face mate");
    session.document.undo();
    check(!session.isDirty() && !session.document.canUndo, "Concentric mate was not one undo");
    final grip = screen(-0.05 + 90 * camera.pixelSizeAt(camera.distance, 600), 0, 0);
    final top = screen(0.008, 0, 0.012);
    final vertical = screen(-0.05, 0, 90 * camera.pixelSizeAt(camera.distance, 600));
    check(handles.begin(camera, 800, 600, vertical.x, vertical.y) && handles.typeValue(UiKey.G),
      "Missing face alignment");
    handles.move(top.x - vertical.x, top.y - vertical.y);
    check(handles.canAccept(), "Top face rejected");
    final flush = preview ?? throw Exception("Missing flush preview");
    check(Math.abs(flush.position[2] - records[0].z - 0.012) < 0.000001, "Wrong flush plane");
    for (key in [UiKey.Value2, UiKey.Period, UiKey.Value5]) handles.typeValue(key);
    final spaced = preview ?? throw Exception("Missing clearance");
    check(Math.abs(spaced.position[2] - flush.position[2] - 0.0025) < 0.000001, "Wrong gap");
    handles.typeValue(UiKey.Minus);
    check(!handles.canAccept(), "Accepted negative clearance");
    handles.typeValue(UiKey.Minus);
    handles.finish(true);
    check(Math.abs((first.current.source.placementValue("c1", "z") ?? 0) - 14.5) < 0.00001, "Wrong saved clearance");
    session.document.undo();
    check(handles.begin(camera, 800, 600, grip.x, grip.y) && handles.typeValue(UiKey.G),
      "Missing horizontal alignment");
    handles.move(top.x - grip.x, top.y - grip.y);
    check(!handles.canAccept(), "Accepted perpendicular face");
    handles.finish(true);
    check(!session.isDirty() && !session.document.canUndo, "Invalid alignment entered history");
    check(handles.begin(camera, 800, 600, grip.x, grip.y), "Missing snap arrow");
    handles.snapTo(0.2, true);
    final target = screen(right.x, right.y, right.z);
    handles.move(target.x - grip.x, target.y - grip.y);
    final aligned = preview ?? throw Exception("Missing geometry preview");
    check(Math.abs(aligned.position[0] - records[0].x - 0.05 - right.x) < 0.00001
      && aligned.position[1] == records[0].y && aligned.position[2] == records[0].z, "Wrong axis alignment");
    handles.typeValue(UiKey.Value7);
    handles.finish(true);
    check(first.current.source.placementValue("c1", "x") == 7, "Geometry overrode numeric entry");
    session.document.undo();
    session.scene.setVisible("recipe:c2", false);
    check(pick(right.x, right.y, right.z) == null, "Hidden part became a snap target");
    camera.setTarget(0, 0, 0, 1);
    final left = records[0];
    final scale = camera.pixelSizeAt(camera.distance, 600);
    function point(x:Float, y:Float) return camera.project(-0.05 + x, y, 0, 800,
      600) ?? throw Exception("Missing handle anchor");
    final at = point(90 * scale, 0);
    final to = point(90 * scale - 0.025, 0);
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing interference test arrow");
    handles.typeValue(UiKey.Value5);
    handles.typeValue(UiKey.Value0);
    handles.preparePreview();
    final live = RecipeSessionState.placementReport(session) ?? throw Exception("Missing motion interference");
    check(live.complete() && live.interfering.length == 1 && Math.abs(live.interfering[0].volume - volume) < 0.01,
      "Moving a part onto its twin did not show the full common volume");
    handles.finish(false);
    check(RecipeSessionState.placementReport(session) == null && !session.document.canUndo,
      "Cancelled move left interference or history");
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing X arrow");
    handles.move(to.x - at.x, to.y - at.y);
    final moved = preview ?? throw Exception("Missing translation preview");
    check(Math.abs(moved.position[0] - left.x + 0.025) < 0.00001 && first.current.source.document.source == pair
      && !session.isDirty() && !session.document.canUndo, "Preview mutated assembly");
    handles.snapTo(0.02);
    final snapped = preview ?? throw Exception("Missing grid preview");
    check(Math.abs(snapped.position[0] - left.x + 0.030) < 0.00001, "Expected -80 mm on 20 mm grid");
    handles.snapTo(0);
    final unsnapped = preview ?? throw Exception("Missing free preview");
    check(Math.abs(unsnapped.position[0] - moved.position[0]) < 0.00001, "Snap bypass lost pointer position");
    handles.typeValue(UiKey.Minus);
    check(!handles.canAccept(), "Incomplete number accepted");
    handles.finish(true);
    check(!session.isDirty() && !session.document.canUndo, "Partial input committed old preview");
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing arrow after incomplete entry");
    handles.snapTo(0.02);
    for (key in [
      UiKey.Minus,
      UiKey.Value6,
      UiKey.Kp2,
      UiKey.Comma,
      UiKey.Value7,
      UiKey.Value4,
      UiKey.Backspace,
      UiKey.Value5
    ]) {
      check(handles.typeValue(key), "Numeric key rejected");
    }
    handles.move(40, 0);
    final exact = preview ?? throw Exception("Missing typed preview");
    check(Math.abs(exact.position[0] - left.x + 0.01275) < 0.00001, "Pointer or snap overrode exact value");
    handles.finish(true);
    check(first.current.source.placementValue("c1", "x") == -62.75, "Exact placement lost");
    session.document.undo();
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing arrow after undo");
    handles.move(to.x - at.x, to.y - at.y);
    handles.finish(false);
    check(preview == null && !session.isDirty() && !session.document.canUndo, "Cancelled drag entered history");
    // An edit under a drag makes it stale: its preview is dropped and only that edit is recorded.
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing arrow for a stale drag");
    handles.move(to.x - at.x, to.y - at.y);
    final before = first.current.source;
    check(first.apply(before, before.setPlacement("c2", "z", 3)).unwrap(), "Edit under a drag failed");
    final revision = session.document.revision;
    handles.move(-10, 0);
    handles.finish(true);
    check(preview == null && session.document.revision == revision
      && first.current.source.placementValue("c1", "x") == -50, "Stale drag was committed");
    session.document.undo();
    final r = 68 * scale / Math.sqrt(2);
    final start = point(r, r);
    check(handles.begin(camera, 800, 600, start.x, start.y), "Missing yaw ring");
    handles.snapTo(0.001);
    final almost = point(-r, r * 1.1);
    handles.move(almost.x - start.x, almost.y - start.y);
    final rotated = preview ?? throw Exception("Missing yaw preview");
    check(Math.abs(rotated.position[0] + 0.05 + left.y) < 0.00001
      && Math.abs(rotated.position[1] - left.x - 0.05) < 0.00001
      && Math.abs(rotated.rotation[2] - Math.sqrt(0.5)) < 0.00001, "Wrong yaw pivot");
    handles.finish(false);
    // A half turn around the authored origin brings the asymmetric lug into its neighbour.
    check(handles.begin(camera, 800, 600, start.x, start.y), "Missing yaw ring after cancel");
    for (key in [UiKey.Value1, UiKey.Value8, UiKey.Value0]) check(handles.typeValue(key), "Yaw entry");
    handles.preparePreview();
    final yawReport = RecipeSessionState.placementReport(session) ?? throw Exception("Missing yaw interference");
    check(yawReport.complete() && yawReport.interfering.length == 1, "Missed off-centre rotation");
    handles.finish(true);
    final committed = session.checkInterference();
    check(committed.complete() && committed.interfering.length == 1
      && Math.abs(yawReport.interfering[0].volume - committed.interfering[0].volume) < 0.001,
      "Yaw preview and accepted geometry disagree");
    check(session.document.undo() && !session.isDirty(), "Yaw preview left extra history");
    session.scene.select("recipe:c1");
    check(handles.begin(camera, 800, 600, at.x, at.y), "Missing X arrow after cancel");
    handles.move(-10, 0);
    handles.move(to.x - at.x, to.y - at.y);
    handles.finish(true);
    check(preview == null, "Preview survived commit");
    handles.dispose();
    check(session.isDirty() && first.current.source.document.source == pair.replace("-50mm", "-75mm")
      && Math.abs(session.scene.records()[0].x - left.x + 0.025) < 0.00001
      && session.scene.selectedId == "recipe:c1", "Placement drag failed: " + session.placementError);
    session.document.undo();
    check(!session.isDirty() && !session.document.canUndo && first.current.source.document.source == pair
      && Math.abs(session.scene.records()[0].x - left.x) < 0.00001, "Placement undo failed");
    session.document.redo();
    check(!session.scene.isVisible("recipe:c2"), "Placement change revealed hidden occurrence");
    final base = first.current.source;
    check(first.apply(base, base.setPlacement("c2", "yaw", 90)).unwrap(), "Yaw failed");
    Files.writeText(assembly, pair + "\n").unwrap();
    var saveConflict = false;
    try session.save() catch (_:Exception) saveConflict = true;
    check(saveConflict && session.isDirty() && Files.readText(assembly).unwrap() == pair + "\n",
      "External edit overwritten");
    Files.writeText(assembly, pair).unwrap();
    session.save();
    check(!session.isDirty() && Files.readText(assembly).unwrap().contains("yaw = 90deg"), "Placement save failed");
    check(session.tryOpenDesign(path), "Placement reopen failed");
    final reopened = session.mechanical ?? throw Exception("Missing saved assembly");
    check(reopened.current.source.placementValue("c2", "yaw") == 90
      && reopened.current.source.placementValue("c1", "x") == -75, "Lost placement on reopen");
    final implicit = machinekit.authoring.RecipeDocument.load(base.binding,
      pair.replace('placement #d2 { member = "c2" x = 50mm }', '').replace("-50mm", "-25mm * 2")).unwrap();
    check(implicit.placementValue("c1", "x") == null, "Expression became editable");
    final inserted = implicit.setPlacement("c2", "z", 5).unwrap();
    check(inserted.placementValue("c2", "z") == 5 && inserted.document.source.contains("-25mm * 2"),
      "Could not insert a missing placement");
    Files.writeText(part, lug.replace("amount = 12mm", "amount = 24mm")).unwrap();
    check(session.tryOpenDesign(path), "Refresh failed");
    final next = session.mechanical ?? throw Exception("Missing refreshed projection");
    check(Math.abs(next.current.volume("c1") - volume * 2) < 0.01, "Refresh ignored saved part");
    final motor = Embed.text("../../../templates/motor.assembly.hxon");
    Files.writeText(assembly,
      motor.replace("version = 1\n", 'version = 1\n  linkedPart "Lug" #f1 { document = "b1" }\n')).unwrap();
    check(session.tryOpenDesign(path) && session.scene.records().length == 3, "Mixed assembly failed");
    final previous = session.mechanical;
    Files.writeText(part, 'part "Broken" {}').unwrap();
    var failed = false;
    try session.tryOpenDesign(path) catch (_:Exception) failed = true;
    check(failed && session.mechanical == previous, "Bad reference replaced working assembly");
    Files.writeText(part, lug).unwrap();
    Files.writeText(assembly, pair).unwrap();
    refreshOnSave(directory, path, pair, volume);
  }

  static function refreshOnSave(directory:String, path:String, pair:String, volume:Float):Void {
    final original = ProjectFiles.open(path).unwrap();
    final second = ProjectFiles.edit(path, original.source, CreateLink("Second", "second.hxon", pair)).unwrap();
    final motor = Embed.text("../../../templates/motor.assembly.hxon");
    _ = ProjectFiles.edit(path, second.source, CreateLink("Motor", "motor.hxon", motor)).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    editor.documents.requestOpenPath(path);
    final first = editor.session;
    final project = first.designProject ?? throw Exception("Missing project");
    final old = first.mechanical ?? throw Exception("Missing assembly");
    final initial = old.current.source;
    check(old.apply(initial, initial.constrainFace("c1", "c2", "z", 1, 2.5)).unwrap(), "Create face mate");
    final constrained = old.current.source;
    check(constrained.placementValue("c1", "z") == null
      && Math.abs(old.current.placementOrigin("c1")[2] - 14.5) < 0.00001, "Missing initial mate");
    switch constrained.constrainFace("c2", "c1", "z", 1, 0) {
      case Ok(_): throw Exception("Cyclic face mate accepted");
      case Err(reason): check(reason.contains("#f1") && reason.contains("#f2") && reason.contains("Cycle on Z"),
        "Missing cycle path");
    }
    if (constrained.setPlacement("c1", "z", 10) is Ok(_)) throw Exception("Overwrote driven axis");
    // A lug has a rounded positive X end. Losing a required plane must be atomic.
    if (old.apply(constrained, constrained.constrainFace("c1", "c2", "x", 1, 0)) is Ok(_))
      throw Exception("Accepted curved support");
    check(old.current.source == constrained && !old.current.isClosed(), "Invalid mate replaced assembly");
    final chainText = pair.replace("version = 1",
      'version = 1
      linkedPart "Third" #c3 { document = "b1" }
      faceMate #f3 { parent = "c1" child = "c3" axis = "z" side = "max" gap = 3mm }
      faceMate #f2 { parent = "c2" child = "c1" axis = "z" side = "max" gap = 2mm }
      faceMate #f1 { parent = "c3" child = "c1" axis = "y" side = "min" gap = 1mm }');
    final chain = machinekit.recipe.ui.RecipeProject("chain",
      machinekit.authoring.RecipeDocument.load(initial.binding, chainText).unwrap());
    defer chain.close();
    check(Math.abs(chain.current.placementOrigin("c3")[2] - 29) < 0.00001
      && Math.abs(chain.current.placementOrigin("c1")[1] + 41) < 0.00001, "Wrong dependency order or independent axis");
    final last = chain.current.source.faceMates().find(m -> m.id == "f3") ?? throw Exception("Missing chain mate");
    final redirected = chain.current.source.editFace(last, SetParent("c2")).unwrap();
    check(chain.apply(chain.current.source, Ok(redirected)).unwrap()
      && Math.abs(chain.current.placementOrigin("c3")[2] - 15) < 0.00001, "Parent edit did not propagate");
    final mate = constrained.faceMates()[0];
    switch constrained.editFace(mate, SetGap(-1)) {
      case Ok(_): throw Exception("Accepted negative gap");
      case Err(reason): check(reason.contains("nonnegative"), "Missing gap diagnostic");
    }
    final formula = machinekit.authoring.RecipeDocument.load(initial.binding,
      constrained.document.source.replace("2.5mm", "2mm + 0.5mm")).unwrap();
    check(!formula.editableMateField(formula.faceMates()[0], "gap"), "Expression editable");
    if (formula.editFace(formula.faceMates()[0], SetGap(3)) is Ok(_)) throw Exception("Replaced gap formula");
    final changed = constrained.editFace(mate, SetGap(4)).unwrap();
    check(changed.document.source == constrained.document.source.replace("2.5mm", "4mm"),
      "Gap edit changed unrelated HXON");
    check(old.apply(constrained, Ok(changed)).unwrap() && Math.abs(old.current.placementOrigin("c1")[2] - 16) < 0.00001,
      "Gap edit failed");
    first.document.undo();
    check(old.current.source == constrained, "Mate edit undo failed");
    switch old.apply(constrained, constrained.editFace(mate, SetAxis("x", 14.5))) {
      case Ok(_): throw Exception("Invalid axis edit succeeded");
      case Err(reason): check(reason.contains("maximum X") && reason.contains("#c2"),
        "Missing face diagnostic: " + reason);
    }
    check(old.current.source == constrained && first.document.canRedo, "Failed edit lost history");
    final lateral = constrained.editFace(mate, SetAxis("y", 14.5)).unwrap();
    check(lateral.placementValue("c1", "z") == 14.5 && lateral.placementValue("c1", "y") == null
      && lateral.faceMates()[0].id == mate.id, "Axis edit lost pose or identity");
    final flipped = constrained.editFace(mate, SetSide("min")).unwrap();
    check(old.apply(constrained, Ok(flipped)).unwrap()
      && Math.abs(old.current.placementOrigin("c1")[2] + 14.5) < 0.00001, "Side flip failed");
    first.document.undo();
    final released = constrained.releaseFace(constrained.faceMates()[0], 14.5).unwrap();
    check(released.faceMates().length == 0 && released.placementValue("c1", "z") == 14.5, "Release moved occurrence");
    editor.documents.save();
    check(!first.isDirty() && editor.documents.error == null, "Could not save face mate");
    editor.openProjectLink(project, project.links[2]);
    final other = editor.session;
    final previous = other.mechanical ?? throw Exception("Missing second assembly");
    editor.openProjectLink(project, project.links[3]);
    final unrelated = editor.session;
    final untouched = unrelated.mechanical;
    editor.openProjectLink(project, project.links[1]);
    final active = editor.session;
    final part = active.scene.part ?? throw Exception("Missing editable part");
    check(part.edit("b1", "amount", Units.lengthMm(24), part.revision).unwrap(), "Edit linked thickness");
    check(first.mechanical == old && active.isDirty(), "Draft triggered a refresh");
    final stale = directory + "/second.hxon";
    Files.writeText(stale, pair + "// external edit").unwrap();
    editor.documents.save();
    check(editor.session == active && !active.isDirty() && editor.documents.error == null
      && active.scene.part == part && active.document.canUndo, "Save invalidated active edit history");
    final fresh = first.mechanical ?? throw Exception("Lost first assembly");
    check(Math.abs(fresh.current.placementOrigin("c1")[2] - 26.5) < 0.00001
      && fresh.current.source.faceMates().length == 1, "Part resize lost the saved face gap");
    check(first.designProject == project && old.current.isClosed()
      && Math.abs(fresh.current.volume("c1") - volume * 2) < 0.01
      && Math.abs(fresh.current.volume("c2") - volume * 2) < 0.01, "Saved geometry did not propagate");
    check(other.mechanical == previous && !previous.current.isClosed() && other.assemblyRefreshError != null,
      "External change discarded the previous assembly");
    Files.writeText(stale, pair).unwrap();
    check(part.edit("b1", "amount", Units.lengthMm(18), part.revision).unwrap(), "Edit after refresh");
    editor.documents.save();
    final recovered = other.mechanical ?? throw Exception("Lost second assembly");
    check(previous.current.isClosed() && other.assemblyRefreshError == null
      && Math.abs(recovered.current.volume("c1") - volume * 1.5) < 0.01, "Stale assembly did not recover");
    check(unrelated.mechanical == untouched && editor.openTabs.length == 4, "Unrelated assembly changed");
    editor.switchTab(0);
    editor.submit(LayoutFrame(1320, 900));
    check(editor.session == first && first.scene.records().length == 2, "Regenerated tab unavailable");
    editor.openProjectLink(project, project.links[1]);
    check(editor.session == active, "Part tab not reused");
    AssemblyViewTests.sharedPartEdit(editor, first, active, path);
  }

  static function refused(session:app.project.ProjectDocumentSession, ?destination:String):Bool {
    try session.save(destination) catch (_:Exception) return true;
    return false;
  }

  /** `session` has one unsaved edit of the design in `path`. Only Save As can write once the file changes on disk. */
  static function externalEdit(session:app.project.ProjectDocumentSession, path:String, copy:String):Void {
    final saved = Files.readText(path).unwrap();
    final external = saved + "\n// external note\n";
    Files.writeText(path, external).unwrap();
    check(refused(session) && refused(session, path) && session.isDirty() && session.document.canUndo
      && Files.readText(path).unwrap() == external, "Save overwrote an external comment in " + path);
    final dir = path.splitOnceLast("/");
    final alias = (dir == null ? "" : dir.before + "/") + "./" + std.fs.Path.of(path).name();
    check(refused(session, alias) && Files.readText(path).unwrap() == external, "Save As bypassed the conflict");
    final reloaded = app.project.ProjectDocumentSession(false);
    defer reloaded.dispose();
    reloaded.restoreLiveState(session.liveState());
    check(reloaded.isDirty() && refused(reloaded) && Files.readText(path).unwrap() == external,
      "Live reload forgot the text of " + path);
    Files.delete(path).unwrap();
    check(refused(session) && refused(session, alias) && session.isDirty() && Files.readText(path).isErr(),
      "Save restored a deleted " + path);
    Files.writeText(path, external).unwrap();
    session.save(copy);
    check(!session.isDirty() && session.path == copy && Files.readText(copy).unwrap() != saved
      && Files.readText(path).unwrap() == external, "Save As could not recover " + path);
    session.save();
    check(session.document.undo() && session.isDirty(), "A conflict lost the undo history of " + path);
    session.save();
    check(!session.isDirty(), "The copy did not become the saved file");
  }

  static function externalEdits():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final base = directory + "/lug.part.hxon";
    Files.writeText(base, Embed.text("../../../../core/cadkit/examples/lug.part.hxon")).unwrap();
    final session = app.project.ProjectDocumentSession(false);
    defer session.dispose();
    function amount(target:app.project.ProjectDocumentSession, id:String, field:String, mm:Float):Void {
      final part = target.scene.part ?? throw Exception("Missing part");
      check(part.edit(id, field, Units.lengthMm(mm), part.revision).unwrap(), "Part edit refused");
    }
    session.open(base);
    amount(session, "b1", "amount", 24);
    externalEdit(session, base, directory + "/copy.part.hxon");

    session.newBuilding("Empty");
    final house = directory + "/house.hxon";
    session.save(house);
    final editing = session.architecture ?? throw Exception("Missing building");
    editing.input(editing.accepted + "\n// edited here\n");
    editing.submit();
    check(session.isDirty() && editing.draft == editing.accepted, "Building edit refused");
    externalEdit(session, house, directory + "/house-copy.hxon");

    // Putting an overridden value back to what the base held drops the override, so the base must still hold it.
    final wide = directory + "/wide.part.hxon";
    Files.writeText(wide, 'variant "Wide" { base = "lug.part.hxon" set "42" { length = 9mm } }').unwrap();
    session.open(base);
    final field = (session.scene.part ?? throw Exception("Missing base")).current.source;
    check(field.contains("length = 8mm"), "Unexpected base length");
    final open = app.project.ProjectDocumentSession(false);
    defer open.dispose();
    open.open(wide);
    amount(session, "42", "length", 10);
    session.save();
    final before = Files.readText(wide).unwrap();
    final changed = Files.readText(base).unwrap();
    amount(open, "42", "length", 8);
    check(refused(open) && refused(open, directory + "/other.part.hxon") && open.isDirty() && open.document.canUndo
      && Files.readText(directory + "/other.part.hxon").isErr() && Files.readText(wide).unwrap() == before
      && Files.readText(base).unwrap() == changed, "A stale base dropped an override");
    open.open(wide);
    amount(open, "42", "length", 11);
    externalEdit(open, wide, directory + "/other.part.hxon");
  }

  /** Handles of an attached part edit its local placement along the tilted parent's axes. */
  static function mountedHandles():Void {
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final path = directory + "/pair.project.hxon";
    final pair = Embed.text("../../../examples/lug-pair.assembly.hxon")
      .replace('member = "c1" x = -50mm', 'member = "c1" parent = "c2" x = -80mm y = 2mm * 3 yaw = 15deg')
      .replace('member = "c2" x = 50mm', 'member = "c2" x = 50mm pitch = 30deg roll = 20deg yaw = 35deg');
    Files.writeText(path, Embed.text("../../../../linked-parts.project.hxon")
      .replace("app/examples/lug-pair.assembly.hxon", "pair.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon")).unwrap();
    Files.writeText(directory + "/lug.part.hxon",
      Embed.text("../../../../core/cadkit/examples/lug.part.hxon")).unwrap();
    Files.writeText(directory + "/pair.hxon", pair).unwrap();
    final editor = ReferenceEditorApp(TestPaths.hostFonts(), directory + "/workspace.json");
    defer editor.dispose();
    editor.documents.requestOpenPath(path);
    final session = editor.session;
    final project = session.mechanical ?? throw Exception("Missing mounted projection");
    final original = project.current.source;
    check(original.placementValue("c1", "x") == null && original.editablePlacementValue("c1", "x") == -80
      && original.editablePlacementValue("c1", "yaw") == 15, "Wrong local placement values");

    check(original.editablePlacementValue("c1", "y") == null && original.setEditablePlacement("c1", "y", 1).isErr()
      && original.setPlacement("c1", "x", 1).isErr(), "Local expression or world placement unlocked");
    final camera = app.core.ui.PerspectiveCamera();
    camera.setAngle(-Math.PI / 2, 0.65);
    camera.setOrthographic(true);
    camera.setTarget(0, 0, 0, 0.3);
    var preview:Null<simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual> = null;
    final handles = machinekit.recipe.ui.RecipeHandles(session, project,
      value -> preview = value == null ? null : value[0]);
    defer handles.dispose();
    session.scene.select("recipe:c1");
    function near(value:Float, expected:Float, what:String):Void
      check(Math.abs(value - expected) < 1e-5, '$what: $value vs $expected');
    final parent = project.current.placementPose("c2").location.plane;
    final start = project.current.placementPose("c1").location.plane;
    final axisX = parent.xDirection;
    final axisY = parent.yDirection;
    final axisZ = parent.normal;
    check(Math.abs(axisX.z) > 0.1 && Math.abs(axisZ.x) + Math.abs(axisZ.y) > 0.1, "Parent is not tilted");
    final item = session.scene.object(session.scene.selectedId) ?? throw Exception("Missing mounted geometry");
    final centre = [item.x, item.y, item.z];
    final scale = camera.pixelSizeAt(camera.distance, 600);
    function screen(x:Float, y:Float) {
      final offset = axisX.scale(x).add(axisY.scale(y));
      return camera.project(start.origin.x / 1000 + offset.x, start.origin.y / 1000 + offset.y,
        start.origin.z / 1000 + offset.z, 800, 600) ?? throw Exception("Missing mounted handle projection");
    }
    final grip = screen(90 * scale, 0);
    final pulled = screen(90 * scale + 0.01, 0);
    function shown():simkit.runtime.RuntimePresentationSnapshot.SimulationPoseVisual return preview
      ?? throw Exception("Missing mounted preview");
    function slid(change:Float):Void {
      final pose = shown();
      for (i => direction in [axisX.x, axisX.y, axisX.z])
        near(pose.position[i], centre[i] + direction * change / 1000, "Preview left the parent X axis");
    }
    function placed(x:Float, yaw:Float):Void {
      final current = project.current.source;
      near(current.editablePlacementValue("c1", "x") ?? Math.NaN, x, "Local X");
      near(current.editablePlacementValue("c1", "yaw") ?? Math.NaN, yaw, "Local yaw");
      check(current.placementValue("c1", "x") == null && current.placementParent("c1") == "c2", "Lost attachment");
      final plane = project.current.placementPose("c1").location.plane;
      near(plane.origin.subtract(start.origin.add(axisX.scale(x + 80))).length(), 0, "World position");
      final angle = yaw * Math.PI / 180;
      near(plane.xDirection.dot(axisX), Math.cos(angle), "World yaw cosine");
      near(plane.xDirection.dot(axisY), Math.sin(angle), "World yaw sine");
      near(plane.normal.dot(axisZ), 1, "Yaw left parent Z");
    }
    function undo():Void {
      check(session.document.undo() && project.current.source == original && !session.document.canUndo
        && !session.isDirty(), "Mounted edit was not one undo");
      placed(-80, 15);
    }

    placed(-80, 15);
    check(handles.begin(camera, 800, 600, grip.x, grip.y), "Missing local X arrow");
    handles.move(pulled.x - grip.x, pulled.y - grip.y);
    slid(10);
    handles.finish(false);
    check(preview == null && project.current.source == original && !session.document.canUndo,
      "Cancelled mounted drag entered history");
    check(handles.begin(camera, 800, 600, grip.x, grip.y), "Missing local X arrow after cancel");
    handles.move(pulled.x - grip.x, pulled.y - grip.y);
    slid(10);
    final dragged = shown().position.copy();
    handles.finish(true);
    placed(-70, 15);
    final moved = session.scene.object(session.scene.selectedId) ?? throw Exception("Missing moved part");
    for (i => value in [moved.x, moved.y, moved.z]) near(value, dragged[i], "Committed mesh differs from preview");
    undo();

    check(handles.begin(camera, 800, 600, grip.x, grip.y), "Missing arrow for numeric entry");
    for (key in [UiKey.Minus, UiKey.Value6, UiKey.Value0]) check(handles.typeValue(key), "Numeric key rejected");
    slid(20);
    handles.finish(true);
    placed(-60, 15);
    undo();

    final radius = 68 * scale / Math.sqrt(2);
    final from = screen(radius, radius);
    final to = screen(-radius, radius);
    check(handles.begin(camera, 800, 600, from.x, from.y), "Missing tilted yaw ring");
    handles.move(to.x - from.x, to.y - from.y);
    final turned = shown();
    for (i => value in [axisZ.x, axisZ.y, axisZ.z])
      near(turned.rotation[i], value * Math.sqrt(0.5), "Preview yaw is not about parent Z");
    final motion = machinekit.recipe.ui.PlacementGizmo.PlacementMotion.turn([
      start.origin.x,
      start.origin.y,
      start.origin.z
    ], 90,
      [axisZ.x, axisZ.y, axisZ.z]);
    final expected = machinekit.recipe.ui.PlacementGizmo.PlacementMotion.preview("c1", centre, motion);
    for (i in 0...3) near(turned.position[i], expected.position[i], "Preview yaw pivot");
    handles.finish(true);
    placed(-80, 105);
    undo();

    final frame = LayoutFrame(1320, 1800);
    session.scene.select("recipe:c1");
    editor.submit(frame);
    final inspector = editor.submit(frame);
    check(UiQuery.find(inspector, "Local Y (mm)") == null, "Inspector offered a driven offset");
    UiQuery.click(editor.ui, UiQuery.require(inspector, "Local X (mm)"));
    editor.ui.key(UiEventKind.KeyDown, UiKey.A, UiModifier.Control);
    editor.ui.text(UiEventKind.TextInput, "-40");
    editor.submit(frame);
    editor.ui.key(UiEventKind.KeyDown, UiKey.Enter);
    editor.submit(frame);
    placed(-40, 15);
    final restored = app.project.ProjectDocumentSession(false);
    defer restored.dispose();
    restored.restoreLiveState(session.liveState());
    final local = restored.mechanical ?? throw Exception("Missing restored linked assembly");
    check(restored.canSaveAssembly() && restored.isDirty()
      && local.current.source.editablePlacementValue("c1", "x") == -40
      && local.current.volume("c1") == project.current.volume("c1"), "Lost unsaved linked assembly on live restore");
    session.save();
    check(Files.readText(directory + "/pair.hxon").unwrap() == pair.replace("-80mm", "-40mm"),
      "Saving an offset rewrote unrelated source");
  }

  public static function run():Void {
    AssemblyViewTests.run();
    InterferenceTests.run();
    OccurrencePatternTests.run();
    PatternEditorTests.run();
    externalEdits();
    linkedParts();
    mountedHandles();
    linkedVariants();
    scoped var temp = TempDir.create().unwrap();
    final directory = Files.canonical(temp.path).unwrap().toString();
    final manifest = directory + "/sample.project.hxon";
    final source = Embed.text("../../../../examples.project.hxon")
      .replace("aec/archkit/examples/house.hxon", "house.hxon")
      .replace("manufacturing/machinekit/tests/authoring/motor-mount.hxon", "motor.hxon")
      .replace("core/cadkit/examples/lug.part.hxon", "lug.part.hxon");
    Files.writeText(manifest, source).unwrap();
    Files.writeText(directory + "/house.hxon", Embed.text("../../../../aec/archkit/examples/house.hxon")).unwrap();
    Files.writeText(directory + "/motor.hxon",
      Embed.text("../../../../manufacturing/machinekit/tests/authoring/motor-mount.hxon")).unwrap();
    final lug = Embed.text("../../../../core/cadkit/examples/lug.part.hxon");
    final partPath = directory + "/lug.part.hxon";
    Files.writeText(partPath, lug).unwrap();
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final editor = ReferenceEditorApp(fonts, directory + "/workspace.json");
    defer editor.dispose();
    final frame = LayoutFrame(1320, 900);
    editor.documents.requestOpenPath(manifest);
    check(!editor.documents.blocked(), "Document project requested generator approval or failed to open");
    final building = editor.session;
    final project = building.designProject ?? throw Exception("Missing project");
    final editing = building.architecture ?? throw Exception("Wrong root");
    check(building.path == directory + "/house.hxon" && editor.workspace.isOpen("design-documents"), "Missing browser");
    editor.submit(frame);
    editing.input("Building {");
    editor.openProjectLink(project, project.links[1]);
    editor.submit(frame);
    check(editor.session.mechanical != null && editor.openTabs.length == 2, "Assembly was not opened");
    final assembly = editor.session;
    Files.writeText(partPath, 'part "Broken" {').unwrap();
    editor.openProjectLink(project, project.links[2]);
    check(editor.documents.error != null && editor.session == assembly && editor.openTabs.length == 2,
      "A broken part replaced a working tab");
    editor.documents.dismissError();
    Files.writeText(partPath, lug).unwrap();
    editor.openProjectLink(project, project.links[2]);
    editor.submit(frame);
    check(editor.session.scene.part != null && editor.session.path == partPath, "Part was not opened");
    browserRows(project, editor);
    editor.editProject(project, project.links[2], SetStartup(project.links[2].id));
    editor.submit(frame);
    check(project.rootId == "c1" && assembly.designProject?.rootId == "c1"
      && Files.readText(manifest).unwrap() == source.replace('root = #a1', 'root = #c1'), "Startup edit failed");
    editor.openPathInNewTab(manifest);
    check(editor.session.path == partPath && editor.openTabs.length == 3, "Startup part was not reused");
    final refreshed = editor.session.designProject ?? throw Exception("Missing refreshed project");
    editor.openProjectLink(refreshed, refreshed.links[0]);
    editor.editProject(refreshed, refreshed.links[0], SetStartup(refreshed.links[0].id));
    editor.submit(frame);
    check(editor.session == building && editing.draft == "Building {" && building.isDirty(), "Draft was replaced");
    editor.openPathInNewTab(manifest);
    check(editor.session == building && editor.openTabs.length == 3, "Duplicate project root tab");
    editor.closeTab(2);
    final current = building.designProject ?? throw Exception("Missing reopened project");
    editor.openProjectLink(current, current.links[1]);
    Files.writeText(manifest, source.replace("Pivot lug", "New label")).unwrap();
    editor.editProject(current, current.links[1], SetStartup(current.links[1].id));
    check(editor.documents.error?.contains("manifest changed") == true && current.rootId == "a1",
      "External edit was overwritten");
    editor.documents.dismissError();
    editor.openProjectLink(current, current.links[2]);
    check(editor.documents.error?.contains("manifest changed") == true && editor.openTabs.length == 2,
      "Changed project was silently used");
    editor.documents.dismissError();
    editor.openPathInNewTab(manifest);
    final reloaded = editor.session.designProject ?? throw Exception("Missing reloaded project");
    check(reloaded.links[2].label == "New label" && editing.draft == "Building {",
      "Refresh discarded the active document");
    check(assembly.designProject == editor.session.designProject, "Inactive tab kept stale links");
    check(reloaded.relativeSource(partPath) == "lug.part.hxon"
      && reloaded.relativeSource(directory + "-other/lug.part.hxon") == null, "Incorrect chooser boundary");
    editor.editProject(reloaded, reloaded.links[0], RenameLink("a1", "New building"));
    check(reloaded.links[0].label == "New building" && reloaded.links[0].id == "a1", "Rename changed identity");
    editor.openProjectLink(reloaded, reloaded.links[1]);
    editor.editProject(reloaded, reloaded.links[1], RemoveLink("b1"));
    check(editor.session == assembly && assembly.designProject == null && assembly.mechanical != null
      && reloaded.links.length == 2, "Unlink discarded the open assembly");
    editor.switchTab(0);
    editor.editProject(reloaded, reloaded.links[0], AddLink("Motor", "motor.hxon"));
    check(reloaded.links.length == 3 && reloaded.links[2].label == "Motor", "Relink failed");
    editor.openProjectLink(reloaded, reloaded.links[2]);
    check(editor.session == assembly && assembly.designProject == reloaded && editor.openTabs.length == 2,
      "Relink duplicated the assembly");
    editor.switchTab(0);
    check(editing.draft == "Building {", "Link edits discarded an unsaved draft");
    editor.openNewTab();
    check(!editor.workspace.isOpen("design-documents"), "Unrelated tab inherited the project");
    editor.switchTab(0);
    check(editor.workspace.isOpen("design-documents"), "Tab did not restore the browser");
    final startup = reloaded.rootId;
    final originalCount = reloaded.links.length;
    final tabCount = editor.openTabs.length;
    for (kind in [projectkit.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final label = "Linked " + kind;
      final command = app.headless.DesignProject.newDocument(kind, label);
      editor.editProject(reloaded, reloaded.links[0], command);
      editor.submit(frame);
      final active = editor.session;
      final added = reloaded.links[reloaded.links.length - 1];
      check(active.designProject == reloaded && added.kind == kind && added.label == label
        && active.path == reloaded.location(added) && reloaded.rootId == startup, "Wrong linked design " + label);
      editor.editProject(reloaded, added, command);
      check(editor.documents.error != null && editor.session == active, "Duplicate changed active tab");
      editor.documents.dismissError();
      editor.switchTab(0);
    }
    final saved = app.headless.DesignProject.inspect(manifest) ?? throw Exception("Missing expanded project");
    check(saved.item.link.id == startup && saved.project.links.length == originalCount + 3
      && editor.openTabs.length == tabCount + 3 && editing.draft == "Building {", "Linked document persistence");
    final destination = directory + "/Workshop";
    editor.showStartPage();
    editor.createProject(destination, Existing(partPath));
    final created = editor.session.designProject ?? throw Exception("Missing created project");
    check(created.name == "Workshop" && created.path == destination + ".project.hxon"
      && created.links[0].label == "lug" && created.links[0].source == "lug.part.hxon"
      && editor.session.path == partPath && !editor.workspace.isOpen("start"), "Wrong new project");
    editor.createProject(created.path, Existing(directory + "/house.hxon"));
    check(editor.documents.error != null && editor.session.designProject == created, "Overwrote a project");
    editor.documents.dismissError();
    for (kind in [projectkit.authoring.ProjectModel.DocumentKind.Building, Assembly, Part]) {
      final title = "Starter " + kind;
      final target = directory + "/" + title + ".project.hxon";
      editor.createProject(target, Template(kind));
      editor.submit(frame);
      final starter = editor.session.designProject ?? throw Exception("Missing template " + title);
      check(starter.path == target && starter.links[0].kind == kind && !editor.documents.blocked(),
        "Failed to open " + title + " " + editor.documents.error);
      check(switch kind {
        case Building: editor.session.architecture != null;
        case Assembly: editor.session.mechanical != null;
        case Part: editor.session.scene.part != null;
      }, "Wrong editor for " + title);
      final reopened = app.headless.DesignProject.inspect(target) ?? throw Exception("Missing startup design");
      check(reopened.item.link.id == starter.rootId
        && reopened.project.location(reopened.item.link) == editor.session.path,
        "Template did not reopen");
    }
    check(editing.draft == "Building {" && building.isDirty(), "New project discarded unsaved edits");
  }

  /** The browser's rows with the unsaved building and the assembly open behind the current part. */
  static function browserRows(project:app.headless.DesignProject, editor:ReferenceEditorApp):Void {
    final fonts = FontCollection.create();
    defer fonts.dispose();
    fonts.add(TestPaths.font());
    final ui = haxeon.ui.core.UiContext(null, fonts);
    defer ui.dispose();
    final chosen:Array<String> = [];
    function row(simulating:Bool, label:String):haxeon.ui.core.RenderNode
      return UiQuery.require(ui.submit(app.editor.chrome.ProjectBrowserPanel.documents(project, editor.session.path,
        link -> chosen.push(link.id), link -> haxeon.ui.widgets.text.Text("Edit " + link.label),
        haxeon.ui.theme.Theme.light().tokens, editor.openTabs, simulating),
        LayoutFrame(320, 600)), label, AccessibilityRole.Button);
    final building = project.links[0].label + " (startup) (unsaved)";
    final assembly = project.links[1].label + " (open)";
    final part = project.links[2].label;
    check(UiQuery.find(row(false, building).parent ?? row(false, building), building) != null, "Missing unsaved row");
    UiQuery.click(ui, row(false, assembly));
    check(chosen.length == 1 && chosen[0] == project.links[1].id, "A row did not open its document");
    check(!row(true, building).enabled && !row(true, assembly).enabled && row(true, part).enabled,
      "A simulation does not lock the other documents");
    UiQuery.click(ui, row(true, assembly));
    check(chosen.length == 1, "A locked row opened its document");
  }
}
