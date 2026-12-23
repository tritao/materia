import materia.commands.ProjectCommandService;
import std.rpc.ServiceDispatch;

/** The project commands as a table for `CommandRegistry.register`. */
// Outside every package's directory on purpose: what the compiler makes for `ServiceDispatch.of` calls internals of the standard
// library, which it lets only code that belongs to no package use (E1031).
function projectCommands(service:ProjectCommandService):Array<ServiceMethodInfo>
  return ServiceDispatch.of<ProjectCommandService>(service);
