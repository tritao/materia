package hobber.ui;

import hobber.session.HobbingSessionProvider;
import processkit.session.SessionProvider;

/** Workbench extensions contributed by the flexspline hobber UI kit. */
class HobberWorkbenchExtensions {
  public static function sessionProviders():Array<SessionProvider> return [HobbingSessionProvider()];
}
