# ASUS ROG STRIX X670E-A hardware-monitor diagnosis

Hardware: ASUS ROG STRIX X670E-A GAMING WIFI, AMD Ryzen 9 7950X  
BIOS observed: 2704 (2025-01-17)  
Kernel observed: Linux 7.2.1 on NixOS  
Kernel branch: `b4/asus-x670e-a-hwmon-fix`

## Summary

The missing hardware-monitor readings involve two separate Linux hwmon drivers:

1. Fan RPM and voltage monitoring is already supported through the board's Nuvoton NCT6799D by `nct6775`, but that module was not loaded on the observed system.
2. The board is genuinely absent from the `asus_ec_sensors` DMI table, so EC-only temperature support still needs a kernel patch.

A conservative upstream patch should add only the four EC temperatures that have supporting register evidence. It should not initially add voltages, the T-sensor, or additional fans.

## Observed system state

DMI reports:

```text
board_vendor: ASUSTeK COMPUTER INC.
board_name: ROG STRIX X670E-A GAMING WIFI
board_version: Rev 1.xx
bios_version: 2704
bios_date: 01/17/2025
```

Both relevant drivers are built as modules:

```text
CONFIG_SENSORS_ASUS_EC=m
CONFIG_SENSORS_NCT6775=m
```

Neither `asus_ec_sensors` nor `nct6775` was loaded during the initial investigation. The only ASUS hwmon device was the effectively empty `eeepc-wmi` device named `asus`.

### Post-reboot `nct6775` test

After configuring `nct6775` to load at boot, the module initialized successfully without resource-conflict or WMI-access errors:

```text
nct6775: Found NCT6796D-S/NCT6799D-R or compatible chip at 0x2e:0x290
```

The expected hwmon device appeared:

```text
/sys/devices/platform/nct6775.656/hwmon/...: nct6799
```

Observed active fan channels were approximately:

```text
fan2: 987-1009 RPM
fan3: 920-937 RPM
fan7: 2611-2616 RPM
```

`fan1` and `fan4` through `fan6` returned zero, which is consistent with unused headers or board-specific channel routing.

The driver also exposed 18 raw voltage channels and multiple temperatures. Notable temperature readings were:

```text
SYSTIN:       44°C
AUXTIN0:      29°C
TSI0_TEMP:    64-67°C
AUXTIN5:     -61°C
```

`TSI0_TEMP` tracked `k10temp`'s CPU temperature during repeated reads, supporting that the NCT6799D access path is functioning. `AUXTIN5` at -61°C and the zero-valued PCH channels are invalid or unused inputs and should not be treated as real sensors. `CPUTIN` should also be ignored on ASUS boards as documented in `Documentation/hwmon/nct6775.rst`.

This confirms that the missing fan and voltage functionality was a module-loading/configuration problem, not a missing kernel board entry. Labels and voltage scaling may still require an lm-sensors board configuration. `asus_ec_sensors` remained unloaded, as expected without the proposed DMI patch.

### Patched-kernel EC test

The system was subsequently booted with commit `6bb0344cd5b8` applied. Both `nct6775` and `asus_ec_sensors` loaded successfully. The EC driver reported:

```text
asus-ec-sensors asus-ec-sensors: board has 4 EC sensors that span 4 registers
```

An `asusec` hwmon device appeared with the intended channels:

```text
CPU:          57-61°C
CPU Package:  68-71°C
Motherboard:  43°C
VRM:          49-50°C
```

The readings correlated with independent sources during repeated polling:

- EC CPU matched the NCT6799 `PECI/TSI Agent 0 Calibration` channel exactly.
- EC CPU Package tracked `k10temp` `Tctl` and NCT6799 `TSI0_TEMP` within normal sampling differences.
- EC Motherboard matched NCT6799 `SYSTIN` exactly.
- EC VRM remained stable and plausible at 49-50°C.

Twenty additional one-second polling cycles completed without read failures. The kernel log contained no mutex failures, EC bank-switch failures, concurrent-access warnings, or update errors while both hwmon drivers were active. Successful probe also confirms that BIOS 2704 exposes the configured ACPI mutex path.

Remaining runtime validation consists of comparison with BIOS/Q-Fan, sustained high-load polling, and suspend/resume testing.

## 1. Fans and voltages: existing `nct6775` support

`drivers/hwmon/nct6775-platform.c` already contains the exact board name in `asus_msi_boards`:

```c
"ROG STRIX X670E-A GAMING WIFI",
```

Support was added by upstream commit:

```text
e2e09989ccc2 hwmon: (nct6775) B650/B660/X670 ASUS boards support
```

The machine exposes the ACPI device expected by that support:

```text
PNP0C14:03 uid=AsusMbSwInterface
```

Therefore, fan RPM and voltage readings do not currently require another kernel patch. The first test should be:

```bash
sudo modprobe nct6775
sensors
sudo dmesg | grep -iE 'nct67|nuvoton|asus.*wmi'
```

The driver should select ASUS's WMI-mediated access path for the NCT6799D, avoiding unsafe direct access and the firmware resource conflict.

Do not use either of these workarounds:

```text
acpi_enforce_resources=lax
nct6775.force_id=...
```

If loading the module succeeds, it can be made persistent on NixOS with:

```nix
boot.kernelModules = [ "nct6775" ];
```

## 2. EC temperatures: missing `asus_ec_sensors` support

The running kernel contains `asus_ec_sensors.ko`, but its DMI aliases do not include the X670E-A. The module is consequently not autoloaded, and manually loading the unmodified module would fail its board lookup with `-ENODEV`.

The relevant AMD 600-series EC register definitions in `drivers/hwmon/asus-ec-sensors.c` are:

```text
0x30  CPU temperature
0x31  CPU package temperature
0x32  motherboard temperature
0x33  VRM temperature
0x36  T-sensor candidate
0x37  alternate T-sensor candidate
0xb0  CPU optional fan speed, two-byte big-endian
```

A public EC dump from the same board model contained:

| Register | Raw value | Interpretation |
|---|---:|---|
| `0x30` | `0x2c` | CPU: 44°C |
| `0x31` | `0x36` | CPU Package: 54°C |
| `0x32` | `0x1d` | Motherboard: 29°C |
| `0x33` | `0x2d` | VRM: 45°C |
| `0xb0` | `0x03c1` | 961 RPM, likely CPU Optional fan |

These values strongly support the standard AMD 600-series mapping for the four principal temperatures.

### ACPI mutex evidence

A public DSDT dump from the same board model contains the mutex:

```text
\_SB_.PCI0.SBRG.SIO1.MUT0
```

That is the mutex path already used by the related ROG STRIX X670E-E definition:

```c
ASUS_HW_ACCESS_MUTEX_SB_PCI0_SBRG_SIO1_MUT0
```

The path must still be confirmed against this machine's current BIOS 2704 DSDT before submitting the patch.

### Why the T-sensor should be omitted initially

The same EC dump contained `0xc5` at register `0x36`. Interpreted as a signed temperature, that is -59°C. The current driver does not recognize -59°C as an unconnected-sensor sentinel, so enabling this channel would expose a bogus reading.

The X670E-A's T-sensor is also known to be available through its NCT6799D. Until an attached thermistor is used to prove an EC address and behavior, neither `SENSOR_TEMP_T_SENSOR` nor `SENSOR_TEMP_T_SENSOR_ALT1` should be added to the EC board definition.

### Driver scope

The AMD 600-series EC definition contains no voltage channels. Most board fans and voltages belong to the NCT6799D and should be handled by `nct6775`, not added speculatively to `asus_ec_sensors`.

## Proposed upstream patch

Suggested subject:

```text
hwmon: (asus-ec-sensors) add ROG STRIX X670E-A GAMING WIFI
```

Add a conservative board definition to `drivers/hwmon/asus-ec-sensors.c`:

```c
static const struct ec_board_info board_info_strix_x670e_a_gaming_wifi = {
	.sensors = SENSOR_TEMP_CPU | SENSOR_TEMP_CPU_PACKAGE |
		SENSOR_TEMP_MB | SENSOR_TEMP_VRM,
	.mutex_path = ASUS_HW_ACCESS_MUTEX_SB_PCI0_SBRG_SIO1_MUT0,
	.family = family_amd_600_series,
};
```

Add the exact DMI match alphabetically before the X670E-E entry:

```c
DMI_EXACT_MATCH_ASUS_BOARD_NAME("ROG STRIX X670E-A GAMING WIFI",
				&board_info_strix_x670e_a_gaming_wifi),
```

Also add the board alphabetically to:

```text
Documentation/hwmon/asus_ec_sensors.rst
```

Do not initially add:

- T-sensor channels
- voltage channels
- CPU current
- water-temperature channels
- additional fan channels

The CPU Optional fan can be considered later, but it is likely already available through `nct6775` and does not need to be duplicated in the first patch.

## Validation plan

1. Load `nct6775` and save its readings and kernel log as the baseline.
2. Copy and decompile the BIOS 2704 DSDT; confirm the mutex path used for guarded hardware access.
3. Apply the conservative `asus_ec_sensors` board definition and DMI entry.
4. Build and boot the patched kernel or module.
5. Confirm that an `asusec-*` hwmon device appears with exactly four temperature channels.
6. Compare CPU, CPU Package, Motherboard, and VRM readings with the BIOS at idle.
7. Apply CPU load and confirm that CPU/package readings change plausibly while motherboard and VRM readings remain credible.
8. Poll repeatedly with both `nct6775` and `asus_ec_sensors` loaded.
9. Test suspend/resume and module unload/reload.
10. Inspect `dmesg` for mutex failures, EC bank-switch failures, concurrent-access warnings, read errors, or suspend/resume regressions.
11. Run build checks and `scripts/checkpatch.pl`.
12. Submit one patch with `Signed-off-by` to the hwmon maintainers and lists returned by `scripts/get_maintainer.pl`.

Expected recipients include:

```text
Eugene Shalygin <eugene.shalygin@gmail.com>
Guenter Roeck <linux@roeck-us.net>
linux-hwmon@vger.kernel.org
```

## References

- `fix-docs/fern-hw.md`
- `drivers/hwmon/asus-ec-sensors.c`
- `drivers/hwmon/nct6775-platform.c`
- `Documentation/hwmon/asus_ec_sensors.rst`
- lm-sensors issue: <https://github.com/lm-sensors/lm-sensors/issues/474>
- Existing X670E-E patch: <https://lore.kernel.org/r/20250914074125.135656-1-eugene.shalygin@gmail.com>
- Existing NCT6799D board support: <https://lore.kernel.org/r/20230111212241.7456-2-pauk.denis@gmail.com>
