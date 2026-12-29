package materia.process.screwdriving.openprotocol;

import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import std.bytes.Bytes;

/** NativeKit's asynchronous TCP transport; the process owner services the client. */
class OpenProtocolTcp implements OpenProtocolTransport implements std.Disposable {
  final transport:OwnedTransportHandle;
  var closed = false;
  public function new(host:String, port:Int) transport = TransportInterop.connect(host, port);
  public function send(bytes:Bytes):Void {
    if (closed) throw "Open Protocol TCP transport is closed";
    final status = TransportInterop.sendStatus(transport.borrow(), bytes);
    if (status != Result.Ok) throw 'Open Protocol TCP send failed: $status';
  }
  public function receive():Bytes {
    if (closed) throw "Open Protocol TCP transport is closed";
    return TransportInterop.receive(transport.borrow(), 2048);
  }
  public function close():Void {
    if (closed) return;
    closed = true;
    transport.close();
  }

  public function dispose():Void {
    close();
  }
}
