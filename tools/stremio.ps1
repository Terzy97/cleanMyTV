# Stremio on the TV: install the right APK, open add-on install links, pin it to the dock.
# The PowerShell twin of tools/stremio.sh; the explanations, the add-on list and the caveats live
# in docs/STREMIO.md. Nothing here touches a TV without TV_HOST set, and nothing is uninstalled.
#
# Usage:  $env:TV_HOST = "192.168.1.50"; tools\stremio.ps1 <command> [argument]
#
# Commands:
#   status                  is Stremio installed, and at which version
#   install                 download the Android TV APK for the TV's ABI and install it
#   launch                  open Stremio on the TV
#   addons --list           the known add-on install links
#   addons <name or url>    open one add-on install link on the TV
#   dock [<pkg[,pkg...]>]   pin Stremio (plus others) to the launcher dock via a pushed theme
param()
$ErrorActionPreference = "Stop"
$PKG = "com.stremio.one"
$DownloadsPage = "https://www.stremio.com/downloads"
$Cmd = $args[0]
if (-not $Cmd -or $Cmd -in @("-h", "--help")) {
    Select-String -Path "$PSScriptRoot\stremio.sh" -Pattern '^#' | ForEach-Object {
        $_.Line -replace '^# ?', ''
    } | Where-Object { $_ -ne "" } | Select-Object -Skip 0 | ForEach-Object { $_ }
    if (-not $Cmd) { exit 2 } else { exit 0 }
}
if ($args.Count -gt 2) {
    Write-Error "stremio.ps1 takes one command and one argument. Nothing was sent to the TV."; exit 2
}
if ($args[0] -notin @("status", "install", "launch", "addons", "dock")) {
    Write-Error "Commande inconnue: $args[0]"; exit 2
}
if (-not $env:TV_HOST) {
    Write-Error "Set TV_HOST to the TV's address:  `$env:TV_HOST='192.168.1.50'; tools\stremio.ps1 $Cmd"; exit 2
}
$Py = Join-Path $PSScriptRoot "venv\Scripts\python.exe"
if (-not (Test-Path $Py)) { $Py = Join-Path $PSScriptRoot "venv\bin\python" }
if (-not (Test-Path $Py)) {
    Write-Error "run: python3 -m venv tools/venv && tools/venv/bin/pip install -r tools/requirements.txt"; exit 1
}
function Invoke-Tv([string]$TvCommand) {
    & $Py -I (Join-Path $PSScriptRoot "tv.py") $TvCommand 2>$null
}
function Installed {
    Invoke-Tv "pm path $PKG" *>$null
    return ($LASTEXITCODE -eq 0)
}
function PkgVersion {
    $line = (Invoke-Tv "dumpsys package $PKG | grep versionName") -join ""
    if ($line -match "versionName\s*=\s*([0-9][0-9a-zA-Z.+-]*)") { return $Matches[1] }
    return ""
}
switch ($Cmd) {
    "status" {
        if (Installed) {
            $v = PkgVersion
            if ($v) { Write-Host "Stremio ($PKG) est installee, version $v." }
            else { Write-Host "Stremio ($PKG) est installee (version inconnue)." }
        } else {
            Write-Host "Stremio ($PKG) n'est pas installee sur la TV. Installe-la avec: tools\stremio.ps1 install"
            exit 1
        }
    }
    "install" {
        $abi = ((Invoke-Tv "getprop ro.product.cpu.abi") -join "").Trim()
        if (-not $abi) { Write-Error "Impossible de lire ro.product.cpu.abi."; exit 1 }
        Write-Host "  ABI: $abi"
        $suffix = @{ "arm64-v8a" = "arm64-v8a"; "armeabi-v7a" = "armeabi-v7a"; "armeabi" = "armeabi-v7a";
                     "x86_64" = "x86_64"; "x86" = "x86" }[$abi]
        if (-not $suffix) { Write-Error "ABI '$abi' inattendue."; exit 1 }
        Write-Host "Cherche la derniere version Android TV ($suffix)..."
        $url = $null
        try {
            $page = (Invoke-WebRequest -UseBasicParsing -Uri $DownloadsPage -TimeoutSec 30).Content
            $urls = [regex]::Matches($page, "https://dl\.strem\.io/android/[^\x22'<> ]+[.-]$suffix\.apk") |
                ForEach-Object { $_.Value } | Sort-Object -Unique
            $url = $urls | Where-Object { $_ -notmatch '-rc\.' } | Select-Object -First 1
            if (-not $url) { $url = $urls | Select-Object -First 1 }
        } catch { }
        if (-not $url) {
            Write-Host "Telechargements introuvables sur $DownloadsPage. Telecharge a la main la variante $suffix,"
            Write-Host "puis: & `"$Py`" -I tools\b64push.py stremio.apk /data/local/tmp/stremio.apk"
            exit 1
        }
        Write-Host "  APK: $url"
        $local = Join-Path ([System.IO.Path]::GetTempPath()) "stremio-$([guid]::NewGuid()).apk"
        Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $local -TimeoutSec 600
        Write-Host "  sha256: $((Get-FileHash -Algorithm SHA256 $local).Hash.ToLower())"
        Write-Host "Envoie l'APK sur la TV (b64push, comptez une minute)..."
        & $Py -I (Join-Path $PSScriptRoot "b64push.py") $local "/data/local/tmp/stremio.apk"
        if ($LASTEXITCODE -ne 0) { exit 1 }
        Write-Host "Installe..."
        Invoke-Tv "pm install -r /data/local/tmp/stremio.apk"
        Invoke-Tv "rm -f /data/local/tmp/stremio.apk" | Out-Null
        if (Installed -and (PkgVersion)) {
            Write-Host "Stremio est installee. Suivant: tools\stremio.ps1 addons --list ; tools\stremio.ps1 dock"
        } else {
            Write-Error "L'installation n'a pas pris. Verifie l'ecran de la TV, puis tools\stremio.ps1 status."
            exit 1
        }
    }
    "launch" {
        if (-not (Installed)) { Write-Error "Stremio n'est pas installee. Lancez d'abord tools\stremio.ps1 install"; exit 1 }
        $comp = ((Invoke-Tv "cmd package resolve-activity --brief -c android.intent.category.LEANBACK_LAUNCHER $PKG") -join "") -split "`n" |
            Where-Object { $_ -match "^[A-Za-z0-9._]+/[A-Za-z0-9.$_]+" } | Select-Object -Last 1
        if ($comp) { Invoke-Tv "am start -n $($comp.Trim())" | Out-Null }
        else { Invoke-Tv "monkey -p $PKG -c android.intent.category.LEANBACK_LAUNCHER 1" | Out-Null }
        Write-Host "Stremio s'ouvre sur la TV."
    }
    "addons" {
        $arg = $args[1]
        if (-not $arg -or $arg -eq "--list") {
            Write-Host "Add-ons connus (tools\stremio.ps1 addons <nom>):"
            foreach ($kv in @{ torrentio = "https://torrentio.strem.fun/manifest.json";
                               cinemeta = "https://v3-cinemeta.strem.fun/manifest.json";
                               opensubtitles = "https://opensubtitles-v3.strem.fun/manifest.json";
                               trakt = "https://trakt.strem.fun/manifest.json";
                               watchhub = "https://watchhub.strem.fun/manifest.json" }.GetEnumerator()) {
                Write-Host ("  {0,-14} {1}" -f $kv.Key, $kv.Value)
            }
            if (-not $arg) { exit 2 } else { exit 0 }
        }
        if (-not (Installed)) {
            Write-Error "Stremio n'est pas installee sur la TV (tools\stremio.ps1 install d'abord)."
            exit 1
        }
        if ($arg -match "^https?://") { $url = $arg }
        elseif ($arg -eq "torrentio") { $url = "https://torrentio.strem.fun/manifest.json" }
        elseif ($arg -eq "cinemeta") { $url = "https://v3-cinemeta.strem.fun/manifest.json" }
        elseif ($arg -eq "opensubtitles") { $url = "https://opensubtitles-v3.strem.fun/manifest.json" }
        elseif ($arg -eq "trakt") { $url = "https://trakt.strem.fun/manifest.json" }
        elseif ($arg -eq "watchhub") { $url = "https://watchhub.strem.fun/manifest.json" }
        else { Write-Error "Nom d'add-on inconnu: $arg. Les noms connus: tools\stremio.ps1 addons --list"; exit 2 }
        $deep = $url -replace "^https?:/", "stremio:/"
        Invoke-Tv "am start -a android.intent.action.VIEW -d `"$deep`"" | Out-Null
        Write-Host "Ouverture de l'installation de l'add-on sur la TV: $deep"
        Write-Host "Validez sur l'ecran (Ajouter). docs/STREMIO.md raconte la configuration Torrentio + Real-Debrid."
    }
    "dock" {
        $given = $args[1]
        $pkgs = @( $PKG )
        if ($given) { $pkgs += ($given -split "," | ForEach-Object { $_.Trim() }) }
        $seen = @(); $final = @()
        foreach ($p in $pkgs) {
            if ($p -notmatch "^[A-Za-z0-9._]+$") {
                Write-Error "Nom de package invalide: '$p'. Un seul par valeur: a-z, chiffres, tiret bas et point. Rien envoye a la TV."
                exit 2
            }
            if ($seen -notcontains $p) { $seen += $p; $final += $p }
        }
        $items = ($final | ForEach-Object { '    "' + $_ + '"' }) -join ",`n"
        $dir = Join-Path ([System.IO.Path]::GetTempPath()) ("stremio-dock-" + [guid]::NewGuid())
        New-Item -ItemType Directory -Path $dir | Out-Null
        @{ dock_apps = $final; fill_dock = $true } | ConvertTo-Json -Depth 4 |
            Set-Content -Encoding UTF8 -Path (Join-Path $dir "config.json")
        & (Join-Path $PSScriptRoot "theme.ps1") $dir
        if ($LASTEXITCODE -ne 0) { exit 1 }
        Write-Host ""
        Write-Host ("Dock de l'ecran d'accueil: " + ($final -join ", "))
        Write-Host "Retour au dock precedent: `$env:TV_HOST='...'; tools\theme.ps1 -Reset"
    }
}
