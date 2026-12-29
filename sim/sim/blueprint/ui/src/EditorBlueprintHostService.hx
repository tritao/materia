package materia.sim.blueprint.ui;

import materia.sim.blueprint.ui.BlueprintDocumentOpeners.BlueprintOpenHost;
import materia.sim.blueprint.ui.BlueprintHostService.BlueprintHostServices;
import materia.sim.blueprint.ui.FamilyPublishPanel.FamilyPublishDraft;
import materia.sim.blueprint.ui.ProjectFamilyDrafts.FamilyProjectSession;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantModelHooks;
import materia.sim.blueprint.ui.ProjectVariantModel.ProjectVariantSessionSurface;

/** The assembly workbench's services over the surfaces of the document in front. */
class EditorBlueprintHostService implements BlueprintHostService {
  public function new(final opener:() -> BlueprintOpenHost, final drafts:() -> FamilyProjectSession,
      final variants:() -> ProjectVariantSessionSurface, final hooks:ProjectVariantModelHooks) {}

  public static function register(host:app.core.workbench.Workbench.WorkbenchHost,
      service:EditorBlueprintHostService):Void
    host.extensions.set<BlueprintHostService>(BlueprintHostServices.HOST, service);

  public function retryBlueprintRegistry():Void _ = BlueprintAssemblyController.retryBlueprintRegistry(opener());
  public function createVariantModel():ProjectVariantModel return ProjectVariantModel(variants, hooks);
  public function familyDraft():Null<FamilyPublishDraft> return ProjectFamilyDrafts.of(drafts());
}
