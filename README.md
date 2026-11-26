# AcerBatteryLimit for macOS (Hackintosh)

[![Build & Release](https://github.com/TomiSaputraa/AcerBatteryLimit/actions/workflows/release.yml/badge.svg)](https://github.com/TomiSaputraa/AcerBatteryLimit/actions/workflows/release.yml)
[![Releases](https://img.shields.io/github/v/release/TomiSaputraa/AcerBatteryLimit?include_prereleases&label=release)](https://github.com/TomiSaputraa/AcerBatteryLimit/releases)
![Platform](https://img.shields.io/badge/platform-macOS%20x86__64%20(Hackintosh)-blue)
![Version](https://img.shields.io/badge/version-1.1.0-brightgreen)
![Bootloader](https://img.shields.io/badge/bootloader-OpenCore-orange)
![License](https://img.shields.io/badge/license-MIT-lightgrey)

Kernel extension (`AcerBatteryLimit.kext`) dan aplikasi Menu Bar native macOS (`AcerBatteryLimit.app`) untuk mengontrol fitur **Battery Charge Limit 80% (*Health Mode*)** pada laptop **Acer Nitro 5** langsung dari macOS—tanpa perlu reboot atau bolak-balik ke Windows (*Acer Care Center*).

---

## Mengapa Proyek Ini Dibuat?

Pada MacBook asli, aplikasi pembatas pengisian baterai seperti **AlDente** atau **BatFi** bekerja dengan menulis ke key **Apple SMC** (`BCLM`, `CH0B`, dll.). Di laptop Hackintosh berbasis PC seperti **Acer Nitro 5**, chip Apple SMC fisik tidak ada—`SMCBatteryManager.kext` hanya bertugas *membaca* status baterai, bukan mengendalikan sirkuit pengisian.

Sebagai gantinya, laptop Acer mengatur pembatasan charge 80% melalui **Embedded Controller (EC)** yang diakses lewat interface **ACPI-WMI** (GUID `79772EC5-04B1-4BFD-843C-61E7F77B6CC9`, method `\_SB.PCI0.WMID.WMBE`). Proyek ini mem-porting protokol WMI tersebut (mengacu pada driver Linux [`frederik-h/acer-wmi-battery`](https://github.com/frederik-h/acer-wmi-battery)) ke driver IOKit macOS yang ringan beserta aplikasi Menu Bar SwiftUI/AppKit.

Ketika limit 80% aktif dan tercapai, **laptop masuk ke *true hardware AC bypass*** (`Amperage = 0 mA`, lampu indikator oranye padam, sistem ditenagai penuh dari adaptor AC tanpa mengisi maupun menguras baterai).

---

## Fitur Utama (v1.1.0 · *Safety-First*)

- **Live ON/OFF 80% Charge Limit di macOS** — nyalakan mode awet (80%) atau kembalikan ke mode normal (100%) kapan saja lewat ikon Menu Bar tanpa reboot dan tanpa masuk Windows.
- **True Hardware AC Bypass** — langsung memutus arus pengisian di level firmware EC (`Amperage = 0 mA`, `IsCharging = No`).
- **Zero-SMI saat Boot** — kext tidak memicu *Software SMI* (`0xD0`) saat *early boot*, sehingga tidak bentrok dengan proses inisialisasi `SMCBatteryManager` maupun `AppleACPIEC`.
- **Proteksi Anti-Spam & Jeda Settle EC:**
  - *Idempotent write*: tidak mengirim `WMBE(0x15)` jika status EC sudah sesuai.
  - Jeda `100 ms` sebelum tulis dan `250 ms` setelah tulis sebelum 1x verifikasi baca balik.
  - *Cooldown* wajib **3 detik** di kernel dan UI untuk mencegah klik cepat berulang.
- **Calibration Mode Terkunci Mati** — `uFunctionMask` di-hardcode ke `0x01` (*Health Mode* saja); *Calibration Mode* (`0x02`) tidak pernah dipanggil, dan toggle otomatis terkunci jika Calibration Mode terdeteksi aktif di EC.
- **Telemetri Live & Circuit Breaker** — membaca `Current/MaxCapacity`, `Voltage`, dan `Amperage` langsung dari `AppleSmartBattery`; otomatis mengunci aktivasi jika terjadi anomali `MaxCapacity == 0 mAh`, serta menampilkan konfirmasi jika baterai saat ini di atas 80%.
- **Ringan & Tanpa Dependensi Pihak Ketiga** — kext hanya bergantung pada 4 KPI bawaan Apple (`IOACPIFamily`, `kpi.iokit`, `kpi.libkern`, `kpi.mach`) tanpa memerlukan `Lilu` atau `VirtualSMC` sebagai dependency build.
- **Launch at Login Opsional** — hanya memantau status di Menu Bar, **tidak** menulis ke EC secara otomatis di latar belakang.

---

## Hardware & Lingkungan Uji

| Komponen | Detail Pengujian |
| :--- | :--- |
| **Laptop** | Acer Nitro 5 **AN515-44** |
| **CPU** | AMD Ryzen 5 4600H (Renoir) |
| **macOS** | macOS Sequoia **15.8.3** (Darwin `24.6.0`, `x86_64`) |
| **Bootloader** | OpenCore |
| **ACPI WMI** | `\_SB.PCI0.WMID` (`_HID = PNP0C14`, `_UID = APGe`), method `WMBE` |
| **WMI GUID** | `79772EC5-04B1-4BFD-843C-61E7F77B6CC9` |

> **Catatan Kompatibilitas:** Laptop Acer lain (Aspire, Swift, Nitro, Predator) yang memiliki perangkat ACPI `WMID` dengan method `WMBE` dan WMI GUID `79772EC5-04B1-4BFD-843C-61E7F77B6CC9` (terdaftar di [`acer-wmi-battery/MODELS.md`](https://github.com/frederik-h/acer-wmi-battery/blob/main/MODELS.md)) secara teori kompatibel. Jika device ACPI atau nama method tidak ditemukan, kext akan berhenti secara aman (`WMIDFound = No`) tanpa mengganggu sistem.

---

## Arsitektur Sistem

```mermaid
flowchart LR
    A["AcerBatteryLimit.app<br/>(SwiftUI + AppKit Menu Bar)"] <-->|"IOConnectCallStructMethod<br/>(IOUserClient)"| B["AcerBatteryLimit.kext<br/>(IOService + IOLock + 3s Cooldown)"]
    B <-->|"evaluateObject('WMBE')<br/>0x14 Get / 0x15 Set"| C["\_SB.PCI0.WMID<br/>(IOACPIPlatformDevice)"]
    C <-->|"SW SMI 0xD0"| D["BIOS / Embedded Controller<br/>(Hardware 80% Cut-Off)"]
    E["AppleSmartBattery<br/>(IORegistry Telemetry)"] -->|"Read-only"| A
```

### Protokol WMI (`WMBE`)
- **Get Status (`Method ID = 0x14` / 20):**
  - Input (4 byte): `{ 0x01, 0x01, 0x00, 0x00 }` (`uBatteryNo = 1`, `uFunctionQuery = 1`)
  - Output `BEGB` (8 byte):
    - `byte[0]` = `uFunctionList` (`0x01`: Health Mode, `0x02`: Calibration)
    - `byte[1..2]` = `uReturn[2]` (`0x00, 0x00` jika sukses)
    - `byte[3]` = `uFunctionStatus[0]` (`1` = Health Mode 80% aktif, `0` = nonaktif)
    - `byte[4]` = `uFunctionStatus[1]` (`1` = Calibration aktif, `0` = nonaktif)
- **Set Health Mode (`Method ID = 0x15` / 21):**
  - Input (8 byte): `{ 0x01, 0x01, enable, 0x00, 0x00, 0x00, 0x00, 0x00 }` (`uBatteryNo = 1`, `uFunctionMask = 1`, `uFunctionStatus = 1/0`)
  - Output `BESB` (4 byte): `byte[0]` = `uReturn` (`0x00` jika sukses)

---

## Struktur Proyek

```text
AcerBatteryLimit/
├── .github/
│   └── workflows/
│       └── release.yml         # Auto-build & publish GitHub Releases via macOS runner
├── Makefile                    # Build kext & app sekaligus
├── shared/
│   └── AcerBatteryProtocol.h   # Definisi struct packed & selector IOUserClient (bersama C++/Swift)
├── kext/
│   ├── AcerBatteryLimit.hpp    # Header IOService & IOUserClient
│   ├── AcerBatteryLimit.cpp    # Implementasi WMI WMBE + proteksi safety-first
│   ├── AcerBatteryLimit_info.c # Entrypoint kmod_info
│   ├── Info.plist              # IOKitPersonalities & OSBundleLibraries
│   └── Makefile                # Build script Mach-O x86_64 kext
└── app/
    ├── BridgingHeader.h        # Bridge shared/AcerBatteryProtocol.h ke Swift
    ├── AcerBatteryClient.swift # Client IOUserClient + pembaca telemetri AppleSmartBattery
    ├── main.swift              # Aplikasi Menu Bar SwiftUI + AppKit
    ├── Info.plist              # Bundle metadata (LSUIElement = true)
    └── Makefile                # Build script swiftc + ad-hoc codesign
```

---

## Download Siap Pakai (GitHub Releases)

Tidak perlu compile manual jika hanya ingin langsung memakai binary siap pakai:

1. Buka halaman [**GitHub Releases**](https://github.com/TomiSaputraa/AcerBatteryLimit/releases).
2. Unduh file `AcerBatteryLimit-*-macOS-x86_64.zip` (berisi `AcerBatteryLimit.kext` dan `AcerBatteryLimit.app` yang sudah dibuild otomatis lewat GitHub Actions).
3. *(Opsional)* Verifikasi integritas file dengan `SHA256SUMS.txt`:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
4. Ekstrak `.zip`, lalu ikuti langkah pada bagian [**Panduan Instalasi (OpenCore)**](#panduan-instalasi-opencore) di bawah.

---

## Cara Build dari Source

### Prasyarat
- macOS (`x86_64`) dengan **Xcode Command Line Tools** terpasang (`xcode-select --install`)
- `clang++`, `swiftc`, dan `Kernel.framework` dari macOS SDK (terdeteksi otomatis via `xcrun --show-sdk-path`)

### Perintah Build
```bash
# Build kext dan aplikasi sekaligus ke folder build/
make

# Atau build terpisah
make kext
make app

# Bersihkan hasil build
make clean
```

Hasil build akan tersimpan di:
- `build/AcerBatteryLimit.kext`
- `build/AcerBatteryLimit.app`

### Verifikasi Binary Sebelum Dipasang
```bash
# Validasi simbol dan dependensi KPI kext terhadap kernel macOS aktif
kmutil libraries --arch x86_64 --xml --bundle-path build/AcerBatteryLimit.kext

# Validasi plist & tanda tangan aplikasi
plutil -lint build/AcerBatteryLimit.kext/Contents/Info.plist build/AcerBatteryLimit.app/Contents/Info.plist
codesign --verify --deep --strict build/AcerBatteryLimit.app
```

---

## Panduan Instalasi (OpenCore)

> **Selalu backup `EFI/OC/config.plist` sebelum melakukan perubahan apa pun!**

1. **Salin Kext ke EFI**
   Salin `build/AcerBatteryLimit.kext` ke folder:
   ```text
   EFI/OC/Kexts/AcerBatteryLimit.kext
   ```

2. **Daftarkan di `EFI/OC/config.plist`**
   Tambahkan entri berikut pada bagian **`Kernel -> Add`** (sesuaikan `MinKernel` dengan versi macOS kamu; `24.0.0` untuk macOS 15 Sequoia):
   ```xml
   <dict>
   	<key>Arch</key>
   	<string>x86_64</string>
   	<key>BundlePath</key>
   	<string>AcerBatteryLimit.kext</string>
   	<key>Comment</key>
   	<string>V1.1.0 | Acer Nitro 5 WMI 80% battery charge limit</string>
   	<key>Enabled</key>
   	<true/>
   	<key>ExecutablePath</key>
   	<string>Contents/MacOS/AcerBatteryLimit</string>
   	<key>MaxKernel</key>
   	<string></string>
   	<key>MinKernel</key>
   	<string>24.0.0</string>
   	<key>PlistPath</key>
   	<string>Contents/Info.plist</string>
   </dict>
   ```

3. **Validasi `config.plist`**
   ```bash
   plutil -lint /path/ke/EFI/OC/config.plist
   ```

4. **Pasang Aplikasi Menu Bar**
   Salin `build/AcerBatteryLimit.app` ke `/Applications/AcerBatteryLimit.app`.

5. **Reboot macOS**, lalu jalankan **Acer Battery Limit** dari `/Applications`.

---

## Cara Penggunaan & Catatan Penting

### 1. Kenapa Limit 80% Tampil Sekitar **83%** di Menu Bar macOS?
macOS menggunakan kurva tampilan persentase sendiri yang sedikit lebih tinggi (~3–4%) dibandingkan rasio mentah `CurrentCapacity / MaxCapacity` dari EC (hal yang sama terjadi di MacBook asli).

Contoh pembacaan nyata saat cut-off aktif di AN515-44:
- **Kapasitas mentah EC:** `1860 / 2338 mAh` = **`79.6%`** (`StateOfCharge = 79`)
- **Tampilan Menu Bar macOS:** **`83%`** (`AC attached; not charging`)
- **Arus baterai:** **`0 mA`** (lampu indikator charge oranye padam — *true AC bypass*)

### 2. Rekomendasi Pemakaian Aman
- Paling ideal mengaktifkan toggle **Batas Pengisian 80% → ON** saat baterai berada di **≤ 80%**.
- Untuk mengecek status hardware langsung dari Terminal kapan saja:
  ```bash
  pmset -g batt
  ioreg -rc AcerBatteryLimit -d 1
  ```

---

## Troubleshooting & Rollback

- **Badge menampilkan `Belum Aktif`:**
  Pastikan `AcerBatteryLimit.kext` sudah ada di `EFI/OC/Kexts/`, terdaftar dengan `Enabled = true` di `config.plist`, dan kamu sudah **reboot** setelah memasangnya.
- **Badge menampilkan `Versi Lama`:**
  Perbarui `AcerBatteryLimit.kext` di EFI agar sama-sama versi `v1.1.0` (`Protokol 0x0101`), lalu reboot.
- **Rollback Instan:**
  Cukup ubah `Enabled` untuk `AcerBatteryLimit.kext` menjadi `false` di `config.plist` (atau kembalikan `config.plist` backup) lalu reboot.
- **Anomali Kapasitas EC (`MaxCapacity = 0` / ikon `[X]`):**
  Jika EC sempat mengalami *desync* (misalnya akibat eksperimen/interupsi SMI), matikan toggle ke **OFF**, nonaktifkan kext sementara, lalu cas baterai sampai penuh 100% (lampu indikator berubah biru) atau lakukan *cold reset* EC dengan melepas kabel baterai internal selama ~5 menit.

---

## Disclaimer

Proyek ini berisi **kernel extension (`kext`)** yang berinteraksi langsung dengan firmware ACPI/WMI dan Embedded Controller (EC) laptop. Gunakan dengan risiko ditanggung sendiri (*use at your own risk*)—selalu siapkan backup EFI/OpenCore yang bekerja sebelum mencoba di perangkat lain.

---

## Kredit & Referensi

- [`frederik-h/acer-wmi-battery`](https://github.com/frederik-h/acer-wmi-battery) — Referensi protokol WMI `79772EC5-04B1-4BFD-843C-61E7F77B6CC9` dan struktur payload `BEGB`/`BESB`.
- [Acidanthera OpenCorePkg](https://github.com/acidanthera/OpenCorePkg) & [VirtualSMC](https://github.com/acidanthera/VirtualSMC) — Ekosistem Hackintosh & `SMCBatteryManager`.

---

## Lisensi

Dirilis di bawah lisensi [MIT](LICENSE).
