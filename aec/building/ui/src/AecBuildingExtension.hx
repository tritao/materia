package materia.building.ui;

import app.core.workbench.EditorExtension;
import app.core.workbench.EditorExtension.EditorExtensionManifest;
import app.core.workbench.EditorPluginBundle;
import app.core.workbench.EditorPluginBundle.ThumbnailMeshProvider;
import app.core.workbench.HostServices;
import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.Workbench.WorkbenchHost;
import app.core.workbench.WorkbenchContribution;
import materia.bim.ui.BimCapabilities.BuildingDomainContributor;
import materia.building.BuildingDomains;
import materia.building.commands.AecCommandHandler;
import materia.building.commands.AecCommandService.aecCommands;
import materia.building.delivery.PortugueseCodeRules;

/** Building delivery in the editor: the `aec` commands, building thumbnails and the Portuguese rules. */
class AecBuildingExtension implements EditorExtension {
  public function new() {}

  public function manifest():EditorExtensionManifest
    return EditorExtensionManifest("materia.aec", displayName: "Building delivery", dependsOn: ["materia.bim.ui"]);

  public function contribute(bundle:EditorPluginBundle):EditorPluginBundle
    return bundle.withWorkbenchContribution("bim",
      () -> WorkbenchContribution(capabilities: [PortugueseCodesCapability()]))
      .withDomainServiceSchemas(() -> aecCommands(AecCommandHandler()));

  public function onHostInit(host:WorkbenchHost):Void {
    final domainServices = host.extensions.get(HostServices.DOMAIN_SERVICES);
    if (domainServices != null) {
      final handler = AecCommandHandler();
      domainServices.registerDomain("aec", () -> aecCommands(handler));
    }
  }

  public function thumbnailMeshProviders():Array<ThumbnailMeshProvider> return [AecThumbnailProvider.meshItemsForPath];
}

private class PortugueseCodesCapability implements WorkbenchCapability implements BuildingDomainContributor {
  public function new() {}

  public function contribute(domains:BuildingDomains):BuildingDomains
    return domains with {rules: domains.rules.concat([PortugueseCodeRules()])};
}
