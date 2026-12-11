# SystemBox for iOS and iPadOS

A native iOS guest-VM backend is not implemented. iOS app sandboxing, code-signing rules, App Store requirements, and restrictions on JIT/dynamic code generation constrain emulators.

A UTM/QEMU-style emulator can run some guest operating systems on supported iOS/iPadOS configurations, but performance and capabilities vary by installation method and device. This does not mean an IPSW can be booted as a generic iOS virtual machine. SystemBox will keep IPSW recognition separate from VM boot support.
