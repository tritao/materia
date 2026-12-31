package materia.mcp.server;

import materia.mcp.server.CliDocumentHandler;

private typedef RegisteredHandler<Session> = {
  final handler:CliDocumentHandler<Session>;
  final order:Int;
}

/** CLI document handlers, one per id, ordered by priority and then by registration. */
class CliCommandRegistry<Session> {
  final entries:Array<RegisteredHandler<Session>> = [];
  final seen:Map<String, Bool> = [];

  public function new() {}

  /** Add `handler` unless one with its id is already registered. */
  public function add(handler:CliDocumentHandler<Session>):Void {
    final key = handler.id();
    if (seen.exists(key)) return;
    seen.set(key, true);
    entries.push({handler: handler, order: entries.length});
  }

  /** Every handler, highest priority first. */
  public function handlers():Array<CliDocumentHandler<Session>> {
    final sorted = entries.copy();
    sorted.sort((a, b) -> a.handler.priority() != b.handler.priority()
      ? std.Comparison.compare(b.handler.priority(), a.handler.priority())
      : std.Comparison.compare(a.order, b.order));
    return [for (entry in sorted) entry.handler];
  }

  /** The highest-priority handler matching optional `kind` and/or `path`. */
  public function resolve(path:String, ?kind:String):Null<CliDocumentHandler<Session>> {
    final all = handlers();
    final normKind = kind == null ? "" : kind.trim().toLowerCase();
    if (normKind != "") {
      for (h in all) {
        if (h.documentKind().toLowerCase() == normKind && h.matches(path)) return h;
      }
      for (h in all) {
        if (h.documentKind().toLowerCase() == normKind) return h;
      }
    }
    for (h in all) {
      if (h.matches(path)) return h;
    }
    return null;
  }
}
