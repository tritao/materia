package machinekit.assembly;


import std.text.StringBuilder;
import cadkit.modeling.AssemblyModel;
import cadkit.modeling.Part;
import cadkit.threads.Threads;
import machinekit.component.ComponentDetail;
import machinekit.component.ComponentNumberKey;
import machinekit.component.MassProperties;
import machinekit.component.MassProperties.MassSource;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.project.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import spatialkit.LengthUnit;

/**
 * Builds Materia scene artifacts from MachineKit assemblies. Occurrences whose components share a
 * designation share one geometry part, so a scene definition may stand for several occurrences;
 * `shareDefinitions` keeps the connectors of all of them on it.
 */
class AssemblyPreview {
  /**
    Makes `occurrences` visual only in `data`'s simulation: their definitions carry no collision pieces (empty authored
    hulls, which the app reads as visual-only). A definition shared with an occurrence outside the list is refused, so
    nothing else loses its collision silently.
  **/
  public static function visualOnly(data:SceneArtifactData, occurrences:Array<String>):Void {
    var definition = data.assemblyDefinition;
    if (definition == null) throw "Scene has no assembly to mark visual-only parts in";
    var listed = [for (id in occurrences) id => true], marked = new Map<String, Bool>(), found = 0;
    for (occurrence in definition.occurrences) if (listed.exists(occurrence.id)) {
      marked.set(occurrence.definition, true);
      found++;
    }
    if (found != occurrences.length) throw "Visual-only parts name occurrences the scene does not have";
    for (occurrence in definition.occurrences) if (marked.exists(occurrence.definition)
      && !listed.exists(occurrence.id))
      throw 'Visual-only definition "${occurrence.definition}" is shared with collidable "${occurrence.id}"';
    for (component in definition.definitions) if (marked.exists(component.id)) component.collisionHulls = [];
  }

  /**
   * Scene of `assembly` in millimetres, with its joints and initial pose; `assemblyId` names the definition.
   * `massOf`, when given, stands in for each component's own mass properties (a display-only estimate).
   * Planning consumers can set `inspectionGeometry = false` to omit inspector face annotations and use bounds meshes
   * for members with authored collision solids; exact collision geometry, named assembly mates and mass properties
   * are still exported normally.
   */
  public static function scene(assembly:MachineAssembly,
      assemblyId:String,
      maxGeometricFaces:Int = 0,
      ?massOf:machinekit.component.MachineComponent->MassProperties,
      inspectionGeometry:Bool = true,
      ?detailFor:String->ComponentDetail):SceneArtifactData {
    if (maxGeometricFaces < 0) throw "Preview geometric-face limit must be nonnegative";
    assembly.validate();
    var model = new AssemblyModel("mm");
    assembly.addTo(model, "");
    var parts:Array<SceneArtifactPart> = [];
    var machineMotion = movingBelts(assembly);
    var contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [];
    for (entry in assembly.components()) {
      var surface = entry.component.simulationContact();
      if (surface != null) contacts.push({occurrence: entry.id, surface: surface});
    }
    if (contacts.length > 0) machineMotion.contacts = contacts;
    var patterns:Array<materia.project.SceneArtifact.SceneArtifactPrintedPattern> = [];
    for (entry in assembly.components()) for (pattern in entry.component.printedPatterns()) {
      var frame = pattern.frame;
      patterns.push({
        occurrence: entry.id,
        position: [frame.x, frame.y, frame.z],
        rotation: [frame.qx, frame.qy, frame.qz, frame.qw],
        widthMm: pattern.widthMm,
        heightMm: pattern.heightMm,
        marker: pattern.marker,
        board: pattern.board
      });
    }
    if (patterns.length > 0) machineMotion.printedPatterns = patterns;
    var definitionByOccurrence = new Map<String, String>();
    var definition = model.definition(assemblyId);
    var definitions:Map<String, AssemblyComponentDefinition> = [for (item in definition.definitions) item.id => item];
    var definitionByDesignation = new Map<String, Array<String>>();
    var histories:Array<materia.project.SceneArtifact.SceneArtifactHistory> = [];
    var steps:Array<materia.project.SceneSourceMap.SceneSourceFeature> = [];
    var historyOf = new Map<String, machinekit.component.PartRecordings.RecordedHistory>();
    for (entry in assembly.components()) {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MACHINEKIT_PREVIEW_TRACE") #end) == "1")
        {
        println("Assembly preview mass: " + entry.id);
        _ = std.io.Stdio.stdout().flush();
      }
      var detail = detailFor == null ? ComponentDetail.Preview : detailFor(entry.id);
      var prepared:Null<{part:Part, mass:MassProperties}> = null;
      try {
        if (!inspectionGeometry && massOf == null) prepared = entry.component.geometryWithMass(detail);
        var collision = machinekit.component.CollisionHullFacet.of(entry.component);
        var mass = massOf != null ? massOf(entry.component)
          : (prepared == null ? entry.component.massProperties(detail) : prepared.mass);
        var inertia = mass.inertia;
        var inertiaKey:Null<Array<Float>> = inertia == null ? null : [
          inertia.xx,
          inertia.xy,
          inertia.xz,
          inertia.yy,
          inertia.yz,
          inertia.zz
        ];
        var declared = switch mass.source {
          case Declared:
            true;
          case EffectiveDensity(_):
            true;
          case Modelled:
            true;
          case Computed(_):
            false;
        };
        var massKey = materia.project.CanonicalJson.write({
          mass: mass.mass,
          centre: [mass.centreOfMass.x, mass.centreOfMass.y, mass.centreOfMass.z],
          inertia: inertiaKey,
          declared: declared
        });
        var designationKey = entry.component.designation + "|" + entry.component.materialId + "|" + '$detail' + "|"
          + massKey + (collision == null ? "" : materia.project.CanonicalJson.write(collision.hulls));
        var candidates = definitionByDesignation.get(designationKey);
        var component = definitions.get(entry.id);
        if (component == null) throw 'Preview has no definition for "${entry.id}"';
        var definitionId:Null<String> = null;
        if (candidates != null) for (candidate in candidates) {
          var owner = definitions.get(candidate);
          if (owner == null) throw 'Preview lost shared definition "$candidate"';
          var compatible = true;
          for (connector in component.connectors) for (existing in owner.connectors) if (connector.name == existing.name
            && !sameFrame(connector.frame,
            existing.frame)) compatible = false;
          if (compatible) {
            definitionId = candidate;
            break;
          }
        }
        if (definitionId == null) {
          definitionId = entry.id;
          if (candidates == null) {
            candidates = [];
            definitionByDesignation.set(designationKey, candidates);
          }
          candidates.push(definitionId);
          if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MACHINEKIT_PREVIEW_TRACE") #end)
            == "1") {
            println("Assembly preview mesh: " + entry.id);
            _ = std.io.Stdio.stdout().flush();
          }
          var proxyHulls = !inspectionGeometry && collision != null ? collision.hulls : null;
          var rendered:SceneArtifactPart;
          if (prepared != null) {
            var renderPart = prepared.part;
            prepared = null; // part() consumes this owned build, including on failure.
            rendered = part(definitionId,
              entry.component.designation,
              renderPart,
              entry.component.materialId,
              null,
              mass,
              maxGeometricFaces,
              inspectionGeometry,
              proxyHulls);
          } else {
            rendered = componentPart(definitionId,
              entry.component.designation,
              entry.component,
              mass,
              maxGeometricFaces,
              detail,
              inspectionGeometry,
              proxyHulls);
          }
          if ((entry.component is machinekit.transmission.TimingBelt)) {
            var belt:machinekit.transmission.TimingBelt = cast entry.component;
            var moving = [for (value in machineMotion.belts) if (value.occurrence == entry.id) value];
            displayBelt(rendered,
              belt,
              moving.length == 0 ? belt.wraps()[0].side : moving[0].wraps[moving[0].driverWrap].side);
          }
          var display = machinekit.component.ComponentDisplayMesh.of(entry.component);
          if (display != null) displayMesh(rendered, display.build());
          parts.push(rendered);
          var history = inspectionGeometry
            && detail == ComponentDetail.Preview ? entry.component.recordedHistory() : null;
          if (history != null) {
            histories.push({occurrence: entry.id, document: history.document});
            historyOf.set(definitionId, history);
          }
        }
        definitionByOccurrence.set(entry.id, definitionId);
        // The history is saved once per definition; every occurrence of it lists the steps, with the faces each made.
        var shared = historyOf.get(definitionId);
        if (shared != null) for (step in shared.steps)
          steps.push({
            id: entry.id + "#" + step.id,
            label: step.label,
            occurrence: entry.id,
            faces: step.faces,
            whole: false
          });
        // Accumulate connector names while choosing candidates: a later occurrence must also agree with
        // connectors contributed by an earlier sharer, not just those of the original component.
        var owner = definitions.get(definitionId);
        if (owner != null && owner
          != component) for (connector in component.connectors) if (owner.connectors.filter(existing -> existing.name
          == connector.name).length == 0) owner.connectors.push(connector);
      } catch (error:Exception) {
        if (prepared != null) prepared.part.close();
        throw error;
      }
      if (prepared != null) prepared.part.close();
    }
    var state = model.initialState(assemblyId).record();
    preserveOwnership(definition, assembly.definition());
    shareDefinitions(definition, definitionByOccurrence);
    var cell = ControllerWiring.of(assembly, definition);
    var result:SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: LengthUnit.metresPerUnit("mm"),
      parts: parts,
      assemblyDefinition: definition,
      assemblyState: state,
      machineMotion: machineMotion
    };
    if (cell != null) {
      result.controllers = cell.controllers;
      result.signals = cell.signals;
    }
    if (histories.length > 0) result.project = {
      dynamicParts: [],
      motions: [],
      sources: {features: steps, members: []},
      histories: histories
    };
    return result;
  }

  static function displayBelt(part:SceneArtifactPart, belt:machinekit.transmission.TimingBelt, side:Int):Void {
    var mesh = machinekit.transmission.TimingBeltMesh.build(belt, 0.0, side);
    displayMesh(part, mesh);
  }

  static function displayMesh(part:SceneArtifactPart,
      mesh:machinekit.component.ComponentDisplayMesh.ComponentDisplayMeshData):Void {
    var vertices = std.bytes.Bytes.alloc(mesh.positions.length * 8),
      normals = std.bytes.Bytes.alloc(mesh.normals.length * 8);
    var indices = std.bytes.Bytes.alloc(mesh.indices.length * 4);
    for (i in 0...mesh.positions.length) vertices.setDouble(i * 8, mesh.positions[i]);
    for (i in 0...mesh.normals.length) normals.setDouble(i * 8, mesh.normals[i]);
    for (i in 0...mesh.indices.length) indices.setInt32(i * 4, mesh.indices[i]);
    part.vertexCount = (mesh.positions.length / 3).toInt();
    part.indexCount = mesh.indices.length;
    part.vertices = vertices;
    part.normals = normals;
    part.indices = indices;
    part.faceRanges = [];
    part.faceDescriptors = null;
    part.edgeSegments = null;
    part.edgeIds = null;
    part.threads = new Array<materia.project.ThreadRenderData>();
    part.details = new Array<materia.project.SurfaceDetailRenderData>();
  }

  static function movingBelts(assembly:MachineAssembly):materia.project.SceneArtifact.SceneArtifactMachineMotion {
    var flat = assembly.derived();
    var belts:Array<materia.project.SceneArtifact.SceneArtifactBeltVisual> = [];
    for (path in flat.beltPaths) {
      if (!flat.hasMember(path.belt) || !(flat.member(path.belt) is machinekit.transmission.TimingBelt)) continue;
      var belt:machinekit.transmission.TimingBelt = cast flat.member(path.belt);
      var wraps = belt.wraps(), driver = -1, driverJoint = "";
      for (i in 0...path.wraps.length) for (motor in flat.motors) for (joint in flat.definition.joints) if (joint.id
        == motor.joint && joint.child == path.wraps[i].instanceId) {
        driver = i;
        driverJoint = motor.joint;
      }
      if (driver < 0) continue;
      belts.push({
        occurrence: path.belt,
        pitch: belt.pitch,
        width: belt.width,
        thickness: belt.thickness,
        driverJoint: driverJoint,
        driverWrap: driver,
        driverSign: machinekit.transmission.BeltStretch.axisSign(assembly.definition(),
          new cadkit.modeling.AssemblyState(assembly.definition()),
          path.belt,
          driverJoint,
          path.wraps[driver].instanceId),
        wraps: [for (i in 0...path.wraps.length) {
          occurrence: path.wraps[i].instanceId,
          connector: path.wraps[i].connectorName, radius: wraps[i].radius, side: wraps[i].side
        }]
      });
    }
    var chains:Array<materia.project.SceneArtifact.SceneArtifactCableChainVisual> = [];
    for (entry in assembly.components()) if ((entry.component is machinekit.gantry.GantryCableChain)) {
      var routed:machinekit.gantry.GantryCableChain = cast entry.component, chain = routed.chain;
      var slash = entry.id.lastIndexOf("/"), prefix = slash < 0 ? "" : entry.id.substr(0, slash + 1);
      chains.push({
        occurrence: entry.id,
        fixed: {occurrence: prefix + routed.fixedHost, connector: routed.endConnector},
        moving: {occurrence: prefix + routed.movingHost, connector: routed.endConnector},
        axisJoint: prefix + routed.axis,
        bendRadius: chain.n("bendRadius"),
        innerWidth: chain.n("innerWidth"),
        innerHeight: chain.n("innerHeight"),
        wall: chain.n("wall"),
        travel: chain.n("travel")
      });
    }
    return {belts: belts, cableChains: chains};
  }

  /** Preserve include scopes and component metadata from the flattened export. */
  public static function preserveOwnership(definition:AssemblyDefinition, source:AssemblyDefinition):Void {
    for (occurrence in definition.occurrences) for (original in source.occurrences) if (original.id == occurrence.id) {
      occurrence.includePath = original.includePath;
      occurrence.groupPath = original.groupPath;
      if (original.selectionKinds != null) occurrence.selectionKinds = original.selectionKinds.copy();
      for (entry in source.definitions) if (entry.id
        == original.definition) for (target in definition.definitions) if (target.id == occurrence.definition) {
        target.robotFlangeConnector = entry.robotFlangeConnector;
        if (entry.collisionHulls != null) target.collisionHulls = [for (hull in entry.collisionHulls) hull.copy()];
      }
    }
    for (joint in definition.joints) for (original in source.joints) if (original.id
      == joint.id) joint.includePath = original.includePath;
  }

  /**
	 * Points every occurrence at its shared definition (`definitionByOccurrence`; an occurrence missing
	 * from it keeps its own) and drops the definitions nothing points at any more. A kept definition
	 * takes the connectors of every occurrence that shares it; two occurrences may name the same
	 * connector only with the same frame, since the scene holds one frame per name.
	 */
  public static function shareDefinitions(definition:AssemblyDefinition,
      definitionByOccurrence:Map<String, String>):Void {
    function sharedId(id:String):String {
      var shared = definitionByOccurrence.get(id);
      return shared == null ? id : shared;
    }
    var kept = new Map<String, AssemblyComponentDefinition>();
    for (component in definition.definitions) if (sharedId(component.id) == component.id) kept.set(component.id,
      component);
    for (component in definition.definitions) {
      var owner = kept.get(sharedId(component.id));
      if (owner == null) throw 'Shared definition "${sharedId(component.id)}" is not in the assembly';
      if (owner == component) continue;
      for (connector in component.connectors) {
        var existing = [for (candidate in owner.connectors) if (candidate.name == connector.name) candidate];
        if (existing.length == 0) owner.connectors.push(connector);
        else if (!sameFrame(existing[0].frame, connector.frame))
          throw 'Occurrences sharing "${owner.id}" give connector "${connector.name}" different frames';
      }
    }
    definition.definitions = [for (component in definition.definitions) if (kept.exists(component.id)) component];
    for (occurrence in definition.occurrences) occurrence.definition = sharedId(occurrence.id);
  }

  /**
	 * One scene part: tessellated mesh, material colour and mass properties. Closes `part`. The mesh
	 * `maxGeometricFaces` bounds automatic face-mate descriptors (0 keeps all); explicit
     * assembly connectors and the complete mesh remain available. The mesh
	 * deviates from the solid by a small fraction of its size, or by at most `deflection` (in the part's
	 * units) when given, for a mesh that is measured against rather than only looked at.
	 */
  public static function part(id:String,
      name:String,
      part:Part,
      materialId:String,
      ?deflection:Float,
      ?massProperties:MassProperties,
      maxGeometricFaces:Int = 0,
      inspectionGeometry:Bool = true,
      ?proxyHulls:Array<Array<Float>>):SceneArtifactPart {
    var key:Null<String> = null;
    try key = partKey(part, materialId, deflection, massProperties, maxGeometricFaces, inspectionGeometry, proxyHulls)
    catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('AssemblyPreview: skipping part cache for "$id": ${error.message}\n');
    }
    var built = false;
    var result = parts.get(key, () -> {
      built = true;
      // Stored under a fixed id and name: they belong to the caller, not to the geometry.
      return buildPart("part",
        "part",
        part,
        materialId,
        deflection,
        massProperties,
        maxGeometricFaces,
        inspectionGeometry,
        proxyHulls);
    });
    if (!built) part.close();
    result.id = id;
    result.name = name;
    return result;
  }

  /**
   * A scene part is a function of the solid's content, not of where it came from, so the key is the solid's bytes (taken before
   * it is meshed, which changes what it writes afterwards) with the material, tessellation, mass and face-limit inputs. A solid
   * that was already meshed writes other bytes: that is a miss, never a wrong hit.
   */
  static function partKey(part:Part,
      materialId:String,
      deflection:Null<Float>,
      mass:Null<MassProperties>,
      maxFaces:Int,
      inspectionGeometry:Bool,
      proxyHulls:Null<Array<Array<Float>>>):String {
    var digest = std.crypto.Sha256.digest(part.shape.toBytes());
    var hex = new StringBuilder();
    for (index in 0...digest.length) hex.append(std.text.Format.hex(digest.get(index), 2).toUpperCase());
    var massText = massKey(mass);
    var proxyText = proxyHulls == null ? "" : "|proxy:" + materia.project.CanonicalJson.digest(proxyHulls);
    return hex.toString() + "|" + materialId + "|" + (deflection
      == null ? "relative" : ComponentNumberKey.encode(deflection)) + "|" + massText + "|" + maxFaces
      + (inspectionGeometry ? "" : "|plan") + proxyText;
  }


  static function massKey(mass:Null<MassProperties>):String {
    if (mass == null) return "none";
    var inertia = mass.inertia == null ? "none" : [for (v in [
      mass.inertia.xx,
      mass.inertia.xy,
      mass.inertia.xz,
      mass.inertia.yy,
      mass.inertia.yz,
      mass.inertia.zz
    ]) ComponentNumberKey.encode(v)].join(",");
    return ComponentNumberKey.encode(mass.mass)
      + "|" + ComponentNumberKey.encode(mass.centreOfMass.x) + "," + ComponentNumberKey.encode(mass.centreOfMass.y)
      + "," + ComponentNumberKey.encode(mass.centreOfMass.z) + "|" + inertia + "|" + switch mass.source {
        case Declared:
          "declared";
        case EffectiveDensity(density):
          "density:" + ComponentNumberKey.encode(density);
        case Modelled:
          "modelled";
        case Computed(detail):
          "computed:" + '$detail';
      };
  }

  /**
   * The scene part of a component's preview. When the component is named by its recipe (`geometryKey`), the key is that name, so a
   * component seen before costs nothing, not even building its solid; otherwise the solid is built and the part is keyed on its content (`part`).
   */
  static function componentPart(id:String,
      name:String,
      component:machinekit.component.MachineComponent,
      mass:MassProperties,
      maxGeometricFaces:Int,
      detail:ComponentDetail = Preview,
      inspectionGeometry:Bool = true,
      ?proxyHulls:Array<Array<Float>>):SceneArtifactPart {
    var geometry = component.geometryKey(detail);
    var proxyText = proxyHulls == null ? "" : "|proxy:" + materia.project.CanonicalJson.digest(proxyHulls);
    var key:Null<String> = geometry.startsWith("instance|")
      ? null : geometry + "|" + massKey(mass) + "|" + maxGeometricFaces
      + (inspectionGeometry ? "" : "|plan") + proxyText;
    var result = componentParts.get(key,
      () -> part("part",
      "part",
      component.geometry(detail),
      component.materialId,
      null,
      mass,
      maxGeometricFaces,
      inspectionGeometry,
      proxyHulls));
    result.id = id;
    result.name = name;
    return result;
  }

  static function copyPart(value:SceneArtifactPart):SceneArtifactPart {
    var copy:SceneArtifactPart = {
      id: value.id,
      name: value.name,
      red: value.red,
      green: value.green,
      blue: value.blue,
      vertexCount: value.vertexCount,
      indexCount: value.indexCount,
      vertices: value.vertices,
      normals: value.normals,
      indices: value.indices,
      faceRanges: value.faceRanges
    };
    if (value.closed != null) copy.closed = value.closed;
    if (value.appearance != null) copy.appearance = value.appearance;
    if (value.materialId != null) copy.materialId = value.materialId;
    if (value.materialDensity != null) copy.materialDensity = value.materialDensity;
    if (value.materialSpec != null) copy.materialSpec = value.materialSpec;
    if (value.volume != null) copy.volume = value.volume;
    if (value.centerOfMass != null) copy.centerOfMass = value.centerOfMass;
    if (value.inertia != null) copy.inertia = value.inertia;
    if (value.physicalMassKg != null) copy.physicalMassKg = value.physicalMassKg;
    if (value.physicalMassDeclared != null) copy.physicalMassDeclared = value.physicalMassDeclared;
    if (value.physicalInertiaKgM2 != null) copy.physicalInertiaKgM2 = value.physicalInertiaKgM2;
    if (value.edgeSegments != null) copy.edgeSegments = value.edgeSegments;
    if (value.edgeIds != null) copy.edgeIds = value.edgeIds;
    if (value.faceDescriptors != null) copy.faceDescriptors = value.faceDescriptors;
    if (value.threads != null) copy.threads = value.threads;
    if (value.details != null) copy.details = value.details;
    return copy;
  }

  static final componentParts:machinekit.cache.Memo<SceneArtifactPart> =
    new machinekit.cache.Memo<SceneArtifactPart>("scene-component-part",
    256,
    copyPart);

  static final parts:machinekit.cache.Memo<SceneArtifactPart> =
    new machinekit.cache.Memo<SceneArtifactPart>("scene-part",
    256,
    copyPart);

  static function buildPart(id:String,
      name:String,
      part:Part,
      materialId:String,
      deflection:Null<Float>,
      massProperties:Null<MassProperties>,
      maxGeometricFaces:Int,
      inspectionGeometry:Bool = true,
      ?proxyHulls:Array<Array<Float>>):SceneArtifactPart {
    var material = MaterialLibrary.require(materialId);
    var color = material.visual.baseColor;
    try {
      var physical:cadkit.PhysicalProperties;
      if (!inspectionGeometry && massProperties != null && massProperties.inertia != null
        && switch massProperties.source {
          case Computed(_): true;
          case _: false;
        }) {
        var density = material.physical.density * 1e-9;
        var inertia = massProperties.inertia;
        physical = new cadkit.PhysicalProperties(massProperties.mass / density,
          0,
          massProperties.centreOfMass,
          inertia.scaled(1 / density));
      } else {
        physical = part.massProperties();
      }
      // Semantic thread packets refer to actual tessellated face ranges.
      var threads = Threads.renderData(part.shape);
      var proxy = proxyHulls == null || (threads != null && threads.length > 0) ? null : boundsMesh(proxyHulls);
      var mesh:Null<cadkit.Mesh> = proxy == null
        ? (deflection == null ? part.shape.tessellateRelative() : part.shape.tessellate(deflection)) : null;
      var mass = massProperties == null ? physical.volume * 1e-9 * material.physical.density : massProperties.mass;
      var centre = massProperties == null ? physical.centerOfMass : massProperties.centreOfMass;
      // A declared mass without its own tensor uses the CAD shape's distribution, scaled to
      // that mass. Explicit component inertia is already in kg mm².
      var tensor = massProperties == null
        || massProperties.inertia == null
        ? physical.inertia.scaled(mass / physical.volume * Math.pow(LengthUnit.metresPerUnit("mm"),
        2)) : massProperties.inertia.scaled(Math.pow(LengthUnit.metresPerUnit("mm"),
        2));
      var result:SceneArtifactPart = {id: id,
        name: name,
        closed: part.shape.hasSolidBoundary(),
        red: color[0],
        green: color[1],
        blue: color[2],
        appearance: MaterialLibrary.appearance(materialId),
        materialId: materialId,
        materialDensity: material.physical.density,
        materialSpec: material.physical.spec,
        vertexCount: mesh == null ? 8 : mesh.vertexCount,
        indexCount: mesh == null ? 36 : mesh.indexCount,
        volume: physical.volume,
        centerOfMass: [centre.x, centre.y, centre.z],
        inertia: [
          physical.inertia.xx,
          physical.inertia.xy,
          physical.inertia.xz,
          physical.inertia.xy,
          physical.inertia.yy,
          physical.inertia.yz,
          physical.inertia.xz,
          physical.inertia.yz,
          physical.inertia.zz
        ],
        physicalMassKg: mass,
        physicalMassDeclared: massProperties != null && switch massProperties.source {
          case Declared:
            true;
          case EffectiveDensity(_):
            true;
          case Modelled:
            true;
          case Computed(_):
            false;
        },
          physicalInertiaKgM2: [
            tensor.xx,
            tensor.xy,
            tensor.xz,
            tensor.xy,
            tensor.yy,
            tensor.yz,
            tensor.xz,
            tensor.yz,
            tensor.zz
          ],
          vertices: proxy != null ? proxy.vertices : (cast mesh: cadkit.Mesh).vertices,
          normals: proxy != null ? proxy.normals : (cast mesh: cadkit.Mesh).normals,
          indices: proxy != null ? proxy.indices : (cast mesh: cadkit.Mesh).indices,
          edgeSegments: mesh == null ? null : mesh.edgeSegments,
          edgeIds: mesh == null ? null : mesh.edgeIds,
          faceDescriptors: !inspectionGeometry ? null : (maxGeometricFaces > 0
          && part.shape.subshapeCount(CadKit.ShapeKind.Face) > maxGeometricFaces ? null
          : cadkit.parametric.GeometricConnectors.describeFaces(part.shape)),
          threads: threads,
          details: proxy != null ? new Array<materia.project.SurfaceDetailRenderData>()
          : cadkit.threads.Details.renderData(part.shape),
          faceRanges: mesh == null ? [] : [for (range in mesh.faceRanges) {
            faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
          }]};
      part.close();
      return result;
    } catch (error:Exception) {
      part.close();
      throw error;
    }
  }

  /**
   * An enclosing render mesh for planning-only artifacts. Collision consumers
   * still use the authored definition's exact solids when refinement is needed.
   */
  static function boundsMesh(hulls:Array<Array<Float>>):{
    vertices:std.bytes.Bytes,
    normals:std.bytes.Bytes,
    indices:std.bytes.Bytes
  } {
    var low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    var high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (hull in hulls) for (i in 0...hull.length) {
      var value = hull[i], axis = i % 3;
      if (!Math.isFinite(value)) throw "Planning mesh needs finite authored solids";
      low[axis] = Math.min(low[axis], value);
      high[axis] = Math.max(high[axis], value);
    }
    for (i in 0...3) if (!Math.isFinite(low[i]) || high[i] <= low[i])
      throw "Planning mesh needs nonempty volumetric bounds";
    var vertices = std.bytes.Bytes.alloc(8 * 24),
      normals = std.bytes.Bytes.alloc(8 * 24),
      indices = std.bytes.Bytes.alloc(36 * 4);
    for (i in 0...8) for (axis in 0...3) {
      var upper = (i & (1 << axis)) != 0;
      vertices.setDouble((i * 3 + axis) * 8, upper ? high[axis] : low[axis]);
      normals.setDouble((i * 3 + axis) * 8, (upper ? 1 : -1) / Math.sqrt(3));
    }
    var faces = [
      0, 2, 3, 0, 3, 1,
      4, 5, 7, 4, 7, 6,
      0, 1, 5, 0, 5, 4,
      2, 6, 7, 2, 7, 3,
      0, 4, 6, 0, 6, 2,
      1, 3, 7, 1, 7, 5
    ];
    for (i in 0...faces.length) indices.setInt32(i * 4, faces[i]);
    return {vertices: vertices, normals: normals, indices: indices};
  }

  static function sameFrame(a:materia.assembly.AssemblyRecord.AssemblyFrame,
      b:materia.assembly.AssemblyRecord.AssemblyFrame):Bool {
    var tolerance = 1e-9;
    return Math.abs(a.x - b.x) <= tolerance
      && Math.abs(a.y - b.y) <= tolerance && Math.abs(a.z - b.z) <= tolerance && Math.abs(a.qx - b.qx) <= tolerance
      && Math.abs(a.qy - b.qy) <= tolerance && Math.abs(a.qz - b.qz) <= tolerance && Math.abs(a.qw - b.qw) <= tolerance;
  }
}
