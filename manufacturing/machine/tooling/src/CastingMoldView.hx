package materia.machine.tooling;

import materia.assembly.AssemblyDefinitionFlattener;
import materia.assembly.AssemblyFrames as F;
import materia.presentation.AssemblyPresentation;
import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneArtifact.SceneArtifactPart;

/** A reference rendering of the casting, separate from physical mold members. */
class CastingMoldView {
  public static inline final REFERENCE_ID = "finished-casting";
  public static inline final AS_POURED_ID = "finished-casting-as-poured";
  public static inline final LIFTING_ID = "finished-casting-lifting-points";

  /** Add before generating presentations so their evidence fingerprints include
   * the complete scene. This reference contributes no extra mass or collision.
   */
  public static function geometry(scene:SceneArtifactData, body:SceneArtifactPart):Void {
    final definition = scene.assemblyDefinition;
    if (definition == null || scene.parts.any(part -> part.id
      == REFERENCE_ID)) {
      throw "Finished casting requires a unique assembly reference";
    }
    final referencePart:SceneArtifactPart = {
      id: REFERENCE_ID,
      name: "Finished casting",
      closed: body.closed,
      comparisonTarget: body.comparisonTarget,
      red: body.red,
      green: body.green,
      blue: body.blue,
      appearance: body.appearance,
      materialId: body.materialId,
      materialDensity: body.materialDensity,
      materialSpec: body.materialSpec,
      volume: body.volume,
      centerOfMass: body.centerOfMass,
      inertia: body.inertia,
      physicalMassKg: 0,
      physicalMassDeclared: true,
      physicalInertiaKgM2: [for (_ in 0...9) 0.0],
      vertexCount: body.vertexCount,
      indexCount: body.indexCount,
      vertices: body.vertices,
      normals: body.normals,
      indices: body.indices,
      edgeSegments: body.edgeSegments,
      edgeIds: body.edgeIds,
      faceRanges: body.faceRanges,
      faceDescriptors: body.faceDescriptors,
      threads: body.threads,
      details: body.details
    };
    scene.parts.push(referencePart);
    definition.definitions.push({id: REFERENCE_ID, connectors: [], collisionHulls: []});
    definition.occurrences.push({id: REFERENCE_ID,
      definition: REFERENCE_ID, initialPose: F.identity(), grounded: true});
  }

  public static function presentation(scene:SceneArtifactData,
      embedded:Array<String>,
      moldToService:materia.assembly.AssemblyRecord.AssemblyFrame,
      liftingIds:Array<String>):Void {
    materia.assembly.AssemblyCodec.validateFrame(moldToService);
    final presentation = scene.presentation;
    if (presentation == null
      || scene.assemblyDefinition == null) {
      throw "Finished casting requires the mold presentation";
    }
    final flat = AssemblyDefinitionFlattener.flattenView(scene.assemblyDefinition);
    final shown = [REFERENCE_ID].concat(embedded);
    for (id in shown) {
      if (flat.occurrences.count(part -> part.id
        == id) != 1) {
        throw "Unknown finished casting member: " + id;
      }
    }
    for (view in presentation.views) {
      view.visibility.push({
        select: {occurrence: REFERENCE_ID, subtree: false},
        mode: Hidden
      });
    }
    presentation.views.push(PresentationView(REFERENCE_ID,
      "Finished casting — installed",
      Frame([for (id in shown) {
        occurrence: id, subtree: false
      }], -1.1, 0.35, 1.15),
      [for (part in flat.occurrences) {
        select: {occurrence: part.id, subtree: false}, mode: shown.contains(part.id) ? Shown : Hidden
      }],
      [],
      0,
      Generated("casting-mold")));
    final installed = presentation.views[presentation.views.length - 1];
    installed.displayTransform = moldToService;
    presentation.views.push(PresentationView(AS_POURED_ID,
      "Finished casting — as poured",
      installed.camera,
      [for (rule in installed.visibility) {
        select: {occurrence: rule.select.occurrence, subtree: rule.select.subtree}, mode: rule.mode
      }],
      [],
      0,
      Generated("casting-mold")));
    if (liftingIds.length > 0) {
      for (id in liftingIds) {
        if (!embedded.contains(id)) throw "Lifting point is not a source insert: " + id;
        for (pi in 0...scene.parts.length) {
          if (scene.parts[pi].id == id) {
            final part = scene.parts[pi];
            scene.parts[pi] = {
              id: part.id,
              name: "Lifting point · " + id + " (capacity pending)",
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
              vertexCount: part.vertexCount,
              indexCount: part.indexCount,
              vertices: part.vertices,
              normals: part.normals,
              indices: part.indices,
              edgeSegments: part.edgeSegments,
              edgeIds: part.edgeIds,
              faceRanges: part.faceRanges,
              faceDescriptors: part.faceDescriptors,
              threads: part.threads,
              details: part.details
            };
          }
        }
      }
      presentation.views.push(PresentationView(LIFTING_ID,
        "Lifting points — capacity pending",
        installed.camera,
        [for (part in flat.occurrences) {
          select: {occurrence: part.id, subtree: false},
          mode: if (part.id == REFERENCE_ID) Transparent else if (liftingIds.contains(part.id)) Shown else Hidden
        }],
        [],
        0,
        Generated("casting-mold")));
      presentation.views[presentation.views.length - 1].displayTransform = moldToService;
      presentation.procedures.push({
        id: "locate-casting-lifting-points",
        label: "Locate lifting points (unqualified)",
        kind: Service,
        start: Assembled,
        source: Generated("casting-mold"),
        steps: [{
          id: "identify-lifting-connections",
          title: "Source lifting connections",
          instruction: "Identification only. Anchorage capacity, rated lifting hardware, rigging and the lift/flip procedure remain Pending.",
          view: LIFTING_ID,
          highlight: [for (id in liftingIds) {
            occurrence: id, subtree: false
          }],
          action: Note
        }]
      });
    }
    final definition = scene.assemblyDefinition;
    if (definition == null) throw "Casting mold scene is missing an assembly definition";
    materia.presentation.PresentationCodec.validate(definition, presentation);
  }
}
