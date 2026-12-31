package materia.mcp.server;

import haxeon.mcp.CommandRegistry;
import haxeon.mcp.McpProtocol;
import std.collections.ReadonlyArray;
import std.rpc.ServiceDispatch.ServiceMethodInfo;

/**
 * A named group of commands a composition root or an extension contributes to a session. `build` runs each time the
 * commands are asked for. Any record of this shape is one, so contributors need no dependency on this package.
 */
typedef McpCommandDomain = {
  final name:String;
  final build:() -> Array<ServiceMethodInfo>;
}

/**
 * The command domains of one session, in registration order: what a `--domains` filter selects from and what an MCP
 * protocol is built over. A composition root extends it with its documents and registers its domains.
 */
class McpServerSession {
  final domainContributors:Array<McpCommandDomain> = [];

  public function new(final serverName:String, final serverVersion:String) {}

  /** Register a command domain contributor (built-in kit or external plugin) exposed through `protocol`. */
  public function registerDomain(name:String, escaping build:() -> Array<ServiceMethodInfo>):Void {
    domainContributors.push({name: name.trim().toLowerCase(), build: build});
  }

  /** Register each of `domains`, in order. */
  public function registerDomains(domains:ReadonlyArray<McpCommandDomain>):Void {
    for (domain in domains) registerDomain(domain.name, domain.build);
  }

  /**
   * All registered `ServiceMethodInfo` entries across the requested domains (or every registered domain when `domains` is
   * omitted), useful for exposing session commands to runtime extensions.
   */
  public function serviceMethods(?domains:Array<String>):Array<ServiceMethodInfo> {
    final filter = Map<String, Bool>();
    final useFilter = domains != null && domains.length > 0;
    if (domains != null) {
      for (raw in domains) {
        final name = raw.trim().toLowerCase();
        if (name != "") filter.set(name, true);
      }
    }
    final methods:Array<ServiceMethodInfo> = [];
    for (contributor in domainContributors) {
      if (!useFilter || filter.exists(contributor.name)) {
        for (method in contributor.build()) methods.push(method);
      }
    }
    return methods;
  }

  /** A protocol over the commands of the requested domains (or every registered domain when `domains` is null/empty). */
  public function protocol(?domains:Array<String>):McpProtocol {
    final registry = CommandRegistry();
    registry.register(serviceMethods(domains));
    return McpProtocol(registry, serverVersion, serverName);
  }

  /** Parse a comma-separated `--domains` value against the `valid` names. Null when it selects nothing. */
  public static function parseDomains(raw:Null<String>,
      valid:ReadonlyArray<String>):Result<Null<Array<String>>, String> {
    if (raw == null || raw.trim() == "") return Ok(null);
    final out:Array<String> = [];
    for (tok in raw.split(",")) {
      final name = tok.trim().toLowerCase();
      if (name == "") continue;
      if (!valid.contains(name)) {
        return Err('Unknown --domains entry "$name" (valid: ${valid.join(", ")})');
      }
      out.push(name);
    }
    return Ok(out.length == 0 ? null : out);
  }
}
