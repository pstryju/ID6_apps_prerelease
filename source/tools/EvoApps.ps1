# Shared native Evo app inventory for building, installing and restoring.
$script:EvoApps = [ordered]@{
    BoostDeck     = @{ package='dashboard.zip'; images=$true; workers=@('boostdeck-collector-qnx'); gateway=$false }
    ShiftDeck     = @{ package='dashboard.zip'; images=$true; workers=@(); gateway=$false }
    EngineCodes   = @{ package='dashboard.zip'; images=$true; workers=@('engine-codes-qnx'); gateway=$true }
    HudTest       = @{ package='hud-gauges.zip'; images=$false; workers=@('hud-display-qnx'); gateway=$false }
    XDriveControl = @{ package='xdrive.zip'; images=$false; workers=@('xdrive-control-qnx'); gateway=$true }
    LaunchDeck    = @{ package='launchdeck.zip'; images=$true; workers=@('shift-deck-qnx'); gateway=$true }
    RoadJet       = @{ package='road-jet.zip'; images=$true; workers=@('road-jet-qnx'); gateway=$true }
    BEAMer        = @{ package='beamer.zip'; images=$true; workers=@('beamer-qnx'); gateway=$true }
    WarmDeck      = @{ package='warmdeck.zip'; images=$true; workers=@('warmdeck-collector-qnx'); gateway=$true }
    HybridDeck    = @{ package='hybriddeck.zip'; images=$true; workers=@('hybriddeck-collector-qnx'); gateway=$true }
    MhdMaps       = @{ package='dashboard.zip'; images=$true; workers=@('mhd-maps-qnx','exhaust-flap-worker-qnx'); gateway=$true }
    ExhaustFlap   = @{ package=''; images=$false; workers=@('exhaust-flap-worker-qnx'); gateway=$true }
    Bootmod3Suite = @{ package='bootmod3.zip'; images=$true; workers=@('bootmod3-qnx'); gateway=$true }
    MgFlasher     = @{ package='mgflasher.zip'; images=$true; workers=@('mgflasher-qnx'); gateway=$true }
}

# Discover newly packaged native menus. Existing entries above retain local
# CDS/HUD worker overrides. External service bundles are not standalone menus.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$evoRepo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$dependencyPath=Join-Path $PSScriptRoot 'evo-app-dependencies.json'
$externalApps=@()
if(Test-Path -LiteralPath $dependencyPath){
    $deps=[IO.File]::ReadAllText($dependencyPath)|ConvertFrom-Json
    $externalApps=@($deps.apps.PSObject.Properties | Where-Object {@($_.Value.external).Count} | ForEach-Object {$_.Name})
}
foreach($manifest in Get-ChildItem (Join-Path $evoRepo 'source/native/manifests') -Filter '*.manifest' | Sort-Object BaseName){
    $app=$manifest.BaseName
    if($script:EvoApps.Contains($app) -or $app -in $externalApps -or $app -notmatch '^[A-Za-z][A-Za-z0-9_]*$'){continue}
    foreach($package in Get-ChildItem (Join-Path $evoRepo 'packages') -Filter '*.zip' | Sort-Object Name){
        $zip=[IO.Compression.ZipFile]::OpenRead($package.FullName)
        try{
            if(-not $zip.GetEntry("$app/$app.manifest") -or -not $zip.GetEntry("$app/$app.xml") -or -not $zip.GetEntry("$app/lib$app.so")){continue}
            $files=@($zip.Entries | Where-Object {$_.FullName.StartsWith("$app/") -and $_.Name -and $_.FullName -eq "$app/$($_.Name)"} | ForEach-Object {$_.Name})
            if(@($files | Where-Object {$_ -notmatch '^[A-Za-z0-9_.-]+$' -or $_ -in @('.','..')}).Count){throw "Unsafe package: $app"}
            $workers=@($files | Where-Object {$_ -like '*-qnx'})
            $standard=@("$app.manifest","$app.xml","lib$app.so","${app}_ALL_Images.zip")+$workers
            $extra=@($files | Where-Object {$_ -notin $standard})
            if($app -eq 'DeckAppearance'){$extra+='LICENSE.txt'}
            $script:EvoApps[$app]=@{package=$package.Name;images=("${app}_ALL_Images.zip" -in $files);workers=$workers;gateway=($workers.Count -gt 0 -and $app -ne 'DeckAppearance');extra=$extra}
            break
        }finally{$zip.Dispose()}
    }
}

function Resolve-EvoApps([string[]]$Selection) {
    $names=@($Selection | ForEach-Object {$_ -split ','} | ForEach-Object {$_.Trim()} | Select-Object -Unique)
    if(-not $names.Count -or '' -in $names){throw 'Select an app with -Apps Name, or use -Apps All.'}
    if('Scp' -in $names){
        if($names.Count -ne 1){throw 'Install the system Scp component separately: -Apps Scp.'}
        return 'Scp'
    }
    foreach($name in $names){
        if($name -ne 'All' -and -not $script:EvoApps.Contains($name)){
            throw "Unknown app '$name'. Choose All or: $($script:EvoApps.Keys -join ', ')."
        }
    }
    if('All' -in $names){return @($script:EvoApps.Keys)}
    # Canonical names become filesystem paths on a case-sensitive target.
    return @(foreach($selected in $names){$script:EvoApps.Keys | Where-Object {$_ -ieq $selected}})
}

function Get-EvoAppFiles([string]$Name,[string]$HudVariant='Legacy') {
    if(-not $script:EvoApps.Contains($Name)){throw "Unknown app: $Name"}
    $definition=$script:EvoApps[$Name]
    $files=@("$Name.manifest","$Name.xml","lib$Name.so")
    if($definition.images){$files+="${Name}_ALL_Images.zip"}
    if($Name -eq 'BoostDeck'){$files+='BoostDeck_ALL_Texts.zip'}
    if($Name -eq 'HudTest' -and $HudVariant -ne 'Legacy'){$files+='hud-shape-qnx'}
    else{$files+=@($definition.workers)}
    if($definition.ContainsKey('extra')){$files+=@($definition.extra)}
    if($Name -in @('HudTest','XDriveControl','Bootmod3Suite')){$files+='LICENSE.txt'}
    if($Name -eq 'HudTest'){$files+='NOTICE.txt'}
    return $files
}

function Assert-EvoReceiptApps([object[]]$Items) {
    if(-not $Items.Count -or $Items.Count -gt ($script:EvoApps.Count+2)){throw 'Invalid receipt app count.'}
    $names=@{}
    foreach($item in $Items){
        # Historical test deployments must remain removable too.
        if(($item.name -notin @('AbiSmoke','CdsProbe') -and -not $script:EvoApps.Contains($item.name)) -or $names.ContainsKey($item.name)){throw 'Invalid app in receipt.'}
        $names[$item.name]=$true
        if($item.hadOriginal -isnot [bool] -or -not @($item.files).Count){throw 'Invalid original-app record.'}
        foreach($file in $item.files){
            if($file.name -notmatch '^[A-Za-z0-9_.-]+$' -or $file.name -in @('.','..') -or $file.sha256 -notmatch '^[a-f0-9]{64}$'){throw 'Invalid file in receipt.'}
        }
    }
}
