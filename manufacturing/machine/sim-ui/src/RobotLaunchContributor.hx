package materia.machine.sim.ui;

import app.core.ui.LaunchContributor;
import app.core.ui.LaunchContributor.LaunchHost;
import app.core.workbench.Workbench.WorkbenchHost;
import materia.robot.auth.ClientCredentials;
import materia.robot.remote.RemoteRobot;
import materia.machine.sim.ui.MachineSimulationHostService.MachineSimulationServices;

private typedef RobotEndpoint = {
  final host:String;
  final port:Int;
}

/** Launch contributor handling `--robot=HOST:PORT` remote robot connection and continuous frames. */
class RobotLaunchContributor implements LaunchContributor {
  public static inline final ID = "materia.sim.remote-robot";

  public function new() {}

  public function id():String return ID;

  public function ownsArgument(arg:String):Bool return arg.startsWith("--robot=");

  public function usageSummary():String return "[--robot=HOST:PORT]";

  public function validateArgs(args:Array<String>):Bool {
    final raw = rawEndpoint(args);
    if (raw == null) return true;
    return parseEndpoint(raw) != null;
  }

  public function wantsContinuousFrames(args:Array<String>, _editor:Null<WorkbenchHost>):Bool
    return rawEndpoint(args) != null;

  public function applyLaunchArgs(args:Array<String>, host:LaunchHost):Void {
    final raw = rawEndpoint(args);
    if (raw == null) return;
    final endpoint = parseEndpoint(raw);
    if (endpoint == null) throw "Invalid --robot endpoint";
    final sim = host.editor().extensions.get(MachineSimulationServices.HOST);
    final events = host.events();
    if (sim == null || events == null) throw "--robot requires the desktop host event loop";
    final identity = #if wasm (null:Null<String>) #else std.process.Environment.variable("ROBOTKIT_IDENTITY") #end;
    final token = #if wasm (null:Null<String>) #else std.process.Environment.variable("ROBOTKIT_TOKEN") #end;
    final remote = RemoteRobot("warehouse/forklift-17", ClientCredentials(identity ?? "", token ?? ""));
    sim.machineSimulation.world.attach(remote);
    remote.connect(endpoint.host, endpoint.port, events);
  }

  static function rawEndpoint(args:Array<String>):Null<String> {
    var endpoint:Null<String> = null;
    for (arg in args) {
      if (arg.startsWith("--robot=")) endpoint = arg.removePrefix("--robot=");
    }
    return endpoint;
  }

  static function parseEndpoint(raw:String):Null<RobotEndpoint> {
    final pair = raw.splitOnceLast(":");
    if (pair == null || pair.before == "" || pair.after == "") {
      println("materia: --robot requires HOST:PORT");
      return null;
    }
    final parsedPort = (switch Int.parse(pair.after.trim()) {
      case Ok(v): (v:Null<Int>);
      case Err(_): null;
    });
    if (parsedPort == null || parsedPort <= 0 || parsedPort > 65535) {
      println("materia: --robot port must be an integer from 1 to 65535");
      return null;
    }
    return {host: pair.before, port: parsedPort};
  }
}
