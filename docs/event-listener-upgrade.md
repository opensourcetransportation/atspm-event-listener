# Upgrade an existing ATSPM Event Listener

Download or copy the new Windows release ZIP to
`C:\Temp\ATSPM-EventListener-win-x64.zip`. Use Administrator PowerShell.
If you already extracted this ZIP to `C:\Temp\ATSPM-EventListener-win-x64`,
skip the extraction block and run the upgrade block.

If the deployed service already uses the Event Listener name, pass its
registered ID, typically `AtspmEventListener`.
For an existing Speed Listener installation, pass its current service ID and
install folder. The upgrader updates its executable and local firewall program
filters in place. The service ID, UDP settings, account and proxy dependency
carry forward. On failure it attempts to restore the executable registration
and firewall filters. Group Policy firewall rules tied to the old executable
must be updated by the policy owner.

```powershell
$ErrorActionPreference = 'Stop'
$zip = 'C:\Temp\ATSPM-EventListener-win-x64.zip'
$source = 'C:\Temp\ATSPM-EventListener-win-x64'
if ((Test-Path -LiteralPath $source) -and (Get-ChildItem -LiteralPath $source -Force)) {
    throw "Use an empty release folder: $source"
}
Unblock-File -LiteralPath $zip
Expand-Archive -LiteralPath $zip -DestinationPath $source
```

Paste this block to upgrade the existing service in its installation folder:

```powershell
$source = 'C:\Temp\ATSPM-EventListener-win-x64'
Get-ChildItem -LiteralPath $source -File -Recurse | Unblock-File
& (Join-Path $source 'deploy\Upgrade-Service.ps1') -SourcePath $source `
    -InstallPath 'C:\Services\ATSPM-EventListener-win-x64' `
    -ServiceName 'AtspmEventListener' -TimeoutSeconds 90
```

For an installation from before the rename, use its registered folder and ID. For example,
`C:\Services\ATSPM-SpeedListener-win-x64` and `AtspmSpeedListener` if
those are still the folder and service ID.

The script validates that the registered executable belongs to the installation,
stops only the selected service (`-ServiceName`, default `AtspmSpeedListener`) with a bounded graceful wait, and backs up every
runtime file it will replace under `.upgrade-backups` inside the secured install
folder. It upgrades executables, assemblies, symbols, and the dependency/runtime
manifests, including nested satellite assemblies. It preserves all `appsettings*`
files, the `Configuration` directory, logs, service identity, environment and
firewall rules. Configure any newly required settings separately before upgrading.

A previously running service is restarted and must own the effective UDP port
observed before the upgrade, including environment, volume or command-line
overrides. Supply `-ExpectedPort` when the service has multiple UDP bindings or you
need an explicit readiness port. For a stopped service, the script reads the port
from appsettings.json unless `-ExpectedPort` is supplied.
A previously stopped service remains stopped. If copying or startup fails, the
script restores the previous runtime files, removes newly added runtime files,
and attempts to restore the original service state. During the rename, the
backup also includes the prior service command and firewall filters in `registration.json`.
Rollback failures are reported
with the backup path. No process is forcibly terminated, and unrelated services are never stopped by this upgrade script.

Retain backups until the upgraded service is verified; remove old backups later
using your normal maintenance process.


After the upgrade, confirm the service owns its expected UDP port and new
sensor events reach the intended database. If you are replacing a legacy
production collector with a separate service, follow the
[UDP port cutover guide](event-listener-udp-cutover.md).
