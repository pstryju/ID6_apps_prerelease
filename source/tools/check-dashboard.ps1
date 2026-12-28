param(
    [string]$EvoDirectory = 'C:\Users\pawel\evo',
    [string]$ReadElf = 'C:\Users\pawel\Developer\qnx650-docker\.local-qnx\research\ntoarmv7-readelf.exe'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/EvoApps.ps1"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$output = Join-Path $root 'source/native/out/dashboard'
$stage = Join-Path $output 'candidate'
function Read-Table([string]$path) {
    $lines = @(& $ReadElf -s -D -W $path)
    if ($LASTEXITCODE -ne 0) { throw "Cannot inspect $path" }
    return $lines
}
$exports = @{}
$frameworks = foreach ($name in @('libAppFramework.A.so','libCoreFramework.A.so')) {
    $path = Join-Path $EvoDirectory "opt/hmi/ID5/lib/$name"
    foreach ($line in (Read-Table $path)) {
        if ($line -match '\s(?:GLOBAL|WEAK)\s+DEFAULT\s+(?!UND)\S+\s+(\S+)') { $exports[$matches[1]] = $true }
    }
    @{ name=$name; sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLower() }
}
$failures = [Collections.Generic.List[string]]::new()
$appearanceFolder=Join-Path $stage 'DeckAppearance'
if(Test-Path -LiteralPath $appearanceFolder){
    [xml]$appearanceXml=[IO.File]::ReadAllText((Join-Path $appearanceFolder 'DeckAppearance.xml'))
    $paletteButtons=@($appearanceXml.SelectNodes('//hmiState[@id="101" or @id="102"]//button[@imageModel]'))
    if($paletteButtons.Count -ne 40){$failures.Add('Appearance: expected 40 palette buttons with image models')}
    foreach($button in $paletteButtons){
        if(-not $appearanceXml.SelectSingleNode("//imageIdModel[@id='$($button.imageModel)']")){
            $failures.Add("Appearance: unresolved palette model $($button.imageModel)")
        }
    }
}
$connectors=@{}
foreach($app in $script:EvoApps.Keys){
    $folder=Join-Path $stage $app
    foreach($name in @(Get-EvoAppFiles $app)){
        if(-not (Test-Path -LiteralPath (Join-Path $folder $name) -PathType Leaf)){$failures.Add("${app}: missing $name")}
    }
    [xml]$manifest=[IO.File]::ReadAllText((Join-Path $folder "$app.manifest"))
    $id=[string]$manifest.plugin.config.dependencies.pluginAppConnector.id
    if($connectors.ContainsKey($id)){$failures.Add("Duplicate connector $id in $app and $($connectors[$id])")}
    $connectors[$id]=$app
}
$dsiPath=Join-Path $EvoDirectory 'opt/sys/lib/libsys_dsi_base.cpp-ne.so.4'
$dsiTable=Read-Table $dsiPath
foreach($symbol in @('DSIInit','DSIClientInit','DSIClientRun','DSIClientStop','DSIClientFree',
    'DSIClientSendRegister','DSIClientSetNotification','DSIClientSendRequest','DSICreateId',
    'DSIOpen','DSIClose','DSIWrite','DSIRead','DSIWriteString2')) {
    if(-not @($dsiTable | Where-Object {$_ -match ('\s(?:GLOBAL|WEAK)\s+DEFAULT\s+(?!UND)\S+\s'+$symbol+'$')}).Count){$failures.Add("DSI: missing $symbol")}
}
# The upstream collector contains both transports. The local launcher selects
# --transport most; runtime transport isolation is covered by host tests.
$libraries = foreach ($file in Get-ChildItem -LiteralPath $stage -Filter '*.so' -File -Recurse) {
    $imports = @(foreach ($line in (Read-Table $file.FullName)) {
        if ($line -match '\sUND\s+(\S*bmw\S*)') { $matches[1] }
    }) | Sort-Object -Unique
    $missing = @($imports | Where-Object { -not $exports.ContainsKey($_) })
    if (-not @($imports).Count) { $failures.Add("$($file.Name): no BMW imports found; inspection is incomplete") }
    foreach ($name in $missing) { $failures.Add("$($file.Name): missing BMW symbol $name") }
    if($file.Name -eq 'libShiftDeck.so') {
        $networkImports=@((Read-Table $file.FullName) | Where-Object {$_ -match '\sUND\s+(socket|connect|recv|recvfrom|posix_spawn|fork|spawn.*)$'})
        if($networkImports.Count){$failures.Add("$($file.Name): diagnostic/network imports in CDS gauge")}
    }
    $needed = @(& $ReadElf -d $file.FullName | ForEach-Object {
        if ($_ -match 'NEEDED.*\[(.+)\]') { $matches[1] }
    })
    @{ name=$file.Name; bmw_import_count=@($imports).Count; missing_bmw_imports=$missing; needed=$needed }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$textArchive=[IO.Compression.ZipFile]::OpenRead((Join-Path $stage 'BoostDeck/BoostDeck_ALL_Texts.zip'))
try{
    [xml]$textLayout=[IO.File]::ReadAllText((Join-Path $stage 'BoostDeck/BoostDeck.xml'))
    foreach($language in @('en-UK','en-US','pl')){
        $entry=$textArchive.GetEntry("$language.txt")
        if(-not $entry){$failures.Add("BoostDeck: missing $language texts");continue}
        $reader=[IO.StreamReader]::new($entry.Open(),[Text.Encoding]::UTF8)
        try{$body=$reader.ReadToEnd()}finally{$reader.Dispose()}
        foreach($model in $textLayout.SelectNodes('//textIdModel')){
            if($body -notmatch "(?m)^$($model.textId)="){$failures.Add("BoostDeck: missing $language text $($model.textId)")}
        }
    }
}finally{$textArchive.Dispose()}
$resources = foreach ($folder in Get-ChildItem -LiteralPath $stage -Directory) {
    [xml]$xml = [IO.File]::ReadAllText((Join-Path $folder.FullName ($folder.Name+'.xml')))
    $models = @($xml.SelectNodes('//imageIdModel'))
    $zipPath = Join-Path $folder.FullName ($folder.Name+'_ALL_Images.zip')
    if ($models.Count) {
        $zip = [IO.Compression.ZipFile]::OpenRead($zipPath)
        try {
            $names = @($zip.Entries | ForEach-Object { $_.Name })
            foreach ($model in $models) {
                if (($model.imageId+'.png') -notin $names) { $failures.Add("$($folder.Name): missing initial image $($model.imageId)") }
            }
        } finally { $zip.Dispose() }
    }
    @{ app=$folder.Name; initial_image_models=$models.Count }
}
[xml]$codes = [IO.File]::ReadAllText((Join-Path $stage 'EngineCodes/EngineCodes.xml'))
[xml]$boostLayout=[IO.File]::ReadAllText((Join-Path $stage 'BoostDeck/BoostDeck.xml'))
if(-not $boostLayout.SelectSingleNode('//hmiState[@id="500"]')){$failures.Add('BoostDeck: gauge configuration menu missing')}
for($i=0;$i -lt 9;$i++){
    foreach($model in @((300+$i),(320+$i),(340+$i),(370+$i))){
        if(-not $boostLayout.SelectSingleNode("//models/*[@id='$model']")){$failures.Add("BoostDeck: missing configurable model $model")}
    }
    $action=510+$i
    if(-not $boostLayout.SelectSingleNode("//hmiState[@id='500']//button[@action='$action']")){$failures.Add("BoostDeck: missing gauge picker entry $action")}
    if($boostLayout.SelectSingleNode("//hmiState[@id='$action']")){$failures.Add("BoostDeck: obsolete full-screen gauge editor $action")}
}
if(-not $boostLayout.SelectSingleNode('//popupEvent[@id="551" and @target="550"]') -or
   -not $boostLayout.SelectSingleNode('//popupHmiState[@id="550"]//radiobutton[@action="600"]')){$failures.Add('BoostDeck: shared popup gauge picker missing')}
foreach($app in @('BoostDeck','ShiftDeck')) {
    [xml]$description=[IO.File]::ReadAllText((Join-Path $stage "$app/$app.xml"))
    if($description.SelectNodes('//button[@id="410" or @id="411"]').Count){$failures.Add("${app}: manual unit options remain")}
    if($app -eq 'BoostDeck' -and $description.SelectNodes('//hmiState[@id="521" or @id="522" or @id="523"]').Count){$failures.Add('BoostDeck: upstream manual unit pages remain')}
    $workers=@(Get-ChildItem -LiteralPath (Join-Path $stage $app) -Filter '*-qnx' -File)
    if($app -eq 'ShiftDeck' -and $workers.Count){$failures.Add('ShiftDeck: obsolete worker remains')}
    if($app -eq 'BoostDeck' -and ($workers.Count -ne 1 -or $workers[0].Name -ne 'boostdeck-collector-qnx')){$failures.Add('BoostDeck: upstream collector missing or obsolete worker remains')}
}
[xml]$shiftLayout=[IO.File]::ReadAllText((Join-Path $stage 'ShiftDeck/ShiftDeck.xml'))
if($shiftLayout.SelectSingleNode('//hmiState[@id="102"]') -or $shiftLayout.SelectSingleNode('//optionComponents/button[@action="48"]')){$failures.Add('ShiftDeck: manual speed page remains despite CDS units')}
$shiftImages=[IO.Compression.ZipFile]::OpenRead((Join-Path $stage 'ShiftDeck/ShiftDeck_ALL_Images.zip'))
try{
    for($i=0;$i -le 20;$i++){
        foreach($base in @(57000,57030)){
            if(-not $shiftImages.GetEntry("$($base+$i).png")){$failures.Add("ShiftDeck: missing runtime target image $($base+$i)")}
        }
        if(-not $shiftLayout.SelectSingleNode("//raAction[@id='$($i+400)']") -or -not $shiftLayout.SelectSingleNode("//button[@action='$($i+400)']")){$failures.Add("ShiftDeck: missing RPM target action $($i+400)")}
    }
}finally{$shiftImages.Dispose()}
if($boostLayout.SelectSingleNode('//button[@id="1880"]')){$failures.Add('BoostDeck: unsupported DCT option exposed in custom MOST build')}
[xml]$hud=[IO.File]::ReadAllText((Join-Path $stage 'HudTest/HudTest.xml'))
if(-not $hud.SelectSingleNode('//checkbox[@model="51" and @action="21"]')){$failures.Add('HudTest: off/on checkbox missing')}
[xml]$xdrive=[IO.File]::ReadAllText((Join-Path $stage 'XDriveControl/XDriveControl.xml'))
if(-not $xdrive.SelectSingleNode('//hmiState[@id="101"]//button[@action="22"]') -or
   -not $xdrive.SelectSingleNode('//hmiState[@id="102"]//button[@action="23"]')){$failures.Add('XDriveControl: confirmation screens missing')}
if(Test-Path -LiteralPath (Join-Path $stage 'HudTest/hud-boost-most-qnx')){$failures.Add('HudTest: obsolete boost worker remains')}
foreach($pair in @(@('HudTest','hud-display-qnx'),@('XDriveControl','xdrive-control-qnx'),@('LaunchDeck','shift-deck-qnx'),@('RoadJet','road-jet-qnx'),@('BEAMer','beamer-qnx'))){
    if(-not (Test-Path -LiteralPath (Join-Path $stage "$($pair[0])/$($pair[1])"))){$failures.Add("Missing optional worker: $($pair[1])")}
}
if (-not $codes.SelectSingleNode('//hmiState[@id="102"]//button[@action="27"]') -or
    -not $codes.SelectSingleNode('//button[@id="313"]')) { $failures.Add('EngineCodes: clear confirmation or menu missing') }
$report = [ordered]@{
    firmware=([IO.File]::ReadAllText((Join-Path $EvoDirectory 'opt/sys/etc/nbt_version.txt'))).Trim()
    frameworks=@($frameworks); libraries=@($libraries); resources=@($resources)
    dsi_library_sha256=(Get-FileHash -LiteralPath $dsiPath -Algorithm SHA256).Hash.ToLower()
    failures=@($failures.ToArray()); static_checks_passed=($failures.Count -eq 0)
    runtime_verified=$false; target_tested=$false
    limitations=@('System libraries from /lib, /usr/lib and /boot/lib are missing from the supplied copy.',
        'Symbol presence does not prove object layouts or runtime behavior.',
        'Resource check covers initial image models; runtime-selected image ranges require target checks.',
        'Live read-only LayerManager query confirmed 1280x480; UI behavior still needs target tests.',
        'BoostDeck B58 diagnostic scaling has not been validated on N20B20.')
}
$report | ConvertTo-Json -Depth 8 | Set-Content -Encoding UTF8 (Join-Path $output 'static-checks.json')
if ($failures.Count) { throw ($failures -join "`n") }
Write-Host 'BMW imports, initial image resources and clear confirmation verified. Runtime and target checks remain open.'
