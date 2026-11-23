# Control de acceso en puestos Windows (SYSTEM: al iniciar sesión y cada minuto). Mismas reglas que acc_politica.py (gate, ts1, Linux).
# Lee el AD con la cuenta del equipo. Sin AD: última lectura (15 min); después, deniega.
$ErrorActionPreference = 'Stop'; $D = "$env:ProgramData\ACC"; $LOG = "$D\acceso.log"
function Log($m) { Add-Content $LOG "$(Get-Date -Format s) $m" }
function Buscar($f, $attrs, $base) { $s = New-Object DirectoryServices.DirectorySearcher; if ($base) { $s.SearchRoot = [adsi]"LDAP://$base" }; $s.Filter = $f; $s.PageSize = 200; $s.ClientTimeout = [timespan]'0:0:8'; foreach ($a in $attrs) { [void]$s.PropertiesToLoad.Add($a) }; $s.FindAll() }
function OU($dn) { @($dn -split ',' | Where-Object { $_ -like 'OU=*' } | ForEach-Object { $_.Substring(3).ToLower() }) }
function Datos($usuario) {
  $f = "$D\cache-$usuario.json"
  try {
    $base = ([adsi]'LDAP://RootDSE').defaultNamingContext[0]; $h = $null; $x = @()
    foreach ($o in (Buscar '(&(objectClass=group)(cn=acc-*))' @('cn','info') "OU=Politica-Acceso,$base")) { try { $j = $o.Properties['info'][0] | ConvertFrom-Json } catch { continue }; if ($o.Properties['cn'][0] -eq 'acc-horario') { $h = $j } elseif ($o.Properties['cn'][0] -like 'acc-exc-*') { $x += $j } }
    if (-not $h) { $h = '{"tz":-6,"horarios":{"funcionarios":{"dias":[1,2,3,4,5],"desde":"07:00","hasta":"19:00"},"rol-soporte":{"dias":[1,2,3,4,5],"desde":"07:00","hasta":"19:00"}}}' | ConvertFrom-Json }
    $u = @(Buscar "(&(objectCategory=person)(objectClass=user)(sAMAccountName=$usuario))" @('memberOf','distinguishedName'))[0]
    $c = @(Buscar "(&(objectCategory=computer)(sAMAccountName=$env:COMPUTERNAME`$))" @('distinguishedName'))[0]
    if (-not $u -or -not $c) { throw 'cuenta o equipo no encontrado' }
    $g = @($u.Properties['memberof'] | ForEach-Object { ($_ -split ',')[0].Substring(3).ToLower() }); $ou = OU $u.Properties['distinguishedname'][0]; $oc = OU $c.Properties['distinguishedname'][0]
    $r = @{ g = $g; sede = $(if ($ou.Count -ge 2 -and $ou[1] -eq 'funcionarios') { $ou[0] } else { '' }); puesto = $(if ($oc.Count -ge 2 -and $oc[1] -eq 'equipos') { $oc[0] } else { '' }); h = $h; x = $x; t = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() }
    $r | ConvertTo-Json -Depth 6 | Set-Content $f; return ($r | ConvertTo-Json -Depth 6 | ConvertFrom-Json)
  } catch { Log "AD: $($_.Exception.Message)"; if (Test-Path $f) { $r = Get-Content $f -Raw | ConvertFrom-Json; if (([DateTimeOffset]::UtcNow.ToUnixTimeSeconds() - $r.t) -lt 900) { return $r } }; return $null }
}
function Decidir($usuario, $d) {
  if (-not $d) { return 'no se pudo consultar el directorio' }
  $g = @($d.g); $adm = ($g -contains 'rol-admin') -or ($g -contains 'domain admins'); $ti = $g -contains 'rol-ti'; $so = $g -contains 'rol-soporte'; $p = $d.puesto
  if ($p -like 'sede-*') { if ($adm) { return 'los administradores no inician sesión en equipos de sede' }; if (-not ($ti -or $so -or (($g -contains 'funcionarios') -and $d.sede -eq $p))) { return "este equipo es solo para empleados de $p" } }
  elseif ($p -eq 'soporte') { if (-not ($so -or $ti)) { return 'este equipo es de Soporte' } }
  elseif ($p -eq 'administracion') { if (-not ($adm -or $ti)) { return 'este equipo es de Administración' } }
  elseif ($p) { return 'equipo con una unidad desconocida' }
  if ($adm -or $ti -or ($g -contains 'acceso-24h')) { return '' }
  $a = [DateTime]::UtcNow.AddHours($d.h.tz); $dia = [int]$a.DayOfWeek; if ($dia -eq 0) { $dia = 7 }; $hm = $a.ToString('HH:mm'); $mios = @()
  foreach ($k in $d.h.horarios.PSObject.Properties) { if ($g -contains $k.Name.ToLower()) { $v = $k.Value; $mios += "de $($v.desde) a $($v.hasta)"; if ((@($v.dias) -contains $dia) -and ($v.desde -le $hm) -and ($hm -lt $v.hasta)) { return '' } } }
  $n = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds(); foreach ($e in @($d.x)) { if ($e -and $e.desde -le $n -and $n -lt $e.hasta -and (($e.para -eq "usuario:$usuario") -or ($g | Where-Object { $e.para -eq "grupo:$_" }))) { return '' } }
  if ($mios) { return 'fuera de su horario (' + ($mios -join ' o ') + ')' }; 'la cuenta no tiene un rol asignado'
}
for ($i = 0; $i -lt 8; $i++) {
  foreach ($p in (Get-CimInstance Win32_Process -Filter "Name='explorer.exe'")) {
    $o = Invoke-CimMethod -InputObject $p -MethodName GetOwner; if ($o.Domain -ne 'ALCALDIA') { continue }   # las cuentas locales (acc-local) no pasan por la política
    $usu = $o.User.ToLower(); $m = Decidir $usu (Datos $usu)
    if ($m) { Log "DENEGADO $usu : $m"; & msg.exe $p.SessionId /time:20 "Acceso no permitido: $m. La sesión se cerrará en unos segundos." 2>$null; Start-Sleep 10; & logoff.exe $p.SessionId }
    elseif ($i -eq 0) { Log "permitido $usu" }
  }
  Start-Sleep 5
}
