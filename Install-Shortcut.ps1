<#
  Erstellt eine Desktop-Verknuepfung fuer GhostNotes inkl. Icon.
#>
$ErrorActionPreference = 'Stop'
$dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$scriptPath = Join-Path $dir 'GhostNotes.ps1'
$vbsPath = Join-Path $dir 'Start-GhostNotes.vbs'
$iconPath = Join-Path $dir 'GhostNotes.ico'

# Icon ueber GhostNotes.ps1 erzeugen
. $scriptPath -NoRun
Save-Icon $iconPath

$desktop = [Environment]::GetFolderPath('Desktop')
$shortcutPath = Join-Path $desktop 'GhostNotes.lnk'

$wsh = New-Object -ComObject WScript.Shell
$sc = $wsh.CreateShortcut($shortcutPath)
$sc.TargetPath = 'wscript.exe'
$sc.Arguments = "`"$vbsPath`""
$sc.WorkingDirectory = $dir
$sc.IconLocation = "$iconPath,0"
$sc.Description = 'GhostNotes - Transparente Notizen'
$sc.Save()

Write-Host "Desktop-Verknuepfung erstellt: $shortcutPath"
