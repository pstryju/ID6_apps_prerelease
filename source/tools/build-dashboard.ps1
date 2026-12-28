param(
    [string]$EvoDirectory = 'C:\Users\pawel\evo',
    [string]$QnxDirectory = 'C:\Users\pawel\Developer\qnx650-docker',
    [string]$Image = 'qnx650-sdk'
)
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/EvoApps.ps1"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$docker = Join-Path $env:LOCALAPPDATA 'Programs\DockerDesktop\resources\bin\docker.exe'
$license = Join-Path $QnxDirectory '.local-qnx\config\license\licenses'
foreach ($path in @($EvoDirectory, $license, $docker)) {
    if (-not (Test-Path -LiteralPath $path)) { throw "Missing: $path" }
}
# ARM GCC 4.4.2 is a 32-bit host program; compile on the container's own
# filesystem to avoid EOVERFLOW on Docker Desktop bind-mount inode numbers.
$command = 'set -eu; cp /tmp/qnx-license /etc/qnx/license/licenses; cp -r /work/source/native /tmp/native; mkdir /tmp/frameworks; cp /evo/opt/hmi/ID5/lib/libAppFramework.A.so /evo/opt/hmi/ID5/lib/libCoreFramework.A.so /tmp/frameworks/; cd /tmp/native; NBTEVO_FRAMEWORKS_DIR=/tmp/frameworks sh build-dashboard.sh; mkdir -p /work/source/native/out; cp -r out/dashboard /work/source/native/out/'
& $docker run --rm --network none --mount "type=bind,source=$root,target=/work" -w /work/source nbt-host-tests-full python3 tools/make_boostdeck_extended.py
if($LASTEXITCODE){throw 'BoostDeck resource generation failed.'}
& $docker run --rm --network none `
    --mount "type=bind,source=$root,target=/work" `
    --mount "type=bind,source=$EvoDirectory,target=/evo,readonly" `
    --mount "type=bind,source=$license,target=/tmp/qnx-license,readonly" `
    $Image sh -c $command
if ($LASTEXITCODE -ne 0) { throw "QNX build failed: $LASTEXITCODE" }
$native = Join-Path $root 'source/native'
$output = Join-Path $native 'out/dashboard'
$stage = Join-Path $output 'candidate'
if(-not (Test-Path -LiteralPath (Join-Path $native 'manifests/BoostDeck_ALL_Texts.zip'))){throw 'Generate BoostDeck language resources first: tools/boostdeck_i18n.py'}
# Retire only known generated test files. No recursion.
foreach($app in @('AbiSmoke','CdsProbe')) {
    foreach($relative in @("candidate/$app/$app.manifest","candidate/$app/$app.xml",
        "candidate/$app/lib$app.so","lib$app.so")) {
        $retired=Join-Path $output $relative
        if(Test-Path -LiteralPath $retired -PathType Leaf){Remove-Item -LiteralPath $retired}
    }
    $retiredFolder=Join-Path $stage $app
    if(Test-Path -LiteralPath $retiredFolder -PathType Container){
        if(@(Get-ChildItem -LiteralPath $retiredFolder -Force).Count){throw "Unexpected files in retired generated folder: $retiredFolder"}
        Remove-Item -LiteralPath $retiredFolder
    }
}
Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $root 'packages/dashboard.zip'))
try {
    foreach ($app in $script:EvoApps.Keys) {
        $folder = Join-Path $stage $app
        New-Item -ItemType Directory -Force $folder | Out-Null
        foreach ($extension in @('manifest', 'xml')) {
            $resource="manifests/$app.$extension"
            Copy-Item -LiteralPath (Join-Path $native $resource) -Destination (Join-Path $folder "$app.$extension")
        }
        $library = Join-Path $output "lib$app.so"
        if($app -eq 'DeckAppearance'){
            # Upstream adds palette image models while packaging. The raw
            # source XML deliberately has empty buttons awaiting this step.
            $appearance=[IO.Compression.ZipFile]::OpenRead((Join-Path $root 'packages/appearance.zip'))
            try{
                foreach($extension in @('xml','manifest')){
                    $entry=$appearance.GetEntry("$app/$app.$extension")
                    if(-not $entry){throw "Missing packaged Appearance $extension"}
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $folder "$app.$extension"),$true)
                }
            }finally{$appearance.Dispose()}
        }
        $bytes = [IO.File]::ReadAllBytes($library)
        if ($bytes[0] -ne 127 -or $bytes[1] -ne 69 -or $bytes[2] -ne 76 -or $bytes[3] -ne 70 -or
            $bytes[4] -ne 1 -or $bytes[5] -ne 1 -or [BitConverter]::ToUInt16($bytes, 16) -ne 3 -or
            [BitConverter]::ToUInt16($bytes, 18) -ne 40) { throw "Invalid ARM ELF library: $library" }
        Copy-Item -LiteralPath $library -Destination $folder
        if ($script:EvoApps[$app].images) {
            $appArchive=$archive
            $package=if($script:EvoApps[$app].package -ne 'dashboard.zip'){$script:EvoApps[$app].package}else{$null}
            if($package){$appArchive=[IO.Compression.ZipFile]::OpenRead((Join-Path $root "packages/$package"))}
            try {
                $entry = $appArchive.GetEntry("$app/${app}_ALL_Images.zip")
                if (-not $entry) { throw "Missing image archive: $app" }
                $generatedImages=Join-Path $native "manifests/${app}_ALL_Images.zip"
                if(Test-Path -LiteralPath $generatedImages){
                    Copy-Item -LiteralPath $generatedImages -Destination (Join-Path $folder "${app}_ALL_Images.zip")
                }elseif($app -eq 'ShiftDeck'){
                    # v0.7.18+ adds 21 RPM targets and a moving target marker.
                    # The old dashboard.zip cannot supply those runtime images.
                    throw 'Missing generated ShiftDeck image archive. Run make_drive_apps.py.'
                }else{
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $folder "${app}_ALL_Images.zip"), $true)
                }
            } finally { if($package){$appArchive.Dispose()} }
        }
    }
} finally { $archive.Dispose() }
foreach ($app in $script:EvoApps.Keys) {
  foreach($workerName in $script:EvoApps[$app].workers){
    $worker = Join-Path $output $workerName
    $bytes = [IO.File]::ReadAllBytes($worker)
    if ([BitConverter]::ToUInt16($bytes,16) -ne 2 -or [BitConverter]::ToUInt16($bytes,18) -ne 40) {
        throw "Invalid ARM ELF executable: $worker"
    }
    Copy-Item -LiteralPath $worker -Destination (Join-Path $stage $app)
  }
}
$retiredHudBoost=Join-Path $stage 'HudTest/hud-boost-most-qnx'
Copy-Item -LiteralPath (Join-Path $native 'manifests/BoostDeck_ALL_Texts.zip') -Destination (Join-Path $stage 'BoostDeck/BoostDeck_ALL_Texts.zip')
if(Test-Path -LiteralPath $retiredHudBoost -PathType Leaf){Remove-Item -LiteralPath $retiredHudBoost}
# Remove only the two obsolete generated workers from the staged CDS apps.
foreach ($relative in @('BoostDeck/boostdeck-most-qnx','ShiftDeck/shift-deck-qnx')) {
    $oldWorker=Join-Path $stage $relative
    if(Test-Path -LiteralPath $oldWorker){Remove-Item -LiteralPath $oldWorker}
}
$hudLicense=[IO.File]::ReadAllText((Join-Path $root 'source/LICENSE'))+"`n`n"+[IO.File]::ReadAllText((Join-Path $root 'source/third-party/hud-LICENSE.md'))
[IO.File]::WriteAllText((Join-Path $stage 'HudTest/LICENSE.txt'),$hudLicense)
Copy-Item -LiteralPath (Join-Path $root 'source/third-party/hud-NOTICE.txt') -Destination (Join-Path $stage 'HudTest/NOTICE.txt')
Copy-Item -LiteralPath (Join-Path $root 'source/third-party/CalgonDD-Custom-ID6-Apps-LICENSE.txt') -Destination (Join-Path $stage 'DeckAppearance/LICENSE.txt')
$xdriveLicense=[IO.File]::ReadAllText((Join-Path $root 'source/LICENSE'))+"`n`n"+[IO.File]::ReadAllText((Join-Path $root 'source/third-party/idrive7-apps-LICENSE'))
[IO.File]::WriteAllText((Join-Path $stage 'XDriveControl/LICENSE.txt'),$xdriveLicense)
[IO.File]::WriteAllText((Join-Path $stage 'Bootmod3Suite/LICENSE.txt'),$xdriveLicense)
$background=Join-Path $output 'stock-background.png'
& "$PSScriptRoot/make-stock-background.ps1" -OutputPath $background -NoCaptions
$imagesPath=Join-Path $stage 'BoostDeck/BoostDeck_ALL_Images.zip'
$images=[IO.Compression.ZipFile]::Open($imagesPath,[IO.Compression.ZipArchiveMode]::Update)
try {
    $images.GetEntry('56300.png').Delete()
    $null=[IO.Compression.ZipFileExtensions]::CreateEntryFromFile($images,$background,'56300.png',[IO.Compression.CompressionLevel]::Optimal)
} finally{$images.Dispose()}
# The reference XML retains manual units; this CDS candidate follows Evo.
foreach($app in @('BoostDeck','ShiftDeck')) {
    $path=Join-Path $stage "$app/$app.xml"
    [xml]$description=[IO.File]::ReadAllText($path)
    if($app -eq 'BoostDeck'){
        foreach($node in @($description.SelectNodes('//hmiState[@id="521" or @id="522" or @id="523"] | //hmiAction[@target="521" or @target="522" or @target="523"] | //hmiState[@id="520"]//button[@action="521" or @action="522" or @action="523"]'))){
            $null=$node.ParentNode.RemoveChild($node)
        }
        # The custom profile-driven MOST worker does not implement the
        # upstream experimental DCT read; do not expose a nonfunctional option.
        foreach($node in @($description.SelectNodes('//button[@id="1880"] | //raAction[@id="5750"]'))){$null=$node.ParentNode.RemoveChild($node)}
    }else{
        foreach($node in @($description.SelectNodes('//hmiState[@id="102"] | //hmiAction[@id="48"] | //optionComponents/button[@action="48"]'))){$null=$node.ParentNode.RemoveChild($node)}
    }
    foreach($node in @($description.SelectNodes('//button[@id="410" or @id="411"]'))) {
        $null=$node.ParentNode.RemoveChild($node)
    }
    $ids=if($app -eq 'BoostDeck'){@('49','59')}else{@('46','47')}
    foreach($id in $ids){
        foreach($node in @($description.SelectNodes("//raAction[@id='$id']"))){$null=$node.ParentNode.RemoveChild($node)}
    }
    $description.Save($path)
}
$sums = foreach ($file in Get-ChildItem -LiteralPath $stage -File -Recurse | Sort-Object FullName) {
    $relative = $file.FullName.Substring($stage.Length + 1).Replace('\','/')
    '{0}  {1}' -f (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash.ToLower(), $relative
}
[IO.File]::WriteAllLines((Join-Path $output 'SHA256SUMS'), [string[]]$sums)
Write-Host 'Candidate folders: source/native/out/dashboard/candidate. No installation performed.'
