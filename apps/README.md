# SystemBox platform applications

This folder documents platform-specific engines and launchers used by SystemBox. It is not a folder of prebuilt installers; release binaries are produced by GitHub Actions.

| Host app | Current status | Engine direction |
|---|---|---|
| Windows x64 | Flutter app builds; QEMU x86_64 launcher, winget installation, ZIP extraction, persistent ISO disks, and process stop control are in the initial Windows backend | QEMU with WHPX when available, otherwise TCG |
| Android | Flutter APK builds; guest VM engine is not integrated | A separately built QEMU Android/NDK backend; acceleration depends on device/kernel support |
| Linux | Not yet a packaged host app | QEMU with KVM when available, otherwise TCG |
| macOS | Not yet a packaged host app | Apple Virtualization.framework and/or QEMU with Hypervisor.framework |
| iOS/iPadOS | Not yet a packaged host app | Restricted QEMU/UTM-style emulation; JIT and App Store constraints apply |

## Guest operating-system compatibility

- Linux and Windows x86_64 guests are the first target for the Windows QEMU backend.
- Android guest images need a device-specific or emulator-compatible image. APK/AAB files are apps, not guest operating systems.
- macOS guests are subject to Apple's platform and licence restrictions; SystemBox will not claim generic macOS boot support on Windows or Android.
- IPSW files are Apple device firmware packages, not generic virtual-machine disks. SystemBox will identify them but will not present them as bootable VM images.

A recognized extension is not proof that a file can boot. Each backend must validate guest architecture, image layout, firmware, and host capabilities before enabling Run.

## Build outputs

GitHub Actions currently builds:
- Android release APK
- Windows x64 release application folder

See the repository Actions page for build artifacts. These outputs are not committed into the source tree.
