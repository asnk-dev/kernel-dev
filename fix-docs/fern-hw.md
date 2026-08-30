# Linux Kernel Contribution Opportunities for `fern`

Hardware: ASUS ROG STRIX X670E-A GAMING WIFI, AMD Ryzen 9 7950X  
Kernel observed: Linux 7.2.1 on NixOS

## Good kernel contribution candidates

Ranked from most practical to most speculative.

### 1. Add ASUS X670E-A hardware-monitor support — best candidate

**Current problem:** No fan RPM, motherboard temperatures, VRM temperatures, or voltage readings. The exact board is absent from the `asus_ec_sensors` device table, although several related X670E boards are supported.

- Board: `ROG STRIX X670E-A GAMING WIFI`
- Candidate driver: `drivers/hwmon/asus-ec-sensors.c`
- Mailing list: `linux-hwmon@vger.kernel.org`

A valid contribution could:

1. Determine which EC sensors and register addresses this board provides.
2. Compare values against BIOS/Q-Fan.
3. Add a board definition and DMI match.
4. Test repeated reads, suspend/resume, and high load.

Do **not** simply copy the X670E-E configuration or force EC access; incorrect concurrent EC access can cause instability.

---

### 2. Fix ZHITAI TiPlus5000 namespace identifier handling

This repeats on every retained boot:

```text
block nvme0n1: No UUID available providing old NGUID
```

Hardware details:

- ZHITAI TiPlus5000 1TB
- PCI `1e49:0021`
- Firmware `ZTA10666`
- Existing kernel quirk: `no_deepest_ps`

Its UUID, NGUID, and EUI appear related in an unusual way. The controller may provide unstable or noncompliant namespace identifiers.

- Candidate areas:
  - `drivers/nvme/host/core.c`
  - `drivers/nvme/host/pci.c`
- Potential solution: device-specific namespace-ID quirk, possibly similar to `NVME_QUIRK_BOGUS_NID`
- Mailing list: `linux-nvme@lists.infradead.org`

Before patching, capture Identify Namespace data before and after controller reset and verify whether NGUID/EUI actually changes.

---

### 3. Add an AVerMedia GC553Pro USB-audio quirk

```text
usb 2-1: 3:2: failed to get current value for ch 0 (-22)
```

Hardware:

- AVerMedia Live Gamer ULTRA S GC553Pro
- USB `07ca:1553`
- Driver: `snd_usb_audio`

Possible contribution:

- Identify the malformed or unsupported UAC mixer control.
- Add a narrowly scoped quirk rather than suppressing all control errors.
- Confirm capture, playback, mixer, sample-rate, and reconnect behavior.

Relevant code:

- `sound/usb/mixer.c`
- `sound/usb/mixer_quirks.c`
- `sound/usb/quirks-table.h`

Mailing list: `alsa-devel@alsa-project.org`

This is a good project if the device has a user-visible audio problem. If everything works, it may only warrant suppressing an unnecessary warning.

---

### 4. Improve ASUS WMI LPS0 handling

```text
asus_wmi: failed to register LPS0 sleep handler in asus-wmi
```

Potential causes include another driver already owning the LPS0 handler or the desktop firmware exposing an interface that should not be registered.

- Candidate file: `drivers/platform/x86/asus-wmi.c`
- Mailing list: `platform-driver-x86@vger.kernel.org`

Possible improvements:

- Avoid attempting LPS0 registration on unsupported desktop boards.
- Handle an expected return code quietly.
- Add a DMI quirk if the firmware is specifically broken.
- Improve the diagnostic by printing the actual error code.

First verify suspend behavior and identify the return code from `acpi_register_lps0_dev()`.

---

### 5. Improve `asus_armoury` unsupported-board handling

```text
asus_armoury: No matching power limits found for this system
```

Potential contributions:

- Add correct limits only if the board firmware exposes and safely supports them.
- Otherwise downgrade the warning to informational/debug output.
- Avoid registering empty or unsupported attributes.

Candidate file:

```text
drivers/platform/x86/asus-armoury.c
```

Mailing list: `platform-driver-x86@vger.kernel.org`

---

### 6. MediaTek Bluetooth command-advertisement quirk

```text
Bluetooth: hci0: HCI Enhanced Setup Synchronous Connection command
is advertised, but not supported.
```

Hardware:

- USB `0489:e0e2`
- MediaTek MT7922 Bluetooth
- Driver: `btusb`

The firmware claims to support a command that it apparently cannot execute. If Bluetooth headset HFP/HSP audio is affected, a device quirk could mask the incorrect capability.

Candidate areas:

- `drivers/bluetooth/btusb.c`
- `net/bluetooth/hci_sync.c`
- MediaTek Bluetooth setup code

Mailing list: `linux-bluetooth@vger.kernel.org`

Only add a quirk after confirming the exact failed HCI opcode and firmware version.

---

### 7. Investigate the xHCI disconnect race

A previous RNDIS gadget disconnect produced:

```text
xhci_hcd: WARN Set TR Deq Ptr cmd failed due to incorrect slot or ep state
```

This may be a race between endpoint cancellation and USB-device removal.

- Candidate area: `drivers/usb/host/xhci-ring.c`
- Mailing list: `linux-usb@vger.kernel.org`

A useful contribution requires a reliable reproducer, such as repeatedly connecting and disconnecting the same RNDIS device. Trace USB and xHCI events to determine whether the kernel issues `Set TR Dequeue Pointer` after the endpoint has already stopped.

---

### 8. AMD-IOMMU fault involving the Kingston NV1

One previous boot contained:

```text
nvme 0000:12:00.0: AMD-Vi: Event logged
[IO_PAGE_FAULT domain=0x0016 address=0xffffc000 flags=0x0000]
```

Hardware:

- Kingston NV1 / SM2263XT
- PCI `2646:500f`
- Firmware `S8442101`

Possible areas:

- `drivers/iommu/amd/`
- `drivers/nvme/host/pci.c`

Lists:

- `iommu@lists.linux.dev`
- `linux-nvme@lists.infradead.org`

One event is insufficient for a patch. Reproduce it, correlate it with suspend/reset/startup, and test an upstream kernel before deciding whether this is an NVMe DMA bug or an AMD-IOMMU issue.

---

### 9. PCI resource allocation for ConnectX-4 Lx SR-IOV

```text
VF BAR 0 ... can't assign; no space
```

A contribution is justified only if:

- Above 4G Decoding is enabled.
- The firmware provides enough bridge space, or Linux could safely reallocate it.
- `pci=realloc=on` fixes the issue.
- Windows or another OS successfully enables the same number of VFs.

Candidate subsystem: PCI resource allocation  
Mailing list: `linux-pci@vger.kernel.org`

Otherwise this is primarily a motherboard firmware/resource-layout problem.

## Not currently good patch targets

- `nvidia` kernel taint: expected for an out-of-tree module. NVIDIA-specific fixes belong in NVIDIA’s `open-gpu-kernel-modules` repository, not directly in mainline Linux.
- `USB0 root hub has no ports`: likely an expected AMD controller function unless ports actually fail.
- `watchdog did not stop`: often a hardware/firmware limitation; investigate only if shutdown hangs.
- One clocksource watchdog timeout: needs recurrence and traces before reporting.
- DDR5 temperatures around 49–51°C: warm but not a driver defect.
- NVMe temperature threshold values such as `65261850`: likely invalid optional sensor thresholds from drive firmware; potentially reportable if user tools display them incorrectly, but low priority.

## Recommended starting point

The most realistic first upstream contribution is:

1. **ASUS X670E-A `asus_ec_sensors` support**, or
2. **AVerMedia `snd_usb_audio` quirk**.

For any submission, reproduce on an unmodified upstream kernel, include `dmesg`, hardware/firmware IDs, explain the user-visible failure, add `Signed-off-by`, and use:

```bash
./scripts/get_maintainer.pl path/to/changed-file.c
```

to identify the correct maintainers and mailing lists.
