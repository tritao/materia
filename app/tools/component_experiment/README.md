# Component-model measurements

These tools run the `component-panels` headless scenario added for ADR 0002 stage 3. Build the control and candidate
headless modules from their respective source states with the same compiler and native libraries. Keep each module until
its measurements are complete. `HAXEON_COMPILER_SOURCE` selects the compiler used by project builds.

Capture exact allocation windows after warmup:

```sh
python3 app/tools/component_experiment/capture-panel-windows.py /path/to/module.hl \
  cnc-unchanged cnc-select cnc-source cnc-progress cnc-hold cnc-resume telemetry-step \
  --output /path/to/windows.json
python3 app/tools/component_experiment/compare-windows.py /path/to/control.json /path/to/candidate.json
```

The harness samples every allocation byte, verifies the marker and stack-byte calibration, and removes only the marker.
The JSON records exact object and byte totals, type totals and weighted allocation sites. `cnc-progress` captures a tick
that actually advances the executing line. Set `HAXEON_UI_VERIFY_RETENTION=1` for a separate correctness run; use the
same verification setting when comparing counts. The script keeps raw captures under `TMPDIR` and removes them after
extracting the result.

For alternating, paired frame timings, provide the shared lock directory used by the machine:

```sh
python3 app/tools/component_experiment/pair-panel-timings.py /path/to/control.hl /path/to/candidate.hl \
  cnc-progress cnc-hold cnc-resume telemetry-step --pairs 7 --lock-dir /path/to/shared-locks \
  --output /path/to/timing-pairs.json
```

The timer covers the submitted frame, while the allocation window includes the triggering input or simulation step.
The timing tool locks both the heavy-build and measurement locks and records every pair and the bytecode hashes.

Pass `--include-stacks` to `capture-panel-windows.py` when per-stack attribution
is needed in the calibrated JSON report. The default compact report still omits
stacks; both forms use the same action windows, counts, calibration and failed-capture preservation.
