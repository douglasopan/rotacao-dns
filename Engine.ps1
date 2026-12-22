$ErrorActionPreference = 'Stop'
$list = @'
AU - Cloudflare|1.0.0.1|1.1.1.1
US - Quad9 Security|149.112.112.112|9.9.9.9
US - Google Public DNS|8.8.4.4|8.8.8.8
US - NextDNS|45.90.28.230|45.90.30.230
US - Quad9 No Security|9.9.9.10|149.112.112.10
US - Comodo Secure|8.20.247.20|8.26.56.26
RU - Safe DNS|195.46.39.39|195.46.39.40
US - Dyn|216.146.35.35|216.146.36.36
US - Hurricane Electric|74.82.42.42
US - Comodo|156.154.71.22|156.154.70.22
US - OpenDNS 2|208.67.220.222|208.67.222.220
US - OpenDNS|208.67.220.220|208.67.222.222
US - VeriSign Public DNS|64.6.65.6|64.6.64.6
US - Neustar 2|156.154.71.5|156.154.70.5
US - Qwest|205.171.2.65|205.171.3.65
RU - AdGuard|94.140.15.15|94.140.14.14
US - Neustar 1|156.154.71.1|156.154.70.1
US - Level 3 - C|4.2.2.4|4.2.2.3
US - Level 3 - A|209.244.0.4|209.244.0.3
US - Level 3 - D|4.2.2.5|4.2.2.6
US - Level 3 - B|4.2.2.2|4.2.2.1
US - UltraDNS|204.69.234.1|204.74.101.1
GB - Zen Internet|212.23.8.1|212.23.3.1
GB - Orange DNS|195.92.195.94|195.92.195.95
DE - DNS4EU|86.54.11.200|86.54.11.100
RU - Yandex|77.88.8.8|77.88.8.1
US - Norton ConnectSafe|199.85.126.10|199.85.127.10
US - Norton DNS|198.153.192.1|198.153.194.1
'@
$pairs = @(foreach ($line in ($list -split '\r?\n')) {
    $f = $line.Split('|')
    [pscustomobject]@{ Name=$f[0]; IPs=@($f | Select-Object -Skip 1) }
})
$stateDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'PanDot-RotacaoDNS'
$stateFile = Join-Path $stateDir 'dns-original.json'
$netsh = Join-Path ([Environment]::SystemDirectory) 'netsh.exe'

function Assert-Admin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = [Security.Principal.WindowsPrincipal]::new($identity)
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        throw 'Abra RotacaoDNS.exe com Executar como administrador para trocar ou restaurar o DNS.'
    }
}

function Get-AdapterByGuid([guid] $guid) {
    $adapter = @(Get-NetAdapter -IncludeHidden | Where-Object { [guid]$_.InterfaceGuid -eq $guid })
    if ($adapter.Count -ne 1) { throw "Adaptador original nao identificado: $guid. Nenhum outro sera alterado." }
    return $adapter[0]
}

function Get-PinnedIPv4([guid] $guid) {
    $key = 'HKLM:\SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\' + $guid.ToString('B')
    $obj = Get-ItemProperty -LiteralPath $key
    return (([string]$obj.NameServer) -split '[,;\s]+' | Where-Object { $_ })
}

function Assert-IPv4([string] $address) {
    $parsed = $null
    if ($address -notmatch '^\d{1,3}(\.\d{1,3}){3}$' -or
        -not [Net.IPAddress]::TryParse($address, [ref]$parsed) -or
        $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork -or
        $parsed.ToString() -ne $address) { throw "Endereco IPv4 invalido: $address" }
}

function Invoke-Netsh([string[]] $Arguments) {
    $output = & $netsh @Arguments
    if ($LASTEXITCODE -ne 0) { throw "netsh falhou ($LASTEXITCODE): $($output -join ' ')" }
}

function Set-IPv4([guid] $guid, [string[]] $IPs) {
    $adapter = Get-AdapterByGuid $guid
    $index = [int]$adapter.ifIndex
    if ($index -le 0) { throw 'Indice de adaptador invalido.' }
    foreach ($ip in $IPs) { Assert-IPv4 $ip }
    if ($IPs.Count -eq 0) {
        Invoke-Netsh @('interface','ipv4','set','dnsservers',"name=$index",'source=dhcp')
    } else {
        Invoke-Netsh @('interface','ipv4','set','dnsservers',"name=$index",'source=static',"address=$($IPs[0])",'validate=no')
        for ($i = 1; $i -lt $IPs.Count; $i++) {
            Invoke-Netsh @('interface','ipv4','add','dnsservers',"name=$index","address=$($IPs[$i])","index=$($i + 1)",'validate=no')
        }
    }
    $actual = @(Get-PinnedIPv4 $guid)
    if (($actual -join ',') -ne ($IPs -join ',')) { throw 'A configuracao IPv4 gravada nao corresponde ao solicitado.' }
    if ($IPs.Count -gt 0) {
        $effective = @((Get-DnsClientServerAddress -InterfaceIndex $index -AddressFamily IPv4).ServerAddresses)
        if (($effective -join ',') -ne ($IPs -join ',')) { throw 'O Windows nao apresentou o par configurado como DNS IPv4 efetivo.' }
    }
}

function Restore-Original {
    $state = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
    if ($state.Version -ne 1 -or !$state.PSObject.Properties['StaticIPv4']) { throw 'Arquivo de recuperacao invalido.' }
    $guid = [guid]$state.AdapterGuid
    $ips = @($state.StaticIPv4 | Where-Object { $_ })
    Set-IPv4 -guid $guid -IPs $ips
    Remove-Item -LiteralPath $stateFile
}

function Measure-List([object[]]$target) {
    $times=@{}
    $todo=[Collections.Generic.Queue[string]]::new()
    foreach ($ip in ($target | ForEach-Object { $_.IPs } | Select-Object -Unique)) { $todo.Enqueue($ip) }
    $jobs=[Collections.Generic.List[object]]::new()
    $retired=[Collections.Generic.List[object]]::new()
    $maxSeconds=[Math]::Min(60,[Math]::Max(1,[int]$script:timeout))
    $pool=[RunspaceFactory]::CreateRunspacePool(1,8)
    try {
        $pool.Open()
        while (($todo.Count -or $jobs.Count) -and !($script:cancel -and $script:cancel.IsSet)) {
            while ($todo.Count -and $jobs.Count -lt 8) {
                $ip=$todo.Dequeue()
                $ps=[PowerShell]::Create()
                $ps.RunspacePool=$pool
            [void]$ps.AddScript({
                param($ip)
                Import-Module DnsClient -ErrorAction Stop
                $samples = @()
                foreach ($name in @('example.com.','iana.org.','www.microsoft.com.')) {
                    $watch = [Diagnostics.Stopwatch]::StartNew()
                    $result = @(Resolve-DnsName -Name $name -Type A -Server $ip -DnsOnly -NoHostsFile -QuickTimeout -ErrorAction Stop)
                    $ms = $watch.Elapsed.TotalMilliseconds
                    if (-not ($result | Where-Object { $_.Type -eq 'A' -and $_.IPAddress })) { return }
                    $samples += $ms
                }
                @($samples | Sort-Object)[1]
            }).AddArgument($ip)

                $j=[pscustomobject]@{IP=$ip; Shell=$ps; Task=$null; Clock=[Diagnostics.Stopwatch]::StartNew()}
                $jobs.Add($j)
                $j.Task=$ps.BeginInvoke()
            }
            foreach ($j in $jobs.ToArray()) {
                $expired=$j.Clock.Elapsed.TotalSeconds -ge $maxSeconds
                if (!$j.Task.IsCompleted -and !$expired) { continue }
                $ms=$null
                $reason='Falhou'
                if ($j.Task.IsCompleted -and !$expired) {
                    try {
                        $v=$j.Shell.EndInvoke($j.Task)
                        if ($v.Count -eq 1) { $ms=[double]$v[0]; $times[$j.IP]=$ms; $reason='' }
                    } catch {}
                    $j.Shell.Dispose()
                } elseif ($j.Task.IsCompleted) {
                    $reason='Tempo limite'
                    $j.Shell.Dispose()
                } else {
                    $reason='Tempo limite'
                    try { [void]$j.Shell.BeginStop($null,$null) } catch {}
                    $retired.Add($j)
                }
                [void]$jobs.Remove($j)
                if ($null -ne $script:progress) { $script:progress.Enqueue([pscustomobject]@{IP=$j.IP;Ms=$ms;Reason=$reason}) }
            }
            foreach ($j in $retired.ToArray()) {
                if ($j.Task.IsCompleted) { $j.Shell.Dispose(); [void]$retired.Remove($j) }
            }
            if ($jobs.Count) { Start-Sleep -Milliseconds 45 }
        }
    } finally {
        foreach ($j in $jobs.ToArray()+$retired.ToArray()) {
            $j.Shell.Dispose()
        }
        $pool.Dispose()
    }
    return $times
}

function Get-Ranking([object[]]$target=$pairs) {
    $times = Measure-List $target
    if ($script:cancel -and $script:cancel.IsSet) { return }
    $eligible = @(
        for ($i = 0; $i -lt $target.Count; $i++) {
            $p = $target[$i]
            $a = $p.IPs[0]
            $b = if ($p.IPs.Count -eq 2) { $p.IPs[1] }
            if (!$times.ContainsKey($a) -or ($b -and !$times.ContainsKey($b))) {
                continue
            }
            $ta = $times[$a]
            $tb = if ($b) { $times[$b] } else { [double]::PositiveInfinity }
            $ips = @($a)
            if ($b) { $ips += $b }
            [pscustomobject]@{Name=$p.Name; IPs=$ips; Fast=$ta; Backup=$tb; Order=$i}
        }
    )
    $eligible | Sort-Object -Property Fast,Backup,Order
}

function Get-Adapters {
    @(Get-NetAdapter -Physical | Where-Object { $_.Status -eq 'Up' } | Sort-Object ifIndex)
}

function Get-Current([guid] $guid) {
    $adapter = Get-AdapterByGuid $guid
    @((Get-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -AddressFamily IPv4).ServerAddresses |
        Where-Object { $_ })
}

function Save-Original([guid] $guid) {
    $original = @(Get-PinnedIPv4 $guid)
    foreach ($ip in $original) { Assert-IPv4 $ip }
    $effective = @(Get-Current $guid)
    if ($original.Count -and ($original -join ',') -ne ($effective -join ',')) {
        throw 'O DNS atual está sendo controlado por outra configuração. Nenhuma alteração feita.'
    }
    New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
    $temp = Join-Path $stateDir ([Guid]::NewGuid().ToString() + '.tmp')
    $json = [pscustomobject]@{Version=1; AdapterGuid=$guid.ToString(); StaticIPv4=@($original)} | ConvertTo-Json -Compress
    try {
        $f = [IO.File]::Open($temp,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
        try {
            $bytes = [Text.Encoding]::UTF8.GetBytes($json)
            $f.Write($bytes,0,$bytes.Length)
            $f.Flush($true)
        } finally { $f.Dispose() }
        [IO.File]::Move($temp,$stateFile)
    } finally {
        if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp }
    }
}

function Use-NetworkDns([guid] $guid) {
    Set-IPv4 -guid $guid -IPs @()
    for ($i=0; $i -lt 5; $i++) {
        $auto = @(Get-Current $guid)
        if ($auto.Count) { return $auto }
        Start-Sleep -Milliseconds 400
    }
    throw 'A rede não forneceu DNS automático IPv4.'
}

function Invoke-DnsAction($req) {
    $script:cancel = $req.Cancel
    $script:progress = $req.Progress
    $script:timeout = $req.Timeout
    $pairs=@($req.Catalog)
    $out = [pscustomobject]@{Message=''; Active=''; Ranking=@(); Refreshed=$false; Phase=''}
    switch ($req.Action) {
        'Restore' {
            Assert-Admin
            if (Test-Path -LiteralPath $stateFile) {
                Restore-Original
                $out.Message = 'DNS original restaurado.'
            } else { $out.Message = 'Nenhum backup pendente.' }
            return $out
        }
        {$_ -in @('Start','ManualStart')} {
            Assert-Admin
            if (Test-Path -LiteralPath $stateFile) { Restore-Original }
        }
        {$_ -in @('Fast','ManualSwitch')} { Assert-Admin }
        'Network' { Assert-Admin }
        'Probe' {}
        'Test' {}
        default { throw 'Ação desconhecida.' }
    }

    $manual=$req.Action -in @('ManualStart','ManualSwitch')
    if ($manual) {
        if ($req.Target -lt 0 -or $req.Target -ge $pairs.Count) { throw 'Seleção inválida.' }
        if ($req.Blind) { $out.Ranking=@($pairs[$req.Target]) }
        else { $out.Ranking=@(Get-Ranking -target @($pairs[$req.Target])) }
    } elseif ($req.Action -in @('Start','Test','Probe') -or ($req.Action -eq 'Fast' -and !$req.UseDhcp)) {
        $out.Ranking = @(Get-Ranking)
        $out.Refreshed = !$script:cancel.IsSet
    } elseif ($req.Action -eq 'Fast') { $out.Ranking=@($req.Ranking) }
    if ($script:cancel.IsSet) { $out.Message='Operação interrompida.'; return $out }
    if ($req.Action -eq 'Test') { $out.Message='Teste concluído. Nenhum DNS foi alterado.'; return $out }
    if ($req.Action -eq 'Probe') { $out.Message='Ranking atualizado enquanto o DNS automático está ativo.'; return $out }

    $guid = [guid]$req.Adapter
    $next = $null
    if ($req.Action -ne 'Network' -and $out.Ranking.Count) { $next=$out.Ranking[0] }
    if ($req.Action -eq 'Fast' -and !$req.UseDhcp) {
        $activeKey=((Get-Current $guid | Sort-Object) -join ',')
        $next=$out.Ranking | Where-Object {
            (($_.IPs | Sort-Object) -join ',') -ne $activeKey
        } | Select-Object -First 1
    }
    if (!$req.UseDhcp -and !$manual -and !$next) {
        $out.Phase='Fast'
        $out.Message='Nenhuma outra opção qualificada. O DNS em uso não foi alterado.'
        return $out
    }
    if ($manual -and !$next) {
        $out.Phase='ManualRetry'
        $out.Message='O serviço selecionado não respondeu. Mantendo o DNS em uso.'
        return $out
    }
    if ($req.Action -eq 'Fast' -and !$next) {
        # This phase already started in DHCP: never apply an unverified address.
        $out.Phase='Network'
        $out.Message='Nenhum DNS da lista passou. Mantendo o automático e testando de novo.'
        return $out
    }
    if (!(Test-Path -LiteralPath $stateFile)) { Save-Original $guid }
    $state = Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json
    if ($state.Version -ne 1 -or !$state.PSObject.Properties['StaticIPv4'] -or [guid]$state.AdapterGuid -ne $guid) {
        throw 'O backup não corresponde ao adaptador escolhido. Nenhum DNS foi alterado.'
    }
    if ($script:cancel.IsSet) { return $out }
    try {
        if ($next) {
            Set-IPv4 -guid $guid -IPs $next.IPs
            $out.Phase=if ($manual) { 'Manual' } else { 'Fast' }
            $out.Active='{0} ({1})' -f $next.Name,($next.IPs -join ', ')
            $out.Message=if ($manual) { 'Ativo: serviço escolhido por você.' } else { 'Ativo: o DNS mais rápido que respondeu aos testes.' }
        } else {
            $auto=@(Use-NetworkDns $guid)
            $out.Phase='Network'
            $out.Active='Automático da rede ({0})' -f ($auto -join ', ')
            $out.Message='Ativo: DNS automático da rede (DHCP).'
        }
    } catch {
        $writeError = $_
        try { Restore-Original } catch { throw "A troca e a restauração falharam. Backup preservado. $_" }
        throw "Ciclo interrompido; DNS original restaurado. $writeError"
    }
    return $out
}
