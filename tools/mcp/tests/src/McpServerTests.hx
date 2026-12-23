import MateriaMcpMain.protocol;
import MateriaMcpMain.serve;
import archkit.ArchCommandHandler;
import archkit.Plan;
import materia.commands.ProjectCommandHandler;
import std.bytes.Bytes;
import std.io.IoError;
import std.io.Reader;
import std.io.Writer;
import std.test.Expect;

/** Hands out its text a few bytes at a time, as a pipe may. */
private class TextInput implements Reader {
  final bytes:Bytes;
  var at = 0;

  public function new(text:String) bytes = Bytes.ofString(text);

  function readRange(buffer:Bytes, offset:Int, length:Int):Result<Int, IoError> {
    final count = length.min(bytes.length - at).min(7);
    buffer.blit(offset, bytes, at, count);
    at += count;
    return Ok(count);
  }
}

private class TextOutput implements Writer {
  public var text = "";

  public function new() {}

  function writeRange(buffer:Bytes, offset:Int, length:Int):Result<Void, IoError> {
    text += buffer.getString(offset, length);
    return Ok();
  }
}

@:test function servesBothKitsLineByLine():Void {
  final arch = new ArchCommandHandler(Plan.load(Embed.text("../../../../aec/archkit/examples/stack.hxd")).unwrap());
  final output = new TextOutput();
  final input = new TextInput([
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}',
    '{"jsonrpc":"2.0","method":"notifications/initialized"}',
    '',
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}\r',
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"project.summarize_scene"}}',
    '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"arch.resize_room","arguments":{"room":"a0","side":"east","target":4500}}}'
  ].join("\n"));
  Expect.that(serve(protocol(new ProjectCommandHandler(), arch), input, output).isOk());
  final lines = output.text.split("\n");
  Expect.equal(lines.length, 5);
  Expect.equal(lines[4], "");
  Expect.that(lines[0].contains('"serverInfo":{"name":"materia"'));
  Expect.that(lines[1].contains('"project.compile_assembly_hxd"') && lines[1].contains('"arch.resize_room"'));
  Expect.that(lines[2].contains("no_document") && lines[2].endsWith('"isError":true}}'));
  Expect.that(lines[3].startsWith('{"jsonrpc":"2.0","id":4,') && lines[3].endsWith('"isError":false}}'));
  Expect.that(lines[3].contains("\\\"areaM2\\\":13.5"));
}
