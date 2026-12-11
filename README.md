# SystemBox

SystemBox is a native Flutter application for Windows and Android for importing OS images and managing VM profiles.

## Current VM integration

- **Windows:** the app can start x86_64 ISO and supported virtual disk images through an external QEMU installation.
- QEMU is not bundled in the app. Install a Windows build of QEMU and add the folder containing `qemu-system-x86_64.exe` to the Windows `PATH`.
- Import a disk image or ISO directly. The current ZIP importer records package metadata but does not extract an image for booting.
- The initial launcher uses 2 GB RAM and 2 virtual CPU cores. The guest image must be compatible with x86_64 and the selected disk format.
- **Android:** a native VM backend is not yet integrated. Android device and OS restrictions mean Windows QEMU integration cannot simply be reused on Android.

## Supported initial Windows launch formats

- ISO (virtual CD/DVD boot)
- QCOW2, QCOW, RAW/IMG, VHD, VHDX, VMDK, VDI (virtual disks)

This is an early backend integration. It has not yet been runtime-tested on a physical Windows PC, and it does not guarantee every guest OS will boot. Do not import firmware packages such as Apple IPSW expecting them to boot as a generic VM.

## Safety

Imported images are untrusted. SystemBox does not execute scripts from ZIP archives. Only start images you trust. QEMU should be kept updated.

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
