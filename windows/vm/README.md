# A Windows 11 ARM build VM on a Mac (UTM)

How the Windows version was built and tried on an Apple Silicon Mac. Nothing here is needed on a real Windows PC.

1. **ISO**: CrystalFetch › Windows 11 › Apple Silicon › English › Download (~5 GB).
2. **Setup ISO** with this folder's `Autounattend.xml` and `wadb-setup.ps1`, plus UTM's guest tools
   (from `https://getutm.app/downloads/utm-guest-tools-latest.iso`: the `Drivers` folder and `utm-guest-tools-*.exe`),
   the OpenSSH server MSI for ARM64 (`OpenSSH-ARM64-v*.msi` from github.com/PowerShell/Win32-OpenSSH/releases) and an
   `authorized_keys` file with your public key:

   ```bash
   hdiutil makehybrid -iso -joliet -default-volume-name WADBSETUP -o wadb-win-setup.iso setupiso/
   ```

3. **VM** (UTM 5, AppleScript), both ISOs as USB CD drives, the Windows one first:

   ```applescript
   tell application "UTM"
     set vm to make new virtual machine with properties {backend:qemu, configuration:{name:"Windows 11 - Wireless ADB", ¬
       architecture:"aarch64", memory:7168, cpu cores:4, hypervisor:true, uefi:true, tpm:true, ¬
       drives:{{removable:true, source:(POSIX file "/path/Win11_arm64.iso"), interface:USB}, ¬
               {removable:true, source:(POSIX file "/path/wadb-win-setup.iso"), interface:USB}, ¬
               {interface:NVMe, guest size:65536}}, ¬
       network interfaces:{{mode:shared, hardware:"virtio-net-pci"}}, displays:{{hardware:"virtio-ramfb"}}}}
   end tell
   ```

   If it stops at the UEFI shell, type `FS0:\efi\boot\bootaa64.efi` and press a key when asked to boot from CD.
4. **Install** runs unattended (~15 min): Windows 11 Pro, local admin account `dev` with no password that signs in
   automatically, UAC off. The product key in `Autounattend.xml` is Microsoft's published generic KMS client key, the
   one UTM's own guest-tools ISO uses: it only selects the edition, and Windows stays unactivated. At first sign-in,
   `wadb-setup.ps1` installs the guest tools (VirtIO network and display drivers) and an OpenSSH server that accepts
   only the key from `authorized_keys`, and turns on long paths and Developer Mode.
5. **Tools**, over SSH (`ssh dev@<vm-ip>`; the VM's address is in `arp -an` on `bridge100`):

   ```powershell
   $w = "--exact", "--source", "winget", "--silent", "--accept-package-agreements", "--accept-source-agreements"
   winget install --id Git.Git @w
   winget install --id Microsoft.VisualStudio.2022.BuildTools @w --override "--quiet --wait --norestart --add Microsoft.VisualStudio.Component.VC.Tools.ARM64 --add Microsoft.VisualStudio.Component.Windows11SDK.26100"
   winget install --id Swift.Toolchain @w
   winget install --id Google.PlatformTools @w
   winget install --id Microsoft.DotNet.SDK.10 @w
   shutdown /r /t 0
   ```

   The app needs the Windows App Runtime 2.7.0 or later (`winget install Microsoft.WindowsAppRuntime.2`). Anything packaged as MSIX can't be
   installed from an SSH session (access denied): run it from the VM's desktop, or through a scheduled task that runs
   in the signed-in session. GUI apps must be started the same way, since an SSH session has no desktop.
6. **Sources**: copy the repository to `C:\src\AndroidWirelessDebug`, then follow [docs/DEVELOPMENT.md › Windows](../../docs/DEVELOPMENT.md#windows).

Memory: the Mac has 16 GB. The Windows VM gets 7 GB; with a second VM running (or merely paused, which keeps its RAM)
the Mac swaps and the VM crawls.
