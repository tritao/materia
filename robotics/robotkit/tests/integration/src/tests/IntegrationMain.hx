package tests;

class IntegrationMain {
  public static function main():Void {
    final arguments = std.process.Environment.arguments();
    // Workspace tests invoke the entry without arguments. The TCP client
    // needs the managed robotd fixture; world-tcp.sh calls back with --port
    // and --camera-fixture so that invocation runs the client directly.
    if (arguments.length == 0) {
      runFixture();
      return;
    }
    final port = parsePort(arguments);
    final host = parseHost(arguments);
    if (arguments.contains("--outbound-scheduler")) OutboundSchedulerIntegration.run(port);
    else if (arguments.contains("--perception")) PerceptionTcpIntegration.run(host, port);
    else if (arguments.contains("--subscriptions")) SubscriptionIntegration.run(host, port);
    else if (arguments.contains("--smoke")) RobotClientSmoke.run(host, port);
    else if (arguments.contains("--lease-timeout")) RobotSessionIntegration.runLeaseTimeout(host, port);
    else if (arguments.contains("--device")) RobotSessionIntegration.runDevice(host, port);
    else if (arguments.contains("--local-owner")) RobotSessionIntegration.runLocalOwner(host, port);
    else if (arguments.contains("--sessions")) RobotSessionIntegration.run(host, port);
    else if (arguments.contains("--restart-check")) WorldTcpIntegration.runRestartCheck(host, port);
    else WorldTcpIntegration.run(host, port, arguments.contains("--camera-fixture"));
  }

  static function runFixture():Void {
    var directory = std.fs.Files.canonical(std.fs.Files.workingDirectory().toString()).unwrap().toString();
    while (true) {
      final script =
        std.fs.Path.of(directory).join("robotics").join("robotkit").join("tests").join("world-tcp.sh").toString();
      if (std.fs.Files.metadata(script).isOk()) {
        println("RobotKit TCP integration: starting the managed robotd fixture");
        switch std.process.Command("bash").args([script]).status() {
          case Ok(Exited(0)):
          case Ok(Exited(code)): std.process.Environment.exit(code);
          case Ok(Signaled(signal)): std.process.Environment.exit(128 + signal);
          case Err(error): throw 'Failed to run $script: $error';
        }
        return;
      }
      final parent = ({final _p = std.fs.Path.of(directory).parent();
      _p?.toString() ?? "";
      });
      if (parent == directory || parent == "")
        throw "Cannot locate robotics/robotkit/tests/world-tcp.sh; run the integration suite inside the repository";
      directory = parent;
    }
  }

  static function parseHost(arguments:Array<String>):String {
    for (argument in arguments) {
      if (argument.startsWith("--host=")) {
        final value = argument.removePrefix("--host=");
        if (value == "") throw "RobotKit integration test requires a nonempty --host";
        return value;
      }
    }
    return "127.0.0.1";
  }

  static function parsePort(arguments:Array<String>):Int {
    for (argument in arguments) {
      if (argument.startsWith("--port=")) {
        final value = (switch Int.parse(argument.removePrefix("--port=").trim()) {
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
