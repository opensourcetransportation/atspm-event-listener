# Install the Cloud SQL Auth Proxy as a Windows service

Use this guide after registering the new listener with the
[new installation guide](event-listener-install.md). The listener can remain
stopped throughout proxy setup. Have the production Cloud SQL instance
connection name, service-account JSON path, and database settings ready.
Keep keys, credentials, and configuration backups on the server.

## 1. Install the production proxy

Place the Cloud SQL Auth Proxy v2 Windows executable in the dedicated
proxy folder shown below under a unique filename. The listener's scripts
still run from `C:\Temp\ATSPM-EventListener-win-x64`, and its
`appsettings.json` stays in `C:\Services\ATSPM-EventListener-win-x64`.
Choose an unused loopback TCP port.
If a dedicated production proxy is already available, verify its instance,
address, TCP port, and listener dependency before reusing it.

In Administrator PowerShell, review the paths and paste this block. Use the
listener service ID and extracted release folder from the install guide.
Enter the instance as `PROJECT_ID:REGION:INSTANCE_NAME` without quotes.

```powershell
$release = 'C:\Temp\ATSPM-EventListener-win-x64'
$listenerService = 'AtspmEventListener'
$proxyExe = 'C:\Services\ATSPM-Production-CloudSQL-Proxy\atspm-production-sql-proxy.exe'
$proxyService = 'AtspmProductionCloudSqlProxy'
$proxyPort = 15433
$instance = Read-Host 'Production Cloud SQL instance connection name (PROJECT_ID:REGION:INSTANCE_NAME)'
$keyFile = (Read-Host 'Full path to production service-account JSON').Trim('"')
& "$release\deploy\Install-CloudSqlProxyService.ps1" -ProxyExe $proxyExe -CredentialFile $keyFile -Instance $instance -ProxyServiceName $proxyService -DisplayName 'ATSPM Production Cloud SQL Proxy' -ListenerServiceName $listenerService -Port $proxyPort
```

The installer creates an automatic proxy service bound to `127.0.0.1` and
adds it as a dependency of the selected listener. Record the printed
dependency backup and proxy log paths. The unique service and executable
names keep this proxy separate from the existing proxies and scheduled jobs.

## 2. Update appsettings.json

With the listener stopped, back up its `appsettings.json`. In the same
Administrator PowerShell window, adjust `$install` and paste this block:

```powershell
$ErrorActionPreference = 'Stop'
$install = 'C:\Services\ATSPM-EventListener-win-x64'
if ((Get-Service -Name $listenerService).Status -ne 'Stopped') {
    throw 'Stop the selected Event Listener before editing its configuration.'
}
$config = Join-Path $install 'appsettings.json'
Copy-Item -LiteralPath $config -Destination "$config.before-proxy-$(Get-Date -Format yyyyMMdd-HHmmss).bak"
notepad.exe $config
```

Under `DatabaseConfiguration`, point the required connections to
`127.0.0.1` and the proxy TCP port. Use your production database names and
credentials and keep `RunMigrations` false. Save and close Notepad. The
listener UDP port is configured separately.

## 3. Verify and return to the install guide

Paste this block into the same Administrator PowerShell window:

```powershell
Get-Service -Name $proxyService
(Get-Service -Name $listenerService).ServicesDependedOn | Select-Object Name, Status
Get-NetTCPConnection -LocalAddress 127.0.0.1 -LocalPort $proxyPort -State Listen
```

Confirm the proxy is listening and listed as a dependency. Check the proxy
logs for connection errors. Verify database writes after the listener is
started using the [new installation guide](event-listener-install.md) or [UDP port cutover guide](event-listener-udp-cutover.md).
