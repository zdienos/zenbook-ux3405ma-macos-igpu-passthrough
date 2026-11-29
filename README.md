# macOS on a Meteor Lake laptop through iGPU passthrough (ASUS Zenbook 14 UX3405MA)

macOS Sequoia runs in a QEMU/KVM virtual machine that owns the laptop's Intel Arc iGPU and its built-in panel through
VFIO passthrough. Linux keeps running underneath, headless. One command hands the screen, keyboard and touchpad to macOS;
shutting macOS down gives them back to the Linux desktop.

The GPU driver is [WTLIntelGfx / XeGfx](https://github.com/watchthelight-labs/WTLIntelGfx) (i915 on XNU) with the Metal
stack from [samwu07/xegfx-thinkbook14plus-mtl](https://github.com/samwu07/xegfx-thinkbook14plus-mtl), whose machine has
the same Core Ultra 7 155H. This repository holds what had to be added or changed to make that stack work inside a VM on
this laptop, and the scripts that drive it.

Nothing here writes to the laptop's firmware. The vendor BIOS file is only read, to extract the Intel GOP driver for the
VM's option ROM.

## Status (2026-11-28)

| | |
|---|---|
| Hardware | ASUS Zenbook 14 OLED UX3405MA, Core Ultra 7 155H, iGPU `8086:7d55`, Samsung ATNA40CU06 2880x1800 120 Hz OLED |
| Host | CachyOS, kernel 7.3.5, KDE Wayland, QEMU 11.2.0-rc2 (patched) |
| Guest | macOS 15.8.3, OpenCore, XeGfx 0.0.48, XeGfxAccel 0.9.6, XeGfxAGDC 0.1.1, XeGfxIntelFB 0.9.7 + changes below |

Works:

- XeGfx stages 1 to 7, Metal (`mtlprobe` exits 0), WindowServer on the Intel GPU, HiDPI 1440x900 at 120 Hz.
- Hardware cursor.
- Brightness of the OLED panel: the macOS slider, kept across restarts.
- Restart from inside macOS; the driver is loaded again without the host's help.
- Clean return to the Linux desktop on Shut Down or on the power button.
- Host sound after a session: the script re-probes the two CS35L41 speaker amplifiers before rebinding the sound card
  (otherwise they come back without firmware and tuning, and the speakers are quieter until a reboot) and restarts
  WirePlumber from a systemd timer.

Does not work, or not yet:

- Window drags reach about 25 to 30 frames per second. The fast path (WindowServer completion marks,
  `debug.nvaccel_surface_gpu_on=1`) reaches 60 and more but shows windows before their content is drawn, with every
  plugin switch that was tried.
- The login window first comes up on the software path for about 20 seconds, then WindowServer restarts on the GPU.
- Sound. The keyboard's brightness keys.
- The webcam (USB, UVC) through QEMU's `usb-host`: macOS recognises it and switches it on, but no video arrives, on
  the emulated xHCI and EHCI alike. Passthrough is off by default (`CAMERA=3277:0055` turns it on).
- The resolution list in System Settings is gone since the panel reports as built-in (`dispmode` still switches modes).

## What was needed on this machine

1. **The Intel GOP wants the real chipset IDs.** On q35, QEMU refuses `x-igd-lpc=on`.
   `patches/qemu-igd-lpc-q35.patch` allows it behind `LAB_IGD_LPC_Q35=1` and copies the host's LPC IDs to the ICH9 LPC
   bridge. Without it the GOP reads the VBT and never lights the panel.
2. **Option ROM for the VM.** EDK2 + VfioIgdPkg with `patches/vfioigdpkg-lab.patch`, and `IntelGopDriver.efi` taken
   out of the vendor BIOS capsule. The patch also rewrites the VRR timing registers at ExitBootServices so the panel can
   run at about 60 Hz (`fw_cfg opt/igpu-lab/vtotal`).
3. **The boot framebuffer collides with i915.** With an 800x600 GOP surface at GGTT `0xFEC00000`, ending below
   `GUC_GGTT_TOP`, XgFbMove answered "not needed" and stage 4 failed with `-28`: i915 pins objects `PIN_HIGH` just
   below the top. `patches/xgfbmove-margin.patch` moves anything that reaches into the last 256 MiB; the surface goes to
   `0x80000000`.
4. **WindowServer refuses the Metal plugin** ("Library Validation failed") with AMFIPass alone. The boot-args in
   `opencore/config-lab.sanitized.plist` are what worked.
5. **Hardware cursor** (`patches/xeintelfb-hwcursor-retry.patch`). XeGfxIntelFB 0.10 declines the cursor when
   `PLANE_SURF` is not `0xff000000`; here the firmware surface overlaps the cursor's GGTT pages until XgFbMove has moved
   it. IOFramebuffer asks for `kIOHardwareCursorAttribute` once, in `open()`, so a driver that becomes ready later is
   never used. The driver now claims the capability from the start and declines each cursor image until the plane
   registers are as it needs them.
6. **Brightness on an OLED panel** (`patches/xeintelfb-auxbacklight.patch`). The panel has no PWM backlight; its TCON
   takes a level in nits over DP AUX (Intel's HDR backlight interface, DPCD `0x340` to `0x357`, as in Linux's
   `intel_dp_aux_backlight.c`). The patch adds a small polled native-AUX transfer on AUX channel A, uses it when the PWM
   controller is off, reports the panel as built-in in that case too (otherwise it stays an `AppleDisplay` and the slider
   reaches nothing), keeps the level in NVRAM, and no longer follows the 100 % that CoreBrightness puts back at every
   login.
7. **Random pixels when a window closes** went away with the plugin waiting for all command buffers
   (`/Library/GPUBundles/nvmtl/xe-live` = 8). One test session; the cause is not established.

`docs/NOTES.id.md` is the full working log (in Indonesian): every finding, the dead ends, the measurements, and the
rebuild steps in order.

## macOS 13 Ventura (experiment, 2026-11-29)

The same stack was ported to macOS 13.7.8 and runs WindowServer on the Intel GPU there too. It needed small patches
to Mesa, the Metal plugin, the accelerator kext and the AIR translator, plus a helper kext that also works around a
latent `vmap()` bug in XeGfx. Details, patches and tools are in [`ventura/`](ventura/README.md).

## Upstream reports

- [watchthelight-labs/WTLIntelGfx#24](https://github.com/watchthelight-labs/WTLIntelGfx/issues/24): the report.
- [watchthelight-labs/WTLIntelGfx#25](https://github.com/watchthelight-labs/WTLIntelGfx/pull/25): the hardware cursor fix.
- [watchthelight-labs/WTLIntelGfx#26](https://github.com/watchthelight-labs/WTLIntelGfx/issues/26): `vmap()` pages not entered, panic under a spinlock.
- [watchthelight-labs/WTLIntelGfx#27](https://github.com/watchthelight-labs/WTLIntelGfx/issues/27): the macOS 13.7.8 report.
- [samwu07/xegfx-thinkbook14plus-mtl#7](https://github.com/samwu07/xegfx-thinkbook14plus-mtl/issues/7): XgFbMove margin and DP AUX brightness.

## Layout

| Path | Contents |
|---|---|
| `host/` | `igpu-lab.sh` (unbind i915, run QEMU with the iGPU, restore i915, watchdog), `macos` (wrapper), `start-lab-vm.sh` (the same disk in a window, no passthrough), OpenCore image helpers, `lab-input.py` (touchpad to relative mouse, power button) |
| `guest/` | Run inside macOS: driver stages, desktop switch-over, report, the `gfx` tool (switches, guided tests, brightness), `autostart.sh` + LaunchDaemon, `wscap.c`, `fps-gaps.c`, `dispmode.c` |
| `patches/` | QEMU, VfioIgdPkg, XgFbMove, OpenCore config diff, and the two XeGfxIntelFB patches |
| `src/xeintelfb-lab/` | The complete XeGfxIntelFB source as built here (samwu07's 0.9.7 + upstream's 0.10 cursor + the changes above) and its build script |
| `opencore/` | The lab `config.plist` with serial numbers blanked, `SSDT-PNLF` |
| `docs/` | Working notes |
| `ventura/` | The macOS 13 port: patches, helper kext, adapted build pipeline, session scripts, measurements |

Serial numbers, the MAC address, the SMC key and user names were replaced by placeholders (`YOUR_OSK_HERE`,
`/home/USER`, `macuser`). The scripts expect the lab under `~/VMs/macos/lab`.

## Reproducing it

Section 6 of `docs/NOTES.id.md` lists the 18 steps in the order that worked, and what has to change on another laptop
(PCI address and device ID, the vendor's GOP and VBT, panel timing, where the firmware puts its framebuffer, PWM or AUX
backlight, input devices). In short: build the patched QEMU, build the option ROM, prepare the guest without
passthrough (kexts into the auxiliary collection, Metal bundle, tools), then run a session.

This can hang or reset the host. `igpu-lab.sh` arms a watchdog that reboots the laptop if the screen does not come
back. Do not try it on a machine you cannot afford to power-cycle.

## Credits and licences

- [watchthelight-labs/WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx): XeGfx and XeGfxIntelFB.
- [samwu07/xegfx-thinkbook14plus-mtl](https://github.com/samwu07/xegfx-thinkbook14plus-mtl): the Metal stack for
  Meteor Lake, XgFbMove, the PWM backlight and the tools several scripts here are adapted from.
- [tomitamoeko/VfioIgdPkg](https://github.com/tomitamoeko/VfioIgdPkg), QEMU, EDK2, OpenCore.

Files written for this repository are under the BSD 2-Clause licence (`LICENSE`). Patches keep the licence of the code
they change; see `NOTICE`.
