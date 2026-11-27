package app;

import hobber.session.HobbingSessionProvider;
import machinekit.process.guard.EnclosureGuardSessionProvider;
import machinekit.process.pressbrake.PressBrakeSessionProvider;
import machinekit.process.program.MachineDigitalProgramSessionProvider;
import machinekit.process.program.MachineProgramSessionProvider;
import processkit.session.MissionSessionProvider;
import processkit.session.RobotMotionSessionProvider;
import processkit.session.SimulatedToolsSessionProvider;
import processkit.session.SessionBuild;
import processkit.session.SessionKey;
import processkit.session.SessionProvider;

/** The session providers the application builds its simulations with, in the order each build phase asks them. */
class AppSessionProviders {
  /** The editor scene the session is built from. */
  public static final SCENE = new SessionKey<EditorScene>("app.scene");
  /** The document session the session simulates. */
  public static final DOCUMENT = new SessionKey<ProjectDocumentSession>("app.document");

  /** Shares what the application supplies to its providers with a build before they are asked. */
  public static function prepare(build:SessionBuild, scene:EditorScene, document:Null<ProjectDocumentSession>):Void {
    build.put(SCENE, scene);
    if (document != null) build.put(DOCUMENT, document);
    build.put(MissionSessionProvider.SERVICES, MissionCellAdapters.services);
    build.put(MissionSessionProvider.POWER, (energy, mobileBase, robot, robotIndex, welder) -> new SimulatedMobilePower(
      energy,
      mobileBase,
      robot,
      build.simulation,
      robotIndex,
      build.timestep,
      welder
    ));
  }

  public static function standard():Array<SessionProvider> return [
    new CncSessionProvider(),
    new PressBrakeSessionProvider(),
    new PrintSessionProvider(),
    new MachineProgramSessionProvider(),
    new MachineDigitalProgramSessionProvider(),
    new RobotMotionSessionProvider(),
    new HobbingSessionProvider(),
    new EnclosureGuardSessionProvider(),
    new SimulatedToolsSessionProvider(),
    new MissionSessionProvider(),
    new WorkforceSessionProvider()
  ];
}
