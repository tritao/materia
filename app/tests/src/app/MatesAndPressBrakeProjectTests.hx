package app;

import BendingPartPlan;
import RobotKitRuntime;
import app.ProjectSourceTestSupport.check;
import app.project.MateriaProjectRunner;
import app.project.ProjectAssemblyController;
import app.project.ProjectAssemblyMates;
import app.project.ProjectDocumentSession;
import app.project.ProjectPersistence;
import app.project.ProjectSceneRecord;
import app.project.ProjectSessionBuildContext;
import app.project.SceneCodec;
import app.recipe.MatePickTool;
import app.simulation.ApplicationSimulation;
import cadbridge.AssemblySimulationBridge;
import cadkit.modeling.AssemblyState;
import haxeon.ui.properties.PropertyBinding;
import haxeon.ui.properties.PropertyValue;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.pressbrake.PressCarrier;
import machinekit.process.pressbrake.SheetStockSessionProvider;
import machinekit.process.pressbrake.SimulatedSheetStock.SheetStockCarrier;
import machinekit.process.program.MachineDigitalProgramPlayer;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyMateKind;
import materia.assembly.AssemblyDefinition.KinematicJoint;
import materia.assembly.AssemblyFrames;
import materia.project.CanonicalJson;
import materia.project.SceneArtifact;
import processkit.session.AssemblyRobot;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.session.SimulationAssemblyParts;
import projectkit.scene.SceneObjectData;
import robotkit.execution.ProcessEventValue;
import robotkit.world.RobotWorld;
import spatialkit.Quat;
import spatialkit.Transform3;
import spatialkit.Vec3;

@:access(app.project.ProjectDocumentSession)
@:access(processkit.session.MissionPlayer)
@:access(processkit.session.MissionHandling)
@:access(processkit.session.MissionWelding)
@:access(motionkit.robot.ManipulatorMotion)
@:access(motionkit.robot.PlanExecutor)
@:access(processkit.WeldingPlanRunner)
@:access(app.simulation.ApplicationSimulation)
@:access(app.ui.EditorScene)
@:access(processkit.session.SimulatedTools)
@:access(robotkit.control.CellSignalBus)
@:access(app.Main.ReferenceEditorApp)
@:access(processkit.session.CellSignals)
@:access(robotkit.runtime.RuntimeRobotAdapter)
@:access(toolpathkit.motion.ToolpathPlayer)
@:access(toolpathkit.motion.CncProgramPlayer)
class MatesAndPressBrakeProjectTests {
  /**
   * Mates authored in the editor over a generated assembly (plan C4.5b): a pin seated on a plate's top face
   * and in its bore through the project's face descriptors, undone and redone, saved and reopened, a
   * contradicting mate reported as a conflict, and a mate removed.
   */
  public static function checkMates(root:String):Void {
    final manifest =
      std.fs.Files.canonical(root + "/app/tests/fixtures/pin-plate/materia.project.hxon").unwrap().toString();
    final generated = MateriaProjectRunner.loadProject(manifest);
    final descriptors = generated.faceDescriptorsByDefinition;
    check(descriptors != null && descriptors.exists("plate") && descriptors.exists("pin"),
      "the project describes its faces");
    final session = ProjectDocumentSession(false);
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      faceDescriptors: descriptors
    });
    check(session.assemblyMateStatus() == null, "a project without mates shows no mate status");
    final top = describedFace(Present.of(descriptors), "plate", "plane", 1);
    final bore = describedFace(Present.of(descriptors), "plate", "axis", 0);
    final base = describedFace(Present.of(descriptors), "pin", "plane", -1);
    final side = describedFace(Present.of(descriptors), "pin", "axis", 0);

    final seat = session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base);
    final seated = session.assemblyMateResult;
    check(seated != null && seated.converged && seated.report.degreesOfFreedom == 3,
      'a planar mate leaves the pin three freedoms: ${session.assemblyMateStatus()}');
    final shaft = session.addAssemblyFaceMate(AssemblyMateKind.Coaxial, "project:plate", bore, "project:pin", side);
    check(session.assemblyMateStatus() == "Mates: 1 degrees of freedom free (pin)",
      'the pin may only turn: ${session.assemblyMateStatus()}');
    check(session.assemblyPartStillFree("project:pin") && !session.assemblyPartStillFree("project:plate"),
      "the pin is still free to move, the grounded plate is not");
    expectPin(session, 30, 20, 10, "the pin stands in the bore");

    check(session.document.undo(), "the coaxial mate undoes");
    check(session.assemblyMates.mates.length == 1 && session.assemblyMates.connectors.length == 2,
      "undo removes the mate and its face connectors");
    check(session.document.redo(), "and redoes");
    expectPin(session, 30, 20, 10, "redo seats the pin again");
    checkMateDrag(session, generated.metresPerUnit, base);

    final output = "/tmp/materia-pin-plate-mates-" + std.process.Environment.id() + ".materia.json";
    session.save(output);
    final reopened = ProjectDocumentSession(false);
    reopened.open(output);
    check(reopened.assemblyMates.mates.length == 2, "the mates survive a save and reopen");
    check(reopened.assemblyMateStatus() == "Mates: 1 degrees of freedom free (pin)",
      'and place the pin again: ${reopened.assemblyMateStatus()}');
    expectPin(reopened, 30, 20, 10, "the reopened pin stands in the bore");
    std.fs.Files.delete(output).unwrap();

    final lift = session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base, 5);
    final status = session.assemblyMateStatus();
    check(status != null && status.startsWith("Mates conflict"),
      'a contradicting mate is a conflict: $status');
    expectPin(session, 30, 20, 10, "a conflicting mate leaves the placement");
    check(session.removeAssemblyMate(lift), "the conflicting mate can be removed");
    check(session.assemblyMateStatus() == "Mates: 1 degrees of freedom free (pin)",
      'removing it settles the mates: ${session.assemblyMateStatus()}');
    check(seat != shaft, "mates get distinct ids");
    checkFaceRenumbering(manifest, generated);
    checkMatePick(manifest, generated);
    checkMateJoint(manifest, generated);
    checkDragLifecycle(manifest, generated);
  }

  /**
   * A rebuild that renumbers faces: a stored connector follows its own face, so picking the face that now has the
   * old index makes another connector, and each mate keeps its face through save, reopen and undo.
   */
  static function checkFaceRenumbering(manifest:String, generated:app.recipe.GeneratedAssemblyScene):Void {
    final descriptors = Present.of(generated.faceDescriptorsByDefinition);
    final top = describedFace(descriptors, "plate", "plane", 1);
    final bottom = describedFace(descriptors, "plate", "plane", -1);
    final base = describedFace(descriptors, "pin", "plane", -1);
    final name = "face" + top;
    final session = ProjectDocumentSession(false);
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      faceDescriptors: descriptors
    });
    session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base);

    final renumbered = [for (id => text in descriptors) id => text];
    renumbered.set("plate", swapFaces(Present.of(descriptors.get("plate")), top, bottom));
    final definition = Present.of(generated.assemblyDefinition);
    final missingFace = ProjectAssemblyController.overlayDefinition(definition, session.assemblyMates,
      ["plate" => "[]"]);
    check(missingFace.problem != null && missingFace.overlay.mates.length == 1,
      "A missing face needs a diagnostic and must preserve the mate");
    final rebuilt = missingFace.overlay.reframe(definition, renumbered);
    check(connectorHeight(rebuilt, name) == 10, "the stored connector follows the top face");
    final faces = Present.of(renumbered.get("plate"));
    final kept = rebuilt.faceConnector("plate", bottom, faces);
    check(kept.name == name && kept.overlay == rebuilt, "the same face under its new index reuses its connector");
    final reserved = rebuilt.faceConnector("plate", top, faces, [name + "-2"]);
    check(reserved.name == name + "-3", "a generator connector keeps its name");
    final picked = rebuilt.faceConnector("plate", top, faces);
    check(picked.name == name + "-2" && picked.overlay.connectors.length == rebuilt.connectors.length + 1,
      'the face that took the index gets its own connector: ${picked.name}');
    check(connectorHeight(picked.overlay, name) == 10 && connectorHeight(picked.overlay, picked.name) == 0,
      "both connectors are on the faces they were picked on");
    final again = picked.overlay.faceConnector("plate", top, faces);
    check(again.name == picked.name && again.overlay == picked.overlay, "picking it again reuses the new connector");
    var refused = false;
    try rebuilt.faceConnector("plate", top, null) catch (_:Exception) refused = true;
    check(refused, "a taken name does not stand in for missing descriptors");

    // The edit itself, against the renumbered faces.
    session.assemblyFaceDescriptors = Map();
    final before = session.assemblyMates;
    refused = false;
    try session.addAssemblyFaceMate(AssemblyMateKind.Parallel, "project:plate", top, "project:pin", base)
    catch (_:Exception) refused = true;
    check(refused && session.assemblyMates == before, "a mate without descriptors is refused and changes nothing");
    session.assemblyFaceDescriptors = renumbered;
    final second = session.addAssemblyFaceMate(AssemblyMateKind.Parallel, "project:plate", top, "project:pin", base);
    function expectFaces(mates:ProjectAssemblyMates, label:String):Void {
      final mate = mates.mates.find(m -> m.id == second);
      check(mates.mates.length == 2 && mate != null && mate.firstConnector == name + "-2"
        && mates.mates[0].firstConnector == name, label + ": each mate names its own connector");
      check(connectorHeight(mates, name) == 10 && connectorHeight(mates, name + "-2") == 0,
        label + ": each connector is on its own face");
    }
    expectFaces(session.assemblyMates, "added");
    final output = "/tmp/materia-pin-plate-faces-" + std.process.Environment.id() + ".materia.json";
    session.save(output);
    final reopened = ProjectDocumentSession(false);
    reopened.open(output);
    std.fs.Files.delete(output).unwrap();
    // Reopening rebuilds the project, which numbers the faces as it first did.
    expectFaces(reopened.assemblyMates, "reopened");
    check(session.document.undo() && session.assemblyMates.mates.length == 1
      && connectorHeight(session.assemblyMates, name) == 10, "undo leaves the first mate on its face");
    check(session.document.redo(), "the second mate redoes");
    expectFaces(session.assemblyMates, "redone");
  }

  /** `descriptors` as a rebuild that exchanged the indices of two faces would write them. */
  static function swapFaces(descriptors:String, a:Int, b:Int):String {
    final records = std.json.Json.parse(descriptors).unwrap().asList();
    if (records == null) throw "The descriptors are not a list";
    return std.json.Json.print(std.json.JsonValue.List([for (entry in records) {
      final record = Present.of(entry.asObject());
      final index = record.int("index");
      std.json.JsonValue.Object(std.json.JsonObject
        .of([for (field in record) if (field.name == "index") std.json.JsonField("index",
        std.json.JsonValue.Integer(std.Int64.ofInt(if (index == a) b else if (index == b) a else Present.of(index))))
        else field]));
    }]));
  }

  static function connectorHeight(overlay:ProjectAssemblyMates, name:String):Float {
    for (added in overlay.connectors) {
      if (added.component == "plate" && added.connector.name == name)
        return added.connector.frame.z.roundTo(6);
    }
    throw 'No connector $name on the plate';
  }

  /**
   * Both kinds of scene drag (mate and joint) leave no history when cancelled, unmoved or stale. A generator refresh,
   * which keeps the mate overlay, and an undo each make a drag in progress stale.
   */
  static function checkDragLifecycle(manifest:String, generated:app.recipe.GeneratedAssemblyScene):Void {
    final descriptors = Present.of(generated.faceDescriptorsByDefinition);
    final session = ProjectDocumentSession(false);
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: cadkit.parametric.DocumentCodec.encode(cadkit.parametric.Document()),
      motions: generated.robotMotions,
      faceDescriptors: descriptors
    });
    final unit = generated.metresPerUnit;
    final top = describedFace(Present.of(descriptors), "plate", "plane", 1);
    final bore = describedFace(Present.of(descriptors), "plate", "axis", 0);
    final base = describedFace(descriptors, "pin", "plane", -1);
    final side = describedFace(descriptors, "pin", "axis", 0);
    session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base);
    session.addAssemblyFaceMate(AssemblyMateKind.Coaxial, "project:plate", bore, "project:pin", side);

    function recorded():String return CanonicalJson.write(Present.of(session.projectAssemblyState));
    function live():String return CanonicalJson.write(Present.of(session.liveAssemblyState));
    function untouched(state:String, revision:Int, label:String):Void {
      check(recorded() == state && live() == state && session.document.revision == revision,
        label + " left a state or history entry");
    }
    function start():app.project.SceneAssemblyDrag return Present.of(session.beginAssemblyDrag("project:pin",
      [35 * unit, 20 * unit, 20 * unit]));
    function pull(drag:app.project.SceneAssemblyDrag):Void drag.update(30 * unit, 25 * unit, 20 * unit);
    function exercise(kind:String):Void {
      final state = recorded();
      final revision = session.document.revision;
      final drag = start();
      pull(drag);
      check(live() != state && recorded() == state, kind + " drag did not preview");
      drag.cancel();
      untouched(state, revision, kind + " cancel");
      check(!drag.commit(), kind + " drag committed after cancel");
      check(!start().commit(), kind + " unmoved drag committed");
      untouched(state, revision, kind + " unmoved drag");

      // A generator refresh keeps the overlay and drops the drag that started before it.
      final stale = start();
      pull(stale);
      final mates = session.assemblyMates.mates.length;
      final joints = session.assemblyMates.joints.length;
      ProjectPersistence.refreshRecipeScene(session);
      check(session.assemblyMates.mates.length == mates && session.assemblyMates.joints.length == joints,
        kind + " overlay was lost on refresh");
      expectPin(session, 30, 20, 10, kind + " pin kept its place across the refresh");
      var refreshed = recorded();
      pull(stale);
      check(!stale.commit() && !stale.following(), kind + " stale drag committed");
      untouched(refreshed, revision, kind + " stale drag");
      final cancelled = start();
      pull(cancelled);
      ProjectPersistence.refreshRecipeScene(session);
      refreshed = recorded();
      cancelled.cancel();
      untouched(refreshed, revision, kind + " stale cancel");
    }
    exercise("mate");

    var revision = session.document.revision;
    final state = recorded();
    final accepted = start();
    pull(accepted);
    check(accepted.commit() && session.document.revision != revision && recorded() != state, "the drag records once");
    check(session.document.undo() && recorded() == state, "and one undo restores it");

    session.convertMatesToJoint("project:pin");
    exercise("joint");
    final validOverlay = session.assemblyMates;
    final priorDefinition = session.projectAssemblyDefinition;
    final priorRevision = session.document.revision;
    final priorState = recorded();
    session.assemblyMates = missingComponent(validOverlay);
    var rejected = false;
    try ProjectPersistence.refreshRecipeScene(session) catch (failure:Exception) rejected =
      failure.message.contains("lost-pin");
    check(rejected && session.projectAssemblyDefinition == priorDefinition,
      "Stale joint refresh replaced the assembly");
    untouched(priorState, priorRevision, "failed joint refresh");
    session.assemblyMates = validOverlay;
    final interrupted = start();
    pull(interrupted);
    check(session.document.undo(), "the conversion undoes under a drag");
    final undone = recorded();
    revision = session.document.revision;
    check(!interrupted.commit(), "a drag survived undo");
    untouched(undone, revision, "drag across undo");
  }

  /**
   * Mates to a joint (plan C4.5e): a seated pin's planar and coaxial mates leave it one turn, which becomes a
   * revolute joint from the plate; the pin keeps its place and turns on the joint; the joint and its coordinate
   * survive a save and reopen; undo brings the mates back.
   */
  static function checkMateJoint(manifest:String, generated:app.recipe.GeneratedAssemblyScene):Void {
    final descriptors = Present.of(generated.faceDescriptorsByDefinition);
    final session = ProjectDocumentSession(false);
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      faceDescriptors: descriptors
    });
    final top = describedFace(Present.of(descriptors), "plate", "plane", 1);
    final bore = describedFace(Present.of(descriptors), "plate", "axis", 0);
    final base = describedFace(descriptors, "pin", "plane", -1);
    final side = describedFace(descriptors, "pin", "axis", 0);
    session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base);
    final single = session.assemblyMateJoint("project:pin");
    check(single != null && single.type == null, "one planar mate is not a joint");
    session.addAssemblyFaceMate(AssemblyMateKind.Coaxial, "project:plate", bore, "project:pin", side);
    final inferred = session.assemblyMateJoint("project:pin");
    check(inferred != null && inferred.type == materia.assembly.AssemblyDefinition.AssemblyJointType.Revolute,
      'planar + coaxial make a revolute joint: ${inferred == null ? "none" : inferred.reason}');
    final generationBefore = session.generation;
    final jointId = session.convertMatesToJoint("project:pin");
    final definition = session.projectAssemblyDefinition;
    check(definition != null && [for (joint in definition.joints) if (joint.id == jointId
      && joint.parent == "plate" && joint.child == "pin") joint].length == 1,
      "the joint joins the plate and the pin");
    check(session.assemblyMates.mates.length == 0 && session.assemblyMates.joints.length == 1,
      "the joint replaces the mates");
    check(session.generation != generationBefore, "the assembly's structure changed");
    expectPin(session, 30, 20, 10, "the jointed pin keeps its place");
    check(session.setAssemblyJointCoordinate(jointId, 0.5), "the joint turns");
    expectPin(session, 30, 20, 10, "turning it keeps the pin in the bore");

    final output = "/tmp/materia-pin-plate-joint-" + std.process.Environment.id() + ".materia.json";
    session.save(output);
    final reopened = ProjectDocumentSession(false);
    reopened.open(output);
    std.fs.Files.delete(output).unwrap();
    final reopenedDefinition = reopened.projectAssemblyDefinition;
    final reopenedState = reopened.projectAssemblyState;
    if (reopenedDefinition == null || reopenedState == null) throw "the reopened project has no assembly";
    check([for (joint in reopenedDefinition.joints) if (joint.id == jointId) joint].length == 1,
      "the joint survives a save and reopen");
    final coordinate = [for (value in reopenedState.jointCoordinates) if (value.joint == jointId) value.value];
    check(coordinate.length == 1 && Math.abs(coordinate[0]) < 1e-9,
      'saved joint keeps its initial coordinate rather than the travel preview: $coordinate');
    checkStaleMateJoint(reopened, jointId);
    reopened.dispose();

    check(session.document.undo() && session.document.undo(), "the turn and the conversion undo");
    check(session.assemblyMates.mates.length == 2 && session.assemblyMates.joints.length == 0,
      "undo brings the mates back");
    final restored = session.projectAssemblyDefinition;
    check(restored != null && [for (joint in restored.joints) if (joint.id == jointId) joint].length == 0,
      "and removes the joint");
    expectPin(session, 30, 20, 10, "the pin is where the mates put it");
  }

  /**
   * A converted joint whose overlay names a component the generator no longer has: the project opens on the bare
   * generated definition with a problem, a save keeps the unresolved overlay, initial coordinate and dependent
   * choice, and the joint returns with all three once the component does.
   */
  static function checkStaleMateJoint(session:ProjectDocumentSession, jointId:String):Void {
    final output = "/tmp/materia-pin-plate-stale-joint-" + std.process.Environment.id() + ".materia.json";
    defer {
      if (std.fs.Files.metadata(output).isOk()) std.fs.Files.delete(output).unwrap();
    }
    final initial = 0.35;
    check(session.setAssemblyJointCoordinate(jointId, initial) && session.saveCurrentPoseAsInitial(),
      "the joint has an initial coordinate of its own");
    check(session.setAssemblyJointCoordinate(jointId, 0.8), "and a different live jog");
    session.save(output);
    final converted = std.fs.Files.readText(output).unwrap();

    // Dependent choices need a closure: a second hinge on the same connectors, which any turn satisfies. The driven
    // tree joint is not dependent by default, so the choice is saved.
    final overlay = ProjectAssemblyMates.decode(savedProject(converted).assemblyMates);
    final joints:Array<KinematicJoint> = [];
    for (joint in overlay.joints) {
      joints.push({
        id: joint.id,
        type: joint.type,
        role: joint.role,
        parent: joint.parent,
        parentConnector: joint.parentConnector,
        child: joint.child,
        childConnector: joint.childConnector,
        axis: joint.axis,
        limits: joint.limits,
        defaultValue: joint.defaultValue,
        driven: true
      });
      joints.push({
        id: joint.id + "-closure",
        type: joint.type,
        role: AssemblyJointRole.Closure,
        parent: joint.parent,
        parentConnector: joint.parentConnector,
        child: joint.child,
        childConnector: joint.childConnector,
        axis: joint.axis,
        limits: joint.limits,
        defaultValue: joint.defaultValue
      });
    }
    final authored = ProjectAssemblyMates(overlay.connectors, overlay.mates, joints).encode();
    function reopen(text:String):ProjectDocumentSession {
      std.fs.Files.writeText(output, text).unwrap();
      final next = ProjectDocumentSession(false);
      try next.open(output) catch (error:Exception) {
        next.dispose();
        throw error;
      }
      return next;
    }
    function expectJoint(opened:ProjectDocumentSession, label:String):Void {
      check(opened.assemblyMateProblem == null, '$label: the overlay fits: ${opened.assemblyMateProblem}');
      final definition = Present.of(opened.projectAssemblyDefinition);
      check([for (joint in definition.joints) if (joint.id == jointId) joint].length == 1,
        label + ": the joint is there");
      check(CanonicalJson.encodeText(opened.assemblyMates.encode()) == CanonicalJson.encodeText(authored),
        label + ": the connectors and joints are the authored ones");
      final value = opened.initialJointCoordinate(jointId, -1);
      check(Math.abs(value - initial) < 1e-9, '$label: the initial coordinate is $value, not $initial');
      check(opened.assemblyJointIsDependent(jointId), label + ": the joint is still chosen as dependent");
      expectPin(opened, 30, 20, 10, label);
    }

    final healthy = reopen(withProjectFields(converted, [
      std.json.JsonField("assemblyMates", std.json.JsonValue.Text(authored)),
      std.json.JsonField("assemblyDependentJoints", std.json.JsonValue.List([std.json.JsonValue.Text(jointId)]))
    ]));
    expectJoint(healthy, "before the component is lost");
    healthy.save(output);
    healthy.dispose();
    final valid = std.fs.Files.readText(output).unwrap();
    final before = savedProject(valid);
    final state = Present.of(before.assemblyState);
    final dependents = Present.of(before.assemblyDependentJoints);
    check(dependents.length == 1 && dependents[0] == jointId, 'the dependent choice is saved: $dependents');

    // Only the pin's connectors lose their component; the generator, state and dependent choice are untouched.
    final lost = missingComponent(ProjectAssemblyMates.decode(authored)).encode();
    final degraded = reopen(withProjectFields(valid,
      [std.json.JsonField("assemblyMates", std.json.JsonValue.Text(lost))]));
    final problem = degraded.assemblyMateProblem;
    check(problem != null && problem.contains("lost-pin"), 'the lost component is reported: $problem');
    check(Present.of(degraded.projectAssemblyDefinition).joints.length == 0, "the unresolved joint is not installed");
    check(degraded.assemblyAuthority().match(NoAssembly) && !degraded.canMateFaces()
      && degraded.beginAssemblyDrag("project:pin", [0.0, 0.0, 0.0]) == null, "Unresolved configuration accepted edits");
    expectPin(degraded, 120, -40, 75, "without its joint the pin is where the generator put it");
    check(CanonicalJson.encodeText(degraded.assemblyMates.encode()) == CanonicalJson.encodeText(lost),
      "the unresolved overlay is kept in the session");
    degraded.save(output);
    degraded.dispose();
    final resaved = std.fs.Files.readText(output).unwrap();
    final after = savedProject(resaved);
    final keptMates = after.assemblyMates;
    final keptState = after.assemblyState;
    final keptDependents = after.assemblyDependentJoints;
    check(keptMates != null && CanonicalJson.encodeText(keptMates) == CanonicalJson.encodeText(lost),
      'a save keeps the unresolved overlay: $keptMates');
    check(keptState != null && CanonicalJson.encodeText(keptState) == CanonicalJson.encodeText(state),
      'a save keeps the unresolved joint state: $keptState');
    check(keptDependents != null && keptDependents.join(",") == dependents.join(","),
      'a save keeps the unresolved dependent choice: $keptDependents');

    // Repair the file the degraded session wrote, not the original.
    final repaired = reopen(withProjectFields(resaved,
      [std.json.JsonField("assemblyMates", std.json.JsonValue.Text(authored))]));
    expectJoint(repaired, "once the component is back");
    repaired.dispose();

    // The fallback is for an overlay that does not fit: a state that names an unknown joint is still corrupt.
    final corrupt = state.replace('"$jointId"', '"unknown-joint"');
    check(corrupt != state, "the state names the joint");
    var refused = false;
    try reopen(withProjectFields(valid,
      [std.json.JsonField("assemblyState", std.json.JsonValue.Text(corrupt))])).dispose() catch (_:Exception)
      refused = true;
    check(refused, "a state with an unknown joint is refused when the overlay fits");
    refused = false;
    try reopen(withProjectFields(resaved, [std.json.JsonField("assemblyState",
      std.json.JsonValue.Text(corrupt))])).dispose() catch (_:Exception) refused = true;
    check(refused, "A stale overlay masked unrelated corrupt state");
  }

  static function missingComponent(overlay:ProjectAssemblyMates):ProjectAssemblyMates
    return ProjectAssemblyMates([for (added in overlay.connectors) {
      component: added.component == "pin" ? "lost-pin" : added.component,
      connector: added.connector
    }], overlay.mates, overlay.joints);

  static function savedProject(text:String):ProjectSceneRecord {
    final record = SceneCodec.decodeProject(text);
    if (record == null) throw "The saved scene has no project record";
    return record;
  }

  /** Saved scene `text` with `changes` in place of (or added to) its project record's fields. */
  static function withProjectFields(text:String, changes:Array<std.json.JsonField>):String {
    final root = std.json.Json.parse(text).unwrap().asObject();
    final project = root?.object("project");
    if (root == null || project == null) throw "The saved scene has no project record";
    final fields = [for (field in project) if (![for (change in changes) change.name].contains(field.name)) field];
    for (change in changes) fields.push(change);
    return std.json.Json.print(std.json.JsonValue.Object(std.json.JsonObject.of([for (field in root) field.name
      == "project" ? std.json.JsonField("project",
      std.json.JsonValue.Object(std.json.JsonObject.of(fields))) : field])));
  }

  /**
   * The two-pick mate tool (plan C4.5c): a face that cannot take the mate and a second pick on the same part
   * are refused without losing the first pick; the second face on another part adds the mate. The mate then
   * shows on the part's inspector, and clearing it removes the mate (undoably).
   */
  static function checkMatePick(manifest:String, generated:app.recipe.GeneratedAssemblyScene):Void {
    final descriptors = Present.of(generated.faceDescriptorsByDefinition);
    final session = ProjectDocumentSession(false);
    session.openGeneratedScene(generated.objects, {
      manifestPath: manifest,
      geometryBySnapshot: generated.geometryBySnapshot,
      assemblyDefinition: generated.assemblyDefinition,
      assemblyState: generated.assemblyState,
      localCentersByDefinition: generated.localCentersByDefinition,
      metresPerUnit: generated.metresPerUnit,
      physical: generated.physical,
      recipeText: generated.recipeDocument,
      motions: generated.robotMotions,
      faceDescriptors: descriptors
    });
    check(session.canMateFaces(), "a project with described faces can be mated");
    final top = describedFace(Present.of(descriptors), "plate", "plane", 1);
    final side = describedFace(Present.of(descriptors), "pin", "axis", 0);
    final base = describedFace(Present.of(descriptors),
      "pin", "plane", -1);
    final bottom = describedFace(descriptors, "plate", "plane", -1);
    final stale = MatePickTool(session, AssemblyMateKind.Planar);
    stale.pick("project:plate", top);
    session.addAssemblyFaceMate(AssemblyMateKind.Planar, "project:plate", top, "project:pin", base);
    final beforeUndo = MatePickTool(session, AssemblyMateKind.Planar);
    beforeUndo.pick("project:plate", top);
    check(session.document.undo(), "Could not undo the intervening mate");
    for (pending in [stale, beforeUndo]) {
      pending.pick("project:pin", base);
      check(!pending.finished && pending.message.contains("Restart") && session.assemblyMates.mates.length == 0,
        "An old face pick survived a mate change and undo");
    }
    final tool = MatePickTool(session, AssemblyMateKind.Planar);
    tool.pick("project:pin", side);
    check(tool.message.contains("cannot use"), 'a cylinder is refused for a planar mate: ${tool.message}');
    tool.pick(null, -1);
    check(tool.message == "Pick a face of an assembly part", 'a click on nothing asks again: ${tool.message}');
    tool.pick("project:plate", top);
    tool.pick("project:plate", bottom);
    check(tool.message == "Pick a face of another part" && !tool.finished,
      'a second face on the same part is refused: ${tool.message}');
    tool.pick("project:pin", base);
    final mateId = tool.mateId;
    check(tool.finished && mateId != null && session.assemblyMates.mates.length == 1,
      'the second face adds the mate: ${tool.message}');
    check(tool.message == "Mates: 3 degrees of freedom free (pin)", 'the tool reports the result: ${tool.message}');

    session.scene.select("project:pin");
    final row = [for (property in session.scene.properties()) if (property.id == "assembly-mate:" + mateId) property];
    check(row.length == 1, "the pin's inspector lists its mate");
    final result = PropertyBinding(row[0], session.scene.context()).apply(PropertyValue.Bool(false));
    check(session.assemblyMates.mates.length == 0, 'clearing the mate removes it ($result)');
    check(session.document.undo() && session.assemblyMates.mates.length == 1, "and undo brings it back");
  }

  /**
   * Dragging a mated part (plan C4.5d): a point on the seated pin's side pulled around the bore turns the pin,
   * which stays in the bore; the drag commits as one undoable edit. A part without mates and joints still
   * cannot be dragged.
   */
  static function checkMateDrag(session:ProjectDocumentSession, metresPerUnit:Float, pinBase:Int):Void {
    final pending = MatePickTool(session, AssemblyMateKind.Planar);
    pending.pick("project:pin", pinBase);
    final definition = session.projectAssemblyDefinition;
    final record = session.projectAssemblyState;
    check(definition != null && record != null, "the mated assembly has a state");
    final pose = AssemblyState(Present.of(definition), record).worldPose("pin");
    final grab = AssemblyFrames.transformPoint(pose, 5, 0, 15);
    final drag = session.beginAssemblyDrag("project:pin",
      [grab.x * metresPerUnit, grab.y * metresPerUnit, grab.z * metresPerUnit]);
    check(drag != null, "a mated pin can be dragged");
    final dx = grab.x - 30;
    final dy = grab.y - 20;
    final turn = 0.8;
    final target = [
      30 + dx * Math.cos(turn) - dy * Math.sin(turn),
      20 + dx * Math.sin(turn) + dy * Math.cos(turn),
      grab.z
    ];
    final steps = 4;
    for (step in 1...steps + 1) {
      final angle = turn * step / steps;
      Present.of(drag).update((30 + dx * Math.cos(angle) - dy * Math.sin(angle)) * metresPerUnit,
        (20 + dx * Math.sin(angle) + dy * Math.cos(angle)) * metresPerUnit,
        grab.z * metresPerUnit);
    }
    check(Present.of(drag).following(), 'pulled around the bore, the pin follows: ${Present.of(drag).message()}');
    check(Present.of(drag).commit(), "the drag commits");
    pending.pick("project:pin", pinBase);
    check(pending.message == "Pick a face of another part", "Moving the pin invalidated a valid first pick");
    expectPin(session, 30, 20, 10, "the dragged pin stays in the bore");
    final turned = AssemblyState(Present.of(definition), session.projectAssemblyState).worldPose("pin");
    final moved = AssemblyFrames.transformPoint(turned, 5, 0, 15);
    check(Math.abs(moved.x - target[0]) < 0.5 && Math.abs(moved.y - target[1]) < 0.5,
      'the grabbed point went round to the cursor: ${moved.x}, ${moved.y} for ${target[0]}, ${target[1]}');
    check(session.document.undo(), "the drag undoes");
    final back = AssemblyState(Present.of(definition), session.projectAssemblyState).worldPose("pin");
    check(Math.abs(back.qz - pose.qz) < 1e-9 && Math.abs(back.qw - pose.qw) < 1e-9, "undo turns the pin back");
    check(session.document.redo(), "and redoes");
    check(session.beginAssemblyDrag("project:plate", [0.03, 0.02, 0.01]) == null, "the grounded plate is not dragged");
  }

  /** The index of the described face of `feature` on `component`, for planes the one whose normal's z has `normalZ`'s sign. */
  static function describedFace(descriptors:Map<String, String>, component:String, feature:String, normalZ:Int):Int {
    final rawRecords = std.json.Json.parse(Present.of(descriptors.get(component))).unwrap().asList();
    if (rawRecords != null) {
      for (entry in rawRecords) {
        final record = entry.asObject();
        if (record == null) continue;
        final rawDirection = record.array("direction");
        final direction:Array<Float> = rawDirection == null ? [] : [for (v in rawDirection) v.asNumber() ?? 0.0];
        if (record.string("feature") == feature && (normalZ == 0 || direction[2] * normalZ > 0.5)) {
          final idx = record.int("index");
          if (idx != null) return idx;
        }
      }
    }
    throw 'No $feature face on $component';
  }

  static function expectPin(session:ProjectDocumentSession, x:Float, y:Float, z:Float, label:String):Void {
    final definition = session.projectAssemblyDefinition;
    final record = session.projectAssemblyState;
    check(definition != null && record != null, label + ": the assembly has a state");
    final pose = AssemblyState(Present.of(definition), record).worldPose("pin");
    check(Math.abs(pose.x - x) < 1e-3 && Math.abs(pose.y - y) < 1e-3 && Math.abs(pose.z - z) < 1e-3,
      '$label: pin at ${pose.x}, ${pose.y}, ${pose.z}');
  }

  /** Unloaded flow reference with the backend's declared finite velocity response. */
  public static function checkPressController(root:String):Void {
    PressBrakeSimulationChecks.run(root, false);
  }

  /** The press preview is a mechanical assembly whose coupled ram and gauges remain editable. */
  public static function checkPressBrake(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadPressBrake();
    final definition = generated.assemblyDefinition;
    if (definition == null) throw "Press preview lost its assembly definition";
    check(generated.objects.length == definition.occurrences.length, "press preview includes every physical member");
    for (part in generated.objects) check(part.mass > 0, 'press part ${part.id} has material-derived mass');
    final session = ProjectDocumentSession(false);
    {
      defer session.dispose();
      session.openGeneratedScene(generated.objects, {
        geometryBySnapshot: generated.geometryBySnapshot,
        assemblyDefinition: definition,
        assemblyState: generated.assemblyState,
        localCentersByDefinition: generated.localCentersByDefinition,
        metresPerUnit: generated.metresPerUnit,
        physical: generated.physical,
        recipeText: generated.recipeDocument
      });
      final initial = AssemblyState(definition, session.projectAssemblyState);
      final ramZ = initial.worldConnector("ram", "tool-mount").z;
      check(session.setAssemblyJointCoordinate("Y1", 25), "press ram can move through the editor");
      check(session.setAssemblyJointCoordinate("X", 125), "press X backgauge can move through the editor");
      check(session.setAssemblyJointCoordinate("R", 20), "press R backgauge can move through the editor");
      check(session.setAssemblyJointCoordinate("depth", 30), "press depth stop can move independently");
      final moved = AssemblyState(definition, session.projectAssemblyState);
      check(Math.abs(moved.worldConnector("ram", "tool-mount").z - (ramZ - 25)) < 1e-6,
        "editor ram coordinate moves its installed tool stack");
      check(Math.abs(moved.worldPose("guideLeft").z - moved.worldPose("guideRight").z) < 1e-6,
        "editor keeps the torsion-bar ram guides together");
      final finger = moved.worldConnector("fingerLeft", "contact");
      check(Math.abs(finger.y - 125) < 1e-6 && Math.abs(finger.z - 850) < 1e-6,
        "editor X/R coordinates move the physical finger contact");
    }
    println("press brake project: coupled ram, independent depth stop and X/R editor axes passed");
    checkPressBrakePhysics(generated);
  }

  /** The generated CAD hulls, hydraulic circuit and passive contacts run at the normal app tick. */
  static function checkPressBrakePhysics(generated:app.recipe.GeneratedAssemblyScene):Void {
    final definition = generated.assemblyDefinition;
    final physical = generated.physical;
    if (definition == null || physical == null) throw "Press simulation lost its assembly or physical data";
    final initial = AssemblyState(definition, generated.assemblyState);
    final nominalContact = initial.worldConnector("fingerLeft", "contact");
    final stockHeight = nominalContact.z * generated.metresPerUnit;
    final gaugeFace = nominalContact.y * generated.metresPerUnit;
    var punchTip = Math.POSITIVE_INFINITY;
    var dieTop = Math.NEGATIVE_INFINITY;
    for (occurrence in definition.occurrences) {
      if (occurrence.id.contains("-punch-")
        && !occurrence.id.endsWith("-clamp")) {
        punchTip = Math.min(punchTip,
          initial.worldConnector(occurrence.id, "contact").z);
      }
      if (occurrence.id.contains("-die-")) {
        dieTop = Math.max(dieTop,
          initial.worldConnector(occurrence.id, "contact").z);
      }
    }
    final toolGap = (punchTip - dieTop) * generated.metresPerUnit;
    check(Math.isFinite(toolGap) && toolGap > 0, "press test has installed tool contact datums");
    final model = AssemblySimulationBridge.toRobotModel(definition, physical, generated.assemblyState).model;
    final indices = Map<String, Int>();
    for (i in 0...model.joints.length) indices.set(model.joints[i].id, i);
    final ram = indices.get("Y1");
    final follower = indices.get("Y2");
    final left = indices.get("fingerLeft-hinge");
    final right = indices.get("fingerRight-hinge");
    final gaugeX = indices.get("X");
    final gaugeR = indices.get("R");
    if (ram == null
      || follower == null || left == null || right == null) {
      throw "Press simulation lost a ram or contact hinge";
    }
    if (gaugeX == null || gaugeR == null) throw "Press simulation lost a backgauge axis";
    final sheet = SceneObjectData {
      id = "contact-sheet",
      label = "Contact test stock",
      type = "rectangle",
      x = 0,
      y = gaugeFace - 0.052,
      z = stockHeight + 0.00075,
      width = 0.7,
      height = 0.1,
      depth = 0.0015,
      collisionEnabled = true,
      dynamicBody = false,
      mass = 0.7 * 0.1 * 0.0015 * 7850,
      red = 0.3,
      green = 0.5,
      blue = 0.6,
      visible = true
    };
    generated.objects.push(sheet);
    final session = ProjectDocumentSession(false);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world);
    defer {
      simulation.dispose();
      session.dispose();
      generated.objects.pop();
    }
    session.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(session.sensors,
      session.scene, session), 'press simulation builds: ${simulation.error}');
    final player = machinekit.process.program.MachineDigitalProgramSessionProvider.player(simulation);
    if (player == null) throw "Press simulation lost its timed hydraulic program";
    final robot:AssemblyRobot = @:privateAccess player.robot;
    final unknown:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "absent", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(unknown, robot);
    }, "unknown output channel");
    final unsafe:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "ramValve/coilA", value: true}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(unsafe, robot);
    }, "unsafe terminal coil output");
    robot.blueprint.channels.push(robotkit.execution.ProcessChannelDeclaration("test-analog",
      ProcessEventValue.Analog(0)));
    final analog:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "test-analog", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(analog, robot);
    }, "non-digital output channel");
    robot.blueprint.channels.pop();
    robot.blueprint.channels.push(robotkit.execution.ProcessChannelDeclaration("test-held",
      ProcessEventValue.Digital(false),
      true));
    final held:materia.project.SceneArtifact.SceneArtifactDigitalProgram = {
      durationSec: 1,
      loop: false,
      events: [{timeSec: 0, channel: "test-held", value: false}]
    };
    rejectDigital(() -> {
      MachineDigitalProgramPlayer(held, robot);
    }, "output retained on stop");
    robot.blueprint.channels.pop();
    final stock = simulation.environmentObject("contact-sheet");
    if (stock == null) throw "Press simulation lost its test stock";
    var peak = 0.0;
    var changed = false;
    for (_ in 0...100) {
      simulation.step();
      final observed = world.snapshot().robots()[0];
      peak = Math.max(peak, observed.positions.get(ram));
      if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
    }
    final resting = world.snapshot().robots()[0];
    check(resting.positions.get(left) < -0.006 && resting.positions.get(right) < -0.006 && pressSignal(resting,
      "fingerLeft-contact") == 0 && pressSignal(resting,
      "fingerRight-contact") == 0,
      "both CAD gauge fingers drop under gravity and open their measured switches");
    for (advance in 0...20) {
      final measured = world.snapshot().robots()[0];
      // Place stock against the measured carrier; the passive finger's angle is never prescribed.
      final tip = gaugeFace + measured.positions.get(gaugeX) - 0.002 + 0.002 * (advance + 1) / 20;
      simulation.stop();
      stock.teleport(Transform3(0,
        tip - 0.050, stockHeight + measured.positions.get(gaugeR) + 0.00075));
      for (_ in 0...2) {
        simulation.step();
        final observed = world.snapshot().robots()[0];
        peak = Math.max(peak, observed.positions.get(ram));
        if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
      }
    }
    for (_ in 0...100) {
      final measured = world.snapshot().robots()[0];
      simulation.stop();
      stock.teleport(Transform3(0,
        gaugeFace + measured.positions.get(gaugeX) - 0.050,
        stockHeight + measured.positions.get(gaugeR) + 0.00075));
      simulation.step();
    }
    check(player.failure == null, 'press program remains healthy while stock settles: ${player.failure}');
    final touching = world.snapshot().robots()[0];
    final leftContact = pressSignal(touching, "fingerLeft-contact");
    final rightContact = pressSignal(touching,
      "fingerRight-contact");
    final contactDatum = initial.worldConnector("fingerLeft", "contact");
    check(touching.positions.get(left) > -0.001
      && touching.positions.get(right) > -0.001 && leftContact == 1 && rightContact == 1,
      'stock contact closes both measured CAD finger switches: q=${touching.positions.get(left)}, ${touching.positions.get(right)}; signals=$leftContact, $rightContact; X=${touching.positions.get(gaugeX)} R=${touching.positions.get(gaugeR)}; initial contact=${contactDatum.x}, ${contactDatum.y}, ${contactDatum.z}');
    simulation.stop();
    stock.teleport(Transform3(0, -1, stockHeight + 0.00075));
    for (_ in 0...100) simulation.step();
    final released = world.snapshot().robots()[0];
    check(released.positions.get(left) < -0.006 && released.positions.get(right) < -0.006 && pressSignal(released,
      "fingerLeft-contact") == 0 && pressSignal(released,
      "fingerRight-contact") == 0,
      "removing stock lets both CAD contact fingers reset by gravity");
    check(simulation.reset(), "press resets after independent stock contact checks");
    peak = 0;
    changed = false;
    var ticks = 0;
    while (player.passes == 0 && player.failure == null && ticks++ < 1000) {
      simulation.step();
      final observed = world.snapshot().robots()[0];
      peak = Math.max(peak, observed.positions.get(ram));
      if (pressSignal(observed, "ram-speed-change") == 1) changed = true;
      check(Math.abs(observed.positions.get(ram) - observed.positions.get(follower)) < 0.0005,
        "both hydraulic ram guides remain coupled");
      check(pressSignal(observed, "ram-bottom") == 0,
        "empty tooling stroke stays away from nominal mechanical bottom");
    }
    check(player.failure == null && player.passes == 1,
      'press completes its native timed valve plan: ${player.failure}');
    check(peak > 0 && peak < toolGap && changed,
      'press crosses its speed-change switch with installed tooling still clear: peak=$peak gap=$toolGap');
    final returned = world.snapshot().robots()[0];
    check(Math.abs(returned.positions.get(ram)) < 0.0002 && pressSignal(returned, "ram-top") == 1,
      'ram returns to its measured top switch: q=${returned.positions.get(ram)} m, switch=${pressSignal(returned, "ram-top")}');
    final homeDeflection = Math.abs(returned.positions.get(ram));
    check(homeDeflection <= PressBrake.RAM_STOP_DEFLECTION_MM * 0.001,
      'settled ram home is within its declared cap deflection allowance: $homeDeflection m');
    println('press ram home: $homeDeflection m cap deflection');
    check(simulation.reset() && player.passes == 0, "press reset clears its timed program completion");
    for (_ in 0...25) simulation.step();
    check(player.failure == null && world.snapshot().robots()[0].trajectoryActive,
      "press timed valve program restarts after reset");
    robot.robot.stop(robotkit.core.StopMode.Emergency);
    simulation.step();
    simulation.step();
    check(player.failure != null, "press timed program reports native emergency-stop failure");
    check(simulation.reset() && player.failure == null, "press reset clears its native fault diagnosis");
    println('press brake simulation: contacts, hydraulic stroke, home and lifecycle passed (peak=$peak m)');
  }

  static function rejectDigital(action:() -> Void, label:String):Void {
    var refused = false;
    try action() catch (_:Exception) refused = true;
    check(refused, 'Machine digital program rejects $label');
  }

  static function pressSignal(snapshot:robotkit.core.RobotSnapshot, id:String):Float {
    if (snapshot.faultCode != 0 || snapshot.safety != RobotKitRuntimeConstants.RK_SAFETY_READY)
      throw 'Press runtime failed while observing "$id": fault ${snapshot.faultCode}, safety ${snapshot.safety}';
    for (index in 0...snapshot.sensors.length) {
      final sensor = snapshot.sensors.get(index);
      if (sensor.sensorId == id) return sensor.values.get(0);
    }
    final observed = [for (index in 0...snapshot.sensors.length) snapshot.sensors.get(index).sensorId];
    throw 'Press simulation lost measured switch "$id"; observed ${observed.join(", ")}; fault ${snapshot.faultCode}, safety ${snapshot.safety}, positions ${snapshot.positions.toArray()}';
  }

  /** Actual source stock uses native wall bodies, live clearance and a stable root across reset. */
  public static function checkBendingStock(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadStock();
    check(generated.sheets != null && generated.sheets.length == 1,
      "The source project retains one authored sheet graph");
    final project = ProjectDocumentSession(false);
    final simulation = ApplicationSimulation(RobotWorld());
    defer {
      simulation.dispose();
      project.dispose();
    }
    project.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(project.sensors, project.scene, project),
      'Physical stock builds: ${simulation.error}');
    final stock = SheetStockSessionProvider.stock(simulation, "project:blank");
    if (stock == null) throw "The generated stock lost its physical sheet adapter";
    final graph = cadkit.sheetmetal.SheetDefinitionCodec.restore(project.sheets[0].graph);
    final bend = graph.bends()[0];
    final rootObject = stock.sheet.root;
    final originalWalls = stock.sheet.wallBodies();
    final start = stock.sheet.wallFrame(bend.wallA);
    check(originalWalls.length == graph.walls().length && stock.sheet.physicalParts().length > originalWalls.length,
      "Actual sheet walls and bend patches replace the generic one-hull stock body");
    // Developed on material A's K = 0.38 neutral axis at the tooling radius (SM13R R1).
    check(Math.abs(stock.sheet.mass - 0.11432510247889845) < 1e-10,
      'Source stock preserves reference P1 steel mass: ${stock.sheet.mass} kg');
    check(Math.abs(start.translation().x + 1) < 1e-7 && Math.abs(start.translation().y + 1) < 1e-7
      && Math.abs(start.translation().z - 0.8015) < 1e-7,
      'Authored wall placement is applied once in metres: ${start.translation().x},${start.translation().y},${start.translation().z}');
    final active = simulation.simulation;
    final space = simulation.space;
    if (active == null || space == null) throw "Physical stock lost its shared native world";
    final carriers = Map<String, processkit.session.SimulationAssemblyParts.SimulationPartCarrier>();
    carriers.set(stock.id, SheetStockCarrier(active, stock));
    final resolver = SimulationAssemblyParts(active, [], [{id: stock.id, object: rootObject}],
      ProjectSessionBuildContext(project), carriers);
    final part = resolver.get(stock.id);
    final initialPieces = part.pieces;
    for (_ in 0...300) simulation.step();
    final rest = stock.sheet.wallFrame(bend.wallA);
    check(Math.abs(rest.translation().z - start.translation().z) < 0.0001,
      "The free sheet rests on its authored table with ordinary native contacts");
    final visuals = project.scene.runtimeParts;
    final visual = visuals.get(stock.id);
    check(visual != null && visual.count == stock.sheet.physicalParts().length,
      "The stock scene renders every actual physical patch");
    final geometry = machinekit.pressbrake.planning.PressGeometry.of(BendingPartPlan(1).press);
    final station = geometry.station("V12");
    final tooling = geometry.installedTools.stations()[0].processTooling();
    final orientation = machinekit.pressbrake.planning.BendOrientation(true, false, 0);
    final frame = Transform3.from(Vec3(-3, -3, 2), Quat.identity());
    space.session.stop();
    final carrier = space.session.createObject(nativekit.sim.MotionType.Static,
      nativekit.sim.SimShape.box(0.01, 0.01, 0.01), Transform3(-3, -3, 0));
    final process = cadkit.sheetmetal.process.AirBending().predict(graph.material, tooling, bend.angle,
      bend.edgeA.span.length());
    stock.sheet.beginStroke(bend.id, tooling, station, orientation, frame,
      PressCarrier.ofObject(space.session, carrier));
    for (i in 0...21) {
      final state = graph.flat().set(bend.id, process.loadedAngle * i / 20);
      final pose = machinekit.pressbrake.planning.PressSheetPose.manufactured(graph, state, bend.id, tooling, station,
        orientation);
      stock.sheet.driveAtDepth(pose.depth);
      simulation.step();
    }
    final released = stock.sheet.release();
    simulation.step();
    stock.present();
    check(Math.abs(stock.sheet.measuredAngle(bend.id) - released) < Math.PI / 1800,
      "Source stock carries the measured manufactured angle after rebuilding its physical children");
    final pieces = part.pieces;
    var difference = 0.0;
    final commonPieces = pieces.length < initialPieces.length ? pieces.length : initialPieces.length;
    for (i in 0...commonPieces) {
      final commonCoords = pieces[i].length < initialPieces[i].length ? pieces[i].length : initialPieces[i].length;
      for (j in 0...commonCoords)
        difference = Math.max(difference, Math.abs(pieces[i][j] - initialPieces[i][j]));
    }
    check(difference > 0.01, "Mission clearance reads actual bent geometry instead of the flat preview");
    space.session.stop();
    carrier.dispose();
    check(simulation.reset(), "The complete application stock session resets");
    check(stock.sheet.root == rootObject && stock.sheet.wallBodies()[0] == originalWalls[0]
      && stock.sheet.wallBodies()[1] != originalWalls[1],
      "Reset preserves the root and refreshes physical child handles");
    check(Math.abs(stock.sheet.state().angle(bend.id)) < 1e-12
      && Math.abs(stock.sheet.measuredAngle(bend.id)) < 1e-6,
      "Reset restores actual flat angles and native wall creation frames");
    check(stock.sheet.wallFrame(bend.wallA).translation().sub(start.translation()).norm() < 1e-7,
      "Reset returns the root to the source stock placement");
    println('Physical bending stock loading, display, clearance and reset passed: mass=${stock.sheet.mass}, released=$released, patches=${stock.sheet.physicalParts().length}');
  }

  /** The actual source-picked sheet is carried by the grouped tool, with measured seal feedback. */
  public static function checkBendingHandling(root:String):Void BendingHandlingTests.run(root, check);

  public static function checkPressBrakeCell(root:String):Void {
    BendingCellServoTests.run(root);
    BendingCellTests.run(root);
    BendingRegripTests.run(root);
    BendingRegripTests.run(root, {occurrence: "centringTable/top", connector: "seat"});
  }

  /** Both real controller runtimes receive their own channels and safe startup image. */
  public static function checkBendingControllers(_root:String):Void {
    final generated = PressBrakeSceneFixture.loadControllers();
    final session = ProjectDocumentSession(false);
    final world = RobotWorld();
    final simulation = ApplicationSimulation(world);
    defer {
      simulation.dispose();
      session.dispose();
    }
    session.openGeneratedProject(generated, null);
    simulation.setBackend(ApplicationSimulation.MUJOCO);
    check(simulation.rebuild(session.sensors, session.scene, session),
      'Bending controller probe builds both native runtimes: ${simulation.error}');
    check(simulation.simulatedRobotIds().length == 2 && PressBrakeSessionProvider.player(simulation) != null,
      "The press and robot run independently with the measured press controller");
    final tools = SimulatedToolsSessionProvider.tools(simulation);
    if (tools == null || tools.tools.length != 1) throw "The robot lost its grouped suction tool";
    final vacuum = tools.tools[0];
    final channel = vacuum.channel;
    if (channel == null) throw "The vacuum tool lost its wired output";
    for (_ in 0...20) simulation.step();
    check(switch vacuum.runtime.channelValue(processkit.pressbrake.PressBrakeChannels.SAFETY_READY) {
      case Digital(value): !value;
      case _: false;
    }, "Native startup keeps the robot's press safety request unarmed");
    final description = session.robotTools;
    if (description == null || description.length != 1 || description[0].sensor == null
      || description[0].suction == null) {
      throw "Bending controller source lost its pressure sensor or ideal seal assumptions";
    }
    final sensor = description[0].sensor;
    final suction = description[0].suction;
    if (sensor == null
      || suction == null) {
      throw "Bending controller source lost its pressure sensor or suction model";
    }
    check(suction.sealedVacuumKpa == 60.0 && suction.pickupPressDepthMetres == 0.0011,
      "The mounted bending tool uses its explicit installed-source ideal vacuum and grasp clearance");
    var pressure:Null<Float> = null;
    final measured = vacuum.runtime.snapshot();
    for (index in 0...measured.sensors.length) {
      final frame = measured.sensors.get(index);
      if (frame.sensorId == sensor && frame.values.length == 1) pressure = frame.values.get(0);
    }
    if (pressure == null) throw 'The robot snapshot has no vacuum frame "$sensor"';
    check(Math.abs(pressure) < 1e-9,
      "The physical vacuum sensor reports zero pressure without a sealed stock contact");
    vacuum.runtime.writeDigitalOutput(channel, true);
    vacuum.runtime.submitStop(1, false);
    for (_ in 0...5) simulation.step();
    check(switch vacuum.runtime.channelValue(channel) {
      case Digital(value): value;
      case _: false;
    }, "A commanded stop retains the physically wired vacuum output");
    vacuum.runtime.submitStop(2, true);
    for (_ in 0...5) simulation.step();
    check(switch vacuum.runtime.channelValue(channel) {
      case Digital(value): !value;
      case _: false;
    }, "An emergency stop applies the vacuum tool's safe output");
    println("Bending controller native startup and vacuum stop policies passed");
  }
}
