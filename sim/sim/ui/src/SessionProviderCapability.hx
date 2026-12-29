package materia.sim.ui;

import app.core.workbench.Workbench.WorkbenchCapability;
import app.core.workbench.WorkbenchRegistry;
import materia.process.session.SessionProvider;
import std.collections.ReadonlyArray;

/** Optional capability implemented by workbenches that contribute simulation `SessionProvider`s. */
interface SessionProviderContributor {
  public function sessionProviders():ReadonlyArray<SessionProvider>;
}

/** `WorkbenchCapability` wrapper contributing simulation `SessionProvider`s from a `DeclaredWorkbench`. */
class SessionProviderCapability implements WorkbenchCapability implements SessionProviderContributor {
  public function new(final providers:Array<SessionProvider>) {}

  public function sessionProviders():ReadonlyArray<SessionProvider> return providers;
}

/** Collects simulation `SessionProvider`s from active workbenches without coupling `Workbench` to `processkit-session`. */
class WorkbenchSessionProviders {
  public static function collect(registry:WorkbenchRegistry):Array<SessionProvider> {
    final result:Array<SessionProvider> = [];
    for (w in registry.all()) {
      if (!w.active()) continue;
      if (w is SessionProviderContributor) {
        for (provider in w.sessionProviders()) result.push(provider);
      }
      for (capability in w.capabilities()) {
        if (capability is SessionProviderContributor) {
          for (provider in capability.sessionProviders()) result.push(provider);
        }
      }
    }
    return result;
  }
}
