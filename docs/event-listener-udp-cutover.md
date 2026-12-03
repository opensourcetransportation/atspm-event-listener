# Transfer the production UDP port to ATSPM Event Listener

Use this guide for a permanent cutover on the same server and address during
a maintenance window. Complete the [new listener installation](event-listener-install.md)
and [production proxy setup](cloud-sql-proxy-install.md) first. If the server address
and UDP port stay the same, sensors can keep sending to their current destination.
The optional switchover test script always returns the port after the test.

## 1. Confirm port ownership and transfer the port

Paste this read-only block into Administrator PowerShell. Set the IDs, port,
and rule name to match the installation. Use the replacement service's
installation folder and firewall rule. Confirm the
old service PID is the only process bound to the live port and the rule's
program is the replacement's executable. Record the original rule port and
legacy service startup setting, including whether it was delayed.

```powershell
$install = 'C:\Services\ATSPM-EventListener-win-x64'
$listenerService = 'AtspmEventListener'
$legacy = 'SpeedListener'
$liveUdpPort = 10088
$ruleName = "$listenerService-UDP"
Get-CimInstance Win32_Service |
    Where-Object Name -in @($legacy, $listenerService) |
    Select-Object Name, State, StartMode, ProcessId, PathName
Get-NetUDPEndpoint -LocalPort $liveUdpPort | Select-Object LocalAddress, OwningProcess
$rule = Get-NetFirewallRule -Name $ruleName -PolicyStore PersistentStore -ErrorAction Stop
$rule | Get-NetFirewallApplicationFilter
$rule | Get-NetFirewallPortFilter
```

When ready to cut over, paste this block into the same window. It saves the
replacement's current settings, stops both listeners in order, and checks
that the live port is free. If it reports an error, stop the cutover and use
the rollback steps below.

```powershell
$ErrorActionPreference = 'Stop'
if ($legacy -eq $listenerService) { throw 'Select two different services.' }
$config = Join-Path $install 'appsettings.json'
$portBackup = "$config.before-port-cutover-$(Get-Date -Format yyyyMMdd-HHmmss).bak"
Copy-Item -LiteralPath $config -Destination $portBackup
Write-Host "Pre-cutover settings: $portBackup"
foreach ($name in @($listenerService, $legacy)) {
    $service = Get-Service -Name $name
    if ($service.Status -ne 'Stopped') {
        if ($service.Status -ne 'StopPending') { $service.Stop() }
        $service.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped, [TimeSpan]::FromSeconds(90))
    }
}
if (Get-NetUDPEndpoint -LocalPort $liveUdpPort -ErrorAction SilentlyContinue) {
    throw "UDP $liveUdpPort is still in use."
}
notepad.exe $config
```

Change `SpeedListenerConfiguration.UdpPort` to the production UDP port. If
the service uses a CLI, environment, or supplemental configuration override,
record and change the effective setting there as well. Save and close Notepad.
Paste the following block into the same PowerShell window to move the
replacement's firewall rule and start the replacement:

```powershell
$rule | Get-NetFirewallPortFilter | Set-NetFirewallPortFilter -LocalPort $liveUdpPort
Start-Service -Name $listenerService
```

For a Group Policy managed rule, have the policy owner apply the equivalent
UDP port change for the replacement executable before starting the listener.
The proxy TCP port stays as configured in the proxy guide.

## 2. Verify or roll back

Use the verification commands below. Confirm the replacement service PID owns the live
UDP port, the proxy is running, and events from known sensors appear in the
production database. Check for publish failures and confirm the old listener
is stopped. Paste this block into the same Administrator PowerShell window to check the
listener's service state, socket ownership, and recent event log:

```powershell
$listener = Get-CimInstance Win32_Service -Filter "Name='$listenerService'"
$listener | Select-Object Name, DisplayName, State, ProcessId, PathName
Get-NetUDPEndpoint -OwningProcess $listener.ProcessId
Get-WinEvent -FilterHashtable @{LogName='Atspm'; ProviderName='AtspmSpeedListener'; StartTime=(Get-Date).AddMinutes(-10)} -MaxEvents 20
```

Once accepted, set the old service to Manual startup so it cannot reclaim the
port at reboot. Keep its configuration and firewall rule available until your rollback window closes.

If the cutover fails, stop the replacement and wait for it to release the
production UDP port. Restore the old service's startup setting if changed,
start the old service, and verify it owns the live port and is writing events
again. Restore the replacement's saved `appsettings.json`, any port override,
and its original firewall rule port. Leave the replacement stopped until you are ready to retry. Keep the settings backup private.
