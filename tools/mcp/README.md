# Materia MCP server

Offers the commands of these services to an MCP client over standard input and output:

| Commands | Service | Reads its changes back with |
| --- | --- | --- |
| `project.*` | `materia.commands.ProjectCommandService` | `project.read_assembly_hxd`, `project.save` |
| `arch.*` | `archkit.ArchCommandService` | `arch.read_hxd`, `arch.save_plan` |
| `cad.*` | `cadkit.commands.CadCommandService` | `cad.read_document`, `cad.save_document`, `cad.export_step` |
| `assembly.*` | `cadkit.commands.AssemblyCommandService` | `assembly.read_definition`, `project.save` |
| `simulation.*` | `nativekit.sim.commands.SimulationCommandService` | `simulation.list_bodies` |

One session (`McpSession`) holds each document once: the project, the CAD part, the building plan and the simulation. The
project's assembly is the one the `assembly.*` commands edit, so `project.*` and `assembly.*` commands see each other's
changes at once and share one undo history. `project.inspect_session` reports every open document as it is.

Changes live in the server's memory until a save command writes them, and it replaces a file only with `overwrite`:

- `project.save` writes a scene as `.mtrg`. Any other assembly becomes `.assembly.hxd`, where an edit changes only the
  fields it is about and keeps the comments and formulas of the rest, or the bare definition as `.assembly.json`. New HXD
  source holds components, occurrences and mates; an assembly opened from a definition that has more, such as joints, is
  saved as `.assembly.json`. The result's `leftOut` says what the format cannot hold.
- `cad.save_document` writes the part and `arch.save_plan` the plan. `--project`, `--part` and `--building` open these files.

An edit of an assembly opened from HXD needs a `#id` on the source block it changes. A scene takes new occurrences only of
components it has geometry for. The simulation is a simplified one without contacts, for diagnosis only.

Arguments that do not fit a tool's schema are answered with the JSON-RPC error `-32602`. A command that refuses returns a
result with `isError`, whose `structuredContent.error` has the stable `code` and the `message`.

```sh
haxeon/scripts/haxeon run --project tools/mcp -- --building "$PWD/aec/archkit/examples/stack.hxd"
```

An MCP client can start the server with that command: the program reads the command's own input, and the build reports its
progress on the error stream, so the output carries only the protocol. To start without checking the build each time, build
the server once and give the client the program instead:

```sh
haxeon/scripts/haxeon build --project tools/mcp
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl --building aec/archkit/examples/stack.hxd
```

`haxeon run` starts the server in `tools/mcp`, so give it absolute paths. `--help`, after the `--` of `haxeon run`, lists
the files the server can open at the start.
