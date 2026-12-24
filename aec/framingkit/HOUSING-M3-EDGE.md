# Casa Pátio · M3-F01 raft edge, ground level and waterproofing

[Editable house](examples/housing-t2-m3.hxon) · [Quantities and costs](examples/housing-m3-g01-costs.csv) · [Drain checks](examples/housing-m3-f01-rainwater.csv) · [Roof drainage](HOUSING-M3-RAINWATER.md)

The raft used to project 25.5 mm past the finished wall. That left a concrete ledge at the level of the steel track, where rain running down the façade would collect. The raft edge was also uninsulated and the ground had no set level. **The raft now stops under the wall sheathing, insulation covers its edge, and the ground sits 150 mm lower.**

## Section, from the room outwards

| Item | Position | Purpose |
| --- | --- | --- |
| Raft face | 90 mm from the wall axis | In line with the sheathing at 88.5 mm |
| Waterproofing | 2 mm on the concrete | Continues the damp proof membrane down the edge |
| XPS | 60 mm, from raft top to raft base | Meets the 80 mm wall EPS, so the slab edge is no longer exposed |
| Plinth coat | 6 mm | Protects the XPS from impact, sun and soil |
| Wall render | 16.5 mm beyond the plinth | Drip edge that sheds water clear of the joint |
| Finished ground | 150 mm below the raft top | Keeps the steel track and wall insulation out of the splash zone |

The raft edge beam narrows from 600 to 490 mm. Its inner face stays at 400 mm from the wall axis, so the five drain sleeves keep their positions and clearances. All 817 steel members and 108 anchors are unchanged.

## Order of work

1. Cast the raft and coat its outer face and the top edge under the track.
2. Lay a damp proof strip under each bottom track before drilling the anchors. Lap it with the floor membrane inside and the edge coating outside.
3. Fix the XPS to the raft face after the coating cures. Do not drill fixings through the coating below ground.
4. Fit the wall EPS base profile with its drip over the plinth, and seal the joint between EPS and XPS.
5. Backfill with draining gravel beside the plinth. Slope the ground away from the house.

The damp proof strip, base profile and seals are not modeled. Their cost stays in PT18.

## Effect on the entrance, terrace and drains

| Item | Result |
| --- | --- |
| Entrance landing, outer edge | 264 mm above the general ground |
| Terrace, outer edge | 246 mm above the general ground |
| Gullies | Rims and downpipe feet drop with the ground |
| Buried drains | At least 300 mm of cover and outside a 45° line from the raft base |

Bring the entrance path up to the landing with a gentle slope that stays away from the wall. This avoids a step. At 5% it takes about 5.3 m. The terrace needs one intermediate step or a similar slope. Both slabs sit 16 to 34 mm above the general ground at their outer edges, so their compacted base needs a retained edge or raised soil.

## Cost

| Line | Before | Now |
| --- | ---: | ---: |
| PT15 raft concrete | 24.51 m³ · €7,896.49 | 22.42 m³ · €7,223.51 |
| PT69 waterproofing, XPS and coat at €50/m² | — | 18.90 m² · €945.02 |
| House, self-assembled | €124,588.37 | **€124,860.41** |
| Funding including reserve | €170,451.76 | **€170,767.21** |

These totals precede the [roof edge](HOUSING-M3-ROOF.md) work, which the linked cost file includes. PT69 is a placeholder rate. Funding also includes the slightly longer drains. The path, step and terrace edge are assumed to fit in the PT49 external works allowance.

## Decisions for the engineer and suppliers

1. **Anchor edge distance.** Anchors sit 90 mm from the raft face, down from 200 mm. The model's own limit is 60 mm. Check the selected anchor for uplift and shear at 90 mm.
2. **Raft edge.** Confirm the 490 mm beam, reinforcement cover and bearing on the surveyed ground.
3. **Heat and moisture.** The section removes the exposed slab edge but no junction calculation has been made.
4. **Termites and rodents.** Ask how the buried XPS will be protected locally.
5. **Ground.** The 150 mm level is a design rule until there is a survey. Keep it after paving and planting.

## Reproduce

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
out=$(mktemp -d)
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --base-detail b7 "$house" > "$out/b7.svg"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --costs "$house" > "$out/costs.csv"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --rainwater "$house" > "$out/rainwater.csv"
```
