<#
.SYNOPSIS
Installs a dedicated Cloud SQL Auth Proxy service for the selected listener.
.DESCRIPTION
Takes over only a matching console proxy on the selected port. Adds a Windows
service dependency while preserving existing dependencies. Database settings
are edited separately in the listener's appsettings.json.
#>
#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    [Parameter(Mandatory=$true)][string]$ProxyExe,
    [Parameter(Mandatory=$true)][string]$CredentialFile,
    [Parameter(Mandatory=$true)][ValidatePattern('^[a-z0-9-]+:[a-z0-9-]+:[a-z0-9-]+$')][string]$Instance,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$ProxyServiceName='AtspmStagingCloudSqlProxy',
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string]$ListenerServiceName='AtspmEventListener',
    [string]$DisplayName='ATSPM Staging Cloud SQL Proxy',
    [ValidateRange(1,65535)][int]$Port=15432
)
$ErrorActionPreference='Stop'
function Invoke-NativeChecked([string]$File,[string[]]$Arguments) {
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$File failed with exit code $LASTEXITCODE." }
}
if (Get-Service -Name $ProxyServiceName -ErrorAction SilentlyContinue) {
    throw "Service $ProxyServiceName already exists; no existing proxy service was changed."
}
$ProxyExe=(Resolve-Path -LiteralPath $ProxyExe).Path
$CredentialFile=(Resolve-Path -LiteralPath $CredentialFile).Path
$folder=Split-Path -Parent $ProxyExe
if ($folder -eq [IO.Path]::GetPathRoot($folder)) { throw 'Use a dedicated proxy folder.' }
$registration=Get-CimInstance Win32_Service -Filter "Name='$ListenerServiceName'"
if (!$registration -or $registration.PathName -notmatch '(?:^|["\\/])(?:EventListener|SpeedListener)\.exe(?:"|\s|$)') {
    throw 'Select an installed ATSPM Event Listener service.'
}
$listener=Get-Service -Name $ListenerServiceName
if ($listener.Status -notin @('Running','Stopped')) { throw 'Wait for the listener to finish starting or stopping.' }
$wasRunning=$listener.Status -eq 'Running'
$dependencies=@($listener.ServicesDependedOn | ForEach-Object { $_.Name })
$manualProcessIds=@()
$owners=@(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
    Select-Object -ExpandProperty OwningProcess -Unique)
foreach ($ownerId in $owners) {
    $process=Get-CimInstance Win32_Process -Filter "ProcessId=$ownerId"
    $owningServices=@(Get-CimInstance Win32_Service -Filter "ProcessId=$ownerId")
    if (!$process -or $process.ExecutablePath -ine $ProxyExe -or
        $process.CommandLine -notlike "*$Instance*" -or $owningServices.Count -ne 0) {
        throw "Port $Port belongs to an unexpected process/service. No proxy was stopped."
    }
    $manualProcessIds += [int]$ownerId
}
# This folder must be dedicated to this proxy, not shared with other proxy services.
$sharedServices=@(Get-CimInstance Win32_Service | Where-Object {
    $_.PathName -and $_.PathName.IndexOf($folder+'\',[StringComparison]::OrdinalIgnoreCase) -ge 0
})
if ($sharedServices.Count) { throw 'The proxy folder is already used by another service; no changes made.' }
$key=Join-Path $folder 'service-account.json'
if ($CredentialFile -ine $key) {
    if (Test-Path -LiteralPath $key) { throw 'Destination key already exists; inspect it before retrying.' }
    Copy-Item -LiteralPath $CredentialFile -Destination $key
}
$logs=Join-Path $folder 'logs'
$null=New-Item -ItemType Directory -Path $logs -Force
# Numeric SIDs avoid localized Windows account names. Network Service gets no key write access.
Invoke-NativeChecked 'icacls.exe' @($folder,'/inheritance:r','/grant:r',
    '*S-1-5-18:(OI)(CI)(F)','*S-1-5-32-544:(OI)(CI)(F)','*S-1-5-20:(OI)(CI)(RX)')
Invoke-NativeChecked 'icacls.exe' @($key,'/inheritance:r','/grant:r',
    '*S-1-5-18:(F)','*S-1-5-32-544:(F)','*S-1-5-20:(R)')
Invoke-NativeChecked 'icacls.exe' @($logs,'/grant:r','*S-1-5-20:(OI)(CI)(M)')
$statePath=Join-Path $folder ('listener-before-proxy-'+(Get-Date -Format yyyyMMdd-HHmmss-fff)+'.json')
[ordered]@{ListenerServiceName=$ListenerServiceName;Dependencies=$dependencies;WasRunning=$wasRunning;ProxyServiceName=$ProxyServiceName} | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $statePath -Encoding UTF8
Write-Host "Dependency backup: $statePath"
$binary='"{0}" --address 127.0.0.1 --port {1} --credentials-file "{2}" "{3}"' -f $ProxyExe,$Port,$key,$Instance
New-Service -Name $ProxyServiceName -DisplayName $DisplayName -BinaryPathName $binary `
    -StartupType Automatic -DependsOn @('Tcpip','Dnscache') | Out-Null
Invoke-NativeChecked 'sc.exe' @('config',$ProxyServiceName,'obj=','NT AUTHORITY\NetworkService')
Invoke-NativeChecked 'sc.exe' @('failure',$ProxyServiceName,'reset=','86400','actions=','restart/5000/restart/15000/restart/60000')
Invoke-NativeChecked 'sc.exe' @('failureflag',$ProxyServiceName,'1')
try {
    if ($wasRunning) {
        Write-Host "Stopping only $ListenerServiceName for the proxy handoff..."
        $listener.Stop()
        $listener.WaitForStatus([System.ServiceProcess.ServiceControllerStatus]::Stopped,[TimeSpan]::FromSeconds(60))
    }
    foreach ($ownerId in $manualProcessIds) {
        # Recheck identity immediately before stopping only the verified console process.
        $process=Get-CimInstance Win32_Process -Filter "ProcessId=$ownerId"
        if ($process) {
            if ($process.ExecutablePath -ine $ProxyExe -or $process.CommandLine -notlike "*$Instance*") {
                throw 'Proxy process identity changed; refusing to stop it.'
            }
            Stop-Process -Id $ownerId
        }
    }
    $deadline=(Get-Date).AddSeconds(15)
    while (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
        if ((Get-Date) -gt $deadline) { throw "Port $Port did not become free." }
        Start-Sleep -Milliseconds 300
    }
    Start-Service -Name $ProxyServiceName
    $deadline=(Get-Date).AddSeconds(45)
    do {
        $proxy=Get-CimInstance Win32_Service -Filter "Name='$ProxyServiceName'"
        $bound=@(Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue |
            Where-Object { $_.OwningProcess -eq $proxy.ProcessId -and $_.LocalAddress -eq '127.0.0.1' })
        if ($proxy.State -eq 'Running' -and $bound.Count) { break }
        if ((Get-Date) -gt $deadline) { throw "Proxy not ready; inspect $logs\cloud-sql-proxy.log" }
        Start-Sleep -Seconds 1
    } while ($true)
    $updatedDependencies=@(@($dependencies)+@($ProxyServiceName) | Select-Object -Unique)
    Invoke-NativeChecked 'sc.exe' @('config',$ListenerServiceName,'depend=',($updatedDependencies -join '/'))
    if ($wasRunning) { Start-Service -Name $ListenerServiceName }
} catch {
    Write-Warning "Handoff failed: $($_.Exception.Message)"
    Write-Warning "Inspect $logs\cloud-sql-proxy.log. The listener may be stopped; other proxies were not changed."
    throw
}
Get-CimInstance Win32_Service -Filter "Name='$ProxyServiceName' OR Name='$ListenerServiceName'" |
    Select-Object Name,State,StartMode,StartName,ProcessId
Get-NetTCPConnection -LocalPort $Port -State Listen | Select-Object LocalAddress,LocalPort,OwningProcess
Write-Host "Proxy log: $logs\cloud-sql-proxy.log"
if ($manualProcessIds.Count) { Write-Host 'The console proxy window may now be closed.' }
Get-Content -LiteralPath (Join-Path $logs 'cloud-sql-proxy.log') -Tail 12 -ErrorAction SilentlyContinue
