[CmdletBinding(SupportsShouldProcess=$true)]
param(
    [string]$Head = '169.254.199.119',
    [string]$RunId,
    [switch]$Parked,
    [switch]$Legacy,
    [string]$IdentityFile,
    [Security.SecureString]$Password
)
. "$PSScriptRoot/EvoDeploy.ps1"
. "$PSScriptRoot/EvoApps.ps1"
. "$PSScriptRoot/EvoBatch.ps1"
$receiptDir = Get-EvoReceiptDirectory
if (-not $RunId) {
    $matchesHead = @(Get-ChildItem -LiteralPath $receiptDir -Filter '*.json' -ErrorAction SilentlyContinue |
        Sort-Object Name -Descending | ForEach-Object {
            $entry = Get-Content -LiteralPath $_.FullName -Raw | ConvertFrom-Json
            if ($entry.head -eq $Head -and $entry.state -eq 'Installed') { $entry }
        })
    if (-not $matchesHead.Count) { throw 'No local receipt. Supply -RunId from the installation output.' }
    $RunId=$matchesHead[0].runId
}
Assert-RunId $RunId
Write-Host "Restore deployment $RunId on $Head. Removed candidates and backups are retained. No automatic restart."
if (-not $PSCmdlet.ShouldProcess($Head, "Uninstall deployment $RunId and restore its managed files")) { return }
if (-not $Parked -and (Read-Host 'Auto stoi, iDrive jest wlaczone? Wpisz TAK, aby kontynuowac') -cne 'TAK') { throw 'Uninstallation cancelled.' }
Write-EvoStatus '[1/5] Logowanie SSH oraz sprawdzanie jednostki'
Initialize-EvoConnection -Head $Head -Legacy:$Legacy -IdentityFile $IdentityFile -Password $Password

Write-EvoStatus '[2/5] Odczyt potwierdzenia i statusu instalacji'
$run="$script:Runs/$RunId"
$localReceipt=Join-Path $receiptDir "$RunId.json"
if(Test-Path -LiteralPath $localReceipt){
    $localRecord=[IO.File]::ReadAllText($localReceipt) | ConvertFrom-Json
    if($localRecord.PSObject.Properties.Name -contains 'kind' -and $localRecord.kind -eq 'SystemScp'){
        . "$PSScriptRoot/EvoSystemScp.ps1"
        Assert-EvoScpReceipt $localRecord
        $newRun=Get-EvoScpRun $RunId
        if($localRecord.remoteRun -ne $run -and $localRecord.remoteRun -ne $newRun){throw 'Invalid system SCP receipt path.'}
        $run=$localRecord.remoteRun
    }
}
. "$PSScriptRoot/EvoSystemScp.ps1"
$systemRun=Get-EvoScpRun $RunId
$read=@"
set -e
if test -f '$run/receipt.json'; then managed_run='$run'; elif test -f '$systemRun/receipt.json'; then managed_run='$systemRun'; else echo 'Deployment receipt not found.' >&2; exit 1; fi
cat "`$managed_run/receipt.json"
echo
echo EVO_STATUS_BEGIN
if test -f "`$managed_run/STATUS"; then cat "`$managed_run/STATUS"; else echo incomplete; fi
"@
$record=Invoke-Evo -Command $read -Activity 'Odczyt potwierdzenia i statusu w jednym SSH'
$parts=$record -split '(?m)^EVO_STATUS_BEGIN\r?$',2
if ($parts.Count -ne 2) { throw 'Invalid deployment response.' }
$receipt=$parts[0].Trim() | ConvertFrom-Json
$status=$parts[1].Trim()
if ($receipt.schema -ne 1 -or $receipt.runId -ne $RunId) { throw 'Receipt does not match this deployment.' }
if($receipt.PSObject.Properties.Name -contains 'kind' -and $receipt.kind -eq 'SystemScp'){
    . "$PSScriptRoot/EvoSystemScp.ps1"
    Assert-EvoScpReceipt $receipt
    if($receipt.remoteRun -ne "$script:Runs/$RunId" -and $receipt.remoteRun -ne $systemRun){throw 'Invalid system SCP receipt path.'}
    $run=$receipt.remoteRun
    if($status -eq 'uninstalled' -or $status -eq 'rolledback'){
        $receipt.state='Uninstalled'
        [IO.File]::WriteAllText((Join-Path $receiptDir "$RunId.json"),($receipt | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
        Write-Host 'System SCP installation is already removed.';return
    }
    if($status -ne 'installed'){throw "System SCP deployment is incomplete. Inspect $run/STATUS."}
    $root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $helper=Join-Path $root 'source/native/out/dashboard/gaugedeck-fileops'
    $operation="$(Get-EvoScpRun $RunId)/uninstall-$([Guid]::NewGuid().ToString('N'))"
    $plan=Get-EvoScpScript -Run $run -RunId $RunId -Hash $receipt.sha256 -Uninstall -Helper "$operation/fileops"
    $wrapper="sh '$operation/restore-scp.sh'`nresult=`$?`nif test `"`$result`" = 0; then echo EVO_SCP_COMPLETE; fi`nexit `"`$result`"`n"
    $entries=@(@{name='restore-scp.sh';bytes=[Text.Encoding]::UTF8.GetBytes($plan)},
        @{name='deploy.sh';bytes=[Text.Encoding]::UTF8.GetBytes($wrapper)})
    $payload=New-EvoBundle -Helper $helper -Entries $entries
    try{
        $result=Invoke-Evo -Command (Get-EvoScpBootstrap -Run $operation -Helper $helper) -InputBytes $payload -StreamText -Activity 'Usuniecie niezmienionej binarki SCP i przywrocenie RO'
        if($result -notmatch '(?m)^EVO_SCP_COMPLETE\s*$'){throw 'Missing SCP uninstall confirmation.'}
        $receipt.state='Uninstalled'
        [IO.File]::WriteAllText((Join-Path $receiptDir "$RunId.json"),($receipt | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
        Write-Host "Removed our unchanged /bin/scp; retained backup: $(Get-EvoScpRootStage $RunId)/removed-scp. No restart required."
    }catch{
        Write-Warning "Inspect $run/STATUS before retrying. If remount failed, restore: mount -o remount ro /fs/sda0"
        throw
    }
    return
}
$items=@($receipt.apps)
Assert-EvoReceiptApps $items

if ($status -eq 'uninstalled' -or $status -eq 'rolledback') { Write-Host 'Deployment is already removed or rolled back.'; return }
if ($status -ne 'installed') { throw "Deployment is incomplete. Inspect $run before changing Plugins." }
Write-EvoStatus '[3/5] Przygotowanie jednej paczki deinstalacyjnej'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$helper=Join-Path $root 'source/native/out/dashboard/gaugedeck-fileops'
if (-not (Test-Path -LiteralPath $helper)) { throw 'Build the current fileops helper first.' }
$operation="$run/uninstall-$([Guid]::NewGuid().ToString('N'))"
$script=Get-EvoUninstallScript -Run $run -Items $items -Helper "$operation/fileops"
$entries=@(@{name='deploy.sh';bytes=[Text.Encoding]::UTF8.GetBytes($script.Replace("`r`n","`n")+"`n")})
$payload=New-EvoBundle -Helper $helper -Entries $entries
Write-EvoStatus '[4/5] Jedno SSH: weryfikacja plikow i przywracanie kopii na Evo'
try {
    $result=Invoke-Evo -Command (Get-EvoBatchBootstrap -Run $operation -Helper $helper) -InputBytes $payload -StreamText -Activity 'Weryfikacja i deinstalacja na Evo'
    if ($result -notmatch '(?m)^EVO_BATCH_UNINSTALLED\s*$') { throw 'Missing final uninstall confirmation.' }
    Write-EvoStatus '[5/5] Zapis lokalnego potwierdzenia deinstalacji'
    $receipt.state='Uninstalled'
    New-Item -ItemType Directory -Force $receiptDir | Out-Null
    [IO.File]::WriteAllText((Join-Path $receiptDir "$RunId.json"),($receipt | ConvertTo-Json -Depth 8),[Text.UTF8Encoding]::new($false))
    Write-Host "Removed candidates and restored previous folders. Retained files: $run"
    Write-Host 'Restart iDrive manually while parked (hold the volume knob).'
} catch {
    Write-Warning "Inspect STATUS for $run if SSH was interrupted. Recovery files: $operation"
    throw
}
