# Catatan proyek: macOS berakselerasi di Zenbook lewat passthrough iGPU

Terakhir diperbarui: 28 November 2026 (pagi). Ditulis supaya sesi baru bisa melanjutkan tanpa membaca percakapan lama.

## 1. Tujuan dan keputusan

- Tujuan: macOS dengan akselerasi grafis (Metal, "QE/CI") di laptop ini.
- Jalur yang dipilih pengguna: **passthrough layar penuh**. macOS berjalan di VM QEMU/KVM dan memegang iGPU serta panel
  laptop; Linux tetap hidup di belakang tanpa layar. Satu perintah untuk masuk, kembali ke KDE saat macOS dimatikan.
- Yang ditolak atau ditunda pengguna: eGPU (tidak ada dana), macOS berakselerasi di jendela KDE (butuh SR-IOV, belum
  didukung driver), patch kursor hardware (ditolak), suara (ditunda), hackintosh bare-metal (dijelaskan belum siap).

## 2. Hardware dan perangkat lunak

| Hal | Nilai |
|---|---|
| Laptop | ASUS Zenbook 14 UX3405MA, BIOS 309 |
| CPU / iGPU | Core Ultra 7 155H, Intel Arc Meteor Lake `8086:7d55` di `0000:00:02.0` (IOMMU group 0, sendirian) |
| Panel | eDP 2880x1800, EDID 60 Hz (vtotal 3648); firmware memilih 120 Hz (vtotal 1824) lewat generator timing VRR |
| Chipset (LPC) | `8086:7e02` |
| Host | CachyOS, kernel 7.3.5, KDE Wayland, `keyd` aktif, `CONFIG_IO_STRICT_DEVMEM=y`, lockdown none |
| Guest | macOS Sequoia 15.8.3 (24H241), identitas MacBookPro14,1, user `macuser` |
| Driver GPU | WTLIntelGfx / XeGfx 0.0.48 + paket Metal dari samwu07 (rilis `backup-20261123`) |

## 3. Status sekarang (28 Nov 2026 malam)

Jalan:
- macOS tampil di panel laptop lewat iGPU, dengan keyboard, mouse USB, dan touchpad.
- XeGfx stage 1-7 lolos, uji Metal `mtlprobe` exit 0, akselerasi desktop aktif (WindowServer di GPU Intel).
- Gambar benar dengan `wsmark off` + `xe-live 8` (default lab); HiDPI 1440x900 di panel 2880x1800, 120 Hz.
- Kursor hardware (XeGfxIntelFB lab), kecerahan panel OLED lewat DP AUX: slider macOS, `gfx terang`, diingat antar-boot.
- Restart dari dalam macOS: driver dimuat ulang otomatis. Shut Down atau tombol power mengembalikan KDE.
- `macos jendela`: macOS yang sama di jendela KDE, tanpa akselerasi.

Belum / belum teruji:
- Layar login masih tampil ~20 dtk di jalur CPU sebelum pindah ke GPU (autostart guest sudah bekerja, sisanya struktural).
- Teks boot verbose tidak bisa diperbesar tanpa menurunkan resolusi panel (font konsol XNU tetap 8x16).
- Kelancaran isi layar sekitar 25-30 fps saat geser jendela; pengguna menilai cukup. Jalur cepat (wsmark on) berartefak.
- Pilihan resolusi di System Settings hilang sejak panel dilaporkan built-in (pakai `dispmode` di Terminal).
- Suara, laporan ke upstream (lihat bagian 9).
- Dua kejadian tanpa penjelasan: reset mendadak host (27 Nov 23:15) dan host membeku (28 Nov 01:02).

## 4. Cara pakai

```bash
macos            # sesi berakselerasi layar penuh (default); konfirmasi: YA / Y
macos jendela    # macOS di jendela KDE (tanpa passthrough, tanpa akselerasi, 1280x800)
macos nodriver   # sesi layar penuh tanpa XeGfx, digambar CPU; keluar dengan tombol power saja
macos 60hz       # sesi berakselerasi, panel 60 Hz
macos cek        # preflight, tidak mengubah apa pun
macos log        # ringkasan sesi terakhir
```

`macos` adalah pembungkus di `~/.local/bin/macos` untuk `sudo ~/VMs/macos/lab/igpu-lab.sh session`.
`macos` dan `macos jendela` memakai disk yang sama dan tidak boleh jalan bersamaan (keduanya menolak).

Perintah di Terminal macOS (dipasang oleh `guest-desktop-on.sh` tiap sesi berakselerasi):
- `gfx terang [persen|+n|-n]`: kecerahan panel. `gfx normal`: setelan default lab (wsmark off, live 8).
- Uji: `gfx tutup` (artefak tutup-jendela, 4 tahap), `gfx jeda` (jeda antar-frame), `gfx uji` (8 tahap fps),
  `gfx tangkap` (apakah frame tampil sebelum GPU selesai). Sakelar: `gfx wsmark|clflush|pin|region on|off`,
  `gfx live <angka>`, `gfx cepat`, `gfx fps`.
- `xeflip on|off|status`: zero-copy flip (manual; lihat peringatan di bagian 7).
- `gpuapps ws|all|status`: daftar izin plugin Metal (terbukti tidak berpengaruh).
- `dispmode list` / `dispmode set 1440x900`: mode layar, termasuk HiDPI.

Mematikan autostart guest: `sudo touch /Library/XeGfx/lab/autostart-off` di macOS (hapus berkas itu untuk menyalakan).

Subperintah `igpu-lab.sh`: `preflight`, `init [--force]`, `run [-y]` (siklus tes otomatis, tanpa input),
`session`, `nodriver`, `restore`.

## 5. Letak file

Semua pekerjaan ada di `/home/USER/VMs/macos/lab/`. VM utama di `/home/USER/VMs/macos/` tidak disentuh.

| File | Isi |
|---|---|
| `igpu-lab.sh` | Skrip utama: lepas iGPU ke vfio-pci, jalankan QEMU, pulihkan i915 |
| `guest-test.sh` | Di guest: XgFbMove, XeGfx stage 1-7, `mtlprobe`, laporan layar |
| `guest-desktop-on.sh` | Di guest: aktifkan akselerasi desktop, restart WindowServer, pasang `gfx`/`xeflip`/`gpuapps` |
| `guest-desktop-report.sh` | Di guest: laporan keadaan (dipotret tiap 60 detik selama sesi) |
| `guest-shutdown-probe.sh` | Di guest: probe tanpa XeGfx (diagnostik shutdown) |
| `lab-input.py` | Host: konverter touchpad ke mouse relatif (uinput) + pemantau tombol power |
| `lab-hz.py` | Tidak dipakai (gagal karena IO_STRICT_DEVMEM) |
| `start-lab-vm.sh` | VM lab tanpa passthrough, di jendela GTK (untuk memasang sesuatu di guest) |
| `config-lab.plist`, `update-oc-lab.sh`, `oc-kexts/` | Konfigurasi OpenCore lab dan cara menulisnya ke `OpenCore-lab.qcow2` |
| `disk-overlay.qcow2`, `vars-lab.fd`, `OpenCore-lab.qcow2` | Disk overlay, NVRAM, dan OpenCore khusus lab |
| `id_lab`, `guest.env` | Kunci SSH lab dan nama user guest |
| `qemu/`, `qemu-src/` | QEMU 11.2.0-rc2 buatan sendiri + patch LPC |
| `rom/` | EDK2 stable202608, VfioIgdPkg (dipatch), `igd.rom`, `OVMF_CODE_debug.fd`, berkas BIOS ASUS, `tools/` (nasm, iasl) |
| `xegfx/` | Rilis XeGfx, repo dan rilis samwu07, source WTLIntelGfx v0.0.48, `xgfbmove-lab/` |
| `logs/<waktu>/` | Log per siklus; `logs/latest` menunjuk yang terakhir |

Tambahan sejak 28 Nov:

| File | Isi |
|---|---|
| `guest-tools/` | Sumber alat guest: `gfx`, `autostart.sh` + `lab.igpu.autostart.plist`, `wscap.c`, `fps-gaps.c`, `dispmode.c` |
| `xegfx/xeintelfb-lab/` | Sumber XeGfxIntelFB lab (`intelfb.cpp`, versi lama `intelfb.cpp.0.10.x`), `build-install.sh` |
| `oc-acpi/` | Tabel ACPI tambahan untuk OpenCore lab (SSDT-PNLF) |
| `make-oc-window.sh` | Membuat `OpenCore-lab-window.qcow2` (1280x800, UIScale 1) dan `OpenCore-lab-noauto.qcow2` (boot-arg `-igpunoauto`) |
| `logs/host-dpcd-last.txt` | DPCD kecerahan panel menurut Linux, dipotret sebelum i915 dilepas |

**Salinan di folder proyek ini** (untuk duplikasi; perbarui dengan `./salin-dari-lab.sh`, daftar di `DAFTAR-BERKAS.txt`):
- `salinan-skrip/`: semua skrip host + `macos`; `salinan-skrip/guest-tools/`: alat guest.
- `sumber/xeintelfb-lab/`: sumber lengkap driver layar lab + skrip bangun. `sumber/oc/`: `config-lab.plist`, SSDT-PNLF.
- `patches/`: patch QEMU, VfioIgdPkg, XgFbMove, OpenCore, dan dua patch XeGfxIntelFB (kursor, kecerahan AUX).
Sumber kebenaran tetap folder lab. Yang TIDAK disalin (besar atau milik pihak lain): disk macOS, QEMU/EDK2 hasil bangun,
rilis XeGfx dan paket samwu07, berkas BIOS ASUS, kunci SSH.

SSH ke guest (VM harus menyala): `ssh -i ~/VMs/macos/lab/id_lab -p 2223 macuser@127.0.0.1`, sudo tanpa password.

## 6. Langkah membangun ulang dari nol

Urutan yang sudah terbukti. Setiap langkah guest dilakukan di VM lab tanpa passthrough (`start-lab-vm.sh`).

1. **QEMU**: clone QEMU master (>= 11.2.0-rc2, sudah kenal ID `0x7D00`), terapkan `patches/qemu-igd-lpc-q35.patch`,
   configure dengan `--target-list=x86_64-softmmu --enable-kvm --enable-slirp --enable-gtk --enable-linux-io-uring`,
   pasang ke `lab/qemu`. Butuh ninja (dipasang lewat venv `lab/.buildtools`).
2. **Disk lab**: `./igpu-lab.sh init` membuat overlay di atas `mac_hdd_ng.img`, menyalin OpenCore dan NVRAM.
3. **OpenCore lab** (`config-lab.plist`, lihat `patches/opencore-config-lab.diff`):
   - `ScanPolicy` 65795 (macOS jadi boot default), `UEFI/Output/Resolution` = `Max`.
   - `csr-active-config` = `E7030000`, dan `csr-active-config` ditambahkan ke daftar NVRAM Delete.
   - boot-args: `keepsyms=1 -no_compat_check -v debug=0x100 serial=3 msgbuf=1048576 xegfx.nvram_trace=0 -amfipassbeta amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0`.
   - Kext AMFIPass 1.4.1 setelah Lilu (dari repo OpenCore Legacy Patcher, di `oc-kexts/`).
   - Tulis dengan `./update-oc-lab.sh` (VM harus mati).
4. **Akses guest**: pasang kunci `id_lab.pub` ke `~/.ssh/authorized_keys` dan `/etc/sudoers.d/igpu-lab`
   (NOPASSWD). Butuh pengguna login sekali di jendela VM.
5. **Command Line Tools** di guest: `softwareupdate -i "Command Line Tools for Xcode-16.4"`.
6. **XeGfx 0.0.48**: `XeGfx.kext` ke `/Library/Extensions`, bangun ulang AuxKC dengan `tools/install.sh` milik upstream
   (tata letak `~/xegfx-lab/stage/{tools,out}` di guest).
7. **Paket Metal samwu07** (`xegfx-drivers-20261123-0001.zip`): `XeGfxAccel.kext` (0.9.6), `XeGfxAGDC.kext`,
   `XeGfxIntelFB.kext` (0.9.7) ke AuxKC; `libvulkan_intel`, `libdrm`, `libnvmtl_translate`, `intel_icd.json` ke
   `/Library/GPUBundles/nvmtl`; `NVMTLDriver.bundle` ke `/Library/XeGfx/metal` (privat) dan `/Library/GPUBundles`
   (sistem); `nvmtl-allow.txt`.
8. **XgFbMove lab**: source samwu07 + `patches/xgfbmove-margin.patch`, dibangun di guest dengan clang, masuk AuxKC.
9. **mtlprobe**: `userland/tools/mtlprobe.m` dari WTLIntelGfx v0.0.48, dibangun ke
   `~/src/XeGfx-build/mtlprobe/mtlprobe`.
10. **ROM firmware VM**: EDK2 stable202608 + VfioIgdPkg + `patches/vfioigdpkg-lab.patch`; `IntelGopDriver.efi`
    diekstrak dari berkas BIOS ASUS 309; `EfiRom -f 0x8086 -i 0x7d55 -e IgdAssignmentDxe.efi PlatformGopPolicy.efi IntelGopDriver.efi`.
    Butuh nasm dan iasl (dibangun dari source ke `rom/tools`). OVMF debug: `build -p OvmfPkg/OvmfPkgX64.dsc -b DEBUG -D FD_SIZE_4MB -D DEBUG_ON_SERIAL_PORT`.
11. **Alat guest**: `dispmode` dari `salinan-skrip/dispmode.c`; `DisplayResolutionEnabled` di preferensi windowserver.
12. **Host**: `~/.local/bin/macos` (`salinan-skrip/macos`).
13. **XeGfxIntelFB lab (kursor hardware + kecerahan OLED)**: di guest, tata letak `~/src/xeintelfb-lab/` =
    `kexts/XeGfxIntelFB/intelfb.cpp` (dari `sumber/xeintelfb-lab/`), `build/build_xegfxintelfb.sh` (dari WTLIntelGfx
    `build/`), `build-install.sh`. Jalankan `bash ~/src/xeintelfb-lab/build-install.sh install` di VM TANPA passthrough
    (skrip menolak kalau XeGfx termuat), lalu restart. Skrip mengatur versi, `IOPCIMatch` (`0x7d558086 0x7d678086`; ganti
    untuk iGPU lain), personality XeGfxBacklight (APP0002), codesign, dan membangun ulang AuxKC dengan jalan mundur.
    Dasar sumber: 0.9.7 samwu07 (`8-xeintelfb.sh` + `xeintelfb/bootvram.patch`) + kursor upstream 0.10; perubahan kita ada
    di `patches/xeintelfb-hwcursor-retry.patch` dan `patches/xeintelfb-auxbacklight.patch`.
14. **Kecerahan**: `oc-acpi/SSDT-PNLF.aml` + entri `ACPI/Add` di `config-lab.plist`, `./update-oc-lab.sh`. Panel OLED tanpa
    PWM memakai antarmuka nits Intel lewat DP AUX kanal A; rentang 4..400 nits (boot-arg `xeintelfbnits=<maks>` untuk panel
    lain; nilai maks = `max_brightness` di `/sys/class/backlight/intel_backlight` Linux). Panel LCD ber-PWM memakai jalur
    PWM asli samwu07 tanpa perubahan.
15. **Teks boot**: `-v` di boot-args (verbose). `UIScale` dibiarkan 0: tidak memengaruhi ukuran teks verbose.
16. **Varian OpenCore**: `./make-oc-window.sh` (dipanggil otomatis oleh `update-oc-lab.sh`).
17. **Alat guest** (semua dari `salinan-skrip/guest-tools/`, dibangun di guest dengan `clang -O2`): `fps-gaps` dan `wscap`
    ke `/usr/local/bin/`; `gfx`, `xeflip`, `gpuapps` dipasang sendiri oleh `guest-desktop-on.sh` tiap sesi.
18. **Autostart guest**: `autostart.sh` dan `guest-desktop-on.sh` ke `/Library/XeGfx/lab/`, `lab.igpu.autostart.plist` ke
    `/Library/LaunchDaemons/` (root:wheel 644). Host memperbarui kedua skrip itu tiap sesi. Nama user guest di
    `autostart.sh` (`LAB_USER`, default `macuser`) dan ID perangkat `557d0000` perlu disesuaikan di laptop lain.

**Yang harus disesuaikan untuk laptop lain yang serupa** (Meteor Lake/Arrow Lake, iGPU Xe-LPG):
- Alamat PCI dan ID iGPU (`IGD`, `-i 0x7d55` di EfiRom, `IOPCIMatch`, `557d0000` di `autostart.sh`).
- Berkas BIOS pabrikan untuk mengekstrak `IntelGopDriver.efi` dan VBT milik laptop itu (hanya dibaca, tidak di-flash).
- ID LPC host (disalin otomatis oleh patch QEMU), `vtotal` untuk 60 Hz (`PANEL_VTOTAL`), resolusi panel.
- Letak framebuffer boot di GGTT: periksa log "hw cursor waiting" dan hasil XgFbMove; margin XgFbMove mungkin berbeda.
- Jenis kecerahan: PWM (log "backlight: PWM on") atau AUX (log "aux backlight: Intel nits interface").
- Perangkat input di `igpu-lab.sh`/`lab-input.py` (keyboard, touchpad), nama user guest, kunci SSH.

Ekstraksi GOP dari BIOS ASUS: berkas `UX3405MAAS.309` dibungkus AMI PFAT. Buka bungkusnya dengan menggabungkan data
tiap blok (header blok `02 00 00 00 "METEORLAKE"`, ukuran skrip dan data di offset +28 dan +32), lalu
`uefi-firmware-parser -b -e`. Modul GOP = file GUID `a0327fe0-1fda-4e5b-905d-b510c45a61d0`, PE mulai di offset 16
section freeform. Berkas BIOS hanya dibaca; tidak ada firmware fisik yang ditulis.

## 7. Temuan teknis (yang mahal didapat)

1. **GOP Intel butuh ID chipset asli.** Di q35, QEMU menolak `x-igd-lpc=on`. Patch kita mengizinkannya dengan
   `LAB_IGD_LPC_Q35=1` dan menyalin ID LPC host ke ICH9 LPC. Tanpa itu GOP membaca VBT tapi tidak menyalakan panel.
2. **Framebuffer boot bertabrakan dengan i915.** GOP menaruh permukaan di GGTT `0xFEC00000`, berakhir di bawah
   `GUC_GGTT_TOP` (`0xFEE00000`). XeGfx 0.0.48 dan XgFbMove menganggap itu aman, tapi objek PIN_HIGH i915 ada di sana:
   stage 4 gagal `-28`. Perbaikan: margin 256 MiB di XgFbMove, permukaan dipindah ke `0x80000000`.
3. **WindowServer menolak plugin Metal** ("Library Validation failed ... platform binary"). AMFIPass saja tidak cukup;
   yang bekerja adalah tiga boot-arg AMFI di atas (sama dengan EFI samwu07).
4. **Artefak "jendela harus dilukis kursor"** disebabkan jalur tanda selesai WindowServer
   (`debug.nvaccel_surface_gpu_on=1`). Frame tampil sebelum GPU selesai; tanda yang diminta vs yang datang timpang
   (mis. 10869 vs 5946). Terjadi di 120 Hz maupun 60 Hz. Default kita `WSMARK=0`. Tidak ada sakelar untuk
   memperbaikinya; batas tunggu 100 ms tertanam di `xeflip/wsmark.patch`.
5. **Zero-copy flip bekerja** (ribuan flip, 0 gagal) tapi tidak menambah kelancaran saat `wsmark off`, karena
   penyalinan frame hanya 2,4 ms. Dibuat manual setelah host membeku tepat saat flip otomatis menyala bersama
   `NVMTL_NO_SURFACE_HOST=1 NVMTL_SURFIN_UPLOAD=cpu`.
6. **Ganti refresh panel**: firmware memakai generator timing VRR (`TRANS_VRR_CTL` = `A0000017`). ROM lab menulis
   `VMAX`, `FLIPLINE`, `VMIN` = vtotal-1 saat ExitBootServices (fw_cfg `opt/igpu-lab/vtotal`). 3648 = 58,4 Hz terukur.
   Host tidak bisa menulis register iGPU selama vfio memegangnya (SIGBUS dari mmap sysfs).
7. **Kursor loncat ke pojok kiri atas saat klik**: `usb-tablet` dan `usb-mouse` ada bersamaan. Sesi tidak lagi
   memakai `usb-tablet`.
8. **Panic "Ticket lock" saat macOS mati/reboot** bersifat sporadis dan bukan karena iGPU (terjadi juga tanpa
   passthrough). Dengan `debug=0x100` guest menggantung; skrip menunggu 60 detik lalu menghentikan QEMU.
9. **Kursor hardware XeGfxIntelFB mati** karena pemeriksaan `PLANE_SURF == 0xff000000` (alamat laptop Legion
   pembuat driver); di sini `0xfec00000`.
10. Plugin hanya dimuat WindowServer; daftar izin per aplikasi tidak mengubah apa pun di sini.
11. Di guest, pakai `/usr/bin/log` (zsh punya builtin `log`).

## 8. Kronologi singkat

| Waktu | Yang diuji | Hasil |
|---|---|---|
| 27 Nov 22:09 | Siklus 1, tanpa ROM | Stage 1-4 lolos, panel gelap |
| 22:25 | Paket Metal | Stage 1-7, `mtlprobe` exit 0 |
| 22:34 | ROM GOP, OVMF bawaan | Panel gelap |
| 22:42 | ROM debug | Macet di firmware: ASSERT dari `BaseHobLibNull` (kesalahan saya) |
| 22:55 | ROM diperbaiki, 2 varian | Panel menyala dengan ID LPC asli; stage 4 `-28` |
| 23:02 | XgFbMove margin | Semua lolos dengan panel menyala |
| 23:09 | Tanpa VGA tiruan | Layar login macOS di panel, 2880x1800 |
| 23:15 | Sesi pertama, tanpa XeGfx | Input jalan; Apple > Shut Down mereset host mendadak |
| 23:38 | Sesi dengan driver | Putaran penuh bersih |
| 23:53, 00:02 | Akselerasi desktop | WindowServer crash berulang (library validation) |
| 28 Nov 00:09 | Boot-arg AMFI | Akselerasi desktop jalan, 4846 frame, 0 gagal |
| 00:29, 00:35 | Flip otomatis | Flip jalan; kursor loncat (tablet), lalu diperbaiki |
| 00:59 | Paksa salin surface | Lebih buruk; host membeku pukul 01:02:10 |
| 01:13 | Sakelar langsung | `wsmark off` menghilangkan artefak |
| 01:35-01:53 | 60 Hz | Dua kali tidak terpasang, ketiga terpasang; artefak wsmark tetap ada |
| 02:00 | `nodriver` | Jalan, terasa lag dibanding berakselerasi |

## 9. Yang masih terbuka, urut saran

1. **Laporan ke upstream** (watchthelight-labs/WTLIntelGfx dan samwu07/xegfx-thinkbook14plus-mtl). Bahan: temuan
   1, 2, 4, 6 di bagian 7, plus fakta bahwa 155H berjalan lewat passthrough VM. Draf belum ditulis; kirim hanya
   setelah pengguna setuju.
2. **Kelancaran, target 60 fps** (dikerjakan sejak 28 Nov siang). Yang sudah diketahui dari membaca source:
   - Di laptop samwu07 (155H yang sama, bare-metal) `wsmark off` juga hanya ~30 fps; 58-60 fps datang dari
     `wsmark on` + VBL XeGfxIntelFB. Jadi 60 fps = membuat `wsmark on` benar di VM ini.
   - Selisih pending/ready (temuan 7.4) BUKAN bukti rusak: plugin menghitung pemegang per permukaan dan hanya
     mengirim satu ready. Timeout nyata sedikit (1-14 per sesi).
   - Log lama: GPU ~1 ms per komposit, tapi "GPU selesai -> plugin tahu" kadang rata-rata 10 ms (maks 400 ms).
     iGPU memakai MSI (0xae=0x181), interupsi mengalir (23073 dalam satu sesi).
   - "Perbaikan plugin 26 Nov" di upstream TIDAK ADA: yang 26 Nov hanyalah XeGfxIntelFB 0.10 (kursor hardware di
     alamat framebuffer mana pun, rilis `xeintelfb-0.10`) dan kredit README. Belum dipasang (kursor ditolak pengguna).
   - Sakelar hidup tanpa build: `/Library/GPUBundles/nvmtl/xe-live` (1 tunggu blit, 2 compute, 4 render, 8 semua,
     1024 hitung "panel disalin sebelum CB render selesai" -> baris `xe-race` di `/tmp/nvmtl.log`),
     `/Library/GPUBundles/nosurfpin`, `/Library/GPUBundles/nobarrierregion`, `framelog-on`.
   - Alat: `gfx uji` di guest (sumber `lab/guest-tools/gfx`, disisipkan ke `guest-desktop-on.sh`): 8 tahap @25 dtk,
     mencatat fps + jawaban pengguna ke `lab-last/gfx-history.log`; host menyimpan `nvmtl.log` per sesi.
     Menunggu pengguna menjalankannya. Dugaan yang diuji: balapan salin panel, cache tekstur (surfpin), salinan
     per-wilayah (barrier-region), jenis command buffer mana yang harus ditunggu.
   - Sesi `gfx uji` 14:23 (fps rata/maks, artefak): A wsmark-off 36/68 t; B wsmark-on 49/93 t; C tanpa-pin 52/104 t;
     D tanpa-region 60/103 y; E tunggu-blit 47/84 y; F tunggu-compute 35/85 t; G tunggu-render 31/57 t; H tak tercatat.
     Artefak wsmark-on tidak konsisten (B, C bersih). Pengguna: rasa geser jendela SAMA di semua tahap, jadi rata-rata
     fps bukan ukurannya. Alat baru `gfx jeda [detik]` (fps-gaps samwu + jeda terpanjang) mengukur sebaran jeda.
     WindowServer tidak menulis ke `/tmp/nvmtl.log`; barisnya hanya lewat `log show`.
   - Kalau harus build: skrip `metal-stack/0-` sampai `9-` di guest (beberapa jam).
3. **Suara**: audio host (`00:1f.3`, SOF) dilepas selama sesi karena komponen audio HDMI i915, dan QEMU tidak punya
   backend. Rencana: pasang kembali driver audio setelah vfio memegang iGPU, arahkan QEMU ke perangkat ALSA `hw:`.
   Menyentuh urutan driver host; uji dengan satu siklus khusus.
4. **Kursor hardware**: diminta pengguna 28 Nov. Terpasang XeGfxIntelFB **0.10.2-lab** = v0.0.48 + `bootvram.patch`
   samwu (0.9.7: VBL, NVRMTiming, backlight) + diff kursor upstream `xeintelfb-0.10` +
   `patches/xeintelfb-hwcursor-retry.patch`. Belum teruji di hardware (0.10.1 sudah: lihat di bawah).
   - 0.10 resmi tidak cocok mentah: tanpa VBL samwu, dan framebuffer GOP (0xfec00000 + 20,7 MB = 0xfffc7000) menimpa
     halaman kursor 0xfffa0000 sampai XgFbMove memindahkannya.
   - Sesi 14:23 dengan 0.10.1 (coba-ulang saat getAttribute): "hw cursor ready" muncul tapi macOS tidak pernah
     mengirim gambar. Sebab (IOFramebuffer.cpp Apple): `haveHWCursor` ditentukan SEKALI di `open()` dan format kursor
     sekali di `postOpen()`; saat itu driver masih menolak.
   - 0.10.2: `getAttribute` mengaku mampu sejak boot (`fCurWanted`, memori dialokasikan di start), uji format terjawab,
     tiap gambar ditolak (`kIOReturnUnsupported` -> kursor software) sampai `curArm()` lolos.
   - Tanda di `serial.log`: "hw cursor waiting ... surf fec00000" (boot), "hw cursor ready ... 80000000-...",
     "hw cursor image N: ok", "hw cursor state".
   - Sumber dan skrip: `lab/xegfx/xeintelfb-lab/` (`build-install.sh [install]`, di guest tanpa XeGfx termuat).
   - Batal: snapshot qcow2 `pre-hwcursor-20261128` di `disk-overlay.qcow2`, cadangan
     `/Library/XeGfx/backup-xegfxintelfb-20261128-141404` (0.9.7), atau boot-arg `-xeintelfbnohwc`.
5. Penyebab reset mendadak (23:15) dan pembekuan (01:02) belum diketahui.
6. Bare-metal: belum siap (CPU/ACPI, VMD, WiFi, touchpad, audio). Kalau dicoba, pakai SSD eksternal.

**Sesi 28 Nov 16:45 (0.10.2-lab + `gfx uji`), 7 menit, Shut Down bersih:**
- KURSOR HARDWARE BEKERJA di panel asli: serial.log "hw cursor waiting" -> "image 1: declined" -> "hw cursor ready ... 80000000-813c7000"
  -> "image N: ok". Pengguna: "kursornya lancar banget/enak smooth". Butir ini selesai.
- Angka fps sesi ini TIDAK sebanding dengan sesi 14:23: dengan kursor hardware, gerak kursor tidak lagi memaksa komposit, jadi
  rata-rata turun (7-19) dan min 1. Pakai "maks" atau `gfx jeda` saat jendela digeser, bukan rata-rata.
- Hasil (maks fps, artefak): A off 35 t; B on 68 y; C tanpa-pin 53 t; D tanpa-region 62 y; E 42 y; F 51 y; G tunggu-render 35 t
  (pend=ready, waits 0: setara wsmark off); H clflush 25 y (copy_us 27 ms, buang).
- Dua sesi berturut: C (wsmark on + nosurfpin) tanpa artefak, D dan E selalu berartefak. Dugaan: artefak = tekstur pin basi.
  Calon setelan 60 fps: `gfx cepat` (wsmark on, pin off). Belum diuji lama.

**Sesi 28 Nov 16:57 (`gfx cepat`), 4 menit:** `gfx cepat` BERARTEFAK (laporan pengguna). Dugaan "pin basi" gugur; dua tahap C
yang bersih hanya kebetulan sampel 25 detik. Kesimpulan: tidak ada kombinasi sakelar yang membuat wsmark on benar di sini;
jangan ulangi uji sakelar. `gfx jeda` wsmark off saat geser jendela: 339 jeda/20 dtk, mayoritas 30-44 ms (sekitar 25-30 fps),
42 jeda > 50 ms, terpanjang 3,4 dtk; padahal komposit WindowServer rata-rata hanya 3-11 ms. Bagian wsmark on tidak terekam
(Shut Down sebelum potret). igpu-lab.sh kini mengambil gfx-history.log tiap 10 dtk ke logs/<sesi>/gop-lpc-solo/.
Langkah berikut: cari mekanisme artefak di kode (plugin/kernel), bukan lewat sakelar.

**28 Nov 17:07, keputusan pengguna soal kelancaran:** pengguna membandingkan dengan KDE di Linux (60 Hz) dan menilai geser
jendela di macOS "sama saja", jadi kelancaran dianggap cukup; pengejaran 60 fps DIHENTIKAN kecuali diminta lagi. Catatan
jujur: ukuran kita tetap ~25-30 fps saat geser (wsmark off); panel sendiri sudah 120 Hz (kursor hardware bergerak 120 Hz).
Alat diagnosis yang sudah terpasang tapi belum pernah dijalankan: `gfx tangkap [detik]` (guest `/usr/local/bin/wscap`,
sumber `lab/guest-tools/wscap.c`): memakai probe driver `debug.nvaccel_iop_cap_arm=4` untuk melihat apakah permukaan masih
berubah setelah disalin ke panel (wsmark off vs on); hasil di gfx-history.log dan `logs/<sesi>/gop-lpc-solo/wscap.tar`.
Yang sudah dibaca di kode: salinan panel menunggu tanda siap (`nvSurfWaitReady`) lalu `nvAccelSurfCopyReady`; copy_skip 0,
timeout hampir 0, jadi artefak bukan dari frame yang dilewati. Peringatan `VK_ERROR_OUT_OF_POOL_MEMORY` ditangani (pool baru).

**28 Nov 17:20, kecerahan (pengguna: layar silau):** panel = OLED Samsung ATNA40CU06, TANPA PWM (serial: "backlight: PWM OFF,
period 0"); di Linux `intel_backlight` raw maks 400 (nits) = antarmuka nits Intel lewat DP AUX (DPCD 0x340-0x357), jadi cara
PWM samwu07 tidak berlaku. Dibuat XeGfxIntelFB **0.10.3-lab** (`patches/xeintelfb-auxbacklight.patch`, sumber
`lab/xegfx/xeintelfb-lab/intelfb.cpp`): transfer AUX native di kanal A (0x64010/0x64014, polled, semua tunggu berbatas),
tulis OUI Intel ke 0x300, baca kemampuan 0x340, set bit 4 di 0x344, tulis nits ke 0x354; rentang 4..400 nits (boot-arg
`xeintelfbnits=`; matikan dengan `-xeintelfbnoaux`). Sysctl: `debug.xeintelfb_brightness` (0-1000) dan `debug.xeintelfb_dpcd`
("r ADDR N" / "w ADDR ..", hex). SSDT-PNLF ditambahkan ke OpenCore lab (`lab/oc-acpi/`, `update-oc-lab.sh` kini menyalin
tabel ACPI) supaya slider macOS muncul. Guest: `gfx terang [persen|+n|-n]`, pilihan disimpan di `/Library/XeGfx/brightness-pref`,
`guest-desktop-on.sh` memasang pilihan itu (default 35%) tiap sesi. Host mencatat DPCD Linux ke `lab/logs/host-dpcd-last.txt`
sebelum melepas i915. STATUS: terbangun, VM lab boot normal tanpa passthrough (handler menempel di PNLF); jalur AUX BELUM
teruji di panel. Cek di serial.log: "aux backlight:". Cadangan: `/Library/XeGfx/backup-xegfxintelfb-20261128-171606`,
`config-lab.plist.bak-prepnlf`, `OpenCore-lab.qcow2.bak-prepnlf`.

**28 Nov 17:23-17:32, kecerahan terbukti + slider:** sesi 17:19 dengan 0.10.3-lab: AUX BEKERJA ("aux backlight: Intel nits
interface v1, SDR over AUX, control 10, now 400 nits"; `gfx terang` 60/10/30 mengubah panel; DPCD Linux sebagai pembanding
di `lab/logs/host-dpcd-last.txt`: 344=90, 354=0x65 pada 101/400). Slider macOS mati: `setDisplay` handler tidak pernah
tercatat. Menurut IODisplay.cpp, handler di bawah servis "backlight" hanya dicari untuk AppleBacklightDisplay; untuk semua
display dicari di bawah framebuffernya. Dibuat **0.10.4-lab**: handler kedua dipasang langsung di bawah
XeGfxIntelFramebuffer, `setDisplay` mencatat display/framebuffer yang ditawarkan ("backlight: offered display") dan pada mode
AUX menerima display apa pun framebuffernya. Laporan guest kini memuat bagian ioreg display. Terpasang, VM lab boot normal;
slider BELUM teruji di panel. Cadangan 0.10.3: `/Library/XeGfx/backup-xegfxintelfb-20261128-172645`.

**28 Nov 17:40, mode jendela:** `macos jendela` = `lab/start-lab-vm.sh` (tanpa passthrough, KDE tetap jalan, TANPA akselerasi:
vmware-svga digambar CPU). Resolusi 1280x800 lewat image OpenCore terpisah `lab/OpenCore-lab-window.qcow2` (dibuat
`lab/make-oc-window.sh`, `WINRES=` untuk ukuran lain; `update-oc-lab.sh` membuat ulang otomatis). Sesi passthrough tetap
memakai `OpenCore-lab.qcow2` (Resolution=Max). Disk macOS-nya sama, jadi jangan jalankan bersamaan dengan `macos`.

**28 Nov 17:33-17:42, slider:** sesi 17:32 dengan 0.10.4-lab: slider MUNCUL (handler di bawah framebuffer diterima: "offered
display AppleDisplay ... brightness 1024 of 1024 on AppleDisplay"; panel = AppleDisplay biasa, bukan AppleBacklightDisplay),
tapi menggeser slider tidak mengubah panel. Di log hanya 8 tulisan `brightness`/`brightness-probe`, semuanya 1024 (awal
sesi); kunci linear hanya tercatat 6 kali (batas log), jadi nilai slider TIDAK terlihat. Dugaan: slider AppleDisplay bicara
lewat kunci linear yang oleh 0.9.7 sengaja diabaikan. **0.10.5-lab**: kunci linear diikuti bila nilainya BERUBAH (65536
berulang tetap diabaikan), 80 perubahan pertama dicatat ("(changed)"), "not ours" dicatat sampai 40. Terpasang, VM lab boot
normal; belum teruji di panel. Kalau log tetap tanpa "(changed)", slider tidak memanggil kernel sama sekali (cari jalur lain).
Cadangan 0.10.4: `/Library/XeGfx/backup-xegfxintelfb-20261128-173802`.

**28 Nov 17:46, slider (lanjutan):** sesi 17:39 dengan 0.10.5-lab: slider tetap tidak bekerja dan TIDAK ADA panggilan kernel
saat digeser (tak ada "(changed)"). Sebab yang ditemukan di kode: `getAttributeForConnection(kConnectionFlags)` dan
`getAppleSense` hanya melaporkan "built-in + TFT" bila PWM menyala (`xifbBlFreq()`), jadi dengan kecerahan AUX panel tetap
AppleDisplay (IODisplayConnectFlags 0) dan bukan AppleBacklightDisplay, padahal slider macOS memakai jalur
AppleBacklightDisplay (di laptop samwu07 datang sebagai brightness-probe). **0.10.6-lab**: kedua pemeriksaan memakai
`xifbBlGet() >= 0` (PWM atau AUX). Terpasang, VM lab boot normal; belum teruji di panel. Harapan di log: display jadi
AppleBacklightDisplay dan "brightness-probe = N" saat slider digeser. Cadangan 0.10.5: `/Library/XeGfx/backup-xegfxintelfb-20261128-174539`.

**28 Nov 17:48-18:03, slider bekerja; tiga laporan pengguna:** sesi 17:48 dengan 0.10.6-lab: display jadi
AppleBacklightDisplay, slider BEKERJA (76 "brightness-probe = N").
1. *Kecerahan kembali penuh tiap boot/login.* Log: setelah level dipasang, datang `brightness = 1024` lalu
   `brightness-probe = 1024` (tiga kali) = CoreBrightness memulihkan anggapannya sendiri (selalu 100%). **0.10.7-lab**:
   level disimpan di NVRAM (`xeintelfb-brightness`, 2 byte, 3 dtk setelah perubahan terakhir) dan dipasang lagi di `start()`
   (`debug.xeintelfb_brightness_restored`=1); kunci `brightness` tidak diikuti (kecuali 0 = redup saat layar tidur, nilai
   berikutnya mengembalikan level), dan `brightness-probe` maksimum dalam 1,5 dtk setelah `brightness` maksimum diabaikan;
   catatan level di IODisplayParameters ikut diperbarui. `guest-desktop-on.sh` tidak menimpa level yang dipulihkan driver.
   Belum teruji di panel; belum diketahui apakah NVRAM VM menyimpan variabel ini antar-sesi (lihat "saved in NVRAM" / "restored").
2. *Restart dari dalam macOS: driver tidak aktif.* Host hanya memuat driver sekali. `igpu-lab.sh` kini menaruh penanda
   `/var/run/igpu-lab-loaded` (terbukti hilang tiap boot) dan tiap 10 dtk memeriksanya; kalau hilang, `guest-test.sh` +
   `guest-desktop-on.sh` dijalankan lagi (log `guest-test-rebootN.log`). BELUM teruji dengan passthrough: memuat XeGfx di GPU
   yang tidak di-reset host adalah hal baru.
3. *Artefak saat menutup jendela (bukan saat menggeser), wsmark off.* Belum ada data; laporan sesi itu tidak menunjukkan
   kegagalan frame. Muncul bersamaan dengan panel dilaporkan built-in (0.10.6), tapi hubungan itu belum diuji.
Cadangan 0.10.6: `/Library/XeGfx/backup-xegfxintelfb-20261128-180155`.

**28 Nov 18:05, sesi 0.10.7-lab (4 menit, tanpa Restart):** pemulihan 100% CoreBrightness kini diabaikan (log "not followed");
"level 307 saved in NVRAM" (30% dari desktop-on); apakah terbaca lagi di boot berikut belum diketahui ("restored from NVRAM").
Muat-ulang driver setelah Restart belum dicoba pengguna. Artefak tutup-jendela menurut pengguna: piksel acak, sekitar 1/8
luas jendela, hilang sendiri setelah beberapa lama; wsmark off, iop_fail 0, copy_skip 0. Dugaan (belum diuji): salinan
snapshot per wilayah (barrier-region) atau cache pin. Alat: `gfx tutup` (4 tahap: default, tanpa region, tanpa pin, tunggu
semua = live 8; jawaban tercatat di gfx-history.log). Konfirmasi sesi kini menerima YA/Y/y.

**28 Nov 18:15-18:27, tiga hal TERBUKTI + default baru:** sesi 18:14 dengan 0.10.7-lab (8 menit, satu Restart dari macOS):
- Kecerahan diingat: "level 307 of 1024 restored from NVRAM" di boot pertama dan lagi setelah Restart. SELESAI.
- Restart dari macOS: host mendeteksi (18:21:40), `guest-test` 0 1 1 1 1 1 1 1, mtlprobe 0, desktop-on SELESAI. SELESAI.
- `gfx tutup`: 1-bawaan (live 0) artefak=y; 2-tanpa-region t; 3-tanpa-pin t; 4-tunggu-semua (live 8) t. Pengguna: tahap 4
  "paling bagus dan smooth". Satu sampel per tahap, jadi penyebab pastinya belum terbukti.
- **Default lab sekarang xe-live 8** (plugin menunggu semua command buffer): dipasang `guest-desktop-on.sh` tiap sesi
  (`XELIVE=0` untuk bawaan plugin) dan oleh `gfx normal`.
- **0.10.8-lab**: level kecerahan disimpan apa adanya (`gAuxLevel`), karena pembulatan nits membuatnya turun 307 -> 305 -> 302
  dalam tiga boot. Terpasang, VM lab boot normal. Cadangan 0.10.7: `/Library/XeGfx/backup-xegfxintelfb-20261128-182455`.

**28 Nov 18:30-18:45, autostart guest + teks boot + dokumentasi:**
- Informasi pengguna: pilihan resolusi di System Settings hilang sejak panel built-in (0.10.6); tidak diperbaiki, `dispmode` tetap ada.
- **Autostart**: LaunchDaemon `lab.igpu.autostart` menjalankan `/Library/XeGfx/lab/autostart.sh` saat boot: memuat XgFbMove,
  XeGfx stage 1-7, lalu `guest-desktop-on.sh`, tanpa menunggu SSH host. Status di `/var/run/igpu-lab-auto`
  (running / done / skipped: sebab / failed: sebab); `igpu-lab.sh` (`load_guest`) menunggu saat running, tidak memuat saat
  done/failed, dan memakai cara lama (SSH) saat skipped atau tanpa status. Pengaman: `autostart-off`, Safe Mode, tanpa iGPU,
  user sudah login, boot-arg `-igpunoauto` (image `OpenCore-lab-noauto.qcow2`, dipakai otomatis untuk `nodriver` dan `run`),
  dan `autostart-pending` (percobaan yang tidak selesai membuat boot berikutnya dilewati sekali). Teruji hanya di mode
  jendela ("skipped: tidak ada iGPU"); jalur passthrough BELUM teruji. WindowServer tetap harus di-restart sekali, jadi
  layar login masih gelap sebentar; yang hilang hanya waktu tunggu SSH dan diagnostik.
- `guest-desktop-on.sh`: `log show` (klog) dimatikan secara default (`SLOWLOG=1` untuk menyalakan), tiap panggilan makan detik.
- **Teks boot**: `UEFI/Output/UIScale` = 2 di `config-lab.plist` (varian jendela tetap 1). Verbose (`-v`) memang sudah aktif.
- Folder proyek kini memuat semua skrip, sumber dan konfigurasi (`salin-dari-lab.sh`, `DAFTAR-BERKAS.txt`), bagian 3-6 diperbarui.

**28 Nov 18:42-18:55, hasil uji autostart + teks boot:** sesi 18:42 (78 dtk):
- AUTOSTART TERBUKTI dengan passthrough: guest "running" 18:43:22, stage 1-7 dalam 2 dtk, "done" 18:43:53 (total 31 dtk
  termasuk 13 dtk tidur setelah restart WindowServer); host mencatat "dimuat sendiri oleh macOS". Dari QEMU mulai sampai
  selesai ~58 dtk (sebelumnya ~70). Pengguna tetap merasa layar login menunggu lama.
- Sisa waktu itu struktural: boot ~22 dtk, WindowServer pertama + tunggu display0 ~5 dtk, langkah desktop-on sebelum restart
  ~10 dtk, restart WindowServer ~5 dtk. Diagnostik sebelum restart (kmutil showloaded, dmesg, ioreg) kini dilewati
  (`SLOWLOG=1` menyalakannya), hematnya hanya ~1 dtk. Menghilangkan layar login "jalur CPU" butuh driver termuat SEBELUM
  WindowServer pertama start; XeGfx tidak punya boot-arg untuk itu (kext dimuat `kmutil load`, stage lewat sysctl).
- TEKS BOOT: UIScale 2 tidak mengubah teks verbose. Menurut sumber XNU (`pe_init.c`, `video_console.c`), skala HiDPI hanya
  dipakai untuk logo/progress; font konsol teks tetap 8x16. Teks hanya bisa lebih besar kalau mode panel firmware diturunkan,
  dan itu juga menurunkan resolusi desktop macOS (XeGfx memakai mode firmware). UIScale dikembalikan ke 0. Tidak dikerjakan.

**28 Nov 19:00-19:20, laporan ke upstream + repo publik (atas permintaan pengguna):**
- Repo publik: https://github.com/zdienos/zenbook-ux3405ma-macos-igpu-passthrough (akun GitHub pengguna, `zdienos`).
  Isinya dibuat oleh `./buat-repo-publik.sh` ke `publik/` (repo git tersendiri): salinan yang sudah DIBERSIHKAN dari nomor
  seri/MLB/ROM/UUID SMBIOS, alamat MAC, kunci OSK, nama user guest, dan path rumah; skrip berhenti kalau masih ada yang
  tersisa. README berbahasa Inggris, LICENSE BSD-2, NOTICE. Memperbarui: `./salin-dari-lab.sh && ./buat-repo-publik.sh`, lalu
  `git -C publik add -A && git -C publik commit && git -C publik push`.
- Commit memakai nama `zdienos` dan alamat noreply GitHub (bukan email pribadi).
- Laporan: watchthelight-labs/WTLIntelGfx issue #24 (laporan 155H lewat passthrough, 5 temuan) dan PR #25 (kursor hardware:
  `curSetup()` dipecah jadi `curAlloc()` + `curArm()`, di-port ke `main` upstream 861757f, hanya diuji kompilasi di sana;
  cabang `xeintelfb-cursor-late-arm` di fork `zdienos/WTLIntelGfx`). samwu07/xegfx-thinkbook14plus-mtl issue #7 (margin
  XgFbMove, kecerahan DP AUX, catatan wsmark dan artefak tutup-jendela).
- Belum dikirim: patch QEMU (`x-igd-lpc` di q35) ke milis QEMU, patch VfioIgdPkg ke repo-nya.

**28 Nov 19:30, suara Linux hilang setelah sesi:** KDE hanya menampilkan "Dummy Output". Kartu ALSA (`sof-hda-dsp`) dan driver
`sof-audio-pci-intel-mtl` sudah terpasang kembali dengan benar; yang salah profil kartu di WirePlumber = "off" (kartu muncul
lagi sebelum UCM siap). `systemctl --user restart wireplumber pipewire pipewire-pulse` langsung memulihkan sink Speaker, tanpa
reboot. `igpu-lab.sh` kini me-restart WirePlumber pengguna 12 dtk setelah display-manager dinyalakan lagi (belum teruji dalam
sesi). Pesan `cs35l41-hda ... Cannot Initialize Firmware. Error: -2` di dmesg host muncul setiap rebind; pengaruhnya ke suara
speaker belum diperiksa.

**28 Nov 19:20-19:30, suara speaker pelan setelah sesi (TERPECAHKAN untuk uji, belum teruji dalam sesi):** pengguna: setelah
reboot suara lebih besar daripada setelah sesi macOS. Sebab: dua penguat speaker Cirrus CS35L41 (SPI, `spi1-CSC3551:00-
cs35l41-hda.0/.1`) kehilangan firmware + penyetelan saat kartu suara hanya dilepas-pasang: "Unable to find firmware and
tuning ... reverting to dsp bypass", `FW EN: 0`. Boot normal: firmware `cirrus/cs35l41-dsp1-spk-prot-10431a63*`, "Calibration
applied", "Gain: 19", `FW EN: 1`. Uji `lab/uji-audio-rebind.sh` (dijalankan pengguna dengan sudo): A = lepas-pasang kartu saja
-> penguat kanan `FW EN: 0` (tereproduksi); B = lepas kartu, lepas-pasang kedua penguat di `/sys/bus/spi/drivers/cs35l41-hda`,
pasang kartu -> `FW EN: 1` di keduanya, pengguna mengonfirmasi suara sebesar setelah reboot. (Saat B, melepas penguat yang
sudah gagal memunculkan WARN kernel "IRQ sync failed to resume"; hasil akhirnya tetap benar.)
`igpu-lab.sh` kini melakukan urutan B saat mengembalikan suara (penguat dilepas-pasang selagi kartu belum terpasang), lalu
restart WirePlumber 12 dtk kemudian. Periksa setelah sesi: `journalctl -k -b | grep "FW EN"` harus berakhir `FW EN: 1` dua kali.
Perbaikan manual tanpa reboot: `sudo bash ~/VMs/macos/lab/uji-audio-rebind.sh`.

**28 Nov 19:45, kamera + rencana berikutnya:**
- KAMERA: webcam laptop (USB `3277:0055`, UVC) diteruskan ke macOS selama sesi lewat `usb-host` (`CAMERA=` di `igpu-lab.sh`,
  kosongkan untuk mematikan); node `/dev/bus/usb/...` di-chown ke pemilik lab lalu dikembalikan. Laporan guest punya bagian
  "kamera". BELUM teruji (tidak bisa diuji tanpa root/sesi).
- RENCANA BERIKUTNYA (belum dikerjakan, atas keputusan pengguna), urut saran:
  1. Lampu keyboard: `/sys/class/leds/asus::kbd_backlight` dinyalakan host saat sesi + perintah di guest lewat host.
  2. Suara di macOS: kartu suara virtual QEMU yang diputar PipeWire host (bukan passthrough HDA; macOS tak punya driver CS35L41).
  3. Bluetooth: Intel AX211 USB `8087:0033` lewat `usb-host` + IntelBluetoothFirmware/IntelBTPatcher 2.5.0 + BlueToolFixup 2.7.2
     dan dua kunci NVRAM (lihat `samwu/repo/bt/README.txt`); Bluetooth Linux mati selama sesi.
  4. Berbagi folder Linux-macOS; indikator baterai dari data Linux.
  Tidak disarankan: passthrough Wi-Fi CNVi `8086:7e40` (AirportItlwm, panic di ThinkBook; internet sudah lewat jaringan virtual)
  dan AirDrop/Handoff (butuh Wi-Fi + Bluetooth asli, hasil di ThinkBook setengah-setengah).

**28 Nov 19:28-19:55, hasil sesi: suara host + kamera:**
- SUARA HOST TERBUKTI dalam sesi: setelah sesi 19:28, `journalctl -k -b | grep "FW EN"` berakhir `FW EN: 1` dua kali (urutan
  lepas-pasang penguat di `igpu-lab.sh` bekerja).
- KAMERA lewat `usb-host` di xHCI virtual: macOS mengenalinya ("USB2.0 FHD UVC WebCam", UVC, 480 Mbps), Photo Booth
  menyalakan kamera (lampu hijau), tapi TANPA GAMBAR. Kamera memakai endpoint isokron high-bandwidth (sampai 3x980 byte per
  mikroframe); log guest: "hostPipeClearStall: unable to get pipe with endpoint address 129". Dugaan: transfer isokron lewat
  xHCI tiruan QEMU. Diubah: default kini `bus=ehci.0` (`CAMERA_BUS`), dan guest bisa meminta pindah tanpa mengakhiri sesi:
  `gfx kamera ehci|ehci-besar|xhci|off` menulis `lab-last/host-request`, host membacanya tiap 5 dtk dan menjalankan
  `device_del`/`device_add` di monitor QEMU (`ehci-besar` = `isobufs=32,isobsize=64`). BELUM teruji.
  Kalau semua gagal: pilihan berikutnya meneruskan seluruh pengendali xHCI host `00:14.0` (grup IOMMU bersama `00:14.2`),
  yang juga membawa Bluetooth dan port USB, tapi Linux kehilangan USB selama sesi.
- `load_guest` kini memasang `gfx` terbaru langsung ke guest (autostart memakai salinan skrip dari sesi sebelumnya).

**28 Nov 20:00, profil suara KDE tidak pulih otomatis:** setelah sesi 19:28 KDE kembali "Dummy Output" (penguat sudah benar,
`FW EN: 1`, tapi profil WirePlumber "off"). Restart WirePlumber otomatis TIDAK jalan: proses latar `setsid nohup ... sleep 12`
ikut dibunuh saat unit systemd pekerja (`systemd-run --collect`) selesai. Diganti timer `systemd-run --on-active=12` yang
menjalankan `systemctl --user restart wireplumber pipewire pipewire-pulse` sebagai pemilik lab. Belum teruji dalam sesi.

**28 Nov 19:37-20:10, hasil sesi: kamera di tiga jalur + suara KDE:**
- SUARA KDE pulih otomatis (timer systemd): WirePlumber di-restart 19:42:02, sink default kembali "Speaker". SELESAI.
- KAMERA: `ehci` dan `ehci-besar`: macOS mengenali, lampu nyala, tombol rekam Photo Booth aktif, tapi tanpa gambar dan hasil
  jepretan kosong. `xhci`: tombol rekam tidak aktif. Di semua jalur log guest hanya memuat "hostPipeClearStall: unable to get
  pipe with endpoint address 129"; qemu.log tanpa pesan usb-host. Kesimpulan: `usb-host` QEMU tidak mengalirkan video isokron
  kamera ini ke macOS, di xHCI maupun EHCI tiruan. Tidak ada jalur tiruan lain yang tersisa.
- Pilihan yang tersisa (BUTUH persetujuan pengguna, belum dikerjakan): meneruskan pengendali xHCI asli `00:14.0` (+ `00:14.2`
  di grup IOMMU yang sama) lewat VFIO. Linux kehilangan semua USB selama sesi; mouse USB jadi perangkat asli macOS; belum
  diketahui apakah macOS menjalankan xHCI Meteor Lake dan apakah pengendalinya kembali bersih ke Linux.

**28 Nov 20:15:** atas keputusan pengguna, penerusan kamera DIMATIKAN (`CAMERA` default kosong di `igpu-lab.sh`); kamera tetap
milik Linux selama sesi. Kodenya dibiarkan (`CAMERA=3277:0055`, `gfx kamera ...`) untuk dicoba lagi kelak. Passthrough xHCI
asli tidak dikerjakan.

**28 Nov 20:40, mulai EFI bare-metal untuk Zenbook ini (permintaan pengguna):** tujuan: USB installer OpenCore untuk memasang
macOS langsung di laptop ini (tanpa QEMU). Dasar: EFI ThinkBook samwu07 (`lab/xegfx/samwu/dl/EFI-CLEAN-07Y-public-*.zip`,
MacBookPro16,2, Cpuid1Data `55060a00`, kext Wi-Fi/BT/touchpad/XeGfx). Salinan kerja: `lab/efi-zenbook/EFI` (JANGAN dipublikasikan:
berisi nomor seri baru dari `macserial` dan ROM = MAC Wi-Fi). Sudah: AMFIPass diaktifkan, SMBIOS diisi. BELUM (menunggu
pengguna): salinan tabel ACPI host (`lab/acpi-host/`, butuh sudo) untuk membuat DSDT berpatch (C1-C10 di
`samwu/repo/acpi/README.txt`) dan MADT format VedCloud (APIC ID CPU boot = 32, 22 thread); penyesuaian SSDT khusus ThinkBook
(EC, PS2VIS), touchpad, jumlah port USB. Disk internal penuh terpakai Linux (tak ada partisi kosong): target instalasi yang
aman = SSD eksternal; menunggu keputusan pengguna. Tidak ada firmware yang di-flash; setelan BIOS mungkin perlu diubah.

**28 Nov 20:45-21:10, EFI bare-metal: tabel ACPI selesai, EFI tersusun (BELUM pernah di-boot):**
- Pengguna: target = laptop ini, SSD internal BARU yang akan dibeli (tafsiran saya: menggantikan SSD Linux; belum dikonfirmasi).
  Dump ACPI ada di `lab/acpi-host/` (JANGAN dipublikasikan: kode firmware ASUS, MSDM berisi kunci lisensi Windows).
- `lab/efi-zenbook/make_acpi_tables.py` = port Python dari `samwu/repo/acpi/make-acpi-tables.ps1` (dikerjakan subagen; tidak
  diuji terhadap tabel ThinkBook). Masukan: APIC ID CPU boot 32, 12 thread P (cpu 0-11), 12 port USB2 + 2 USB3, iasl 20260930.
  Hasil di `lab/efi-zenbook/acpi-out/`: `DSDT-UX3405-SCOPE.aml` (0 galat, 104 peringatan; C1-C10 semua diterapkan, C5 lewat
  perluasan port karena `_CRS` ada di `Scope (_SB.PC00)`, bukan langsung di `Device (PC00)`; rentang bus statis 0..0x3E) dan
  `APIC-UX3405-BSP0.aml` (466 byte, urutan APIC 32,33,16,17,24,25,40,41,48,49,56,57,0,2,...,14,64,66).
- Kemiripan dengan ThinkBook acuan: MADT asli 856 byte, APIC boot 32, port USB 12+2, `\_SB.PC00.LPCB.PS2K` ada (jadi
  SSDT-TB21LD-EC dan -PS2VIS dipakai apa adanya). EC asli = `LPCB.EC0`. Touchpad `\_SB.PC00.I2C1.ETPD` (ASUE120C, ELAN 04F3:32D8)
  di I2C #1 `8086:7e79`; VoodooI2C di EFI cocok lewat mask `0x7e788086&0xFFFCFFFF`. Ada perangkat PNP0C50 kedua `I2C0.TPL0`.
- `lab/efi-zenbook/EFI/OC/config.plist`: ACPI Add menunjuk dua tabel baru (aktif), ACPI Delete APIC = OemTableId "Notebook",
  panjang 856 (aktif); AMFIPass aktif; SMBIOS MacBookPro16,2 terisi. Cadangan sebelum ACPI: `config.plist.before-acpi`.
- PENTING: NVMe internal berada di belakang Intel VMD (`00:0e.0`, domain 10000); macOS tidak punya driver VMD, jadi VMD harus
  dimatikan di BIOS sebelum instalasi (setelan, bukan flash). Pengaruhnya ke boot CachyOS belum diperiksa.
- Installer: macOS 15.8.3 (15,3 GB) tersedia lewat `softwareupdate --list-full-installers` di VM; guest punya 130 GB kosong.
  Rencana: image disk 20 GB dipasang ke VM jendela, `createinstallmedia`, EFI disalin ke partisi EFI image, pengguna `dd` ke
  flashdisk >= 32 GB. MENUNGGU izin pengguna untuk mengunduh.
- Setelah macOS terpasang masih perlu: paket driver (`xegfx-drivers-*.zip`), XgFbMove margin, XeGfxIntelFB lab (kursor, kecerahan AUX).

**28 Nov 21:15, macOS VM dibuat ringan (permintaan pengguna):**
- `/usr/local/bin/ringan` di guest (sumber `lab/guest-tools/ringan`; `ringan batal` mengembalikan): Reduce transparency dan
  Reduce motion, animasi Dock/Launchpad/Mission Control/jendela/Quick Look/Finder dimatikan, minimize = scale, tanpa "recent
  apps". Berlaku PER USER: user baru harus menjalankan `ringan` sendiri. Terverifikasi terbaca untuk user lab.
- Sistem: `pmset -a sleep 0 disksleep 0 powernap 0 displaysleep 0` (sebelumnya sistem tidur setelah 1 menit dan layar setelah
  10 menit; XeGfx tidak punya suspend/resume, dan tidur layar dengan driver kita belum pernah diuji).
- Pembaruan otomatis macOS DIMATIKAN (`softwareupdate --schedule off`, AutomaticDownload/AutomaticallyInstallMacOSUpdates
  false): versi lain dari 15.8.3 belum teruji dengan driver. Jangan perbarui macOS tanpa snapshot disk dulu.
- Spotlight dibiarkan menyala. Belum dirasakan pengguna dalam sesi passthrough.

**28 Nov 21:30, reims-vgpu ditinjau, TIDAK dikerjakan (keputusan pengguna):** pengguna bertanya soal
github.com/toanhau/MacVMStudio-by-HauTranVN (pembungkus Windows, dibuat hari itu, paket biner; tidak relevan untuk Linux).
Proyek aslinya, steelbrain/reims-vgpu + metal2vulkan (GPU virtual: Metal guest -> Vulkan host, mendukung host Linux/KVM,
butuh kernel >= 7.2), bisa memberi macOS berakselerasi di jendela tanpa mematikan KDE, tapi untuk guest x86 hanya macOS 26.4+
dan Intel Arc di Linux belum ada di daftar uji mereka. Pengguna memutuskan tidak mencobanya. Jangan diusulkan lagi kecuali
ditanya, atau kalau mereka mendukung Sequoia.
Cek ulang 5 Des (pengguna menanyakan github.com/Nwflower/Reims-Go = aplikasi Windows untuk reims-vgpu, Apache-2.0, tidak relevan untuk host Linux): reims-vgpu masih macOS 26.4+ untuk guest x86; teruji Linux RTX 5080 + Radeon 780M, Windows Intel UHD 630; Intel Arc di Linux tetap belum diuji; kernel host kita 7.3.6 memenuhi syarat >= 7.2; butuh `/dev/udmabuf`.

**29 Nov 00:50, VM Ventura percobaan (permintaan pengguna, ingin tahu apakah lebih ringan):** folder `/home/USER/VMs/ventura/`,
terpisah dari lab. Isi: `BaseSystem.dmg/.img` (recovery Ventura, 678 MB, diunduh dengan `~/VMs/macos/fetch-macOS-v2.py -s
ventura`), `ventura.qcow2` (80 GB, kosong), `vars-ventura.fd` (salinan `OVMF_VARS_4M.fd`), `OpenCore-ventura.qcow2` (salinan
`OpenCore-lab-window.qcow2` dengan ScanPolicy 0, Timeout 8, boot-args `keepsyms=1 -v`; SMBIOS MacBookPro14,1 sama dengan lab,
jadi jangan login iCloud di keduanya), `start-ventura.sh` (QEMU lab, jendela GTK 1280x800, tanpa passthrough, SSH port 2225,
recovery terpasang selama berkas `.terpasang` belum ada atau `INSTALL=1`). Skrip lab menolak jalan selagi VM ini hidup.
Tanpa akselerasi GPU: driver XeGfx belum pernah diuji di Ventura. Instalasi macOS dilakukan pengguna di jendela.

**29 Nov 01:10, rujukan untuk EFI bare-metal (ditemukan pengguna):** github.com/ljh8686/hackintosh-zenbook-ux3402va = Zenbook 14
OLED UX3402VA (Raptor Lake i9-13900H, Iris Xe `8086:a7a0`, macOS 26.7.3) langsung di laptop. GPU-nya generasi lain (NootedGreen +
driver Tiger Lake Apple), TIDAK berlaku untuk Arc Meteor Lake kita. Yang relevan karena komponennya sama dengan UX3405MA:
touchpad `ASUE120C` (masalah mereka: `_CRS` memakai interupsi APIC IRQ 0x3B > 0x2F, harus diubah ke GPIO; masih diperbaiki),
suara ALC294 + CS35L41 (jalan dengan AppleALC 1.9.8 + SimpleHDA), AX211 (Wi-Fi jalan, Bluetooth tidak), MHelper (ASUS WMI:
kipas, lampu keyboard, batas pengisian), tidur/bangun tidak jalan (eDP tidak menyala lagi). Kecerahan mereka hanya peredupan
software; punya kita lewat DP AUX sungguhan. Lihat `config/config-redacted.plist` dan `docs/` mereka saat menyesuaikan
touchpad dan suara di `lab/efi-zenbook`.
- VM Ventura: pengguna sudah menjalankan instalasi sendiri di jendela (01:05, "sekitar 2 jam tersisa").

**29 Nov 02:20, VM Ventura terpasang:** macOS 13.7.8 (Darwin 22.6.0) sampai desktop; `.terpasang` dibuat (recovery tidak
dipasang lagi mulai start berikutnya). SSH: port 2225, user guest sama dengan lab, kunci `lab/id_lab` sudah dipasang
(kata sandi akun diberikan pengguna, tidak dicatat di sini). Ukuran tepat setelah setup (8 GB RAM VM): 454 proses, memori
terpakai 6,5 GB (1,4 GB wired), idle 97%. Belum dibandingkan dengan Sequoia pada keadaan yang sama; tanpa akselerasi GPU.

**29 Nov 06:15, VM Ventura: spek disamakan, uji "pasang VGA" = TIDAK BISA dengan paket yang ada:**
- `start-ventura.sh` kini 12 GB RAM, 8 vCPU (4 core x 2 thread) di P-core, model CPU sama dengan lab (berlaku start berikutnya).
  Di guest: kunci `lab/id_lab` dan sudoers NOPASSWD terpasang.
- Uji muat pustaka driver Metal (paket `xegfx-drivers-20261123`) di Ventura 13.7.8 lewat `perl -MDynaLoader`:
  `libdrm`, `libnvmtl_translate`, `libLLVM` termuat; `libvulkan_intel` termuat tapi dibangun untuk macOS 14.4+ (upstream
  WTLIntelGfx #10: shim futex ANV butuh fallback di bawah 14.4); **`NVMTLDriver` (plugin Metal, minos 15.0) membuat proses
  crash saat dimuat** (SIGBUS di dyld/objc, `KERN_PROTECTION_FAILURE`). Kext tidak punya batas versi di Mach-O, tapi
  XeGfxAccel memakai offset struktur privat IOAcceleratorFamily2/IOGraphics versi 15 (tidak diuji di 13).
- Kesimpulan: akselerasi di Ventura butuh membangun ulang dan mem-port plugin Metal + ANV ke macOS 13 (pekerjaan besar,
  hasil tak pasti). Berkas uji dihapus lagi dari guest. VM Ventura tetap digambar CPU.

**29 Nov 08:10, Ventura: tumpukan driver DIBANGUN ULANG untuk macOS 13, tahap "bisa dimuat" LULUS, belum ada akselerasi:**
- Semua ada di `/home/USER/VMs/ventura/build-notes/` (mulai dari `LOG.txt`; `patches/`, `metal-stack/` = pipeline samwu07
  yang disesuaikan, `orig-pipeline/` = aslinya). Dibangun di dalam guest Ventura: CLT 14.3 (SDK 13.3), MacPorts di
  `/opt/local` (llvm/clang 20), Rust; sumber di `~/src`, hasil di `~/src/xe-userland/prefix/lib` dan `~/src/XeGfx-build/`.
- Patch: `mesa-futex-ulock.patch` (futex lewat `__ulock_wait/wake` di bawah 14.4), `mesa-algorithm-include.patch`,
  `wtl-ventura.patch` (minos dari `XEGFX_MINOS`, `nvmtl_sdk_compat.h` berisi deklarasi Metal 14/15 yang tak ada di SDK 13),
  `wtl-ventura-kext.patch` (`-DNM_IOFAM_ENUM_PARAMS`: 7 metode IOAcceleratorFamily2 di 13 memakai parameter enum).
- Hasil uji di 13.7.8: `libdrm`, `libvulkan_intel`, `libnvmtl_translate`, `NVMTLDriver` (minos 13.0) semuanya termuat
  tanpa crash; 67 kelas plugin terbentuk; ANV lewat drm-shim tiruan bisa membuat device + compute pipeline untuk 7d55.
  Keempat kext (XeGfxAccel 0.9.6, XeGfxAGDC, XeGfxIntelFB 0.9.7, NMIntelFB) terkompilasi, 0 simbol tak terpecahkan.
  **Tidak ada kext yang dipasang/dimuat.** Terpasang di guest hanya `/Library/GPUBundles/{nvmtl,NVMTLDriver.bundle}`.
- BELUM diuji dan berisiko: XeGfxAccel memuat 24 ukuran kelas, vtable 270 slot, dan ~107 offset mentah hasil
  rekonstruksi dari Sequoia; IOAcceleratorFamily2 Ventura (475.40.6) terbukti berbeda (7 nama metode). Salah offset =
  kernel panic. Juga belum: XeGfx.kext (port i915) di kernel 13, protokol user-kernel akselerator versi 13, AIR bitcode
  metallib Ventura, `air-runtime`, jalur GL (GPUCompiler 31001 vs 32023). Nilai enum di `nvmtl_sdk_compat.h` dari ingatan.
- Langkah berikut kalau dilanjutkan: ukur ulang ukuran/vtable/offset terhadap kernel collection 13.7.8 (atau KDK 22H730),
  bangun XeGfx.kext, baru uji di sesi passthrough dengan disk Ventura (butuh skrip sesi sendiri; belum ada).

**29 Nov 10:30, Ventura tahap 2 (sisi kernel, tanpa GPU): tata letak cocok, kext ter-link, BELUM dipasang:**
- Diukur dari KDK Apple (15.8.1 24H32 dan 13.7.7 22H722; tidak ada KDK 13.7.8, versi kext-nya sama) dengan skrip sendiri
  `phase2/kabi.py`, `phase2/kfunc.py` (divalidasi: mereproduksi 24 ukuran Sequoia di header upstream). Hasil: 25 ukuran
  kelas sama, 21 pasangan vtable sama, 21 offset mentah dipakai sama di kedua versi, 1 belum jelas (`+0x20` pada objek
  di `IOAccelResource2+0xe0`). Tabel: `build-notes/ABI-TABLE.txt`. Tidak perlu patch baru selain `wtl-ventura-kext.patch`.
- XeGfx.kext 0.0.48 dipakai biner jadinya: 1 simbol (`_PE_parse_boot_arg_str`) tidak diekspor kernel 13 -> kext kecil
  `XgCompat13` (`phase2/xgcompat/`) + satu entri `OSBundleLibraries`. Enam kext (XgCompat13, XeGfx, XeGfxAccel 0.9.6,
  XeGfxAGDC, XeGfxIntelFB 0.10.8-lab, XgFbMove) ter-link ke berkas koleksi percobaan (`kmutil create`, exit 0).
- Metallib sistem Ventura terbaca penerjemah (CoreDisplay 4/4, SkyLight 54/54, QuartzCore 125/128); air-runtime (libLLVM 20)
  sudah di dalam bundle plugin. Nilai enum `nvmtl_sdk_compat.h` dicek terhadap SDK 15: benar semua.
- Snapshot `pra-kext` di `ventura.qcow2` + `build-notes/vars-ventura.fd.pra-kext`. Pemasangan kext ke AuxKC guest
  (`bash ~/metal-stack/phase2/kext-install.sh install`) dibiarkan sebagai langkah manual; menunggu pengguna menjalankannya
  sendiri di Terminal Ventura. Kembali: `qemu-img snapshot -a pra-kext` + salin balik vars (VM mati).
- Rencana sesi passthrough Ventura: `build-notes/SESSION-PLAN.txt` (draf; butuh overlay sesi, image OpenCore sendiri
  dengan boot-args AMFI/serial, port/MAC/log terpisah). Belum ada skripnya. Perkiraan (bukan ukuran): panic di sesi
  pertama ~50%, desktop berakselerasi tanpa perbaikan ~10-15%.

**29 Nov 11:10, Ventura tahap 3: berkas sesi passthrough disiapkan, BELUM PERNAH DIJALANKAN:**
- `/home/USER/VMs/ventura/igpu-ventura.sh`: turunan `lab/igpu-lab.sh` (dibuat `build-notes/make-igpu-ventura.py`, beda di
  `build-notes/igpu-ventura-vs-lab.txt`). Jalur lepas/kembalikan iGPU, KDE, suara, deadman sama dengan lab. Beda: disk
  `ventura.qcow2` dipakai langsung (tanpa overlay; pengaman = snapshot qcow2), SSH 2225, unit `igpu-ventura`, log di
  `ventura/logs/latest/`, mode baru `first` (kext dimuat satu langkah per SSH, WindowServer tidak dipindah, kembali ke
  KDE setelah 20 menit). `preflight` lulus.
- `update-oc-ventura.sh` -> `OpenCore-ventura-pt.qcow2` dan `-noauto` (boot-args lab; ScanPolicy 0, Timeout 2).
- Sisi guest: `ventura/guest/` (di guest `~/ventura-session-stage/`), `install-session-files.sh` belum dijalankan;
  LaunchDaemon autostart tidak dipasang.
- Urutan untuk pengguna: `build-notes/FIRST-SESSION.txt` (pasang kext -> restart -> install-session-files -> matikan VM
  -> snapshot `pra-sesi1` -> `sudo ~/VMs/ventura/igpu-ventura.sh first`). "cek log ventura" = baca `ventura/logs/latest/`.
- Belum jelas: shutdown guest tanpa XeGfx (lab pernah reset host sekali, 27 Nov 23:15); sudo mungkin minta kata sandi.

**29 Nov 12:53, sesi `first` Ventura ke-1 (dijalankan pengguna): berhenti di langkah 2, kext belum terpasang:**
- Jalur host lolos: lepas iGPU, boot Ventura dengan iGPU terpasang (SSH 21 dtk), guest di-Shut Down pengguna TANPA driver,
  iGPU kembali ke i915, KDE kembali (total 98 dtk, tidak ada reset host).
- `kmutil load -b org.local.XgCompat13` rc 71 (tidak ditemukan): pengguna menjalankan `kext-install.sh` tanpa argumen
  `install` (= hanya status), jadi AuxKC masih yang lama. Langkah `baseline` salah melapor "enam kext ada" (status pipa
  diambil dari `cut`); diperbaiki di `ventura/guest/first-step.sh`, kini menolak dengan benar.
- Layar sesi tanpa driver = mode GOP panel 2880x1800 tanpa HiDPI (teks kecil, tak bisa diganti dari macOS); 1280x800
  hanya ada di VM jendela. Belum diuji apakah GOP IGD menawarkan mode lain.

**29 Nov 13:01, sesi `first` Ventura ke-2 (kext terpasang): PANIC guest di stage 4:**
- Lolos: baseline, XgCompat13, XgFbMove, XeGfx termuat, stage 1-3. XeGfxIntelFB/AGDC aktif (kecerahan tersimpan di NVRAM).
- Stage 4: firmware GuC `mtl_guc_70.bin` 70.53.0 termuat, lalu page fault (tulis) di `XeGfx _ct_write+0x4f` <-
  `intel_guc_ct_send` <- `register_context` <- `intel_guc_submission_enable` <- `intel_gt_init_hw`. CR2 tepat satu
  halaman setelah RBX (0x...f77000 vs 0x...f76000): menulis melewati pemetaan buffer CT. Sebelumnya tercatat
  "stolen memory base 0x0, size 0x0" (belum dibandingkan dengan sesi Sequoia).
- Guest berhenti di "Waiting for remote debugger" (debug=0x100); host di-reboot pengguna (log host berhenti 13:02:01).
  Disk lolos `qemu-img check`. Snapshot `pra-sesi2` (kext terpasang, setelah panic).
- `igpu-ventura.sh` ditambah penjaga panic (serial.log memuat `panic(cpu` -> sesi diakhiri lewat `$STATE/stop`, SSH
  dihentikan); cadangan `build-notes/igpu-ventura.sh.sebelum-panicwatch`. Belum teruji.
- Analisis penyebab + perbaikan: sedang dikerjakan (tahap 4).

**29 Nov ~15:00, Ventura tahap 4: penyebab panic stage 4 + perbaikan (terbangun, BELUM pernah dijalankan):**
- Log Ventura sampai titik panic sama baris demi baris dengan sesi Sequoia yang baik (`lab/logs/20261128-211807`),
  termasuk "stolen memory base 0x0" (normal). Sequoia lanjut "GUC: submission enabled"; Ventura panic.
- Mekanisme (terbukti dari baris panic + sumber XNU): `vmap()` XeGfx memetakan halaman lewat IOMemoryDescriptor fisik
  multi-rentang; IOKit hanya memasukkan satu halaman per rentang saat pemetaan, sisanya menunggu fault. Halaman ke-1
  buffer CT GuC pertama kali disentuh `_ct_write` di bawah spinlock; `vm_fault()` menolak fault saat preemption level
  != 0 ("PL: 1, VF: 5") -> panic. Kenapa Sequoia tidak kena: dugaan (urutan halaman fisik berbeda), tidak diukur.
  Bug laten di shim XeGfx upstream; layak dilaporkan.
- Perbaikan: XgCompat13 1.1.0 membungkus `createMappingInTask` dan menyentuh tiap halaman sekali di konteks thread;
  impor XeGfx dialihkan lewat penggantian nama simbol (`phase4/patch-import.py`, 16 byte, tanpa ubah kode). Hasil di
  guest `~/src/XeGfx-build/kexts/XeGfx13-v11`; `kext-install.sh install` kini memakai pasangan itu. Uji-diri aman:
  `sysctl debug.xgcompat13_selftest` (harap `1 0 1 | ... 1 1 1`). `first-step.sh` menolak versi 1.0.0.
- Sampingan: `printf` kernel 13 tidak mengenal `%j` (log XeGfx tampil "0xjx").
- Langkah pengguna: `build-notes/FIRST-SESSION.txt` bagian atas (install ulang -> restart -> selftest -> matikan ->
  snapshot `pra-sesi3` -> `first`).

**29 Nov 13:25, sesi `first` Ventura ke-3: berhenti aman di langkah 2, perbaikan 1.1.0 TIDAK bekerja:**
- Uji-diri di guest: kernel `1 0 1` (dugaan penyebab terbukti), lewat pembungkus XgCompat13 1.1.0 tetap `1 0 1`
  ("1 page(s) STILL not entered after the touch"). Tidak ada driver inti yang dimuat, tidak ada panic; sesi 15 menit,
  pengguna Shut Down, KDE kembali normal.
- Pengguna melihat slider kecerahan bekerja di Ventura = XeGfxIntelFB 0.10.8 (framebuffer + AUX) jalan di kernel 13.
  Itu belum akselerasi (XeGfx/XeGfxAccel belum lewat stage 4).
- Tahap 5: pembungkus baru (rencana: pecah rentang jadi per-halaman atau wireRange), versi 1.2.0.

**29 Nov ~14:30, Ventura tahap 5: XgCompat13 1.2.0 terbangun, belum dimuat:**
- Kenapa 1.1.0 gagal (terbukti dari disassembly): sentuhan `__sync_fetch_and_or(page, 0)` dioptimalkan kompiler menjadi
  `lock orl $0,(%rsp)`; halamannya tidak pernah diakses. Memecah rentang jadi per-halaman tidak berguna
  (`getPhysicalSegment` menggabungkannya lagi).
- 1.2.0: sentuhan lewat inline asm (build memeriksa disassembly), verifikasi `pmap_find_phys` tiap halaman, cadangan
  `IOMemoryMap::wireRange`. Uji-diri 3+1+5 halaman + tulis di bawah IOSimpleLock. `kext-install.sh` (ada bug bash 3.2,
  diperbaiki) memakai `XeGfx13-v12`; `first-step.sh` menolak 1.0.x/1.1.x.
- Menunggu pengguna: install -> restart -> `sysctl -n debug.xgcompat13_selftest` (harap `v1.2.0 PASS ... wrapper: 1 x9`)
  -> matikan -> snapshot `pra-sesi4` -> `first`.

**29 Nov 13:54, sesi `first` Ventura ke-4: SEMUA 14 langkah LOLOS (XgCompat13 1.2.0):**
- Uji-diri `v1.2.0 PASS` (jendela dan sesi). Stage 1-7 ok; pembungkus mencatat halaman yang memang belum dipetakan di
  stage 7 (mis. 8 rentang, 8 halaman) tanpa panic.
- `xgprobe` exit 0: i915 1.6.0, 0x7d55, ring render + copy membaca balik nilai benar.
- `mtlprobe` exit 0 di 13.7.8: "Intel Meteor Lake Xe-LPG", compute 0 dari 1024 salah, draw 512 piksel hijau.
  = Metal lewat plugin + ANV + XeGfx bekerja di Ventura pada GPU asli. WindowServer BELUM dipindah (mode `first`).
- Diakhiri tombol power, KDE kembali normal. Snapshot sebelum sesi: `pra-sesi4`.
- Berikutnya: tinjau jalur mode `session` (guest-desktop-on.sh versi Ventura) sebelum percobaan desktop berakselerasi.

**29 Nov ~15:30, Ventura tahap 6: mode `session` disiapkan (belum dijalankan):**
- Log sesi 4 dibanding sesi Sequoia yang baik: baris errno ioctl, TSENS, "framebuffer count = 0" sama (normal).
  Pembungkus mencatat 16 pemetaan dengan halaman belum dipetakan (terbesar 821 rentang / 1270 halaman), semua beres.
  Tidak terjelaskan: SSH ke guest tidak menjawab di akhir sesi 4 (log akhir kosong; guest dimatikan lewat powerdown).
- Baru: langkah `gpupass` (metallib CoreDisplay diterjemahkan + 3 pipeline WindowServer dibangun di GPU) sebagai gerbang
  sebelum desktop dipindah; `guest-test.sh` menolak XgCompat13 < 1.2.0 dan menyalakan `DisplayResolutionEnabled`;
  `guest-desktop-on.sh` menutup dengan baris "WindowServer di GPU: ya/TIDAK/BELUM JELAS" (masuk host.log); penjaga
  panic aktif di semua mode. Beda skrip guest vs lab: `build-notes/guest-vs-lab.txt`.
- Snapshot `pra-sesi5`. Perintah: `sudo SESSION_MAX=1200 ~/VMs/ventura/igpu-ventura.sh session`.

**29 Nov 14:12, sesi `session` Ventura ke-1: WindowServer sampai ke GPU, lalu crash berulang; tanpa panic:**
- guest-test lolos (stage 1-7, mtlprobe + gpupass), desktop-on dijalankan, penghitung frame 4 -> 12.
- Crash A (di GPU): QuartzCore `create_fragment_shader` abort, COREANIMATION code 7: "function=fixed_frag_lph_cph ...
  native emitter: unsupported global initializer ... @__air_sampler_state for struct.metal::sampler". Penerjemah shader
  belum mengenal bentuk sampler AIR Ventura (sama dengan 3 dari 128 fungsi QuartzCore yang ditolak di uji luring tahap 2).
- Crash B (setelah penjaga menulis -WindowServer): assert di CoreDisplay `CoreDisplay_CreateDisplayForCGXDisplayDevice`
  tiap 10 dtk -> jalur CPU cadangan TIDAK bekerja di 13 selama sysctl nvaccelfb/iop/agdc menyala; layar hitam permanen.
- nvmtl.log tidak memuat baris dari WindowServer (tidak bisa menulis /tmp/nvmtl.log di 13?).
- Pengguna menekan tombol power; KDE kembali normal (178 dtk total). Tahap 7: perbaiki penerjemah, cadangan, log.

**29 Nov ~18:00, Ventura tahap 7: penerjemah sampler + penjaga reboot (hanya penerjemah yang terbukti, luring):**
- Bentuk sampler Ventura (metal 31001): objek global `%struct.metal::sampler { @__air_sampler_state }` + select/gep/load;
  macOS 15 langsung memakai handle. Perbaikan: pass kanonisasi teks `ventura_sampler::canon` di pembungkus penerjemah
  (`patches/ventura_sampler.rs`, `patches/wtl-ventura-translator.patch`), 2 uji unit lolos.
- Sensus luring 128 metallib Ventura: OK 3408 -> 3413 (5 yang diperbaiki = 3 QuartzCore `fixed_frag_*` + 2 SceneKit),
  tanpa regresi. Jalur desktop: QuartzCore 128/128, CoreDisplay 4/4, SkyLight 54/54, CoreImage default 58/58,
  RenderBox 46/47. 136 penolakan tersisa di pustaka non-desktop (MTLReplayer, CoreRE, MPS...), MPS/Espresso hanya
  disampel. Hasil: `build-notes/guest-logs/census/`.
- Crash B: CoreDisplay 13 assert "Failed to create MetalDevice" begitu XeGfxAccel memegang framebuffer; tidak ada jalur
  CPU dalam boot yang sama. Penjaga kini: tanda `/Library/XeGfx/lab/gpu-desktop-failed` + reboot guest -> login CPU.
- Gerbang baru `caprobe` (fungsi QuartzCore `fixed_frag_*` lewat newFunctionWithName:constantValues: di GPU);
  /tmp/nvmtl.log dibuat root 0666 supaya WindowServer bisa menulis. Semua ini belum pernah jalan di GPU.
- Terpasang di guest: `libnvmtl_translate.dylib` baru (lama disimpan `.pre-sampler`). Snapshot `pra-sesi6`.

**29 Nov 17:37, sesi `session` Ventura ke-2: DESKTOP VENTURA BERAKSELERASI (pertama kali):**
- host.log: "WindowServer di GPU: ya (21 frame lewat akselerator dalam 14 dtk)". nvmtl.log: WindowServer (pid 868)
  allow-listed, frame 6-9 ms rata-rata saat aktif. system_profiler: Metal Supported, 2880x1800, "UI Looks like 1440 x 900
  @ 120 Hz". Tidak ada crash WindowServer baru, tidak ada panic. Pengguna Shut Down setelah ~3 menit pakai; KDE kembali.
- Tumpukan yang jalan: macOS 13.7.8, XgCompat13 1.2.0, XeGfx 0.0.48 (impor dialihkan), XeGfxAccel 0.9.6 (+patch enum),
  XeGfxAGDC, XeGfxIntelFB 0.10.8-lab, XgFbMove, plugin NVMTLDriver + ANV + penerjemah (pass sampler Ventura) minos 13.0.
- CACAT GERBANG (belum diperbaiki): `caprobe` selalu gagal "the plugin gave no device" (proses caprobe tidak masuk
  daftar izin plugin; mtlprobe masuk), dan host tetap menjalankan desktop-on karena `grep 'mtlprobe exit 0'` cocok
  dengan baris "gpupass: mtlprobe exit 0, ...". Jadi gerbang gpupass/caprobe saat ini tidak menahan apa pun, dan
  `first` berakhir GAGAL di langkah 14 walau sebenarnya sehat. Perbaiki keduanya bersamaan (jangan hanya grep-nya,
  nanti `session` tertahan).
- Belum: autostart guest, perintah singkat ala `macos`, uji pakai lama (default SESSION_MAX 8 jam), wsmark/xe-live
  seperti lab, perbandingan ringan-tidaknya dengan Sequoia.

**29 Nov ~18:15, kesan pengguna di sesi Ventura berakselerasi:** geser jendela aman, sama ringannya dengan Sequoia,
tidak ada artefak, slider kecerahan berfungsi. Perbaikan gerbang (caprobe + grep host) sedang dikerjakan (tahap 8).

**29 Nov ~19:00, Ventura tahap 8: gerbang diperbaiki (belum jalan di GPU):**
- Aturan izin plugin (`plugin/NVMTLDevice.m`, `nvmtl_process_is_allowed`): env `NVMTL_ENABLE`, atau nama proses
  `mtlprobe`/`nvmtltest`/`nvmtlrender`, atau `/Library/GPUBundles/nvmtl-allow.txt`. caprobe kini memakai `NVMTL_ENABLE=1`.
- `guest-test.sh` menutup dengan satu baris `GERBANG-DESKTOP: LOLOS|GAGAL (...)`; host mencocokkan baris utuh.
  Gerbang `session` = mtlprobe + 3 pipeline CoreDisplay; caprobe hanya informasi (langkah 15 di `first`) sampai terbukti.
- Snapshot `jalan-akselerasi` = keadaan disk yang terbukti berakselerasi (+ skrip tahap 8).

**29 Nov 18:07, sesi `session` Ventura ke-3: berakselerasi lagi, gerbang tahap 8 terbukti di GPU:**
- host.log: "Gerbang desktop: GERBANG-DESKTOP: LOLOS", "WindowServer di GPU: ya (22 frame dalam 8 dtk)".
- caprobe dengan `NVMTL_ENABLE=1`: exit 0, "9 created, 0 failed" (`fixed_frag_*`) -> boleh dinaikkan jadi gerbang.
- Tanpa crash WindowServer baru, tanpa panic, tanpa penolakan shader di nvmtl.log. Shut Down normal (313 dtk).

**29 Nov ~18:30:** perintah `ventura` dibuat (`~/.local/bin/ventura`, salinan `ventura/build-notes/ventura.perintah`):
`ventura` = sesi berakselerasi, `ventura first|nodriver|jendela|cek|log`. Autostart guest Ventura: sedang dikerjakan (tahap 9).

**29 Nov ~19:45, Ventura tahap 9: autostart guest TERPASANG dan AKTIF (belum pernah jalan di GPU):**
- `guest/guest-tools/autostart.sh` (LaunchDaemon `lab.igpu.autostart`) menjalankan `guest-test.sh` (batas 240 dtk) lalu,
  hanya bila ada baris utuh `GERBANG-DESKTOP: LOLOS`, `guest-desktop-on.sh` (150 dtk). Status di `/var/run/igpu-lab-auto`
  (`skipped:`/`running`/`done`/`failed:`). Gagal/macet -> `autostart-blocked` (bertahan lintas boot, hanya host yang
  menghapus di awal sesi baru) -> login CPU, tanpa boot loop. Tanda `gpu-desktop-failed` dan `-igpunoauto` dihormati.
- Host (`igpu-ventura.sh`): mengirim juga `guest-test.sh`; mencatat "Autostart macOS: <status> | GERBANG-DESKTOP: ...".
- Nyalakan/matikan di guest: `bash ~/ventura-session-stage/install-session-files.sh autostart on|off|status`.
- Teruji di jendela: daemon jalan saat boot, "skipped: tidak ada iGPU", waktu boot tak berubah; 9 cabang lolos simulasi.
- Sampingan: pemilih OpenCore image jendela dua kali diam tanpa hitung mundur setelah reboot guest (belum diselidiki).
- Snapshot `pra-autostart-gpu` (autostart aktif, sebelum uji GPU); `jalan-akselerasi` = sebelum tahap 9.

**29 Nov ~20:00:** atas permintaan pengguna SEMUA snapshot `ventura.qcow2` dihapus (pra-kext ... pra-autostart-gpu)
beserta cadangan vars-nya; berkas 92,7 -> 72 GB. Tidak ada titik kembali lagi untuk disk Ventura; buat snapshot baru
(`qemu-img snapshot -c`, VM mati) sebelum perubahan berisiko berikutnya.

**29 Nov ~20:20:** salinan pekerjaan port Ventura ada di folder ini: `ventura-port/` (build-notes: LOG.txt, patches,
metal-stack, ABI-TABLE, FIRST-SESSION; guest/; igpu-ventura.sh; update-oc-ventura.sh; start-ventura.sh; perintah
`ventura`). Sumber aslinya `~/VMs/ventura/`; perbarui dengan `rsync -a --delete ~/VMs/ventura/{build-notes,guest} ventura-port/`.
Belum masuk repo publik dan belum dilaporkan ke upstream (menunggu keputusan pengguna).

**29 Nov ~21:00, port Ventura dipublikasikan dan dilaporkan:**
- Repo publik: folder `ventura/` (README Inggris dari `ventura-README.md`, patches, metal-stack, host, guest, docs;
  tanpa log sesi mentah), commit 2b7b938 + tautan laporan. `buat-repo-publik.sh` diperluas (sumber `ventura-port/`,
  penyaring nama host/pengguna dan kata-kata alur kerja). Sebelum ekspor: `rsync` ulang `ventura-port/` dari `~/VMs/ventura/`.
- Upstream WTLIntelGfx: #26 (bug `vmap()`: halaman tak dipetakan, panic di bawah spinlock) dan #27 (laporan macOS
  13.7.8 + perubahan yang dibutuhkan; menyinggung #7 dan #10). Tanpa atribusi AI. Menunggu tanggapan.

**29 Nov ~21:30, biner Ventura diselamatkan keluar dari VM:**
- `ventura-port/biner/`: `ventura-13.7.8-xegfx-biner.tar.xz` (51 MB, 41 berkas: 6 kext, /Library/GPUBundles, alat),
  `pasang-biner.sh` (dijalankan di guest: `periksa` teruji = 0 berbeda dari yang terpasang; `pasang` BELUM pernah
  dijalankan), `guest/`, `SHA256SUMS`, README. Itu juga repo git sendiri -> github.com/zdienos/ventura-xegfx-biner
  (PRIVAT, pilihan pengguna; jangan dipublikasikan: memuat firmware Intel + pustaka MacPorts berlisensi sendiri, dan
  path bangun dengan nama pengguna guest). Tidak ikut `buat-repo-publik.sh`.
- Dengan arsip ini VM Ventura bisa dihapus dan dibuat lagi tanpa membangun ulang (pasang macOS -> pasang-biner -> uji).

**29 Nov ~21:45, VM Ventura DIHAPUS atas permintaan pengguna:** `~/VMs/ventura/ventura.qcow2`, `.terpasang`,
`known_hosts` dihapus (ruang bebas /home 131 -> 203 GB). Yang DISISAKAN di `~/VMs/ventura/` (2,5 GB) supaya membuat ulang
cepat: `BaseSystem.dmg/.img` (recovery 13), tiga image OpenCore, `vars-ventura.fd`, skrip, `guest/`, `build-notes/`, `logs/`.
Membuat ulang: `qemu-img create -f qcow2 ventura.qcow2 80G` -> `ventura jendela` (recovery terpasang otomatis karena
`.terpasang` tidak ada) -> pasang macOS 13.7.8 -> `touch .terpasang` -> Remote Login + kunci `lab/id_lab` + sudoers ->
salin `ventura-port/biner/` ke guest -> `bash pasang-biner.sh pasang` -> restart -> selftest -> `ventura first` -> `ventura`.
Uji autostart Ventura di GPU tidak sempat dilakukan. Perintah `ventura` masih ada; `ventura cek` kini GAGAL (disk tak ada).

**29 Nov ~22:00, sisa folder Ventura juga dibuang atas permintaan pengguna:** `~/VMs/ventura/` dihapus seluruhnya
(termasuk recovery `BaseSystem.*`) dan perintah `~/.local/bin/ventura` dicabut (bebas /home 205 GB). Sebelum dihapus,
disalin ke `ventura-port/`: `OpenCore-ventura.qcow2` (image jendela, sumber `update-oc-ventura.sh`), `logs/` (semua sesi;
privat, tidak diekspor), `guest.env`, skrip, perintah `ventura`. Entri "membuat ulang" di atas berubah: lebih dulu
`mkdir ~/VMs/ventura`, salin balik isi `ventura-port/` (skrip, OpenCore, guest/, build-notes/), jalankan
`./update-oc-ventura.sh`, unduh ulang recovery Ventura (macrecovery/OSX-KVM `fetch-macOS`, lalu ubah ke `.img`), buat
`vars-ventura.fd` dari templat OVMF VM utama, pasang lagi `ventura` ke `~/.local/bin`.

**29 Nov ~22:15, spek VM Sequoia dinaikkan atas permintaan pengguna:** sesi passthrough (`igpu-lab.sh`) default
RAM 12 -> 24 GB (`RAM=24576`) dan 8 -> 12 vCPU (`SMP=12,sockets=1,cores=6,threads=2` = semua 6 P-core x 2 thread, CPU
0-11). Host: Core Ultra 7 155H = 6 P-core (12 thread) + 8 E-core + 2 LP E-core, 30,7 GB RAM; selama sesi KDE mati, sisa
~6 GB untuk Linux. `start-lab-vm.sh` (jendela): vCPU ikut 12, RAM TETAP 12 GB (KDE masih jalan). Diuji di jendela dengan
`RAM=24576`: boot 25 dtk, macOS melaporkan 24 GB, 12 logis / 6 fisik. BELUM diuji di sesi passthrough (memori VFIO
dipin penuh 24 GB). Kembali: `sudo RAM=12288 SMP=8,sockets=1,cores=4,threads=2 ~/VMs/macos/lab/igpu-lab.sh session` (lewat `macos` variabelnya tidak diteruskan sudo), atau cadangan `*.sebelum-24g` di lab.

**29 Nov 21:01, sesi pertama dengan 24 GB / 12 vCPU: HOST PANIC saat kembali ke Linux; spek DIKEMBALIKAN:**
- Sesi sendiri normal: autostart 31 dtk, pengguna memasang Chrome dan browsing, Shut Down bersih (QEMU berhenti 21:09:23,
  tanpa panic guest, overlay lolos `qemu-img check`).
- host.log berhenti setelah "Driver iGPU: i915 (panel eDP: ada)" 21:09:26; laptop reset (lampu Caps Lock berkedip =
  kernel panic Linux), boot lagi 21:09:49. Tidak ada jejak kernel: jurnal terakhir 21:08:53, pstore tak terbaca.
- Petunjuk: selama sesi itu layanan host mencatat "system memory pressure is elevated" 7 kali (boot sebelumnya dengan
  sesi 12 GB: 0 kali). Host tidak ramping saat headless (mysqld, k3s, hermes, node...). 24 GB dipin VFIO + zram di RAM.
  Penyebab panic TIDAK terbukti (satu kejadian, dua hal berubah sekaligus: RAM dan vCPU).
- Tindakan: `igpu-lab.sh` dan `start-lab-vm.sh` dikembalikan ke 12 GB / 8 vCPU (versi 24 GB disimpan sebagai
  `igpu-lab.sh.24g-12vcpu`). Kalau mau menaikkan lagi: satu variabel sekali, mulai 16 GB, dan siapkan penangkap panic
  host dulu (pstore/efi atau netconsole) supaya ada bukti.

**30 Nov ~11:00, tanggapan upstream dan tindak lanjut (semua tanpa atribusi AI):**
- watchthelight membalas #24, #25, #26, #27 (baca kode saja, belum membangun/menjalankan apa pun).
- #24: dibalas dengan tautan permalink `patches/xeintelfb-auxbacklight.patch` (5146d40) per bagian (AUX, flag built-in,
  slider). `salin-dari-lab.sh` kini membuat patch kecerahan 0.10.2 -> 0.10.8 dan `patches/xeintelfb-curtest.patch` terpisah.
- #27 -> PR **#28** (cabang `futex-ulock-below-14.4` di fork): `userland/patches/mesa-macos.patch` hunk futex
  (os_sync dari 14.4, `__ulock` di bawahnya) + `userland/BUILD.md`. Patch berlaku di Mesa bffd919 (+ mesa-xegfx.patch).
- #26: uji di Sequoia 15.8.3 (VM jendela, kext `XgHoleProbe` = selftest XgCompat13 tanpa ekspor/pengalihan;
  `sumber/holeprobe/`, repo publik `src/holeprobe/`): kernel `1 0 0 1 1 0 0 0 0` juga di xnu-11417 -> lubang ada di 15;
  touch dan wireRange mengisinya. Hasil dikirim. Probe dimuat sekali lalu DILEPAS dari AuxKC (dicek: kext lain utuh).
- PR #25 butir 2: commit dfc9358 di cabang PR (baris lama "hw cursor off: display not as the GOP left it" sekali, bila
  gambar ditolak > 60 dtk setelah start()); terkompilasi di guest. Butir 1 menunggu uji; butir 3 (setCursorState pakai
  fCurReady) disengaja: register kursor tak boleh disentuh sebelum curArm lolos. Balasan PR #25 BELUM dikirim.
- Lab: XeGfxIntelFB **0.10.9-lab** terpasang (0.10.8 + sakelar uji + baris lama; cadangan `intelfb.cpp.0.10.8`).
  NVRAM `xeintelfb-curtest=1` DISET: sesi `macos` berikutnya curArm() sengaja gagal sepanjang boot (kursor harus tetap
  tergambar lewat IOFramebuffer); kext menghapus variabel itu 5 dtk setelah start (sekali saja). Log yang dicari:
  "hw cursor test: xeintelfb-curtest set", "hw cursor image ... declined", "hw cursor off: ... [curtest]", TANPA
  "hw cursor ready". Snapshot overlay `pra-uji-upstream` + `vars-lab.fd.pra-uji-upstream`.

**30 Nov 11:31, uji kursor PR #25 (curArm dipaksa gagal sepanjang boot): LOLOS, balasan PR #25 terkirim:**
- Log: "hw cursor test: xeintelfb-curtest set", "waiting" (fec00000, lalu 80000000 setelah XgFbMove), "image 1: declined",
  "off: display not as the GOP left it ... [curtest]" pada 86 dtk; TIDAK ada "hw cursor ready". Pengguna: kursor tampil
  dan bergerak di semua tempat, perubahan bentuk (panah, I, ubah ukuran) aman. Variabel NVRAM terhapus sendiri.
- Balasan PR #25: hasil uji (butir 1), commit dfc9358 (butir 2), penjelasan fCurReady di setCursorState (butir 3).
- Lab tetap XeGfxIntelFB 0.10.9-lab (sakelar uji tak aktif tanpa variabel NVRAM). Snapshot overlay `pra-uji-upstream`
  dan `vars-lab.fd.pra-uji-upstream` sudah DIHAPUS atas permintaan pengguna (30 Nov); `pre-hwcursor-20261128` juga dihapus. Overlay lab kini TANPA snapshot (buat baru sebelum perubahan berisiko).

**1 Des, tanggapan upstream kedua (30 Nov 18:35 UTC) dan tindak lanjut (tanpa atribusi AI):**
- PR #25: uji paksa-gagal diterima, dfc9358 benar; merge menunggu boot di Legion-nya. Diminta komentar di tes
  `fCurReady` `setCursorState()`: commit 3ea67c4 di cabang `xeintelfb-cursor-late-arm`.
- #26: setuju perbaikan di shim (`wireRange`+unwire setelah `createMappingInTask`, di `xg_vm_map_ranges` dan
  `xg_vm_x_map_at`; self-test 3+1+5). Belum dibangun.
- PR #28: tidak ada yang perlu diperbaiki; diminta satu kalimat `BUILD.md` (pilihan futex saat kompilasi): commit 975b40e.
- #24: patch kecerahan tak bisa ia uji (Legion pakai VESA 0x721-0x723). Dijawab dari `lab/logs/host-dpcd-last.txt`
  (Linux, hanya baca): 700=05 (eDP 1.4b), 701=9b, 702=a6 (VESA AUX 16-bit juga tersedia), 721=01 preset, 722/723=0;
  Linux memakai blok Intel (354=0x79=121 nit). Tiga saran tinjauannya dikerjakan di **lab 0.10.10** (cadangan
  `intelfb.cpp.0.10.9`, `build-install.sh.0.10.9`): port AUX dari DDI yang menyala (A, lalu B); OUI hanya ditulis setelah
  0x701 bit 0 dan bila 0x300 belum 00 aa 01; tulis lewat `debug.xeintelfb_dpcd` hanya dengan boot-arg `-xeintelfbdpcdw`.
  Patch: `patches/xeintelfb-aux-review.patch`. **21 Des: dibangun dan TERPASANG** di guest lewat VM jendela
  (`build-install.sh install`, cadangan 0.10.9 + AuxKC di `/Library/XeGfx/backup-xegfxintelfb-20261221-171828`); boot
  tanpa passthrough memuat 0.10.10, tanpa panic. **Sesi 21 Des 17:20 (log `20261221-172033`): LOLOS di panel.** Log:
  "AUX A (DDI A on)", "source OUI already Intel, not written", nits v1 4..400, `debug.xeintelfb_dpcd: idle`; level 175
  dipulihkan dari NVRAM, slider diikuti (brightness-probe 175 -> 290 ...), level 154 disimpan saat mati. Pengguna: panel
  benar-benar berubah terang/gelap. 0.10.10 kini default lab. Laporan TERKIRIM ke #24 (21 Des, komentar 7907649957), menunggu tanggapan.
- **21 Des, kernel host 7.3.8-1:** `macos` sempat gagal karena kernel diperbarui (9 Des) tanpa restart, sehingga modul
  `vfio-pci` kernel yang berjalan sudah terhapus (`macos cek`: "modul vfio-pci tidak ada"). Setelah restart, sesi 12:17
  normal (stage 7, 120 Hz, iGPU kembali ke i915, suara pulih; 12 peringatan "nested irq" saat rebind CS35L41 sama
  dengan kernel lama).
- Ada pengguna 155H lain (#29, Huawei MateBook 14, 7d55).
- **22 Des, cek upstream:** watchthelight tetap diam sejak 30 Nov (tak ada commit/rilis sejak itu). PR #28: GuishTian
  (pihak ketiga) mengulang uji kompilasi dengan SDK 26.1 (target 13.0 hanya `__ulock_*`, target 14.4 hanya `os_sync_*`),
  mencocokkan konstanta dengan XNU, "No defect found" (bukti tingkat kompilasi; bukti jalan = Ventura 13.7.8 di BUILD.md).
  Belum dibalas; balasan opsional, hanya dengan persetujuan pengguna.
- **22 Des 11:36 UTC, watchthelight membalas #24:** dump DPCD menjawab pertanyaannya (panel kita juga punya antarmuka VESA,
  Linux membiarkannya diam). Untuk panel Legion ia akan memakai VESA, berangkat dari transfer AUX kita + tiga cek baru
  (0x701 bit 0, OUI hanya bila beda, port dari DDI yang menyala), dengan register VESA menggantikan 0x344/0x354. PR #25
  dan #28: "Nothing is missing from your side", keduanya menunggu build+boot di tempatnya. **Ia libur sampai 22 Januari**
  (tanpa macOS di laptop uji): diamnya bukan masalah patch. Tidak perlu membalas atau mengirim apa pun sampai itu.
- Catatan: di fish, `$((...))` tidak ada; pakai angka desimal (0x700 = 1792) bila memberi perintah ke pengguna.

**Rujukan proyek lain (dibaca saja, tidak dipakai, tidak ada yang dijalankan):**
- **cuadra8998/MeowXE3** (dicek 6 Des): akselerasi bare-metal untuk Xe3 (Wildcat/Panther Lake) di atas NMXGPU NullMoth
  (Linux `xe` di LinuxKPI FreeBSD), bukan tumpukan XeGfx kita; tanpa ID Meteor Lake, jadi tidak bisa dipakai langsung.
  Yang relevan untuk ~25-30 fps kita (plugin kita juga turunan NVMTL): patch 0063-0065 (WindowServer tidak lagi menunggu
  GPU tiap flush, `commitAndWaitUntilSubmitted`) dan 0113 (clock GPU minimum 1500 MHz karena GuC SLPC tertahan di RPe).
  Pengejaran 60 fps tetap dihentikan; ini hanya bahan kalau diminta lagi.
- **garvitsurana271/stambha** (dicek 14 Des, rilis 0.6.5): program UEFI yang menerjemahkan macOS Apple-silicon (arm64)
  di PC x86, dengan i915/xe/Mesa sendiri; lanjutan Stela (tylertms). ID 7d55 ada di tabelnya, tapi Intel eksperimental.
  - Jalur dev `cargo xtask boot run --kvm --vfio-gpu` (`xtask/src/boot/vfio.rs`, `xtask/scripts/vfio-gpu.sh`) mengenal
    iGPU (hanya display + HD audio dipinjamkan; skrip default NVIDIA, bisa `STELA_VFIO_GPU=0000:00:02.0`), TETAPI:
    iGPU dipasang di belakang `pcie-root-port` `addr=0x1c` dengan `rombar=0`, tanpa `x-igd-opregion`/LPC/GOP (lab kita
    butuh `pcie.0 addr=0x2` + semua itu, temuan 7.1); di Meteor Lake i915 memetakan GGTT dan stolen langsung di alamat
    fisik host dari `DSMBASE`/`GSMBASE` (Wa_22018444074, `intel_stolen.rs`), yang di VM bukan memori stolen; default
    `boot run` membangun image tanpa GPU, port Intel hanya di build non-rilis (build Linux+Mesa+LLVM, butuh IPSW).
  - Issue #107 (Zenbook 14 2025 UX3405) BUKAN Meteor Lake: log-nya Core Ultra 9 285H, GPU 7d51 "ARL" = Arrow Lake-H
    (keluarga Xe-LPG yang dekat, bukan 7d55 kita; koreksi 21 Des). Di 0.6.5 probe i915 macet setelah "GUC: submission
    enabled" lalu "no GPU started". Issue #2 (125H/155H): pemilik menyebutnya belum teruji.
  - **Cek ulang 21 Des** (0.6.6 rilis 16 Des, 0.6.7-beta 17 Des): #107 dengan 0.6.7-beta sampai macOS dengan i915 +
    Metal ("draws; Metal device open", 2880x1800 @120 Hz, panel sama dengan kita), tetapi hanya dengan charger (dengan
    baterai tetap macet di "Starting the GPU"), pengaturan awal macOS berputar di "Data and Privacy", Wi-Fi BE201 tak
    jalan; mungkin juga kena #147 (WindowServer crash `MetalContext::StartComposite` tiap 10-15 menit di Intel UHD).
    Metal Intel dibatasi Apple6 (tanpa Apple7). Baru: opsi `--intel-gpu-driver xe` (Tiger Lake s.d. Meteor Lake di xe,
    eksperimen), perbaikan `cpu_relax()` untuk macet setelah "Starting the GPU". `vfio.rs`, `vfio-gpu.sh`,
    `intel_stolen.rs` TIDAK berubah: penghalang jalur VM tetap. Belum ada laporan 7d55 (155H); #2 tak berubah sejak 6 Des.
  - Kesimpulan: belum layak dicoba; pantau #2, #107 dan #147 sampai ada laporan Meteor Lake yang sampai desktop.

## 10. Aturan kerja untuk sesi berikutnya

- **Uji dulu tanpa passthrough.** Setiap perubahan ROM atau firmware diuji dengan ROM di perangkat tiruan
  (`-device e1000e,addr=0x2,romfile=...`, `-fw_cfg name=etc/igd-opregion,file=<8K nol>`, `-snapshot`) sebelum meminta
  pengguna menjalankan siklus. Dua siklus terbuang karena ini dilewati.
- **Selalu pakai `timeout` pada SSH ke guest.** Guest bisa menggantung saat mati.
- **VM harus mati** sebelum `update-oc-lab.sh`. Matikan dengan `sudo shutdown -h now`; kalau menggantung, `quit` lewat
  `/run/user/1000/macos-lab.sock`.
- **Setiap `run`/`session` mematikan KDE.** Hanya pengguna yang menjalankannya (butuh sudo).
  Setelah itu pengguna bilang "cek log lab": baca `lab/logs/latest/`.
- Sebutkan tiap kali apakah mode itu interaktif. `run` tidak meneruskan input; pengguna pernah menekan tombol power
  karena mengira macet.
- **Jangan jalankan `start-macos.sh`** (VM utama): disk utama berubah, overlay lab jadi tidak valid.
- Operasi GPU di guest bisa membekukan host. Beri tahu pengguna sebelum percobaan berisiko.
- Pengguna khawatir soal flashing BIOS. Tidak ada langkah di proyek ini yang menulis firmware fisik; katakan itu
  dengan jelas setiap kali berkas ROM atau BIOS disebut.
- Menjalankan biner siap pakai hasil unduhan di host pernah ditolak sistem izin (`uefiextract`). Pakai paket distro
  atau bangun dari source.
- Jangan menjanjikan hasil yang belum diuji. Beberapa dugaan di proyek ini salah (izin aplikasi, host-import,
  refresh 60 Hz); nyatakan dugaan sebagai dugaan.
