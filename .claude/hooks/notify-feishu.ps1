#Requires -Version 5.1
[CmdletBinding()]
param(
    [string]$InputPath,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Write-Stderr {
    param([string]$Message)
    [Console]::Error.WriteLine($Message)
}

function Test-ObjectProperty {
    param(
        [Parameter(Mandatory = $true)]$Object,
        [Parameter(Mandatory = $true)][string]$Name
    )

    return ($Object.PSObject.Properties.Match($Name).Count -gt 0)
}

function Get-ProjectRoot {
    return [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
}

function Get-EnvValue {
    param([string]$Name)

    foreach ($scope in 'Process', 'User', 'Machine') {
        $value = [Environment]::GetEnvironmentVariable($Name, $scope)
        if (-not [string]::IsNullOrWhiteSpace($value)) {
            return $value.Trim()
        }
    }

    return $null
}

function Get-LocalConfig {
    param([string]$ProjectRoot)

    $configPath = Join-Path $ProjectRoot '.claude\notify-feishu.local.json'
    if (-not (Test-Path -LiteralPath $configPath)) {
        return $null
    }

    try {
        return (Get-Content -LiteralPath $configPath -Raw -Encoding UTF8) | ConvertFrom-Json
    } catch {
        Write-Stderr "Failed to parse local config: $configPath"
        return $null
    }
}

function Get-ConfigValue {
    param(
        [string]$Name,
        $LocalConfig
    )

    $envValue = Get-EnvValue -Name $Name
    if (-not [string]::IsNullOrWhiteSpace($envValue)) {
        return $envValue
    }

    if ($null -eq $LocalConfig) {
        return $null
    }

    switch ($Name) {
        'FEISHU_BOT_WEBHOOK' {
            if ((Test-ObjectProperty -Object $LocalConfig -Name 'webhook') -and -not [string]::IsNullOrWhiteSpace($LocalConfig.webhook)) {
                return $LocalConfig.webhook.Trim()
            }
        }
        'FEISHU_BOT_SECRET' {
            if ((Test-ObjectProperty -Object $LocalConfig -Name 'secret') -and -not [string]::IsNullOrWhiteSpace($LocalConfig.secret)) {
                return $LocalConfig.secret.Trim()
            }
        }
    }

    return $null
}

function Read-HookPayload {
    param([string]$InputPath)

    if (-not [string]::IsNullOrWhiteSpace($InputPath)) {
        return Get-Content -LiteralPath $InputPath -Raw -Encoding UTF8
    }

    $stdin = [Console]::OpenStandardInput()
    $utf8 = [System.Text.UTF8Encoding]::new($false, $true)
    $reader = [System.IO.StreamReader]::new($stdin, $utf8, $true)

    try {
        return $reader.ReadToEnd()
    } finally {
        $reader.Dispose()
    }
}

function Get-CompactText {
    param(
        [AllowNull()]
        [string]$Text,
        [int]$MaxLength = 320
    )

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return 'n/a'
    }

    $compact = (($Text -replace "\r\n?", "`n") -replace "`n+", ' | ').Trim()
    if ($compact.Length -le $MaxLength) {
        return $compact
    }

    return ($compact.Substring(0, $MaxLength) + '...')
}

function New-FeishuSignature {
    param([string]$Secret)

    $timestamp = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds().ToString()
    $stringToSign = "$timestamp`n$Secret"
    $keyBytes = [System.Text.Encoding]::UTF8.GetBytes($stringToSign)
    $payloadBytes = [byte[]]::new(0)
    $hmac = [System.Security.Cryptography.HMACSHA256]::new($keyBytes)

    try {
        $hashBytes = $hmac.ComputeHash($payloadBytes)
    } finally {
        $hmac.Dispose()
    }

    return @{
        timestamp = $timestamp
        sign = [Convert]::ToBase64String($hashBytes)
    }
}

function Get-ProjectName {
    param([string]$WorkingDirectory)

    if ([string]::IsNullOrWhiteSpace($WorkingDirectory)) {
        return 'unknown'
    }

    $trimmed = $WorkingDirectory.TrimEnd('\', '/')
    $leaf = Split-Path -Path $trimmed -Leaf
    if ([string]::IsNullOrWhiteSpace($leaf)) {
        return $trimmed
    }

    return $leaf
}

function Build-MessageText {
    param($Payload)

    $now = Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz'
    $projectName = Get-ProjectName -WorkingDirectory $Payload.cwd
    $sessionId = if ([string]::IsNullOrWhiteSpace($Payload.session_id)) { 'unknown' } else { $Payload.session_id }
    $permissionMode = if ((Test-ObjectProperty -Object $Payload -Name 'permission_mode') -and -not [string]::IsNullOrWhiteSpace($Payload.permission_mode)) {
        $Payload.permission_mode
    } else {
        'unknown'
    }

    switch ($Payload.hook_event_name) {
        'StopFailure' {
            $details = if ((Test-ObjectProperty -Object $Payload -Name 'error_details') -and -not [string]::IsNullOrWhiteSpace($Payload.error_details)) {
                Get-CompactText -Text $Payload.error_details -MaxLength 180
            } else {
                'n/a'
            }
            $errorType = if ((Test-ObjectProperty -Object $Payload -Name 'error') -and -not [string]::IsNullOrWhiteSpace($Payload.error)) {
                $Payload.error
            } else {
                'unknown'
            }

            return @(
                '[Claude Notice] Turn failed'
                "Project: $projectName"
                "Directory: $($Payload.cwd)"
                "Time: $now"
                "Session: $sessionId"
                "Permission mode: $permissionMode"
                "Error type: $errorType"
                "Error details: $details"
            ) -join "`n"
        }
        default {
            return @(
                '[Claude Notice] Turn completed'
                "Project: $projectName"
                "Directory: $($Payload.cwd)"
                "Time: $now"
                "Session: $sessionId"
                "Permission mode: $permissionMode"
            ) -join "`n"
        }
    }
}

function Test-FeishuResponse {
    param($Response)

    if ($null -eq $Response) {
        return
    }

    if ((Test-ObjectProperty -Object $Response -Name 'code') -and [int]$Response.code -ne 0) {
        throw "Feishu returned an error: $($Response.msg)"
    }

    if ((Test-ObjectProperty -Object $Response -Name 'StatusCode') -and [int]$Response.StatusCode -ne 0) {
        throw "Feishu returned an error: $($Response.StatusMessage)"
    }
}

try {
    $projectRoot = Get-ProjectRoot
    $localConfig = Get-LocalConfig -ProjectRoot $projectRoot
    $rawInput = Read-HookPayload -InputPath $InputPath

    if ([string]::IsNullOrWhiteSpace($rawInput)) {
        throw 'Hook input was empty.'
    }

    $payload = $rawInput | ConvertFrom-Json

    if ($payload.hook_event_name -eq 'Stop' -and $payload.stop_hook_active) {
        exit 0
    }

    $messageText = Build-MessageText -Payload $payload
    $requestBody = [ordered]@{
        msg_type = 'text'
        content = @{
            text = $messageText
        }
    }

    $secret = Get-ConfigValue -Name 'FEISHU_BOT_SECRET' -LocalConfig $localConfig
    if (-not [string]::IsNullOrWhiteSpace($secret)) {
        $signature = New-FeishuSignature -Secret $secret
        $requestBody.timestamp = $signature.timestamp
        $requestBody.sign = $signature.sign
    }

    if ($DryRun) {
        $requestBody | ConvertTo-Json -Depth 10
        exit 0
    }

    $webhook = Get-ConfigValue -Name 'FEISHU_BOT_WEBHOOK' -LocalConfig $localConfig
    if ([string]::IsNullOrWhiteSpace($webhook)) {
        Write-Stderr 'FEISHU_BOT_WEBHOOK is not set and .claude/notify-feishu.local.json was not found. Skipping notification.'
        exit 0
    }

    $jsonBody = $requestBody | ConvertTo-Json -Depth 10
    $jsonBytes = [System.Text.Encoding]::UTF8.GetBytes($jsonBody)
    $response = Invoke-RestMethod -Method Post -Uri $webhook -ContentType 'application/json; charset=utf-8' -Body $jsonBytes
    Test-FeishuResponse -Response $response
    exit 0
} catch {
    Write-Stderr "Failed to send Feishu notification: $($_.Exception.Message)"
    exit 0
}
