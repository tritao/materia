import ProjectKitTestSupport.check;
import ProjectKitTestSupport.definition;
import ProjectKitTestSupport.near;
import ProjectKitTestSupport.refusal;
import ProjectKitTestSupport.rejects;
import ProjectKitTestSupport.rejectsSheet;
import ProjectKitTestSupport.sceneData;
import ProjectKitTestSupport.withData;
import ProjectKitTestSupport.withDef;
import ProjectKitTestSupport.withFrame;
import ProjectKitTestSupport.withJoint;
import ProjectKitTestSupport.withLimits;
import ProjectKitTestSupport.withMotion;
import ProjectKitTestSupport.withOcc;
import ProjectKitTestSupport.withPart;
import materia.assembly.AssemblyBodies;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinition.AssemblyStateRecord;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.SceneArtifact;
import spatialkit.LengthUnit;

/** Assembly definitions: validation, homing order, frames, occurrence bodies and hydraulic drives. */
class AssemblyDefinitionTests {
  public static function assembly():Void {
    final frame = AssemblyFrames.identity();
    var model = definition();
    final decoded = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    check(decoded.joints[0].role == AssemblyJointRole.Tree, "tree role round trip");
    final jerkBase = definition();
    final statedJerk = {maximum: 35.0, source: "ProjectKit fixture explicit rotary drive bound"};
    final jerkModel = withDef(jerkBase, null, null, null, null, null,
      [withJoint(jerkBase.joints[0], null, null, null, null, null,
      withLimits(jerkBase.joints[0].limits, null, null, false, statedJerk, [-1.0, 0.0, 1.0], 0.0))]);
    final savedJerk = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(jerkModel));
    final actualJerk = savedJerk.joints[0].limits.jerk;
    check(actualJerk != null && actualJerk.maximum == 35.0 && actualJerk.source == statedJerk.source,
      "stated jerk and provenance survive assembly transport");
    final savedDetents = savedJerk.joints[0].limits.detents;
    check(savedDetents != null && savedDetents.join(",") == "-1,0,1" && savedJerk.joints[0].limits.rest == 0.0,
      "jerk, detents and spring rest remain distinct transport fields");
    final badJerkModel = withDef(jerkModel, null, null, null, null, null,
      [withJoint(jerkModel.joints[0], null, null, null, null, null,
      withLimits(jerkModel.joints[0].limits, null, null, false, {maximum: 35.0, source: ""}))]);
    rejects(() -> AssemblyDefinitionCodec.encode(badJerkModel), "jerk without provenance is rejected");
    check(decoded.occurrences[1].visible != false, "Legacy occurrences default visible");
    final hiddenModel = withDef(model, null, null, null, null,
      [model.occurrences[0], withOcc(model.occurrences[1], null, false)]);
    final hidden = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(hiddenModel));
    check(hidden.occurrences[1].visible == false, "Authored occurrence visibility survives round trip");
    final springBase = definition();
    final motor = withJoint(springBase.joints[0], "motor", null, null, "rotor");
    final springStiffnessLaw = [{compliance: 0.001, coordinates: [{joint: "hinge", coefficient: 0.0001}]}];
    final springCouplings = [{
      id: "belt",
      source: "hinge",
      target: "motor",
      ratio: 2.0,
      offset: 0.0,
      stiffness: 4000.0,
      stiffnessLaw: springStiffnessLaw
    }];
    final springModel = withDef(springBase, null, null, null, null,
      springBase.occurrences.concat([{id: "rotor", definition: "body", initialPose: frame}]),
      springBase.joints.concat([motor]), springCouplings);
    final savedSpring = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(springModel));
    final savedCouplings = savedSpring.couplings;
    final savedLaw = savedCouplings == null || savedCouplings.length == 0 ? null : savedCouplings[0].stiffnessLaw;
    if (savedLaw == null) throw "Saved assembly lost compliance law";
    near(savedLaw[0].coordinates[0].coefficient, 0.0001, "compliance wire round trip");
    final nestedSpring:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "printer", definition: springModel.id, assembly: springModel.id, initialPose: frame}],
      joints: [],
      assemblies: [{
        id: springModel.id,
        definitions: springModel.definitions,
        occurrences: springModel.occurrences,
        joints: springModel.joints,
        couplings: springModel.couplings
      }]
    };
    final flatSpring =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nestedSpring)));
    final flatCouplings = flatSpring.couplings;
    final flatLaw = flatCouplings == null || flatCouplings.length == 0 ? null : flatCouplings[0].stiffnessLaw;
    if (flatLaw == null) throw "Flattened assembly lost compliance law";
    check(flatLaw[0].coordinates[0].joint == "printer/hinge",
      "nested compliance coordinate follows joint scope");
    final hiddenNested = withDef(nestedSpring, null, null, null, null,
      [withOcc(nestedSpring.occurrences[0], null, false)]);
    final hiddenInclude =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(hiddenNested)));
    for (occurrence in hiddenInclude.occurrences) {
      check(occurrence.visible == false,
        "Hidden include propagates to leaf occurrences");
    }
    flatLaw[0].coordinates[0] = {joint: flatLaw[0].coordinates[0].joint, coefficient: 1.0};
    near(springStiffnessLaw[0].coordinates[0].coefficient,
      0.0001,
      "flattened compliance owns its data");
    final response:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 1.0};
    model = withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, null, null, null, response)]);
    final stopped = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    final stop = stopped.joints[0].stop;
    if (stop == null) throw "Saved assembly lost its mechanical end stop";
    near(stop.timeConstantSec, 0.001, "end-stop response time round trip");
    near(stop.dampingRatio, 1, "end-stop damping round trip");
    for (original in [stopped, nestedSpring]) {
      final before = AssemblyDefinitionCodec.encode(original);
      final edited = AssemblyDefinitionFlattener.flatten(original);
      AssemblyDefinitionCodec.validate(edited);
      edited.occurrences[0].id = "edited";
      edited.definitions[0].connectors.push({name: "edited", frame: AssemblyFrames.identity()});
      check(AssemblyDefinitionCodec.encode(original) == before, "a flat copy is edited without changing its source");
    }
    check(AssemblyDefinitionCodec.encode(AssemblyDefinitionFlattener.flatten(stopped))
      == AssemblyDefinitionCodec.encode(stopped), "the copy of a flat definition is the same definition");
    final flattenedStop = AssemblyDefinitionFlattener.flatten(stopped).joints[0].stop;
    check(flattenedStop != null && flattenedStop.timeConstantSec == stop.timeConstantSec,
      "flattening retains the authored mechanical end stop");
    for (value in [0.0, -1.0, Math.NaN]) {
      final badResponse:AssemblyJointStop = {timeConstantSec: value, dampingRatio: 1.0};
      final invalidBase = definition();
      final invalid = withDef(invalidBase, null, null, null, null, null,
        [withJoint(invalidBase.joints[0], null, null, null, null, null, null, null, null, badResponse)]);
      rejects(() -> AssemblyDefinitionCodec.encode(invalid), "invalid mechanical stop response");
    }
    final undampedBase = definition();
    final noDamping:AssemblyJointStop = {timeConstantSec: 0.001, dampingRatio: 0.0};
    final undamped = withDef(undampedBase, null, null, null, null, null,
      [withJoint(undampedBase.joints[0], null, null, null, null, null, null, null, null, noDamping)]);
    rejects(() -> AssemblyDefinitionCodec.encode(undamped), "mechanical stop needs positive damping");
    final fixedStopBase = definition();
    final fixedStop = withDef(fixedStopBase, null, null, null, null, null,
      [withJoint(fixedStopBase.joints[0], null, AssemblyJointType.Fixed, null, null, null, null, null, null,
      response)]);
    rejects(() -> AssemblyDefinitionCodec.encode(fixedStop), "fixed joint cannot have moving end stops");
    final passiveModel = withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, null, null, true)]);
    final passive = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(passiveModel));
    check(passive.joints[0].passive == true, "passive ownership round trip");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveModel, null, null, null, null, null,
      [withJoint(passiveModel.joints[0], null, null, null, null, null, null, true)])),
      "passive joint cannot be driven");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveModel, null, null, null, null, null,
      [withJoint(passiveModel.joints[0], null, AssemblyJointType.Fixed, null, null, null, null, false)])),
      "fixed joint cannot be passive");
    model = withDef(definition(), null, null, null, null, null,
      [withJoint(definition().joints[0], null, null, AssemblyJointRole.Closure)]);
    check(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model)).joints[0].role
      == AssemblyJointRole.Closure,
      "closure role round trip");
    model = definition();
    final state:AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: model.id,
      jointCoordinates: [{joint: "hinge", value: 0.25}],
      rootPoses: [{occurrence: "base", pose: AssemblyFrames.translation(1, 2, 3)}]
    };
    final restored = AssemblyDefinitionCodec.decodeState(model, AssemblyDefinitionCodec.encodeState(model, state));
    near(restored.jointCoordinates[0].value, 0.25, "state coordinate round trip");
    near(restored.rootPoses[0].pose.z, 3, "state root round trip");
    final badState:AssemblyStateRecord = {
      schemaVersion: state.schemaVersion,
      definition: state.definition,
      jointCoordinates: [{joint: "hinge", value: 2}],
      rootPoses: state.rootPoses
    };
    rejects(() -> AssemblyDefinitionCodec.encodeState(model, badState), "state outside joint limits");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, 99)), "bad definition version");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, "yards")), "invalid definition unit");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null,
      [model.occurrences[0], withOcc(model.occurrences[1], "base")])), "duplicate occurrence ID");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null,
      new AssemblyVector(model.joints[0].axis.x, model.joints[0].axis.y, 0))])),
      "zero joint axis");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null,
      [withJoint(model.joints[0], null, null, null, null, null, withLimits(model.joints[0].limits, 2))])),
      "inverted joint limits");
    final cylModel = withDef(model, AssemblyDefinitionCodec.VERSION, null, null, null, null,
      [withJoint(model.joints[0], null, AssemblyJointType.Prismatic)], null, null, [{
        id: "air",
        joint: "hinge",
        maxEffort: 100.0,
        maxRate: 0.1,
        cylinder: {
          bore: 25.0,
          rod: 10.0,
          stroke: 20.0,
          pressurePa: 600000.0,
          channelA: "valve/coilA",
          extendSign: 1.0,
          control: Pneumatic(100.0, true, true),
          supply: "airSupply"
        }
      }]);
    rejects(() -> AssemblyDefinitionCodec.encode(cylModel),
      "a cylinder block without the cylinder drive kind is invalid");
  }

  public static function homingDependencies():Void {
    final baseModel = definition();
    var model = withDef(baseModel, null, null, null, null,
      baseModel.occurrences.concat([{id: "tool", definition: "body", initialPose: AssemblyFrames.identity()}]),
      [
        withJoint(baseModel.joints[0], null, AssemblyJointType.Prismatic),
        {
          id: "slide",
          type: AssemblyJointType.Prismatic,
          role: AssemblyJointRole.Tree,
          parent: "arm",
          parentConnector: "pin",
          child: "tool",
          childConnector: "pin",
          axis: new AssemblyVector(1.0, 0.0, 0.0),
          limits: {lower: -1.0, upper: 1.0, velocity: null, effort: null},
          defaultValue: 0.0
        }
      ]);
    function withSwitchHome(s:AssemblySwitch, homeAfter:Array<String>):AssemblySwitch return {
      id: s.id,
      joint: s.joint,
      part: s.part,
      connector: s.connector,
      trigger: s.trigger,
      triggerConnector: s.triggerConnector,
      role: s.role,
      side: s.side,
      trip: s.trip,
      hysteresis: s.hysteresis,
      repeatability: s.repeatability,
      seed: s.seed,
      driveJoint: s.driveJoint,
      homeAfter: homeAfter,
      limitOnceReferenced: s.limitOnceReferenced
    };
    final switches:Array<materia.assembly.AssemblyDefinition.AssemblySwitch> = [
      {
        id: "homeLift",
        joint: "hinge",
        part: "base",
        connector: "pin",
        trigger: "arm",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1
      },
      {
        id: "homeSlide",
        joint: "slide",
        part: "arm",
        connector: "pin",
        trigger: "tool",
        triggerConnector: "pin",
        role: "home",
        side: -1,
        trip: -0.1,
        hysteresis: 0.01,
        repeatability: 0.001,
        seed: 1,
        homeAfter: ["hinge"]
      }
    ];
    model = withDef(model, null, null, null, null, null, null, null, null, null, null, false, switches);
    final restored = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(model));
    final restoredSwitches = restored.switches;
    final restoredHomeAfter = (restoredSwitches == null
      || restoredSwitches.length < 2) ? null : restoredSwitches[1].homeAfter;
    check(restoredHomeAfter != null && restoredHomeAfter[0] == "hinge",
      "home dependency survives assembly serialization");
    if (restoredSwitches == null || restoredSwitches.length < 2) throw "Restored assembly lost switches";
    final scoped = AssemblyDefinitionFlattener.copySwitch(restoredSwitches[1], id -> "cell/" + id);
    final scopedHomeAfter = scoped.homeAfter;
    check(scoped.joint == "cell/slide" && scopedHomeAfter != null && scopedHomeAfter[0] == "cell/hinge",
      "included machines scope home dependencies with their joints");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], ["slide"]), switches[1]])),
      "cyclic home dependencies are invalid design data");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], ["missing"]), switches[1]])),
      "home prerequisites must have physical home switches");
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(model, null, null, null, null, null, null, null, null, null,
      null, false, [withSwitchHome(switches[0], []), withSwitchHome(switches[1], ["hinge", "hinge"])])),
      "duplicate home prerequisites are invalid");
  }

  public static function frames():Void {
    final turn = AssemblyFrames.axisMotion(AssemblyJointType.Revolute, new AssemblyVector(0, 0, 1), Math.PI / 2);
    near(turn.qz, Math.sin(Math.PI / 4), "quaternion z component");
    near(turn.qw, Math.cos(Math.PI / 4), "quaternion w component");
    near(turn.qx, 0, "quaternion x component");
    near(turn.qy, 0, "quaternion y component");
    final placed = AssemblyFrames.compose(AssemblyFrames.translation(2, 3, 4), turn);
    final point = AssemblyFrames.transformPoint(placed, 1, 0, 0);
    near(point.x, 2, "composed x");
    near(point.y, 4, "composed y");
    final rotatedVec = AssemblyFrames.transformVector(AssemblyFrames.compose(AssemblyFrames.translation(1e9, -2e9, 3e9),
      turn), 1, 2, 3);
    near(rotatedVec.x, -2, "transformVector x independent of large translation");
    near(rotatedVec.y, 1, "transformVector y independent of large translation");
    near(rotatedVec.z, 3, "transformVector z independent of large translation");
    final childComposed = AssemblyFrames.compose(placed, AssemblyFrames.translation(1, -2, 3));
    near(childComposed.x, 4, "inlined compose x");
    near(childComposed.y, 4, "inlined compose y");
    near(childComposed.z, 7, "inlined compose z");
    final identity = AssemblyFrames.compose(placed, AssemblyFrames.inverse(placed));
    near(identity.x, 0, "inverse x");
    near(identity.y, 0, "inverse y");
    near(identity.qw, 1, "inverse rotation");
    final shifted = AssemblyFrames.translated(placed, 10, -5, 2);
    near(shifted.x, 12, "translated x");
    near(shifted.y, -2, "translated y");
    near(shifted.z, 6, "translated z");
    near(shifted.qz, placed.qz, "translated preserves qz");
    near(shifted.qw, placed.qw, "translated preserves qw");
    near(placed.x, 2, "translated does not mutate input");
    final moved = AssemblyFrames.withTranslation(placed, -1, 0, 9);
    near(moved.x, -1, "withTranslation x");
    near(moved.y, 0, "withTranslation y");
    near(moved.z, 9, "withTranslation z");
    near(moved.qz, placed.qz, "withTranslation preserves qz");
    near(moved.qw, placed.qw, "withTranslation preserves qw");
    near(placed.z, 4, "withTranslation does not mutate input");
    final t = AssemblyFrames.toTransform(placed);
    near(t.x, placed.x, "toTransform x");
    near(t.y, placed.y, "toTransform y");
    near(t.z, placed.z, "toTransform z");
    near(t.qx, placed.qx, "toTransform qx");
    near(t.qy, placed.qy, "toTransform qy");
    near(t.qz, placed.qz, "toTransform qz");
    near(t.qw, placed.qw, "toTransform qw");
    final restored = AssemblyFrames.fromTransform(t);
    near(restored.x, placed.x, "fromTransform x");
    near(restored.y, placed.y, "fromTransform y");
    near(restored.z, placed.z, "fromTransform z");
    near(restored.qz, placed.qz, "fromTransform qz");
    near(restored.qw, placed.qw, "fromTransform qw");
    final inMetres = AssemblyFrames.toTransform(placed, LengthUnit.METRES_PER_MM);
    near(inMetres.x, 0.002, "toTransform mm to m x");
    near(inMetres.y, 0.003, "toTransform mm to m y");
    near(inMetres.z, 0.004, "toTransform mm to m z");
    final backMm = AssemblyFrames.fromTransform(inMetres, LengthUnit.MM_PER_METRE);
    near(backMm.x, 2, "fromTransform m to mm x");
    near(backMm.y, 3, "fromTransform m to mm y");
    near(backMm.z, 4, "fromTransform m to mm z");
    rejects(() -> AssemblyFrames.toTransform(placed, 0.0), "toTransform rejects zero scale");
    rejects(() -> AssemblyFrames.toTransform(placed, -0.001), "toTransform rejects negative scale");
    rejects(() -> AssemblyFrames.fromTransform(t, Math.NaN), "fromTransform rejects NaN scale");
  }

  public static function bodies():Void {
    final frame = AssemblyFrames.identity();
    function joint(id:String, type:AssemblyJointType,
        parent:String, child:String,
        ?role:AssemblyJointRole):materia.assembly.AssemblyDefinition.KinematicJoint return {
          id: id,
          type: type,
          role: role ?? AssemblyJointRole.Tree,
          parent: parent,
          parentConnector: "pin",
          child: child,
          childConnector: "pin",
          axis: new AssemblyVector(0.0, 0.0, 1.0),
          limits: {lower: null, upper: null, velocity: null, effort: null},
          defaultValue: 0.0
        };
    final chain:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "chain",
      lengthUnit: "mm",
      definitions: [{
        id: "body",
        connectors: [{name: "pin", frame: frame}]
      }],
      occurrences: [for (id in [
        "tip",
        "base",
        "plate",
        "arm",
        "spare"
      ]) {
        id: id, definition: "body", initialPose: frame
      }],
      // Listed out of order on purpose: a body's root need not be its first occurrence.
      joints: [
        joint("tip-seat", AssemblyJointType.Fixed, "arm", "tip"),
        joint("plate-seat", AssemblyJointType.Fixed, "base", "plate"),
        joint("hinge", AssemblyJointType.Revolute, "plate", "arm"),
        joint("loop", AssemblyJointType.Revolute, "tip", "base", AssemblyJointRole.Closure)
      ]
    };
    final found = AssemblyBodies.of(chain);
    check(found.length == 3, "fixed joints merge occurrences into bodies");
    final byId = new Map<String, materia.assembly.AssemblyBodies.AssemblyBody>();
    for (body in found) byId.set(body.id, body);
    function named(id:String):materia.assembly.AssemblyBodies.AssemblyBody {
      final body = byId.get(id);
      if (body == null) throw 'missing body "$id"';
      return body;
    }
    check(named("base").occurrences.join(",") == "base,plate" && named("base").parent == null,
      "a body lists its root first and has no parent when nothing carries it");
    check(named("arm").occurrences.join(",") == "arm,tip" && named("arm").parent == "base"
      && named("arm").joint == "hinge" && named("arm").jointType == AssemblyJointType.Revolute,
      "a moving joint separates bodies and names the parent");
    check(named("spare").occurrences.join(",") == "spare" && named("spare").parent == null,
      "an unjoined occurrence is a body of its own");
    check(found[0].id == "arm", "bodies follow the order their first occurrence appears");
    check(AssemblyBodies.displayName("upperArm") == "Upper arm", "camel case words");
    check(AssemblyBodies.displayName("joint1") == "Joint 1", "trailing digits");
    check(AssemblyBodies.displayName("joint12") == "Joint 12", "multi-digit numbers stay together");
    check(AssemblyBodies.displayName("tool/suctionCup") == "Tool › Suction cup", "path segments");
    check(AssemblyBodies.displayName("rack-frame_2") == "Rack frame 2", "separators");
    check(AssemblyBodies.displayName("ARM") == "Arm", "capitals in a row stay one word");
    final roleIds = ["machine/rightHanger1", "machine/railYLeft", "machine/enclosure-seat00-bolt2"];
    final roles = AssemblyBodies.occurrenceLabels(roleIds);
    check(roles.get(roleIds[0]) == "Right hanger 1", "role omits the occurrence path");
    check(roles.get(roleIds[1]) == "Rail Y left", "role splits axis words");
    check(roles.get(roleIds[2]) == "Enclosure seat 00 bolt 2", "role retains local indices");
    check(AssemblyBodies.displayName("XYZDrive") == "Xyz drive", "acronym before a word");
    check(AssemblyBodies.displayName("rail--z_left") == "Rail Z left", "axis words and repeated separators");
    final duplicates = AssemblyBodies.occurrenceLabels(["left/bolt", "right/bolt"]);
    check(duplicates.get("left/bolt") == "Bolt (1)" && duplicates.get("right/bolt") == "Bolt (2)",
      "duplicate sibling roles use short suffixes");
    final normalized = AssemblyBodies.occurrenceLabels(["group/rail-left", "group/railLeft"]);
    check(normalized.get("group/rail-left") == "Rail left (1)"
      && normalized.get("group/railLeft") == "Rail left (2)", "normalized sibling spellings remain distinct");
    final reordered = AssemblyBodies.occurrenceLabels(["right/bolt", "left/bolt"]);
    check(duplicates.get("left/bolt") == reordered.get("left/bolt"), "suffixes do not depend on traversal order");
  }

  /** A home switch that is a limit once referenced: validation, codec round trip and flattening. */
  public static function homeSwitchLimit():Void {
    final switchFrame = AssemblyFrames.identity();
    final switchAssembly:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "home-limit-test",
      lengthUnit: "mm",
      definitions: [{id: "part", connectors: [{name: "a", frame: switchFrame}, {name: "b", frame: switchFrame}]}],
      occurrences: [
        {id: "base", definition: "part", initialPose: switchFrame},
        {id: "carriage", definition: "part", initialPose: switchFrame}
      ],
      joints: [{
        id: "x",
        type: Prismatic,
        role: Tree,
        parent: "base",
        child: "carriage",
        parentConnector: "a",
        childConnector: "a",
        axis: new AssemblyVector(1, 0, 0),
        limits: {lower: 0, upper: 100, velocity: null, effort: null},
        defaultValue: 0
      }],
      switches: [{
        id: "x-home",
        joint: "x",
        part: "base",
        connector: "b",
        trigger: "carriage",
        triggerConnector: "b",
        role: "home",
        side: -1,
        trip: 0.0,
        hysteresis: 0.5,
        repeatability: 0.05,
        seed: 7,
        limitOnceReferenced: true
      }]
    };
    final decodedSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    final decodedSwitches = decodedSwitchAssembly.switches;
    check(decodedSwitches != null && decodedSwitches.length == 1 && decodedSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionCodec round trip");
    final flatSwitchAssembly = AssemblyDefinitionFlattener.flatten(decodedSwitchAssembly);
    final flatSwitches = flatSwitchAssembly.switches;
    check(flatSwitches != null && flatSwitches.length == 1 && flatSwitches[0].limitOnceReferenced == true,
      "limitOnceReferenced survives AssemblyDefinitionFlattener");
    var badSwitchAssembly = AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(switchAssembly));
    final badSwitches = badSwitchAssembly.switches;
    if (badSwitches != null) {
      final sw0 = badSwitches[0];
      badSwitchAssembly = withDef(badSwitchAssembly, null, null, null, null, null, null, null, null, null, null,
        false, [{
          id: sw0.id,
          joint: sw0.joint,
          part: sw0.part,
          connector: sw0.connector,
          trigger: sw0.trigger,
          triggerConnector: sw0.triggerConnector,
          role: "limit",
          side: sw0.side,
          trip: sw0.trip,
          hysteresis: sw0.hysteresis,
          repeatability: sw0.repeatability,
          seed: sw0.seed,
          driveJoint: sw0.driveJoint,
          homeAfter: sw0.homeAfter,
          limitOnceReferenced: sw0.limitOnceReferenced
        }]);
    }
    rejects(() -> AssemblyDefinitionCodec.validate(badSwitchAssembly),
      "non-home switch cannot declare limitOnceReferenced");
  }

  static function withCyl(c:AssemblyCylinderDrive, ?bore:Float, ?pressurePa:Float, ?channelB:String,
      clearChannelB:Bool = false, ?extendSign:Float,
      ?control:materia.assembly.AssemblyDefinition.AssemblyCylinderControl,
      ?supply:String):AssemblyCylinderDrive return {
        bore: bore ?? c.bore,
        rod: c.rod,
        stroke: c.stroke,
        pressurePa: pressurePa ?? c.pressurePa,
        channelA: c.channelA,
        channelB: clearChannelB ? null : (channelB ?? c.channelB),
        extendSign: extendSign ?? c.extendSign,
        control: control ?? c.control,
        supply: supply ?? c.supply
      };

  static function withActuator(a:AssemblyActuator, ?drive:String, clearDrive:Bool = false, ?maxRate:Float,
      ?cylinder:AssemblyCylinderDrive):AssemblyActuator return {
        id: a.id,
        joint: a.joint,
        drive: clearDrive ? null : (drive ?? a.drive),
        maxEffort: a.maxEffort,
        maxRate: maxRate ?? a.maxRate,
        cylinder: cylinder ?? a.cylinder,
        encoder: a.encoder,
        encoderCounts: a.encoderCounts,
        fullStepsPerRevolution: a.fullStepsPerRevolution,
        gearEfficiency: a.gearEfficiency,
        gearRatio: a.gearRatio,
        gearStiffness: a.gearStiffness,
        holdingTorque: a.holdingTorque,
        maxSpeed: a.maxSpeed,
        maxStepRate: a.maxStepRate,
        microsteps: a.microsteps,
        peakTorque: a.peakTorque,
        positionLoopRate: a.positionLoopRate,
        processVelocity: a.processVelocity,
        ratedSpeed: a.ratedSpeed,
        ratedTorque: a.ratedTorque,
        rotorInertia: a.rotorInertia,
        servoBandwidthHz: a.servoBandwidthHz,
        servoDamping: a.servoDamping,
        servoDampingRatio: a.servoDampingRatio,
        servoEncoderPlacement: a.servoEncoderPlacement,
        servoStiffness: a.servoStiffness,
        torqueSpeed: a.torqueSpeed,
        brake: a.brake,
        assumed: a.assumed,
        assumptions: a.assumptions
      };

  static function hydraulicDefinition():AssemblyDefinition {
    final base = definition();
    return withDef(base, null, "hydraulic-reference", null, null, null,
      [withJoint(base.joints[0], null, AssemblyJointType.Prismatic, null, null, null,
      withLimits(base.joints[0].limits, 0, 100))], null, null, [{
        id: "ram",
        joint: "hinge",
        drive: "cylinder",
        maxEffort: 201061.92982974676,
        maxRate: 80,
        cylinder: {
          bore: 160,
          rod: 100,
          stroke: 100,
          pressurePa: 10e6,
          channelA: "valve/coilA",
          channelB: "valve/coilB",
          extendSign: 1,
          control: Hydraulic(80, 8, 70, 68.5),
          supply: "hydraulicSupply"
        }
      }]);
  }

  static function rejectHydraulic(change:(AssemblyCylinderDrive) -> AssemblyCylinderDrive, message:String):Void {
    final model = hydraulicDefinition();
    final actuators = model.actuators;
    final hydraulic = actuators == null || actuators.length == 0 ? null : actuators[0].cylinder;
    if (actuators == null || hydraulic == null) throw "Missing hydraulic fixture data";
    final badModel = withDef(model, null, null, null, null, null, null, null, null,
      [withActuator(actuators[0], null, false, null, change(hydraulic))]);
    rejects(() -> AssemblyDefinitionCodec.encode(badModel), message);
  }

  public static function hydraulic():Void {
    final model = hydraulicDefinition();
    final encoded = AssemblyDefinitionCodec.encode(model);
    final restored = AssemblyDefinitionCodec.decode(encoded);
    final restoredActuators = restored.actuators;
    if (restoredActuators == null || restoredActuators.length == 0) throw "Hydraulic round trip lost actuators";
    final h = restoredActuators[0].cylinder;
    if (h == null) throw "Hydraulic round trip lost its typed drive";
    check(restored.schemaVersion == AssemblyDefinitionCodec.VERSION && restoredActuators[0].drive == "cylinder",
      "current cylinder format");
    near(h.bore, 160, "hydraulic bore round trip");
    near(h.rod, 100, "hydraulic rod round trip");
    near(h.stroke, 100, "hydraulic stroke round trip");
    near(h.pressurePa, 10e6, "hydraulic pressure round trip");
    switch h.control {
      case Hydraulic(approach, working, back, change):
        near(approach, 80, "hydraulic approach speed round trip");
        near(working, 8, "hydraulic working speed round trip");
        near(back, 70, "hydraulic return speed round trip");
        near(change, 68.5, "hydraulic change point round trip");
      case Pneumatic(_, _, _):
        throw "Hydraulic round trip changed its control";
    }
    near(h.extendSign, 1, "hydraulic extension sign round trip");
    check(h.supply == "hydraulicSupply", "hydraulic supply round trip");
    final copy = AssemblyDefinitionFlattener.copyActuator(restoredActuators[0], "press/ram", "press/hinge", "press/");
    final copied = copy.cylinder;
    if (copied == null) throw "Hydraulic copy lost its drive";
    check(copied.channelA == "press/valve/coilA" && copied.channelB == "press/valve/coilB"
      && copied.supply == "press/hydraulicSupply",
      "hydraulic channels and supply follow nested member scope");
    final detachedCopy = withCyl(copied, null, 1);
    _ = detachedCopy;
    near(h.pressurePa, 10e6, "hydraulic copies own their data");
    final nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "cell",
      lengthUnit: "mm",
      definitions: [],
      occurrences: [{id: "press", definition: model.id, assembly: model.id, initialPose: AssemblyFrames.identity()}],
      joints: [],
      assemblies: [{
        id: model.id,
        definitions: model.definitions,
        occurrences: model.occurrences,
        joints: model.joints,
        actuators: model.actuators
      }]
    };
    final flat =
      AssemblyDefinitionFlattener.flatten(AssemblyDefinitionCodec.decode(AssemblyDefinitionCodec.encode(nested)));
    final flatActuators = flat.actuators;
    if (flatActuators == null || flatActuators.length == 0) throw "Flattening lost hydraulic actuators";
    check(flatActuators[0].joint == "press/hinge", "nested hydraulic joint scope");
    final flatDrive = flatActuators[0].cylinder;
    if (flatDrive == null) throw "Flattening lost hydraulic data";
    check(flatDrive.channelA == "press/valve/coilA" && flatDrive.channelB == "press/valve/coilB"
      && flatDrive.supply == "press/hydraulicSupply",
      "nested hydraulic valve channels and supply scope");
    final fixture = "fixtures/hydraulic-assembly.json";
    if (std.process.Environment.variable("PROJECTKIT_WRITE_FIXTURES") == "1") {
      std.fs.Files.writeText(fixture,
        encoded + "\n").unwrap();
    }
    check(AssemblyDefinitionCodec.encode(AssemblyDefinitionCodec.decode(std.fs.Files.readText(fixture).unwrap()))
      == encoded,
      "hydraulic fixture is generated by the current codec");
    for (version in 3...AssemblyDefinitionCodec.VERSION) {
      final old = withDef(hydraulicDefinition(), version);
      rejects(() -> AssemblyDefinitionCodec.encode(old), "old assembly definition rejected");
    }
    rejectHydraulic(c -> withCyl(c, 100), "hydraulic rod consumes its bore");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 0, 70, 68.5)),
      "zero hydraulic working speed");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, 70, 101)),
      "hydraulic change point past stroke");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, 70, -1)),
      "negative hydraulic change point");
    rejectHydraulic(c -> withCyl(c, null, -1), "negative hydraulic pressure");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, Hydraulic(80, 8, Math.NaN, 68.5)),
      "nonfinite hydraulic return speed");
    rejectHydraulic(c -> withCyl(c, null, null, null, true), "a hydraulic valve needs both coils");
    rejectHydraulic(c -> withCyl(c, null, null, c.channelA), "hydraulic coils share a channel");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, 0), "invalid hydraulic direction");
    rejectHydraulic(c -> withCyl(c, null, null, null, false, null, null, ""), "missing cylinder supply");
    final passiveBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(passiveBase, null, null, null, null, null,
      [withJoint(passiveBase.joints[0], null, null, null, null, null, null, null, true)])),
      "passive ram cannot have a hydraulic actuator");
    final rotatingBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(rotatingBase, null, null, null, null, null,
      [withJoint(rotatingBase.joints[0], null, AssemblyJointType.Revolute)])), "hydraulic joint cannot rotate");
    final wrongKindBase = hydraulicDefinition();
    final wrongActuators = wrongKindBase.actuators;
    if (wrongActuators != null) {
      rejects(() -> AssemblyDefinitionCodec.encode(withDef(wrongKindBase, null, null, null,
        null, null, null, null, null, [withActuator(wrongActuators[0], "servo")])),
        "hydraulic data cannot describe an electric drive");
    }
    final untypedBase = hydraulicDefinition();
    final untypedActuators = untypedBase.actuators;
    if (untypedActuators != null) {
      rejects(() -> AssemblyDefinitionCodec.encode(withDef(untypedBase, null, null, null,
        null, null, null, null, null, [withActuator(untypedActuators[0], null, true)])),
        "hydraulic data needs a declared drive kind");
    }
    final shortGuideBase = hydraulicDefinition();
    rejects(() -> AssemblyDefinitionCodec.encode(withDef(shortGuideBase, null, null, null, null, null,
      [withJoint(shortGuideBase.joints[0], null, null, null, null, null,
      withLimits(shortGuideBase.joints[0].limits, null, 99))])), "hydraulic stroke differs from guide travel");
    final lowCeilingBase = hydraulicDefinition();
    final lowActuators = lowCeilingBase.actuators;
    if (lowActuators != null) {
      rejects(() -> AssemblyDefinitionCodec.encode(withDef(lowCeilingBase, null, null, null,
        null, null, null, null, null, [withActuator(lowActuators[0], null, false, 79)])),
        "hydraulic phase speed exceeds ceiling");
    }
  }
}
