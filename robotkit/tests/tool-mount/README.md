# Articulated tool mount

The default fixture checks planning-level mechanical ownership on the
deterministic backend: two independently actuated tools, docking, round trip,
pose and clock continuity, capture refusals and restoration after a rejected
native destination. It runs in seconds. Lock signals and runtime selection
remain the responsibility of `ToolChangeTransaction`.

Build with `haxeon build --project robotkit/tests/tool-mount/haxeon.json` and
run the resulting HashLink program. `--mujoco` selects an optional physical
backend diagnostic. On the pinned SDK tested on 2026-10-16, initial mounting
and parking succeed, but pickup of the second tool after motion returns
`RK_ERROR_INVALID_STATE`; that path remains unqualified. It is not a cabinet
assembly gate. The fixture has no collision geometry and does not qualify
changer hardware, latch forces or robot paths.
