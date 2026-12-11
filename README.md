# SystemBox

SystemBox is a native Flutter application for Windows and Android that manages imported operating-system images and virtual-machine profiles.

## Current prototype

- Native Flutter UI (not a hosted website).
- Import ZIP archives through the platform file picker.
- Inspect archive contents and optional `systembox.json` metadata.
- Create and save VM profiles locally.
- Platform-aware VM engine interface, ready for a real backend integration.

## Important limitations

This initial prototype manages and validates VM packages; it does **not yet boot guest operating systems**. A compatible virtualization backend must be integrated and tested separately on each platform. Android and iOS impose significant restrictions on running arbitrary guest systems. Windows virtualization may require enabling a supported hypervisor.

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
