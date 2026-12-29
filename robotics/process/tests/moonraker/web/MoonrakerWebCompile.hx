import haxeon.platform.app.Runtime;
import materia.process.moonraker.MoonrakerClient;
import materia.process.moonraker.MoonrakerSocket;
class MoonrakerWebCompile {
  static function main() {
    final runtime = Runtime.start();
    final http = MoonrakerClient("127.0.0.1", 7125, runtime.events);
    final socket = MoonrakerSocket("127.0.0.1", 7125, runtime.events);
    socket.subscribe();
    http.status(value -> trace(value.state));
    while (runtime.events.poll()) {}
    http.poll(0);
    socket.poll(0);
    http.close();
    socket.close();
    runtime.dispose();
  }
}
