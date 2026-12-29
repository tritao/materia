package materia.process.screwdriving.openprotocol;

import std.bytes.Bytes;
/** Nonblocking owned byte transport, also implemented by scripted controllers. */
interface OpenProtocolTransport {
  function send(bytes:Bytes):Void;
  function receive():Bytes;
  function close():Void;
}
