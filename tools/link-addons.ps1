<#
.SYNOPSIS
  Enlaza las carpetas KovSuite_* del repositorio a la carpeta AddOns del juego.
  Así cualquier cambio en el repo se ve en el juego con /reload, sin copiar nada.
  Usa "junctions", que no requieren permisos de administrador.

.EXAMPLE
  .\tools\link-addons.ps1
  .\tools\link-addons.ps1 -AddOnsPath "D:\Otra\Ruta\_forever_\Interface\AddOns"
#>
param(
    [string]$AddOnsPath = "C:\Program Files (x86)\World of Warcraft\_forever_\Interface\AddOns"
)

$repoRoot = Split-Path -Parent $PSScriptRoot

if (-not (Test-Path $AddOnsPath)) {
    Write-Error "No existe la carpeta: $AddOnsPath"
    exit 1
}

Get-ChildItem -Path $repoRoot -Directory -Filter "KovSuite_*" | ForEach-Object {
    $target = Join-Path $AddOnsPath $_.Name
    if (Test-Path $target) {
        $item = Get-Item $target -Force
        if ($item.LinkType -eq "Junction") {
            Write-Host "Ya enlazado: $($_.Name)"
            return
        }
        Write-Warning "Existe una carpeta real '$($_.Name)' en AddOns; no se toca. Bórrala a mano si quieres enlazarla."
        return
    }
    New-Item -ItemType Junction -Path $target -Target $_.FullName | Out-Null
    Write-Host "Enlazado: $($_.Name)"
}
