package materia.machine.tooling;

import materia.project.SceneArtifact.SceneArtifactData;
import materia.project.SceneSourceMap;
import materia.tooling.casting.CastingMoldPlan;
import materia.tooling.casting.MoldCores;

/** Scene ownership and provenance come from the same plan as physical tooling. */
class MoldSceneSources {
  public static function features(plan:CastingMoldPlan, casting:materia.cad.modeling.Part):Array<SceneSourceFeature> {
    final shape = casting.shape;
    final count = shape.subshapeCount(CadKit.ShapeKind.Face);
    final result:Array<SceneSourceFeature> = [{
      id: plan.document.input.id,
      label: "Casting",
      occurrence: CastingMoldView.REFERENCE_ID,
      faces: [],
      whole: true
    }];
    for (cavity in materia.casting.CastingCavities.derive(plan.document.input.envelope, plan.document.input.features)) {
      final local = materia.machine.structural.CastingCavityCad.part(cavity);
      var world:Null<materia.cad.modeling.Part> = null;
      final indices:Array<Int> = [];
      try {
        world = materia.machine.assembly.PosedParts.moved(local, plan.document.setup.sourceToMold);
        for (index in 0...count) {
          final face = shape.subshape(CadKit.ShapeKind.Face, index);
          var common:Null<materia.cad.Shape> = null;
          try {
            common = face.common(world.shape);
            var area = 0.0;
            for (i in 0...common.subshapeCount(CadKit.ShapeKind.Face)) {
              final patch = common.subshape(CadKit.ShapeKind.Face, i);
              defer patch.close();
              area += patch.faceArea();
            }
            if (area > 1e-8) indices.push(index);
          } catch (error:Exception) {
            common?.close();
            face.close();
            throw error;
          }
          common.close();
          face.close();
        }
      } catch (error:Exception) {
        world?.close();
        local.close();
        throw error;
      }
      world.close();
      local.close();
      result.push({
        id: cavity.featureId,
        label: cavity.featureId,
        occurrence: CastingMoldView.REFERENCE_ID,
        faces: indices,
        whole: false
      });
    }
    return result;
  }

  public static function attach(data:SceneArtifactData,
      plan:CastingMoldPlan,
      features:Array<SceneSourceFeature>):SceneArtifactData {
    final definition = data.assemblyDefinition;
    if (definition == null) throw "Mold provenance requires its assembly";
    final groups = Map<String, String>();
    final links = Map<String, Array<String>>();
    function assign(id:String, path:String, sources:Array<String>):Void {
      if (groups.exists(id) && groups.get(id) != path) groups.set(id, "EPS cores/Shared supports");
      else groups.set(id, path);
      var ids = links.get(id);
      if (ids == null) {
        ids = [];
        links.set(id, ids);
      }
      for (source in sources) {
        if (!ids.contains(source)) ids.push(source);
      }
    }
    function insertSources(id:String):Array<String> {
      return [id].concat([for (feature in plan.document.input.features) if (feature.owner == id) feature.id]);
    }
    assign(CastingMoldView.REFERENCE_ID, "Casting", [plan.document.input.id]);
    for (panel in plan.panels.members) assign(panel.panel.id, "Mold shell", [plan.document.input.id]);
    for (former in plan.formers) {
      assign(former.volume.id,
        "Formers/" + former.featureIds.join(" + "), former.featureIds);
    }
    final supportPanels = [for (panel in plan.supportPanels) panel.panel.id => true];
    for (core in plan.cores) {
      final units = plan.coreUnits.filter(unit -> unit.coreIds.contains(core.id));
      final sources:Array<String> = [];
      final parents:Array<String> = [];
      for (unit in units) {
        if (!parents.contains(unit.featureId)) parents.push(unit.featureId);
        if (!sources.contains(unit.featureId)) sources.push(unit.featureId);
      }
      if (sources.length == 0) sources.push(core.featureId);
      if (parents.length == 0) parents.push(core.featureId);
      std.Comparison.sort(sources);
      std.Comparison.sort(parents);
      final path = "EPS cores/" + parents.join(" + ");
      for (id in MoldCores.assemblyMembers(core)) assign(id, path, sources);
      for (id in core.support.panelIds) {
        if (supportPanels.exists(id)) assign(id, path, sources);
      }
      for (id in core.support.bondedPanelIds) assign(id, path, sources);
      for (hardware in core.support.hardware) assign(hardware.id, path, sources);
    }
    for (insert in plan.document.input.inserts) {
      final id = plan.construction == SinglePocket
        ? insert.id : materia.tooling.ToolingIds.derive("insert-", insert.id);
      final occurrence = definition.occurrences.filter(item -> item.id == id);
      if (occurrence.length != 1) throw "Mold source insert has no unique occurrence: " + insert.id;
      features.push({id: insert.id, label: insert.label, occurrence: id, faces: [], whole: true});
      assign(id, "Inserts/" + insert.id, insertSources(insert.id));
    }
    for (fixture in plan.fixtures) {
      final path = "Inserts/" + fixture.insertId;
      final source = insertSources(fixture.insertId);
      for (volume in MoldFixtures.volumes(fixture)) assign(volume.id, path, source);
      for (fixing in fixture.fixings) assign(fixing.hardwareId, path, source);
      for (mask in fixture.boreMasks) {
        assign(mask.hardwareId, path, source);
        if (mask.farEndId != null) assign(mask.farEndId, path, source);
      }
      if (fixture.support is OnDatum(_, _, location)) {
        assign(location.primaryId, path, source);
        assign(location.secondaryId, path, source);
      }
    }
    for (anchor in CastingMoldCad.anchorComponents(plan)) {
      assign(anchor.id,
        "Inserts/" + anchor.insertId,
        insertSources(anchor.insertId));
    }
    for (seal in plan.seals) assign(seal.volume.id, "Inserts/" + seal.insertId, insertSources(seal.insertId));
    final members:Array<SceneSourceMember> = [];
    for (oi in 0...definition.occurrences.length) {
      final occurrence = definition.occurrences[oi];
      var source = links.get(occurrence.id);
      definition.occurrences[oi] = {
        id: occurrence.id,
        definition: occurrence.definition,
        initialPose: occurrence.initialPose,
        assembly: occurrence.assembly,
        grounded: occurrence.grounded,
        includePath: groups.exists(occurrence.id) ? groups.get(occurrence.id) : "Hardware",
        visible: occurrence.visible,
        groupPath: occurrence.groupPath,
        selectionKinds: occurrence.selectionKinds,
        includeFolder: occurrence.includeFolder
      };
      if (source == null) source = [];
      std.Comparison.sort(source);
      members.push({occurrence: occurrence.id, sources: source, shared: source.length == 0});
    }
    return {
      extensions: data.extensions,
      lengthUnit: data.lengthUnit,
      metresPerUnit: data.metresPerUnit,
      parts: data.parts,
      assemblyDefinition: data.assemblyDefinition,
      assemblyState: data.assemblyState,
      presentation: data.presentation,
      recipeDocument: data.recipeDocument,
      recipeDiagnostics: data.recipeDiagnostics,
      machining: data.machining,
      mobileBase: data.mobileBase,
      missions: data.missions,
      robotTools: data.robotTools,
      robotSensors: data.robotSensors,
      machineMotion: data.machineMotion,
      controllers: data.controllers,
      signals: data.signals,
      project: {dynamicParts: [], motions: [], sources: {features: features, members: members}},
      printing: data.printing,
      wireCutting: data.wireCutting
    };
  }
}
