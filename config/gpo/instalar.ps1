# Script de INICIO de equipo (GPO «ACC Control de acceso»): instala la tarea programada.
$D = "$env:ProgramData\ACC"; New-Item -ItemType Directory -Force $D | Out-Null; icacls $D /inheritance:r /grant '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
Copy-Item "$PSScriptRoot\acc-acceso.ps1" $D -Force
$a = New-ScheduledTaskAction -Execute powershell.exe -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File $D\acc-acceso.ps1"
$t = @((New-ScheduledTaskTrigger -AtLogOn), (New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes 1)))
Register-ScheduledTask -TaskName 'ACC Acceso' -Action $a -Trigger $t -User SYSTEM -RunLevel Highest -Force -Settings (New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)) | Out-Null
Set-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System' DontDisplayLastUserName 1
