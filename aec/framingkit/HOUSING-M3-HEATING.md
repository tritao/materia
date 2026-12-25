# Casa Pátio · M3 heating and cooling loads

[Editable house](examples/housing-t2-m3.hxon) · [Roof](HOUSING-M3-ROOF.md) · [Electrical layout](HOUSING-M3-ELECTRICAL.md)

**One small air conditioner per main room is enough.** The house needs about 2.6 kW to stay at 20 °C on a cold night, and 4.4 kW to warm up after standing empty.

| Room | Stay warm | Warm up | Stay cool |
| --- | ---: | ---: | ---: |
| Living and kitchen | 1.4 kW | 2.3 kW | 2.5 kW |
| Each bedroom | 0.5 kW | 0.8 kW | 0.6 kW |
| Bathroom | 0.1 kW | 0.2 kW | 0.1 kW |
| Hall and laundry | 0.1 kW | 0.3 kW | 0.1 kW |

## What this means

- **Living room: 12,000 BTU, 3.5 kW.** It also serves the open hall. Cooling sets the size, because of the garden door. About 80% of its rating removes dry heat, or 2.8 kW, so it is close to its limit.
- **Bedrooms: the smallest unit sold.** Even 7,000 BTU is more than twice what a bedroom needs, so a larger one brings nothing. Choose the model with the lowest minimum output, which is quieter and avoids short cycles.
- **One outdoor unit for three rooms: ask for its minimum output first.** A single bedroom at night needs far less than such a unit usually delivers.
- **Bathroom: 500 to 750 W.** The 1,500 W heater only warms the room faster.

## Where the units stand

Sheet M104 shows them. Each indoor unit hangs high on an outside wall with its outdoor unit right behind it, so the pipes only cross the wall.

| Room | Indoor unit | Outdoor unit |
| --- | --- | --- |
| Living room | East wall, north of the window | East side |
| Bedroom 1 | North wall, east of the window | North side |
| Bedroom 2 | North wall, west of the window | North side |

- **Drains** fall 20 mm through the wall, then run down to the ground. They stay out of the waste pipes, so they need no trap.
- **Bedroom outdoor units stand beside bedroom windows.** Choose quiet ones and mount them on the ground, not on the wall.
- **Bathroom.** The towel heater stays on circuit 15. An empty box and conduit allow an electric floor mat until the tiles are laid.
- The wall holes are not cut in the model. Seal each one at the airtight layer.

## If the plot turns the house

The table assumes that the entrance faces south. With the garden door facing east or west, the living room needs about 3 kW of cooling and a bedroom up to 0.9 kW. Fit outside blinds there before choosing a larger unit.

## Basis and limits

- Winter is 2 °C outside, passed in all but 35 hours a year. Summer uses hot, sunny hours at 09h, 13h and 16h UTC. Both come from ten years of hourly weather at Monte Real, from [Open-Meteo](https://open-meteo.com/en/docs/historical-weather-api). Its 1,132 degree days agree with the 1,165 in the energy rules for the region.
- Areas and layers come from the model. The steel studs cancel about 63% of the wool between them.
- Windows are taken at 1.5 W/m²K and the garden door at 1.8, frame included. Replace them with the values the supplier declares. Windows at 2.8 add about 0.2 kW to the living room.
- Air is 60 m³/h in the living room, 30 in each bedroom, and leaks of 0.2 room volumes an hour.
- The summer figures are dry heat for single hours and ignore what the building stores, so they err high. Humidity comes on top.
- This helps choose equipment. It is not the energy certificate, and the installer should confirm it.

## Reproduce

```sh
house="$PWD/aec/framingkit/examples/housing-t2-m3.hxon"
haxeon/scripts/haxeon run --project aec/framingkit/examples -- --heat-loads "$house"
```
