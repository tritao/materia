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
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyCylinderDrive;
import materia.assembly.AssemblyDefinition.AssemblyJointRole;
import materia.assembly.AssemblyDefinition.AssemblyJointType;
import materia.assembly.AssemblyDefinitionCodec;
import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames;
import materia.assembly.AssemblyJointStop;
import materia.project.CabinetKind;
import materia.project.MaterialDef;
import materia.project.SceneArtifact;
import materia.sheetmetal.BoundaryOrigin;
import materia.sheetmetal.SheetDefinition.SheetSegmentDefinition;
import materia.sheetmetal.SheetDiagnosis;
import std.bytes.Bytes;
import std.wire.JsonWire;

/** The scene artifact itself: source links, geometry, codec and the typed decode results. */
class SceneArtifactTests {
  public static function sourceLinks():Void {
    var base = sceneData();
    var map:materia.project.SceneSourceMap = {
      features: [{id: "seat", label: "Guide seat", occurrence: "base", faces: [0], whole: false}],
      members: [{occurrence: "arm", sources: ["seat"], shared: false}]
    };
    var nav:Array<materia.project.SceneSourceMap.SceneNavigation> = [
      {occurrence: "base", label: "Open mold", variant: "fixture-mold", target: "finished-casting"}
    ];
    var data = withData(base, null,
      [withPart(base.parts[0], "body", [{faceIndex: 0, firstIndex: 0, indexCount: 12}])],
      definition(), false, null, null, null, false, null, false, null, false, null, false, null, false, null, null,
      false, null, false, {dynamicParts: [], motions: [], sources: map, navigation: nav});
    var encoded = SceneArtifact.encode(data), decoded = SceneArtifact.decode(encoded);
    var project:materia.project.SceneArtifact.SceneArtifactProject = decoded.project
      ?? throw new Exception("Missing project");
    var copied:materia.project.SceneSourceMap = project.sources ?? throw new Exception("Missing scene sources");
    check(materia.project.SceneSourceMap.SceneSourceMaps.tooling(copied, "seat")[0] == "arm",
      "Source resolves forming tooling");
    check(materia.project.SceneSourceMap.SceneSourceMaps.sources(copied, "arm")[0] == "seat",
      "Tooling resolves source intent");
    var projectNav = project.navigation;
    check(copied.features[0].faces[0] == 0 && projectNav != null && projectNav[0].target == "finished-casting",
      "Face and navigation links round trip");
    function withSrcMap(s:materia.project.SceneSourceMap):SceneArtifactData
      return withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null, false,
        null, false, null, null, false, null, false, {dynamicParts: [], motions: [], sources: s, navigation: nav});
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: [{id: "seat", label: "Guide seat", occurrence: "base", faces: [1], whole: false}],
      members: map.members
    })), "Unknown source face rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [{occurrence: "arm", sources: ["missing"], shared: false}]
    })), "Dangling source rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [map.members[0], map.members[0]]
    })), "Duplicate member provenance rejected");
    rejects(() -> SceneArtifact.encode(withSrcMap({
      features: map.features,
      members: [{occurrence: "arm", sources: ["seat"], shared: true}]
    })), "Shared hardware cannot claim source ownership");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: [],
        motions: [],
        sources: map,
        navigation: [{occurrence: "missing", label: "Open mold", variant: "fixture-mold", target: "finished-casting"}]
      })), "Dangling navigation occurrence rejected");
  }

  public static function scene():Void {
    var data = sceneData();
    var encoded = SceneArtifact.encode(data);
    check(encoded.getInt32(4) == SceneArtifact.VERSION, "current scene version");
    var legacy = Bytes.alloc(encoded.length - 4);
    legacy.blit(0, encoded, 0, legacy.length);
    var rejectedVersion = SceneArtifact.VERSION - 1;
    legacy.setInt32(4, rejectedVersion);
    var oldRefusal = refusal(() -> SceneArtifact.decodeView(legacy));
    check(oldRefusal.indexOf('schema v$rejectedVersion is unsupported') >= 0
      && oldRefusal.indexOf('expected v${SceneArtifact.VERSION}') >= 0,
      "clean scene format break rejects the previous schema and names the current version");
    var bodyData = withData(data, null, [withPart(data.parts[0], "body")], definition());
    var contactSensor:materia.project.SceneArtifact.SceneArtifactRobotSensor = {
      kind: "tool_contact",
      id: "arm/tool/tip-contact",
      mount: {occurrence: "base", connector: "pin"}
    };
    var contactData = withData(bodyData, null, null, null, false, null, null, null, false, null, false, null, false,
      null, false, [contactSensor]);
    var decodedContactSensors = SceneArtifact.decode(SceneArtifact.encode(contactData)).robotSensors;
    if (decodedContactSensors == null || decodedContactSensors.length == 0) throw "Contact sensor was lost";
    var decodedContact = decodedContactSensors[0];
    check(decodedContact.kind == "tool_contact" && decodedContact.id == "arm/tool/tip-contact"
      && decodedContact.mount.occurrence == "base" && decodedContact.lidar == null && decodedContact.camera == null,
      "A mounted digital contact source round trips without LiDAR scan fields");
    rejects(() -> SceneArtifact.encode(withData(contactData, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, [{
        kind: contactSensor.kind,
        id: contactSensor.id,
        mount: contactSensor.mount,
        updateRate: 10
      }])), "Digital contact sources cannot carry LiDAR scan settings");
    var threadSpec:materia.project.ThreadSpecData = {
      designation: "M6",
      majorDiameter: 6,
      pitch: 1,
      starts: 2,
      hand: materia.project.ThreadSpecData.ThreadHand.LeftHand,
      internal: true,
      toleranceClass: "6H",
      profile: materia.project.ThreadSpecData.ThreadProfile.Metric
    };
    var thread:materia.project.ThreadRenderData = {
      faceName: "bore:cyl.side",
      faceIndex: 7,
      spec: threadSpec,
      origin: [4, 5, 6],
      xDirection: [1, 0, 0],
      direction: [0, 0, -1],
      length: 20,
      ringAtStart: false,
      ringAtEnd: true
    };
    function withThread(?faceIndex:Int, ?direction:Array<Float>, ?origin:Array<Float>, ?length:Float,
        ?pitch:Float):SceneArtifactData {
      var spec:materia.project.ThreadSpecData = pitch == null ? threadSpec : {
        designation: threadSpec.designation,
        majorDiameter: threadSpec.majorDiameter,
        pitch: pitch,
        starts: threadSpec.starts,
        hand: threadSpec.hand,
        internal: threadSpec.internal,
        toleranceClass: threadSpec.toleranceClass,
        profile: threadSpec.profile
      };
      var t:materia.project.ThreadRenderData = {
        faceName: thread.faceName,
        faceIndex: faceIndex ?? thread.faceIndex,
        spec: spec,
        origin: origin ?? thread.origin,
        xDirection: thread.xDirection,
        direction: direction ?? thread.direction,
        length: length ?? thread.length,
        ringAtStart: thread.ringAtStart,
        ringAtEnd: thread.ringAtEnd
      };
      return withData(data, null,
        [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], [t])]);
    }
    var threadData = withThread();
    var threaded = SceneArtifact.decodeView(SceneArtifact.encode(threadData)).parts[0].threads;
    check(threaded != null && threaded.length == 1 && threaded[0].faceName == thread.faceName
      && threaded[0].faceIndex == 7 && threaded[0].length == 20 && threaded[0].origin[2] == 6
      && threaded[0].direction[2] == -1 && threaded[0].ringAtEnd && !threaded[0].ringAtStart,
      "named thread interval and frame round trip");
    check(threaded != null && threaded[0].spec.starts == 2 && threaded[0].spec.pitch == 1
      && threaded[0].spec.hand == thread.spec.hand,
      "nominal thread facts round trip without a kernel");
    rejects(() -> SceneArtifact.encode(withThread(8)), "thread must reference a base face range");
    rejects(() -> SceneArtifact.encode(withThread(null, [1, 0, 0])), "thread frame must have perpendicular axes");
    rejects(() -> SceneArtifact.encode(withThread(null, null, [Math.NaN, 5, 6])), "thread frame must be finite");
    rejects(() -> SceneArtifact.encode(withThread(null, null, null, 0)), "thread display interval must be positive");
    rejects(() -> SceneArtifact.encode(withThread(null, null, null, null, 0)), "nominal thread pitch must be positive");
    // Cosmetic surface details (knurling, a scale) ride beside the threads and are validated the same way.
    var detail:materia.project.SurfaceDetailRenderData = {
      faceName: "wheel:side(seg.2)",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.KNURL,
      origin: [0, 0, 17],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 9,
      radius: 24.5,
      count: 120,
      depth: 0.5,
      numberedEvery: 0,
      surface: 9,
      radiusEnd: 24.5,
      width: 0.0,
      height: 0.0,
      source: "",
      profile: "",
      channel: "",
      round: false,
      bindings: []
    };
    function withDetail(baseDetail:materia.project.SurfaceDetailRenderData, ?faceIndex:Int, ?count:Int,
        ?direction:Array<Float>, ?source:String, ?width:Float,
        ?bindings:Array<materia.project.SurfaceDetailRenderData.DisplayBindingData>):SceneArtifactData {
      var det:materia.project.SurfaceDetailRenderData = {
        faceName: baseDetail.faceName,
        faceIndex: faceIndex ?? baseDetail.faceIndex,
        kind: baseDetail.kind,
        origin: baseDetail.origin,
        xDirection: baseDetail.xDirection,
        direction: direction ?? baseDetail.direction,
        length: baseDetail.length,
        radius: baseDetail.radius,
        count: count ?? baseDetail.count,
        depth: baseDetail.depth,
        numberedEvery: baseDetail.numberedEvery,
        surface: baseDetail.surface,
        radiusEnd: baseDetail.radiusEnd,
        width: width ?? baseDetail.width,
        height: baseDetail.height,
        source: source ?? baseDetail.source,
        profile: baseDetail.profile,
        channel: baseDetail.channel,
        round: baseDetail.round,
        bindings: bindings ?? baseDetail.bindings
      };
      return withData(data, null,
        [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], null, [det])]);
    }
    var detailed = SceneArtifact.decodeView(SceneArtifact.encode(withDetail(detail))).parts[0].details;
    check(detailed != null && detailed.length == 1 && detailed[0].faceName == detail.faceName
      && detailed[0].count == 120
      && detailed[0].depth == 0.5 && detailed[0].length == 9 && detailed[0].origin[2] == 17 && detailed[0].surface == 9,
      "surface detail round trips");
    rejects(() -> SceneArtifact.encode(withDetail(detail, 8)), "a surface detail must reference a base face range");
    rejects(() -> SceneArtifact.encode(withDetail(detail, null, 1)),
      "a surface detail needs at least two teeth or divisions");
    rejects(() -> SceneArtifact.encode(withDetail(detail, null, null, [1, 0, 0])),
      "a surface detail frame must have perpendicular axes");
    // A live display on a planar face rides the same way: a size and the source that fills it.
    var display:materia.project.SurfaceDetailRenderData = {
      faceName: "glass:box.+z",
      faceIndex: 7,
      kind: materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY,
      origin: [0, 0, -3],
      xDirection: [1, 0, 0],
      direction: [0, 0, 1],
      length: 29.49,
      radius: 28.505,
      count: 2,
      depth: 0.0,
      numberedEvery: 0,
      surface: 29.49,
      radiusEnd: 28.505,
      width: 57.01,
      height: 29.49,
      source: "pendant-oled",
      profile: "hobber",
      channel: "start",
      round: true,
      bindings: [{signal: "axis", joint: "selectors/axis/position"}]
    };
    var shown = SceneArtifact.decodeView(SceneArtifact.encode(withDetail(display))).parts[0].details;
    check(shown != null && shown.length == 1
      && shown[0].kind == materia.project.SurfaceDetailRenderData.SurfaceDetailKinds.DISPLAY && shown[0].width == 57.01
      && shown[0].height == 29.49 && shown[0].source == "pendant-oled" && shown[0].profile == "hobber"
      && shown[0].bindings.length == 1 && shown[0].bindings[0].joint == "selectors/axis/position",
      "a display round trips with its size, source, profile and bindings");
    check(shown != null && shown[0].channel == "start" && shown[0].round,
      "a display round trips with its channel and its shape");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, "")), "a display needs a source");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, null, null,
      [{signal: "axis", joint: ""}])), "a binding needs a joint");
    rejects(() -> SceneArtifact.encode(withDetail(display, null, null, null, null, 0)),
      "a display needs a positive size");
    SceneScrewTests.namedFace(withData(data, null,
      [withPart(data.parts[0], null, [{faceIndex: 7, firstIndex: 0, indexCount: 12}], [thread], [])]), thread);
    var bundledData = withData(data, null, null, null, false, null, null, null, false, null, false, null, false, null,
      false, null, false, null, null, false, null, false, {variant: "fixture", dynamicParts: ["part"], motions: []});
    var bundled = SceneArtifact.decode(SceneArtifact.encode(bundledData));
    check(bundled.project != null && bundled.project.variant == "fixture" && bundled.project.dynamicParts[0] == "part",
      "published project variant and dynamic parts round trip");
    rejects(() -> SceneArtifact.encode(withData(data, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false,
      {variant: "fixture", dynamicParts: ["missing"], motions: []})),
      "project settings reject unknown dynamic parts");
    var movingBase = SceneArtifact.decode(encoded);
    var publishedMotion:materia.project.SceneArtifact.SceneArtifactProject = {
      dynamicParts: ["arm"],
      motions: [{
        joint: "hinge",
        loop: true,
        keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.25}, {time: 2.0, position: 0.0}]
      }]
    };
    var moving = withData(movingBase, null, [withPart(movingBase.parts[0], "body")], definition(), false, null, null,
      null, false, null, false, null, false, null, false, null, false, null, null, false, null, false,
      publishedMotion);
    var moved = SceneArtifact.decode(SceneArtifact.encode(moving));
    var movedProject:materia.project.SceneArtifact.SceneArtifactProject = moved.project
      ?? throw new Exception("Missing moved project");
    check(movedProject.motions[0].joint == "hinge" && movedProject.motions[0].keys[1].position == 0.25,
      "published joint motion round trips");
    rejects(() -> SceneArtifact.encode(withData(moving, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: ["arm"],
        motions: [{joint: "missing", loop: true, keys: publishedMotion.motions[0].keys}]
      })), "project settings reject unknown joints");
    rejects(() -> SceneArtifact.encode(withData(moving, null, null, null, false, null, null, null, false, null, false,
      null, false, null, false, null, false, null, null, false, null, false, {
        dynamicParts: ["arm"],
        motions: [{
          joint: "hinge",
          loop: true,
          keys: [{time: 0.0, position: 0.0}, {time: 1.0, position: 0.25}, {time: 2.0, position: 0.3}]
        }]
      })), "project settings reject discontinuous loops");
    var restored = SceneArtifact.decode(encoded);
    check(restored.parts[0].id == "part", "scene part round trip");
    var inertia = restored.parts[0].physicalInertiaKgM2;
    check(restored.parts[0].physicalMassKg == 2.4 && restored.parts[0].physicalMassDeclared == true
      && inertia != null && inertia[0] == 0.2 && inertia[8] == 0.4,
      "resolved physical mass and inertia round trip");
    var appearance = restored.parts[0].appearance;
    check(appearance != null && appearance.finish == "machined-steel", "scene appearance round trip");
    check(restored.recipeDocument == "cube", "scene source round trip");
    check(restored.parts[0].faceDescriptors == "[{\"index\":0}]", "scene face descriptors round trip");
    var diagnostics = restored.recipeDiagnostics;
    check(diagnostics != null && diagnostics[0] == "ok", "scene diagnostics round trip");
    var truncated = Bytes.alloc(10);
    truncated.blit(0, encoded, 0, 10);
    rejects(() -> SceneArtifact.decode(truncated), "truncated scene");
    var previousVersion = Bytes.alloc(encoded.length);
    previousVersion.blit(0, encoded, 0, encoded.length);
    previousVersion.setInt32(4, SceneArtifact.VERSION - 1);
    rejects(() -> SceneArtifact.decode(previousVersion), "previous scene version is rejected");
    var invalidScale = Bytes.alloc(encoded.length);
    invalidScale.blit(0, encoded, 0, encoded.length);
    invalidScale.setDouble(8, -1);
    rejects(() -> SceneArtifact.decode(invalidScale), "invalid scene unit scale");
    var borrowed = SceneArtifact.decodeView(encoded);
    check(borrowed.parts[0].vertices.getDouble(24) == restored.parts[0].vertices.getDouble(24),
      "borrowed mesh matches copied decoding");
    check(borrowed.recipeDocument == restored.recipeDocument
      && borrowed.parts[0].faceDescriptors == restored.parts[0].faceDescriptors,
      "borrowed metadata round trip");
    borrowed.parts[0].vertices.setDouble(24, 2);
    check(SceneArtifact.decode(encoded).parts[0].vertices.getDouble(24) == 2,
      "borrowed meshes retain and share source storage");
    check(restored.parts[0].vertices.getDouble(24) == 1, "ordinary decoding owns independent mesh buffers");
    borrowed.parts[0].vertices.setDouble(24, Math.NaN);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects nonfinite vertices");
    borrowed.parts[0].vertices.setDouble(24, 1);
    borrowed.parts[0].indices.setInt32(0, -1);
    rejects(() -> SceneArtifact.decodeView(encoded), "borrowed decoder rejects invalid indices");
    borrowed.parts[0].indices.setInt32(0, 0);
    for (length in [0, 3, 7, 15, encoded.length - 1]) {
      var short = Bytes.view(encoded, 0, length);
      rejects(() -> SceneArtifact.decode(short), "copied decoder rejects truncation");
      rejects(() -> SceneArtifact.decodeView(short), "borrowed decoder rejects truncation");
    }
    var original = definition();
    var beforeValidation = AssemblyDefinitionCodec.encode(original);
    AssemblyDefinitionCodec.validate(original);
    AssemblyDefinitionCodec.validateState(original,
      {schemaVersion: AssemblyDefinitionCodec.VERSION, definition: original.id, jointCoordinates: [], rootPoses: []});
    check(AssemblyDefinitionCodec.encode(original) == beforeValidation, "validation leaves its input unchanged");
    check(materia.assembly.AssemblyDefinitionFlattener.flattenView(original) == original,
      "flat read-only view borrows the definition");
    var independent = withDef(materia.assembly.AssemblyDefinitionFlattener.flatten(original), null, "edited");
    _ = independent;
    check(original.id == "fixture", "flatten still returns an independent editable copy");
    var nestedAssemblies = [{
      id: "unit",
      definitions: original.definitions,
      occurrences: original.occurrences,
      joints: original.joints
    }];
    var nested:AssemblyDefinition = {
      schemaVersion: AssemblyDefinitionCodec.VERSION,
      id: "nested",
      lengthUnit: "mm",
      definitions: [],
      joints: [],
      occurrences: [{id: "cell", definition: "unit", assembly: "unit", initialPose: AssemblyFrames.identity()}],
      assemblies: nestedAssemblies
    };
    var nestedBefore = AssemblyDefinitionCodec.encode(nested);
    var expanded = materia.assembly.AssemblyDefinitionFlattener.flattenView(nested);
    check(expanded != nested && expanded.occurrences[0].id == "cell/base", "nested views still expand members");
    check(AssemblyDefinitionCodec.encode(nested) == nestedBefore, "nested view leaves its source unchanged");
    var badNested = withDef(nested, null, null, null, null, null, null, null, [{
      id: "unit",
      definitions: original.definitions,
      occurrences: original.occurrences,
      joints: [{
        id: original.joints[0].id,
        type: original.joints[0].type,
        role: original.joints[0].role,
        parent: "missing",
        parentConnector: original.joints[0].parentConnector,
        child: original.joints[0].child,
        childConnector: original.joints[0].childConnector,
        axis: original.joints[0].axis,
        limits: original.joints[0].limits,
        defaultValue: original.joints[0].defaultValue
      }]
    }]);
    rejects(() -> AssemblyDefinitionCodec.validate(badNested), "nested views still reject missing joint members");

    var sheetBase = SceneArtifact.decode(encoded);
    var sheetDef = withDef(definition(), null, null, null, null, null, []);
    var sheetProject:materia.project.SceneArtifact.SceneArtifactProject = {dynamicParts: ["arm"], motions: []};
    var points = [{x: 0.0, y: 0.0}, {x: 10.0, y: 0.0}, {x: 10.0, y: 20.0}, {x: 0.0, y: 20.0}];
    function makeStock(?occurrence:String, ?maximumErrorMm:Float,
        ?initialAngles:Array<materia.project.SceneArtifactSheet.SceneArtifactSheetAngle>,
        ?version:Int):materia.project.SceneArtifactSheet return {
          occurrence: occurrence ?? "arm",
          maximumErrorMm: maximumErrorMm ?? 0.05,
          initialAngles: initialAngles ?? [],
          graph: {
            version: version ?? materia.sheetmetal.SheetDefinition.SheetDefinitions.VERSION,
            thickness: 1.0,
            placement: AssemblyFrames.identity(),
            material: {
              id: "steel",
              kFactors: [{ratio: 0.0, k: 0.33}],
              process: null,
              mechanical: {uts: 400, yield: 250, youngs: 205000},
              defaultRadiusRatio: null,
              minRadiusRatio: null,
              grainAngle: null
            },
            walls: [{
              id: 1,
              outline: {
                loops: [[for (i in 0...4) SheetSegmentDefinition.Line(points[i], points[(i + 1) % 4])]],
                identities: [["a", "b", "c", "d"]],
                origins: [[
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored,
                  BoundaryOrigin.Authored
                ]]
              }
            }],
            bends: [],
            rips: []
          }
        };
    var stock = makeStock();
    var sheetScene = withData(sheetBase, [stock], [withPart(sheetBase.parts[0], "body")], sheetDef, false, null, null,
      null, false, null, false, null, false, null, false, null, false, null, null, false, null, false, sheetProject);
    var sheetBytes = SceneArtifact.encode(sheetScene);
    var sheetCopy = SceneArtifact.decode(sheetBytes), sheetView = SceneArtifact.decodeView(sheetBytes);
    var copySheets = sheetCopy.sheets, viewSheets = sheetView.sheets;
    check(copySheets != null && copySheets[0].occurrence == "arm" && copySheets[0].graph.thickness == 1,
      "typed authored sheet metadata round trips with its occurrence");
    check(viewSheets != null && copySheets != null && JsonWire.encode(viewSheets) == JsonWire.encode(copySheets),
      "borrowed scene decoding retains the same typed authored sheet records");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [stock, stock])), "duplicate sheet occurrence");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock("missing")])), "unknown sheet occurrence");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, null, null, null, false, null, null, null, false, null,
      false, null, false, null, false, null, false, null, null, false, null, false,
      {dynamicParts: [], motions: []})), "sheet stock cannot be static");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, null, null, definition())),
      "sheet stock cannot be a joint member");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, Math.NaN)])),
      "sheet patch resolution must be finite");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, null, [{bend: 99, angle: 0.2}])])),
      "actual sheet angle must name an authored bend");
    rejects(() -> SceneArtifact.encode(withData(sheetScene, [makeStock(null, null, null, 0)])),
      "old authored sheet graph format is rejected");

    data.parts.push(data.parts[0]);
    rejects(() -> SceneArtifact.encode(data), "duplicate scene part ID");
    data.parts.pop();
    data.parts[0].indices.setInt32(0, 99);
    rejects(() -> SceneArtifact.encode(data), "out of range mesh index");
    data.parts[0].indices.setInt32(0, 0);

  }

  /** The typed `Result<SceneArtifactData, SceneArtifactError>` decoders. */
  public static function typedDecode():Void {
    var validBytes = SceneArtifact.encode(sceneData());
    switch SceneArtifact.tryDecode(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecode returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecode failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecodeView(validBytes) {
      case Ok(decoded): check(decoded.parts.length == 1, "tryDecodeView returns Ok for valid v52 artifact");
      case Err(error): check(false, 'tryDecodeView failed on valid artifact: $error');
    }
    switch SceneArtifact.tryDecode(std.bytes.Bytes.ofString("BAD!")) {
      case Err(InvalidHeader(_)): check(true, "tryDecode reports InvalidHeader on bad magic");
      case other: check(false, 'expected InvalidHeader, got $other');
    }
    var badVersion = std.bytes.Bytes.alloc(validBytes.length);
    badVersion.blit(0, validBytes, 0, validBytes.length);
    badVersion.setInt32(4, SceneArtifact.VERSION - 1);
    switch SceneArtifact.tryDecode(badVersion) {
      case Err(UnsupportedVersion(found, expected)):
        check(found == SceneArtifact.VERSION - 1 && expected == SceneArtifact.VERSION,
          "tryDecode reports UnsupportedVersion with found and expected");
      case other: check(false, 'expected UnsupportedVersion, got $other');
    }
    var truncated = std.bytes.Bytes.alloc(12);
    truncated.blit(0, validBytes, 0, 12);
    switch SceneArtifact.tryDecode(truncated) {
      case Err(InvalidHeader(_) | MalformedData(_)):
        check(true, "tryDecode rejects truncated artifact without throwing");
      case other: check(false, 'expected truncation error, got $other');
    }
  }
}
