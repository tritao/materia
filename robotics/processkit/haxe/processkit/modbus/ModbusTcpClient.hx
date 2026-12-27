package processkit.modbus;

import haxeon.platform.interop.TransportInterop;
import nativekit.ffi.NativeKitTypes;
import processkit.modbus.ModbusError;
import processkit.modbus.ModbusError.ModbusErrors;
import std.bytes.Bytes;

private class Request {
  public final pdu:Bytes;
  public final complete:(Bytes) -> Void;
  public function new(pdu:Bytes, complete:(Bytes) -> Void) {
    this.pdu = pdu;
    this.complete = complete;
  }
}

/** Nonblocking, single-transaction Modbus TCP client, polled by the process owner. */
class ModbusTcpClient implements std.Disposable {
  final transport:OwnedTransportHandle;
  public final unit:Int;
  public final timeout:Float;
  public private(set) var fault:Null<String> = null;
  public private(set) var faultError:Null<ModbusError> = null;
  final stream = new ModbusFrameStream();
  final queue:Array<Request> = [];
  public private(set) var sentBytes = 0;
  var pending:Null<Request> = null;
  var transaction = 0;
  var deadline = 0.0;
  var lastNow = -1.0;
  var closed = false;

  public static function tryConnect(host:String, port:Int, unit:Int,
      timeout:Float = 0.5):std.Result<ModbusTcpClient, ModbusError> {
    if (unit < 1 || unit > 247 || !Math.isFinite(timeout) || timeout <= 0.0)
      return Err(InvalidConfig("Invalid Modbus TCP configuration"));
    try {
      return Ok(new ModbusTcpClient(host, port, unit, timeout));
    } catch (error:Exception) {
      return Err(Transport(error.message));
    }
  }

  public function new(host:String, port:Int, unit:Int, timeout:Float = 0.5) {
    if (unit < 1 || unit > 247 || !Math.isFinite(timeout) || timeout <= 0.0) throw "Invalid Modbus TCP configuration";
    this.unit = unit;
    this.timeout = timeout;
    transport = TransportInterop.connect(host, port);
  }
  public function idle():Bool return pending == null && queue.length == 0;
  function enqueue(pdu:Bytes, complete:(Bytes) -> Void):Void {
    if (closed || fault != null) throw "Modbus client is disconnected";
    if (queue.length >= 64) throw "Modbus request queue exceeded";
    queue.push(new Request(pdu, complete));
  }
  public function write(address:Int, value:Int, complete:() -> Void):Void {
    var pdu = ModbusFrame.writeHolding(address, value);
    enqueue(pdu, (reply:Bytes) -> {
      if (reply.length != 5) throw "Malformed Modbus write response";
      for (i in 0...5) {
        if (reply.get(i) != pdu.get(i)) throw "Modbus write acknowledgement differs";
      }
      complete();
    });
  }
  public function writeMultiple(address:Int, values:Array<Int>, complete:() -> Void):Void {
    var pdu = ModbusFrame.writeMultiple(address, values);
    enqueue(pdu, (reply:Bytes) -> {
      if (reply.length != 5 || ModbusFrame.word(reply, 1) != address || ModbusFrame.word(reply,
        3) != values.length) {
        throw "Malformed Modbus multiple-write acknowledgement";
      }
      complete();
    });
  }
  public function read(address:Int, count:Int, complete:(Array<Int>) -> Void):Void {
    enqueue(ModbusFrame.readHolding(address, count), (reply:Bytes) -> {
      if (reply.length != 2 + count * 2 || reply.get(1) != count * 2) throw "Malformed Modbus read response";
      var values:Array<Int> = [];
      for (i in 0...count) values.push(ModbusFrame.word(reply, 2 + i * 2));
      complete(values);
    });
  }
  /** Discard unsent setpoints before a process stop; the in-flight transaction still has an acknowledgement. */
  public function discardQueued():Void queue.splice(0, queue.length);
  public function close():Void {
    if (closed) return;
    closed = true;
    queue.splice(0, queue.length);
    pending = null;
    transport.close();
  }

  public function dispose():Void {
    close();
  }
  function fail(error:ModbusError):std.Result<Bool, ModbusError> {
    faultError = error;
    fault = ModbusErrors.format(error);
    try close() catch (_:Exception) {}
    return Err(error);
  }

  public function tryPoll(now:Float):std.Result<Bool, ModbusError> {
    var existing = faultError;
    if (existing != null) return Err(existing);
    if (closed) return Err(Disconnected);
    try {
      if (!Math.isFinite(now) || now < lastNow) return fail(ClockMovedBackwards);
      lastNow = now;
      var bytes = TransportInterop.receive(transport.borrow(), 2048);
      if (bytes.length > 0) stream.feed(bytes);
      while (true) {
        var frame = stream.next();
        if (frame == null) break;
        var request = pending;
        if (request == null || frame.transaction != transaction || frame.unit != unit)
          return fail(UnexpectedTransaction("Unexpected Modbus transaction"));
        if (frame.pdu.get(0) == (request.pdu.get(0) | 128))
          return fail(ServerException(frame.pdu.length >= 2 ? frame.pdu.get(1) : -1));
        if (frame.pdu.get(0) != request.pdu.get(0))
          return fail(UnexpectedTransaction("Unexpected Modbus function"));
        pending = null;
        request.complete(frame.pdu);
      }
      if (pending != null && now >= deadline) return fail(Timeout);
      if (pending == null && queue.length > 0) {
        var request = queue.shift();
        if (request != null) {
          transaction = (transaction + 1) & 65535;
          pending = request;
          deadline = now + timeout;
          var encoded = new ModbusFrame(transaction, unit, request.pdu).encode();
          var status = TransportInterop.sendStatus(transport.borrow(), encoded);
          if (status != Result.Ok) return fail(Transport('Modbus transport send failed: $status'));
          sentBytes += encoded.length;
        }
      }
      return Ok(true);
    } catch (error:Exception) {
      return fail(MalformedResponse(error.message));
    }
  }

  public function poll(now:Float):Void {
    switch tryPoll(now) {
      case Ok(_):
      case Err(_):
    }
  }
}
