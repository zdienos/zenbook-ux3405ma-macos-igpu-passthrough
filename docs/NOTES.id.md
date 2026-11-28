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
