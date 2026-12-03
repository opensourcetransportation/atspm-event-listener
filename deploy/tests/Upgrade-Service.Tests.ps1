# Runs without Administrator access and never controls real services.
[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
if (-not ('System.ServiceProcess.ServiceControllerStatus' -as [type])) {
    Add-Type -AssemblyName System.ServiceProcess
}
$scriptPath = Join-Path (Split-Path $PSScriptRoot -Parent) 'Upgrade-Service.ps1'
$upgrade = [scriptblock]::Create((Get-Content -LiteralPath $scriptPath -Raw).Replace('#Requires -RunAsAdministrator', ''))
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('atspm-upgrade-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
New-Item -ItemType Directory -Path $testRoot | Out-Null

function Get-Service {
    param([string]$Name)
    if ($Name -ne $script:expectedServiceName) { throw 'Attempt to control another service.' }
    return $script:fakeService
}
function Get-CimInstance {
    param([string]$ClassName, [string]$Filter)
    if ($Filter -ne "Name='$script:expectedServiceName'") { throw 'Unexpected service query.' }
    [pscustomobject]@{ PathName = $script:registeredCommand; DisplayName = $script:displayName; State = $script:fakeService.Status; ProcessId = 42 }
}
function Invoke-CimMethod {
    param($InputObject, [string]$MethodName, [hashtable]$Arguments)
    if ($MethodName -ne 'Change' -or $Arguments.Count -ne 2) { throw 'Unexpected registration update.' }
    $script:registeredCommand = $Arguments.PathName
    $script:displayName = $Arguments.DisplayName
    $script:registrationUpdates++
    [pscustomobject]@{ ReturnValue = 0 }
}
function Get-NetFirewallApplicationFilter {
    param($PolicyStore)
    if ($PolicyStore -ne 'PersistentStore') { throw 'Unexpected firewall policy store.' }
    $script:firewallFilter
    $script:unrelatedFilter
}
function Set-NetFirewallApplicationFilter {
    param($InputObject, [string]$Program)
    if ($InputObject.InstanceID -ne 'selected') { throw 'Unrelated firewall rule was modified.' }
    $InputObject.Program = $Program
}
function Start-Service {
    param([string]$Name)
    if ($Name -ne $script:expectedServiceName) { throw 'Attempt to start another service.' }
    $script:startCount++
    if ($script:failFirstStart -and $script:startCount -eq 1) { throw 'Simulated startup failure.' }
    $script:fakeService.Status = 'Running'
}
function Get-NetUDPEndpoint {
    [CmdletBinding()]
    param([int]$LocalPort, [int]$OwningProcess)
    if ($OwningProcess) {
        foreach ($boundPort in $script:observedPorts) {
            $address = if ($script:loopbackPorts -contains $boundPort) { '127.0.0.1' } else { '0.0.0.0' }
            [pscustomobject]@{ OwningProcess = 42; LocalPort = $boundPort; LocalAddress = $address }
        }
        return
    }
    if ($LocalPort -ne $script:expectedPort) { throw 'Installed UDP port was changed.' }
    if ($script:failFirstBind -and $script:startCount -eq 1) { return }
    [pscustomobject]@{ OwningProcess = 42 }
}
function Copy-Item {
    param([string]$LiteralPath, [string]$Destination, [switch]$Force)
    if ($script:failCopy -and $LiteralPath -eq (Join-Path $script:source 'EventListener.runtimeconfig.json')) {
        throw 'Simulated copy failure.'
    }
    Microsoft.PowerShell.Management\Copy-Item -LiteralPath $LiteralPath -Destination $Destination -Force:$Force
}
function Assert-Equal($Expected, $Actual, [string]$Message) {
    if ($Expected -cne $Actual) { throw "Assertion failed: $Message" }
}
function New-Scenario([string]$Name, [string]$State = 'Running', [int]$Port = 15000, [string]$ServiceName = 'AtspmSpeedListener') {
    $script:expectedPort = $Port
    $script:observedPorts = @($Port)
    $script:loopbackPorts = @()
    $script:expectedServiceName = $ServiceName
    $script:originalSettings = '{"SpeedListenerConfiguration":{"UdpPort":' + $Port + '}}'
    $root = Join-Path $testRoot $Name
    $script:source = Join-Path $root 'source'
    $script:install = Join-Path $root 'installed'
    New-Item -ItemType Directory -Path $script:source, $script:install -Force | Out-Null
    foreach ($name in @('EventListener.exe','EventListener.dll','EventListener.deps.json','EventListener.runtimeconfig.json')) {
        [IO.File]::WriteAllText((Join-Path $script:source $name), "new $name")
        [IO.File]::WriteAllText((Join-Path $script:install $name), "old $name")
    }
    [IO.File]::WriteAllText((Join-Path $script:source 'NewDependency.dll'), 'new dependency')
    [IO.File]::WriteAllText((Join-Path $script:source 'appsettings.json'), 'must never replace installed settings')
    [IO.File]::WriteAllText((Join-Path $script:install 'appsettings.json'), $script:originalSettings)
    [IO.File]::WriteAllText((Join-Path $script:install 'startup-diagnostic.log'), 'preserve log')
    New-Item -ItemType Directory -Path (Join-Path $script:source 'Configuration'), (Join-Path $script:install 'Configuration') | Out-Null
    [IO.File]::WriteAllText((Join-Path $script:source 'Configuration\Custom.dll'), 'must not replace configuration')
    [IO.File]::WriteAllText((Join-Path $script:install 'Configuration\Custom.dll'), 'preserve configuration')
    New-Item -ItemType Directory -Path (Join-Path $script:source 'fr') | Out-Null
    [IO.File]::WriteAllText((Join-Path $script:source 'fr\EventListener.resources.dll'), 'satellite assembly')
    $script:registeredExe = Join-Path $script:install 'EventListener.exe'
    $script:registeredCommand = '"{0}" listener' -f $script:registeredExe
    $script:displayName = 'ATSPM Event Listener'
    $script:firewallFilter = [pscustomobject]@{ InstanceID = 'selected'; Program = $null }
    $script:unrelatedFilter = [pscustomobject]@{ InstanceID = 'legacy'; Program = 'C:\Other\SpeedListener.exe' }
    $script:registrationUpdates = 0
    $script:fakeService = [pscustomobject]@{ Status = $State }
    $script:fakeService | Add-Member ScriptMethod Stop { $script:stopCount++; $this.Status = 'Stopped' }
    $script:fakeService | Add-Member ScriptMethod WaitForStatus {
        param($Status, $Timeout)
        if ($this.Status -ne $Status.ToString()) { throw 'Unexpected service state.' }
    }
    $script:startCount = 0
    $script:stopCount = 0
    $script:failFirstStart = $false
    $script:failFirstBind = $false
    $script:failCopy = $false
}
function Assert-Preserved {
    Assert-Equal $script:originalSettings ([IO.File]::ReadAllText((Join-Path $script:install 'appsettings.json'))) 'Settings preserved'
    Assert-Equal 'preserve log' ([IO.File]::ReadAllText((Join-Path $script:install 'startup-diagnostic.log'))) 'Log preserved'
    Assert-Equal 'preserve configuration' ([IO.File]::ReadAllText((Join-Path $script:install 'Configuration\Custom.dll'))) 'Configuration preserved'
}
function Assert-UpgradeFails {
    $failed = $false
    try { & $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1 }
    catch { $failed = $true }
    if (!$failed) { throw 'Expected upgrade failure.' }
}

New-Scenario 'running'
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
Assert-Preserved
Assert-Equal 'new EventListener.dll' ([IO.File]::ReadAllText((Join-Path $script:install 'EventListener.dll'))) 'DLL upgraded'
Assert-Equal 'satellite assembly' ([IO.File]::ReadAllText((Join-Path $script:install 'fr\EventListener.resources.dll'))) 'Nested runtime copied'
Assert-Equal 'Running' $script:fakeService.Status 'Running state restored'
$backup = Get-ChildItem -LiteralPath (Join-Path $script:install '.upgrade-backups') -Directory | Select-Object -First 1
Assert-Equal 'old EventListener.dll' ([IO.File]::ReadAllText((Join-Path $backup.FullName 'EventListener.dll'))) 'Old DLL backed up'

New-Scenario 'custom' 'Running' 25000 'RegionalSpeedListener'
& $upgrade -SourcePath $script:source -InstallPath $script:install -ServiceName $script:expectedServiceName -TimeoutSeconds 1
Assert-Preserved
Assert-Equal 'Running' $script:fakeService.Status 'Custom service restarted'

New-Scenario 'stopped' 'Stopped'
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
Assert-Equal 'Stopped' $script:fakeService.Status 'Stopped state preserved'
Assert-Equal 0 $script:startCount 'Stopped service was not started'
Assert-Preserved

New-Scenario 'effective-port'
$script:expectedPort = 26000
$script:observedPorts = @(26000)
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
Assert-Preserved
Assert-Equal 'Running' $script:fakeService.Status 'Effective port used instead of appsettings port'

New-Scenario 'explicit-port'
$script:expectedPort = 27000
$script:observedPorts = @(27000, 27001)
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1 -ExpectedPort 27000
Assert-Preserved

New-Scenario 'extra-config'
$script:observedPorts = @($script:expectedPort, 55001)
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
Assert-Preserved

New-Scenario 'extra-override'
$script:expectedPort = 26000
$script:observedPorts = @(26000, 55001)
$script:loopbackPorts = @(55001)
& $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
Assert-Preserved

New-Scenario 'ambiguous-port'
$script:observedPorts = @(27000, 27001)
Assert-UpgradeFails
Assert-Equal 0 $script:stopCount 'Ambiguous port rejected before stopping'

New-Scenario 'rollback'
$script:failFirstStart = $true
Assert-UpgradeFails
Assert-Equal 'old EventListener.dll' ([IO.File]::ReadAllText((Join-Path $script:install 'EventListener.dll'))) 'Old DLL restored'
Assert-Equal $false (Test-Path -LiteralPath (Join-Path $script:install 'NewDependency.dll')) 'New dependency removed'
Assert-Equal $false (Test-Path -LiteralPath (Join-Path $script:install 'fr\EventListener.resources.dll')) 'New nested asset removed'
Assert-Equal 'Running' $script:fakeService.Status 'Old service restarted'
Assert-Preserved

New-Scenario 'copy-failure'
$script:failCopy = $true
Assert-UpgradeFails
Assert-Equal 'old EventListener.dll' ([IO.File]::ReadAllText((Join-Path $script:install 'EventListener.dll'))) 'Copy failure restores old DLL'
Assert-Equal $false (Test-Path -LiteralPath (Join-Path $script:install 'NewDependency.dll')) 'Copy failure removes new asset'
Assert-Equal 'Running' $script:fakeService.Status 'Copy failure restores service'
Assert-Preserved

New-Scenario 'bind-failure'
$script:failFirstBind = $true
Assert-UpgradeFails
Assert-Equal 'old EventListener.dll' ([IO.File]::ReadAllText((Join-Path $script:install 'EventListener.dll'))) 'Bind failure restores old DLL'
Assert-Equal 'Running' $script:fakeService.Status 'Bind failure restores service'
Assert-Preserved

New-Scenario 'wrong-service-path'
$script:registeredCommand = '"{0}" listener' -f (Join-Path $script:source 'EventListener.exe')
Assert-UpgradeFails
Assert-Equal 0 $script:stopCount 'Wrong service was not stopped'

New-Scenario 'incomplete-package'
Remove-Item -LiteralPath (Join-Path $script:source 'EventListener.deps.json')
Assert-UpgradeFails
Assert-Equal 0 $script:stopCount 'Incomplete package rejected before stopping'

New-Scenario 'overlapping-paths'
$script:source = $script:install
Assert-UpgradeFails
Assert-Equal 0 $script:stopCount 'Overlapping paths rejected before stopping'

foreach ($startupFails in @($false,$true)) {
    New-Scenario "migration-$startupFails"
    $oldExe = Join-Path $script:install 'SpeedListener.exe'
    [IO.File]::WriteAllText($oldExe, 'old binary')
    $oldCommand = '"{0}" listener --port 15000' -f $oldExe
    $script:registeredCommand = $oldCommand
    $script:displayName = 'ATSPM Speed Listener'
    $script:firewallFilter.Program = $oldExe
    $script:failFirstStart = $startupFails
    if ($startupFails) {
        Assert-UpgradeFails
        Assert-Equal $oldCommand $script:registeredCommand 'Rollback restores service command'
        Assert-Equal 'ATSPM Speed Listener' $script:displayName 'Rollback restores display name'
        Assert-Equal $oldExe $script:firewallFilter.Program 'Rollback restores firewall program'
        Assert-Equal 2 $script:registrationUpdates 'Registration changed and restored'
    } else {
        & $upgrade -SourcePath $script:source -InstallPath $script:install -TimeoutSeconds 1
        Assert-Equal ($oldCommand.Replace('SpeedListener.exe','EventListener.exe')) $script:registeredCommand 'New executable with original arguments'
        Assert-Equal 'ATSPM Event Listener' $script:displayName 'Updated product display name'
        Assert-Equal $script:registeredExe $script:firewallFilter.Program 'New firewall program'
        Assert-Equal 1 $script:registrationUpdates 'Existing service updated once'
    }
    Assert-Equal 'Running' $script:fakeService.Status 'Listener returned to running state'
    Assert-Preserved
}
Write-Host 'PASS: all upgrade scenarios. No real services were controlled.'
Write-Host "Test files: $testRoot"
