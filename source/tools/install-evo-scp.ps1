[CmdletBinding(SupportsShouldProcess=$true)]
param([string]$Head='169.254.199.119',[switch]$Parked,[switch]$Legacy,
    [string]$IdentityFile,[Security.SecureString]$Password)
. "$PSScriptRoot/EvoDeploy.ps1"
. "$PSScriptRoot/EvoBatch.ps1"
. "$PSScriptRoot/EvoSystemScp.ps1"
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$binary=Join-Path $root 'scp'
$helper=Join-Path $root 'source/native/out/dashboard/gaugedeck-fileops'
if(-not (Test-Path -LiteralPath $helper -PathType Leaf)){throw 'Build the fileops helper first: source/tools/build-dashboard.ps1'}
$bytes=[IO.File]::ReadAllBytes($binary)
if($bytes.Length -lt 52 -or $bytes[0] -ne 127 -or $bytes[1] -ne 69 -or $bytes[2] -ne 76 -or $bytes[3] -ne 70 -or
   $bytes[4] -ne 1 -or $bytes[5] -ne 1 -or [BitConverter]::ToUInt16($bytes,16) -ne 2 -or
   [BitConverter]::ToUInt16($bytes,18) -ne 40 -or -not [Text.Encoding]::ASCII.GetString($bytes).Contains('/usr/lib/ldqnx.so.2')){
    throw 'The local scp file must be an ARM little-endian QNX executable.'
}
$hash=Get-BytesHash $bytes
Write-Host "System SCP: $binary -> $script:EvoScpTarget (visible as /bin/scp); SHA256 $hash"
if(-not $PSCmdlet.ShouldProcess($Head,'Install persistent /bin/scp only if SCP is missing')){return}
if(-not $Parked -and (Read-Host 'Auto stoi, Evo jest obudzone? Wpisz TAK') -cne 'TAK'){throw 'SCP installation cancelled.'}
Initialize-EvoConnection -Head $Head -Legacy:$Legacy -IdentityFile $IdentityFile -Password $Password
$probe=Invoke-Evo -Command 'set -e; test "$(uname -n)" = hu-omap; if command -v scp >/dev/null 2>&1; then echo EVO_SCP_PRESENT; else echo EVO_SCP_MISSING; fi' -Activity 'Sprawdzenie istniejacego SCP'
if($probe -match '(?m)^EVO_SCP_PRESENT\s*$'){Write-Host 'SCP already exists. No system binary was replaced.';return}
if($probe -notmatch '(?m)^EVO_SCP_MISSING\s*$'){throw 'Unexpected SCP probe response.'}
$runId=[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,12)
$run=Get-EvoScpRun $runId
Write-EvoStatus "Staging SCP: $run (bez zapisu do malego wolumenu /var/opt/hmi/data)"
$receipt=[ordered]@{schema=1;kind='SystemScp';runId=$runId;head=$Head;state='Prepared';remoteRun=$run;target=$script:EvoScpTarget;sha256=$hash}
$folder=Get-EvoReceiptDirectory
New-Item -ItemType Directory -Force $folder | Out-Null
$path=Join-Path $folder "$runId.json"
$receiptBytes=[Text.Encoding]::UTF8.GetBytes(($receipt | ConvertTo-Json -Depth 8))
[IO.File]::WriteAllBytes($path,$receiptBytes)
$scriptText=Get-EvoScpScript -Run $run -RunId $runId -Hash $hash
# A child shell must finish its cleanup/remount before printing success.
$wrapper="sh '$run/install-scp.sh'`nresult=`$?`nif test `"`$result`" = 0; then echo EVO_SCP_COMPLETE; fi`nexit `"`$result`"`n"
$entries=@(@{name='scp';bytes=$bytes},@{name='receipt.json';bytes=$receiptBytes},
    @{name='install-scp.sh';bytes=[Text.Encoding]::UTF8.GetBytes($scriptText)},
    @{name='deploy.sh';bytes=[Text.Encoding]::UTF8.GetBytes($wrapper)})
$payload=New-EvoBundle -Helper $helper -Entries $entries
try{
    $result=Invoke-Evo -Command (Get-EvoScpBootstrap -Run $run -Helper $helper) -InputBytes $payload -StreamText -Activity 'System SCP: transfer SSH na /fs/sda0, SHA256 i przywrocenie RO'
    if($result -notmatch '(?m)^EVO_SCP_COMPLETE\s*$'){throw 'Missing SCP completion marker.'}
    $receipt.state=if($result -match '(?m)^EVO_SCP_EXISTING\s*$'){'Skipped'}else{'Installed'}
    [IO.File]::WriteAllText($path,($receipt | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    if($receipt.state -eq 'Skipped'){Write-Host 'SCP already exists. No system binary was replaced.'}
    else{Write-Host "Installed persistent /bin/scp. Receipt: $path. Restart is not required."}
}catch{
    Write-Warning "Inspect $run/STATUS and $script:EvoScpTarget before retrying. If remount failed, restore: mount -o remount ro /fs/sda0"
    throw
}
