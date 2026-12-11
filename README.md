# SystemBox

SystemBox is a Flutter application for importing OS images and managing virtual-machine profiles.

## Windows VM engine (initial integration)

The legacy working baseline is preserved on the `main` branch. VM work is being developed on `systembox-real-vm-engine`.

- Imports standalone ISO and virtual disk images into the library.
- Extracts the selected image from ZIP archives into application support storage.
- Saves the image path with the VM profile.
- Starts and stops a QEMU process on Windows.
- Uses QEMU x86_64 with a Q35 machine, configurable defaults (2 GB RAM, 2 CPU cores), and user-mode networking.
- Recognized disk formats in this initial QEMU integration: QCOW2, QCOW, RAW/IMG, VMDK, VDI and VHD.

### QEMU requirement

QEMU is not bundled. Install a Windows build of QEMU and make sure `qemu-system-x86_64.exe` is available on the system `PATH`. SystemBox checks for it when the user presses **Start** and displays an actionable error if it is missing.

The guest OS must be compatible with x86_64 QEMU. An ISO is booted as a virtual CD; disk images are attached as virtual disks. Not every file extension recognized by the importer is bootable.

## Platform status

- **Windows host:** initial QEMU process integration is implemented; it still needs testing on real Windows machines and more lifecycle/settings work.
- **Android host:** guest VM engine is not implemented yet.
- **macOS / iOS guests:** not generally bootable as arbitrary packages; Apple platform and hardware restrictions apply. IPSW and DMG recognition does not mean they can be booted.
- **Android guest:** requires a compatible Android image and a suitable emulator configuration; not yet implemented in this branch.

## Safety and compatibility

ZIP entries are checked to reject absolute paths and parent-directory traversal. Only the selected image is extracted. Imported OS images are untrusted; boot only images from sources you trust.

## Build

Install Flutter stable:

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
flutter build windows --release
```
