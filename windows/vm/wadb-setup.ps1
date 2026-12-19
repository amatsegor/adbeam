# First-logon setup of the Windows build VM (run by Autounattend.xml from the setup ISO).
# Installs UTM's guest tools (VirtIO network/display drivers, SPICE agent) and an OpenSSH server
# that accepts the key in authorized_keys, so the Mac can drive builds over SSH.
param([string]$Drive = "E:")
$ErrorActionPreference = "Continue"
Start-Transcript -Path C:\wadb-setup.log -Append

# Never sleep or blank the screen: the VM is a build box.
powercfg /change monitor-timeout-ac 0
powercfg /change standby-timeout-ac 0

$tools = Get-ChildItem "$Drive\utm-guest-tools-*.exe" | Select-Object -First 1
if ($tools) {
    Write-Output "Installing $($tools.FullName)"
    Start-Process -FilePath $tools.FullName -ArgumentList "/S" -Wait
}

$msi = Get-ChildItem "$Drive\OpenSSH-ARM64-*.msi" | Select-Object -First 1
Write-Output "Installing $($msi.FullName)"
Start-Process msiexec.exe -ArgumentList "/i `"$($msi.FullName)`" /qn /norestart" -Wait

# Key-only login for the Administrators group.
$key = Get-Content "$Drive\authorized_keys" -Raw
$keys = "C:\ProgramData\ssh\administrators_authorized_keys"
New-Item -ItemType Directory -Force C:\ProgramData\ssh | Out-Null
Set-Content -Path $keys -Value $key -Encoding ascii
icacls $keys /inheritance:r /grant "Administrators:F" /grant "SYSTEM:F"

New-ItemProperty -Path HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -PropertyType String -Force `
    -Value "C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe" | Out-Null
Set-Service sshd -StartupType Automatic
Start-Service sshd
New-NetFirewallRule -Name "OpenSSH-Server-In-TCP-wadb" -DisplayName "OpenSSH Server (sshd)" -Enabled True `
    -Direction Inbound -Protocol TCP -Action Allow -LocalPort 22 -ErrorAction SilentlyContinue
New-NetFirewallRule -Name "ICMPv4-In-wadb" -DisplayName "Ping" -Protocol ICMPv4 -IcmpType 8 -Direction Inbound `
    -Action Allow -ErrorAction SilentlyContinue

# Long paths: SwiftPM build trees get deep.
New-ItemProperty -Path HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem -Name LongPathsEnabled -Value 1 `
    -PropertyType DWORD -Force | Out-Null
# Developer Mode (symlinks without elevation, which SwiftPM uses).
New-ItemProperty -Path HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock -Name AllowDevelopmentWithoutDevLicense `
    -Value 1 -PropertyType DWORD -Force | Out-Null

Start-Sleep -Seconds 10
Get-NetConnectionProfile | Set-NetConnectionProfile -NetworkCategory Private -ErrorAction SilentlyContinue
Get-NetIPAddress -AddressFamily IPv4 | Format-Table -AutoSize
Write-Output "wadb-setup done"
Stop-Transcript
