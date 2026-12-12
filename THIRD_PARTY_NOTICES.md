# Third-party notices

## QubeVM

The Android build integrates **QubeVM 7.1.7**, a QEMU-based Android virtual-machine engine.

- Upstream source: https://github.com/rhn-1k/QubeVM
- Release used by the Android build: https://github.com/rhn-1k/QubeVM/releases/tag/7.1.7
- License: GNU General Public License, version 3 (GPL-3.0).
- The upstream license text is copied into the generated Android app assets at
  `assets/third_party/qubevm/COPYING`; the upstream library's own license
  assets and notices are retained as part of the integrated module.

The build downloads the upstream QubeVM source and its official ARM64 release
package during the Android CI job. QubeVM remains a separately identifiable
third-party component; its copyright and license terms apply. Anyone
redistributing a SystemBox build containing this component must comply with
GPL-3.0, including the applicable source-code and license obligations.

## Android ARM64 QEMU runtime

SystemBox also builds the ARM64 QEMU runtime using the Android build recipe from:
https://github.com/ExTV/Podroid

QEMU is licensed under GPL-2.0-or-later. The runtime is built from QEMU source in CI; the corresponding upstream source and build recipe are available at the linked repository. The packaged process-lifetime launcher is based on Podroid's launcher source:
https://github.com/ExTV/Podroid/blob/main/podroid-launcher.c

The AArch64 UEFI firmware files (AAVMF_CODE.fd and AAVMF_VARS.fd) are obtained from Ubuntu's qemu-efi-aarch64 package. Their upstream firmware licensing and notices are provided by the EDK II project and the Ubuntu package:
https://packages.ubuntu.com/noble-updates/all/qemu-efi-aarch64/filelist
