package usability;

import app.core.ui.AppSettings;
import haxeon.ui.Color;
import haxeon.ui.core.RenderNode;
import haxeon.ui.core.RenderNode.LayoutVisualKind;
import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.host.UiHostContext;
import haxeon.ui.properties.PropertyValue;
import haxeon.ui.semantics.Semantics.AccessibilityRole;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyActuator;
import materia.assembly.AssemblyDefinition.AssemblyVector;
import materia.assembly.AssemblyFrames;
import materia.machine.assembly.AssemblyPreview;
import materia.machine.assembly.MachineAssembly;
import materia.machine.extrusion.ExtrusionFrameBuilder;
import materia.machine.tooling.ToolingBlock;
import materia.project.SceneArtifact;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.toolpath.printing.PrintingArtifact;
import materia.toolpath.printing.ScenePrinting.SceneArtifactPrinting;

/**
 * The machine side of the editor in both themes and down to narrow docks: a print replayed as geometry and scrubbed, the
 * print's G-code beside a printer that is not connected, a CNC job slowed and held, and an extrusion frame designed,
 * created and cut from stock.
 */
@:access(usability.UsabilitySuite) @:access(usability.UiDriver) @:access(app.EditorApp)
class PrintingCncExtrusionJourney {
  /** The window sizes every screen is audited at. */
  static final WINDOWS = [[1600.0, 1000.0], [1024.0, 768.0], [900.0, 720.0]];
  static inline final TIME = "Geometry time (seconds)";
  static inline final ASSUME = "Assume input satisfied now (0 s wait)";
  static inline final BARS = "Available bar lengths (mm, comma separated)";
  static inline final KERF = "Saw kerf (mm)";
  static inline final OFFCUTS = "Offcuts: profile:length:quantity; …";
  static inline final WIDTH = "Outside width in mm";
  /** The least contrast of text with what is behind it, as WCAG AA asks for text of the editor's sizes. */
  static inline final READABLE = 4.5;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {}

  public static function run(suite:UsabilitySuite):Void {
    final refusing = PrintingCncExtrusionJourney(suite, launchPrinter(suite, true));
    refusing.lookThroughAxes();
    refusing.refusePreview();

    suite.closeEditor();
    final printing = PrintingCncExtrusionJourney(suite, launchPrinter(suite));
    printing.openPreview();
    printing.lookAroundPreview();
    printing.finishPreview();
    printing.scrubPreview();
    printing.closePreview();

    suite.closeEditor();
    final milling = PrintingCncExtrusionJourney(suite, suite.launchMachine());
    milling.refusePosition();
    milling.slowAndHold();
    milling.stopJob();

    suite.closeEditor();
    final designing = PrintingCncExtrusionJourney(suite,
      suite.launch(UiHostContext.detached(suite.fonts, suite.events)));
    designing.filterParts();
    designing.lookUpProduct();
    designing.planNothing();
    designing.designFrame();
    designing.mountNut();

    suite.closeEditor();
    final framing = PrintingCncExtrusionJourney(suite, launchFrame(suite));
    framing.planStock();
    framing.resizeFrame();
  }

  static function launchPrinter(suite:UsabilitySuite, spool:Bool = false):UiDriver {
    final folder = suite.newFolder();
    final path = folder + "/printer.mtrg";
    PrinterFixture.write(path, spool);
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the printer to open", _ -> editor.visible("MACHINE CONTROL", AccessibilityRole.Text));
    return editor;
  }

  /** The frame Create new frame project would save, since its file dialog has no window here. */
  static function launchFrame(suite:UsabilitySuite):UiDriver {
    final folder = suite.newFolder();
    final path = folder + "/frame.mtrg";
    std.fs.Files.write(path, SceneArtifact.encode(ExtrusionFrameBuilder("I5-1x1", 400, 300, 300).artifact()))
      .unwrap();
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the frame to open", _ -> editor.visible("Hierarchy", AccessibilityRole.Tab)
      && editor.hierarchyRows().length > 1);
    return editor;
  }

  // Printing

  /** Two of the printer's axes turn, and each has its own controls. */
  function lookThroughAxes():Void {
    editor.click("Machine", AccessibilityRole.Tab);
    for (axis in ["E rotation", "Spool rotation"]) {
      suite.narrate('Inspect the $axis control field and its dedicated Apply button in the Machine panel.');
      _ = editor.reveal(axis + " (deg)", AccessibilityRole.TextField);
      UsabilitySuite.check(editor.find("Apply " + axis, AccessibilityRole.Button) != null, '$axis has its own Apply');
      everywhere(axis);
    }
  }

  /** A machine the geometry preview cannot follow is not offered one, and the panel names the axis in the way. */
  function refusePreview():Void {
    suite.narrate("In Simulate mode, confirm Kinematic preview explains why the undriven spool axis blocks it.");
    openLevels();
    checkOffered("Kinematic", false, "a level that would be refused cannot be chosen");
    checkOffered("Preview Ideal", true, "Preview falls back to a level the machine supports");
    _ = editor.reveal('Kinematic is unavailable: the print job does not drive "Spool rotation"',
      AccessibilityRole.Text);
    everywhere("kinematic unavailable");
    press("Ideal");
    checkOffered("Preview Ideal", true, "the other levels stay available");
  }

  function openLevels():Void {
    editor.click(UsabilitySuite.named(editor, ["Simulate", "Simulate mode"], ""), AccessibilityRole.Button);
    editor.click("Sensors", AccessibilityRole.Tab);
  }

  function choosePreview():Void {
    openLevels();
    press("Kinematic");
    UsabilitySuite.check(editor.isOn("Kinematic", AccessibilityRole.Button), "the chosen level is marked");
  }

  /** The preview runs up to where the program waits for the hotend, and says that it does. */
  function openPreview():Void {
    suite.narrate("Open a supported printer and select Kinematic preview in the Sensors tab.");
    choosePreview();
    everywhere("kinematic chosen");
    suite.narrate("Launch Kinematic preview so it runs forward and pauses waiting for the hotend temperature.");
    press("Preview Kinematic");
    editor.waitFor("the wait for the hotend", _ -> editor.shows("Geometry waits for heater.hotend.at_temperature"));
    UsabilitySuite.check(editor.find("Preview Kinematic") == null, "an open preview is not offered again");
    checkOffered("Continue preview", false, "the program cannot go on before the hotend is assumed hot");
    checkOffered(ASSUME, true, "the wait can be passed");
    everywhere("preview waiting");
  }

  /** While the preview is open, the CNC panel tells the real printer from it and the axes are locked. */
  function lookAroundPreview():Void {
    suite.narrate("Check the CNC tab to distinguish the disconnected real printer from the simulated print preview.");
    editor.click("CNC", AccessibilityRole.Tab);
    for (text in ["REAL PRINTER", "Printer: Not connected", "SIMULATED PRINT"])
      UsabilitySuite.check(editor.visible(text, AccessibilityRole.Text), 'the CNC panel says "$text"');
    for (order in ["Pause print", "Resume print", "Cancel print…"])
      checkOffered(order, false, "a printer that is not connected takes no orders");
    press("Connect");
    UsabilitySuite.check(editor.shows("Set the printer's address"),
      "connecting without an address says what is missing");
    everywhere("printer without an address");
    suite.narrate("Switch to Machine to verify axis controls stay locked while geometry preview is active.");
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.check(editor.shows("Axis controls are locked during a geometry preview."),
      "the Machine panel says why its axes are locked");
    everywhere("axes locked");
    editor.click("Sensors", AccessibilityRole.Tab);
  }

  function finishPreview():Void {
    suite.narrate("Assume the hotend reached temperature so the geometry preview completes the entire print path.");
    press(ASSUME);
    editor.waitFor("the print to finish", _ -> editor.shows("Geometry preview complete"));
    checkOffered(ASSUME, false, "nothing is left to assume");
    everywhere("preview complete");
  }

  /** The slider goes back in the print, and the transport plays on from there, steps and pauses. */
  function scrubPreview():Void {
    suite.narrate("Scrub the geometry time slider backward, step forward once, and test pausing during playback.");
    final slider = editor.reveal(TIME, AccessibilityRole.Slider).viewportBounds();
    editor.clock += UiDriver.CLICK_SPACING;
    editor.press({x: slider.x + Math.max(8.0, slider.width * 0.12), y: slider.y + slider.height * 0.5}, 0, 0.0);
    editor.settle();
    editor.waitFor("the scrubbed time", _ -> editor.shows("Geometry paused"));
    checkOffered("Continue preview", true, "a scrubbed preview plays on");
    final scrubbed = previewTime();
    editor.click(UsabilitySuite.named(editor, ["Step", "Simulation: Step"], ""), AccessibilityRole.Button);
    editor.waitFor("one step", _ -> previewTime() > scrubbed);
    everywhere("preview scrubbed");
    press("Continue preview");
    editor.waitFor("the preview to play", _ -> editor.find("Pause preview", AccessibilityRole.Button) != null);
    press("Pause preview");
    editor.waitFor("the pause", _ -> editor.find("Continue preview", AccessibilityRole.Button) != null);
    UsabilitySuite.check(!editor.shows("Geometry preview complete"), "Pause stops before the end");
  }

  /** The time the panel says the preview is at. */
  function previewTime():Float {
    final start = "Geometry time ";
    for (text in editor.labels(AccessibilityRole.Text)) {
      if (text.startsWith(start)) {
        final split = text.removePrefix(start).splitOnce(" s ·");
        if (split != null) return Float.parse(split.before).unwrap();
      }
    }
    throw "The panel shows no preview time";
  }

  function closePreview():Void {
    suite.narrate("Close the geometry preview to return to an idle session ready to preview again.");
    press("Close preview");
    editor.waitFor("the preview to close", _ -> editor.shows("Active: No active session"));
    UsabilitySuite.check(editor.find(TIME) == null, "a closed preview leaves no slider");
    checkOffered("Preview Kinematic", true, "the preview can be opened again");
    everywhere("preview closed");
  }

  // Machining

  function refusePosition():Void {
    suite.narrate("On the CNC mill, enter an out-of-range X target first, then apply a valid 60 mm position.");
    editor.click("Machine", AccessibilityRole.Tab);
    editor.replaceText("X target (mm)", "250");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(editor.shows("Position is outside the travel limits"), "a refused position says why");
    everywhere("refused position");
    editor.replaceText("X target (mm)", "60");
    editor.pressKey(UiKey.Enter);
    UsabilitySuite.check(!editor.shows("Position is outside"), "a good position clears the refusal");
    UsabilitySuite.checkAxis(editor, "X", 60.0, "a good position is taken");
  }

  /** The speed is lowered under a held feed, and the job goes on at it. */
  function slowAndHold():Void {
    suite.narrate("Start the CNC job, hold the feed on line five, and drop the speed override to five percent.");
    editor.click(UsabilitySuite.named(editor, ["Play", "Simulation: Play"], ""), AccessibilityRole.Button);
    editor.waitFor("the CNC tab", _ -> editor.find("CNC", AccessibilityRole.Tab) != null);
    editor.click("CNC", AccessibilityRole.Tab);
    editor.waitFor("the first pass", _ -> editor.shows("Running · line 5"));
    editor.click("Hold", AccessibilityRole.Button);
    editor.waitFor("the feed to hold", _ -> editor.shows("Held · line"));
    editor.click("Speed override", AccessibilityRole.Slider);
    editor.pressKey(UiKey.Home);
    editor.waitFor("the slowest feed", _ -> editor.shows("Speed override · 5%"));
    UsabilitySuite.check(editor.shows("Held · line"), "a new speed does not end the hold");
    everywhere("held and slowed");
    suite.narrate("Resume the held feed to confirm machining continues smoothly at the reduced speed override.");
    editor.click("Resume", AccessibilityRole.Button);
    editor.waitFor("the feed to resume", _ -> editor.shows("Running · line"));
    UsabilitySuite.check(editor.shows("speed 5%"), "the job goes on at the lowered speed");
  }

  function stopJob():Void {
    suite.narrate("Stop the simulation and return to Machine to confirm the design position stayed at 60 mm.");
    editor.click(UsabilitySuite.named(editor, ["Stop", "Simulation: Stop and return to Design"], ""),
      AccessibilityRole.Button);
    editor.waitFor("the simulation to stop", _ -> editor.shows("Design ·"));
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.checkAxis(editor, "X", 60.0, "the job leaves the design position alone");
  }

  // Extrusions

  function openLibrary():Void {
    // The Inspector of a part has a cut length too; Machine in front leaves the library's alone.
    editor.click("Machine", AccessibilityRole.Tab);
    UsabilitySuite.runFromPalette(editor, "Extrusion library");
  }

  function filterParts():Void {
    suite.narrate("Open the Extrusion library to browse and filter available structural profile parts.");
    openLibrary();
    everywhere("library");
    suite.narrate("Search for 20x40 profiles to narrow the catalog down to matching extrusion sizes.");
    editor.replaceText("Search parts…", "20x40");
    UsabilitySuite.check(editor.shows("6 parts") && editor.find("20 × 20 · I5", AccessibilityRole.Button) == null,
      "the search leaves only the parts it names");
    everywhere("parts searched");
    suite.qaCheck(() -> {
      for (typed in ["20 × 40", "20×40", "20 x 40", "20 X 40", "20*40"]) {
        press("Clear search");
        editor.replaceText("Search parts…", typed);
        UsabilitySuite.check(editor.shows("6 parts"), '"$typed" finds the parts that "20x40" does');
        UsabilitySuite.check(editor.fieldValue("Search parts…") == typed,
          'the search keeps "$typed" as it was typed');
      }
    });
    suite.narrate("Combine search with the Slot nuts filter to verify empty results, then clear both filters.");
    UsabilitySuite.choose(editor, "Part type", "Slot nuts");
    UsabilitySuite.check(editor.visible("No matching parts.", AccessibilityRole.Text),
      "filters without a match say so");
    everywhere("no parts match");
    press("Show all series and types");
    UsabilitySuite.check(editor.shows("6 parts"), "clearing the filters keeps the search");
    press("Clear search");
    UsabilitySuite.check(editor.shows("157 parts"), "an empty search shows every part");
  }

  function lookUpProduct():Void {
    suite.narrate("Open the Motedis product catalog to browse sourced extrusion hardware entries.");
    press("Motedis product catalog…");
    everywhere("products");
    suite.narrate("Search for a nonexistent product query to verify the catalog explains what you can search.");
    editor.replaceText("Search products…", "zzz");
    UsabilitySuite.check(editor.shows("0 products") && editor.shows("Search by name, SKU or article number."),
      "a search without a match says what can be searched");
    everywhere("no products match");
    suite.narrate("Search for SKU 3915 and open the matching product entry to inspect its details.");
    editor.replaceText("Search products…", "3915");
    press(UsabilitySuite.startingWith(editor, "3915 · "));
    UsabilitySuite.check(editor.shows("SKU: 3915"), "the product shows its number");
    everywhere("product");
    suite.narrate("Scroll down to reveal the STEP import action available for this catalog product.");
    _ = editor.reveal("Import STEP for this product…", AccessibilityRole.Button);
    everywhere("product files");
    press("Back to extrusion library");
  }

  /** Without profiles in the scene, the cutting plan says what to do instead of showing an empty one. */
  function planNothing():Void {
    suite.narrate("Open Cut list and BOM on an empty scene to confirm it explains there are no profiles.");
    press("Cut list & BOM…");
    UsabilitySuite.check(editor.shows("There are no profiles to cut."), "an empty plan says why");
    everywhere("nothing to cut");
    press("Back to library");
  }

  function designFrame():Void {
    suite.narrate("Open the rectangular frame builder to review the cut profiles and bracket counts.");
    press("Build rectangular frame…");
    UsabilitySuite.check(editor.shows("12 cut profiles · 16 brackets"), "the frame says what it is made of");
    everywhere("frame");
    suite.narrate("Shrink the frame width to 20 millimeters to verify impossible dimensions produce no frame.");
    editor.replaceText(WIDTH, "20");
    UsabilitySuite.check(!editor.shows("12 cut profiles"), "posts wider than the frame give no frame");
    everywhere("frame too small");
    press("Back to library");
  }

  /** A nut is mounted in the slot of the profile that was inserted before it. */
  function mountNut():Void {
    suite.narrate("Insert a profile, choose an M4 slot nut, and open the slot mounting controls.");
    press("20 × 20 · I5");
    press("Insert part");
    editor.replaceText("Search parts…", "nut");
    press("Nut M4 · I5");
    press("Mount to slot…");
    _ = editor.reveal("Confirm fixed slot mate", AccessibilityRole.Button);
    everywhere("mounting");
    suite.narrate("Enter 900 millimeters past the end of the bar to confirm invalid nut placement is refused.");
    editor.replaceText("Distance from profile start in mm", "900");
    editor.pressKey(UiKey.Enter);
    checkOffered("Confirm fixed slot mate", false, "a nut beyond the end of its profile is refused");
    everywhere("mounting refused");
    suite.narrate("Move the slot nut inside the bar to 40 mm, confirm the mate, and verify in Hierarchy.");
    editor.replaceText("Distance from profile start in mm", "40");
    editor.pressKey(UiKey.Enter);
    press("Confirm fixed slot mate");
    editor.click("Hierarchy", AccessibilityRole.Tab);
    UsabilitySuite.check(editor.hierarchyRows().any(row -> row.toLowerCase().contains("nut")),
      "the nut is in the scene");
    everywhere("nut mounted");
  }

  /** Offcuts are used before new bars, and entries that cannot be cut from say so. */
  function planStock():Void {
    suite.narrate("Open a finished frame project and review its cut list and total material length.");
    openLibrary();
    press("Cut list & BOM…");
    UsabilitySuite.check(editor.shows("12 cut profiles · 3680 mm total"), "the cut list counts the frame's profiles");
    everywhere("cut list");
    // No file dialog here, so the exports stay disabled and only the plan itself is checked.
    suite.narrate("Add reusable offcuts so the optimizer cuts from offcuts before purchasing new bars.");
    editor.replaceText(OFFCUTS, "I5-1x1:500:2");
    UsabilitySuite.check(editor.shows("Bar 1 · I5-1x1 · 500 mm offcut"), "the plan cuts from the offcuts first");
    everywhere("plan with offcuts");
    suite.narrate("Enter malformed offcuts, bar lengths, and kerf values to verify each validation message.");
    editor.replaceText(OFFCUTS, "oops");
    UsabilitySuite.check(editor.shows("profile:length:quantity, separated"), "a bad offcut says how to write one");
    everywhere("bad offcuts");
    editor.clickNode(editor.reveal(OFFCUTS, AccessibilityRole.TextField));
    editor.pressKey(UiKey.A, UiModifier.Control);
    editor.pressKey(UiKey.Delete);
    suite.narrate("Enter an invalid bar length and kerf width so both fields report targeted validation errors.");
    editor.replaceText(BARS, "6000, long");
    UsabilitySuite.check(editor.shows("Available bar lengths: enter positive lengths in mm")
      && !editor.shows("Saw kerf: enter"), "a bad bar length names its field alone");
    editor.replaceText(KERF, "wide");
    UsabilitySuite.check(editor.shows("Available bar lengths: enter positive lengths in mm")
      && editor.shows("Saw kerf: enter 0 or a positive width in mm"), "two bad fields are both named");
    everywhere("bad stock sizes");
    suite.narrate("Test bars too short for the cuts, then set 3000 mm stock bars to compute a valid plan.");
    editor.replaceText(KERF, "3");
    editor.replaceText(BARS, "100");
    UsabilitySuite.check(!editor.shows("Purchased: "), "bars shorter than the cuts give no plan");
    everywhere("bars too short");
    editor.replaceText(BARS, "3000");
    UsabilitySuite.check(editor.shows("× I5-1x1 · 3000 mm"), "longer bars give a plan again");
    press("Back to library");
  }

  function resizeFrame():Void {
    suite.narrate("Return to the frame builder to inspect the current dimensions of the open frame.");
    press("Build rectangular frame…");
    UsabilitySuite.check(editor.shows("Current: 400 × 300 × 300 mm"), "the open frame's size is shown");
    checkOffered("Apply to current frame", false, "an unchanged size has nothing to apply");
    everywhere("current frame");
    suite.narrate("Change the width to 500 millimeters and apply it to resize the open extrusion frame.");
    editor.replaceText(WIDTH, "500");
    press("Apply to current frame");
    UsabilitySuite.check(editor.shows("Current: 500 × 300 × 300 mm"), "Apply resizes the open frame");
    everywhere("frame resized");
    suite.qaCheck(() -> {
      editor.click("Undo", AccessibilityRole.Button);
      UsabilitySuite.check(editor.shows("Current: 400 × 300 × 300 mm"), "one Undo takes the new size back");
    });
  }

  /** Scrolls to the button and clicks it. */
  function press(button:String):Void editor.clickNode(editor.reveal(button, AccessibilityRole.Button));

  /** The button is there, and can be used or not. */
  function checkOffered(button:String, usable:Bool, message:String):Void
    UsabilitySuite.check(UsabilitySuite.isEnabledAfterReveal(editor, button) == usable, message);

  // Both themes

  /** Audits the screen at every window size in the dark and the light theme, and leaves it light at the first size. */
  function everywhere(name:String):Void {
    final recording = suite.isRecordingVideo();
    final activeScheme = editor.app.appearance.dark ? "dark" : "light";
    final schemes = activeScheme == "dark" ? ["dark", "light"] : ["light", "dark"];
    for (scheme in schemes) {
      final runScheme = () -> {
        editor.app.preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(scheme));
        for (i in 0...WINDOWS.length) {
          final size = WINDOWS[i];
          final stepFn = () -> {
            suite.step(name + ", " + scheme + UsabilitySuite.resizePart(editor, size));
            checkContrast(name + ", " + scheme);
          };
          if (scheme == activeScheme && i == 0) stepFn() else suite.withVideoPaused(stepFn);
        }
      };
      if (recording && scheme != activeScheme) suite.withVideoPaused(runScheme) else runScheme();
    }
    suite.withVideoPaused(() -> {
      editor.app.preferences.store.set(AppSettings.COLOR_SCHEME, PropertyValue.Enum(activeScheme));
      UsabilitySuite.resizePart(editor, WINDOWS[0]);
    });
  }

  /** Every enabled text on screen stands out from what is painted behind it. */
  function checkContrast(at:String):Void {
    editor.tree().walk(node -> {
      if (node.visualKind != LayoutVisualKind.Text || node.text == "" || !editor.onScreen(node)
        || !UiDriver.isEnabled(node)) {
        return;
      }
      final behind = backdrop(node);
      if (behind == null) return;
      final ratio = contrast(node.textColor, behind);
      suite.observe(ratio >= READABLE,
        '"${node.text}" has a contrast of only ${ratio.roundTo(1)} to 1 ($at)');
    });
  }

  /** The nearest opaque background `node` is on; null when only the window's own is behind it. */
  static function backdrop(node:RenderNode):Null<Color> {
    var current:Null<RenderNode> = node;
    while (current != null) {
      final background = current.style.background;
      if (background.alpha >= 1.0) return background;
      // A tint over something else is not measured.
      if (background.alpha > 0.0) return null;
      current = current.parent;
    }
    return null;
  }

  static function contrast(first:Color, second:Color):Float {
    final a = luminance(first);
    final b = luminance(second);
    return (Math.max(a, b) + 0.05) / (Math.min(a, b) + 0.05);
  }

  static function luminance(color:Color):Float {
    function linear(value:Float):Float
      return value <= 0.03928 ? value / 12.92 : Math.pow((value + 0.055) / 1.055, 2.4);
    return 0.2126 * linear(color.red) + 0.7152 * linear(color.green) + 0.0722 * linear(color.blue);
  }
}

/**
 * A printer of plain blocks with a short print, written as the prebuilt artifact a project's generator would leave, as
 * `MachineFixture` does for a mill. Lengths are millimetres; the job's own are metres.
 */
private class PrinterFixture {
  static inline final TRAVEL = 120.0;

  /**
   * Two short beads, slow enough to pause in, with a wait for the hotend between a travel and the first of them.
   */
  public static function program():String return [
    "G21",
    "G90",
    "M83",
    "G1 X30 Y30 Z0.6 F3000",
    "M109 S200",
    ";LAYER_CHANGE",
    ";Z:0.6",
    ";HEIGHT:0.2",
    ";TYPE:External perimeter",
    "G1 X50 Y30 E0.7 F400",
    "G1 X50 Y40 E0.35 F400",
    ""
  ].join("\n");

  /** With a `spool` the machine has an axis the print does not drive, which the geometry preview refuses. */
  public static function write(path:String, spool:Bool = false):Void {
    final machine = MachineAssembly();
    function block(id:String, width:Float, depth:Float, height:Float):Void
      machine.addComponent(id, ToolingBlock.fromBox({x: 0, y: 0, z: 0, width: width, depth: depth, height: height},
        "steel"));
    block("frame", 200, 200, 20);
    block("bed", 140, 140, 6);
    block("printed", 5, 5, 1);
    block("gantry", 200, 20, 20);
    block("carriage", 40, 20, 20);
    block("gear", 8, 8, 8);
    if (spool) block("spool", 40, 40, 20);
    machine.addMemberConnector("frame", "rail", AssemblyFrames.translation(0, 0, 160));
    machine.addMemberConnector("frame", "column", AssemblyFrames.translation(30, 30, 140));
    machine.addMemberConnector("frame", "holder", AssemblyFrames.translation(0, 180, 200));
    machine.addMemberConnector("bed", "surface", AssemblyFrames.translation(0, 0, 6));
    machine.addMemberConnector("gantry", "rail", AssemblyFrames.translation(0, 20, 0));
    machine.addMemberConnector("carriage", "top", AssemblyFrames.translation(10, 10, 24));
    machine.addMate("print-seat", "fixed", "bed", "surface", "printed", "mount");
    function slide(id:String, parent:String, connector:String, child:String, axis:AssemblyVector, at:Float):Void {
      machine.addMateOnAxis(id, "prismatic", parent, connector, child, "mount", {
        axis: axis,
        value: at,
        limits: {lower: 0, upper: TRAVEL, velocity: 200, effort: 500, acceleration: 2000}
      });
      machine.setJointJerkLimit(id, 100000, "test fixture");
    }
    slide("y", "frame", "rail", "gantry", AssemblyVector(0, 1, 0), 20);
    slide("x", "gantry", "rail", "carriage", AssemblyVector(1, 0, 0), 20);
    slide("z", "frame", "column", "bed", AssemblyVector(0, 0, -1), 5);
    function turn(id:String, parent:String, connector:String, child:String):Void {
      machine.addMateOnAxis(id, "revolute", parent, connector, child, "mount", {
        axis: AssemblyVector(0, 0, 1),
        value: 0,
        limits: {lower: null, upper: null, velocity: 50, effort: 50, acceleration: 2000}
      });
      machine.setJointJerkLimit(id, 200000, "test fixture");
    }
    turn("e", "carriage", "top", "gear");
    if (spool) turn("spool-turn", "frame", "holder", "spool");

    final preview = AssemblyPreview.scene(machine, "usability-printer");
    final assembly = preview.assemblyDefinition;
    if (assembly == null) throw "The printer has no assembly";
    // Steppers that drive the axes through a 40 mm belt pulley, and the gear directly.
    final actuators:Array<AssemblyActuator> = [for (joint in ["x", "y", "z", "e"]) {
      id: "motor-" + joint,
      joint: joint,
      maxEffort: 0.4,
      maxRate: 60.0,
      drive: "stepper",
      fullStepsPerRevolution: 200.0,
      microsteps: 16,
      maxStepRate: 500000.0,
      holdingTorque: 0.4,
      torqueSpeed: [0.0, 0.4, 60.0, 0.3],
      rotorInertia: 0.000005,
      gearRatio: joint == "e" ? 1.0 : 2 * Math.PI / 40,
      gearEfficiency: 1.0
    }];
    final printing:SceneArtifactPrinting = {
      source: program(),
      axes: ["x", "y", "z"],
      extruder: "e",
      filamentDiameter: 0.00175,
      gearRadius: 0.004,
      maxFlow: 1.5e-8,
      pressureAdvance: 0.0,
      pressureAdvanceWindow: 0.04,
      meltLag: 0.0,
      rampLength: 0.0005,
      heaters: [{
        name: "hotend",
        sensor: "hotend",
        slot: 0,
        mount: "carriage",
        target: "heater.hotend.target",
        feedsExtruder: true,
        r0Ohm: 100000.0,
        t0Celsius: 25.0,
        beta: 3950.0,
        pullupOhm: 4700.0,
        vRef: 3.3,
        kp: 0.05,
        ki: 0.002,
        kd: 0.0,
        maxDuty: 1.0,
        maxTemperature: 280.0,
        bandCelsius: 3.0,
        pidRangeCelsius: 10.0,
        gainWindowSeconds: 20.0,
        gainMinCelsius: 2.0,
        hysteresisCelsius: 15.0,
        hysteresisWindowSeconds: 10.0,
        heatCapacity: 12.0,
        power: 40.0,
        loss: 0.1,
        fanLoss: 0.05,
        ambient: 22.0
      }],
      controller: {stepTickHz: 40000},
      minExtrusionTemperature: 170.0,
      deposit: "printed"
    };
    final driven:AssemblyDefinition = {
      schemaVersion: assembly.schemaVersion,
      id: assembly.id,
      lengthUnit: assembly.lengthUnit,
      definitions: assembly.definitions,
      occurrences: assembly.occurrences,
      joints: assembly.joints,
      mates: assembly.mates,
      actuators: actuators
    };
    final scene:SceneArtifactData = {
      lengthUnit: preview.lengthUnit,
      metresPerUnit: preview.metresPerUnit,
      parts: preview.parts,
      assemblyDefinition: driven,
      assemblyState: preview.assemblyState,
      presentation: preview.presentation
    };
    std.fs.Files.write(path, SceneArtifact.encode(PrintingArtifact.attach(scene, printing))).unwrap();
  }
}
