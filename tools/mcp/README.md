# Materia MCP server

Offers the project commands (`materia.commands.ProjectCommandService`) and building commands
(`archkit.ArchCommandService`) to an MCP client over standard input and output. The changes a client makes live in the
server's memory; it reads them back with `project.read_assembly_hxd` and `arch.read_hxd`.

```sh
haxeon/scripts/haxeon build --project tools/mcp
haxeon/out/sdk/bin/hl tools/mcp/build/host/main.hl --building aec/archkit/examples/stack.hxd
```

Give an MCP client the second command. `haxeon run` does not pass its input on to the program, so a client cannot start the
server with it. `--help` lists the files the server can open at the start.
