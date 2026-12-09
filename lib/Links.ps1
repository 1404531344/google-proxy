# 把分享链接（vless / ss / anytls / trojan / hysteria2）解析成 sing-box outbound
# 对应原来的 gen_nodes.py，但不再依赖 Python

function _B64Decode([string]$s) {
    $t = $s.Replace('-', '+').Replace('_', '/')
    switch ($t.Length % 4) {
        2 { $t += '==' }
        3 { $t += '=' }
    }
    try { return [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($t)) } catch { return $null }
}

function ConvertFrom-ShareLink {
    param([string]$Uri)

    if (-not $Uri -or $Uri -notmatch '://') { return $null }
    $scheme = $Uri.Substring(0, $Uri.IndexOf('://')).ToLower()
    $rest = $Uri.Substring($Uri.IndexOf('://') + 3)

    $name = ''
    if ($rest.Contains('#')) {
        $i = $rest.IndexOf('#')
        $name = [Uri]::UnescapeDataString($rest.Substring($i + 1))
        $rest = $rest.Substring(0, $i)
    }
    $q = ''
    if ($rest.Contains('?')) {
        $i = $rest.IndexOf('?')
        $q = $rest.Substring($i + 1)
        $rest = $rest.Substring(0, $i)
    }
    $params = @{}
    if ($q) {
        foreach ($kv in $q.Split('&')) {
            if (-not $kv) { continue }
            if ($kv.Contains('=')) {
                $k, $v = $kv.Split('=', 2)
                $params[$k] = [Uri]::UnescapeDataString($v)
            } else { $params[$kv] = '' }
        }
    }

    # ---- shadowsocks ----
    if ($scheme -eq 'ss') {
        # ss://base64(method:pass)@host:port  或  ss://method:pass@host:port
        if (-not $rest.Contains('@')) {
            $dec = _B64Decode $rest
            if (-not $dec -or -not $dec.Contains('@')) { return $null }
            $rest = $dec
        }
        $at = $rest.LastIndexOf('@')
        $userinfo = $rest.Substring(0, $at)
        $hostport = $rest.Substring($at + 1)
        if (-not $userinfo.Contains(':')) {
            $dec = _B64Decode $userinfo
            if (-not $dec) { return $null }
            $userinfo = $dec
        }
        if (-not $userinfo.Contains(':')) { return $null }
        $idx = $userinfo.IndexOf(':')
        $method = $userinfo.Substring(0, $idx)
        $pwd = $userinfo.Substring($idx + 1)
        $sp = $hostport.LastIndexOf(':')
        if ($sp -lt 1) { return $null }
        $srv = $hostport.Substring(0, $sp).Trim('[', ']')
        $port = [int](($hostport.Substring($sp + 1) -split '/')[0])
        return [pscustomobject][ordered]@{
            type = 'shadowsocks'; server = $srv; server_port = $port
            method = $method; password = $pwd; name = $(if ($name) { $name } else { $srv })
        }
    }

    if (-not $rest.Contains('@')) { return $null }
    $at = $rest.LastIndexOf('@')
    $userinfo = $rest.Substring(0, $at)
    $hostport = $rest.Substring($at + 1)
    $sp = $hostport.LastIndexOf(':')
    if ($sp -lt 1) { return $null }
    $srv = $hostport.Substring(0, $sp).Trim('[', ']')
    $port = [int](($hostport.Substring($sp + 1) -split '/')[0])
    $label = $(if ($name) { $name } else { $srv })

    $fp = $(if ($params['fp']) { $params['fp'] } else { 'chrome' })

    # ---- anytls ----
    if ($scheme -eq 'anytls') {
        $tls = [ordered]@{ enabled = $true; insecure = $true; utls = [ordered]@{ enabled = $true; fingerprint = $fp } }
        if ($params['sni']) { $tls['server_name'] = $params['sni'] }
        return [pscustomobject][ordered]@{
            type = 'anytls'; server = $srv; server_port = $port
            password = $userinfo; name = $label; tls = $tls
        }
    }

    # ---- vless ----
    if ($scheme -eq 'vless') {
        $tls = [ordered]@{ enabled = $true; utls = [ordered]@{ enabled = $true; fingerprint = $fp } }
        if ($params['sni']) { $tls['server_name'] = $params['sni'] }
        if ($params['security'] -eq 'reality' -and $params['pbk']) {
            $tls['reality'] = [ordered]@{ enabled = $true; public_key = $params['pbk']; short_id = $(if ($params['sid']) { $params['sid'] } else { '' }) }
            $tls.Remove('utls')
        }
        $ob = [ordered]@{ type = 'vless'; server = $srv; server_port = $port; uuid = $userinfo; name = $label; tls = $tls }
        if ($params['flow']) { $ob['flow'] = $params['flow'] }
        if ($params['type'] -eq 'ws' -or $params['type'] -eq 'websocket') {
            $ob['transport'] = [ordered]@{
                type = 'ws'; path = $(if ($params['path']) { $params['path'] } else { '/' })
                headers = [ordered]@{ Host = $(if ($params['host']) { $params['host'] } else { '' }) }
            }
        }
        return [pscustomobject]$ob
    }

    # ---- trojan ----
    if ($scheme -eq 'trojan') {
        $tls = [ordered]@{ enabled = $true; utls = [ordered]@{ enabled = $true; fingerprint = $fp } }
        if ($params['sni']) { $tls['server_name'] = $params['sni'] }
        $ob = [ordered]@{ type = 'trojan'; server = $srv; server_port = $port; password = $userinfo; name = $label; tls = $tls }
        if ($params['type'] -eq 'ws') {
            $ob['transport'] = [ordered]@{
                type = 'ws'; path = $(if ($params['path']) { $params['path'] } else { '/' })
                headers = [ordered]@{ Host = $(if ($params['host']) { $params['host'] } else { '' }) }
            }
        }
        return [pscustomobject]$ob
    }

    # ---- hysteria2 ----
    if ($scheme -eq 'hysteria2' -or $scheme -eq 'hy2') {
        $tls = [ordered]@{ enabled = $true; utls = [ordered]@{ enabled = $true; fingerprint = $fp } }
        if ($params['sni']) { $tls['server_name'] = $params['sni'] }
        if ($params['insecure'] -eq '1') { $tls['insecure'] = $true }
        return [pscustomobject][ordered]@{
            type = 'hysteria2'; server = $srv; server_port = $port
            password = $userinfo; name = $label; tls = $tls
        }
    }

    return $null
}

function ConvertFrom-ShareLinks {
    param([string[]]$Lines)

    $nodes = @()
    $seen = @{}
    foreach ($ln in $Lines) {
        if (-not $ln) { continue }
        $u = $ln.Trim()
        if ($u.StartsWith('#')) { continue }
        if ($u -notmatch '://') { continue }
        $ob = $null
        try { $ob = ConvertFrom-ShareLink $u } catch { $ob = $null }
        if (-not $ob) { continue }

        $key = "$($ob.server)|$($ob.server_port)|$($ob.uuid)$($ob.password)"
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = 1

        $label = $ob.name
        $ob.PSObject.Properties.Remove('name')
        $ob | Add-Member -NotePropertyName label -NotePropertyValue $label -Force
        $nodes += $ob
    }

    # 排序：香港 > 台湾 > 日本 > 新加坡/韩国 > 其他
    $ranked = @()
    for ($i = 0; $i -lt $nodes.Count; $i++) {
        $nm = [string]$nodes[$i].label
        $r = 99
        if ($nm -match '香港|HK|Hong') { $r = 0 }
        elseif ($nm -match '台湾|TW|Taiwan') { $r = 1 }
        elseif ($nm -match '日本|JP|Japan') { $r = 2 }
        elseif ($nm -match '新加坡|韩国|SG|KR|Singapore') { $r = 3 }
        $ranked += [pscustomobject]@{ r = $r; i = $i; o = $nodes[$i] }
    }
    $sorted = $ranked | Sort-Object r, i
    return @($sorted | ForEach-Object { $_.o })
}
