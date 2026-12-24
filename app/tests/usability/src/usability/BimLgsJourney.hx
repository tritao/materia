package usability;

import haxeon.ui.core.UiEvent.UiModifier;
import haxeon.ui.core.UiKey;
import haxeon.ui.semantics.Semantics.AccessibilityRole;

/**
 * Light-gauge steel framing, as someone checking a framed building and then framing one meets it: the LGS tools and
 * views, a wall and one of its studs, the fastener that joins it to its track, the schedules, and an automatic layout
 * that is previewed before it is applied. Every step is audited at both window sizes.
 *
 * The exports are not here: they are offered only with the system's file dialogs, which this suite has no window for.
 */
@:access(usability.UsabilitySuite) class BimLgsJourney {
  static inline var EXAMPLES = "aec/framingkit/examples/";
  /** Steel walls between a steel floor and steel roof cassettes. */
  static inline var FRAMED = "roof-to-foundation.hxon";
  /** Five unframed walls and a framed one, with a system for each kind of wall. */
  static inline var UNFRAMED = "automatic-walls.hxon";

  static inline var PLAN = "2D floor plan";
  static inline var TOGGLE = "Toggle framing controls";
  static inline var HEADER = "LGS workbench";
  static inline var WALL = "Wall";
  static inline var MEMBER = "Wall member";
  static inline var VISIBILITY = "3D visibility";
  static inline var FASTENERS = "Locate fastener";
  static inline var MATES = "Connected members";
  static inline var SYSTEM = "Wall framing system";
  static inline var PREVIEW = "Preview framing";
  static inline var STARTERS = "Add interior and exterior systems";
  static final VIEWS = ["Architecture", "Steel", "Combined", "Isolate"];

  final suite:UsabilitySuite;
  final editor:UiDriver;

  function new(suite:UsabilitySuite, editor:UiDriver) {
    this.suite = suite;
    this.editor = editor;
  }

  public static function run(suite:UsabilitySuite):Void {
    final framed = open(suite, FRAMED);
    framed.turnOn();
    framed.inspectWall();
    framed.switchViews();
    framed.followFastener();
    framed.addSystems();
    framed.readSchedules();
    framed.turnOff();
    suite.closeEditor();
    final unframed = open(suite, UNFRAMED);
    unframed.turnOn();
    unframed.frameBuilding();
  }

  /** An editor showing a copy of the example `name`. */
  static function open(suite:UsabilitySuite, name:String):BimLgsJourney {
    final folder = suite.newFolder(), path = folder + "/" + name;
    std.fs.Files.writeText(path, UsabilitySuite.readRepository(EXAMPLES + name)).unwrap();
    final editor = suite.launchDocument(folder, path);
    editor.waitFor("the building to open", _ -> editor.visible(PLAN, AccessibilityRole.Image));
    return new BimLgsJourney(suite, editor);
  }

  /** The LGS tab turns the framing controls on, and the Inspector's own button agrees. */
  function turnOn():Void {
    editor.click("Show LGS tools", AccessibilityRole.Button);
    final tools = [TOGGLE, "Include this wall in the batch", "Apply the current stud profile and spacing"]
      .concat([for (name in VIEWS) viewTool(name)]);
    eachSize("LGS tools", at -> suite.checkUsable(editor, tools, at));
    UsabilitySuite.check(!editor.isOn(HEADER, AccessibilityRole.Button), "a building opens without framing controls");

    editor.click(TOGGLE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TOGGLE, AccessibilityRole.Button) && editor.isOn(HEADER, AccessibilityRole.Button),
      "the ribbon and the Inspector agree that LGS is on");
    eachSize("framing controls", at -> {
      for (menu in [VISIBILITY, WALL, "Stud profile for new framing", "Stud spacing for new framing in mm"])
        checkReached(menu, AccessibilityRole.ComboBox, at);
      checkProperties(at);
    });
  }

  /** Choosing a wall from the list shows its framing properties under the controls. */
  function inspectWall():Void {
    pick(WALL, "Ground / South support");
    UsabilitySuite.check(value(MEMBER) == "Wall properties", "the wall itself is selected, got " + value(MEMBER));
    eachSize("framed wall", at -> {
      checkProperties(at);
      for (name in ["Stud profile", "Track profile"]) checkReached(name, AccessibilityRole.ComboBox, at);
      checkReached("Spacing (mm)", AccessibilityRole.TextField, at);
      checkReached("New system name", AccessibilityRole.TextField, at);
    });
  }

  /** Each view on the ribbon is the one the Inspector's menu shows. */
  function switchViews():Void {
    for (name in ["Architecture", "Steel", "Isolate", "Combined"]) {
      editor.click(viewTool(name), AccessibilityRole.Button);
      UsabilitySuite.check(editor.isOn(viewTool(name), AccessibilityRole.Button) && value(VISIBILITY) == name,
        'the 3D view is "$name", got ' + value(VISIBILITY));
      suite.stepAtEverySize(name + " view");
    }
  }

  /** A stud leads to a fastener, the fastener to the members it joins, and either back to the wall. */
  function followFastener():Void {
    final studs = options(MEMBER).filter(name -> name.endsWith(" / Stud"));
    UsabilitySuite.check(studs.length > 0, "the wall lists its studs");
    pick(MEMBER, studs[0]);
    UsabilitySuite.check(value(MEMBER) == studs[0], "the stud is selected, got " + value(MEMBER));
    eachSize("stud", at -> {
      for (name in ["Cut length", "Member mark"]) checkReached(name, AccessibilityRole.TextField, at);
      UsabilitySuite.check(editor.fieldValue("Cut length").endsWith(" mm"), "the stud has a cut length" + at);
      UsabilitySuite.check(studs[0] == editor.fieldValue("Member mark") + " / Stud", "its mark is the listed one" + at);
      for (side in ["start", "end"])
        checkReached('Move stud 25 mm toward the wall $side', AccessibilityRole.Button, at);
    });

    // The first option is the number of connections, not one of them.
    final fasteners = options(FASTENERS);
    UsabilitySuite.check(fasteners.length > 1, "the stud lists its fasteners, got " + fasteners.join(" | "));
    pick(FASTENERS, fasteners[1]);
    UsabilitySuite.check(value(MEMBER).endsWith("rivet"), "the fastener is what is selected, got " + value(MEMBER));
    eachSize("fastener", at -> {
      for (name in ["Diameter", "Grip"]) checkReached(name, AccessibilityRole.TextField, at);
      checkReached(MATES, AccessibilityRole.ComboBox, at);
    });

    final mates = options(MATES).slice(1);
    UsabilitySuite.check(mates.length > 1, "a fastener joins two members at least, got " + mates.join(" | "));
    final mate = mates.find(name -> name.startsWith("a2/"));
    if (mate == null) throw "The fastener joins no member of its wall: " + mates.join(" | ");
    pick(MATES, mate);
    UsabilitySuite.check("a2/" + editor.fieldValue("Member ID") == mate, "the connected member is selected");
    suite.stepAtEverySize("connected member");

    pick(FASTENERS, options(FASTENERS)[1]);
    pick(MEMBER, "Wall properties");
    UsabilitySuite.check(value(MEMBER) == "Wall properties" && editor.find("Grip", AccessibilityRole.TextField) == null,
      "a fastener leads back to its wall");
  }

  /** A building without wall systems offers a pair, which one Undo removes. */
  function addSystems():Void {
    checkReached(STARTERS, AccessibilityRole.Button, " without systems");
    editor.click(STARTERS, AccessibilityRole.Button);
    checkReached(SYSTEM, AccessibilityRole.ComboBox, " with systems");
    UsabilitySuite.check(editor.showsUnsaved(), "the added systems are an edit");
    eachSize("wall systems", at -> {
      checkReached(SYSTEM, AccessibilityRole.ComboBox, at);
      checkReached("Auto frame", AccessibilityRole.Button, at);
    });
    editor.pressKey(UiKey.Z, UiModifier.Control);
    checkReached(STARTERS, AccessibilityRole.Button, " after Undo");
  }

  /** The framed building's quantities open in place of the plan, and lead back to it. */
  function readSchedules():Void {
    editor.click("Show Views tools", AccessibilityRole.Button);
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    eachSize("quantities", at -> {
      checkReached("Schedule", AccessibilityRole.ComboBox, at);
      checkReached("Back to plan", AccessibilityRole.Button, at);
    });
    editor.click("Back to plan", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(PLAN, AccessibilityRole.Image), "the schedules lead back to the plan");
  }

  /** The Inspector's button puts the framing controls away. */
  function turnOff():Void {
    editor.click(HEADER, AccessibilityRole.Button);
    UsabilitySuite.check(!editor.isOn(HEADER, AccessibilityRole.Button)
      && editor.find(VISIBILITY, AccessibilityRole.ComboBox) == null, "LGS is off and its controls are gone");
    suite.stepAtEverySize("LGS off");
  }

  /** Auto frame proposes a system for every wall, says what it would cut, and changes the building only on Apply. */
  function frameBuilding():Void {
    checkReached("Auto frame", AccessibilityRole.Button, " with systems");
    editor.click("Auto frame", AccessibilityRole.Button);
    pick("Exterior system", "Exterior 153 #c2");
    pick("Interior system", "Interior 90 #c1");
    pick("Bearing system", "Bearing 150 #c3");
    editor.clickNode(editor.reveal("Skip existing steel", AccessibilityRole.Button));
    checkReached("Include existing steel", AccessibilityRole.Button, " once clicked");
    eachSize("framing rules", at -> {
      checkReached("Upper floors", AccessibilityRole.Text, at);
      checkReached(PREVIEW, AccessibilityRole.Button, at);
    });

    final apply = "Apply 6 walls";
    editor.clickNode(editor.reveal(PREVIEW, AccessibilityRole.Button));
    UsabilitySuite.check(!editor.showsUnsaved(), "a preview changes nothing");
    eachSize("framing preview", at -> {
      checkReached(apply, AccessibilityRole.Button, at);
      for (menu in [
        "Affected walls and member counts",
        "Wall junction clashes and automatic fixes",
        "Building connection audit"
      ]) checkReached(menu, AccessibilityRole.ComboBox, at);
      checkProperties(at);
    });

    editor.clickNode(editor.reveal(apply, AccessibilityRole.Button));
    UsabilitySuite.check(editor.showsUnsaved(), "Apply frames the walls");
    UsabilitySuite.check(editor.find(PREVIEW, AccessibilityRole.Button) == null, "Apply closes the preview");
    suite.stepAtEverySize("framed building");
  }

  static function viewTool(view:String):String return view + " in the 3D viewport";

  /** Checks and audits the screen at each window size, and leaves the window at the first. */
  function eachSize(name:String, check:String->Void):Void {
    for (size in UsabilitySuite.PART_WINDOWS) {
      final at = UsabilitySuite.resizePart(editor, size);
      check(at);
      suite.step(name + at);
    }
    _ = UsabilitySuite.resizePart(editor, UsabilitySuite.PART_WINDOWS[0]);
  }

  /** The control is on screen, or its panel scrolls to it. */
  function checkReached(name:String, role:AccessibilityRole, at:String):Void
    UsabilitySuite.check(editor.onScreen(editor.reveal(name, role)), '"$name" can be reached' + at);

  /** The framing controls leave the selected element's properties a place. */
  function checkProperties(at:String):Void
    UsabilitySuite.check(editor.visible("HXON properties", AccessibilityRole.ScrollArea),
      "the properties stay in sight" + at);

  function value(list:String):String {
    _ = editor.reveal(list, AccessibilityRole.ComboBox);
    return UsabilitySuite.comboValue(editor, list);
  }

  /** What the list named `list` offers; it is closed again. */
  function options(list:String):Array<String> {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    final result = editor.labels(AccessibilityRole.ListItem);
    editor.pressKey(UiKey.Escape);
    return result;
  }

  /** Chooses from a list by its option alone: the same words may be on screen elsewhere. */
  function pick(list:String, option:String):Void {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    editor.clickNode(editor.reveal(option, AccessibilityRole.ListItem));
  }
}
