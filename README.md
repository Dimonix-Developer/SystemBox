# SystemBox

SystemBox is a Flutter application for importing OS images and managing virtual-machine profiles.

## Initial VM engine integration

- ZIP import extracts the selected image directly to app storage instead of loading the whole disk image into RAM.
- The extracted image path is saved with the VM profile.
- Windows can start and stop a QEMU process from the profile screen.
- The first backend supports x86_64, ARM64/ARM and selected QEMU disk formats (QCOW2, QCOW, RAW/IMG, VMDK, VDI, VHD/VHDX, ISO).

## Windows QEMU requirement

QEMU is **not bundled** with the app. Install a Windows QEMU build and ensure the matching executable (for example `qemu-system-x86_64.exe`) is on `PATH`, or place QEMU in a `qemu/bin` folder next to SystemBox. The guest display currently opens in a separate SDL window, not embedded inside the Flutter app.

The current implementation uses software emulation (TCG). Performance depends heavily on the host CPU. A disk image must be bootable and supported by QEMU; recognizing a file extension does not make firmware or a factory-image package bootable.

## Platform status

- **Windows host:** initial QEMU process start/stop integration is present; it still needs testing on real Windows machines and with representative guest images.
- **Android host:** QEMU is not integrated yet. The Android button reports this limitation rather than pretending to boot a guest. Android requires native QEMU binaries plus a display/input bridge.
- **Android factory images:** Pixel factory ZIPs and firmware partitions (for example radio, boot, vendor or super images) are not automatically equivalent to a ready-to-boot VM disk. Android guest boot is not validated.
- **iOS:** arbitrary guest OS virtualization is not supported by this project.

## Build

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
flutter build windows --release
```

GitHub Actions builds Android APK and Windows release artifacts.
