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
