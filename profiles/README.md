# Zone profiles

A profile is optional. If present it can override the generic `/sys/class/thermal`
scan with an explicit selected list:

```sh
zones=cpu-0-0-0,cpu-0-0-1,cpu-1-0-0,cpu-1-0-1
```

Selection order in `service.sh`:

1. `$MODDIR/zone_profile` (manual override)
2. `$MODDIR/profiles/<ro.soc.model>.conf`
3. `$MODDIR/profiles/<ro.board.platform>.conf`
4. `$MODDIR/profiles/<ro.boot.hardware>.conf`
5. Generic scanner

Names are matched against `/sys/class/thermal/thermal_zone*/type` exactly. A
profile is the supported way to select `cpu_therm`/`cpu-therm` on devices where
that vendor zone is the only usable CPU sensor.
