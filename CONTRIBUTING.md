# Contributing to Materia

Thanks for helping. A few basics:

## License of contributions

Materia is licensed under the [Apache License 2.0](LICENSE). Documentation in
[`docs/`](docs) is licensed under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). By contributing, you
agree that your contribution is licensed under the same terms.

## Sign your commits (DCO)

Every commit must carry a `Signed-off-by:` line certifying the
[Developer Certificate of Origin](https://developercertificate.org/): that you
wrote the change, or otherwise have the right to submit it under the project's
license.

```sh
git commit -s
```

adds the line for you:

```
Signed-off-by: Your Name <you@example.com>
```

## Submodules

Haxeon and several native dependencies are Git submodules. When you change a
submodule, publish its commit before updating the submodule pointer in
Materia, so fresh recursive clones stay buildable.

## Where to start

- [README.md](README.md): building and running the reference editor.
- [docs/concepts/](docs/concepts/README.md): how Materia fits together.
- Each kit's README has its own build and test commands.

## Kit layering

Kits may only use the kits below them. Before sending a change that adds an
import across kits or moves code between kits, run

```sh
haxeon/scripts/haxeon lint --only layering,no-compat --workspace materia.workspace.toml
```

It reads sources and manifests only (no build required) and fails when library
code references a kit its layer does not allow, when a library unit references
a unit outside its declared dependencies (including in `@:allow`), when two
units define the same Haxe package, when a library depends on the `robotkit`
umbrella instead of the RobotKit units it uses, or when a manifest enables
forbidden legacy `compat` flags. The layer table and lint policy live in
`materia.workspace.toml`.
