package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import std.fs.Files;
import std.fs.Path;

/**
 * End-to-end multi-part CAD and assembly authoring through visible editor controls at both desktop (1600x1000) and
 * narrow (900x720) window sizes:
 * - Act 1: Opens the starter `.assembly.hxon` template (`motor.assembly.hxon`), inserts an Extrusion Frame and a
 *   Linear Stage from the Inspector's Component Library, edits component parameters with Undo/Redo and Metric/Imperial
 *   unit switching, drives the floating 3D Mate quick bar, snaps a port-to-port fixed mate (Auto-Pose) in the
 *   Inspector, checks clashes and explode presets, saves `.assembly.hxon`, closes, and reopens to verify round-trip.
 * - Act 2: Starts from an empty scene, adds a Mounting plate and an L bracket, edits inline Position X/Y and Size W/H/D
 *   rows plus CAD hole/bracket properties, renames, hides/isolates in the Hierarchy, saves `.materia` via a stubbed
 *   save dialog, closes, and reopens to verify round-trip.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class CadMultiPartAssemblyJourney {
  static final WINDOWS = [[1600.0, 1000.0], [900.0, 720.0]];

  function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  public static function run(suite:UsabilitySuite):Void {
    authorBlueprintAssembly(suite);
    suite.closeEditor();
    sceneMultiPartLayout(suite);
  }

  // Act 1: Blueprint Assembly Authoring (.assembly.hxon)

  static function authorBlueprintAssembly(suite:UsabilitySuite):Void {
    final folder = suite.newFolder();
    final asmPath = Path.of(folder).join("bench-assembly.assembly.hxon").toString();
    Files.writeText(asmPath, UsabilitySuite.readRepository("app/templates/motor.assembly.hxon")).unwrap();

    final editor = suite.launchDocument(folder, asmPath);
    editor.waitFor("the starter assembly to open", _ -> editor.row("Motor") != null);
    final journey = CadMultiPartAssemblyJourney(suite, editor);

    journey.insertPartsFromLibrary();
    journey.editPartsInContext();
    journey.mateCheckAndExplode();

    final savedSource = journey.saveAssembly(asmPath);
    suite.closeEditor();

    final reopened = suite.launchDocument(folder, asmPath);
    reopened.waitFor("the saved assembly to reopen", _ -> reopened.row("Motor") != null
      && reopened.row("Extrusion Frame") != null && reopened.row("Linear Stage") != null);
    CadMultiPartAssemblyJourney(suite, reopened).verifyReopenedAssembly(savedSource);
  }

  function insertPartsFromLibrary():Void {
    suite.narrate("Open a starter motor assembly with the Component Library ready in the Inspector.");
    editor.click("Inspector", AccessibilityRole.Tab);
    check(editor.row("Motor") != null, "the starter assembly opens with Motor");
    audit("starter assembly");

    suite.narrate("Insert an Extrusion Frame and a Linear Stage from the library, then fit all three components in view.");
    press("Insert Extrusion Frame");
    editor.waitFor("Extrusion Frame to appear", _ -> editor.row("Extrusion Frame") != null);
    press("Insert Linear Stage");
    editor.waitFor("Linear Stage to appear", _ -> editor.row("Linear Stage") != null);
    check(editor.shows("3 components"), "status bar reports 3 components after inserting two parts");
    press("Fit");
    audit("parts inserted");
  }

  function editPartsInContext():Void {
    // Edit Extrusion Frame parameters + cross-brace checkbox + Undo/Redo + display units toggle.
    suite.narrate("Select the Extrusion Frame, set its width to 600 millimeters, toggle the cross-brace, and switch display units.");
    editor.clickNode(editor.requireRow("Extrusion Frame"));
    editor.click("Inspector", AccessibilityRole.Tab);
    final widthField = "width (mm)";
    editor.reveal(widthField, AccessibilityRole.TextField);
    editor.replaceText(widthField, "600");
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(widthField) == "600",
      "Extrusion Frame width updates to 600 mm, got " + editor.fieldValue(widthField));

    final braceBox = editor.reveal("hasCrossBrace", AccessibilityRole.Checkbox);
    final braceBefore = editor.isOn("hasCrossBrace", AccessibilityRole.Checkbox);
    editor.clickNode(braceBox);
    check(editor.isOn("hasCrossBrace", AccessibilityRole.Checkbox) != braceBefore,
      "toggling hasCrossBrace flips the checkbox");
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      check(editor.isOn("hasCrossBrace", AccessibilityRole.Checkbox) == braceBefore,
        "Undo restores hasCrossBrace");
      editor.click("Redo", AccessibilityRole.Button);
      check(editor.isOn("hasCrossBrace", AccessibilityRole.Checkbox) != braceBefore,
        "Redo reapplies hasCrossBrace");
    });

    press("Toggle Display Unit System");
    check(editor.shows("Imperial") || editor.visible("width (in)", AccessibilityRole.TextField),
      "switching display units to Imperial updates the inspector");
    press("Toggle Display Unit System");
    check(editor.fieldValue(widthField) == "600",
      "switching back to Metric preserves width = 600 mm, got " + editor.fieldValue(widthField));
    audit("frame edited");

    // Edit Linear Stage travel dimension & starter Motor rated power.
    suite.narrate("Next, set the Linear Stage travel to 300 millimeters and the Motor power to 600 watts.");
    editor.clickNode(editor.requireRow("Linear Stage"));
    editor.click("Inspector", AccessibilityRole.Tab);
    final travelField = "travel (mm)";
    editor.reveal(travelField, AccessibilityRole.TextField);
    editor.replaceText(travelField, "300");
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(travelField) == "300",
      "Linear Stage travel updates to 300 mm, got " + editor.fieldValue(travelField));

    editor.clickNode(editor.requireRow("Motor"));
    editor.click("Inspector", AccessibilityRole.Tab);
    final powerField = "power (W)";
    editor.reveal(powerField, AccessibilityRole.TextField);
    editor.replaceText(powerField, "600");
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(powerField) == "600",
      "Motor power updates to 600 W, got " + editor.fieldValue(powerField));
    suite.step("stage and motor edited");
  }

  function mateCheckAndExplode():Void {
    // Exercise the floating 3D Mate quick bar pills (Planar, Flip, 90° Roll) and Cancel.
    suite.narrate("Activate the floating 3D Mate quick bar to pick Planar alignment, flip face orientation, and roll by 90 degrees.");
    press("Mate");
    check(editor.visible("Mate (Active)", AccessibilityRole.Button), "Mate quick bar activates");
    check(editor.visible("Planar", AccessibilityRole.Button) && editor.visible("Coaxial", AccessibilityRole.Button),
      "Mate quick bar exposes geometry mate pills");
    press("Planar");
    press(startingWith("Flip ("));
    press(startingWith("90° Roll ("));
    check(editor.visible("Flip (Face-to-Face)", AccessibilityRole.Button),
      "Flip updates the Mate quick bar immediately without resizing");
    check(editor.visible("90° Roll (90°)", AccessibilityRole.Button),
      "90° Roll updates the Mate quick bar immediately without resizing");
    audit("mate quick bar");
    press("Cancel");
    check(editor.visible("Mate", AccessibilityRole.Button), "Cancel exits Mate mode");

    // Author a real port-to-port fixed mate (Auto-Pose) in the Inspector.
    suite.narrate("Now snap a port-to-port fixed mate with Auto-Pose in the Inspector to align the components.");
    editor.click("Inspector", AccessibilityRole.Tab);
    final fromPort = chooseOptionEndingWith("Snap mate from port", ".top_center");
    final toPort = chooseOptionEndingWith("Snap mate to port", ".base_mount");
    check(fromPort != "" && toPort != "",
      'selected ports for fixed mate (from="$fromPort", to="$toPort")');
    press("Snap Fixed Mate (Auto-Pose)");
    editor.waitFor("the new mate to appear", _ -> editor.shows(" -> ") && editor.shows("Auto-Posed"));
    audit("parts mated");

    // Check clashes and explode presets via the floating context bar.
    suite.narrate("Run clash detection and preview the assembly in a 50 percent exploded view.");
    press("Check Clashes");
    check(editor.shows("Clashes:"), "Check Clashes updates the context bar summary");
    press("Explode 50%");
    audit("exploded 50");
    suite.qaCheck(() -> {
      press("100%");
      press("0%");
    });
  }

  function saveAssembly(asmPath:String):String {
    suite.narrate("Save the assembly with Ctrl+S and reopen it to verify every mate, BOM spec, and parameter persists.");
    editor.pressKey(UiKey.S, UiModifier.Control);
    editor.settle();
    check(!editor.showsUnsaved(), "Ctrl+S clears the unsaved indicator for the assembly");
    final disk = Files.readText(asmPath).unwrap();
    check(disk.contains("Extrusion Frame") && disk.contains("Linear Stage") && disk.contains("Motor"),
      "saved assembly file contains all three components");
    check(disk.contains("mate ") && disk.contains("top_center") && disk.contains("base_mount"),
      "saved assembly file contains the authored mate");
    check(disk.contains("600mm") && disk.contains("300mm") && disk.contains("600W"),
      "saved assembly file contains all edited parameter values");
    return disk;
  }

  function verifyReopenedAssembly(expectedDisk:String):Void {
    check(editor.row("Motor") != null && editor.row("Extrusion Frame") != null
      && editor.row("Linear Stage") != null, "reopened assembly restores all three components in Hierarchy");
    check(editor.shows("3 components"), "reopened assembly status reports 3 components");
    editor.click("Inspector", AccessibilityRole.Tab);
    check(editor.shows(" -> ") && editor.shows("Auto-Posed"),
      "reopened assembly preserves the Auto-Posed mate");
    check(editor.shows("MK-FRM-4040-600X1000X750-FT-CB") && editor.shows("MK-LIN-BS-NEMA23-300")
      && editor.shows("MK-SRV-60-600W-IP65-NB"),
      "reopened assembly BOM reflects all edited part specs");

    suite.qaCheck(() -> {
      editor.clickNode(editor.requireRow("Extrusion Frame"));
      editor.reveal("width (mm)", AccessibilityRole.TextField);
      check(editor.fieldValue("width (mm)") == "600", "reopened Extrusion Frame preserves width = 600 mm");
      editor.reveal("hasCrossBrace", AccessibilityRole.Checkbox);
      check(editor.isOn("hasCrossBrace", AccessibilityRole.Checkbox),
        "reopened Extrusion Frame preserves hasCrossBrace = true");

      editor.clickNode(editor.requireRow("Linear Stage"));
      editor.reveal("travel (mm)", AccessibilityRole.TextField);
      check(editor.fieldValue("travel (mm)") == "300", "reopened Linear Stage preserves travel = 300 mm");
    });
    check(Files.readText(editor.documentPath ?? "").unwrap() == expectedDisk,
      "reopened assembly matches saved source on disk");
    audit("reopened assembly");
  }

  // Act 2: Scene Multi-Part CAD Layout (.materia)

  static function sceneMultiPartLayout(suite:UsabilitySuite):Void {
    final folder = suite.newFolder();
    final savedPath = Path.of(folder).join("multi-part-scene.materia").toString();

    final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    final journey = CadMultiPartAssemblyJourney(suite, editor);
    journey.addAndEditSceneParts();
    journey.testHierarchyVisibility();
    journey.saveSceneThroughDialog(savedPath);
    suite.closeEditor();

    final reopened = suite.launchDocument(folder, savedPath);
    reopened.waitFor("the saved scene to reopen", _ -> reopened.row("Base plate") != null
      && reopened.row("Corner bracket") != null);
    CadMultiPartAssemblyJourney(suite, reopened).verifyReopenedScene();
  }

  function addAndEditSceneParts():Void {
    suite.narrate("Now start a clean scene, add a Mounting plate and an L bracket, and fit them in view.");
    editor.click("Add", AccessibilityRole.Button);
    editor.click("Mounting plate", AccessibilityRole.MenuItem);
    editor.requireRow("Mounting plate");

    editor.click("Add", AccessibilityRole.Button);
    editor.click("L bracket", AccessibilityRole.MenuItem);
    editor.requireRow("L bracket");
    press("Fit");
    audit("scene parts added");

    // Edit Mounting plate via inline Position X/Y and Size W/H/D rows + hole properties, then rename.
    suite.narrate("Select the Mounting plate and position it at X 0.25 and Y 0.10 meters in the Inspector.");
    editor.clickNode(editor.requireRow("Mounting plate"));
    editor.click("Inspector", AccessibilityRole.Tab);
    editField("Position X (m)", "0.25");
    editField("Position Y (m)", "0.1");

    suite.narrate("Set the plate's width, height, and depth inline using the W, H, and D size fields.");
    editField("Width (m)", "0.12");
    editField("Height (m)", "0.08");
    editField("Depth (m)", "0.01");
    suite.step("plate dimensions edited");

    suite.narrate("Adjust the plate's mounting hole diameter and offset, then rename it Base plate.");
    editField("Hole diameter (m)", "0.016");
    editField("Hole X (m)", "0.02");
    editField("Hole Y (m)", "0.015");
    editField("Name", "Base plate");
    check(editor.row("Base plate") != null, "renaming Mounting plate updates Hierarchy to Base plate");
    suite.step("base plate renamed");

    // Edit L bracket inline position + bracket wall thickness, then rename.
    suite.narrate("Select the L bracket and align its X and Y position to the base plate.");
    editor.clickNode(editor.requireRow("L bracket"));
    editor.click("Inspector", AccessibilityRole.Tab);
    editField("Position X (m)", "0.25");
    editField("Position Y (m)", "0.1");

    suite.narrate("Thicken the bracket wall to 8 millimeters and rename it Corner bracket.");
    editField("Wall thickness (m)", "0.008");
    editField("Name", "Corner bracket");
    check(editor.row("Corner bracket") != null, "renaming L bracket updates Hierarchy to Corner bracket");
    audit("scene parts edited");
  }

  function testHierarchyVisibility():Void {
    suite.narrate("Hide and restore parts with Space, then isolate a single part from the Hierarchy context menu.");
    editor.clickNode(editor.requireRow("Base plate"));
    editor.click("Hide Base plate (Space)", AccessibilityRole.Button);
    check(editor.row("Base plate (hidden)") != null, "Hide marks Base plate as hidden");
    editor.clickNode(editor.requireRow("Base plate (hidden)"));
    editor.pressKey(UiKey.Space);
    check(editor.visible("Hide Base plate (Space)", AccessibilityRole.Button), "Space shows Base plate again");

    editor.rightClickNode(editor.requireRow("Corner bracket"));
    editor.click("Isolate selected", AccessibilityRole.MenuItem);
    check(editor.row("Base plate (hidden)") != null && editor.row("Corner bracket") != null,
      "Isolate hides the sibling part");
    editor.rightClickNode(editor.requireRow("Corner bracket"));
    editor.click("Show all", AccessibilityRole.MenuItem);
    check(editor.row("Base plate") != null && editor.row("Corner bracket") != null,
      "Show all restores both parts");
    suite.step("hierarchy visibility");
  }

  function saveSceneThroughDialog(savedPath:String):Void {
    suite.narrate("Save and reopen the multi-part scene to confirm every renamed part and dimension round-trips.");
    final prevDialog = editor.app.documents.chooseSaveDialog;
    editor.app.documents.chooseSaveDialog = (_, _, _, complete) -> complete(savedPath, null);
    defer editor.app.documents.chooseSaveDialog = prevDialog;

    editor.click("Save", AccessibilityRole.Button);
    editor.settle();
    check(Files.metadata(savedPath).isOk(), "Save wrote multi-part-scene.materia to disk");
    check(!editor.showsUnsaved(), "Save cleared the unsaved marker on the scene tab");
  }

  function verifyReopenedScene():Void {
    check(editor.row("Base plate") != null && editor.row("Corner bracket") != null,
      "reopened scene restores both renamed CAD parts");
    suite.qaCheck(() -> {
      editor.clickNode(editor.requireRow("Base plate"));
      editor.click("Inspector", AccessibilityRole.Tab);
      check(editor.fieldValue("Position X (m)") == "0.25", "reopened Base plate keeps Position X = 0.25");
      check(editor.fieldValue("Width (m)") == "0.12", "reopened Base plate keeps Width = 0.12");
      check(editor.fieldValue("Hole diameter (m)") == "0.016",
        "reopened Base plate keeps Hole diameter = 0.016");

      editor.clickNode(editor.requireRow("Corner bracket"));
      editor.click("Inspector", AccessibilityRole.Tab);
      check(editor.fieldValue("Position X (m)") == "0.25", "reopened Corner bracket keeps Position X = 0.25");
      check(editor.fieldValue("Wall thickness (m)") == "0.008",
        "reopened Corner bracket keeps Wall thickness = 0.008");
    });
    audit("reopened scene");
  }

  // Helpers

  function press(name:String, role:AccessibilityRole = AccessibilityRole.Button):Void
    _ = editor.clickNode(editor.reveal(name, role));

  function editField(label:String, value:String):Void {
    _ = editor.reveal(label, AccessibilityRole.TextField);
    editor.replaceText(label, value);
    editor.pressKey(UiKey.Enter);
    check(editor.fieldValue(label) == value, '$label commits "$value", got "${editor.fieldValue(label)}"');
  }

  function startingWith(prefix:String):String return UsabilitySuite.startingWith(editor, prefix);

  function chooseOptionEndingWith(comboLabel:String, suffix:String):String {
    editor.clickNode(editor.reveal(comboLabel, AccessibilityRole.ComboBox));
    var chosen:Null<String> = null;
    for (label in editor.labels()) {
      if (label.endsWith(suffix)) {
        chosen = label;
        break;
      }
    }
    if (chosen == null) {
      throw 'No option ending with "$suffix" in "$comboLabel"; visible labels: ' + editor.labels().join(" | ");
    }
    editor.click(chosen);
    return chosen;
  }

  function audit(name:String, ?narration:String):Void {
    for (i in 0...WINDOWS.length) {
      final size = WINDOWS[i];
      if (i == 0) {
        suite.step(name + UsabilitySuite.resizePart(editor, size), null, narration);
      } else {
        suite.withVideoPaused(() -> suite.step(name + UsabilitySuite.resizePart(editor, size), null, narration));
      }
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, WINDOWS[0]));
  }

  static function check(value:Bool, message:String):Void UsabilitySuite.check(value, message);
}
