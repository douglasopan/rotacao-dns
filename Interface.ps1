$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms,System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$script:engine = if ($script:embeddedEngine) { $script:embeddedEngine } else {
    Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Engine.ps1') -Raw -Encoding UTF8
}
. ([scriptblock]::Create($script:engine))
$script:exe = [Environment]::GetEnvironmentVariable('PANDOT_DNS_IMAGE')
$script:launchLine = [Environment]::GetEnvironmentVariable('PANDOT_DNS_ARGS')
$script:boot = $script:launchLine -match '\s--rotacao-boot\s*$'
$script:runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$script:runName = 'PanDotRotacaoDNS'
$script:prefFile = Join-Path $stateDir 'ui.json'
$script:prefs = @{Tray=$false; Minutes=1; Dhcp=$true}
try {
    if (Test-Path -LiteralPath $script:prefFile) {
        $loaded = Get-Content -LiteralPath $script:prefFile -Raw | ConvertFrom-Json
        $script:prefs.Tray = $loaded.Tray -eq $true
        if ($loaded.PSObject.Properties['Dhcp']) { $script:prefs.Dhcp=$loaded.Dhcp -eq $true }
        $script:prefs.Minutes = [Math]::Min(120,[Math]::Max(1,[int]$loaded.Minutes))
    }
} catch {}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$script:isAdmin=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$mutex = [Threading.Mutex]::new($false,'Local\PanDot-RotacaoDNS-1')
$script:held = $false
try {
    try { $script:held = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $script:held = $true }
    if (!$script:held -and $script:boot) { return }
    if (!$script:held) { throw 'Feche a outra janela do RotacaoDNS antes de abrir esta.' }
    $script:forceExit=$false
    $script:form = [Windows.Forms.Form]::new()
    $form.Text = 'Rotação DNS'
    $form.ClientSize = [Drawing.Size]::new(850,555)
    $form.MinimumSize = [Drawing.Size]::new(870,565)
    $form.StartPosition = 'CenterScreen'
    $form.AutoScaleDimensions = [Drawing.SizeF]::new(96,96)
    $form.AutoScaleMode = 'Dpi'
    $form.Font = [Drawing.Font]::new('Segoe UI',10)
    $form.BackColor = [Drawing.Color]::FromArgb(244,247,251)

    function Add-UI([string]$kind,[string]$text,[int]$x,[int]$y,[int]$w,[int]$h) {
        $ctl = New-Object ("System.Windows.Forms."+$kind)
        $ctl.Text = $text
        $ctl.SetBounds($x,$y,$w,$h)
        $form.Controls.Add($ctl)
        return $ctl
    }
    $title = Add-UI Label 'Rotação DNS' 72 10 690 40
    $title.Font = [Drawing.Font]::new('Segoe UI',19,[Drawing.FontStyle]::Bold)
    $subtitle = Add-UI Label 'CONTROLE DE DNS     /     WINDOWS IPv4' 75 50 686 24
    $null = Add-UI Label 'Rede' 20 88 45 25
    $adapterBox = Add-UI ComboBox '' 66 84 322 30
    $adapterBox.DropDownStyle = 'DropDownList'
    $null = Add-UI Label 'Min por etapa' 412 88 108 25
    $minutes = Add-UI NumericUpDown '' 530 84 70 30
    $minutes.Minimum = 1; $minutes.Maximum = 120; $minutes.Value = $script:prefs.Minutes
    $minutes.TextAlign = 'Center'

    $startButton = Add-UI Button 'Iniciar' 20 127 118 34
    $startButton.BackColor = [Drawing.Color]::FromArgb(16,105,88)
    $startButton.ForeColor = [Drawing.Color]::White
    $startButton.FlatStyle = 'Flat'
    $quickButton = Add-UI Button 'Trocar agora' 146 127 138 34
    $testButton = Add-UI Button 'Só testar' 292 127 125 34
    $stopButton = Add-UI Button 'Parar e restaurar' 425 127 170 34
    $addButton = Add-UI Button 'Adicionar' 605 127 101 34
    $removeButton = Add-UI Button 'Remover' 715 127 101 34
    $bootBox = Add-UI CheckBox 'Abrir com o Windows' 20 172 212 26
    $trayBox = Add-UI CheckBox 'Manter na bandeja ao fechar' 244 172 278 26
    $dhcpBox = Add-UI CheckBox 'Intercalar com DNS do Windows' 516 172 306 26
    $aboutButton = Add-UI Button 'Sobre' 748 23 66 30
    $manualHint = Add-UI Label 'Marque 2 serviços para alternar entre eles. Sem seleção: rápido ⇄ automático.' 20 203 810 23
    $active = Add-UI Label 'Em uso: não alterado pelo programa' 20 230 810 25
    $active.AutoEllipsis = $true
    $active.Anchor = 'Top, Left, Right'
    $active.Font = [Drawing.Font]::new('Segoe UI',11,[Drawing.FontStyle]::Bold)
    $status = Add-UI Label 'Pronto.' 20 258 810 43
    $status.Anchor = 'Top, Left, Right'
    $grid = Add-UI ListView '' 20 306 810 215
    $grid.Anchor = 'Top, Bottom, Left, Right'
    $grid.View = 'Details'
    $grid.HeaderStyle = 'Clickable'
    $grid.FullRowSelect = $true
    $grid.GridLines = $true
    $grid.CheckBoxes = $true
    $grid.HideSelection = $false
    $grid.MultiSelect = $false
    foreach ($col in @(@('Pos.',48),@('Serviço',246),@('IP preferido',145),@('Mediana',97),@('IP reserva',140),@('Mediana',94))) {
        [void]$grid.Columns.Add([string]$col[0],[int]$col[1])
    }
    $countdown = Add-UI Label '' 20 528 810 23
    $countdown.Anchor = 'Bottom, Left, Right'

    $script:brandIcon=$null
    try {
        if ($script:exe -and [IO.File]::Exists($script:exe)) {
            $script:brandIcon=[Drawing.Icon]::ExtractAssociatedIcon($script:exe)
            $form.Icon=$script:brandIcon
        }
    } catch {}
    $form.BackColor=[Drawing.Color]::FromArgb(236,244,251)
    $form.ForeColor=[Drawing.Color]::FromArgb(22,49,70)
    $hero = [Windows.Forms.Panel]::new()
    $hero.SetBounds(0,0,$form.ClientSize.Width,77)
    $hero.Anchor='Top, Left, Right'
    $hero.BackColor=[Drawing.Color]::FromArgb(22,44,64)
    $form.Controls.Add($hero)
    $hero.SendToBack()
    $script:mica=$false
    $hero.Add_Paint({
        param($sender,$ev)
        if ($script:mica) { $ev.Graphics.Clear([Drawing.Color]::Black); return }
        $gloss=[Drawing.Drawing2D.LinearGradientBrush]::new(
            $hero.ClientRectangle,[Drawing.Color]::FromArgb(19,36,59),[Drawing.Color]::FromArgb(37,100,115),15.0)
        try { $ev.Graphics.FillRectangle($gloss,$hero.ClientRectangle) } finally { $gloss.Dispose() }
    })
    $title.Location=[Drawing.Point]::new(72,8)
    $title.ForeColor=[Drawing.Color]::FromArgb(238,254,255)
    $title.BackColor=[Drawing.Color]::Transparent
    $hero.Controls.Add($title)
    $subtitle.ForeColor=[Drawing.Color]::FromArgb(163,224,224)
    $subtitle.BackColor=[Drawing.Color]::Transparent
    $hero.Controls.Add($subtitle)
    $hero.Controls.Add($aboutButton)
    $aboutButton.Anchor='Top, Right'
    $aboutButton.FlatStyle='Flat'
    $aboutButton.ForeColor=[Drawing.Color]::White
    $aboutButton.BackColor=[Drawing.Color]::FromArgb(37,71,86)
    if ($script:brandIcon) {
        $mark=[Windows.Forms.PictureBox]::new()
        $mark.SetBounds(22,12,43,48)
        $mark.Image=$script:brandIcon.ToBitmap()
        $mark.SizeMode='CenterImage'
        $mark.BackColor=[Drawing.Color]::Transparent
        $hero.Controls.Add($mark)
    }
    $aboutButton.Add_Click({
        [void][Windows.Forms.MessageBox]::Show($form,
            "Rotação DNS 5.0`n`nAlternância de DNS IPv4, teste de latência e restauração do perfil original.`n`nProjeto de Douglas Pan. Código sob licença MIT.",
            'Sobre o Rotação DNS','OK','Information')
    })
    $grid.BackColor=[Drawing.Color]::FromArgb(248,252,255)
    $grid.ForeColor=[Drawing.Color]::FromArgb(24,54,73)
    foreach ($b in @($quickButton,$testButton,$stopButton,$addButton,$removeButton)) {
        $b.FlatStyle='Flat'
        $b.BackColor=[Drawing.Color]::FromArgb(223,237,247)
        $b.ForeColor=[Drawing.Color]::FromArgb(25,64,83)
        $b.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(179,204,221)
    }
    $form.Add_Shown({
        # System material where supported; the gradient remains on other versions.
        try {
            if ([Environment]::OSVersion.Version.Build -lt 22621) { return }
            if (!('RotacaoDwm' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RotacaoDwm {
    [StructLayout(LayoutKind.Sequential)]
    public struct Margins { public int left, right, top, bottom; }
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int n);
    [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Margins m);
    public static bool Apply(IntPtr hwnd, int top) {
        int dark=1, round=2, acrylic=3;
        DwmSetWindowAttribute(hwnd,20,ref dark,4);
        DwmSetWindowAttribute(hwnd,33,ref round,4);
        Margins m=new Margins { top=top };
        return DwmSetWindowAttribute(hwnd,38,ref acrylic,4)==0 &&
            DwmExtendFrameIntoClientArea(hwnd,ref m)==0;
    }
}
'@
            }
            if ([RotacaoDwm]::Apply($form.Handle,$hero.Height)) {
                $script:mica=$true
                $hero.BackColor=[Drawing.Color]::Black
                $hero.Invalidate()
            }
        } catch {}
    })

    $script:adapters = @(Get-Adapters)
    $sel = 0
    try {
        $metrics = @{}
        Get-NetIPInterface -AddressFamily IPv4 | ForEach-Object { $metrics[[int]$_.InterfaceIndex] = [int]$_.InterfaceMetric }
        $indices = @($script:adapters | ForEach-Object { [int]$_.ifIndex })
        $default = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix '0.0.0.0/0' |
            Where-Object { [int]$_.InterfaceIndex -in $indices } |
            Sort-Object { [int]$_.RouteMetric + [int]$metrics[[int]$_.InterfaceIndex] } |
            Select-Object -First 1
        if ($default) { $sel = [array]::IndexOf($indices,[int]$default.InterfaceIndex) }
    } catch {}
    foreach ($a in $script:adapters) { [void]$adapterBox.Items.Add($a.Name) }
    if ($adapterBox.Items.Count) { $adapterBox.SelectedIndex = [Math]::Max(0,$sel) }
    else { $status.Text = 'Nenhum Wi-Fi ou Ethernet ativo. Você ainda pode restaurar um backup.' }
    if (Test-Path -LiteralPath $stateFile) {
        $status.Text = 'Backup anterior encontrado. Iniciar vai restaurá-lo automaticamente antes de medir.'
    }

    $script:running=$false; $script:pendingRestore=$false; $script:closeAfter=$false; $script:allowClose=$false; $script:restoreFailed=$false
    $script:worker=$null; $script:job=$null; $script:req=$null; $script:rank=@()
    $script:phase='Off'; $script:phaseClock=[Diagnostics.Stopwatch]::new()
    $script:guid=[guid]::Empty
    $script:timer=[Windows.Forms.Timer]::new()
    $timer.Interval=220

    $script:tray = [Windows.Forms.NotifyIcon]::new()
    $tray.Icon = if ($script:brandIcon) { $script:brandIcon } else { [Drawing.SystemIcons]::Application }
    $tray.Text = 'RotacaoDNS'
    $tray.ContextMenuStrip = [Windows.Forms.ContextMenuStrip]::new()
    $menuOpen = $tray.ContextMenuStrip.Items.Add('Abrir')
    $menuStart = $tray.ContextMenuStrip.Items.Add('Iniciar')
    $menuQuick = $tray.ContextMenuStrip.Items.Add('Trocar agora')
    $menuStop = $tray.ContextMenuStrip.Items.Add('Parar e restaurar')
    $menuExit = $tray.ContextMenuStrip.Items.Add('Sair e restaurar')

    function Save-Prefs {
        try {
            New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
            $val=[pscustomobject]@{Tray=$trayBox.Checked; Minutes=[int]$minutes.Value; Dhcp=$dhcpBox.Checked}
            $val | ConvertTo-Json -Compress | Set-Content -LiteralPath $script:prefFile -Encoding UTF8
        } catch { $status.Text='Não foi possível salvar as preferências.' }
    }
    function Show-Main {
        $form.Show()
        $form.WindowState='Normal'
        $form.Activate()
    }
    function Set-AutoStart([bool]$enable) {
        if ($enable) {
            if (!$script:exe -or ![IO.File]::Exists($script:exe)) { throw 'Abra o arquivo .exe para configurar essa opção.' }
            $reg='"' + $script:exe + '" --rotacao-boot'
            if ($reg.Length -gt 259) { throw 'Mova o executável para um caminho mais curto antes de ativar.' }
            if (!(Test-Path -LiteralPath $script:runKey)) { New-Item -Path $script:runKey | Out-Null }
            New-ItemProperty -LiteralPath $script:runKey -Name $script:runName -Value $reg -PropertyType String -Force | Out-Null
        } elseif (Get-ItemProperty -LiteralPath $script:runKey -Name $script:runName -ErrorAction SilentlyContinue) {
            Remove-ItemProperty -LiteralPath $script:runKey -Name $script:runName
        }
    }
    function Invoke-Elevated([string]$argsToPass) {
        if (!$script:exe -or ![IO.File]::Exists($script:exe)) {
            $status.Text='Abra o .exe para solicitar permissão de administrador.'; return
        }
        if ($script:held) { $mutex.ReleaseMutex(); $script:held=$false }
        try {
            Start-Process -FilePath $script:exe -ArgumentList $argsToPass -Verb RunAs -ErrorAction Stop
            $script:allowClose=$true
            $form.Close()
        } catch {
            try { $script:held=$mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $script:held=$true }
            if (!$script:held) { $script:allowClose=$true; $form.Close(); return }
            $status.Text='A permissão não foi concedida. O DNS não foi alterado.'
        }
    }

    function Update-Buttons {
        $busy = $null -ne $script:worker
        $dirty = Test-Path -LiteralPath $stateFile
        $startButton.Enabled = !$busy -and !$script:running -and ($adapterBox.SelectedIndex -ge 0) -and ($script:catalog.Count -gt 0)
        $testButton.Enabled = !$busy -and !$script:running -and ($script:catalog.Count -gt 0)
        $quickButton.Enabled = !$busy -and $script:running
        $adapterBox.Enabled = !$busy -and !$script:running
        $stopButton.Enabled = !$script:pendingRestore -and ($script:running -or $dirty -or $busy)
        $dhcpBox.Enabled=!$busy -and !$script:running
        $addButton.Enabled=!$busy -and !$script:running
        $removeButton.Enabled=$addButton.Enabled -and ($grid.SelectedItems.Count -gt 0)
        $menuStart.Enabled=$startButton.Enabled; $menuQuick.Enabled=$quickButton.Enabled; $menuStop.Enabled=$stopButton.Enabled
        $tray.Text=if ($script:running) { 'RotacaoDNS: ciclo em execução' } else { 'RotacaoDNS: parado' }
    }
    $script:catalogFile = Join-Path $stateDir 'catalog.json'
    $script:catalog = @($pairs)
    $script:seen = @{}
    $script:rankNumber = @{}
    $script:manual = @()
    $script:manualPos = 0
    try {
        if (Test-Path -LiteralPath $script:catalogFile) {
            $saved = @(Get-Content -LiteralPath $script:catalogFile -Raw | ConvertFrom-Json)
            if ($saved.Count -gt 80) { throw 'Lista acima do limite.' }
            foreach ($entry in $saved) {
                if (!$entry.Name -or $entry.Name.Length -gt 70 -or $entry.IPs.Count -notin @(1,2)) { throw 'Entrada inválida.' }
                foreach ($ip in $entry.IPs) { Assert-IPv4 $ip }
            }
            $script:catalog = $saved
        }
    } catch { $status.Text='A lista salva é inválida. Exibindo a lista padrão sem substituí-la.' }
    function Save-Catalog($newList) {
        New-Item -ItemType Directory -Path $stateDir -Force | Out-Null
        $tmp=Join-Path $stateDir ([guid]::NewGuid().ToString()+'.tmp')
        try {
            ConvertTo-Json -InputObject @($newList) -Depth 5 | Set-Content -LiteralPath $tmp -Encoding UTF8
            if ([IO.File]::Exists($script:catalogFile)) {
                $rollback=$tmp+'.bak'
                [IO.File]::Replace($tmp,$script:catalogFile,$rollback)
                Remove-Item -LiteralPath $rollback -ErrorAction SilentlyContinue
            } else { [IO.File]::Move($tmp,$script:catalogFile) }
        } finally { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue } }
        $script:catalog=@($newList)
    }
    $script:sortColumn=-1
    $script:sortDesc=$false
    $script:reordering=$false
    $script:columnLabels=@('Pos.','Serviço','IP preferido','Mediana','IP reserva','Mediana')

    function Get-ColumnKey([int]$i,[int]$column) {
        $entry=$script:catalog[$i]
        switch ($column) {
            0 {
                if ($script:rankNumber.ContainsKey($i)) { return [int]$script:rankNumber[$i] }
            }
            1 { return [string]$entry.Name }
            {$_ -in @(2,4)} {
                $slot=if ($column -eq 2) { 0 } else { 1 }
                $ip=$entry.IPs[$slot]
                if ($ip) {
                    [long]$key=0
                    foreach ($octet in ($ip -split '\.')) { $key=$key*256+[int]$octet }
                    return $key
                }
            }
            {$_ -in @(3,5)} {
                $slot=if ($column -eq 3) { 0 } else { 1 }
                $ip=$entry.IPs[$slot]
                if ($ip -and $script:seen.ContainsKey($ip) -and $script:seen[$ip].Done -and $null -ne $script:seen[$ip].Ms) {
                    return [double]$script:seen[$ip].Ms
                }
            }
        }
        return $null
    }

    function Sort-Grid([switch]$FromHeader) {
        if ($script:sortColumn -lt 0 -or $grid.Items.Count -lt 2) { return }
        $sortKeys=@(foreach ($row in $grid.Items) {
            $id=[int]$row.Tag
            $key=Get-ColumnKey $id $script:sortColumn
            [pscustomobject]@{Row=$row; Id=$id; Missing=[int]($null -eq $key); Value=$key}
        })
        $ordered=@($sortKeys | Sort-Object -Property Missing,@{Expression='Value'; Descending=$script:sortDesc},Id)
        if ((($ordered.Id) -join ',') -eq (($sortKeys.Id) -join ',')) { return }
        $checked=@($grid.CheckedItems | ForEach-Object { [int]$_.Tag })
        $selected=@($grid.SelectedItems | ForEach-Object { [int]$_.Tag })
        $top=$null
        if (!$FromHeader -and $grid.TopItem) { $top=$grid.TopItem }
        $script:reordering=$true
        $grid.BeginUpdate()
        try {
            $grid.Items.Clear()
            $grid.Items.AddRange([Windows.Forms.ListViewItem[]]@($ordered | ForEach-Object { $_.Row }))
            foreach ($row in $grid.Items) {
                $row.Checked = [int]$row.Tag -in $checked
                $row.Selected = [int]$row.Tag -in $selected
            }
            if ($top) { $grid.TopItem=$top }
        } finally {
            $grid.EndUpdate()
            $script:reordering=$false
        }
        Update-Buttons
    }

    $grid.Add_ColumnClick({
        param($sender,$evt)
        if ($script:sortColumn -eq $evt.Column) { $script:sortDesc=!$script:sortDesc }
        else { $script:sortColumn=$evt.Column; $script:sortDesc=$false }
        for ($j=0; $j -lt $grid.Columns.Count; $j++) { $grid.Columns[$j].Text=$script:columnLabels[$j] }
        $arrow=if ($script:sortDesc) { ' ▼' } else { ' ▲' }
        $grid.Columns[$evt.Column].Text=$script:columnLabels[$evt.Column]+$arrow
        Sort-Grid -FromHeader
    })

    function Fill-List {
        $script:rankNumber=@{}
        $grid.BeginUpdate()
        try {
            $grid.Items.Clear()
            for ($i=0; $i -lt $script:catalog.Count; $i++) {
                $entry=$script:catalog[$i]
                $row=[Windows.Forms.ListViewItem]::new('')
                $row.Tag=$i
                [void]$row.SubItems.Add([string]$entry.Name)
                [void]$row.SubItems.Add([string]$entry.IPs[0])
                [void]$row.SubItems.Add('Não medido')
                [void]$row.SubItems.Add([string]$entry.IPs[1])
                [void]$row.SubItems.Add($(if ($entry.IPs.Count -eq 2) { 'Não medido' } else { '—' }))
                [void]$grid.Items.Add($row)
            }
        } finally { $grid.EndUpdate() }
        Paint-List
        if ($script:sortColumn -in @(1,2,4)) { Sort-Grid }
    }
    function Get-Cell([string]$ip) {
        if (!$ip) { return '—' }
        if (!$script:seen.ContainsKey($ip)) { return 'Não medido' }
        $x=$script:seen[$ip]
        if (!$x.Done) { return 'Medindo…' }
        if ($null -eq $x.Ms) { return 'Falhou' }
        return ('{0:F1} ms' -f $x.Ms)
    }
    function Paint-List {
        $grid.BeginUpdate()
        try {
            foreach ($row in $grid.Items) {
                $i=[int]$row.Tag
                $entry=$script:catalog[$i]
                $row.Text=[string]$script:rankNumber[$i]
                $row.SubItems[3].Text=Get-Cell $entry.IPs[0]
                $row.SubItems[5].Text=Get-Cell $entry.IPs[1]
            }
        } finally { $grid.EndUpdate() }
        if ($script:sortColumn -in @(0,3,5)) { Sort-Grid }
    }
    function Show-Rank($rank) {
        $script:rankNumber=@{}
        $n=0
        foreach ($x in $rank) {
            $n++
            for ($i=0; $i -lt $script:catalog.Count; $i++) {
                if ($script:catalog[$i].Name -eq $x.Name) { $script:rankNumber[$i]=$n; break }
            }
        }
        Paint-List
    }
    function Drain-Progress {
        if (!$script:req) { return }
        $sample=$null; $changed=$false
        while ($script:req.Progress.TryDequeue([ref]$sample)) {
            $script:seen[$sample.IP]=@{Done=$true; Ms=$sample.Ms}
            $changed=$true
        }
        if ($changed) { Paint-List }
    }
    function Add-Service {
        $dialog=[Windows.Forms.Form]::new()
        $dialog.Text='Adicionar serviço DNS'
        $dialog.StartPosition='CenterParent'
        $dialog.ClientSize=[Drawing.Size]::new(455,218)
        $dialog.FormBorderStyle='FixedDialog'
        $dialog.MinimizeBox=$false; $dialog.MaximizeBox=$false
        $inputs=@()
        $n=0
        foreach ($label in @('Nome / alias','IPv4 principal','IPv4 secundário (opcional)')) {
            $lbl=[Windows.Forms.Label]::new(); $lbl.Text=$label; $lbl.SetBounds(14,16+42*$n,178,25)
            $box=[Windows.Forms.TextBox]::new(); $box.SetBounds(196,13+42*$n,242,26)
            $box.MaxLength=70
            $dialog.Controls.Add($lbl); $dialog.Controls.Add($box)
            $inputs+=$box; $n++
        }
        $warn=[Windows.Forms.Label]::new(); $warn.Text='Use o secundário do mesmo serviço e perfil do principal.'; $warn.SetBounds(14,137,425,35); $dialog.Controls.Add($warn)
        $ok=[Windows.Forms.Button]::new(); $ok.Text='Salvar'; $ok.SetBounds(250,174,86,29); $dialog.Controls.Add($ok)
        $back=[Windows.Forms.Button]::new(); $back.Text='Cancelar'; $back.SetBounds(344,174,94,29)
        $back.DialogResult='Cancel'; $dialog.Controls.Add($back); $dialog.CancelButton=$back; $dialog.AcceptButton=$ok
        $ok.Add_Click({
            try {
                $name=$inputs[0].Text.Trim()
                $first=$inputs[1].Text.Trim()
                $second=$inputs[2].Text.Trim()
                if (!$name) { throw 'Digite um nome para o serviço.' }
                if ($script:catalog.Count -ge 80) { throw 'Limite de 80 serviços.' }
                if ($script:catalog.Name -contains $name) { throw 'Esse nome já está na lista.' }
                Assert-IPv4 $first
                $ips=@($first)
                if ($second) { Assert-IPv4 $second; if ($second -eq $first) { throw 'Use endereços diferentes.' }; $ips+=$second }
                foreach ($entry in $script:catalog) {
                    if ((($entry.IPs | Sort-Object) -join ',') -eq (($ips | Sort-Object) -join ',')) {
                        throw 'Esse serviço já está na lista.'
                    }
                }
                Save-Catalog (@($script:catalog)+@([pscustomobject]@{Name=$name; IPs=$ips}))
                Fill-List; $status.Text='Serviço adicionado.'; Update-Buttons
                $dialog.DialogResult='OK'; $dialog.Close()
            } catch { $warn.Text=[string]$_ }
        })
        [void]$dialog.ShowDialog($form)
        $dialog.Dispose()
    }
    function Remove-Service {
        if (!$grid.SelectedItems.Count) { return }
        $index=[int]$grid.SelectedItems[0].Tag
        try {
            $nextList=@(for ($i=0; $i -lt $script:catalog.Count; $i++) { if ($i -ne $index) { $script:catalog[$i] } })
            Save-Catalog $nextList
            Fill-List; $status.Text='Serviço removido.'; Update-Buttons
        } catch { $status.Text="A lista não foi alterada: $_" }
    }
    function Begin-Dns([string]$action) {
        if ($script:worker) { return }
        $previous = @()
        if ($action -eq 'Fast') { $previous = @($script:rank) }
        $target=-1
        if ($action -in @('ManualStart','ManualSwitch')) { $target=$script:manual[$script:manualPos] }
        if ($action -in @('Start','Probe','Test','ManualStart','ManualSwitch') -or ($action -eq 'Fast' -and !$dhcpBox.Checked)) {
            $measuring=if ($target -ge 0) { @($script:catalog[$target]) } else { @($script:catalog) }
            foreach ($entry in $measuring) {
                foreach ($ip in $entry.IPs) { $script:seen[$ip]=@{Done=$false; Ms=$null} }
            }
            $script:rankNumber=@{}; Paint-List
        }
        $script:req = [pscustomobject]@{
            Action=$action; Adapter=$script:guid; Ranking=$previous; Catalog=@($script:catalog); Target=$target; UseDhcp=$dhcpBox.Checked
            Progress=[Collections.Concurrent.ConcurrentQueue[object]]::new()
            Cancel=[Threading.ManualResetEventSlim]::new($false)
        }
        if ($action -eq 'Restore') { $script:restoreFailed=$false; $status.Text = 'Restaurando o DNS original…' }
        elseif ($action -eq 'Fast' -and $dhcpBox.Checked) { $status.Text = 'Aplicando o mais rápido do último teste…' }
        elseif ($action -eq 'Network') { $status.Text = 'Voltando ao DNS automático da rede…' }
        elseif ($action -eq 'Probe') { $status.Text = 'DNS automático ativo. Medindo os serviços…' }
        elseif ($target -ge 0) { $status.Text = "Testando apenas $($script:catalog[$target].Name)…" }
        else { $status.Text = 'Medindo os serviços da lista…' }
        $script:worker = [PowerShell]::Create()
        try {
            $code = 'param($request)' + "`n" + $script:engine + "`n" + 'Invoke-DnsAction $request'
            [void]$script:worker.AddScript($code).AddArgument($script:req)
            $script:job = $script:worker.BeginInvoke()
        } catch {
            $script:worker.Dispose(); $script:worker=$null
            $script:req.Cancel.Dispose(); $script:req=$null
            $script:running=$false; $script:pendingRestore=$false; $script:closeAfter=$false
            $status.Text = "Não foi possível iniciar a operação: $_"
        }
        Update-Buttons
    }
    function Request-Stop {
        $script:running=$false
        if ($script:worker) {
            if ($script:req.Action -ne 'Restore') {
                $script:pendingRestore=$script:isAdmin
                $script:req.Cancel.Set()
                $status.Text=if ($script:isAdmin) { 'Parando o teste para restaurar o DNS original…' } else { 'Parando o teste…' }
            }
            Update-Buttons
        } elseif ($script:isAdmin) { Begin-Dns Restore }
    }

    $script:syncOptions=$true
    $trayBox.Checked=$script:prefs.Tray
    $dhcpBox.Checked=$script:prefs.Dhcp
    $bootBox.Checked=[bool](Get-ItemProperty -LiteralPath $script:runKey -Name $script:runName -ErrorAction SilentlyContinue)
    $tray.Visible=$trayBox.Checked
    $script:syncOptions=$false
    $trayBox.Add_CheckedChanged({ $tray.Visible=$trayBox.Checked; Save-Prefs })
    $minutes.Add_ValueChanged({ Save-Prefs })
    $dhcpBox.Add_CheckedChanged({ Save-Prefs })
    $bootBox.Add_CheckedChanged({
        if ($script:syncOptions) { return }
        try { Set-AutoStart $bootBox.Checked }
        catch {
            $status.Text="A opção não foi salva: $_"
            $script:syncOptions=$true; $bootBox.Checked=!$bootBox.Checked; $script:syncOptions=$false
        }
    })
    $tray.Add_DoubleClick({ Show-Main })
    $menuOpen.Add_Click({ Show-Main })
    $menuStart.Add_Click({ Show-Main; Start-Selected })
    $menuQuick.Add_Click({ Advance-Phase })
    $menuStop.Add_Click({ Stop-Selected })
    $menuExit.Add_Click({ $script:forceExit=$true; Show-Main; $form.Close() })
    $form.Add_Resize({ if ($trayBox.Checked -and $form.WindowState -eq 'Minimized') { $form.Hide() } })
    $grid.Add_ItemCheck({
        param($sender,$e)
        if ($script:reordering) { return }
        if ($script:running -or $script:worker -or ($e.NewValue -eq 'Checked' -and $grid.CheckedItems.Count -ge 2)) {
            $e.NewValue=$e.CurrentValue
        }
    })
    $grid.Add_SelectedIndexChanged({ if (!$script:reordering) { Update-Buttons } })
    $addButton.Add_Click({ Add-Service })
    $removeButton.Add_Click({ Remove-Service })
    Fill-List
    function Start-Selected {
        $script:manual=@($grid.CheckedItems | ForEach-Object { [int]$_.Tag } | Sort-Object)
        if ($script:manual.Count -eq 1) { $status.Text='Marque um segundo serviço ou desmarque o atual para usar o ciclo automático.'; return }
        $script:manualPos=0
        $script:guid = [guid]$script:adapters[$adapterBox.SelectedIndex].InterfaceGuid
        if (!$script:isAdmin) {
            $choices=if ($script:manual.Count -eq 2) { $script:manual -join ',' } else { '-' }
            Invoke-Elevated ("--rotacao-admin-start {0} {1} {2} {3}" -f $script:guid,[int]$minutes.Value,$choices,$identity.User.Value)
            return
        }
        $script:running=$true
        $script:rank=@(); $script:phase='Off'; $script:phaseClock.Reset(); Show-Rank @()
        if ($script:manual.Count -eq 2) { Begin-Dns ManualStart } else { Begin-Dns Start }
    }
    function Stop-Selected {
        if (!$script:isAdmin -and !$script:worker -and (Test-Path -LiteralPath $stateFile)) {
            Invoke-Elevated ("--rotacao-admin-restore {0}" -f $identity.User.Value); return
        }
        Request-Stop
    }
    $startButton.Add_Click({ Start-Selected })
    function Advance-Phase {
        if ($script:phase -eq 'Fast') {
            if ($dhcpBox.Checked) { Begin-Dns Network } else { Begin-Dns Fast }
        } elseif ($script:phase -eq 'Network') {
            if ($script:manual.Count -eq 2) { Begin-Dns ManualSwitch } else { Begin-Dns Fast }
        } elseif ($script:phase -eq 'Manual') {
            if ($dhcpBox.Checked) { Begin-Dns Network } else { Begin-Dns ManualSwitch }
        } elseif ($script:phase -eq 'ManualRetry') { Begin-Dns ManualSwitch }
    }
    $quickButton.Add_Click({ Advance-Phase })
    $testButton.Add_Click({ Begin-Dns Test })
    $stopButton.Add_Click({ Stop-Selected })
    $form.Add_FormClosing({
        param($sender,$ev)
        if ($trayBox.Checked -and !$script:forceExit -and !$script:allowClose -and $ev.CloseReason -eq 'UserClosing') {
            $ev.Cancel=$true; $form.Hide(); return
        }
        if ($script:allowClose -or ($script:restoreFailed -and !$script:worker)) { return }
        if ($script:worker -or $script:running -or ($script:isAdmin -and (Test-Path -LiteralPath $stateFile))) {
            $ev.Cancel=$true
            $script:closeAfter=$true
            Request-Stop
        }
    })
    $timer.Add_Tick({
        Drain-Progress
        if ($script:worker -and $script:job -and $script:job.IsCompleted) {
            $which=$script:req.Action
            $ok=$false; $prefetch=$false
            try {
                $result=$script:worker.EndInvoke($script:job)
                if ($result.Count -ne 1) { throw 'A operação não retornou um resultado válido.' }
                $x=$result[0]
                if ($x.Refreshed -and !$script:req.Cancel.IsSet) {
                    $script:rank=@($x.Ranking)
                    Show-Rank $script:rank
                }
                if ($x.Phase -and $script:running) {
                    $script:phase=$x.Phase
                    if ($x.Phase -eq 'Manual') { $script:manualPos=1-$script:manualPos }
                    $script:phaseClock.Restart()
                    $prefetch=$x.Phase -eq 'Network' -and $script:manual.Count -ne 2
                    if ($prefetch) { $script:rank=@() }
                }
                if ($x.Active) { $active.Text="Em uso: $($x.Active)" }
                if ($which -eq 'Restore' -and !(Test-Path -LiteralPath $stateFile)) {
                    $active.Text='Em uso: configuração original do Windows'
                }
                $status.Text=[string]$x.Message
                $ok=$true
            } catch {
                $script:running=$false
                if ($which -eq 'Restore') {
                    $script:closeAfter=$false; $script:restoreFailed=$true
                    $status.Text="Restauração falhou. Backup preservado. $_"
                } else { $status.Text="Não foi possível concluir: $_" }
            } finally {
                $script:worker.Dispose(); $script:worker=$null; $script:job=$null
                $script:req.Cancel.Dispose(); $script:req=$null
            }
            if ($which -eq 'Restore') { $script:pendingRestore=$false }
            if ($script:pendingRestore) {
                $script:pendingRestore=$false
                Begin-Dns Restore
            } elseif ($which -eq 'Restore' -and $script:closeAfter -and $ok) {
                $script:allowClose=$true
                $form.Close()
                return
            } elseif ($script:closeAfter -and !$script:isAdmin -and !$script:worker) {
                $script:allowClose=$true; $form.Close(); return
            } elseif ($ok -and $prefetch -and $script:running) { Begin-Dns Probe }
            Update-Buttons
        }
        if ($script:running) {
            $left=[int][Math]::Ceiling([int]$minutes.Value*60-$script:phaseClock.Elapsed.TotalSeconds)
            if ($script:phase -eq 'Off') { $countdown.Text='Aguardando a primeira medição…'; return }
            if (!$script:worker -and $left -le 0) { Advance-Phase; return }
            if ($left -gt 0) {
                $span=[timespan]::FromSeconds($left)
                $countdown.Text='Próxima troca em {0:D2}:{1:D2}' -f ([int][Math]::Floor($span.TotalMinutes)),$span.Seconds
            } else { $countdown.Text='Aguardando a medição atual terminar…' }
        } else { $countdown.Text='Alterações limitadas ao DNS IPv4. A rotação só começa com Iniciar.' }
    })
    Update-Buttons
    $timer.Start()
    $form.Add_Shown({
        if ($script:boot -and $trayBox.Checked) { $form.Hide() }
        if (!$script:isAdmin) { return }
        if ($script:launchLine -match '\s--rotacao-admin-start ([0-9a-fA-F-]{36}) ([0-9]{1,3}) (-|[0-9]{1,2},[0-9]{1,2}) (S-[0-9-]+)\s*$') {
            $wanted=[guid]$Matches[1]
            $mins=[int]$Matches[2]
            $choices=$Matches[3]
            if ($Matches[4] -ne $identity.User.Value) {
                $status.Text='Use a mesma conta do Windows para manter a lista e o backup.'; return
            }
            if ($choices -ne '-') {
                $ids=@($choices.Split(',') | ForEach-Object { [int]$_ })
                if ($ids[0] -ge $grid.Items.Count -or $ids[1] -ge $grid.Items.Count -or $ids[0] -eq $ids[1]) {
                    $status.Text='A seleção não está mais na lista.'; return
                }
                foreach ($row in $grid.Items) { if ([int]$row.Tag -in $ids) { $row.Checked=$true } }
            }
            for ($i=0; $i -lt $script:adapters.Count; $i++) {
                if ([guid]$script:adapters[$i].InterfaceGuid -eq $wanted) {
                    $adapterBox.SelectedIndex=$i
                    $minutes.Value=[Math]::Max(1,[Math]::Min(120,$mins))
                    Start-Selected
                    return
                }
            }
            $status.Text='O adaptador solicitado não está mais conectado.'
        } elseif ($script:launchLine -match '\s--rotacao-admin-restore (S-[0-9-]+)\s*$') {
            if ($Matches[1] -eq $identity.User.Value) { Request-Stop }
            else { $status.Text='Use a mesma conta do Windows para acessar o backup.' }
        }
    })
    [Windows.Forms.Application]::Run($form)
} catch {
    [void][Windows.Forms.MessageBox]::Show([string]$_,'RotacaoDNS')
} finally {
    if ($script:tray) { $script:tray.Visible=$false; $script:tray.Dispose() }
    if ($script:brandIcon) { $script:brandIcon.Dispose() }
    if ($script:timer) { $script:timer.Stop(); $script:timer.Dispose() }
    if ($script:held) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
