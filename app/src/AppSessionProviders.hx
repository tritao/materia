package app;

import hobber.session.HobbingSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SessionProvider;

/** The session providers the application builds its simulations with, in the order each build phase asks them. */
class AppSessionProviders {
  public static function standard():Array<SessionProvider> return [
    new PressBrakeSessionProvider(),
    new MachineProgramSessionProvider(),
    new MachineDigitalProgramSessionProvider(),
    new RobotMotionSessionProvider(),
    new HobbingSessionProvider(),
    new EnclosureGuardSessionProvider()
  ];
}
