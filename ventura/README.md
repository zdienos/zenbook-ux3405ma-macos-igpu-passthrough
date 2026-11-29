# The same stack on macOS 13 Ventura

An experiment: can the XeGfx driver stack, which upstream builds for macOS 15 (and 26), run on macOS 13.7.8?
On this laptop it can. WindowServer runs on the Intel Arc iGPU (`8086:7d55`) under Ventura, HiDPI 1440x900 at 120 Hz,
with the same window-drag smoothness as Sequoia and working OLED brightness.

This was done in one day (2026-11-29) and has only seen a handful of short sessions. Treat it as a proof that the port
is possible and as material for upstream, not as something maintained. Sequoia remains the daily system here: Ventura
did not feel lighter, and it no longer receives security updates.

Nothing here writes to the laptop's firmware.

## What runs

| | |
|---|---|
| Guest | macOS 13.7.8 (22H730), Darwin 22.6.0, same VM shape as the Sequoia guest (12 GB, 8 vCPU) |
| Kexts | XgCompat13 1.2.0 (new, below), XeGfx 0.0.48 (release binary, one import renamed), XeGfxAccel 0.9.6, XeGfxAGDC, XeGfxIntelFB 0.10.8-lab, XgFbMove |
| Userland | libdrm, Mesa ANV, the AIR translator and the `NVMTLDriver` Metal plugin, all rebuilt with deployment target 13.0 against the macOS 13.3 SDK |
| Result | stages 1 to 7, `xgprobe` and `mtlprobe` exit 0, WindowServer on the GPU, no WindowServer crash or panic in three consecutive sessions |

## What had to change

Everything else built unchanged.

| Component | Change | File |
|---|---|---|
| Mesa ANV | below a 14.4 deployment target, `futex_wait`/`futex_wake` use `__ulock_wait`/`__ulock_wake` instead of `os_sync_*` | `patches/mesa-futex-ulock.patch` |
| Mesa ANV | one missing `#include <algorithm>` for the 13 SDK's libc++ | `patches/mesa-algorithm-include.patch` |
| Metal plugin | deployment target from `XEGFX_MINOS`; declarations of the macOS 14/15 Metal names the 13 SDK lacks; two mesh-pipeline properties read only when present | `patches/wtl-ventura.patch`, `patches/nvmtl_sdk_compat.h` |
| XeGfxAccel | seven IOAcceleratorFamily2 methods are exported with enum-typed parameters on 13 (as on 26), not `unsigned int` as on 15 | `patches/wtl-ventura-kext.patch` |
| AIR translator | Metal 31001 (macOS 13) expresses an optionally used constexpr sampler as an object (`%struct.metal::sampler { @__air_sampler_state }` reached through select/gep/load); a canonicalisation pass rewrites it to the handle form the translator knows | `patches/wtl-ventura-translator.patch`, `patches/ventura_sampler.rs` |
| XeGfx | imports `PE_parse_boot_arg_str`, which the 13 kernel does not export to third-party kexts; supplied by a small helper kext | `metal-stack/phase2/xgcompat/` |
| XeGfx | a latent bug in the shim's `vmap()` that panics on 13 (next section); worked around from the helper kext | `metal-stack/phase2/xgcompat/`, `metal-stack/phase4/patch-import.py` |

The kernel ABI was the expected obstacle and turned out not to be one. Measured from Apple's KDKs (15.8.1 and 13.7.7)
with `metal-stack/phase2/kabi.py` and `kfunc.py`: all 25 hardcoded class sizes, 21 subclass/base vtable pairs and 21 of
22 raw member offsets used by XeGfxAccel are the same on both systems; one offset could not be attributed.
See `docs/ABI-TABLE.txt`.

## The vmap bug (affects upstream, not only Ventura)

XeGfx's `vmap()` builds a physical `IOMemoryDescriptor` from the pages (adjacent pages merged into ranges) and maps it
with `createMappingInTask`. IOKit enters only the first page of each physical segment into the page tables at map
time; the rest wait for a page fault. With several ranges of which one is longer than a page, later pages of that
range are not entered. Their first touch can happen under a spinlock, where `vm_fault()` refuses to fault, and the
kernel panics.

On Ventura this happened at stage 4: `_ct_write` wrote the first GuC CT message to page 1 of the CT buffer under the
CT lock (`PL: 1, VF: 5`, CR2 exactly one page past the buffer start). Up to that line the log matches a good Sequoia
session line for line. Why Sequoia does not hit it was not measured; the likely reason is that single-page allocations
come back in a different physical order.

`XgCompat13` wraps `createMappingInTask` and touches every page once in thread context, verifies with
`pmap_find_phys`, and falls back to `IOMemoryMap::wireRange`. Its self-test (`sysctl debug.xgcompat13_selftest`)
reproduces the hole without a GPU:

```
v1.2.0 PASS | 3+1+5 pages | kernel: 1 0 0 1 1 0 0 0 0 | touch: 1 1 1 1 1 1 1 1 1 | wrapper(prefault=1): 1 1 1 1 1 1 1 1 1 | data 9/9 | under lock: 9 pages written with preemption disabled
```

In a real session the wrapper found un-entered pages in 16 mappings (the largest: 821 segments, 1270 pages).
The proper fix belongs in the shim. Evidence: `docs/evidence/xnu-evidence.log`, `docs/evidence/why-touch-failed.log`.

## Other findings

- CoreDisplay on 13 asserts ("Failed to create MetalDevice") once XeGfxAccel holds the framebuffer and the plugin gives
  WindowServer no device. There is no same-boot fall-back to the software path as on 15, so the crash-loop guard
  reboots the guest instead.
- The 13 kernel's `printf` has no `%j`; XeGfx's `%jx`/`%ju` log lines print literally ("stolen base 0xjx").
- Offline translation of Ventura's system metallibs after the sampler pass: QuartzCore 128/128, CoreDisplay 4/4,
  SkyLight 54/54, CoreImage default 58/58, RenderBox 46/47. 136 functions in non-desktop libraries are still refused
  (ray queries, visible function tables and similar); MPS and Espresso were only sampled. See `docs/census/`.
- `air-opt` from the samwu07 package needs macOS 14; the in-process bitcode reader (MacPorts libLLVM 20) is used.

## Layout

| Path | Content |
|---|---|
| `host/` | `igpu-ventura.sh` (derived from `../host/igpu-lab.sh` by `make-igpu-ventura.py`; adds the step-by-step `first` mode and a panic watcher), OpenCore image builder, window-mode start script, `ventura` wrapper |
| `guest/` | session scripts for the guest: step runner, gate, desktop switch with crash-loop guard, autostart, `caprobe.m` |
| `patches/` | the source patches listed above and the scripts that generate them |
| `metal-stack/` | samwu07's build pipeline adapted to a 13 deployment target, plus the measuring, linking and test tools written for this port (`phase2` to `phase9`) |
| `docs/` | `LOG.txt` (what was run, in order), `ABI-TABLE.txt`, `SESSION-PLAN.txt`, the first-session checklist (Indonesian), evidence logs, census results |

## Reproducing it

1. Install macOS 13.7.8 in a VM without passthrough (`host/start-ventura.sh`), enable Remote Login.
2. In the guest: Command Line Tools 14.3, then `metal-stack/0-prereqs.sh` to `3-plugin.sh`, `4-kexts.sh`,
   `4b-samwu-kexts.sh`, `6-samwu-patches.sh`, `phase5/build-compat12.sh`, `phase7/translator-ventura.sh`.
3. `metal-stack/phase2/kext-install.sh install`, restart, `sysctl -n debug.xgcompat13_selftest` must say PASS.
4. `guest/install-session-files.sh`, then on the host `igpu-ventura.sh first` (loads everything step by step and
   leaves the desktop on the CPU), and only then `igpu-ventura.sh session`.

`docs/LOG.txt` has the exact commands and the failures along the way.

## Not verified

- Anything longer than a few minutes of desktop use; applications beyond the Finder and system apps; video; games.
- The crash-loop guard's reboot path and guest autostart on the GPU.
- The measurements used the 13.7.7 KDK; no KDK exists for 13.7.8 (same kext versions).
- XeGfx.kext was not rebuilt from source; the release binary is used with one renamed import.

## Licences

Scripts and tools written for this port are under the repository's BSD 2-Clause licence. The patches change
WTLIntelGfx (BSD 2-Clause, watchthelight) and Mesa (MIT); `metal-stack/` adapts the build pipeline and carries patch
sets from samwu07/xegfx-thinkbook14plus-mtl (BSD 2-Clause, samwu07). Each keeps the licence of its project.
