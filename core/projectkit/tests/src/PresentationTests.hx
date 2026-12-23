import materia.assembly.AssemblyRecord.AssemblyFrame;
import std.wire.WireFailure;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyFrames;
import materia.presentation.AssemblyPresentation;
import materia.presentation.PresentationCodec;
import materia.presentation.PresentationEvaluator;
import materia.presentation.PresentationEvaluator.PresentationCursor;

class PresentationTests {
  static var assertions = 0;
  static function check(value:Bool, message:String):Void {
    assertions++;
    if (!value) throw message;
  }
  static function rejects(action:Void->Void):Void {
    var rejected = false;
    try action() catch (_:Exception) rejected = true;
    check(rejected, "Invalid presentation accepted");
  }
  static function signature(frame:materia.presentation.PresentationEvaluator.PresentationFrame):String {
    var ids = [for (id in frame.poses.keys()) id];
    std.Comparison.sort(ids);
    var values:Array<String> = [];
    for (id in ids) {
      var item = frame.poses.get(id);
      if (item == null) throw "Missing pose";
      values.push(id + ":" + item.x + ":" + item.y + ":" + item.z + ":" + '${frame.visibility.get(id)}');
    }
    return values.join("|") + ":" + frame.highlight.join(",") + ":" + frame.evidence;
  }
  static function pose(frame:materia.presentation.PresentationEvaluator.PresentationFrame):materia.assembly
    .AssemblyRecord.AssemblyFrame {
    var value = frame.poses.get("unit/a");
    if (value == null) throw "Missing pose";
    return value;
  }
  static function withPres(p:AssemblyPresentation, ?schemaVersion:Int, ?defaultView:String,
      ?views:Array<PresentationView>, ?explode:Array<ExplodeOffset>,
      ?procedures:Array<Procedure>):AssemblyPresentation return {
        schemaVersion: schemaVersion ?? p.schemaVersion,
        definition: p.definition,
        defaultView: defaultView ?? p.defaultView,
        views: views ?? p.views,
        explode: explode ?? p.explode,
        procedures: procedures ?? p.procedures
      };

  static function withScene(s:materia.project.SceneArtifact.SceneArtifactData,
      ?parts:Array<materia.project.SceneArtifact.SceneArtifactPart>,
      ?assemblyDefinition:Null<AssemblyDefinition>, clearDef:Bool = false,
      ?presentation:AssemblyPresentation):materia.project.SceneArtifact.SceneArtifactData return {
        sheets: s.sheets,
        lengthUnit: s.lengthUnit,
        metresPerUnit: s.metresPerUnit,
        parts: parts ?? s.parts,
        assemblyDefinition: clearDef ? null : (assemblyDefinition ?? s.assemblyDefinition),
        assemblyState: s.assemblyState,
        presentation: presentation ?? s.presentation,
        recipeDocument: s.recipeDocument,
        recipeDiagnostics: s.recipeDiagnostics,
        machining: s.machining,
        mobileBase: s.mobileBase,
        missions: s.missions,
        robotTools: s.robotTools,
        robotSensors: s.robotSensors,
        machineMotion: s.machineMotion,
        controllers: s.controllers,
        signals: s.signals,
        project: s.project,
        printing: s.printing,
        wireCutting: s.wireCutting
      };

  static function withPart(p:materia.project.SceneArtifact.SceneArtifactPart,
      ?indexCount:Int):materia.project.SceneArtifact.SceneArtifactPart return {
        id: p.id,
        name: p.name,
        closed: p.closed,
        red: p.red,
        green: p.green,
        blue: p.blue,
        appearance: p.appearance,
        materialId: p.materialId,
        materialDensity: p.materialDensity,
        materialSpec: p.materialSpec,
        volume: p.volume,
        centerOfMass: p.centerOfMass,
        inertia: p.inertia,
        physicalMassKg: p.physicalMassKg,
        physicalMassDeclared: p.physicalMassDeclared,
        physicalInertiaKgM2: p.physicalInertiaKgM2,
        vertexCount: p.vertexCount,
        indexCount: indexCount ?? p.indexCount,
        vertices: p.vertices,
        normals: p.normals,
        indices: p.indices,
        edgeSegments: p.edgeSegments,
        edgeIds: p.edgeIds,
        faceRanges: p.faceRanges,
        faceDescriptors: p.faceDescriptors,
        threads: p.threads,
        details: p.details
      };

  static function withExplode(e:ExplodeOffset, ?direction:AssemblyVector, ?distance:Float,
      ?stage:Int):ExplodeOffset return {
        select: e.select,
        direction: direction ?? e.direction,
        distance: distance ?? e.distance,
        stage: stage ?? e.stage
      };

  static function withView(v:PresentationView, ?visibility:Array<VisibilityRule>,
      ?sections:Array<SectionPlane>, ?source:PresentationSource):PresentationView
    return new PresentationView(v.id, v.label, v.camera, visibility ?? v.visibility, sections ?? v.sections,
      v.explode, source ?? v.source);

  static function withProcMotion(p:AssemblyPresentation, motion:PresentationMotion,
      ?source:PresentationSource):AssemblyPresentation {
    var proc = p.procedures[0];
    var step0 = proc.steps[0];
    var leaf:PartSelector = {occurrence: "unit/a", subtree: false};
    return withPres(p, null, null, null, null, [{
      id: proc.id,
      label: proc.label,
      kind: proc.kind,
      start: proc.start,
      source: source ?? proc.source,
      steps: [
        {
          id: step0.id,
          title: step0.title,
          instruction: step0.instruction,
          highlight: step0.highlight,
          view: step0.view,
          action: Remove(leaf, motion)
        },
        proc.steps[1]
      ]
    }].concat(p.procedures.slice(1)));
  }

  static function rigidGroups(definition:AssemblyDefinition):Void {
    var a:PartSelector = {occurrence: "unit/a",
      subtree: false},
      b:PartSelector = {occurrence: "unit/b", subtree: false};
    var path:PresentationMotion = {
      path: [new AssemblyVector(0, 0, 0), new AssemblyVector(0, 10, 0)],
      evidence: Checked("swept-removal", Passed, "geometry", "group report")
    };
    var members:Array<PartMotion> = [{select: a, motion: path}, {select: b, motion: path}];
    var baseProc:Procedure = {
      id: "group",
      label: "Rigid group",
      kind: Disassembly,
      start: Assembled,
      source: Generated("test"),
      steps: [{
        id: "withdraw",
        title: "Withdraw group",
        instruction: "Move together",
        highlight: [a, b],
        action: RemoveGroup(members)
      }]
    };
    var record = withPres(materia.presentation.Presentations.assembled(definition), null, null, null, null,
      [baseProc]);
    record = PresentationCodec.decode(definition, PresentationCodec.encode(definition, record));
    check(materia.presentation.StepMotions.members(record.procedures[0].steps[0].action).length == 2,
      "Rigid group survives wire round trip");
    var poses = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (id in ["unit/a", "unit/b"]) poses.set(id, AssemblyFrames.identity());
    var cursor = PresentationEvaluator.reset(record);
    cursor = new PresentationCursor(cursor.view, cursor.explode, "group", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 0.5);
    function y(frame:materia.presentation.PresentationEvaluator.PresentationFrame, id:String):Float {
      var pose = frame.poses.get(id);
      if (pose == null) throw "Missing group pose";
      return pose.y;
    }
    var frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(y(frame, "unit/a") == 5 && y(frame, "unit/b") == 5, "Rigid group moves all members together");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 0);
    frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(frame.visibility.get("unit/a") == Hidden && frame.visibility.get("unit/b") == Hidden,
      "Rigid group completes atomically");
    var reverse = materia.presentation.Procedures.reverse(record.procedures[0], "install", "Install group", []);
    record = withPres(record, null, null, null, null, record.procedures.concat([reverse]));
    cursor = new PresentationCursor(cursor.view, cursor.explode, "install", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(y(frame, "unit/a") == 10 && y(frame, "unit/b") == 10, "Reversed group starts at its withdrawal endpoint");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(frame.visibility.get("unit/a") == Shown && frame.visibility.get("unit/b") == Shown,
      "Reversed group installs all members");
    function withGroupAction(action:StepAction, ?source:PresentationSource):AssemblyPresentation {
      var step = baseProc.steps[0];
      return withPres(record, null, null, null, null, [{
        id: baseProc.id,
        label: baseProc.label,
        kind: baseProc.kind,
        start: baseProc.start,
        source: source ?? baseProc.source,
        steps: [{
          id: step.id,
          title: step.title,
          instruction: step.instruction,
          highlight: step.highlight,
          view: step.view,
          action: action
        }]
      }]);
    }
    rejects(() -> PresentationCodec.validate(definition, withGroupAction(RemoveGroup([]))));
    rejects(() -> PresentationCodec.validate(definition, withGroupAction(RemoveGroup([members[0], members[0]]))));
    var blockedMembers:Array<PartMotion> = [
      members[0],
      {select: b, motion: {path: path.path, evidence: Checked("checker", Failed, "geometry", "blocked")}}
    ];
    record = withGroupAction(RemoveGroup(blockedMembers));
    cursor = new PresentationCursor(cursor.view, cursor.explode, "group", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 1);
    frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(frame.evidence == "Failed" && y(frame, "unit/a") == 0 && y(frame, "unit/b") == 0,
      "One failed member blocks the entire rigid group");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    frame = PresentationEvaluator.evaluate(definition, poses, record, cursor, "geometry");
    check(frame.visibility.get("unit/a") == Shown && frame.visibility.get("unit/b") == Shown,
      "Failed group cannot be hidden by a completed cursor");
    rejects(() -> PresentationCodec.validate(definition, withGroupAction(RemoveGroup(blockedMembers), Authored)));
  }
  public static function run():Void {
    var definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "test",
      definitions: [{id: "part", connectors: []}],
      occurrences: [
        {id: "unit/a", definition: "part", initialPose: AssemblyFrames.identity()},
        {id: "unit/b", definition: "part", initialPose: AssemblyFrames.identity()}
      ],
      joints: []
    };
    var select:PartSelector = {occurrence: "unit", subtree: true};
    var leaf:PartSelector = {occurrence: "unit/a", subtree: false};
    var motion:PresentationMotion = {
      path: [new AssemblyVector(0, 0, 0), new AssemblyVector(0, 5, 0)],
      evidence: Checked("checker", Failed, "geometry", "report")
    };
    var value:AssemblyPresentation = {
      schemaVersion: 1,
      definition: "test",
      defaultView: "assembled",
      views: [new materia.presentation.AssemblyPresentation.PresentationView("assembled", "Assembled",
        Frame([select], 0, 0, 1), [], [], 0)],
      explode: [
        {select: select, direction: new AssemblyVector(1, 0, 0), distance: 10, stage: 1},
        {select: leaf, direction: new AssemblyVector(0, 1, 0), distance: 20, stage: 2}
      ],
      procedures: [{
        id: "remove",
        label: "Remove",
        kind: Disassembly,
        start: Assembled,
        steps: [
          {id: "a", title: "Remove A", instruction: "Withdraw A", highlight: [leaf], action: Remove(leaf, motion)},
          {id: "b", title: "Note", instruction: "Inspect", highlight: [], action: Note}
        ]
      }]
    };
    var compiled = new materia.presentation.CompiledPresentation(definition, value);
    var compiledCursor = PresentationEvaluator.reset(value);
    var compiledPoses:Map<String, materia.assembly.AssemblyRecord.AssemblyFrame> = [];
    for (occurrence in definition.occurrences) compiledPoses.set(occurrence.id, occurrence.initialPose);
    check(signature(compiled.evaluate(compiledPoses, compiledCursor, "geometry"))
      == signature(PresentationEvaluator.evaluate(definition, compiledPoses, value, compiledCursor, "geometry")),
      "compiled and boundary-validated presentation evaluation agree");
    var badView = withPres(value, null, "missing");
    check(compiled.evaluate(compiledPoses, compiledCursor, "geometry").view == "assembled",
      "compiled presentation snapshots authoring data");
    rejects(() -> new materia.presentation.CompiledPresentation(definition, badView));
    nestedComposition(value);
    rigidGroups(definition);
    var engineering = AssemblyDefinitionCodec.encode(definition);
    var baseScene = @:privateAccess ProjectKitTests.sceneData();
    var candidate = materia.project.MeshClosure.declare(baseScene.parts[0]);
    check(candidate.closed == true, "A checked closed mesh can explicitly declare caps");
    rejects(() -> materia.project.MeshClosure.validate(withPart(candidate, candidate.indexCount - 3)));
    var corner = candidate.indices.getInt32(0), other = candidate.indices.getInt32(4);
    candidate.indices.setInt32(0, other);
    candidate.indices.setInt32(4, corner);
    rejects(() -> materia.project.MeshClosure.validate(candidate));
    candidate.indices.setInt32(0, corner);
    candidate.indices.setInt32(4, other);
    var sceneParts = baseScene.parts.copy();
    sceneParts[0] = candidate;
    var scene = withScene(baseScene, sceneParts, definition, false, value);
    var fingerprint = materia.presentation.PresentationGeometry.fingerprint(scene);
    var bumpedExplode = withPres(value, null, null, null,
      [withExplode(value.explode[0], null, value.explode[0].distance + 1), value.explode[1]]);
    check(materia.presentation.PresentationGeometry.fingerprint(withScene(scene, null, null, false, bumpedExplode))
      == fingerprint,
      "Presentation edits do not change the geometry fingerprint");
    var vertex = scene.parts[0].vertices.get(0);
    scene.parts[0].vertices.set(0, vertex ^ 1);
    check(materia.presentation.PresentationGeometry.fingerprint(scene) != fingerprint,
      "Mesh changes invalidate evidence fingerprints");
    scene.parts[0].vertices.set(0, vertex);
    var bytes = materia.project.SceneArtifact.encode(scene);
    var decodedScene = materia.project.SceneArtifact.decode(bytes);
    var decodedPresentation = decodedScene.presentation;
    if (decodedPresentation == null) throw "Scene lost presentation";
    check(PresentationCodec.encode(definition, decodedPresentation) == PresentationCodec.encode(definition, value),
      "Scene presentation round trip");
    check(decodedScene.parts[0].closed == true, "Closed boundary declaration survives the scene artifact");
    check(materia.project.SceneArtifact.encode(decodedScene).compare(bytes) == 0, "Scene re-encodes identically");
    rejects(() -> materia.project.SceneArtifact.encode(withScene(scene, null, null, true)));
    var encoded = PresentationCodec.encode(definition, value);
    var viewObject = materia.project.CanonicalJson.toJsonValue(value.views[0]).asObject();
    check(viewObject != null && !viewObject.has("$haxeonObservableState"),
      "Observable wire source stays out of reflected presentation fields");
    var encodedView = std.wire.JsonWire.encode(value.views[0]);
    check(encodedView.indexOf("haxeonObservableState") < 0,
      "Observable wire source stays out of presentation JSON");
    var decodedView:materia.presentation.AssemblyPresentation.PresentationView =
      switch std.wire.JsonWire.decode<materia.presentation.AssemblyPresentation.PresentationView>(encodedView) {
        case Ok(decoded): decoded;
        case Err(error): throw new WireFailure(error);
      };
    check(std.wire.JsonWire.encode(decodedView) == encodedView,
      "Observable presentation view round trip is byte-stable");
    check(PresentationCodec.encode(definition, PresentationCodec.decode(definition, encoded)) == encoded,
      "Presentation round trip");
    var poses = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    for (part in definition.occurrences) poses.set(part.id, AssemblyFrames.identity());
    var cursor = PresentationEvaluator.reset(value);
    cursor = new PresentationCursor(cursor.view, 0.5, cursor.procedure, cursor.step, cursor.progress);
    var frame = PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry");
    check(pose(frame).x == 10 && pose(frame).y == 0, "First explode stage");
    cursor = new PresentationCursor(cursor.view, 1, cursor.procedure, cursor.step, cursor.progress);
    frame = PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry");
    check(pose(frame).x == 10 && pose(frame).y == 20, "Nested explode offsets compose");
    poses.set("unit", AssemblyFrames.turnY(Math.PI / 2));
    var turnedValue = withPres(value, null, null, null,
      [value.explode[0], withExplode(value.explode[1], new AssemblyVector(1, 0, 0))]);
    frame = PresentationEvaluator.evaluate(definition, poses, turnedValue, cursor, "geometry");
    check(Math.abs(pose(frame).x - 10) < 1e-8 && Math.abs(pose(frame).z + 20) < 1e-8,
      "Child explode follows rotated parent frame");
    poses.remove("unit");
    var visValue = withPres(value, null, null,
      [withView(value.views[0], [{select: select, mode: Hidden}, {select: leaf, mode: Transparent}])]);
    frame = PresentationEvaluator.evaluate(definition, poses, visValue, cursor, "geometry");
    check(frame.visibility.get("unit/a") == Transparent && frame.visibility.get("unit/b") == Hidden,
      "Ordered visibility overrides");
    var secValue = withPres(value, null, null,
      [withView(value.views[0], [], [{
        occurrence: "unit/a",
        point: new AssemblyVector(1, 2, 3),
        normal: new AssemblyVector(0, 1, 0)
      }])]);
    frame = PresentationEvaluator.evaluate(definition, poses, secValue, cursor, "geometry");
    check(frame.sections[0].point.x == 11 && frame.sections[0].point.y == 22, "Section follows displayed occurrence");
    var original = poses.get("unit/a");
    if (original == null) throw "Missing input pose";
    check(original.x == 0, "Solved poses are immutable");
    cursor = new PresentationCursor(cursor.view, cursor.explode, "remove", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, 0, cursor.procedure, cursor.step, cursor.progress);
    frame = PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry");
    check(frame.evidence == "Failed", "Negative evidence is visible");
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "changed").evidence == "Stale",
      "Changed geometry invalidates evidence");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 1);
    check(pose(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry")).y == 0,
      "Failed motion stays at its starting pose");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Shown,
      "Failed withdrawal is never hidden as completed");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step, 0);
    var passedMotion:PresentationMotion = {
      path: motion.path,
      evidence: Checked("checker", Passed, "geometry", "report")
    };
    value = withProcMotion(value, passedMotion);
    var fresh = signature(PresentationEvaluator.evaluate(definition,
      poses,
      value,
      PresentationEvaluator.reset(value),
      "geometry"));
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Hidden,
      "Completed removal");
    var forward = signature(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry"));
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 2, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, cursor.step - 1, cursor.progress);
    check(signature(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry")) == forward,
      "Previous equals direct fold");
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Hidden,
      "Previous recomputes fold");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Shown,
      "Restart restores assembly");
    cursor = new PresentationCursor(cursor.view, 1, cursor.procedure, cursor.step, cursor.progress);
    check(pose(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry", true)).x == 0,
      "Playback suppresses display motion");
    check(signature(PresentationEvaluator.evaluate(definition,
      poses, value, PresentationEvaluator.reset(value), "geometry")) == fresh,
      "Reset equals fresh open");
    check(AssemblyDefinitionCodec.encode(definition) == engineering,
      "Presentation leaves engineering definition byte-identical");
    var reversed = materia.presentation.Procedures.reverse(value.procedures[0], "install", "Install", []);
    check(reversed.start == Disassembled && reversed.kind == Assembly, "Explicit reverse procedure start and kind");
    switch reversed.steps[1].action {
      case Install(_, _):
      case _:
        throw "Reverse removal is an installation";
    }
    var revStep = reversed.steps[1];
    var revEdited:ProcedureStep = {
      id: revStep.id,
      title: revStep.title,
      instruction: "Replacement instruction",
      highlight: revStep.highlight,
      view: revStep.view,
      action: revStep.action
    };
    _ = revEdited;
    check(value.procedures[0].steps[0].instruction == "Withdraw A", "Reverse owns its records");
    value = withPres(value, null, null, null, null, value.procedures.concat([reversed]));
    cursor = new PresentationCursor(cursor.view, 0, cursor.procedure, cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, "install", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Hidden,
      "Disassembled starts removed");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 2, cursor.progress);
    check(PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").visibility.get("unit/a")
      == Shown,
      "Installation restores part");
    rejects(() -> PresentationCodec.validate(definition, withPres(value, 2)));
    rejects(() -> PresentationCodec.validate(definition, withPres(value, null, "missing")));
    rejects(() -> PresentationCodec.validate(definition, withPres(value, null, null, null,
      [withExplode(value.explode[0], null, null, 0), value.explode[1]])));
    rejects(() -> PresentationCodec.validate(definition, withPres(value, null, null,
      [withView(value.views[0], [{select: {occurrence: "missing", subtree: false}, mode: Hidden}])])));
    rejects(() -> PresentationCodec.resolve(definition, {occurrence: "uni", subtree: true}));
    rejects(() -> PresentationCodec.validate(definition, withPres(value, null, null,
      [withView(value.views[0], null, null, Generated(""))])));
    var authoredView = withView(value.views[0], null, null, Authored);
    rejects(() -> PresentationCodec.validate(definition, withPres(value, null, null, [authoredView, authoredView])));
    rejects(() -> PresentationCodec.validate(definition, withProcMotion(value, passedMotion, Authored)));
    var illustrativeMotion:PresentationMotion = {path: motion.path, evidence: Illustrative};
    var illustrative = withProcMotion(value, illustrativeMotion, Authored);
    var authored = PresentationCodec.decode(definition, PresentationCodec.encode(definition, illustrative));
    check((switch (authored.procedures[0].source) {
      case Authored: true;
      default: false;
    }), "Authored procedure source round trip");
    var nanMotion:PresentationMotion = {
      path: [motion.path[0], new AssemblyVector(Math.NaN, motion.path[1].y, motion.path[1].z)],
      evidence: Illustrative
    };
    rejects(() -> PresentationCodec.validate(definition, withProcMotion(value, nanMotion, Authored)));
    var emptyFpMotion:PresentationMotion = {path: motion.path, evidence: Checked("checker", Passed, "", "report")};
    rejects(() -> PresentationCodec.validate(definition, withProcMotion(value, emptyFpMotion, Generated("test"))));
    jointFold();
    println('Presentation tests passed ($assertions assertions)');
  }
  static function nestedComposition(value:AssemblyPresentation):Void {
    var a = AssemblyFrames.translation(1, 0, 0), b = AssemblyFrames.translation(0, 0, 1);
    var definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "test",
      definitions: [],
      occurrences: [{
        id: "unit",
        definition: "module",
        assembly: "module",
        initialPose: AssemblyFrames.translation(100, 0, 0)
      }],
      joints: [],
      assemblies: [{
        id: "module",
        definitions: [{id: "part", connectors: []}],
        occurrences: [{id: "a", definition: "part", initialPose: a}, {id: "b", definition: "part", initialPose: b}],
        joints: []
      }]
    };
    var baseGroup = AssemblyFrames.turnY(Math.PI / 2);
    var group:materia.assembly.AssemblyRecord.AssemblyFrame = new AssemblyFrame(100, baseGroup.y, baseGroup.z,
      baseGroup.qx, baseGroup.qy, baseGroup.qz, baseGroup.qw);
    var solved = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    solved.set("unit/a", AssemblyFrames.compose(group, a));
    solved.set("unit/b", AssemblyFrames.compose(group, b));
    var cursor = PresentationEvaluator.reset(value);
    cursor = new PresentationCursor(cursor.view, 1, cursor.procedure, cursor.step, cursor.progress);
    var turnedValue = withPres(value, null, null, null,
      [value.explode[0], withExplode(value.explode[1], new AssemblyVector(1, 0, 0))]);
    var frame = PresentationEvaluator.evaluate(definition, solved, turnedValue, cursor, "geometry");
    check(Math.abs(pose(frame).x - 110) < 1e-8 && Math.abs(pose(frame).z + 21) < 1e-8,
      "Nested assembly offsets recover the solved parent scope from flattened poses");
  }
  static function jointFold():Void {
    var definition:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "joints",
      definitions: [{id: "part", connectors: [{name: "pin", frame: AssemblyFrames.identity()}]}],
      occurrences: [
        {id: "base", definition: "part", initialPose: AssemblyFrames.identity()},
        {id: "jaw", definition: "part", initialPose: AssemblyFrames.identity()}
      ],
      joints: [{
        id: "open",
        type: "prismatic",
        role: "tree",
        parent: "base",
        parentConnector: "pin",
        child: "jaw",
        childConnector: "pin",
        axis: new AssemblyVector(1, 0, 0),
        defaultValue: 0,
        limits: {lower: null, upper: null, velocity: null, effort: null}
      }]
    };
    var value:AssemblyPresentation = {
      schemaVersion: 1,
      definition: "joints",
      defaultView: "assembled",
      views: [new materia.presentation.AssemblyPresentation.PresentationView("assembled", "Assembled", Frame([{
        occurrence: "base",
        subtree: false
      }], 0, 0, 1), [], [], 0)],
      explode: [],
      procedures: [{
        id: "service",
        label: "Service",
        kind: Service,
        start: Assembled,
        steps: [
          {
            id: "open",
            title: "Open",
            instruction: "Open jaws",
            highlight: [],
            action: SetJoints([{joint: "open", value: 5}])
          },
          {id: "inspect", title: "Inspect", instruction: "Inspect jaws", highlight: [], action: Note}
        ]
      }]
    };
    var poses = new Map<String, materia.assembly.AssemblyRecord.AssemblyFrame>();
    poses.set("base", AssemblyFrames.identity());
    poses.set("jaw", AssemblyFrames.identity());
    var cursor = PresentationEvaluator.reset(value);
    cursor = new PresentationCursor(cursor.view, cursor.explode, "service", cursor.step, cursor.progress);
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 1, cursor.progress);
    var state:materia.assembly.AssemblyDefinition.AssemblyStateRecord = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      definition: definition.id,
      jointCoordinates: [{joint: "open", value: 0}],
      rootPoses: []
    };
    var before = AssemblyDefinitionCodec.encodeState(definition, state);
    var frame = PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry");
    check(frame.jointOverrides.get("open") == 5, "Joint overrides fold from completed steps");
    check(AssemblyDefinitionCodec.encodeState(definition, state) == before,
      "Procedure does not modify saved engineering state");
    cursor = new PresentationCursor(cursor.view, cursor.explode, cursor.procedure, 0, cursor.progress);
    check(!PresentationEvaluator.evaluate(definition, poses, value, cursor, "geometry").jointOverrides.exists("open"),
      "Previous removes later joint overrides");
    var reverse = materia.presentation.Procedures.reverse(value.procedures[0],
      "restore",
      "Restore",
      [{joint: "open", value: 0}]);
    switch reverse.steps[1].action {
      case SetJoints(keys):
        check(keys[0].value == 0, "Reverse restores explicit initial joint coordinate");
      case _:
        throw "Expected reverse joint action";
    }
    rejects(() -> materia.presentation.Procedures.reverse(value.procedures[0], "restore", "Restore", []));
  }

}
