# SystemBox

SystemBox is a native Flutter application for Windows and Android for importing OS images and managing VM profiles.

## OS and package recognition

The importer recognises common image and package families for Android, Windows, Linux, macOS, BSD, ChromeOS, and Apple iOS firmware. Examples include ISO, IMG/RAW, QCOW/QCOW2, VHD/VHDX, VDI, VMDK, OVF/OVA, Android sparse images and OTA payloads, Windows WIM/ESD, DMG, and IPSW.

Recognition and profile creation do **not** mean every item is bootable. APK/AAB files are Android apps, not Android operating-system images. Apple IPSW files are device firmware packages, not generic virtual-machine disks. Android OTA payloads and sparse chunks may require extraction, conversion, matching device firmware, and a compatible device-specific environment.

## Virtual machine execution status

- **Windows:** an initial launcher can start x86_64 ISO and supported virtual disk images through an external QEMU installation.
- QEMU is not bundled. Install a Windows build of QEMU. SystemBox searches the Windows `PATH` and common installation folders automatically; if it cannot find QEMU, use the settings icon to select `qemu-system-x86_64.exe` manually. The selected path is saved on the device.
- Import disk images directly. ZIP packages are catalogued but the current prototype does not extract an image for booting.
- The initial launcher uses 2 GB RAM and 2 virtual CPU cores. The guest must be compatible with x86_64 and the selected disk format.
- **Android:** a native VM backend is not yet integrated. ARM Android images, x86 Android images, and desktop OS images have different compatibility requirements.
- **iOS/iPadOS:** generic booting of IPSW firmware is not supported. Apple device firmware is hardware- and signing-specific; SystemBox only identifies the package format.

The current app is a format-aware library with an early Windows QEMU launcher, not yet a universal emulator. More backends and device-specific workflows are required before the remaining OS families can actually boot.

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

GitHub Actions builds Android APK and Windows release artifacts.
