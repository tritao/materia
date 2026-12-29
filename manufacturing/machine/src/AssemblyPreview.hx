package materia.machine.assembly;

import materia.cad.modeling.AssemblyModel;
import materia.cad.modeling.Part;
import materia.cad.threads.Threads;
import materia.machine.component.ComponentDetail;
import materia.machine.component.ComponentNumberKey;
import materia.machine.component.MassProperties;
import materia.machine.component.MassProperties.MassSource;
import materia.assembly.AssemblyDefinition;
import materia.assembly.AssemblyDefinition.AssemblyComponentDefinition;
import materia.project.Appearance.Appearances;
import materia.material.MaterialLibrary;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;
import materia.spatial.LengthUnit;
import std.text.StringBuilder;

/** Optional tessellation, mass properties, and face-limit settings for `AssemblyPreview.part`. */
typedef PreviewPartOptions = {
  ?deflection:Float,
  ?massProperties:MassProperties,
  ?maxGeometricFaces:Int,
  ?inspectionGeometry:Bool,
  ?proxyHulls:Array<Array<Float>>
}

private typedef PartRenderOptions = {
  var maxGeometricFaces:Int;
  var inspectionGeometry:Bool;
  var proxyHulls:Null<Array<Array<Float>>>;
}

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
    final definition = data.assemblyDefinition;
    if (definition == null) throw "Scene has no assembly to mark visual-only parts in";
    final listed = [for (id in occurrences) id => true];
    final marked = Map<String, Bool>();
    var found = 0;
    for (occurrence in definition.occurrences) {
      if (listed.exists(occurrence.id)) {
        marked.set(occurrence.definition, true);
        found++;
      }
    }
    if (found != occurrences.length) throw "Visual-only parts name occurrences the scene does not have";
    for (occurrence in definition.occurrences) {
      if (marked.exists(occurrence.definition)
        && !listed.exists(occurrence.id)) {
        throw 'Visual-only definition "${occurrence.definition}" is shared with collidable "${occurrence.id}"';
      }
    }
    for (i in 0...definition.definitions.length) {
      final component = definition.definitions[i];
      if (marked.exists(component.id)) {
        definition.definitions[i] = {
          id: component.id,
          connectors: component.connectors,
          robotFlangeConnector: component.robotFlangeConnector,
          collisionHulls: []
        };
      }
    }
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
      ?massOf:(materia.machine.component.MachineComponent) -> MassProperties,
      inspectionGeometry:Bool = true,
      ?detailFor:(String) -> ComponentDetail):SceneArtifactData {
    if (maxGeometricFaces < 0) throw "Preview geometric-face limit must be nonnegative";
    assembly.validate();
    final model = AssemblyModel("mm");
    assembly.addTo(model, "");
    final parts:Array<SceneArtifactPart> = [];
    final baseMotion = movingBelts(assembly);
    final contacts:Array<materia.project.SceneArtifact.SceneArtifactHullContact> = [];
    for (entry in assembly.components()) {
      final surface = entry.component.simulationContact();
      if (surface != null) contacts.push({occurrence: entry.id, surface: surface});
    }
    final patterns:Array<materia.project.SceneArtifact.SceneArtifactPrintedPattern> = [];
    for (entry in assembly.components()) {
      for (pattern in entry.component.printedPatterns()) {
        final frame = pattern.frame;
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
    }
    final machineMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion = {
      belts: baseMotion.belts,
      program: baseMotion.program,
      virtualDevice: baseMotion.virtualDevice,
      contacts: contacts.length > 0 ? contacts : null,
      digitalProgram: baseMotion.digitalProgram,
      pressBrake: baseMotion.pressBrake,
      hobbing: baseMotion.hobbing,
      enclosureGuard: baseMotion.enclosureGuard,
      cableChains: baseMotion.cableChains,
      printedPatterns: patterns.length > 0 ? patterns : null
    };
    final definitionByOccurrence = Map<String, String>();
    final definition = model.definition(assemblyId);
    final definitions:Map<String, AssemblyComponentDefinition> = [for (item in definition.definitions) item.id => item];
    final definitionByDesignation = Map<String, Array<String>>();
    final histories:Array<materia.project.SceneArtifact.SceneArtifactHistory> = [];
    final steps:Array<materia.project.SceneSourceMap.SceneSourceFeature> = [];
    final historyOf = Map<String, materia.machine.component.PartRecordings.RecordedHistory>();
    for (entry in assembly.components()) {
      if ((#if wasm (null:Null<String>) #else std.process.Environment.variable("MACHINEKIT_PREVIEW_TRACE") #end) == "1")
        {
        println("Assembly preview mass: " + entry.id);
        _ = std.io.Stdio.stdout().flush();
      }
      final detail = detailFor == null ? ComponentDetail.Preview : detailFor(entry.id);
      var prepared:Null<{part:Part, mass:MassProperties}> = null;
      defer {
        prepared?.part?.close();
      }
      if (!inspectionGeometry && massOf == null) prepared = entry.component.geometryWithMass(detail);
      final collision = materia.machine.component.CollisionHullFacet.of(entry.component);
      final mass = if (massOf != null) massOf(entry.component) else if (prepared == null)
        entry.component.massProperties(detail) else prepared.mass;
      final inertia = mass.inertia;
      final inertiaKey:Null<Array<Float>> = inertia == null ? null : [
        inertia.xx,
        inertia.xy,
        inertia.xz,
        inertia.yy,
        inertia.yz,
        inertia.zz
      ];
      final declared = switch mass.source {
        case Declared:
          true;
        case EffectiveDensity(_):
          true;
        case Modelled:
          true;
        case Computed(_):
          false;
      };
      final massKey = materia.project.CanonicalJson.write({
        mass: mass.mass,
        centre: [mass.centreOfMass.x, mass.centreOfMass.y, mass.centreOfMass.z],
        inertia: inertiaKey,
        declared: declared
      });
      final designationKey = entry.component.designation + "|" + entry.component.materialId + "|" + '$detail' + "|"
        + massKey + (collision == null ? "" : materia.project.CanonicalJson.write(collision.hulls));
      var candidates = definitionByDesignation.get(designationKey);
      final component = definitions.get(entry.id);
      if (component == null) throw 'Preview has no definition for "${entry.id}"';
      var definitionId:Null<String> = null;
      if (candidates != null) {
        for (candidate in candidates) {
          final owner = definitions.get(candidate);
          if (owner == null) throw 'Preview lost shared definition "$candidate"';
          var compatible = true;
          for (connector in component.connectors) {
            for (existing in owner.connectors) {
              if (connector.name == existing.name
                && !sameFrame(connector.frame,
                existing.frame)) {
                compatible = false;
              }
            }
          }
          if (compatible) {
            definitionId = candidate;
            break;
          }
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
        final proxyHulls = !inspectionGeometry && collision != null ? collision.hulls : null;
        var rendered:SceneArtifactPart;
        if (prepared != null) {
          final renderPart = prepared.part;
          prepared = null; // part() consumes this owned build, including on failure.
          rendered = part(definitionId,
            entry.component.designation,
            renderPart,
            entry.component.materialId,
            {
              massProperties: mass,
              maxGeometricFaces: maxGeometricFaces,
              inspectionGeometry: inspectionGeometry,
              proxyHulls: proxyHulls
            });
        } else {
          rendered = componentPart(definitionId,
            entry.component.designation,
            entry.component,
            mass,
            detail,
            {
              maxGeometricFaces: maxGeometricFaces,
              inspectionGeometry: inspectionGeometry,
              proxyHulls: proxyHulls
            });
        }
        final belt = entry.component as? materia.machine.motion.transmission.TimingBelt;
        if (belt != null) {
          final moving = [for (value in machineMotion.belts) if (value.occurrence == entry.id) value];
          rendered = displayBelt(rendered,
            belt,
            moving.length == 0 ? belt.wraps()[0].side : moving[0].wraps[moving[0].driverWrap].side);
        }
        final display = materia.machine.component.ComponentDisplayMesh.of(entry.component);
        if (display != null) rendered = displayMesh(rendered, display.build());
        parts.push(rendered);
        final history = (inspectionGeometry
          && detail == ComponentDetail.Preview) ? entry.component.recordedHistory() : null;
        if (history != null) {
          histories.push({occurrence: entry.id, document: history.document});
          // A display mesh is not divided into the solid's faces, so its steps have none to point at.
          historyOf.set(definitionId, rendered.faceRanges.length > 0 ? history : {
            document: history.document,
            steps: [for (step in history.steps) {id: step.id, label: step.label, faces: []}]
          });
        }
      }
      definitionByOccurrence.set(entry.id, definitionId);
      // The history is saved once per definition; every occurrence of it lists the steps, with the faces each made.
      final shared = historyOf.get(definitionId);
      if (shared != null) {
        for (step in shared.steps) {
          steps.push({
            id: entry.id + "#" + step.id,
            label: step.label,
            occurrence: entry.id,
            faces: step.faces,
            whole: false
          });
        }
      }
      // Accumulate connector names while choosing candidates: a later occurrence must also agree with
      // connectors contributed by an earlier sharer, not just those of the original component.
      final owner = definitions.get(definitionId);
      if (owner != null && owner
        != component) {
        for (connector in component.connectors) {
          if (!owner.connectors.any(existing -> existing.name
            == connector.name)) {
            owner.connectors.push(connector);
          }
        }
      }
    }
    final state = model.initialState(assemblyId).record();
    preserveOwnership(definition, assembly.definition());
    shareDefinitions(definition, definitionByOccurrence);
    final cell = ControllerWiring.of(assembly, definition);
    final result:SceneArtifactData = {
      lengthUnit: "mm",
      metresPerUnit: LengthUnit.metresPerUnit("mm"),
      parts: parts,
      assemblyDefinition: definition,
      assemblyState: state,
      machineMotion: machineMotion,
      controllers: cell?.controllers,
      signals: cell?.signals,
      project: histories.length == 0 ? null : {
        dynamicParts: [],
        motions: [],
        sources: {features: steps, members: []},
        histories: histories
      }
    };
    return result;
  }

  /** `scene` with the machine work given here in place of its own; what is left out stays as it was. */
  public static function withWork(scene:SceneArtifactData,
      ?machineMotion:materia.project.SceneArtifact.SceneArtifactMachineMotion,
      ?printing:materia.project.SceneArtifact.SceneArtifactPrinting):SceneArtifactData return {
        extensions: scene.extensions,
        lengthUnit: scene.lengthUnit,
        metresPerUnit: scene.metresPerUnit,
        parts: scene.parts,
        assemblyDefinition: scene.assemblyDefinition,
        assemblyState: scene.assemblyState,
        presentation: scene.presentation,
        recipeDocument: scene.recipeDocument,
        recipeDiagnostics: scene.recipeDiagnostics,
        machining: scene.machining,
        mobileBase: scene.mobileBase,
        missions: scene.missions,
        robotTools: scene.robotTools,
        robotSensors: scene.robotSensors,
        machineMotion: machineMotion ?? scene.machineMotion,
        controllers: scene.controllers,
        signals: scene.signals,
        project: scene.project,
        printing: printing ?? scene.printing
      };

  static function displayBelt(part:SceneArtifactPart, belt:materia.machine.motion.transmission.TimingBelt,
      side:Int):SceneArtifactPart {
    final mesh = materia.machine.motion.transmission.TimingBeltMesh.build(belt, 0.0, side);
    return displayMesh(part, mesh);
  }

  static function displayMesh(part:SceneArtifactPart,
      mesh:materia.machine.component.ComponentDisplayMesh.ComponentDisplayMeshData):SceneArtifactPart {
    final vertices = std.bytes.Bytes.alloc(mesh.positions.length * 8);
    final normals = std.bytes.Bytes.alloc(mesh.normals.length * 8);
    final indices = std.bytes.Bytes.alloc(mesh.indices.length * 4);
    for (i in 0...mesh.positions.length) vertices.setDouble(i * 8, mesh.positions[i]);
    for (i in 0...mesh.normals.length) normals.setDouble(i * 8, mesh.normals[i]);
    for (i in 0...mesh.indices.length) indices.setInt32(i * 4, mesh.indices[i]);
    return {
      id: part.id,
      name: part.name,
      closed: part.closed,
      comparisonTarget: part.comparisonTarget,
      red: part.red,
      green: part.green,
      blue: part.blue,
      appearance: part.appearance,
      materialId: part.materialId,
      materialDensity: part.materialDensity,
      materialSpec: part.materialSpec,
      volume: part.volume,
      centerOfMass: part.centerOfMass,
      inertia: part.inertia,
      physicalMassKg: part.physicalMassKg,
      physicalMassDeclared: part.physicalMassDeclared,
      physicalInertiaKgM2: part.physicalInertiaKgM2,
      vertexCount: (mesh.positions.length / 3).toInt(),
      indexCount: mesh.indices.length,
      vertices: vertices,
      normals: normals,
      indices: indices,
      edgeSegments: null,
      edgeIds: null,
      faceRanges: [],
      faceDescriptors: null,
      threads: Array<materia.project.ThreadRenderData>(),
      details: Array<materia.project.SurfaceDetailRenderData>()
    };
  }

  static function movingBelts(assembly:MachineAssembly):materia.project.SceneArtifact.SceneArtifactMachineMotion {
    final flat = assembly.derived();
    final belts:Array<materia.project.SceneArtifact.SceneArtifactBeltVisual> = [];
    for (path in flat.beltPaths) {
      if (!flat.hasMember(path.belt)) continue;
      final belt = flat.member(path.belt) as? materia.machine.motion.transmission.TimingBelt;
      if (belt == null) continue;
      final wraps = belt.wraps();
      var driver = -1;
      var driverJoint = "";
      for (i in 0...path.wraps.length) {
        for (motor in flat.motors) {
          for (joint in flat.definition.joints) {
            if (joint.id
              == motor.joint && joint.child == path.wraps[i].instanceId) {
              driver = i;
              driverJoint = motor.joint;
            }
          }
        }
      }
      if (driver < 0) continue;
      belts.push({
        occurrence: path.belt,
        pitch: belt.pitch,
        width: belt.width,
        thickness: belt.thickness,
        driverJoint: driverJoint,
        driverWrap: driver,
        driverSign: materia.machine.motion.transmission.BeltStretch.axisSign(assembly.definition(),
          materia.cad.modeling.AssemblyState(assembly.definition()),
          path.belt,
          driverJoint,
          path.wraps[driver].instanceId),
        wraps: [for (i in 0...path.wraps.length) {
          occurrence: path.wraps[i].instanceId,
          connector: path.wraps[i].connectorName, radius: wraps[i].radius, side: wraps[i].side
        }]
      });
    }
    final chains:Array<materia.project.SceneArtifact.SceneArtifactCableChainVisual> = [];
    for (entry in assembly.components()) {
      final routed = entry.component as? materia.machine.motion.RoutedCableChain;
      if (routed == null) continue;
      final chain = routed.chain;
      final parent = entry.id.splitOnceLast("/")?.before;
      final prefix = parent == null ? "" : parent + "/";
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
    for (i in 0...definition.occurrences.length) {
      var occurrence = definition.occurrences[i];
      for (original in source.occurrences) {
        if (original.id == occurrence.id) {
          occurrence = {
            id: occurrence.id,
            definition: occurrence.definition,
            initialPose: occurrence.initialPose,
            assembly: occurrence.assembly,
            grounded: occurrence.grounded,
            includePath: original.includePath,
            visible: occurrence.visible,
            groupPath: original.groupPath,
            selectionKinds: original.selectionKinds == null
              ? occurrence.selectionKinds : original.selectionKinds.copy(),
            includeFolder: occurrence.includeFolder
          };
          definition.occurrences[i] = occurrence;
          for (entry in source.definitions) {
            if (entry.id == original.definition) {
              for (j in 0...definition.definitions.length) {
                final target = definition.definitions[j];
                if (target.id == occurrence.definition) {
                  definition.definitions[j] = {
                    id: target.id,
                    connectors: target.connectors,
                    robotFlangeConnector: entry.robotFlangeConnector,
                    collisionHulls: entry.collisionHulls == null
                      ? target.collisionHulls
                      : [for (hull in entry.collisionHulls) hull.copy()]
                  };
                }
              }
            }
          }
        }
      }
    }
    for (i in 0...definition.joints.length) {
      var joint = definition.joints[i];
      for (original in source.joints) {
        if (original.id == joint.id) {
          joint = {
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
            closureTolerance: joint.closureTolerance,
            driven: joint.driven,
            includePath: original.includePath,
            passive: joint.passive,
            stop: joint.stop,
            biasForce: joint.biasForce
          };
          definition.joints[i] = joint;
        }
      }
    }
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
      final shared = definitionByOccurrence.get(id);
      return shared ?? id;
    }
    final kept = Map<String, AssemblyComponentDefinition>();
    for (component in definition.definitions) {
      if (sharedId(component.id) == component.id) {
        kept.set(component.id,
          component);
      }
    }
    for (component in definition.definitions) {
      final owner = kept.get(sharedId(component.id));
      if (owner == null) throw 'Shared definition "${sharedId(component.id)}" is not in the assembly';
      if (owner == component) continue;
      for (connector in component.connectors) {
        final existing = [for (candidate in owner.connectors) if (candidate.name == connector.name) candidate];
        if (existing.length == 0) owner.connectors.push(connector);
        else if (!sameFrame(existing[0].frame, connector.frame))
          throw 'Occurrences sharing "${owner.id}" give connector "${connector.name}" different frames';
      }
    }
    final keptList = [for (component in definition.definitions) if (kept.exists(component.id)) component];
    definition.definitions.truncate(0);
    for (component in keptList) definition.definitions.push(component);
    for (i in 0...definition.occurrences.length) {
      final occurrence = definition.occurrences[i];
      definition.occurrences[i] = {
        id: occurrence.id,
        definition: sharedId(occurrence.id),
        initialPose: occurrence.initialPose,
        assembly: occurrence.assembly,
        grounded: occurrence.grounded,
        includePath: occurrence.includePath,
        visible: occurrence.visible,
        groupPath: occurrence.groupPath,
        selectionKinds: occurrence.selectionKinds,
        includeFolder: occurrence.includeFolder
      };
    }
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
      ?options:PreviewPartOptions):SceneArtifactPart {
    final deflection = options?.deflection;
    final massProperties = options?.massProperties;
    final maxGeometricFaces = options?.maxGeometricFaces ?? 0;
    final inspectionGeometry = options?.inspectionGeometry ?? true;
    final proxyHulls = options?.proxyHulls;
    var key:Null<String> = null;
    try key = partKey(part, materialId, deflection, massProperties, maxGeometricFaces, inspectionGeometry, proxyHulls)
    catch (error:Exception) {
      _ = std.io.Stdio.stderr().writeText('AssemblyPreview: skipping part cache for "$id": ${error.message}\n');
    }
    var built = false;
    final result = parts.get(key, () -> {
      built = true;
      // Stored under a fixed id and name: they belong to the caller, not to the geometry.
      return buildPart("part",
        "part",
        part,
        materialId,
        deflection,
        massProperties,
        {
          maxGeometricFaces: maxGeometricFaces,
          inspectionGeometry: inspectionGeometry,
          proxyHulls: proxyHulls
        });
    });
    if (!built) part.close();
    return withIdentity(result, id, name);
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
    final digest = std.crypto.Sha256.digest(part.shape.toBytes());
    final hex = StringBuilder();
    for (index in 0...digest.length) hex.append(std.text.Format.hex(digest.get(index), 2).toUpperCase());
    final massText = massKey(mass);
    final proxyText = proxyHulls == null ? "" : "|proxy:" + materia.project.CanonicalJson.digest(proxyHulls);
    return hex.toString() + "|" + materialId + "|" + (deflection
      == null ? "relative" : ComponentNumberKey.encode(deflection)) + "|" + massText + "|" + maxFaces
      + (inspectionGeometry ? "" : "|plan") + proxyText;
  }

  static function massKey(mass:Null<MassProperties>):String {
    if (mass == null) return "none";
    final inertia = mass.inertia == null ? "none" : [for (v in [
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
   * The scene part of a component's preview. When the component is named by its recipe (`geometryCacheKey`), the key is that name, so a
   * component seen before costs nothing, not even building its solid; otherwise the solid is built and the part is keyed on its content (`part`).
   */
  static function componentPart(id:String,
      name:String,
      component:materia.machine.component.MachineComponent,
      mass:MassProperties,
      detail:ComponentDetail,
      options:PartRenderOptions):SceneArtifactPart {
    final maxGeometricFaces = options.maxGeometricFaces;
    final inspectionGeometry = options.inspectionGeometry;
    final proxyHulls = options.proxyHulls;
    final geometry = component.geometryCacheKey(detail);
    final proxyText = proxyHulls == null
      ? "" : "|proxy:" + materia.project.CanonicalJson.digest(proxyHulls);
    final key:Null<String> = if (geometry.startsWith("instance|")) null else geometry + "|" + massKey(mass) + "|"
      + maxGeometricFaces
      + (if (inspectionGeometry) "" else "|plan") + proxyText;
    final result = componentParts.get(key,
      () -> part("part",
      "part",
      component.geometry(detail),
      component.materialId,
      {
        massProperties: mass,
        maxGeometricFaces: maxGeometricFaces,
        inspectionGeometry: inspectionGeometry,
        proxyHulls: proxyHulls
      }));
    return withIdentity(result, id, name);
  }

  static function withIdentity(value:SceneArtifactPart, id:String, name:String):SceneArtifactPart return {
    id: id,
    name: name,
    closed: value.closed,
    comparisonTarget: value.comparisonTarget,
    red: value.red,
    green: value.green,
    blue: value.blue,
    appearance: value.appearance,
    materialId: value.materialId,
    materialDensity: value.materialDensity,
    materialSpec: value.materialSpec,
    volume: value.volume,
    centerOfMass: value.centerOfMass,
    inertia: value.inertia,
    physicalMassKg: value.physicalMassKg,
    physicalMassDeclared: value.physicalMassDeclared,
    physicalInertiaKgM2: value.physicalInertiaKgM2,
    vertexCount: value.vertexCount,
    indexCount: value.indexCount,
    vertices: value.vertices,
    normals: value.normals,
    indices: value.indices,
    edgeSegments: value.edgeSegments,
    edgeIds: value.edgeIds,
    faceRanges: value.faceRanges,
    faceDescriptors: value.faceDescriptors,
    threads: value.threads,
    details: value.details
  };

  static function copyPart(value:SceneArtifactPart):SceneArtifactPart return withIdentity(value, value.id, value.name);

  @:processWide("bounded thread-safe process-wide memo cache")
  static final componentParts:materia.machine.cache.Memo<SceneArtifactPart> =
    materia.machine.cache.Memo<SceneArtifactPart>("scene-component-part",
    256,
    copyPart);

  @:processWide("bounded thread-safe process-wide memo cache")
  static final parts:materia.machine.cache.Memo<SceneArtifactPart> =
    materia.machine.cache.Memo<SceneArtifactPart>("scene-part",
    256,
    copyPart);

  static function buildPart(id:String,
      name:String,
      part:Part,
      materialId:String,
      deflection:Null<Float>,
      massProperties:Null<MassProperties>,
      options:PartRenderOptions):SceneArtifactPart {
    final maxGeometricFaces = options.maxGeometricFaces;
    final inspectionGeometry = options.inspectionGeometry;
    final proxyHulls = options.proxyHulls;
    final material = MaterialLibrary.require(materialId);
    final color = material.visual.baseColor;
    defer part.close();
    var physical:materia.cad.PhysicalProperties;
    if (!inspectionGeometry && massProperties != null && massProperties.inertia != null
      && switch massProperties.source {
        case Computed(_): true;
        case _: false;
      }) {
      final density = material.physical.density * 1e-9;
      final inertia = massProperties.inertia;
      physical = materia.cad.PhysicalProperties(massProperties.mass / density,
        0,
        massProperties.centreOfMass,
        inertia.scaled(1 / density));
    } else {
      physical = part.massProperties();
    }
    // Semantic thread packets refer to actual tessellated face ranges.
    final threads = Threads.renderData(part.shape);
    final proxy = proxyHulls == null || (threads != null && threads.length > 0) ? null : boundsMesh(proxyHulls);
    var mesh:Null<materia.cad.Mesh> = null;
    var surface:{vertices:std.bytes.Bytes, normals:std.bytes.Bytes, indices:std.bytes.Bytes};
    if (proxy != null) {
      surface = proxy;
    }
    else {
      final tessellated = deflection == null ? part.shape.tessellateRelative() : part.shape.tessellate(deflection);
      mesh = tessellated;
      surface = {vertices: tessellated.vertices, normals: tessellated.normals, indices: tessellated.indices};
    }
    final mass = massProperties == null ? physical.volume * 1e-9 * material.physical.density : massProperties.mass;
    final centre = massProperties == null ? physical.centerOfMass : massProperties.centreOfMass;
    // A declared mass without its own tensor uses the CAD shape's distribution, scaled to
    // that mass. Explicit component inertia is already in kg mm².
    final tensor = (massProperties == null
      || massProperties.inertia == null)
      ? physical.inertia.scaled(mass / physical.volume * Math.pow(LengthUnit.metresPerUnit("mm"),
      2)) : massProperties.inertia.scaled(Math.pow(LengthUnit.metresPerUnit("mm"),
      2));
    final result:SceneArtifactPart = {id: id,
      name: name,
      closed: part.shape.hasSolidBoundary(),
      red: color[0],
      green: color[1],
      blue: color[2],
      appearance: Appearances.forMaterial(materialId),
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
        vertices: surface.vertices,
        normals: surface.normals,
        indices: surface.indices,
        edgeSegments: mesh?.edgeSegments,
        edgeIds: mesh?.edgeIds,
        faceDescriptors: if (!inspectionGeometry) null else if (maxGeometricFaces > 0
        && part.shape.subshapeCount(CadKit.ShapeKind.Face) > maxGeometricFaces) null
      else materia.cad.parametric.GeometricConnectors.describeFaces(part.shape),
        threads: threads,
        details: proxy != null ? Array<materia.project.SurfaceDetailRenderData>()
        : materia.cad.threads.Details.renderData(part.shape),
        faceRanges: mesh == null ? [] : [for (range in mesh.faceRanges) {
          faceIndex: range.faceIndex, firstIndex: range.firstIndex, indexCount: range.indexCount
        }]};
    return result;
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
    final low = [Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY, Math.POSITIVE_INFINITY];
    final high = [Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY, Math.NEGATIVE_INFINITY];
    for (hull in hulls) {
      for (i in 0...hull.length) {
        final value = hull[i], axis = i % 3;
        if (!Math.isFinite(value)) throw "Planning mesh needs finite authored solids";
        low[axis] = Math.min(low[axis], value);
        high[axis] = Math.max(high[axis], value);
      }
    }
    for (i in 0...3) {
      if (!Math.isFinite(low[i]) || high[i] <= low[i])
        throw "Planning mesh needs nonempty volumetric bounds";
    }
    final vertices = std.bytes.Bytes.alloc(8 * 24),
      normals = std.bytes.Bytes.alloc(8 * 24),
      indices = std.bytes.Bytes.alloc(36 * 4);
    for (i in 0...8) {
      for (axis in 0...3) {
        final upper = (i & (1 << axis)) != 0;
        vertices.setDouble((i * 3 + axis) * 8, upper ? high[axis] : low[axis]);
        normals.setDouble((i * 3 + axis) * 8, (upper ? 1 : -1) / Math.sqrt(3));
      }
    }
    final faces = [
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
    final tolerance = 1e-9;
    return Math.abs(a.x - b.x) <= tolerance
      && Math.abs(a.y - b.y) <= tolerance && Math.abs(a.z - b.z) <= tolerance && Math.abs(a.qx - b.qx) <= tolerance
      && Math.abs(a.qy - b.qy) <= tolerance && Math.abs(a.qz - b.qz) <= tolerance && Math.abs(a.qw - b.qw) <= tolerance;
  }
}
