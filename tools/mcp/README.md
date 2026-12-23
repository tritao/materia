# Materia MCP server

Offers the commands of these services to an MCP client over standard input and output:

| Commands | Service | Reads its changes back with |
| --- | --- | --- |
| `project.*` | `materia.commands.ProjectCommandService` | `project.read_assembly_hxd` |
| `arch.*` | `archkit.ArchCommandService` | `arch.read_hxd` |
| `cad.*` | `cadkit.commands.CadCommandService` | `cad.read_document`, `cad.export_step` |
| `assembly.*` | `cadkit.commands.AssemblyCommandService` | `assembly.read_definition` |
| `simulation.*` | `nativekit.sim.commands.SimulationCommandService` | `simulation.list_bodies` |

The changes a client makes live in the server's memory; only `cad.export_step` writes a file. The `assembly.*` commands
start from the assembly the server opened and edit their own copy of it, which the `project.*` commands do not see. The
simulation is a simplified one without contacts, for diagnosis only.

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
