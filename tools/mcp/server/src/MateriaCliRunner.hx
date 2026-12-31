package materia.mcp.server;

import materia.mcp.server.CliDocumentHandler;
import materia.mcp.server.CliDocumentHandler.CliDocumentArgs;
import std.collections.ReadonlyArray;

/** A subcommand that takes its arguments as given, outside document dispatch. */
typedef CliCommand = {
  final name:String;
  final run:(Array<String>) -> Result<String, String>;
}

/** What a `MateriaCliRunner` says and runs: everything that names a file format or a domain. */
typedef CliProgram<Session> = {
  /** The text of `help`. */
  final usage:String;
  final commands:ReadonlyArray<CliCommand>;
  /** The file types listed when no handler takes a file. */
  final supportedFiles:String;
  /** What to say when a document verb (`check`, `inspect`, `render`, `export`) has no path. */
  final missingPath:(String) -> String;
  final findHandler:(String) -> Null<CliDocumentHandler<Session>>;
  /** A new session for one document command, which the runner closes. */
  final openSession:() -> Session;
  final closeSession:(Session) -> Void;
}

private typedef CliFlags = {
  final positional:Array<String>;
  final flags:Map<String, String>;
  final params:Array<String>;
}

/** Direct headless CLI dispatch: `help`, the document verbs and the program's own subcommands. */
class MateriaCliRunner<Session> {

  public function new(final program:CliProgram<Session>) {}

  public function isSubcommand(arg:String):Bool {
    return switch arg {
      case "check" | "inspect" | "render" | "export" | "help": true;
      default: program.commands.any(command -> command.name == arg);
    };
  }

  /** Execute one CLI invocation (`["check", "file"]`, etc.) and return its output or an error. */
  public function execute(args:Array<String>):Result<String, String> {
    if (args.length == 0 || args[0] == "help" || args[0] == "--help" || args[0] == "-h") {
      return Ok(program.usage);
    }
    final cmd = args[0];
    final rest = args.slice(1);
    return switch cmd {
      case "check": dispatch(cmd, rest, (h, a, s) -> h.check(a, s));
      case "inspect": dispatch(cmd, rest, (h, a, s) -> h.inspect(a, s));
      case "render": dispatch(cmd, rest, (h, a, s) -> h.render(a, s));
      case "export": dispatch(cmd, rest, (h, a, s) -> h.exportDocument(a, s));
      default:
        final command = program.commands.find(candidate -> candidate.name == cmd);
        command == null ? Err('Unknown command "$cmd"\n\n' + program.usage) : command.run(rest);
    };
  }

  function dispatch(verb:String, rawArgs:Array<String>,
      invoke:(CliDocumentHandler<Session>, CliDocumentArgs, Session) -> Result<String, String>):Result<String, String> {
    final parsed = parseFlags(rawArgs);
    if (parsed.positional.length == 0) return Err(program.missingPath(verb));
    final path = parsed.positional[0];
    final handler = program.findHandler(path);
    if (handler == null) {
      return Err('Unsupported file type for $verb: "$path" (expected ${program.supportedFiles})');
    }
    final session = program.openSession();
    defer program.closeSession(session);
    return invoke(handler, CliDocumentArgs(path, parsed.flags, parsed.params), session);
  }

  static function parseFlags(args:Array<String>):CliFlags {
    final positional:Array<String> = [];
    final flags = Map<String, String>();
    final params:Array<String> = [];
    var i = 0;
    while (i < args.length) {
      final a = args[i];
      if (a.startsWith("--")) {
        final key = a.removePrefix("--");
        final eq = key.splitOnce("=");
        if (eq != null) {
          if (eq.before == "param") {
            params.push(eq.after);
          } else {
            flags.set(eq.before, eq.after);
          }
        } else if (i + 1 < args.length && !args[i + 1].startsWith("--") && args[i + 1] != "-o") {
          if (key == "param") {
            params.push(args[i + 1]);
          } else {
            flags.set(key, args[i + 1]);
          }
          i++;
        } else {
          flags.set(key, "true");
        }
      } else if (a == "-o") {
        if (i + 1 < args.length) {
          flags.set("out", args[i + 1]);
          i++;
        } else {
          flags.set("out", "");
        }
      } else if (a.startsWith("-o") && a.byteLength() > 2) {
        flags.set("out", a.removePrefix("-o"));
      } else {
        positional.push(a);
      }
      i++;
    }
    return {positional: positional, flags: flags, params: params};
  }
}
