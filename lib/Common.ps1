# 公共函数：找 sing-box、找本目录
# 被 ProxyUI.ps1 / proxy-start.ps1 / proxy-stop.ps1 / scan_pool.ps1 / setup.ps1 引用

function Find-SingBox {
    param([string]$Dir)

    $cands = @()
    if ($env:SINGBOX_PATH) { $cands += $env:SINGBOX_PATH }
    if ($Dir) {
        $cands += (Join-Path $Dir 'sing-box.exe')
        $cands += (Join-Path $Dir 'bin\sing-box.exe')
        $cands += (Join-Path $Dir 'sing-box\sing-box.exe')
        $cands += (Join-Path $Dir 'core\sing-box.exe')
    }
    $cmd = Get-Command sing-box -ErrorAction SilentlyContinue
    if ($cmd) { $cands += $cmd.Source }

    foreach ($c in $cands) {
        if ($c -and (Test-Path -LiteralPath $c)) { return (Resolve-Path -LiteralPath $c).Path }
    }
    return $null
}

function Get-ProxyDir {
    param([string]$ScriptPath)
    if ($ScriptPath) { return (Split-Path -Parent $ScriptPath) }
    return (Get-Location).Path
}

function Get-NodeFile {
    param([string]$Dir)
    return (Join-Path $Dir 'nodes_all.json')
}

function Read-Nodes {
    param([string]$Dir)
    $p = Get-NodeFile $Dir
    if (-not (Test-Path -LiteralPath $p)) { return @() }
    try {
        $n = Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json
        if ($null -eq $n) { return @() }
        return @($n)
    } catch { return @() }
}

function Write-Nodes {
    param([string]$Dir, $Nodes)
    $p = Get-NodeFile $Dir
    [IO.File]::WriteAllText($p, ($Nodes | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding($false)))
}

function Get-ProxyPort {
    if ($env:PROXY_PORT) { return [int]$env:PROXY_PORT }
    return 10808
}
