# Reusable deployment scripts

For containers, `compose.yml` builds the listener and defaults Docker logs to
10m × 3 files, with configurable limits for Debug capture. See
[logging and Docker configuration](../docs/logging.md).
Add `compose.debug.yml` for explicit Debug logging without log rotation.
Set `SPEED_LISTENER_TIME_ZONE` to the agency's IANA zone in the environment invoking
Compose (for example `America/Denver`). It is required and sets container `TZ`
for container local time. The listener uses `EventTimeZoneId=Local`; coordinates are ignored.

These are the maintained scripts for any agency deployment. They do not select a
GCP project, database host, sensor IP, production port, or existing legacy service.
Configure database and optional cloud logging settings through your agency's
configuration and secrets process. Application names such as `EventListener.exe`
and the shared event-log source identify the product rather than an agency.

| Script | Deployment inputs |
| --- | --- |
| `Install-CloudSqlProxyService.ps1` | Dedicated proxy executable, service-account key, instance connection name, proxy port and listener service ID |
| `Install-Service.ps1` | Required install directory and sensor addresses; configurable service/display/firewall names; built-in service account or dedicated credentials; UDP port read from settings |
| `Upgrade-Service.ps1` | Required source and install directories; configurable service name, timeout and expected port; observes a running service's effective UDP binding and preserves installed settings, identity and firewall |
| `Enable-StartupDiagnostics.ps1` | Required install directory; configurable service name, log path and timeout; uses the registered account |
| `Capture-RejectedPackets.ps1` | Required UDP port; optional sensor, duration, network components, output directory, filter name and capture size |
| `Test-ServiceSwitchover.ps1` | Required install directory, existing service name and target port; configurable candidate service, duration, timeout, firewall rule and log path |

The deployment scripts include PowerShell help. From the repository root:

```powershell
Get-Help .\deploy\Install-Service.ps1 -Full
Get-Help .\deploy\Test-ServiceSwitchover.ps1 -Examples
```

Open START-HERE.txt at the root of the Windows release ZIP to choose a guide.
The Windows release ZIP includes a complete multi-file publish, deployment
scripts, and Windows guides. Extract the ZIP to a separate source folder for
upgrades. Use the [Cloud SQL Auth Proxy guide](../docs/cloud-sql-proxy-install.md) for a deployment backed by Cloud SQL. The ignored build directory holds local
artifacts and historical scripts.

The scripts under `deploy/tests/` use temporary fixtures and mocked system commands. They
do not control real services or change firewall rules. CI runs them under both
PowerShell 7 and Windows PowerShell 5.1.

See [the Windows service guide](../docs/windows-service.md) for the deployment workflow.

Upgrade readiness observes the service's UDP bindings. If several sockets exist,
it uses the configured port when present, otherwise a unique wildcard listener
binding; connected or loopback client sockets do not make that binding ambiguous.
Use `-ExpectedPort` when multiple listener bindings still cannot be distinguished.
