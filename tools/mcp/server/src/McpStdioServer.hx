package materia.mcp.server;

import haxeon.mcp.McpProtocol;
import std.io.BufferedReader;
import std.io.IoError;
import std.io.Reader;
import std.io.Writer;

/**
 * Answers the messages of `input`, one JSON text on each line, on `output` until the input ends. The progress of a call is
 * written as it comes, before the answer.
 */
function serve(server:McpProtocol, input:Reader, output:Writer):Result<Void, IoError> {
  final lines = BufferedReader(input);
  function send(message:String):Result<Void, IoError> {
    try output.writeText(message + "\n");
    return output.flush();
  }
  while (true) {
    final line = try lines.readLine();
    if (line == null) return Ok();
    if (line.trim() == "") continue;
    // A command under way is not stopped when the client is gone: its progress is dropped, and serving ends after it.
    var written:Result<Void, IoError> = Ok();
    final response = server.handle(line, message -> {
      if (written.isOk()) written = send(message);
    });
    try written;
    if (response != null) try send(response);
  }
}
