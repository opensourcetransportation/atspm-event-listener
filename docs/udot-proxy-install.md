# Install or upgrade the UDOT staging Event Listener with a proxy

Extract the Windows release ZIP to a separate folder, such as
`C:\Temp\ATSPM-EventListener-win-x64`. Use Administrator PowerShell on the
listener server. Have UDOT's staging instance connection name, service-account
JSON path, and staging database settings ready. Keep keys and database
credentials on the server.

## 1. Install or upgrade the listener

For the existing UDOT staging listener, paste this block into Administrator
PowerShell. Adjust the paths and UDP port to match the installation.

```powershell
$release = 'C:\Temp\ATSPM-EventListener-win-x64'
$install = 'C:\Services\ATSPM-SpeedListener-win-x64'
$listenerService = 'AtspmSpeedListener'
Get-ChildItem -LiteralPath $release -File -Recurse | Unblock-File
& "$release\deploy\Upgrade-Service.ps1" -SourcePath $release -InstallPath $install -ServiceName $listenerService -ExpectedPort 10089
```

The upgrade switches the existing service to `EventListener.exe` and retains
its ID, configuration and dependencies. If it already uses the intended
staging proxy, go directly to verification.

For a fresh installation, extract the same ZIP into a separate install folder
such as `C:\Services\ATSPM-EventListener-win-x64`. Set
`SpeedListenerConfiguration.UdpPort` in that folder's `appsettings.json` to
the free UDP port assigned to the new listener. Keep the old UDOT speed
listener and its UDP port in service. Paste this block into Administrator
PowerShell after adjusting the paths. Enter the sensor IPs or subnets as a
comma-separated list when prompted.

```powershell
$release = 'C:\Temp\ATSPM-EventListener-win-x64'
$install = 'C:\Services\ATSPM-EventListener-win-x64'
$listenerService = 'AtspmEventListener'
$sensorSources = (Read-Host 'Allowed sensor IP addresses or CIDR ranges, separated by commas') -split '\s*,\s*'
Get-ChildItem -LiteralPath $release,$install -File -Recurse | Unblock-File
& "$release\deploy\Install-Service.ps1" -InstallPath $install -ServiceName $listenerService -SensorRemoteAddress $sensorSources
```

Start the new listener in Step 4 after the proxy and database settings are ready.

## 2. Install a dedicated staging proxy

Place UDOT's Cloud SQL Auth Proxy v2 Windows executable in a dedicated folder
under a unique filename, such as the one below. Choose a free loopback TCP port.
In the same Administrator PowerShell window, review the paths and paste this
block. Enter the instance as `PROJECT_ID:REGION:INSTANCE_NAME` without quotes.

```powershell
$proxyExe = 'C:\Services\UDOT-Staging-ATSPM-CloudSQL-Proxy\udot-staging-atspm-sql-proxy.exe'
$proxyService = 'UdotAtspmStagingCloudSqlProxy'
$proxyPort = 15433
$instance = Read-Host 'Staging Cloud SQL instance connection name (PROJECT_ID:REGION:INSTANCE_NAME)'
$keyFile = (Read-Host 'Full path to staging service-account JSON').Trim('"')
& "$release\deploy\Install-CloudSqlProxyService.ps1" -ProxyExe $proxyExe -CredentialFile $keyFile -Instance $instance -ProxyServiceName $proxyService -DisplayName 'UDOT Staging ATSPM Cloud SQL Proxy' -ListenerServiceName $listenerService -Port $proxyPort
```

The installer creates an automatic proxy service bound to `127.0.0.1`, adds
it as a listener dependency, and prints the dependency backup and proxy log
paths. The dedicated service and executable name keep this setup separate
from UDOT's existing proxies and scheduled jobs.

## 3. Point the listener at the proxy

Paste this block into the same Administrator PowerShell window to stop the
selected listener, make a configuration backup, and open the file in Notepad.
Keep the backup private because it can contain database credentials.

```powershell
$ErrorActionPreference = 'Stop'
$config = Join-Path $install 'appsettings.json'
Copy-Item -LiteralPath $config -Destination "$config.before-proxy-$(Get-Date -Format yyyyMMdd-HHmmss).bak"
Stop-Service -Name $listenerService
notepad.exe $config
```

In `appsettings.json`, update the staging connections under
`DatabaseConfiguration` to use host `127.0.0.1` and the proxy TCP port chosen
above. Use UDOT's staging database names and credentials and keep
`RunMigrations` set to `false`. Save and close Notepad.

## 4. Verify

Paste these commands into the same Administrator PowerShell window. If you
skipped proxy setup because it was already configured, use the existing proxy
values for the proxy service name and TCP port.

```powershell
Start-Service -Name $listenerService
Get-Service -Name $listenerService,$proxyService
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort $proxyPort -State Listen
$listener = Get-CimInstance Win32_Service -Filter "Name='$listenerService'"
$listener | Select-Object Name, DisplayName, State, ProcessId, PathName
Get-NetUDPEndpoint -OwningProcess $listener.ProcessId
Get-WinEvent -FilterHashtable @{LogName='Atspm'; ProviderName='AtspmSpeedListener'; StartTime=(Get-Date).AddMinutes(-10)} -MaxEvents 20
```

Check that the proxy is running, the listener owns the intended UDP port, and
new speed events appear in the staging database. If startup fails after the
configuration edit, stop the listener, restore the saved `appsettings.json`,
and start it again. See the [Windows guide](windows-service.md) for upgrade
rollback and service diagnostics.
