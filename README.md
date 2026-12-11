# SystemBox

SystemBox is a native Flutter application for Windows and Android that manages imported operating-system images and virtual-machine profiles.

## Current prototype

- Native Flutter UI (not a hosted website).
- Import ZIP archives through the platform file picker.
- Inspect archive contents and optional `systembox.json` metadata.
- Create and save VM profiles locally.
- Configure each profile: RAM, CPU cores, display resolution, graphics mode, and networking.
- Preserve VM settings between app launches.

## Engine status

The current `main` build includes the VM profile and configuration interface, but it does **not yet boot guest operating systems**. The Windows-only QEMU process prototype exists on the `systembox-real-vm-engine` branch; it is not an in-app Android engine and is not merged into this release.

The Android engine needs a native QEMU integration and an in-app display/input bridge. Software emulation can be used where hardware virtualization is unavailable, but performance depends on the phone and guest OS. No root access or hardware acceleration is assumed.

## Important limitations

A compatible virtualization backend must be integrated and tested separately on each platform. Android and iOS impose significant restrictions on running arbitrary guest systems. Windows virtualization may require enabling a supported hypervisor.

ZIP files are treated as untrusted input. The prototype inspects archive entries and does not execute scripts or automatically boot anything.

## Build

Install Flutter stable, then run:

```bash
flutter pub get
flutter run
```

For release builds:

```bash
flutter build apk --release
flutter build windows --release
```

The GitHub Actions workflow builds Android APK and Windows release artifacts.
