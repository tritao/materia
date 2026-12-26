package tests;

class IntegrationMain {
  public static function main():Void {
    var arguments = std.process.Environment.arguments();
    // Workspace tests invoke the entry without arguments. The TCP client
    // needs the managed robotd fixture; world-tcp.sh calls back with --port
    // and --camera-fixture so that invocation runs the client directly.
    if (arguments.length == 0) {
      runFixture();
      return;
    }
    var port = parsePort(arguments);
    var host = parseHost(arguments);
    if (arguments.indexOf("--outbound-scheduler") >= 0) OutboundSchedulerIntegration.run(port);
    else if (arguments.indexOf("--perception") >= 0) PerceptionTcpIntegration.run(host, port);
    else if (arguments.indexOf("--subscriptions") >= 0) SubscriptionIntegration.run(host, port);
    else if (arguments.indexOf("--smoke") >= 0) RobotClientSmoke.run(host, port);
    else if (arguments.indexOf("--lease-timeout") >= 0) RobotSessionIntegration.runLeaseTimeout(host, port);
    else if (arguments.indexOf("--device") >= 0) RobotSessionIntegration.runDevice(host, port);
    else if (arguments.indexOf("--local-owner") >= 0) RobotSessionIntegration.runLocalOwner(host, port);
    else if (arguments.indexOf("--sessions") >= 0) RobotSessionIntegration.run(host, port);
    else if (arguments.indexOf("--restart-check") >= 0) WorldTcpIntegration.runRestartCheck(host, port);
    else WorldTcpIntegration.run(host, port, arguments.indexOf("--camera-fixture") >= 0);
  }

  static function runFixture():Void {
    var directory = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (true) {
      var script =
        std.fs.Path.of(directory).join("robotics").join("robotkit").join("tests").join("world-tcp.sh").toString();
      if (std.fs.Files.metadata(script).isOk()) {
        println("RobotKit TCP integration: starting the managed robotd fixture");
        switch new std.process.Command("bash").args([script]).status() {
          case Ok(Exited(0)):
          case Ok(Exited(code)): std.process.Environment.exit(code);
          case Ok(Signaled(signal)): std.process.Environment.exit(128 + signal);
          case Err(error): throw 'Failed to run $script: $error';
        }
        return;
      }
      var parent = ({var _p = std.fs.Path.of(directory).parent();
      _p == null ? "" : _p.toString();
      });
      if (parent == directory || parent == "")
        throw "Cannot locate robotics/robotkit/tests/world-tcp.sh; run the integration suite inside the repository";
      directory = parent;
    }
  }

  static function parseHost(arguments:Array<String>):String {
    for (argument in arguments) {
      if (argument.startsWith("--host=")) {
        var value = argument.removePrefix("--host=");
        if (value == "") throw "RobotKit integration test requires a nonempty --host";
        return value;
      }
    }
    return "127.0.0.1";
  }

  static function parsePort(arguments:Array<String>):Int {
    for (argument in arguments) {
      if (argument.startsWith("--port=")) {
        var value = (switch Int.parse(argument.removePrefix("--port=").trim()) {
          case Ok(v): v;
          case Err(_): null;
        });
        if (value == null || value <= 0 || value > 65535) throw "RobotKit integration test requires a valid --port";
        return value;
      }
    }
    return 17890;
  }
}
