# Install a new ATSPM Event Listener for production

Use this guide to install a separate Windows service for production. For an existing Event Listener that needs a new
build, see the [upgrade guide](event-listener-upgrade.md).

## 1. Extract the release and configure the listener

Download or copy the Windows release ZIP to
`C:\Temp\ATSPM-EventListener-win-x64.zip` on the production Windows server.
Create `C:\Temp` first if needed. Confirm the service ID is unused, then paste
this block into Administrator PowerShell. Use empty destinations. The copy
under `C:\Temp` supplies the deployment scripts, and the Windows service
runs from the copy under `C:\Services`.

```powershell
$ErrorActionPreference = 'Stop'
$zip = 'C:\Temp\ATSPM-EventListener-win-x64.zip'
$release = 'C:\Temp\ATSPM-EventListener-win-x64'
$install = 'C:\Services\ATSPM-EventListener-win-x64'
```

If you already extracted this ZIP into the release folder to read
`START-HERE.txt`, skip the next block. Otherwise, paste it into the same window:

```powershell
if ((Test-Path -LiteralPath $release) -and (Get-ChildItem -LiteralPath $release -Force)) {
    throw "Use an empty release folder: $release"
}
Unblock-File -LiteralPath $zip
Expand-Archive -LiteralPath $zip -DestinationPath $release
```

Paste this block into the same window to prepare the separate service folder:

```powershell
if ((Test-Path -LiteralPath $install) -and (Get-ChildItem -LiteralPath $install -Force)) {
    throw "Use an empty installation folder: $install"
}
Unblock-File -LiteralPath $zip
Expand-Archive -LiteralPath $zip -DestinationPath $install
```

Edit the copy of `appsettings.json` next to
`EventListener.exe` in `C:\Services\ATSPM-EventListener-win-x64`.

Use an unused **UDP** port while preparing the service. The example uses
`10089`. If another service already owns it, choose another free port and
leave the existing service running. Set `EventTimeZoneId` to `"Local"` to use the
Windows server's time zone. Confirm it with `Get-TimeZone`. Keep the shipped
batching and logging settings unless your deployment requires different values.

This example shows the sections to edit for PostgreSQL through a proxy on
the same server. Merge these settings into the installed file and keep any
other settings that apply. Use strict JSON without comments so the Windows
PowerShell installer can read it. Replace every placeholder with the value
for that database context before starting the listener.

```json
{
  "SpeedListenerConfiguration": {
    "UdpPort": 10089,
    "EventTimeZoneId": "Local"
  },
  "DatabaseConfiguration": {
    "ConfigContext": {
      "DBType": "PostgreSql",
      "Host": "127.0.0.1",
      "Port": 15433,
      "Database": "<production configuration database>",
      "User": "<configuration database login>",
      "Password": "<configuration database password>",
      "RunMigrations": false
    },
    "EventLogContext": {
      "DBType": "PostgreSql",
      "Host": "127.0.0.1",
      "Port": 15433,
      "Database": "<production event log database>",
      "User": "<event log database login>",
      "Password": "<event log database password>",
      "RunMigrations": false
    },
    "AggregationContext": {
      "DBType": "PostgreSql",
      "Host": "127.0.0.1",
      "Port": 15433,
      "Database": "<production aggregation database>",
      "User": "<aggregation database login>",
      "Password": "<aggregation database password>",
      "RunMigrations": false
    },
    "IdentityContext": {
      "DBType": "PostgreSql",
      "Host": "127.0.0.1",
      "Port": 15433,
      "Database": "<production identity database>",
      "User": "<identity database login>",
      "Password": "<identity database password>",
      "RunMigrations": false
    }
  }
}
```

`ConfigContext` points to the current production configuration database that
contains the locations and active speed devices. `EventLogContext` is where
the listener writes speed events. Supply valid settings for all four contexts.
If a context uses a different approved proxy endpoint, use that endpoint for
that context. Retain any production database provider options required by your database configuration.

The database `Port` is the proxy's local **TCP** port (`15433` here). Match it
to the port selected in the [proxy guide](cloud-sql-proxy-install.md).
The Cloud SQL instance name and service-account JSON are entered during proxy
setup. The `User` and `Password` in `appsettings.json` are database credentials.
Keep the filled file on the server.

## 2. Register the new service

Paste this block into the same Administrator PowerShell window.
Enter the allowed sensor IPs or CIDR ranges when prompted.

```powershell
$listenerService = 'AtspmEventListener'
$sensorSources = (Read-Host 'Allowed sensor IP addresses or CIDR ranges, separated by commas') -split '\s*,\s*'
Get-ChildItem -LiteralPath $release,$install -File -Recurse | Unblock-File
& "$release\deploy\Install-Service.ps1" -InstallPath $install -ServiceName $listenerService -SensorRemoteAddress $sensorSources
```

## 3. Set up the proxy and verify

Leave the new service stopped while following the
[production proxy guide](cloud-sql-proxy-install.md). If you entered the database
settings above, confirm they match the proxy endpoint you installed. Confirm the
database destination and server time zone before allowing production writes.

For a same-server replacement, follow the [UDP port cutover guide](event-listener-udp-cutover.md).

For a new sensor destination, coordinate the sensor and upstream firewall
changes. Start the service with `Start-Service -Name $listenerService` in the same
Administrator PowerShell window. Confirm it owns its assigned UDP port and
new sensor events reach the intended production database.
