# SystemBox for Android

The Flutter Android application can import and catalogue files, but a guest-OS execution backend is not yet integrated.

A real Android-hosted VM backend needs QEMU system binaries built for Android with the NDK, a Flutter-to-native process bridge, storage and lifecycle handling, and architecture-specific machine configuration. Hardware acceleration is device/kernel dependent; root access or KVM availability must never be assumed.

Android sparse images, OTA payloads, and APK/AAB files are not directly bootable VM disks. Android guest support will be enabled only for validated emulator-compatible images.
