# SystemBox for Linux

Planned host backend: QEMU system emulation, using KVM when available and QEMU TCG as a slower software fallback.

Typical distribution packages:
- Debian/Ubuntu: `qemu-system`
- Fedora: `@virtualization`
- Arch: `qemu`

SystemBox does not yet package a Linux host build or connect to KVM. Guest images must match a supported QEMU machine and architecture.
