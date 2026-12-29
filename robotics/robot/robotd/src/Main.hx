package robotd;

class Main {
  public static function main():Void {
    final host = RobotHost(std.process.Environment.arguments());
    host.run();
  }
}
