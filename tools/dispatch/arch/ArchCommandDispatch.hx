import archkit.ArchCommandService;
import std.rpc.ServiceDispatch;

/** The building commands as a table for `CommandRegistry.register`. */
// Outside every package's directory for the reason `ProjectCommandDispatch` gives.
function archCommands(service:ArchCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ArchCommandService>(service);
