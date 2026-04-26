#Requires -Version 5.1
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [string]$Webhook,
    [string]$Secret
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = $PSScriptRoot
$sourceHookPath = Join-Path $repoRoot '.claude\hooks\notify-feishu.ps1'
$sourceExampleConfigPath = Join-Path $repoRoot '.claude\notify-feishu.local.example.json'

$userClaudeDir = Join-Path $env:USERPROFILE '.claude'
$userHooksDir = Join-Path $userClaudeDir 'hooks'
$globalHookPath = Join-Path $userHooksDir 'notify-feishu.ps1'
$settingsPath = Join-Path $userClaudeDir 'settings.json'
$exampleConfigPath = Join-Path $userClaudeDir 'notify-feishu.local.example.json'
$actualConfigPath = Join-Path $userClaudeDir 'notify-feishu.local.json'

function Ensure-NoteProperty {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)]$Value
    )

    if ($Object.PSObject.Properties.Match($Name).Count -gt 0) {
        return
    }

    $Object | Add-Member -NotePropertyName $Name -NotePropertyValue $Value
}

function Remove-NotifyHookEntries {
    param(
        [Parameter(Mandatory = $true)]$HooksRoot,
        [Parameter(Mandatory = $true)][string]$EventName
    )

    if (-not ($HooksRoot.PSObject.Properties.Match($EventName).Count -gt 0) -or $null -eq $HooksRoot.$EventName) {
        return
    }

    $filteredEntries = @()
    foreach ($entry in @($HooksRoot.$EventName)) {
        $remainingHooks = @()
        foreach ($hook in @($entry.hooks)) {
            $command = ''
            if ($hook.PSObject.Properties.Match('command').Count -gt 0 -and $null -ne $hook.command) {
                $command = [string]$hook.command
            }

            if ($command -match 'notify-feishu\.(ps1|js)') {
                continue
            }

            $remainingHooks += $hook
        }

        if ($remainingHooks.Count -gt 0) {
            $entry.hooks = @($remainingHooks)
            $filteredEntries += $entry
        }
    }

    $HooksRoot.$EventName = @($filteredEntries)
}

function Add-NotifyHook {
    param(
        [Parameter(Mandatory = $true)]$HooksRoot,
        [Parameter(Mandatory = $true)][string]$EventName,
        [Parameter(Mandatory = $true)][string]$HookCommand
    )

    if (-not ($HooksRoot.PSObject.Properties.Match($EventName).Count -gt 0) -or $null -eq $HooksRoot.$EventName) {
        Ensure-NoteProperty -Object $HooksRoot -Name $EventName -Value @()
        if ($null -eq $HooksRoot.$EventName) {
            $HooksRoot.$EventName = @()
        }
    }

    $entries = @($HooksRoot.$EventName)
    foreach ($entry in $entries) {
        foreach ($hook in @($entry.hooks)) {
            if ($hook.type -eq 'command' -and $hook.shell -eq 'powershell' -and $hook.command -eq $HookCommand) {
                return
            }
        }
    }

    $newEntry = [pscustomobject]@{
        hooks = @(
            [pscustomobject]@{
                type = 'command'
                shell = 'powershell'
                command = $HookCommand
                async = $true
                timeout = 15
            }
        )
    }

    $HooksRoot.$EventName = @($entries + $newEntry)
}

function Save-JsonFile {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Path
    )

    $Object | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $Path -Encoding UTF8
}

if (-not (Test-Path -LiteralPath $sourceHookPath)) {
    throw "Source hook script was not found: $sourceHookPath"
}

if (-not (Test-Path -LiteralPath $sourceExampleConfigPath)) {
    throw "Source example config was not found: $sourceExampleConfigPath"
}

if ($PSCmdlet.ShouldProcess($userHooksDir, 'Create global Claude hook directory')) {
    New-Item -ItemType Directory -Force -Path $userHooksDir | Out-Null
}

if ($PSCmdlet.ShouldProcess($globalHookPath, 'Install global Feishu hook script')) {
    Copy-Item -LiteralPath $sourceHookPath -Destination $globalHookPath -Force
}

if ($PSCmdlet.ShouldProcess($exampleConfigPath, 'Install example Feishu config')) {
    Copy-Item -LiteralPath $sourceExampleConfigPath -Destination $exampleConfigPath -Force
}

if (Test-Path -LiteralPath $settingsPath) {
    $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json
} else {
    $settings = [pscustomobject]@{}
}

Ensure-NoteProperty -Object $settings -Name 'hooks' -Value ([pscustomobject]@{})
$hookCommand = '& "' + ($globalHookPath -replace '\\', '/') + '"'

Remove-NotifyHookEntries -HooksRoot $settings.hooks -EventName 'Stop'
Remove-NotifyHookEntries -HooksRoot $settings.hooks -EventName 'StopFailure'
Add-NotifyHook -HooksRoot $settings.hooks -EventName 'Stop' -HookCommand $hookCommand
Add-NotifyHook -HooksRoot $settings.hooks -EventName 'StopFailure' -HookCommand $hookCommand

if ($PSCmdlet.ShouldProcess($settingsPath, 'Write merged global Claude settings')) {
    if (Test-Path -LiteralPath $settingsPath) {
        $backupPath = "$settingsPath.bak-$(Get-Date -Format 'yyyyMMddHHmmss')"
        Copy-Item -LiteralPath $settingsPath -Destination $backupPath -Force
    }

    Save-JsonFile -Object $settings -Path $settingsPath
}

if (-not [string]::IsNullOrWhiteSpace($Webhook)) {
    $config = [ordered]@{
        webhook = $Webhook.Trim()
        secret = if ([string]::IsNullOrWhiteSpace($Secret)) { '' } else { $Secret.Trim() }
    }

    if ($PSCmdlet.ShouldProcess($actualConfigPath, 'Write local Feishu bot config')) {
        Save-JsonFile -Object $config -Path $actualConfigPath
    }
}

Write-Output "Global hook path: $globalHookPath"
Write-Output "Global settings path: $settingsPath"
Write-Output "Example config path: $exampleConfigPath"

if (-not [string]::IsNullOrWhiteSpace($Webhook)) {
    Write-Output "Feishu webhook config written: $actualConfigPath"
} else {
    Write-Output "Feishu webhook config not written. Pass -Webhook to write $actualConfigPath"
}
