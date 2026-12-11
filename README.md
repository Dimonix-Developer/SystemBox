# SystemBox

SystemBox is a native Flutter application for Windows and Android for importing OS images and managing VM profiles.

## OS and package recognition

The importer recognises common image and package families for Android, Windows, Linux, macOS, BSD, ChromeOS, and Apple iOS firmware. Examples include ISO, IMG/RAW, QCOW/QCOW2, VHD/VHDX, VDI, VMDK, OVF/OVA, Android sparse images and OTA payloads, Windows WIM/ESD, DMG, and IPSW.

Recognition and profile creation do **not** mean every item is bootable. APK/AAB files are Android apps, not Android operating-system images. Apple IPSW files are device firmware packages, not generic virtual-machine disks. Android OTA payloads and sparse chunks may require extraction, conversion, matching device firmware, and a compatible device-specific environment.

## Virtual machine execution status

- **Windows:** the initial launcher starts x86_64 ISO and supported virtual disk images through QEMU. SystemBox can request QEMU installation through Windows Package Manager (`winget`), search common locations, or accept a manually selected `qemu-system-x86_64.exe`. The selected path is saved on the device. A separate stop control tracks the launched QEMU process.
- ZIP archives are scanned for a supported image; the selected image is extracted into the app's private storage. When launching an ISO, SystemBox creates a persistent, dynamically allocated 32 GB QCOW2 guest disk using `qemu-img`.
- The initial launcher uses 2 GB RAM and 2 virtual CPU cores. The guest must be compatible with x86_64 and the selected disk format.
- **Android host app:** the APK is built by CI, but a native guest-VM backend is not yet integrated. ARM Android images, x86 Android images, and desktop OS images have different compatibility requirements.
- **macOS/Linux host apps:** CI builds these app targets; native VM backends are not yet integrated.
- **iOS/iPadOS host app:** CI produces an unsigned iOS app bundle. It is not installable until signed through Apple's supported developer workflow. Generic booting of IPSW firmware is not supported.

SystemBox is still an early multi-platform VM manager, not a universal emulator. See [`apps/`](apps/) for each host platform's engine plan and exact limitations. A host app build does not mean that every guest operating system can boot on that host.

## Safety

Imported images and archives are untrusted. SystemBox does not execute scripts from ZIP archives. Only start images you trust. Keep the VM engine updated and use snapshots/backups for important guest data.

## Build

Install Flutter stable, then run:

```bash
flutter pub get
flutter run
```

Release builds:

```bash
flutter build apk --release
flutter build windows --release
```

GitHub Actions builds Android APK, Windows, Linux, macOS, and unsigned iOS app artifacts. Windows QEMU engine setup is documented in [`apps/windows/`](apps/windows/).
