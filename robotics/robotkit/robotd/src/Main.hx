package robotd;

class Main {
  public static function main():Void {
    var host = new RobotHost(std.process.Environment.arguments());
    host.run();
  }
}
