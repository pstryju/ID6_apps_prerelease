$ErrorActionPreference='Stop'
. "$PSScriptRoot/EvoDeploy.ps1"
. "$PSScriptRoot/EvoApps.ps1"
. "$PSScriptRoot/EvoBatch.ps1"
. "$PSScriptRoot/EvoAppCatalog.ps1"
. "$PSScriptRoot/EvoGuiBackend.ps1"
function Check($Value,[string]$Message){if(-not $Value){throw $Message}}
function Reject([scriptblock]$Action){$rejected=$false;try{& $Action|Out-Null}catch{$rejected=$true};Check $rejected 'Expected rejection.'}
function LocalApp($Name,$Dependencies=@(),$Version='2.0'){
    [pscustomobject]@{name=$Name;version=$Version;ready=$true;fingerprint=($Name*64).Substring(0,64);dependencies=@($Dependencies)}
}
function RemoteApp($Name,$Dependencies=@(),$Version='1.0'){
    [pscustomobject]@{name=$Name;version=$Version;fingerprint=('0'*64);writable=$true;
        manifestHash=('a'*64);dependencyMetadata=$true;dependencies=@($Dependencies)}
}
$dep=[pscustomobject]@{name='B';minVersion='2.0';maxVersion='3.0'}
$a=LocalApp 'A' @($dep);$b=LocalApp 'B';$c=LocalApp 'C'
$plan=Get-EvoGuiPlan install @('A') @($a,$b,$c) @()
Check (($plan.changes.name -join ',') -ceq 'B,A') 'Dependencies must precede dependents; do not install unrelated apps.'
Check ($plan.token -match '^[a-f0-9]{64}$') 'Missing plan token.'
$satisfied=RemoteApp 'B' @() '2.1'
$plan=Get-EvoGuiPlan install @('A') @($a,$b) @($satisfied)
Check (($plan.changes.name -join ',') -ceq 'A') 'Satisfied installed dependency should be retained.'
Reject {Get-EvoGuiPlan install @('A') @($a) @()}
Reject {Get-EvoGuiPlan install @('A') @($a,(LocalApp 'B' @() '1.0')) @()}
Reject {Get-EvoGuiPlan install @('A') @($a,(LocalApp 'B' @() '4.0')) @()}
$unknown=RemoteApp 'B' @() ''
Reject {Get-EvoGuiPlan install @('A') @($a,(LocalApp 'B' @() '')) @($unknown)}
$cycle=LocalApp 'B' @([pscustomobject]@{name='A'})
Reject {Get-EvoGuiPlan install @('A') @($a,$cycle) @()}
Reject {Get-EvoGuiPlan install @('../A') @($a) @()}
Reject {Get-EvoGuiPlan install @('B') @($b) @((RemoteApp 'B' @() '3.0'))}
$remoteA=RemoteApp 'A' @($dep);$remoteB=RemoteApp 'B'
Reject {Get-EvoGuiPlan remove @('B') @($a,$b) @($remoteA,$remoteB)}
$plan=Get-EvoGuiPlan remove @('A','B') @($a,$b) @($remoteA,$remoteB)
Check ($plan.changes.Count -eq 2) 'Selected dependent removal should work.'
$readOnly=RemoteApp 'System';$readOnly.writable=$false
Reject {Get-EvoGuiPlan remove @('System') @() @($readOnly)}
$plan=Get-EvoGuiPlan updateAll @() @($a,$b,$c) @($remoteB,(RemoteApp 'Unknown'))
Check (($plan.changes.name -join ',') -ceq 'B') 'Update all must not install unrelated repository apps.'
Check ($plan.warnings.Count -eq 1) 'Unavailable installed app needs an explicit skip notice.'
$same=RemoteApp 'B';$same.fingerprint=$b.fingerprint
$plan=Get-EvoGuiPlan updateAll @() @($b) @($same)
Check ($plan.changes.Count -eq 0) 'Identical package needs no update.'
$before=Get-EvoGuiPlan install @('B') @($b) @($remoteB)
$remoteB.manifestHash='b'*64
$after=Get-EvoGuiPlan install @('B') @($b) @($remoteB)
Check ($before.token -ne $after.token) 'Live changes must invalidate a confirmed plan.'
$files=@(@{name='one';sha256=('a'*64)},@{name='two';sha256=('b'*64)})
Check ((Get-EvoPackageFingerprint $files) -eq (Get-EvoPackageFingerprint @($files[1],$files[0]))) 'Fingerprint should ignore enumeration order.'
Check ((Get-EvoPackageFingerprint $files) -ne (Get-EvoPackageFingerprint $files @($dep))) 'Dependency changes need new metadata.'

# Actual parser: retain exact manifest bytes for race checks and handle missing metadata.
$raw="<plugin><name>A</name></plugin>`n"
$script:extraInventory=''
function Invoke-EvoScript {
    param($Text,$Activity)
    return "EVO_FIRMWARE=NBTevo_Y24073J`nEVO_MANIFEST_BEGIN /var/opt/hmi/data/ID5/Plugins/A/A.manifest`n$raw`nEVO_MANIFEST_END`n$script:extraInventory"
}
$inventory=Get-EvoInventory -Apps @() -IncludeMetadata
Check ($inventory.manifests[0].sha256 -eq (Get-BytesHash ([Text.Encoding]::UTF8.GetBytes($raw)))) 'Manifest byte hash changed during inventory parsing.'
$installed=@(Get-EvoGuiInstalled)
Check ($installed.Count -eq 1 -and $installed[0].writable -and -not $installed[0].fingerprint) 'Unmarked installed app must have unknown version.'
$metadata=@{schema=1;name='A';version='2.1';fingerprint=('a'*64);dependencies=@($dep)}|ConvertTo-Json -Depth 6 -Compress
$script:extraInventory="EVO_METADATA_BEGIN /var/opt/hmi/data/ID5/Plugins/A`n$metadata`nEVO_METADATA_END`n"
$installed=@(Get-EvoGuiInstalled)
Check ($installed[0].version -eq '2.1' -and $installed[0].fingerprint -eq ('a'*64) -and
    $installed[0].dependencyMetadata -and $installed[0].dependencies[0].name -eq 'B') 'Installed metadata was not read correctly.'

$repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$fixture=Join-Path $repo '.local/gui-tests'
$null=New-Item -ItemType Directory -Force $fixture
$script:Plugins='/GUI_TEST_ROOT/Plugins';$script:Lock='/GUI_TEST_ROOT/lock'
function Get-EvoFrameworkChecks {param($Helper);return '# framework check fixture'}
$items=@(foreach($name in @('A','B')){@{name=$name;manifestHash=(Get-BytesHash ([Text.Encoding]::UTF8.GetBytes("<plugin><name>$name</name></plugin>`n")))}})
$scriptText=Get-EvoGuiRemoveScript '/GUI_TEST_ROOT/run' $items
[IO.File]::WriteAllText((Join-Path $fixture 'remove.sh'),$scriptText.Replace("`r`n","`n")+"`n",[Text.UTF8Encoding]::new($false))
Write-Host 'GUI planner: dependency ordering/version bounds/cycles, removal blockers, update-all scope, stale plans, inventory bytes and removal fixtures verified.'
