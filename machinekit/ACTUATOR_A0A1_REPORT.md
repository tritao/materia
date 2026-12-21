# Actuator A0/A1 report

A0 and A1 are implemented in the `actuator-plan` worktree. The joint table covers
four cobot reach classes and a generic humanoid (with stance-leg lower-limb
screening loads) in four proposed size classes. The dependency-free actuator
package provides requirements, a reducer interface and placeholder, a
temperature-aware three-phase PMSM model, and a sizing screen with axial
stacking, regeneration handling, inductive voltage drop, PWM frequency checking,
and weakest-input basis propagation.

## Tests

- `haxeon/scripts/haxeon run --project machinekit/tests/actuator/haxeon.json`:
  passed, **99 assertions**. All numerical assertions compare against
  independent hand-computed reference constants (including an RK4 ODE check for
  the periodic temperature-dependent thermal model), rather than repeating
  implementation formulas.
- `haxeon/.tools/haxe/haxe -cp machinekit/haxe/src -cp machinekit/tests/actuator/src --run ActuatorTests`:
  passed, **99 assertions** (standard Haxe 4.3.7 parity).
- `haxeon/scripts/haxeon run --project gearkit/tests/haxeon.json`: passed;
  GeometryTests **1,034,568**, MetrologyTests **246**, GearKitTests **18**
  assertions, unchanged from the baseline.

## Validation

### eRob80H100I V6 screening prediction

The eRob80H100I V6 figures are unverified catalog reference inputs treated as
**Assumed** until measured on a dyno. The motor uses annealed copper resistivity
(`1.724×10⁻⁸ Ω m` at 20 °C, `α = 0.00393 / K`, `R_20 = 0.1724 Ω`, `R_hot = 0.2300 Ω`
at 105 °C), separated stator/rotor/bore geometry (74 mm stator OD, 44 mm rotor
OD, 18 mm bore, 7600 kg/m³ rotor density), realistic current density (4.47 A/mm²
rated, 10.0 A/mm² peak), and an explicit 64.0 mm axial stack (20 mm motor +
26 mm reducer + 10 mm brake + 8 mm housing/encoders ≤ 64.2 mm).

| Quantity | Reference | Model (Assumed basis) | Notes |
|---|---:|---:|---|
| Rated torque | 31 Nm | 31.35 Nm | +0.35 Nm (within ±1 Nm) |
| Peak torque | 70 Nm | 70.13 Nm | +0.13 Nm (within ±1 Nm) |
| Rated operating speed | 30 rpm | 30.00 rpm | Thermal/mechanical operating rating |
| Electrical voltage ceiling at rated load | — (not datasheet rated speed) | 64.08 rpm | Genuine `I_d = 0` prediction (hot R + `ω_e L I` drop) |
| Outside diameter | 80 mm | 80 mm | 74 mm stator OD, 44 mm rotor OD |
| Through-bore | 18 mm | 18 mm | Rotor ID and clear bore |
| Axial stack length | 64.2 mm nominal | 64.0 mm stacked | Passes `Stacked` length check |
| Mass including brake | 1.09 kg | 1.09 kg | 0.40 motor + 0.40 reducer + 0.29 housing/brake |
| Reflected output inertia | — | 0.744 kg m² | `(5.44×10⁻⁵ + 2×10⁻⁵) × 100²` |
| Rated / peak current density | — | 4.47 / 10.0 A/mm² | Physically realistic frameless stator loading |

A datasheet's rated speed (30 rpm) is a continuous thermal/mechanical design
point, not the electrical voltage ceiling. Having a 64.08 rpm electrical ceiling
above the 30 rpm rated point provides realistic voltage headroom for current
control, bus sag, and peak transients; no artificial high-resistance calibration
is used to drag the voltage ceiling down to 30 rpm.

### Planetary QDD vs strain-wave trade-off

Comparing a **10:1 planetary QDD** candidate (using `PlanetaryReducer`'s assumed
0.95 efficiency, 5 arcmin backlash, 12,000 Nm/rad stiffness, 80/160 Nm rating,
2×10⁻⁵ kg m² input inertia, paired with a 15 A RMS / 21.2 A peak, `Kt = 0.50 Nm/A`
motor on 48 V) against the **100:1 strain-wave** module at comparable ~70 Nm
peak output torque:

| Quantity | 100:1 Strain-Wave (eRob80 class) | 10:1 Planetary QDD |
|---|---:|---:|
| Rated / peak output torque | 31.35 / 70.13 Nm | 44.29 / 71.25 Nm |
| Electrical voltage ceiling at rated load | 64.08 rpm | 104.52 rpm |
| Reflected output inertia | 0.744 kg m² | 0.0145 kg m² (>50× lower) |
| Backlash | 1 arcmin (assumed) | 5 arcmin (assumed) |
| Phase current limit (RMS / peak amp) | 10.0 / 14.14 A | 15.0 / 21.21 A |

At a matched **5:1** ratio (default of `motion/PlanetaryReducer.hx`), `Sizing`
reproduces `PlanetaryReducer`'s torque (`9.5 Nm` at 2 Nm input) and speed
(`600 rpm` at 3000 rpm input) directly.

## Key modeling properties and limits

- **Current convention:** All phase current limits and ratings are explicit
  sinusoidal per-phase RMS (`maxPhaseCurrentRmsA`, `ratedCurrentRmsA`), with
  peak sinusoidal amplitude exposed as `peakPhaseCurrentAmplitudeA = sqrt(2) * RMS`
  (e.g. 15 A RMS = 21.21 A peak, matching our bench drive).
- **Basis propagation:** Every derived quantity propagates the weakest input
  basis (`Assumed < Stated < Derived < Measured`), capped at `Derived` for
  computed outputs so model results never claim direct measurement and never
  launder `Assumed` or `Stated` inputs into `Derived`.
- **Copper temperature & periodic thermal ODE:** Copper resistance scales with
  temperature from 20 °C (`α = 0.00393 / K`). The periodic duty-cycle thermal
  model solves the exact temperature-dependent first-order linear ODE over
  arbitrary piecewise-constant duty segments and catches thermal runaway.
- **Regeneration:** Opposite-sign output torque and speed (`T * speed < 0`)
  multiply by reducer efficiency (`T_m = T * η / ratio`) rather than dividing;
  winding copper loss `3 I² R(T)` remains positive heating while net electrical
  bus power `P_mech_motor + P_cu` reverses sign and is reported as
  `dutyPeakRegenPowerW`. Reverse efficiency is approximated as equal to forward
  efficiency until a bidirectional reducer efficiency map is supplied.
- **Inductive voltage & PWM:** Voltage-limited speed and duty voltage checks
  include synchronous inductive reactance (`polePairs * ω_m * L * I`) in
  quadrature with `E ± I R(T)` under `I_d = 0` control. Field weakening
  (`I_d < 0`) is not modeled, so speed ceilings are conservative base-speed
  limits. PWM carrier frequency is screened against `10 × f_e`.
- **Geometry & axial packaging:** Stator OD, rotor OD, rotor ID, and motor bore
  are separate fields supporting both inrunner and outrunner topologies. Axial
  lengths are stacked explicitly (`Stacked` sums motor + reducer + brake +
  additional; `Nested` takes `max(motor, reducer) + brake + additional` and
  enforces radial nesting clearance).
- **Still unverified in this numerical layer:** Core/iron losses, inverter
  switching losses, bearing fatigue life, housing structural stiffness, loaded
  positioning accuracy, and dyno hardware validation remain for later phases.
