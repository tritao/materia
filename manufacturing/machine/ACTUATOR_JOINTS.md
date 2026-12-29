# Actuator joint screening requirements

All numbers in this document are **Assumed** screening inputs or calculated from
**Assumed** inputs; following weakest-input basis propagation, quantities computed
from assumed inputs retain effective basis **Assumed** rather than being promoted
to **Derived**. None of these figures are measurements or verified vendor data.
`actuator/joints.json` contains the per-joint values and propagated basis labels.

## Method

Cobot reach classes and module assignments are assumed from `CobotReference.hx`,
used by `examples/cobot-arm/CobotArmPreview.hx`; generic torque and speed assumptions
are from `robotics/CobotJoint.hx`. The arm source references are
`examples/cobot-arm/README.md`, `actuator-selection.json`, and
`reference-sources.json`. These do not establish joint duty or actual requirements.
The reach labels, module numbers, and joint indices below identify models.

Assumed module rated torque by size index: **12, 28, 56, 150, 330 Nm**.
Screening peak = **2 × rated** (the existing motor assumption); assumed shock
allowance is **1.5 × peak**, thus shock = **3 × rated**. Assumed active duty is
**0.25** at twice rated torque and otherwise zero, giving RMS =
`2 × rated × sqrt(0.25) = rated`. Maximum rpm = assumed degrees/s / **6**;
rated speed = **0.8 × maximum**, matching the existing motor. This duty
is illustrative and is not a motion simulation.

| Arm | Joint | Class | Rated Nm | Peak Nm | Shock Nm | Rated rpm | Max rpm | Duty |
|---|---|---|---:|---:|---:|---:|---:|---:|
| Reach500 | J1 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach500 | J2 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach500 | J3 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach500 | J4 | S | 12 A | 24 A | 36 A | 48.0 A | 60.0 A | 0.25 A |
| Reach500 | J5 | S | 12 A | 24 A | 36 A | 48.0 A | 60.0 A | 0.25 A |
| Reach500 | J6 | S | 12 A | 24 A | 36 A | 48.0 A | 60.0 A | 0.25 A |
| Reach850 | J1 | L | 150 A | 300 A | 450 A | 24.0 A | 30.0 A | 0.25 A |
| Reach850 | J2 | L | 150 A | 300 A | 450 A | 24.0 A | 30.0 A | 0.25 A |
| Reach850 | J3 | L | 150 A | 300 A | 450 A | 24.0 A | 30.0 A | 0.25 A |
| Reach850 | J4 | S | 28 A | 56 A | 84 A | 24.0 A | 30.0 A | 0.25 A |
| Reach850 | J5 | S | 28 A | 56 A | 84 A | 24.0 A | 30.0 A | 0.25 A |
| Reach850 | J6 | S | 28 A | 56 A | 84 A | 24.0 A | 30.0 A | 0.25 A |
| Reach900 | J1 | XL | 330 A | 660 A | 990 A | 16.0 A | 20.0 A | 0.25 A |
| Reach900 | J2 | XL | 330 A | 660 A | 990 A | 16.0 A | 20.0 A | 0.25 A |
| Reach900 | J3 | L | 150 A | 300 A | 450 A | 24.0 A | 30.0 A | 0.25 A |
| Reach900 | J4 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach900 | J5 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach900 | J6 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach1300 | J1 | XL | 330 A | 660 A | 990 A | 16.0 A | 20.0 A | 0.25 A |
| Reach1300 | J2 | XL | 330 A | 660 A | 990 A | 16.0 A | 20.0 A | 0.25 A |
| Reach1300 | J3 | L | 150 A | 300 A | 450 A | 24.0 A | 30.0 A | 0.25 A |
| Reach1300 | J4 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach1300 | J5 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |
| Reach1300 | J6 | M | 56 A | 112 A | 168 A | 24.0 A | 30.0 A | 0.25 A |

A = Assumed (propagated from assumed inputs). Size classes describe torque screens, not flange standards.

## Generic humanoid

Assume height **1.7 m**, mass **70 kg**, gravitational acceleration **9.81 m/s²**,
active duty **0.25**, shock factor **1.5**, and zero torque outside the active
portion. Assume gravity and angular acceleration act in the same worst direction.
Lower-limb rows screen **single-leg stance/squat body support** (where hip, knee,
and ankle carry the supported body mass through the stance leg, not merely the
distal swing-leg mass); upper-limb rows screen **unloaded** arm segments (any
hand payload must be added separately). For each axis the assumed supported mass
and lever arm are summarized by `Σ(m r)` and point-mass inertia `Σ(m r²)`.
Peak = `9.81 × Σ(m r) + α × Σ(m r²)`; rated RMS = `peak × sqrt(0.25)`;
shock = `1.5 × peak`. Speeds use the same **0.8** rated-to-maximum factor.
Values are rounded half-up to **0.01**; all entries carry effective basis **A**
because the equivalent loads and accelerations are assumed.

| Joint | Σ(m r) kg m A | Σ(m r²) kg m² A | α rad/s² A | Max deg/s A | Peak Nm A | Rated Nm A | Shock Nm A | Rated / max rpm A | Class |
|---|---:|---:|---:|---:|---:|---:|---:|---|---|
| hip | 10.50 | 3.150 | 10 | 240 | 134.51 | 67.25 | 201.76 | 32.0 / 40.0 | M |
| knee | 12.50 | 3.125 | 12 | 300 | 160.13 | 80.06 | 240.19 | 40.0 / 50.0 | L |
| ankle | 6.60 | 0.792 | 15 | 240 | 76.63 | 38.31 | 114.94 | 32.0 / 40.0 | M |
| shoulder | 1.05 | 0.315 | 15 | 180 | 15.03 | 7.51 | 22.54 | 24.0 / 30.0 | S |
| elbow | 0.30 | 0.075 | 20 | 180 | 4.44 | 2.22 | 6.66 | 24.0 / 30.0 | S |
| wrist | 0.08 | 0.008 | 25 | 180 | 0.98 | 0.49 | 1.48 | 24.0 / 30.0 | S |

The assumed equivalent point loads `(mass kg, lever arm m)` are: hip
**(35.0, 0.30)** (single-leg torso/pelvis support), knee **(50.0, 0.25)**
(single-leg squat/stance support), ankle **(55.0, 0.12)** (single-leg forefoot
support), shoulder **(3.5, 0.30)** (unloaded arm), elbow **(1.2, 0.25)**
(unloaded forearm), wrist **(0.8, 0.10)** (unloaded hand). These are screening
loads, not a multibody gait or inverse-dynamics model.

## Proposed families

| Class | Peak torque screen Nm | Hypothesis |
|---|---:|---|
| S | ≤70 | strain wave, T-style for arms; inline for humanoid wrists |
| M | >70–150 | strain wave T-style or planetary/cycloidal inline |
| L | >150–400 | strain wave T-style or planetary/cycloidal inline |
| XL | >400–660 | cycloidal T-style or inline for shock |

The existing arm size-index mapping follows these peak bins: the **56 Nm
assumed rated** module is M with **112 Nm peak**; the **150 Nm assumed rated**
module is L; the **330 Nm assumed rated** module is XL. Reference eRob70, eRob80,
eRob110 and eRob142 labels cover the arm's wrist-to-shoulder envelope hypotheses;
their actual torque capacities are not inferred from their names.

The numerical module reference used here is the eRob80H100I V6 bench reference
in `actuator-selection.json` and the README. Treat its **31 Nm rated, 70 Nm
start/stop peak, 143 Nm momentary allowable (shock), 30 rpm at rated torque and
48 V, 80 mm OD, 64.2 mm nominal length (67.5 mm drawing extent), 18 mm bore,
1.09 kg with brake** as Assumed unverified reference figures until measured on a
dyno. It is a separate inline bench reference, not a chosen whole-arm T-style
module.

## Numerical benchmark assumptions

### eRob80H100I V6 screening prediction

The standalone test models an 80 mm OD, 18 mm bore, 48 V inline actuator with a
**100:1** strain-wave placeholder (**0.85** efficiency, **10,000 rpm** input
speed rating, **26 mm** axial length, **0.40 kg** mass, **2×10⁻⁵ kg m²** input
inertia) stacked axially with a frameless inrunner PMSM (**20 mm** axial length,
**0.40 kg** mass), a **10 mm** holding brake, and **8 mm** of housing/bearing/encoder
allowance (**64.0 mm** total axial stack ≤ **64.2 mm** envelope; **0.29 kg**
non-motor/reducer mass → **1.09 kg** total).

Motor geometry separates stator, rotor, and bore diameters: **74 mm** stator OD
(inside the 80 mm housing), **44 mm** spinning rotor OD, **18 mm** rotor ID and
through-bore, and **7600 kg/m³** effective steel/magnet rotor density, yielding
**0.192 kg** rotor mass, **5.44×10⁻⁵ kg m²** rotor inertia, and **0.744 kg m²**
reflected output inertia at 100:1.

The winding uses annealed copper resistivity (**1.724×10⁻⁸ Ω m** at 20 °C) and
copper temperature coefficient (**0.00393 / K**), **10 turns**, **7 pole pairs**,
**0.00825 Wb/turn** effective flux (`Kt = 0.0825 Nm/A_rms`), **1.0 m/turn**
wire length, **1.0 mm²** wire cross-section, **1×10⁻⁶ H/turn²** inductance
(`L = 0.10 mH`), **10 A RMS** short-time phase limit (**14.14 A** peak
sinusoidal amplitude), **5.8 K/W** winding-to-housing thermal resistance, **60 s**
thermal time constant, **25 °C** ambient, and **80 K** permitted rise (105 °C
hot winding). This yields **0.1724 Ω** cold resistance at 20 °C, **0.2300 Ω**
hot resistance at 105 °C, **4.47 A RMS** thermally limited continuous current
(**4.47 A/mm²** rated, **10.0 A/mm²** peak), and **13.79 W** rated copper loss.

At 100:1 and 0.85 efficiency, the model predicts **31.35 Nm** rated output
torque (vs 31 Nm reference, within ±1 Nm), **70.13 Nm** peak output torque (vs
70 Nm reference, within ±1 Nm), and a **64.08 rpm** electrical base-speed
voltage ceiling at rated load (hot winding, including both resistive and
quadrature inductive drop `ω_e L I` under `I_d = 0` control, with ideal linear
SVM phase RMS ceiling `48 / sqrt(6) = 19.60 V`). The **30.0 rpm** rated speed
(3000 rpm motor-side) is a thermal/mechanical operating rating sitting well
below the **64.08 rpm** electrical voltage ceiling — providing realistic voltage
headroom for current control, bus sag, and peak transients rather than forcing
an unrealistic voltage-starved high-resistance winding.

### Planetary QDD comparison

A **10:1** planetary quasi-direct-drive (QDD) candidate uses the assumed ratings
of `motion/PlanetaryReducer.hx` (**0.95** efficiency, **5 arcmin** backlash,
**12,000 Nm/rad** torsional stiffness, **80 Nm** rated / **160 Nm** peak torque,
**2×10⁻⁵ kg m²** input inertia, **80 mm** OD, **19 mm** bore, **30 mm** compact
stage length) paired with a higher-`Kt` QDD motor (**0.50 Nm/A_rms**, **15 A RMS**
/ **21.21 A** peak matching our drive rating, **14 pole pairs**, **74 mm** stator
OD, **52 mm** rotor OD, **24 mm** rotor ID, **24 mm** stack, **0.0919 Ω** at
20 °C / **0.1227 Ω** hot at 105 °C, **2.5 K/W**). At 48 V this yields
**44.29 Nm** rated torque, **71.25 Nm** peak torque, **104.52 rpm** electrical
base-speed ceiling at rated load, and **0.0145 kg m²** reflected output inertia
— over **50× lower** reflected inertia than the 100:1 strain-wave module at
comparable ~70 Nm peak torque, trading off higher backlash (5 arcmin vs 1 arcmin)
and higher motor current/mass. At a matched **5:1** ratio (default of
`PlanetaryReducer.hx`), the sizing equations reproduce `PlanetaryReducer`'s
torque (`2 Nm × 5 × 0.95 = 9.5 Nm`) and speed (`3000 / 5 = 600 rpm`) directly.
