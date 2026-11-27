package app;

import machinekit.process.pressbrake.PressBrakeSessionProvider;
import processkit.session.SessionProvider;

/** The session providers the application builds its simulations with, in the order each build phase asks them. */
class AppSessionProviders {
  public static function standard():Array<SessionProvider> return [new PressBrakeSessionProvider()];
}
