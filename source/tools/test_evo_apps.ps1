$ErrorActionPreference='Stop'
. "$PSScriptRoot/EvoApps.ps1"
function Reject([scriptblock]$Action){
    $rejected=$false
    try{& $Action}catch{$rejected=$true}
    if(-not $rejected){throw 'Invalid input was accepted.'}
}
$all=@(Resolve-EvoApps @('All'))
if($all.Count -ne 13){throw 'All must cover the thirteen native Evo apps.'}
$root=Split-Path -Parent $PSScriptRoot
$manifests=@(Get-ChildItem (Join-Path $root 'native/manifests') -Filter '*.manifest' | ForEach-Object {$_.BaseName})
# These upstream menus need their own local build/install qualification first.
$pending=@('DPFDeck','DeckAppearance','SportDeck','WiredCarPlay')
if(@(Compare-Object @($all+$pending) $manifests).Count){throw 'Native menus differ from the supported and pending app inventories.'}
$single=@(Resolve-EvoApps @('warmdeck'))
if($single.Count -ne 1 -or $single[0] -cne 'WarmDeck'){throw 'Case-insensitive input did not produce a canonical target path.'}
$selection=@(Resolve-EvoApps @('WarmDeck,HybridDeck','WarmDeck'))
if($selection.Count -ne 2){throw 'CSV selection or deduplication failed.'}
Reject {Resolve-EvoApps @('All','../Bad')}
Reject {Resolve-EvoApps @('WarmDeck,')}
Reject {Resolve-EvoApps @()}
if(@(Resolve-EvoApps @('scp'))[0] -cne 'Scp'){throw 'System SCP selection failed.'}
Reject {Resolve-EvoApps @('Scp','BoostDeck')}
if(@(Get-EvoAppFiles 'MhdMaps') -notcontains 'exhaust-flap-worker-qnx'){throw 'MHD requires its independent exhaust worker.'}
if(@(Get-EvoAppFiles 'BoostDeck') -notcontains 'boostdeck-collector-qnx' -or
   @(Get-EvoAppFiles 'BoostDeck') -contains 'boostdeck-most-qnx'){throw 'BoostDeck must ship only the shared upstream collector.'}
if(@(Get-EvoAppFiles 'Bootmod3Suite') -notcontains 'LICENSE.txt'){throw 'Bootmod3 license missing.'}
if(@(Get-EvoAppFiles 'HudTest' 'UpstreamCds') -notcontains 'hud-shape-qnx'){throw 'HUD variant worker mismatch.'}
if((Get-Command "$PSScriptRoot/install-dashboard.ps1").Parameters.ContainsKey('AppSet')){throw 'Obsolete app groups remain.'}
$items=@(foreach($app in $all){@{name=$app;hadOriginal=$true;files=@(@{name='version';sha256=('a'*64)})}})
Assert-EvoReceiptApps $items
$legacy=@(foreach($name in @('AbiSmoke','CdsProbe')){@{name=$name;hadOriginal=$false;files=@(@{name='version';sha256=('a'*64)})}})
Assert-EvoReceiptApps ($items+$legacy)
Reject {Assert-EvoReceiptApps ($items+@{name='Unknown';hadOriginal=$false;files=@(@{name='version';sha256=('a'*64)})})}
Reject {Assert-EvoReceiptApps ($items+@($items[0]))}
Reject {Assert-EvoReceiptApps @(@{name='WarmDeck';hadOriginal=$true;files=@(@{name='../escape';sha256=('a'*64)})})}
Reject {Assert-EvoReceiptApps @(@{name='WarmDeck';hadOriginal=$true;files=@(@{name='version';sha256='broken'})})}
Write-Host 'Native Evo app selection and restoration: All=13, CSV/canonical names, complete worker sets, historical receipts and invalid records verified.'
