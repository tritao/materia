package materia.component.commands;

import haxeon.mcp.CommandError;
import materia.component.ComponentRegistry;
import materia.component.commands.BlueprintCommandService.BlueprintPopulateFastenersRequest;
import materia.component.commands.BlueprintCommandService.BlueprintPopulateFastenersResult;
import materia.component.extensions.ExtensionCapability;

/** Capability contributed by a fastener extension so `BlueprintCommandHandler` stays free of ISO fastener tables. */
interface FastenerPopulatorCapability extends ExtensionCapability {
  function populateFasteners(source:String, registry:ComponentRegistry,
      request:BlueprintPopulateFastenersRequest):Result<BlueprintPopulateFastenersResult, CommandError>;
}
