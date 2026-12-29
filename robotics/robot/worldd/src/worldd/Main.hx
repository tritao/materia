package worldd;

import haxeon.platform.app.Runtime;
import materia.robot.deployment.SerialDeployment;
import materia.robot.model.Joint;
import materia.robot.model.JointType;
import materia.robot.model.Link;
import materia.robot.model.RobotModel;
import materia.robot.world.WorldSnapshot;
import materia.robot.worldd.WorldHost;
import std.Int64;

/** Minimal headless composition runner for the existing RobotKit boundaries. */
class Main {
  public static function main():Void {
    final args = std.process.Environment.arguments();
    if (args.contains("--help")) {
      println("Usage: worldd [--robots=N] [--ticks=N] [--remote=HOST:PORT --deployment=FILE] [--help]");
      return;
    }
    final robotCount = option(args, "--robots=", 2);
    final tickCount = option(args, "--ticks=", 3);
    final remoteAddress = stringOption(args, "--remote=");
    final deploymentPath = stringOption(args, "--deployment=");
    if (robotCount < 0 || tickCount < 0 || (robotCount == 0
      && remoteAddress == null)) {
      throw "worldd: --robots and --ticks must be non-negative, with at least one robot";
    }
    if ((remoteAddress
      == null) != (deploymentPath == null)) {
      throw "worldd: --remote and --deployment must be provided together";
    }

    final host = WorldHost();
    var runtime:Null<Runtime> = null;
    defer {
      host.close();
      runtime?.dispose();
    }
    for (index in 0...robotCount) host.addSimulatedRobot('sim-$index', demoModel('sim-$index'));
    if (remoteAddress != null && deploymentPath != null) {
      final separator = remoteAddress.lastIndexOf(":");
      if (separator <= 0) throw "worldd: --remote must be HOST:PORT";
      final port = (switch Int.parse(remoteAddress.substr(separator + 1).trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (port == null || port <= 0 || port > 65535) throw "worldd: --remote port is invalid";
      runtime = Runtime.start();
      final identity = std.process.Environment.variable("ROBOTKIT_IDENTITY");
      final token = std.process.Environment.variable("ROBOTKIT_TOKEN");
      if (identity == null || token == null)
        throw "Robot credentials require an identity and a token of at least 16 characters";
      final remote = host.addRemoteRobot("remote",
        false,
        SerialDeployment(deploymentPath),
        materia.robot.auth.ClientCredentials(identity, token));
      remote.connect(remoteAddress.substr(0, separator), port, runtime.events);
    }
    var snapshot:Null<WorldSnapshot> = null;
    for (tick in 0...tickCount) {
      if (runtime != null) {
        while (runtime.events.poll()) {}
      }
      snapshot = host.step(Int64.ofInt((tick + 1) * 10_000_000));
    }
    if (snapshot == null) snapshot = host.world.snapshot();
    println('worldd: robots=${snapshot.robotIds().length} ' + 'sequence=${snapshot.sequence} ticks=$tickCount');
  }

  static function demoModel(name:String):RobotModel {
    final model = RobotModel(name);
    final base = model.addLink(Link("base"));
    final tool = model.addLink(Link("tool"));
    final joint = model.addJoint(Joint("shoulder", JointType.Revolute, base, tool));
    joint.limits.lower = -3.14;
    joint.limits.upper = 3.14;
    joint.limits.effort = 100.0;
    return model;
  }

  static function option(args:Array<String>, prefix:String, fallback:Int):Int {
    for (arg in args) {
      if (arg.indexOf(prefix) != 0) continue;
      final value = (switch Int.parse(arg.substr(prefix.length).trim()) {
        case Ok(v): v;
        case Err(_): null;
      });
      if (value == null) throw 'worldd: $prefix requires an integer';
      return value;
    }
    return fallback;
  }

  static function stringOption(args:Array<String>, prefix:String):Null<String> {
    for (arg in args) {
      if (arg.indexOf(prefix) == 0) {
        final value = arg.substr(prefix.length);
        if (value.length == 0) throw 'worldd: $prefix requires a value';
        return value;
      }
    }
    return null;
  }
}
