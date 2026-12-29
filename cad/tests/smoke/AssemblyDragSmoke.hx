import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyRecord.AssemblyFrame;
import materia.cad.modeling.AssemblyDrag;
import materia.cad.modeling.AssemblyState;

/** Dragging assembly frames the way the editor's IK gizmo does, in millimetres. */
class AssemblyDragSmoke {
  public static function main():Void {
    AssemblyCouplingSmoke.run();
    AssemblyLoopSmoke.run();
    run();
    println("Assembly drag, coupling and closure checks passed");
  }

  public static function run():Void {
    followsASlideInEitherUnit();
    dragsASerialArm();
    reportsWhyItCannotFollow();
    keepsALinkageClosed();
  }

  static function followsASlideInEitherUnit():Void {
    for (unit in ["mm", "m"]) {
      final scale = unit == "mm" ? 1000.0 : 1.0;
      final base = AssemblyLoopSmoke.definition("slide",
        [AssemblyLoopSmoke.bar("base", 0), AssemblyLoopSmoke.bar("carriage", 0)],
        [AssemblyLoopSmoke.joint({
          id: "slide",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "base",
          parentConnector: "a",
          child: "carriage",
          childConnector: "a",
          value: 0,
          lower: -scale,
          upper: scale,
          alongX: true
        })]);
      final definition:AssemblyDefinition = {
        schemaVersion: base.schemaVersion,
        id: base.id,
        lengthUnit: unit,
        definitions: base.definitions,
        occurrences: base.occurrences,
        joints: base.joints,
        couplings: base.couplings,
        assemblies: base.assemblies,
        exposedConnectors: base.exposedConnectors,
        mates: base.mates,
        actuators: base.actuators,
        encoders: base.encoders,
        elasticNetworks: base.elasticNetworks,
        sensors: base.sensors,
        switches: base.switches
      };
      final state = AssemblyState(definition);
      final drag = AssemblyDrag(state, "carriage", null, null, false);
      final result = drag.drag(at(0.001 * scale, 0, 0));
      check(result.status == Following, 'a 1 mm slide pull follows in one update in $unit (${result.message})');
      near(drag.grabbedPose().x / scale, 0.001, 1e-6, "slide motion has the same physical accuracy in either unit");
      final far = drag.drag(at(2 * scale, 0, 0));
      check(far.status == Limited, "unit-scaled damping still reports a slide limit");
      near(drag.grabbedPose().x / scale, 1, 1e-6, "the slide stops at its physical limit");
    }
  }

  /** Three links (400, 300, 200 mm) on vertical-axis hinges, with a tool connector at the tip. */
  static function planarArm(?limit:Float):AssemblyDefinition {
    final tip:AssemblyComponentDefinition = {
      id: "tip-link",
      connectors: [
        {name: "a", frame: AssemblyLoopSmoke.frame(0, 0, 0)},
        {name: "tool", frame: AssemblyLoopSmoke.frame(200, 0, 0)}
      ]
    };
    return AssemblyLoopSmoke.definition("planar-arm",
      [AssemblyLoopSmoke.bar("base", 0), AssemblyLoopSmoke.bar("upper", 400), AssemblyLoopSmoke.bar("fore", 300), tip],
      [
        AssemblyLoopSmoke.joint({
          id: "shoulder",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "base",
          parentConnector: "a",
          child: "upper",
          childConnector: "a",
          value: 0.3
        }),
        AssemblyLoopSmoke.joint({
          id: "elbow",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "upper",
          parentConnector: "b",
          child: "fore",
          childConnector: "a",
          value: 0.6,
          lower: limit == null ? null : -limit,
          upper: limit
        }),
        AssemblyLoopSmoke.joint({
          id: "wrist",
          type: AssemblyJointType.Revolute,
          role: AssemblyJointRole.Tree,
          parent: "fore",
          parentConnector: "b",
          child: "tip-link",
          childConnector: "a",
          value: -0.4
        })
      ]);
  }

  static function dragsASerialArm():Void {
    final state = AssemblyState(planarArm());
    final before = state.worldConnector("tip-link", "tool");
    final drag = AssemblyDrag(state, "tip-link", "tool", null, false);
    check(drag.movableJoints.join(",") == "shoulder,elbow,wrist",
      'the grabbed tip moves the joints above it (${drag.movableJoints})');
    // Drag the tool 60 mm along a straight line in 30 small steps, as a mouse would.
    var previous = [state.joint("shoulder"), state.joint("elbow"), state.joint("wrist")];
    var largestStep = 0.0;
    var firstPreview:Null<materia.assembly.AssemblyDefinition.AssemblyStateRecord> = null;
    var firstPreviewX = 0.0;
    var result:Null<materia.cad.modeling.AssemblyDrag.AssemblyDragResult> = null;
    for (step in 1...31) {
      final target = at(before.x - 2.0 * step, before.y + 1.0 * step, before.z);
      result = drag.drag(target);
      check(result.status == Following, 'every small step is followed (${result.message})');
      for (i in 0...3) largestStep = Math.max(largestStep, Math.abs(result.coordinates[i] - previous[i]));
      previous = result.coordinates;
      final record = drag.commit();
      final published = AssemblyState.fromModel(state.model, record);
      near(published.worldConnector("tip-link", "tool").x, target.x, 1e-3, "each preview publishes the current pose");
      near(state.worldConnector("tip-link", "tool").x, before.x, 1e-9, "publishing leaves the source unchanged");
      if (firstPreview == null) {
        firstPreview = record;
        firstPreviewX = published.worldConnector("tip-link", "tool").x;
      }
    }
    if (firstPreview == null) throw "No preview was published";
    near(AssemblyState.fromModel(state.model, firstPreview).worldConnector("tip-link", "tool").x,
      firstPreviewX,
      1e-9,
      "later previews do not mutate an earlier record");
    check(largestStep < 0.02, 'joints move smoothly along the drag ($largestStep rad per step)');
    final tool = drag.grabbedPose();
    near(tool.x, before.x - 60, 1e-3, "the tool ends on the target (x)");
    near(tool.y, before.y + 30, 1e-3, "the tool ends on the target (y)");
    near(state.worldConnector("tip-link", "tool").x, before.x, 1e-9, "dragging never modifies the state");
    final committed = AssemblyState(state.definition, drag.commit());
    near(committed.worldConnector("tip-link", "tool").x,
      before.x - 60,
      1e-3,
      "the committed record holds the dragged pose");
    near(drag.previewPose("tip-link").x, committed.worldPose("tip-link").x, 1e-9, "the preview is what gets committed");
  }

  static function reportsWhyItCannotFollow():Void {
    final state = AssemblyState(planarArm());
    final drag = AssemblyDrag(state, "tip-link", "tool", null, false);
    final far = drag.drag(at(2000, 0, 0));
    check(far.status == OutOfReach && far.message.startsWith("Out of reach"),
      'a target beyond 900 mm is out of reach (${far.message})');
    check(far.positionError > 1000 && far.positionError < 1200,
      'the reported miss is the real distance (${far.positionError})');

    // With the elbow held within ±0.2 rad the arm cannot fold enough to reach close to its base.
    final limitedState = AssemblyState(planarArm(0.8));
    final limitedDrag = AssemblyDrag(limitedState, "tip-link", "tool", null, false);
    final close = limitedDrag.drag(at(150, 200, 0), 200);
    check(close.status == Limited && close.limitedJoints.contains("elbow"),
      'a limit in the way names the joint (${close.message})');
  }

  static function keepsALinkageClosed():Void {
    // Four-bar: grab the rocker's free end; the crank and coupler are the dependent joints that keep the pin closed.
    final state = AssemblyState(AssemblyLoopSmoke.fourBarDefinition(2200, null, null, 1.4));
    check(state.solveClosures(["coupler", "rocker"]).converged, "the four-bar starts closed");
    final drag = AssemblyDrag(state, "rocker", "b", ["crank", "coupler"], false);
    check(drag.movableJoints.join(",") == "rocker,crank,coupler",
      'the rocker path plus the dependent joints move (${drag.movableJoints})');
    final start = drag.grabbedPose();
    // Swing the rocker end 10 degrees about its pivot (2000, 0) in small steps.
    final angle0 = Math.atan2(start.y, start.x - 2000);
    var result:Null<materia.cad.modeling.AssemblyDrag.AssemblyDragResult> = null;
    for (step in 1...21) {
      final angle = angle0 + 10 * Math.PI / 180 * step / 20;
      result = drag.drag(at(2000 + 1500 * Math.cos(angle), 1500 * Math.sin(angle), 0));
      check(result.status == Following, 'the linkage follows while staying closed (${result.message})');
    }
    final committed = AssemblyState(state.definition, drag.commit());
    committed.checkClosures();
    check(Math.abs(committed.joint("crank") - state.joint("crank")) > 0.01, "the crank turned to keep the pin closed");

    // Pull the rocker end straight away from its pivot: the rocker cannot stretch.
    final stretch = drag.drag(at(2000 + 1700 * Math.cos(angle0), 1700 * Math.sin(angle0), 0));
    check(stretch.status != Following, 'a target the rocker cannot reach is reported (${stretch.message})');
  }

  static function at(x:Float, y:Float, z:Float):AssemblyFrame return AssemblyFrame(x, y, z, 0, 0, 0, 1);

  static function check(value:Bool, label:String):Void {
    if (!value) throw label;
  }

  static function near(actual:Float, expected:Float, tolerance:Float, label:String):Void {
    if (Math.abs(actual - expected) > tolerance) throw '$label: expected $expected, got $actual';
  }
}
