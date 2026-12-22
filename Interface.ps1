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
$script:prefs = @{Tray=$false; Minutes=1; Dhcp=$true; Timeout=5}
try {
    if (Test-Path -LiteralPath $script:prefFile) {
        $loaded = Get-Content -LiteralPath $script:prefFile -Raw | ConvertFrom-Json
        $script:prefs.Tray = $loaded.Tray -eq $true
        if ($loaded.PSObject.Properties['Timeout']) { $script:prefs.Timeout=[Math]::Min(60,[Math]::Max(1,[int]$loaded.Timeout)) }
        if ($loaded.PSObject.Properties['Dhcp']) { $script:prefs.Dhcp=$loaded.Dhcp -eq $true }
        $script:prefs.Minutes = [Math]::Min(120,[Math]::Max(1,[int]$loaded.Minutes))
    }
} catch {}
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$script:isAdmin=([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
# Abertura manual pede UAC automaticamente. O login do Windows não pede UAC.
if (!$script:isAdmin -and !$script:boot -and $script:launchLine -notmatch '\s--rotacao-admin-open\s*$' -and
    $script:exe -and [IO.File]::Exists($script:exe)) {
    try { Start-Process -FilePath $script:exe -Verb RunAs -ArgumentList '--rotacao-admin-open' -ErrorAction Stop; return } catch {}
}
$mutex = [Threading.Mutex]::new($false,'Local\PanDot-RotacaoDNS-1')
$script:held = $false
try {
    try { $script:held = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $script:held = $true }
    if (!$script:held -and $script:boot) { return }
    if (!$script:held) { throw 'Feche a outra janela do RotacaoDNS antes de abrir esta.' }
    $script:forceExit=$false
    $script:form = [Windows.Forms.Form]::new()
    $form.Text = 'Rotação DNS 5.1.1'
    $form.ClientSize = [Drawing.Size]::new(1010,620)
    $form.MinimumSize = [Drawing.Size]::new(1030,640)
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
    $null=Add-UI Label 'Timeout por IP (s)' 625 88 146 25
    $timeoutBox=Add-UI NumericUpDown '' 773 84 66 30
    $timeoutBox.Minimum=1; $timeoutBox.Maximum=60; $timeoutBox.Value=$script:prefs.Timeout
    $timeoutBox.TextAlign='Center'

    $startButton = Add-UI Button 'Iniciar' 20 127 118 34
    $startButton.BackColor = [Drawing.Color]::FromArgb(16,105,88)
    $startButton.ForeColor = [Drawing.Color]::White
    $startButton.FlatStyle = 'Flat'
    $blindButton = Add-UI Button 'Iniciar sem testar' 144 127 155 34
    $quickButton = Add-UI Button 'Trocar agora' 307 127 132 34
    $testButton = Add-UI Button 'Só testar' 447 127 110 34
    $stopButton = Add-UI Button 'Parar e restaurar' 565 127 155 34
    $addButton = Add-UI Button 'Adicionar' 728 127 100 34
    $removeButton = Add-UI Button 'Remover' 836 127 100 34
    $bootBox = Add-UI CheckBox 'Abrir com o Windows' 20 172 212 26
    $trayBox = Add-UI CheckBox 'Manter na bandeja ao fechar' 244 172 278 26
    $dhcpBox = Add-UI CheckBox 'Intercalar com DNS do Windows' 540 172 430 30
    $dhcpBox.AutoSize=$true
    $aboutButton = Add-UI Button 'Sobre' 916 23 66 30
    $manualHint = Add-UI Label 'Marque quantos serviços quiser. Sem marcações, Iniciar mede toda a aba ativa.' 20 203 966 23
    $active = Add-UI Label 'Em uso: não alterado pelo programa' 20 230 966 25
    $active.AutoEllipsis = $true
    $active.Anchor = 'Top, Left, Right'
    $active.Font = [Drawing.Font]::new('Segoe UI',11,[Drawing.FontStyle]::Bold)
    $status = Add-UI Label 'Pronto.' 20 257 966 36
    $status.Anchor = 'Top, Left, Right'
    $groupTabs=Add-UI TabControl '' 20 296 560 32
    $groupTabs.Anchor='Top, Left, Right'
    $newGroupButton=Add-UI Button '+ Grupo' 585 295 85 29
    $editGroupButton=Add-UI Button 'Editar grupo' 676 295 100 29
    $importButton=Add-UI Button 'Importar CSV' 782 295 100 29
    $exportButton=Add-UI Button 'Exportar CSV' 888 295 105 29
    foreach ($groupButton in @($newGroupButton,$editGroupButton,$importButton,$exportButton)) { $groupButton.Anchor='Top, Right' }
    $grid = Add-UI ListView '' 20 332 973 252
    $grid.Anchor = 'Top, Bottom, Left, Right'
    $grid.View = 'Details'
    $grid.HeaderStyle = 'Clickable'
    $grid.FullRowSelect = $true
    $grid.GridLines = $true
    $grid.CheckBoxes = $true
    $grid.HideSelection = $false
    $grid.MultiSelect = $false
    foreach ($col in @(@('Pos.',55),@('Serviço',294),@('IP preferido',145),@('Mediana',130),@('IP reserva',140),@('Mediana',135))) {
        [void]$grid.Columns.Add([string]$col[0],[int]$col[1])
    }
    $countdown = Add-UI Label '' 20 590 973 24
    $countdown.Anchor = 'Bottom, Left, Right'

    $script:brandIcon=$null
    $script:brandIconStream=$null
    try {
        if ($script:embeddedIcon) {
            $script:brandIconStream=[IO.MemoryStream]::new([Convert]::FromBase64String($script:embeddedIcon))
            $script:brandIcon=[Drawing.Icon]::new($script:brandIconStream,32,32)
            $form.Icon=$script:brandIcon
        }
    } catch {}
    $form.BackColor=[Drawing.Color]::FromArgb(21,41,58)
    $form.ForeColor=[Drawing.Color]::FromArgb(232,248,252)
    $script:glassActive=$false
    $script:glassTitle=[Drawing.Brushes]::Azure
    $script:glassSub=[Drawing.SolidBrush]::new([Drawing.Color]::FromArgb(166,227,226))
    $title.Visible=$false
    $subtitle.Visible=$false
    $aboutButton.Anchor='Top, Right'
    $aboutButton.FlatStyle='Flat'
    $aboutButton.ForeColor=[Drawing.Color]::White
    $aboutButton.BackColor=[Drawing.Color]::FromArgb(37,71,86)
    # Paint the lettering on the same surface, with no separate opaque header.
    $form.Add_Paint({
        param($sender,$ev)
        if (!$script:glassActive -and $form.ClientSize.Width -gt 1 -and $form.ClientSize.Height -gt 1) {
            $wash=[Drawing.Drawing2D.LinearGradientBrush]::new($form.ClientRectangle,
                [Drawing.Color]::FromArgb(19,36,57),[Drawing.Color]::FromArgb(34,76,87),54.0)
            try { $ev.Graphics.FillRectangle($wash,$form.ClientRectangle) } finally { $wash.Dispose() }
        }
        $scale=[double]$form.DeviceDpi/96.0
        if ($scale -le 0) { $scale=1.0 }
        if ($script:brandIcon) {
            $ev.Graphics.DrawIcon($script:brandIcon,[Drawing.Rectangle]::new([int](22*$scale),[int](15*$scale),[int](38*$scale),[int](38*$scale)))
        }
        $ev.Graphics.DrawString($title.Text,$title.Font,$script:glassTitle,[single](72*$scale),[single](8*$scale))
        $ev.Graphics.DrawString($subtitle.Text,$subtitle.Font,$script:glassSub,[single](75*$scale),[single](49*$scale))
    })
    $form.Add_Resize({ $form.Invalidate() })
    $aboutButton.Add_Click({
        $modal=[Windows.Forms.Form]::new()
        $modal.Text='Sobre o Rotação DNS'
        $modal.ClientSize=[Drawing.Size]::new(500,252)
        $modal.StartPosition='CenterParent'
        $modal.FormBorderStyle='FixedDialog'
        $modal.MinimizeBox=$false; $modal.MaximizeBox=$false
        $modal.Font=[Drawing.Font]::new('Segoe UI',10)
        $modal.BackColor=[Drawing.Color]::FromArgb(25,52,66)
        $modal.ForeColor=[Drawing.Color]::Azure
        if ($script:brandIcon) { $modal.Icon=$script:brandIcon }
        $modal.Tag=$false
        $modal.Add_Shown({
            param($sender,$ev)
            try {
                if ($script:glassActive -and [RotacaoDwm]::Apply($sender.Handle)) {
                    $sender.Tag=$true; $sender.BackColor=[Drawing.Color]::Black; $sender.Invalidate($true)
                }
            } catch {}
        })
        $modal.Add_Paint({
            param($sender,$ev)
            $area=$sender.ClientRectangle
            if (!$sender.Tag -and $area.Width -gt 1 -and $area.Height -gt 1) {
                $fill=[Drawing.Drawing2D.LinearGradientBrush]::new($area,[Drawing.Color]::FromArgb(19,36,57),
                    [Drawing.Color]::FromArgb(34,76,87),54.0)
                try { $ev.Graphics.FillRectangle($fill,$area) } finally { $fill.Dispose() }
            }
        })
        # Named records keep each complete label together in the PowerShell array.
        $labels=@(
            @{Text='Rotação DNS 5.1.1'; Size=20; Top=22}
            @{Text='Teste e alternância de servidores DNS IPv4.'; Size=14; Top=66}
            @{Text='Grupos, seleção livre e importação por CSV.'; Size=11; Top=105}
            @{Text='Projeto de Douglas Pan · Licença MIT'; Size=11; Top=148}
        )
        foreach ($d in $labels) {
            $label=[Windows.Forms.Label]::new()
            $label.Text=$d.Text; $label.ForeColor=[Drawing.Color]::Azure; $label.BackColor=[Drawing.Color]::Transparent
            $label.Font=[Drawing.Font]::new('Segoe UI',[single]$d.Size); $label.SetBounds(23,$d.Top,450,36)
            $modal.Controls.Add($label)
        }
        $ok=[Windows.Forms.Button]::new(); $ok.Text='Fechar'; $ok.SetBounds(373,197,103,34)
        $ok.DialogResult='OK'; $modal.Controls.Add($ok); $modal.AcceptButton=$ok; $modal.CancelButton=$ok
        try { [void]$modal.ShowDialog($form) } finally { $modal.Dispose() }
    })
    foreach ($label in @($form.Controls | Where-Object { $_ -is [Windows.Forms.Label] -or $_ -is [Windows.Forms.CheckBox] })) {
        $label.BackColor=[Drawing.Color]::Transparent
        $label.ForeColor=[Drawing.Color]::FromArgb(236,249,252)
    }
    $grid.BackColor=[Drawing.Color]::FromArgb(248,252,255)
    $grid.ForeColor=[Drawing.Color]::FromArgb(24,54,73)
    foreach ($b in @($blindButton,$quickButton,$testButton,$stopButton,$addButton,$removeButton,$newGroupButton,$editGroupButton,$importButton,$exportButton)) {
        $b.FlatStyle='Flat'
        $b.BackColor=[Drawing.Color]::FromArgb(223,237,247)
        $b.ForeColor=[Drawing.Color]::FromArgb(25,64,83)
        $b.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(179,204,221)
    }
    $form.Add_Shown({
        # System material where supported; the gradient remains on other versions.
        try {
            if ([Windows.Forms.SystemInformation]::HighContrast) { return }
            $personalize=Get-ItemProperty -LiteralPath 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' -ErrorAction SilentlyContinue
            if ($personalize -and $personalize.PSObject.Properties['EnableTransparency'] -and $personalize.EnableTransparency -eq 0) { return }
            if (!('RotacaoDwm' -as [type])) {
                Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class RotacaoDwm {
    [StructLayout(LayoutKind.Sequential)]
    public struct Margins { public int left, right, top, bottom; }
    [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int n);
    [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref Margins m);
    public static bool Apply(IntPtr hwnd) {
        int dark=1, round=2, acrylic=3;
        DwmSetWindowAttribute(hwnd,20,ref dark,4);
        DwmSetWindowAttribute(hwnd,33,ref round,4);
        Margins m=new Margins { left=-1, right=-1, top=-1, bottom=-1 };
        return DwmSetWindowAttribute(hwnd,38,ref acrylic,4)==0 &&
            DwmExtendFrameIntoClientArea(hwnd,ref m)==0;
    }
}
'@
            }
            if ([RotacaoDwm]::Apply($form.Handle)) {
                $script:glassActive=$true
                # Uniform compositing surface: no control paints a black title strip.
                $form.BackColor=[Drawing.Color]::Black
                $form.Invalidate($true)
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
            $val=[pscustomobject]@{Tray=$trayBox.Checked; Minutes=[int]$minutes.Value; Dhcp=$dhcpBox.Checked; Timeout=[int]$timeoutBox.Value}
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
        $blindButton.Enabled=$startButton.Enabled
        $testButton.Enabled = !$busy -and !$script:running -and ($script:catalog.Count -gt 0)
        $quickButton.Enabled = !$busy -and $script:running
        $adapterBox.Enabled = !$busy -and !$script:running
        $stopButton.Enabled = !$script:pendingRestore -and ($script:running -or $dirty -or $busy)
        $dhcpBox.Enabled=$true
        $addButton.Enabled=!$busy -and !$script:running
        $groupTabs.Enabled=$addButton.Enabled
        $newGroupButton.Enabled=$addButton.Enabled
        $editGroupButton.Enabled=$addButton.Enabled
        $importButton.Enabled=$addButton.Enabled
        $exportButton.Enabled=$groupTabs.SelectedIndex -ge 0
        $removeButton.Enabled=$addButton.Enabled -and ($grid.SelectedItems.Count -gt 0)
        $menuStart.Enabled=$startButton.Enabled; $menuQuick.Enabled=$quickButton.Enabled; $menuStop.Enabled=$stopButton.Enabled
        $tray.Text=if ($script:running) { 'RotacaoDNS: ciclo em execução' } else { 'RotacaoDNS: parado' }
    }
    $script:catalogFile=Join-Path $stateDir 'groups.json'
    $oldCatalog=Join-Path $stateDir 'catalog.json'
    $script:catalog=@($pairs); $script:seen=@{}; $script:rankNumber=@{}
    $script:manual=@(); $script:manualPos=0; $script:blind=$false
    function Read-Rows($rows) {
        $names=@{}
        foreach ($entry in $rows) {
            if (!$entry.Name -or $entry.Name.Length -gt 70 -or @($entry.IPs).Count -notin @(1,2)) { throw 'Nome ou número de endereços inválido.' }
            $label=([string]$entry.Name).Trim()
            if (!$label -or $names.ContainsKey($label)) { throw "Nome duplicado ou vazio: $label" }
            $names[$label]=$true
            foreach ($ip in $entry.IPs) { Assert-IPv4 $ip }
            if ($entry.IPs.Count -eq 2 -and $entry.IPs[0] -eq $entry.IPs[1]) { throw "Use IPs diferentes em $label." }
            [pscustomobject]@{Name=$label; IPs=@($entry.IPs)}
        }
    }
    try {
        if (Test-Path -LiteralPath $oldCatalog) {
            $script:catalog=@(Read-Rows @(Get-Content -LiteralPath $oldCatalog -Raw|ConvertFrom-Json))
        }
    } catch { $status.Text='Lista antiga inválida. Usei os servidores padrão sem apagar a lista antiga.' }
    $script:groups=@(
        [pscustomobject]@{Id='padrao'; Name='Padrão'; Rows=@($script:catalog)}
        [pscustomobject]@{Id='a'; Name='Grupo A'; Rows=@()}
        [pscustomobject]@{Id='b'; Name='Grupo B'; Rows=@()}
        [pscustomobject]@{Id='c'; Name='Grupo C'; Rows=@()}
    )
    try {
        if (Test-Path -LiteralPath $script:catalogFile) {
            $cfg=Get-Content -LiteralPath $script:catalogFile -Raw|ConvertFrom-Json
            if ($cfg.Version -ne 1 -or !@($cfg.Groups).Count) { throw 'Formato do catálogo inválido.' }
            $gids=@{}
            $recovered=@(foreach ($g in $cfg.Groups) {
                if (!$g.Id -or !$g.Name -or $gids.ContainsKey([string]$g.Id)) { throw 'Grupo inválido.' }
                $gids[[string]$g.Id]=$true
                [pscustomobject]@{Id=[string]$g.Id; Name=[string]$g.Name; Rows=@(Read-Rows @($g.Rows))}
            })
            $script:groups=$recovered
        }
    } catch { $status.Text='Grupos salvos inválidos. Usei os grupos padrão sem apagar o arquivo.' }
    $script:currentGroup=0
    $script:changingGroups=$false
    function Store-Groups($next) {
        New-Item -ItemType Directory -Path $stateDir -Force|Out-Null
        $temp=Join-Path $stateDir ([guid]::NewGuid().ToString('N')+'.tmp')
        try {
            [pscustomobject]@{Version=1; Groups=@($next)}|ConvertTo-Json -Depth 8 |
                Set-Content -LiteralPath $temp -Encoding UTF8
            if ([IO.File]::Exists($script:catalogFile)) {
                $backup=$script:catalogFile+'.previous'
                if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup }
                [IO.File]::Replace($temp,$script:catalogFile,$backup)
            } else { [IO.File]::Move($temp,$script:catalogFile) }
        } finally { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -ErrorAction SilentlyContinue } }
        $script:groups=@($next)
    }
    function Save-Catalog($newList) {
        $rows=@(Read-Rows @($newList))
        $next=@(for ($i=0;$i -lt $script:groups.Count;$i++) {
            $g=$script:groups[$i]
            if ($i -eq $script:currentGroup) { [pscustomobject]@{Id=$g.Id;Name=$g.Name;Rows=$rows} } else { $g }
        })
        Store-Groups $next
        $script:catalog=$rows
    }
    function Open-Group([int]$n) {
        if ($n -lt 0 -or $n -ge $script:groups.Count) { return }
        $script:currentGroup=$n
        $script:catalog=@($script:groups[$n].Rows)
        $script:seen=@{}; $script:rank=@(); $script:rankNumber=@{}
        Fill-List
        $status.Text="Aba $($script:groups[$n].Name): $($script:catalog.Count) serviço(s)."
        Update-Buttons
    }
    function Refresh-Groups([int]$select) {
        $script:changingGroups=$true
        try {
            $groupTabs.TabPages.Clear()
            foreach ($g in $script:groups) { [void]$groupTabs.TabPages.Add([string]$g.Name) }
            $groupTabs.SelectedIndex=$select
        } finally { $script:changingGroups=$false }
        Open-Group $select
    }
    function Edit-Group([switch]$New) {
        try {
            Add-Type -AssemblyName Microsoft.VisualBasic
            $current=$script:groups[$script:currentGroup]
            $default=if ($New) { '' } else { $current.Name }
            $name=[Microsoft.VisualBasic.Interaction]::InputBox('Nome da aba (até 30 caracteres):','Rotação DNS',$default).Trim()
            if (!$name) { return }
            if ($name.Length -gt 30) { throw 'Use até 30 caracteres.' }
            if ($script:groups.Name -contains $name -and ($New -or $current.Name -ne $name)) { throw 'Essa aba já existe.' }
            if ($New) {
                $g=[pscustomobject]@{Id=[guid]::NewGuid().ToString('N');Name=$name;Rows=@()}
                Store-Groups (@($script:groups)+@($g))
                Refresh-Groups ($script:groups.Count-1)
            } else {
                $next=@(foreach($g in $script:groups) {
                    if ($g.Id -eq $current.Id) { [pscustomobject]@{Id=$g.Id;Name=$name;Rows=@($g.Rows)} } else { $g }
                })
                Store-Groups $next
                Refresh-Groups $script:currentGroup
            }
        } catch { $status.Text="Grupo não alterado: $_" }
    }
    function Import-Group {
        $dialog=[Windows.Forms.OpenFileDialog]::new()
        $dialog.Filter='Arquivos CSV (*.csv)|*.csv'
        try {
            if ($dialog.ShowDialog($form) -ne 'OK') { return }
            if ((Get-Item -LiteralPath $dialog.FileName).Length -gt 5MB) { throw 'O CSV ultrapassa 5 MB.' }
            $header=Get-Content -LiteralPath $dialog.FileName -TotalCount 1 -Encoding UTF8
            if (!$header) { throw 'O CSV precisa do cabeçalho Nome;Primario;Secundario.' }
            $sep=if ($header -like '*;*') { ';' } else { ',' }
            $columns=@(($header -split [regex]::Escape($sep)) | ForEach-Object { $_.Trim().Trim('"') })
            if ($columns.Count -ne 3 -or $columns[0] -ne 'Nome' -or $columns[1] -notin @('Primario','Primário') -or $columns[2] -notin @('Secundario','Secundário')) {
                throw 'Use três colunas: Nome, Primario e Secundario.'
            }
            $inputRows=@(Import-Csv -LiteralPath $dialog.FileName -Delimiter $sep -Encoding UTF8)
            $incoming=@(foreach ($r in $inputRows) {
                $a=([string]$r.PSObject.Properties[$columns[1]].Value).Trim()
                $b=([string]$r.PSObject.Properties[$columns[2]].Value).Trim()
                $label=([string]$r.Nome).Trim()
                if ($label -match "^'['=+@-]") { $label=$label.Substring(1) }
                if ($b) { [pscustomobject]@{Name=$label;IPs=@($a,$b)} }
                else { [pscustomobject]@{Name=$label;IPs=@($a)} }
            })
            $valid=@(Read-Rows $incoming)
            $choice=[Windows.Forms.MessageBox]::Show($form,
                "Substituir os serviços da aba atual?`nSim: substitui a lista. Não: adiciona os serviços do CSV. Cancelar: não muda nada.",
                'Importar CSV','YesNoCancel','Question')
            if ($choice -eq 'Cancel') { return }
            $new=if ($choice -eq 'Yes') { $valid } else { @($script:catalog)+$valid }
            Save-Catalog @($new)
            Fill-List; Update-Buttons
            $status.Text="Importação concluída: $($script:catalog.Count) serviço(s) nesta aba."
        } catch { $status.Text="Nada foi importado: $_" }
        finally { $dialog.Dispose() }
    }
    function Export-Group {
        $dialog=[Windows.Forms.SaveFileDialog]::new()
        $dialog.Filter='Arquivos CSV (*.csv)|*.csv'
        $dialog.FileName='rotacao-dns.csv'
        try {
            if ($dialog.ShowDialog($form) -ne 'OK') { return }
            $records=@(foreach ($entry in $script:catalog) {
                $name=[string]$entry.Name
                if ($name -match "^['=+@-]") { $name="'"+$name }
                [pscustomobject]@{Nome=$name;Primario=[string]$entry.IPs[0];Secundario=[string]$entry.IPs[1]}
            })
            if ($records.Count) { $records|Export-Csv -LiteralPath $dialog.FileName -Delimiter ';' -Encoding UTF8 -NoTypeInformation }
            else { 'Nome;Primario;Secundario'|Set-Content -LiteralPath $dialog.FileName -Encoding UTF8 }
            $status.Text='CSV exportado com Nome, Primario e Secundario.'
        } catch { $status.Text="Exportação não concluída: $_" }
        finally { $dialog.Dispose() }
    }
    $script:sortColumn=-1
    $script:sortDesc=$false
    $script:reordering=$false
    $script:markOrder=@()
    $script:updatingChecks=$false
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
        $script:markOrder=@()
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
        if ($null -eq $x.Ms) { if ($x.Reason) { return [string]$x.Reason }; return 'Falhou' }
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
        if ($script:sortColumn -in @(0,3,5)) { Sort-Grid }
    }
    function Drain-Progress {
        if (!$script:req) { return }
        $sample=$null; $changed=$false
        while ($script:req.Progress.TryDequeue([ref]$sample)) {
            $script:seen[$sample.IP]=@{Done=$true; Ms=$sample.Ms; Reason=$sample.Reason}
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
        if (($action -in @('Start','Probe','Test') -or ($target -ge 0 -and !$script:blind)) -or ($action -eq 'Fast' -and !$dhcpBox.Checked)) {
            $measuring=if ($target -ge 0) { @($script:catalog[$target]) } else { @($script:catalog) }
            foreach ($entry in $measuring) {
                foreach ($ip in $entry.IPs) { $script:seen[$ip]=@{Done=$false; Ms=$null} }
            }
            $script:rankNumber=@{}; Paint-List
        }
        $script:req = [pscustomobject]@{
            Action=$action; Adapter=$script:guid; Ranking=$previous; Catalog=@($script:catalog); Target=$target; UseDhcp=$dhcpBox.Checked; Timeout=[int]$timeoutBox.Value; Blind=$script:blind
            Progress=[Collections.Concurrent.ConcurrentQueue[object]]::new()
            Cancel=[Threading.ManualResetEventSlim]::new($false)
        }
        if ($action -eq 'Restore') { $script:restoreFailed=$false; $status.Text = 'Restaurando o DNS original…' }
        elseif ($action -eq 'Fast' -and $dhcpBox.Checked) { $status.Text = 'Aplicando o mais rápido do último teste…' }
        elseif ($action -eq 'Network') { $status.Text = 'Voltando ao DNS automático da rede…' }
        elseif ($action -eq 'Probe') { $status.Text = 'DNS automático ativo. Medindo os serviços…' }
        elseif ($target -ge 0 -and $script:blind) { $status.Text="Aplicando sem testar: $($script:catalog[$target].Name)…" }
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
    $timeoutBox.Add_ValueChanged({ Save-Prefs })
    $dhcpBox.Add_CheckedChanged({ Save-Prefs; if ($script:running) { $manualHint.Text='A opção de DNS do Windows vale na próxima troca.' } })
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
        if ($script:reordering) { return }
        if ($script:running) { $manualHint.Text='As novas marcações valem no próximo Iniciar.' }
        else { $manualHint.Text='Marque quantos serviços quiser. Sem marcas: trabalha com a aba ativa.' }
    })
    $grid.Add_SelectedIndexChanged({ if (!$script:reordering) { Update-Buttons } })
    $addButton.Add_Click({ Add-Service })
    $removeButton.Add_Click({ Remove-Service })
    $newGroupButton.Add_Click({ Edit-Group -New })
    $editGroupButton.Add_Click({ Edit-Group })
    $importButton.Add_Click({ Import-Group })
    $exportButton.Add_Click({ Export-Group })
    $groupTabs.Add_SelectedIndexChanged({
        if (!$script:changingGroups -and !$script:running -and !$script:worker) { Open-Group $groupTabs.SelectedIndex }
    })
    Refresh-Groups 0
    function Start-Selected([switch]$Blind) {
        if ($script:running -or $script:worker -or $adapterBox.SelectedIndex -lt 0 -or !$script:catalog.Count) { return }
        $script:blind=[bool]$Blind
        $script:manual=@($grid.CheckedItems | ForEach-Object { [int]$_.Tag } | Sort-Object)
        $script:manualPos=0
        $script:guid=[guid]$script:adapters[$adapterBox.SelectedIndex].InterfaceGuid
        if (!$script:isAdmin) {
            try {
                New-Item -ItemType Directory -Path $stateDir -Force|Out-Null
                $token=[guid]::NewGuid().ToString('N')
                $requestPath=Join-Path $stateDir ("request-"+$token+".json")
                [pscustomobject]@{
                    Sid=$identity.User.Value; Group=$script:groups[$script:currentGroup].Id
                    Adapter=$script:guid.ToString(); Checked=@($script:manual); Blind=[bool]$Blind
                    Timeout=[int]$timeoutBox.Value; Minutes=[int]$minutes.Value; Dhcp=$dhcpBox.Checked
                }|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $requestPath -Encoding UTF8
                Invoke-Elevated ("--rotacao-admin-ticket {0}" -f $token)
                if (!$script:allowClose) { Remove-Item -LiteralPath $requestPath -ErrorAction SilentlyContinue }
            } catch { $status.Text="Não foi possível iniciar: $_" }
            return
        }
        if ($Blind -and !$script:manual.Count) {
            $script:manual=@(0..($script:catalog.Count-1))
        }
        $script:running=$true
        $script:rank=@(); $script:phase='Off'; $script:phaseClock.Reset(); Show-Rank @()
        if ($script:manual.Count) { Begin-Dns ManualStart } else { Begin-Dns Start }
    }
    function Stop-Selected {
        if (!$script:isAdmin -and !$script:worker -and (Test-Path -LiteralPath $stateFile)) {
            Invoke-Elevated ("--rotacao-admin-restore {0}" -f $identity.User.Value); return
        }
        Request-Stop
    }
    $startButton.Add_Click({ Start-Selected })
    $blindButton.Add_Click({ Start-Selected -Blind })
    function Advance-Phase {
        if ($script:phase -eq 'Fast') {
            if ($dhcpBox.Checked) { Begin-Dns Network } else { Begin-Dns Fast }
        } elseif ($script:phase -eq 'Network') {
            if ($script:manual.Count -gt 0) { Begin-Dns ManualSwitch } else { Begin-Dns Fast }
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
                    if ($x.Phase -in @('Manual','ManualRetry') -and $script:manual.Count) { $script:manualPos=($script:manualPos+1)%$script:manual.Count }
                    $script:phaseClock.Restart()
                    $prefetch=$x.Phase -eq 'Network' -and !$script:manual.Count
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
        if ($script:launchLine -match '\s--rotacao-admin-ticket ([0-9a-fA-F]{32})\s*$') {
            $requestPath=Join-Path $stateDir ("request-"+$Matches[1]+".json")
            try {
                $requestFile=Get-Item -LiteralPath $requestPath
                if (([datetime]::UtcNow-$requestFile.LastWriteTimeUtc).TotalMinutes -gt 10) { throw 'A solicitação expirou.' }
                if ($requestFile.Length -gt 256KB) { throw 'Solicitação de início acima do limite.' }
                $ticket=Get-Content -LiteralPath $requestPath -Raw|ConvertFrom-Json
                if ($ticket.Sid -ne $identity.User.Value) { throw 'Use a mesma conta do Windows para acessar seus dados.' }
                Remove-Item -LiteralPath $requestPath
                $indices=@(for($i=0;$i -lt $script:groups.Count;$i++) { if ($script:groups[$i].Id -eq $ticket.Group) { $i } })
                if ($indices.Count -ne 1) { throw 'A aba solicitada não foi encontrada.' }
                $groupTabs.SelectedIndex=$indices[0]
                $ids=@($ticket.Checked|ForEach-Object { [int]$_ }|Sort-Object -Unique)
                foreach ($id in $ids) { if ($id -lt 0 -or $id -ge $grid.Items.Count) { throw 'A seleção não está mais na lista.' } }
                foreach ($row in $grid.Items) { $row.Checked=[int]$row.Tag -in $ids }
                $wanted=[guid]$ticket.Adapter
                $mins=[int]$ticket.Minutes
                $timeout=[int]$ticket.Timeout
                for ($i=0; $i -lt $script:adapters.Count; $i++) {
                    if ([guid]$script:adapters[$i].InterfaceGuid -eq $wanted) {
                        $adapterBox.SelectedIndex=$i
                        $minutes.Value=[Math]::Max(1,[Math]::Min(120,$mins))
                        $timeoutBox.Value=[Math]::Max(1,[Math]::Min(60,$timeout))
                        $dhcpBox.Checked=[bool]$ticket.Dhcp
                        Start-Selected -Blind:([bool]$ticket.Blind)
                        return
                    }
                }
                throw 'O adaptador solicitado não está mais conectado.'
            } catch { $status.Text="Não foi possível iniciar: $_" }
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
    if ($script:brandIconStream) { $script:brandIconStream.Dispose() }
    if ($script:timer) { $script:timer.Stop(); $script:timer.Dispose() }
    if ($script:held) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
