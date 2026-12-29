package materia.process.moonraker;

import std.bytes.Bytes;
/** A response: status, headers and body. */
class HttpResponse {
  /** Empty when the HTTP backend does not expose a reason phrase (for example HTTP/2). */
  public final reason:String;

  public function new(public final status:Int, reason:String, public final headers:Map<String, String>,
      public final body:Bytes) {
    this.reason = reason;
  }

  public function header(name:String):Null<String> {
    final wanted = name.toLowerCase();
    for (key => value in headers) {
      if (key.toLowerCase() == wanted) return value;
    }
    return null;
  }

  public function text():String return body.toString();
}
