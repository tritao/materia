package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * CAD part, sketch, feature-history, and introductory BIM journeys driven through the editor's visible controls.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver)
class CadAndBimBasicsJourneys {

  function new(final suite:UsabilitySuite) {}

  public static function cadPartInspectAndEdit(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .cadPartInspectAndEditImpl();
  public static function cadPartHistoryAndRecovery(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .cadPartHistoryAndRecoveryImpl();
  public static function cadPartBrokenReference(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .cadPartBrokenReferenceImpl();
  public static function cadNewPartAndDeleteFeature(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .cadNewPartAndDeleteFeatureImpl();
  public static function cadSketchAndFeatureKeyboard(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .cadSketchAndFeatureKeyboardImpl();
  public static function bimAndTelemetryBasics(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .bimAndTelemetryBasicsImpl();
  public static function bimBeginnerWorkflow(suite:UsabilitySuite):Void CadAndBimBasicsJourneys(suite)
    .bimBeginnerWorkflowImpl();

  /** Finds a part's dimensions, changes them in a large and a small window, undoes, redoes and saves the copy. */
  function cadPartInspectAndEditImpl():Void {
    final example = UsabilitySuite.PARTS + "lug.part.hxon";
    final untouched = UsabilitySuite.readRepository(example);
    final editor = suite.launchPart(example);
    final original = editor.partSource();
    UsabilitySuite.check(!editor.showsUnsaved() && !editor.enabled("Undo", AccessibilityRole.Button),
      "an opened part is unchanged");
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        UsabilitySuite.checkPartLeads(editor, "Pivot lug", at);
        if (i == 0) suite.narrate("Open the Pivot lug part and inspect its authored 60 millimeter Reach length.");
        UsabilitySuite.check(editor.inspectorValue("Reach", "Length (mm)") == "60",
          "the Inspector shows the authored length" + at);
        suite.step("part" + at);

        if (i == 0)
          suite.narrate("Change the Reach length to 75 millimeters in the Inspector and press Enter to rebuild.");
        editor.editInspector("Reach", "Length (mm)", "75");
        UsabilitySuite.check(editor.inspectorValue("Reach", "Length (mm)") == "75", "Enter commits the length" + at);
        UsabilitySuite.check(editor.partSource() == original.replace("length = 60mm", "length = 75mm"),
          "only the edited length changes in the source" + at);
        UsabilitySuite.check(editor.showsUnsaved(), "the file bar marks the edited part" + at);
        suite.step("length edited" + at);

        if (i == 0) suite.narrate("Step back and forth with Undo and Redo to verify clean parametric history.");
        editor.click("Undo", AccessibilityRole.Button);
        UsabilitySuite.check(editor.partSource() == original && editor.inspectorValue("Reach", "Length (mm)") == "60",
          "one Undo restores the part" + at);
        UsabilitySuite.check(!editor.showsUnsaved() && !editor.enabled("Undo", AccessibilityRole.Button),
          "the restored part is unchanged" + at);
        editor.click("Redo", AccessibilityRole.Button);
        UsabilitySuite.check(editor.inspectorValue("Reach", "Length (mm)") == "75",
          "Redo applies the length again" + at);
        editor.click("Undo", AccessibilityRole.Button);
        if (i == 0) suite.step("history verified");
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));

    suite.narrate("Now increase Body thickness to 15 millimeters and save the updated part with Ctrl+S.");
    editor.editInspector("Body", "Amount (mm)", "15");
    editor.pressKey(UiKey.S, UiModifier.Control);
    UsabilitySuite.check(!editor.showsUnsaved(), "Ctrl+S saves the part");
    UsabilitySuite.check(UsabilitySuite.readFile(editor) == original.replace("amount = 12mm", "amount = 15mm"),
      "the file has the new thickness");
    UsabilitySuite.check(UsabilitySuite.readRepository(example) == untouched, "the example itself is never written");
    suite.step("saved");
  }

  /** Steps through a part's history without changing it, then has a feature refused, suppressed and restored. */
  function cadPartHistoryAndRecoveryImpl():Void {
    final editor = suite.launchPart(UsabilitySuite.PARTS + "two-sketch-lug.part.hxon");
    final original = editor.partSource();
    final features = [
      "1. Outline (constrained)",
      "2. Body (extrude)",
      "3. Drill pattern (constrained)",
      "4. Drill (extrude)",
      "5. Drilled lug (boolean)"
    ];
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        UsabilitySuite.checkPartLeads(editor, "Two-sketch lug", at);
        if (i == 0) suite.narrate("Open the Two-sketch lug to inspect all five parametric features in timeline order.");
        UsabilitySuite.check(editor.timelineSteps().join("|") == features.join("|"),
          "the timeline names every feature in order" + at + ", got " + editor.timelineSteps().join(" | "));
        suite.step("timeline" + at);

        if (i == 0)
          suite.narrate("Click Previous feature to roll back into read-only history preview without modifying the part.");
        editor.click("Previous feature", AccessibilityRole.Button);
        UsabilitySuite.check(editor.visible("4 / 5") && editor.visible("History preview • read only"),
          "stepping back says so" + at);
        UsabilitySuite.check(!editor.enabled(features[4], AccessibilityRole.Button),
          "a later feature cannot be selected" + at);
        UsabilitySuite.check(!UiDriver.isEnabled(editor.inspectorField("Drill", "Amount (mm)")),
          "an earlier state's dimensions are read only" + at);
        UsabilitySuite.check(!editor.showsUnsaved() && editor.partSource() == original,
          "looking at history changes nothing" + at);
        suite.step("rolled back" + at);

        if (i == 0)
          suite.narrate("Return to the end of the timeline, then try suppressing Body; Materia refuses because Drilled lug depends on it.");
        editor.clickNode(editor.reveal("Return to end", AccessibilityRole.Button));
        UsabilitySuite.check(editor.visible("5 / 5") && !editor.visible("History preview • read only"),
          "the part is whole again" + at);

        editor.click(editor.timelineStep("Body"), AccessibilityRole.Button);
        UsabilitySuite.check(editor.isOn(features[1], AccessibilityRole.Button),
          "the clicked feature is selected" + at);
        editor.clickNode(editor.reveal("Suppress", AccessibilityRole.Button));
        UsabilitySuite.check(editor.shows("Drilled lug depends on Body"),
          "a refused Suppress names what needs the feature" + at);
        UsabilitySuite.check(!editor.showsUnsaved() && editor.partSource() == original,
          "a refused Suppress changes nothing" + at);
        suite.step("suppress refused" + at);

        if (i == 0)
          suite.narrate("Suppress the leaf Drilled lug feature, restore it, and step back cleanly with Undo.");
        editor.click(editor.timelineStep("Drilled lug"), AccessibilityRole.Button);
        editor.clickNode(editor.reveal("Suppress", AccessibilityRole.Button));
        UsabilitySuite.check(editor.timelineStep("Drilled lug").endsWith("Suppressed"),
          "the timeline marks the feature" + at);
        UsabilitySuite.check(editor.showsUnsaved(), "suppressing a feature is an edit" + at);
        suite.step("suppressed" + at);
        editor.clickNode(editor.reveal("Restore", AccessibilityRole.Button));
        UsabilitySuite.check(editor.timelineSteps().join("|") == features.join("|"),
          "Restore brings the feature back" + at);
        editor.click("Undo", AccessibilityRole.Button);
        UsabilitySuite.check(editor.timelineStep("Drilled lug").endsWith("Suppressed"),
          "Undo takes back only the Restore" + at);
        editor.click("Undo", AccessibilityRole.Button);
        UsabilitySuite.check(editor.partSource() == original && !editor.showsUnsaved(),
          "a second Undo restores the part" + at);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
  }

  /** Opens a part whose bends lost the edge they follow: it says what to repair, and is never saved half broken. */
  function cadPartBrokenReferenceImpl():Void {
    final editor = suite.launchPart(UsabilitySuite.PARTS + "tube-elbow.part.hxon",
      source -> source.replace("hxon-b1:side", "hxon-dead:side"));
    final broken = editor.partSource();
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      UsabilitySuite.check(editor.shows("RECOVERY") && editor.visible("Unresolved picks • 2"),
        "the part opens for recovery" + at);
      for (repair in ["Outer bend • path edge", "Inner bend • path edge"])
        UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, repair), '"$repair" can be repaired' + at);
      suite.step("recovery" + at);
    }
    editor.pressKey(UiKey.S, UiModifier.Control);
    UsabilitySuite.check(editor.shows("Repair the unresolved references"), "Ctrl+S says why the part cannot be saved");
    UsabilitySuite.check(UsabilitySuite.readFile(editor) == broken, "the refused save leaves the file as it was");
    suite.step("save refused");
    editor.click("Close", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Unresolved picks • 2"),
      "the repairs are still offered after the refused save");
  }

  /** Starts a part from the Start page, then deletes a feature of another one: refused while it is used, and undone. */
  function cadNewPartAndDeleteFeatureImpl():Void {
    startNewPart();
    suite.closeEditor();
    deleteFeatures();
  }

  /** New part leaves the Start page for an empty untitled part, with its first sketch open for drawing. */
  function startNewPart():Void {
    final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    editor.click("More editor actions");
    editor.click("Show Start page", AccessibilityRole.MenuItem);
    editor.click("New part", AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible("EXAMPLES", AccessibilityRole.Text), "the new part replaces the Start page");
    UsabilitySuite.check(editor.visible("Untitled"), "the new part is untitled and has no changes to save");
    UsabilitySuite.check(editor.visible("Sketch", AccessibilityRole.Tab), "the new part's first sketch is open");
    // The Sketch panel repeats the 3D view's tools and the toolbar's Undo. With the Inspector in front, each is in
    // sight once.
    editor.click("Inspector", AccessibilityRole.Tab);
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      UsabilitySuite.checkPartLeads(editor, "Part", at);
      UsabilitySuite.check(editor.timelineSteps().length == 0, "a new part has no features" + at);
      UsabilitySuite.check(editor.shows("Draw a closed profile, then Apply and Pad"),
        "PART TOOLS says what to do first" + at);
      suite.checkUsable(editor, ["Line", "Rectangle", "Circle", "Apply", "Cancel"], at);
      suite.step("new part" + at);
    }
    editor.click("Cancel", AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible("Sketch", AccessibilityRole.Tab), "Cancel leaves the first sketch");
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      UsabilitySuite.checkPartLeads(editor, "Part", at);
      for (plane in ["Sketch XY", "Sketch XZ", "Sketch YZ"]) {
        UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, plane),
          '"$plane" can start the part again' + at);
      }
      suite.step("empty part" + at);
    }
  }

  /** Delete refuses a feature that another one uses, naming it, and removes an unused one in a single undo step. */
  function deleteFeatures():Void {
    final editor = suite.launchPart(UsabilitySuite.PARTS + "two-sketch-lug.part.hxon");
    final original = editor.partSource();
    final features = editor.timelineSteps();
    UsabilitySuite.check(features.length == 5, "the part opens with its five features, got " + features.join(" | "));
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      editor.click(editor.timelineStep("Body"), AccessibilityRole.Button);
      editor.clickNode(editor.reveal(UsabilitySuite.DELETE_FEATURE, AccessibilityRole.Button));
      UsabilitySuite.check(editor.shows("Delete Drilled lug first"),
        "a refused Delete names what needs the feature" + at);
      UsabilitySuite.check(editor.timelineSteps().join("|") == features.join("|"),
        "a refused Delete keeps every feature" + at);
      UsabilitySuite.check(!editor.showsUnsaved() && editor.partSource() == original,
        "a refused Delete changes nothing" + at);
      suite.step("delete refused" + at);

      editor.click(editor.timelineStep("Drilled lug"), AccessibilityRole.Button);
      editor.clickNode(editor.reveal(UsabilitySuite.DELETE_FEATURE, AccessibilityRole.Button));
      UsabilitySuite.check(editor.timelineSteps().join("|") == features.slice(0, 4).join("|"),
        "Delete removes only the unused feature" + at + ", got " + editor.timelineSteps().join(" | "));
      UsabilitySuite.check(editor.showsUnsaved(), "deleting a feature is an edit" + at);
      suite.step("feature deleted" + at);

      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.timelineSteps().join("|") == features.join("|"), "Undo brings the feature back" + at);
      UsabilitySuite.check(editor.partSource() == original && !editor.showsUnsaved(),
        "one Undo restores the part" + at);
      suite.step("delete undone" + at);
    }
  }

  /** Looks through a part's sketch and leaves it, then leaves and applies a feature's form from the keyboard. */
  function cadSketchAndFeatureKeyboardImpl():Void {
    final editor = suite.launchPart(UsabilitySuite.PARTS + "lug.part.hxon");
    final original = editor.partSource();
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      lookThroughSketch(editor, original, at);
      editFeatureByKeyboard(editor, original, at);
    }
  }

  /** The sketch says what it offers and where it stands, a gesture ends with Escape, and Cancel changes nothing. */
  function lookThroughSketch(editor:UiDriver, original:String, at:String):Void {
    editor.openSketch();
    checkSketchTools(editor, at);
    UsabilitySuite.check(editor.activeSketchTool() == "select", "a sketch opens with the Select tool" + at);
    // Nothing is left to move, but the ends of the round side are fixed as well as held to one radius.
    UsabilitySuite.check(editor.sketchStatus() == "Redundant constraints",
      "the sketch says how far it is defined" + at + ", got " + editor.sketchStatus());
    for (name in ["Look at", "Slice"]) {
      UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, name),
        '"$name" is usable' + at);
    }

    final reach = [for (row in editor.sketchConstraints()) if (row.startsWith("Reach · distance")) row];
    UsabilitySuite.check(reach.length == 1 && reach[0].contains("60"),
      "the constraint list names Reach and its length" + at + ", got " + editor.sketchConstraints().join(" | "));
    editor.clickNode(editor.reveal(reach[0], AccessibilityRole.Button));
    UsabilitySuite.check(editor.isOn(reach[0], AccessibilityRole.Button), "clicking Reach in the list selects it" + at);
    editor.reveal("distance Reach", AccessibilityRole.TextField);
    UsabilitySuite.check(editor.fieldValue("distance Reach") == "60", "the selected dimension can be typed over" + at);
    suite.step("sketch panel" + at, UsabilitySuite.SKETCH_PANEL_REPEATS);

    // With the Inspector in front, each tool is in sight once.
    editor.click("Inspector", AccessibilityRole.Tab);
    checkSketchTools(editor, at);
    suite.checkUsable(editor, UsabilitySuite.SKETCH_TOOLS.concat(["Apply", "Cancel"]), at);
    suite.step("sketch" + at);

    editor.clickNode(editor.sketchTool("Rectangle"));
    editor.clickSketch(25.0, -25.0);
    UsabilitySuite.check(editor.activeSketchTool() == "rectangle", "the 3D view names the chosen tool" + at);
    UsabilitySuite.check(editor.sketchHints().contains("click the opposite corner"),
      "the tool asks for its next click" + at + ", got " + editor.sketchHints().join(" | "));
    suite.step("rectangle started" + at);
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(editor.sketching() && !editor.sketchHints().contains("click the opposite corner"),
      "Escape drops the started rectangle and keeps the sketch" + at);
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(editor.sketching() && editor.activeSketchTool() == "select",
      "a second Escape drops the tool" + at);

    editor.click("Cancel", AccessibilityRole.Button);
    UsabilitySuite.check(!editor.sketching(), "Cancel leaves the sketch" + at);
    checkUnchanged(editor, original, "Cancel", at);
    suite.step("sketch cancelled" + at);
  }

  /** The strip offers the everyday tools and nothing else, each of them ready. */
  static function checkSketchTools(editor:UiDriver, at:String):Void {
    final tools = editor.sketchTools();
    UsabilitySuite.check(tools.join("|") == UsabilitySuite.SKETCH_TOOLS.join("|"),
      "the 3D view offers the everyday tools" + at + ", got "
      + tools.join(" | "));
    for (name in UsabilitySuite.SKETCH_TOOLS) {
      UsabilitySuite.check(UiDriver.isEnabled(editor.sketchTool(name)),
        '"$name" is usable' + at);
    }
  }

  /** Escape leaves the form without a trace of what was typed; Enter applies it as one undo step. */
  function editFeatureByKeyboard(editor:UiDriver, original:String, at:String):Void {
    final depth = "Depth (mm)";
    editor.openFeatureForm("Body");
    UsabilitySuite.check(editor.fieldValue(depth) == "12 mm", "the form shows the authored depth" + at + ", got "
      + editor.fieldValue(depth));
    suite.step("feature form" + at);
    editor.replaceText(depth, "20 mm");
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(!editor.editsFeature("Body"), "Escape closes the form" + at);
    checkUnchanged(editor, original, "Escape", at);

    editor.openFeatureForm("Body");
    UsabilitySuite.check(editor.fieldValue(depth) == "12 mm", "the form does not keep what Escape dropped" + at);
    editor.replaceText(depth, "15 mm");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(!editor.editsFeature("Body"), "Enter closes the form" + at);
    UsabilitySuite.check(editor.partSource() == original.replace("amount = 12mm", "amount = 15mm"),
      "Enter changes only the depth in the source" + at);
    UsabilitySuite.check(editor.showsUnsaved(), "the applied depth is an edit" + at);
    suite.step("feature applied" + at);
    editor.click("Undo", AccessibilityRole.Button);
    checkUnchanged(editor, original, "one Undo", at);
  }

  /** The part is as it was opened, with nothing to undo. */
  static function checkUnchanged(editor:UiDriver, original:String, action:String, at:String):Void {
    UsabilitySuite.check(editor.partSource() == original && !editor.showsUnsaved()
      && !editor.enabled("Undo", AccessibilityRole.Button), action + " leaves the part as it was" + at);
  }

  /** Checks the BIM empty-state prompt on a scene document and looks at the telemetry panel. */
  function bimAndTelemetryBasicsImpl():Void {
    final editor = suite.launch(null, true);
    editor.click("Machine", AccessibilityRole.Tab);
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      editor.click("BIM", AccessibilityRole.Tab);
      UsabilitySuite.check(editor.visible("Open or create an .hxon building on the Start page to inspect its BIM hierarchy."),
        "BIM panel points scene documents to .hxon buildings" + at);
      suite.step("bim panel" + at);
      if (!editor.visible("Telemetry", AccessibilityRole.Tab)) UsabilitySuite.fromMore(editor, "Telemetry");
      else editor.click("Telemetry", AccessibilityRole.Tab);
      UsabilitySuite.check(editor.visible("Frame telemetry", AccessibilityRole.Group), "Telemetry shows its plot" + at);
      UsabilitySuite.check(editor.visible("Demo frame time · GPU submission", AccessibilityRole.Text),
        "Telemetry says what it plots" + at);
      suite.step("telemetry" + at);
      if (!editor.visible("Console", AccessibilityRole.Tab)) UsabilitySuite.fromMore(editor, "Console");
      else editor.click("Console", AccessibilityRole.Tab);
    }
  }

  /**
   * A first building, as someone new to BIM makes it: start one without saving, place a room, follow its warning to a
   * door, copy the level for a second floor, and get a drawing set. Every step is audited at both window sizes.
   */
  function bimBeginnerWorkflowImpl():Void {
    final editor = suite.launch(UiHostContext.detached(suite.fonts, suite.events));
    suite.startEmptyBuilding(editor);
    compareToolSets(editor);
    suite.placeWarnedRoom(editor);
    addSecondLevel(editor);
    makeDrawingSet(editor);
  }

  /** All tools adds the advanced ones, and Simple takes them away again, on every ribbon tab. */
  function compareToolSets(editor:UiDriver):Void {
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
        UsabilitySuite.checkSimpleTools(editor, false, at);
        // The ribbon is on Model, and clicking the tab in front would collapse it.
        for (tab in ["Structure", "Modify", "Views", "Model"]) {
          final cue = switch tab {
            case "Structure": "Switch to All tools and open the Structure ribbon tab to reveal advanced framing commands.";
            case "Modify": "Inspect the Modify tab, which is included when all tools are enabled.";
            case "Views": "Open the Views tab to browse floor plans, sections, and drawing sheets.";
            default: "Return to the Model tab with the full set of modeling tools shown.";
          };
          suite.narrate(cue);
          editor.click('Show $tab tools', AccessibilityRole.Button);
          suite.step("all tools " + tab + at);
        }
        editor.click(UsabilitySuite.TOOL_SET, AccessibilityRole.Button);
        UsabilitySuite.checkSimpleTools(editor, true, at);
        for (tab in ["Structure", "Views", "Model"]) {
          final cue = switch tab {
            case "Structure": "Switch back to Simple tools and verify the Structure tab keeps only core controls.";
            case "Views": "Check the Views tab in simple mode to confirm sheet tools stay accessible.";
            default: "Return to the Model tab in simple mode, hiding Modify for a focused beginner layout.";
          };
          suite.narrate(cue);
          editor.click('Show $tab tools', AccessibilityRole.Button);
          suite.step("simple tools " + tab + at);
        }
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));
  }

  /** A stair offers the level it lacks. The copy is first shown over an underlay of the level below. */
  function addSecondLevel(editor:UiDriver):Void {
    suite.narrate("Pick the Stair tool from Structure to see it prompt for an upper level.");
    editor.click("Show Structure tools", AccessibilityRole.Button);
    editor.click(UsabilitySuite.startingWith(editor, "Place a stair"), AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible("Stairs need a level above this one.", AccessibilityRole.Text),
      "Stair says what it needs");
    suite.stepAtEverySize("stair without a level");
    suite.narrate("Duplicate the ground level upward so the stair has a second floor to reach.");
    editor.click("Duplicate level above", AccessibilityRole.Button);
    UsabilitySuite.check(!editor.visible("Duplicate level above"), "the stair has its level");
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level").startsWith("Ground"),
      "the stair still starts on the ground level");
    UsabilitySuite.checkWarnings(editor, "2 warnings");
    suite.stepAtEverySize("stair with a level");

    suite.narrate("Switch the active level to Level 2 to inspect the copied upper floor plan.");
    editor.click("Show Model tools", AccessibilityRole.Button);
    editor.click(UsabilitySuite.startingWith(editor, "Select and edit elements"), AccessibilityRole.Button);
    editor.clickNode(editor.reveal("Active level", AccessibilityRole.ComboBox));
    final levels = [for (label in editor.labels()) if (label.startsWith("Level 2 · ")) label];
    UsabilitySuite.check(levels.length == 1, "the level list offers the copy once, got " + levels.join(" | "));
    editor.click(levels[0]);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Active level") == levels[0],
      "the plan shows the copied level");
    suite.stepAtEverySize("second level");

    suite.narrate("Open plan display options to confirm Ground is selected automatically as the underlay reference.");
    editor.click("Plan display options", AccessibilityRole.Button);
    UsabilitySuite.check(UsabilitySuite.comboValue(editor, "Reference level") == "Ground",
      "the level below is the underlay by itself");
    suite.stepAtEverySize("underlay");
    editor.click("Plan display options", AccessibilityRole.Button);
    UsabilitySuite.check(editor.find("Reference level") == null, "a second click closes the display options");

    suite.narrate("Open Building Checks to verify each bedroom warning is scoped to its own level.");
    editor.click(UsabilitySuite.startingWith(editor, UsabilitySuite.CHECKS), AccessibilityRole.Button);
    for (level in ["Ground", "Level 2"]) {
      UsabilitySuite.check(editor.visible("Add door to Bedroom on " + level, AccessibilityRole.Button),
        'the list tells the bedroom on "$level" from the other');
    }
    suite.stepAtEverySize("checks of two levels");
    editor.pressKey(UiKey.Escape);
    UsabilitySuite.check(!editor.visible("BUILDING CHECKS"), "Escape closes the list");
  }

  /** An empty sheet offers a drawing set, which takes its place with the plans on one sheet and the rest on another. */
  function makeDrawingSet(editor:UiDriver):Void {
    suite.narrate("Switch to Views and open drawing sheets; the project starts with no sheets yet.");
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("View or edit drawing sheets", AccessibilityRole.Button);
    suite.stepAtEverySize("no sheets");
    suite.narrate("Create a new drawing sheet to see the empty-sheet prompt offering a starter drawing set.");
    editor.click("New drawing sheet", AccessibilityRole.Button);
    for (i in 0...UsabilitySuite.PART_WINDOWS.length) {
      final size = UsabilitySuite.PART_WINDOWS[i];
      final runSweep = () -> {
        final at = UsabilitySuite.resizePart(editor, size);
        UsabilitySuite.check(editor.visible("This sheet is empty", AccessibilityRole.Text),
          "an empty sheet says so" + at);
        suite.checkUsable(editor, ["Place active plan", "Create drawing set"], at);
        suite.step("empty sheet" + at);
      };
      if (i == 0) runSweep() else suite.withVideoPaused(runSweep);
    }
    suite.withVideoPaused(() -> UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]));

    suite.narrate("Generate the full drawing set to populate sheet A101 with the floor plans.");
    editor.click("Create drawing set", AccessibilityRole.Button);
    UsabilitySuite.checkSheet(editor, "A101", "Floor plans");
    suite.stepAtEverySize("floor plans sheet");
    suite.narrate("Switch to sheet A201 to review the automatically generated elevations and section.");
    UsabilitySuite.choose(editor, "Drawing sheet", "A201");
    UsabilitySuite.checkSheet(editor, "A201", "Elevations & section");
    suite.stepAtEverySize("elevations sheet");
    suite.narrate("Return to the Plan document view to continue editing the building model.");
    UsabilitySuite.choose(editor, "Document view", "Plan");
    UsabilitySuite.check(editor.visible("2D floor plan", AccessibilityRole.Image), "Plan leads back to the building");
    suite.step("back to the plan");
  }
}
