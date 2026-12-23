# Materia MCP server

Offers the project commands (`materia.commands.ProjectCommandService`) and building commands
(`archkit.ArchCommandService`) to an MCP client over standard input and output. The changes a client makes live in the
server's memory; it reads them back with `project.read_assembly_hxd` and `arch.read_hxd`.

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
