# SystemBox for Windows

## Engine

The Windows backend uses QEMU system emulation. On x64 Windows, QEMU can use Windows Hypervisor Platform (WHPX) when the Windows feature and CPU virtualization support are available; otherwise QEMU may use its software TCG accelerator and run much more slowly.

The app can install QEMU through the Windows Package Manager package ID `SoftwareFreedomConservancy.QEMU`, search common installation folders and PATH, or let the user select `qemu-system-x86_64.exe` manually.

## Install QEMU manually

Run PowerShell and execute:

```powershell
winget install --exact --id SoftwareFreedomConservancy.QEMU
```

Or run `Install-QEMU.ps1` from this folder. The SystemBox app also has an install button; it asks Windows Package Manager to perform the installation.

## Current guest scope

The initial launcher targets x86_64 ISO and supported virtual disk formats. ARM guests require a separate `qemu-system-aarch64.exe` path and architecture-specific machine/firmware settings; they are not silently treated as x86_64. Android firmware packages, macOS DMGs, and iOS IPSW files are not generic bootable VM images.
