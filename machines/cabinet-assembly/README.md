# CNC Control and Tool-Changer Cabinet

ADR-006 pure-data industrial CNC control and tool-changer cabinet composed in the fixed HXON assembly grammar (`cabinet-assembly.assembly.hxon`).

## Architecture

- **Cabinet Enclosure** (`machinekit:enclosure`): 1000 x 800 x 1800 mm 4040 extrusion cabinet with safety-interlocked front door and open interior.
- **3-Shelf Storage & Power Rack** (`machinekit:worktable`, `kind = "rack"`, `shelfCount = 3`): 840 x 540 x 920 mm structural rack seated inside the enclosure floor.
- **DIN Mounting Backpanel** (`parts/din-backpanel.part.hxon`): self-describing parametric galvanized steel backpanel seated atop the rack with three servo flange clearance bores and electrical/safety terminal ports.
- **3-Axis Servo Drive Bank** (`machinekit.motion.servo`): three 60 mm servo drives (`#drive_x`, `#drive_y`, `#drive_z`) inheriting a shared `variant` (`#v_servo_drive`), with `#drive_z` overriding `brake = true`.
- **Services & BOM**: 400 V AC mains feeder, 24 V DC control bus, Cat3 PLd dual-channel E-stop safety loop, DIN rail, main circuit breaker, 24 V PSU, safety contactors, safety relay, and DIN terminal blocks.

## Files

- `materia.project.hxon` — project manifest linking the assembly and DIN backpanel part.
- `cabinet-assembly.assembly.hxon` — fixed-grammar ADR-006 assembly with shared variant, exact mating poses, service connections, and BOM items.
- `parts/din-backpanel.part.hxon` — self-describing parametric `.part.hxon` mounting backpanel.
- `materia.lock.hxon` — deterministic `ComponentLockfile` pinning every package version and occurrence blueprint SHA-256.
