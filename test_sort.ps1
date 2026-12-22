# Offline regression test for keys and sort policy. Does not show UI or use DNS.
$ErrorActionPreference = 'Stop'
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'Interface.ps1'),[ref]$tokens,[ref]$errors)
if ($errors.Count) { throw ($errors -join "`n") }
$key=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-ColumnKey'},$true)
. ([scriptblock]::Create($key.Extent.Text))
$script:catalog=@(
    [pscustomobject]@{Name='Zeta'; IPs=@('8.8.8.8','1.0.0.1')},
    [pscustomobject]@{Name='Alfa'; IPs=@('149.112.112.112','9.9.9.9')},
    [pscustomobject]@{Name='Meio'; IPs=@('9.9.9.10')}
)
$script:rankNumber=@{0=10; 1=2}
$script:seen=@{'8.8.8.8'=@{Done=$true;Ms=120.0};'149.112.112.112'=@{Done=$true;Ms=9.0}}
function Order([int]$c,[bool]$desc) {
    $rows=@(for ($i=0; $i -lt 3; $i++) {
        $key=Get-ColumnKey $i $c
        [pscustomobject]@{Id=$i;Value=$key;Missing=[int]($null -eq $key)}
    })
    @(($rows | Sort-Object -Property Missing,@{Expression='Value';Descending=$desc},Id).Id) -join ','
}
if ((Order 0 $false) -ne '1,0,2' -or (Order 0 $true) -ne '0,1,2') { throw 'Ranking numeric/sink test failed.' }
if ((Order 1 $false) -ne '1,2,0' -or (Order 1 $true) -ne '0,2,1') { throw 'Name ordering failed.' }
if ((Order 2 $false) -ne '0,2,1') { throw 'IPv4 ordering failed.' }
if ((Order 3 $false) -ne '1,0,2' -or (Order 3 $true) -ne '0,1,2') { throw 'Latency numeric/sink test failed.' }
Write-Host 'PASS: position, name, IPv4 and latency in both sort directions where tested.'
