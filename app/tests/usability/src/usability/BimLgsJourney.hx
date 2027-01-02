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
  static inline final EXAMPLES = "aec/framing/examples/";
  /** Steel walls between a steel floor and steel roof cassettes. */
  static inline final FRAMED = "roof-to-foundation.hxon";
  /** Five unframed walls and a framed one, with a system for each kind of wall. */
  static inline final UNFRAMED = "automatic-walls.hxon";

  static inline final TOGGLE = "Toggle framing controls";
  static inline final HEADER = "LGS workbench";
  static inline final WALL = "Wall";
  static inline final MEMBER = "Wall member";
  static inline final VISIBILITY = "3D visibility";
  static inline final FASTENERS = "Locate fastener";
  static inline final MATES = "Connected members";
  static inline final SYSTEM = "Wall framing system";
  static inline final PREVIEW = "Preview framing";
  static inline final STARTERS = "Add interior and exterior systems";
  static final VIEWS = ["Architecture", "Steel", "Combined", "Isolate"];

  final bim:BimPlanDriver;

  function new(final suite:UsabilitySuite, final editor:UiDriver) {
    bim = BimPlanDriver(suite, editor);
  }

  public static function run(suite:UsabilitySuite):Void {
    final framed = BimLgsJourney(suite, BimPlanDriver.openExample(suite, EXAMPLES + FRAMED));
    framed.turnOn();
    framed.inspectWall();
    framed.switchViews();
    framed.followFastener();
    framed.addSystems();
    framed.readSchedules();
    framed.turnOff();
    suite.closeEditor();
    final unframed = BimLgsJourney(suite, BimPlanDriver.openExample(suite, EXAMPLES + UNFRAMED));
    unframed.turnOn(false);
    unframed.frameBuilding();
  }

  /** The LGS tab turns the framing controls on, and the Inspector's own button agrees. */
  function turnOn(framed:Bool = true):Void {
    suite.narrate(framed
      ? "Open the LGS ribbon tab on the framed building to review steel framing tools and view modes."
      : "Open the unframed building example and show the LGS ribbon tab to begin auto-framing.");
    bim.showTools("LGS");
    final tools = [TOGGLE, "Include this wall in the batch", "Apply the current stud profile and spacing"]
      .concat([for (name in VIEWS) viewTool(name)]);
    bim.eachSize("LGS tools", at -> suite.checkUsable(editor, tools, at));
    UsabilitySuite.check(!editor.isOn(HEADER, AccessibilityRole.Button), "a building opens without framing controls");

    suite.narrate(framed
      ? "Toggle framing controls on to enable 3D visibility modes, wall picking, and stud profile options."
      : "Turn on framing controls so we can configure and preview automatic wall framing rules.");
    editor.click(TOGGLE, AccessibilityRole.Button);
    UsabilitySuite.check(editor.isOn(TOGGLE, AccessibilityRole.Button) && editor.isOn(HEADER, AccessibilityRole.Button),
      "the ribbon and the Inspector agree that LGS is on");
    bim.eachSize("framing controls", at -> {
      for (menu in [VISIBILITY, WALL, "Stud profile for new framing", "Stud spacing for new framing in mm"])
        bim.checkReached(menu, AccessibilityRole.ComboBox, at);
      checkProperties(at);
    });
  }

  /** Choosing a wall from the list shows its framing properties under the controls. */
  function inspectWall():Void {
    suite.narrate("Pick the Ground South support wall to inspect its stud profile, track profile, and spacing.");
    bim.pick(WALL, "Ground / South support");
    UsabilitySuite.check(bim.choice(MEMBER) == "Wall properties",
      "the wall itself is selected, got " + bim.choice(MEMBER));
    bim.eachSize("framed wall", at -> {
      checkProperties(at);
      for (name in ["Stud profile", "Track profile"]) bim.checkReached(name, AccessibilityRole.ComboBox, at);
      bim.checkReached("Spacing (mm)", AccessibilityRole.TextField, at);
      bim.checkReached("New system name", AccessibilityRole.TextField, at);
    });
  }

  /** Each view on the ribbon is the one the Inspector's menu shows. */
  function switchViews():Void {
    final cues = [
      "Architecture" => "Switch the 3D viewport to Architecture view to focus on the building envelope.",
      "Steel" => "Switch to Steel view to reveal the light-gauge steel framing members inside each wall.",
      "Isolate" => "Isolate the selected framed wall in 3D to examine its studs and tracks closely.",
      "Combined" => "Show the Combined view so architectural layers and steel framing appear together."
    ];
    for (name in ["Architecture", "Steel", "Isolate", "Combined"]) {
      suite.narrate(cues.get(name) ?? 'Switch the 3D visibility mode to $name view.');
      editor.click(viewTool(name), AccessibilityRole.Button);
      UsabilitySuite.check(editor.isOn(viewTool(name), AccessibilityRole.Button) && bim.choice(VISIBILITY) == name,
        'the 3D view is "$name", got ' + bim.choice(VISIBILITY));
      suite.stepAtEverySize(name + " view");
    }
  }

  /** A stud leads to a fastener, the fastener to the members it joins, and either back to the wall. */
  function followFastener():Void {
    suite.narrate("Select the first stud from the wall member list to check its cut length and mark.");
    final studs = options(MEMBER).filter(name -> name.endsWith(" / Stud"));
    UsabilitySuite.check(studs.length > 0, "the wall lists its studs");
    bim.pick(MEMBER, studs[0]);
    UsabilitySuite.check(bim.choice(MEMBER) == studs[0], "the stud is selected, got " + bim.choice(MEMBER));
    bim.eachSize("stud", at -> {
      for (name in ["Cut length", "Member mark"]) bim.checkReached(name, AccessibilityRole.TextField, at);
      UsabilitySuite.check(editor.fieldValue("Cut length").endsWith(" mm"), "the stud has a cut length" + at);
      UsabilitySuite.check(studs[0] == editor.fieldValue("Member mark") + " / Stud", "its mark is the listed one" + at);
      for (side in ["start", "end"])
        bim.checkReached('Move stud 25 mm toward the wall $side', AccessibilityRole.Button, at);
    });

    // The first option is the number of connections, not one of them.
    suite.narrate("Jump from the stud to one of its rivets to inspect diameter, grip, and joined members.");
    final fasteners = options(FASTENERS);
    UsabilitySuite.check(fasteners.length > 1, "the stud lists its fasteners, got " + fasteners.join(" | "));
    bim.pick(FASTENERS, fasteners[1]);
    UsabilitySuite.check(bim.choice(MEMBER).endsWith("rivet"),
      "the fastener is what is selected, got " + bim.choice(MEMBER));
    bim.eachSize("fastener", at -> {
      for (name in ["Diameter", "Grip"]) bim.checkReached(name, AccessibilityRole.TextField, at);
      bim.checkReached(MATES, AccessibilityRole.ComboBox, at);
    });

    suite.narrate("Follow the fastener to a connected member, then navigate back up to the wall properties.");
    final mates = options(MATES).slice(1);
    UsabilitySuite.check(mates.length > 1, "a fastener joins two members at least, got " + mates.join(" | "));
    final mate = mates.find(name -> name.startsWith("a2/"));
    if (mate == null) throw "The fastener joins no member of its wall: " + mates.join(" | ");
    bim.pick(MATES, mate);
    UsabilitySuite.check("a2/" + editor.fieldValue("Member ID") == mate, "the connected member is selected");
    suite.stepAtEverySize("connected member");

    bim.pick(FASTENERS, options(FASTENERS)[1]);
    bim.pick(MEMBER, "Wall properties");
    UsabilitySuite.check(bim.choice(MEMBER) == "Wall properties"
      && editor.find("Grip", AccessibilityRole.TextField) == null,
      "a fastener leads back to its wall");
  }

  /** A building without wall systems offers a pair, which one Undo removes. */
  function addSystems():Void {
    suite.narrate("Add the starter interior and exterior wall framing systems to unlock Auto frame.");
    bim.checkReached(STARTERS, AccessibilityRole.Button, " without systems");
    editor.click(STARTERS, AccessibilityRole.Button);
    bim.checkReached(SYSTEM, AccessibilityRole.ComboBox, " with systems");
    UsabilitySuite.check(editor.showsUnsaved(), "the added systems are an edit");
    bim.eachSize("wall systems", at -> {
      bim.checkReached(SYSTEM, AccessibilityRole.ComboBox, at);
      bim.checkReached("Auto frame", AccessibilityRole.Button, at);
    });
    suite.qaCheck(() -> {
      editor.pressKey(UiKey.Z, UiModifier.Control);
      bim.checkReached(STARTERS, AccessibilityRole.Button, " after Undo");
    });
  }

  /** The framed building's quantities open in place of the plan, and lead back to it. */
  function readSchedules():Void {
    suite.narrate("Open schedules and quantities from the Views tab to review the framed building takeoff.");
    bim.showTools("Views");
    editor.click("Inspect schedules and quantities", AccessibilityRole.Button);
    bim.eachSize("quantities", at -> {
      bim.checkReached("Schedule", AccessibilityRole.ComboBox, at);
      bim.checkReached("Back to plan", AccessibilityRole.Button, at);
    });
    editor.click("Back to plan", AccessibilityRole.Button);
    UsabilitySuite.check(editor.visible(BimPlanDriver.PLAN, AccessibilityRole.Image),
      "the schedules lead back to the plan");
  }

  /** The Inspector's button puts the framing controls away. */
  function turnOff():Void {
    suite.narrate("Switch off the LGS workbench in the Inspector to tuck the framing controls away.");
    editor.click(HEADER, AccessibilityRole.Button);
    UsabilitySuite.check(!editor.isOn(HEADER, AccessibilityRole.Button)
      && editor.find(VISIBILITY, AccessibilityRole.ComboBox) == null, "LGS is off and its controls are gone");
    suite.stepAtEverySize("LGS off");
  }

  /** Auto frame proposes a system for every wall, says what it would cut, and changes the building only on Apply. */
  function frameBuilding():Void {
    suite.narrate("Open Auto frame and assign exterior, interior, and bearing steel systems across all walls.");
    bim.checkReached("Auto frame", AccessibilityRole.Button, " with systems");
    editor.click("Auto frame", AccessibilityRole.Button);
    bim.pick("Exterior system", "Exterior 153 #c2");
    bim.pick("Interior system", "Interior 90 #c1");
    bim.pick("Bearing system", "Bearing 150 #c3");
    editor.clickNode(editor.reveal("Skip existing steel", AccessibilityRole.Button));
    bim.checkReached("Include existing steel", AccessibilityRole.Button, " once clicked");
    bim.eachSize("framing rules", at -> {
      bim.checkReached("Upper floors", AccessibilityRole.Text, at);
      bim.checkReached(PREVIEW, AccessibilityRole.Button, at);
    });

    suite.narrate("Preview the framing plan to review member counts, junction clashes, and connection audits before applying.");
    final apply = "Apply 6 walls";
    editor.clickNode(editor.reveal(PREVIEW, AccessibilityRole.Button));
    UsabilitySuite.check(!editor.showsUnsaved(), "a preview changes nothing");
    bim.eachSize("framing preview", at -> {
      bim.checkReached(apply, AccessibilityRole.Button, at);
      for (menu in [
        "Affected walls and member counts",
        "Wall junction clashes and automatic fixes",
        "Building connection audit"
      ]) {
        bim.checkReached(menu, AccessibilityRole.ComboBox, at);
      }
      checkProperties(at);
    });

    suite.narrate("Apply the previewed framing across all six walls to finish framing the building.");
    editor.clickNode(editor.reveal(apply, AccessibilityRole.Button));
    UsabilitySuite.check(editor.showsUnsaved(), "Apply frames the walls");
    UsabilitySuite.check(editor.find(PREVIEW, AccessibilityRole.Button) == null, "Apply closes the preview");
    suite.stepAtEverySize("framed building");
  }

  static function viewTool(view:String):String return view + " in the 3D viewport";

  /** The framing controls leave the selected element's properties a place. */
  function checkProperties(at:String):Void
    UsabilitySuite.check(editor.visible("HXON properties", AccessibilityRole.ScrollArea),
      "the properties stay in sight" + at);

  /** What the list named `list` offers; it is closed again. */
  function options(list:String):Array<String> {
    editor.clickNode(editor.reveal(list, AccessibilityRole.ComboBox));
    final result = editor.labels(AccessibilityRole.ListItem);
    editor.pressKey(UiKey.Escape);
    return result;
  }
}
