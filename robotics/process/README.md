# ProcessKit

ProcessKit owns work geometry and task interpretation above RobotKit's generic
robot, skill and tool interfaces. RobotKit does not depend on ProcessKit.

- `processkit.work`: surfaces, raster coverage, height maps and earthwork regions.
- `processkit.path`: process toolpaths and points.
- `processkit.skill`: finishing, scanning, registration, welding and earthwork skills.
- `processkit.manipulation`: surface patches and process-path reachability planning.
- `processkit.motion`: MotionKit lowering for surface and toolpath plans.
- `processkit.perception`: work-surface registration and simulated surface scans.
- `processkit.tool` and `processkit.simulation`: weld contracts, arc models and simulated welders.

The package also owns the welding plan runners and process-device interfaces.
Consumers declare a `processkit` dependency and import these types directly;
there are no RobotKit or MotionKit re-export aliases. CAD face and BIM wall conversion to
work surfaces (`cadbridge.process`, `cadbridge.bim`) lives above ProcessKit, in `manufacturing/machine/cadbridge`. Mechanical geometry,
generic manipulation and tool control remain in RobotKit. The low-level runtime
continues to validate the frozen external sensor frame contract at publication;
process state, planning and simulated arc behavior belong here.

## Open-loop wire heat

`materia.process.foam.WireSupplyPlant` simulates parallel resistance wires on a
transformer. `WireThermalSpec` supplies resistance at a reference temperature,
its temperature coefficient, heat capacity and loss to air (SI units).
Each wire follows `C dT/dt = V²/R(T) - h(T - ambient) - cuttingPower`.
`setRemovalRate` takes m³/s and J/m³ to obtain the power taken by foam; the
specific removal energy still requires separate calibration. RK4 substeps are
bounded by the wire and transformer time constants. All thermal coefficients
beyond the wire's catalog material properties are assumptions until calibrated.

`WireFoamThermalModel` models the lumped wire/foam boundary conductance and
cutting-onset temperature separately from supply power, while
`materia.toolpath.foam.HotWireMaterial` and `materia.toolpath.foam.WireKerf` own the
shared quasi-steady kerf law and instantaneous velocity projection for both CAM
and simulation. `materia.process.foam.WireSweepKerf` bounds conservative
perpendicular sweep radii across bilinear wire intervals between observed guide
motions.

The supply voltage is `maxVolts * duty`, with all wires in parallel. Its
current rating sets a transformer heat budget: I² heating gives `ratedRise`
at rated current in steady state. The transformer's own thermal cutout
latches the secondary off; resetting requires a zero command and a cooled
transformer. This is the baseline transformer model, not an invented
controller current sensor or a constant-power regulator. Overload trips by
heating; there is no instantaneous electronic current clamp.

`WireHeating` consumes the virtual board's output duty, advances the plant,
and submits StockKit wire sweeps only for intact powered wires. Its report
names broken wires and gives actual simulated temperatures and cutout state.
`plant.setConnected` is a virtual input; a break does not fault the controller
or stop carriage motion. `plant.settled()` supplies simulation readiness for
a heat wait; its temperatures are simulation truth, never physical feedback.

The IR uses `HeatSetpoint.Temperature(celsius)` and `Power(wattsPerWire)`.
`materia.toolpath.motion.HeaterBinding` validates the kind and converts wire power
to voltage using resistance at the nominal cutting temperature. Supply voltage
and current ratings are checked before execution.

Run wire-heat tests via:

```sh
PROCESSKIT_ONLY=wire-heat haxeon run --project robotics/process/tests/haxeon.toml
```

Screwdriving uses `ScrewdriverOutputs`, `ScrewdriverFeedback` and
`ScrewdriverProcessDevice` for simulation and commissioned controllers.
`DiscreteScrewdriver` requires an atomic I/O acquisition containing the actual
selected-program code, ready/OK/NOK inputs, seven measured process values,
sequence, clock identity and acquisition time. The angle is cumulative spindle
rotation from the engagement datum, in radians. Digital result bits and an
Open Protocol angle-from-snug report cannot replace that measurement.

For a revision-1 network controller, compose `OpenProtocolScrewdriver` with an
`OpenProtocolClient`, the commissioned measured I/O implementation and its
`ScrewdriverIoProfile`. The profile's binary codes identify the same parameter
sets in both interfaces. Selection must be acknowledged before network enable;
start, reverse and vacuum remain physical I/O commands. Other controller
revisions require their own supported profile.

`ScrewdriverDeviceOwner` services either controller independently of planning.
Pass the owner as outputs, feedback and status to `ScrewdriverProcessDevice`,
using the fitted tool's exact channel names and qualified slot. Prepare and wait
for readiness before applying channel events. A controlled stop preserves
vacuum and discards queued drive requests; reprepare explicitly before restart.
The owner's clock must match the acquisition clock. The I/O provider owns an
independent watchdog, since closing TCP does not prove a physical stop.
Shutdown waits for fresh measured zero speed and, for network controllers, an
acknowledged disable; an unacknowledged shutdown is reported as a fault.

`ScrewdriverRuntimeBinding` connects that owner to a declared external
`tool_screwdriver` sensor and the runtime's exact typed channels. It exposes the
common process device and its owner for the existing runner. Apply each newly
fired channel record once; the binding routes only its own tool's records.
Acquisitions publish on the owner thread with the provider's sequence, clock
and acquisition time. Repeated polls do not refresh the frame. Close the
binding before disposing its robot runtime. Hardware transport/profile choices
remain deployment configuration; the authored CAD mission stays unchanged.

## Klipper resonance measurements

`materia.process.moonraker.ResonanceImport.read` downloads recorded CSV artifacts
through Moonraker's file API. `PrinterLink.readResonance` exposes this on the
application's existing connection. Importing runs no G-code, moves no hardware,
and writes no printer configuration.

Acquisition has two inputs:

1. A spectrum from Klipper's `TEST_RESONANCES ... OUTPUT=resonances` or
   `SHAPER_CALIBRATE`, with `freq,psd_x,psd_y,psd_z,psd_xyz` columns. Extra shaper
   columns are accepted. The recommended shaper frequency is not a measured
   mechanical natural frequency, and its configured damping is not a damping
   measurement.
2. An unshaped free-decay capture from `ACCELEROMETER_MEASURE`, with Klipper's
   `#time,accel_x,accel_y,accel_z` columns. Identify an interval **after excitation
   stops**, while the motors hold position; pass its capture timestamps to the
   importer. A moving frequency sweep is not free decay. Record the physical
   joint pose and payload at acquisition, rather than using the printer's live
   position later.

Klipper writes these files under `/tmp`; Moonraker does not expose that directory
as a file root. Publish the selected artifacts under a configured `config` or
`gcodes` directory before importing. The caller supplies those relative paths;
there is no automatic copying, path discovery or interpretation of arbitrary
G-code log messages. Downloads encode individual path segments and reject
traversal. A capture is limited to 16 MiB and one million rows.

The fitter uses the spectrum to select a mode, then fits a continuous damped
sinusoid to the free trace, solving amplitude, phase and sensor bias linearly.
It rejects irregular sample clocks, insufficient cycles/sample resolution,
no identifiable amplitude decay, mismatched modes and waveform RMS error above
5%. This single-mode fit is deliberately narrower than Klipper's multimode
shaper selection. It does not claim a confidence interval from that RMS score.
The result preserves both content hashes, the selected decay interval and the
fit method.

`materia.cadbridge.BeltResonanceCalibration` combines the measurement with the matching
assembly/RobotModel and its acquisition pose (physical RobotKit coordinates in
SI). It identifies one **common rigidity correction** for an explicit group of
carriage belts: for the CoreXY printer use `['beltA', 'beltB']`. A partial group,
an unrelated mechanism, explicit competing overrides or an elastic network is
refused. A single carriage mode cannot identify each CoreXY belt independently.
Mass/inertia and mode attribution remain model inputs; the resulting effective
cord rigidity is inferred from that measured mode, not a material test.

```haxe
link.readResonance("config", "resonances/x.csv", "resonances/ring_x.csv",
  "x", freeStart, freeEnd, measurement -> {
    var update = new materia.cadbridge.BeltResonanceCalibration(
      assembly, robotModel, ["beltA", "beltB"], measurement, acquisitionPose);
    sys.io.File.saveContent("printer-calibration.json", update.encode());
    update.apply();
  });
```

`beforeFrequency`, `afterFrequency`, `rigidityFactor`, `fitted`, and a copied
`values` map expose the result before applying it. Applying changes the local
model, retaining its position-dependent span laws; every relation of each
selected belt updates together with basis `Measured`. Motor/mass/efficiency
assumptions remain. Changed source or model data invalidates the proposal.
Rebuild planning/simulation and derive fixed shaping from the resulting full
frequency range; this operation never installs the shaper on firmware.

Normal MachineAssembly descriptions preserve the calibration. Source-defined
printers may contain CAD members without rebuild recipes; the standalone overlay
above also covers them. After regenerating the original source assembly/model,
use `BeltResonanceCalibration.applySaved(assembly, robotModel, savedText)`.
It checks both source and physical-model hashes (including mass), and refuses
reapplication to an already calibrated or changed model. Use
`assembly.clearBeltCalibration(beltId)` before deliberately authoring a competing
transmission override.

Build the focused check programs with:
`./haxeon/scripts/haxeon build --project manufacturing/machine/cadbridge/tests/haxeon.toml`
(`BeltResonanceTests`, among the other CadBridge tests) and
`./haxeon/scripts/haxeon build --project robotics/process/tests/moonraker/haxeon.toml`.

Upstream formats and assumptions:
[Klipper resonance measurement](https://www.klipper3d.org/Measuring_Resonances.html),
[Klipper shaper calibration implementation](https://github.com/Klipper3d/klipper/blob/master/klippy/extras/shaper_calibrate.py),
[Moonraker file API](https://moonraker.readthedocs.io/en/latest/external_api/file_manager/).

## Moonraker networking

`MoonrakerClient(host, port, events, timeout = 2.0, secure = false)` uses NativeKit HTTP; `MoonrakerSocket` takes the same
arguments and uses its WebSocket message transport at `/websocket`. Pass the same `EventPump` that the application owns and drain it every frame, then call
`poll(now)` on the clients. Client callbacks run from `poll`, after native response data has been copied into managed memory.
Closing disposes event subscriptions and native handles and suppresses late completions. Reconnect by creating new clients;
the editor's `PrinterLink` does that automatically (see below).
The optional `secure` flag selects HTTPS/WSS with normal certificate verification; it defaults to plain HTTP/WS for Klipper's
usual local endpoint. NativeKit supplies the browser transport and fetch backend under its ABI32 bindings; browser CORS and
mixed-content rules apply. The editor still accepts its existing host/port address format.

### Requests and failures

Each request belongs to a `MoonrakerLane`. A lane sends one request at a time, in order, and the lanes run side by side, so a
long upload does not hold up a cancel.

| Lane | Used for | Time allowed |
|---|---|---|
| `Query` | Short questions, such as the status | `timeout` |
| `Action` | Orders, answered only when the machine has carried them out | `actionTimeout`, 120 s |
| `Transfer` | Uploads and downloads | `transferTimeout(bytes)`: 60 s, plus the size at 50 kB/s |
| `Urgent` | Cancelling a print; accepted even when the 64-request queue is full | `actionTimeout` |

A failed request is not a lost connection. An error status, an unusable reply, or an order or file that is not answered in
time goes to that request's `failed` callback and to `lastFailure`, and the client goes on. Only a `Query` that cannot be
delivered or answered sets the client's `fault`. That ends the client and fails everything outstanding.

- `upload(filename, content, print, …)` stores a file in the `gcodes` root, and starts printing it only when `print` is true.
  The returned `MoonrakerRequest` reports `progress()`, and `abort(request)` drops it.
- `MoonrakerSocket` subscribes again when Klippy comes back, for example after a firmware restart. Until then `klippyProblem`
  says why there is no live state. A refused call goes to its caller and does not end the socket.
- `ConfigInstaller` replaces a `printer.cfg`. It refuses while the machine prints, keeps the old file under another name
  (`backup`), uploads the new one, restarts the firmware, waits up to 30 s for Klippy, and compares the running
  configuration with the file (`mismatches`, or `failure` if it did not get that far).

In the editor, `app/src/PrinterLink.hx` owns the clients. It reopens a lost link by itself, waiting up to 15 s between tries,
and holds the question that an action such as a print or a config install must have answered first. See
[A real printer](../../docs/manual/simulate.md#a-real-printer) in the manual.

Multipart bodies and Moonraker JSON-RPC id matching remain here. HTTP framing, WebSocket negotiation, message reassembly,
masking and control frames belong to NativeKit. The old wire helpers exist only in the loopback fake-server tests.
`sentBytes` counts submitted request-body bytes; NativeKit owns wire-header accounting.

The Moonraker test's native provider builds NativeKit with HTTP enabled, without the robotd aggregate. Linux builds require
libcurl development files. Run the loopback suite with
`haxeon build --project robotics/process/tests/moonraker/haxeon.toml` and its generated binary.
`bash robotics/process/tests/moonraker/web/check-compile.sh` checks the production client against ABI32.

## Enclosure guard interface

`materia.process.guard.EnclosureGuard` consumes door requests, separate closed/open and
lock feedback, spindle/axis standstill, the E-stop chain, boundary status, and
setup/hold-to-run inputs. Its outputs are door direction, lock command, cutting
permission, reduced-speed setup permission, and a stop request for hazardous
spindle/process-axis motion. The host must apply those permissions to its drive
controls. Setup speed and feedback timeout are required explicit policy inputs.

The interface is a simulation/control contract. Physical actuator sizing,
stop-distance validation and safety qualification belong to each machine.
Its interlock regression, `EnclosureGuardTests`, runs with the ProcessKit suite:

```sh
./haxeon/scripts/haxeon run --jobs=1 --project=robotics/process/tests/haxeon.toml
```
