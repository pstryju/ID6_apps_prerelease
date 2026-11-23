[CmdletBinding()]
param([string]$Head='169.254.199.119',[switch]$Parked,[Security.SecureString]$Password)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/EvoDeploy.ps1"
if(-not $Parked -and (Read-Host 'Auto stoi, silnik pracuje, BoostDeck i inne testery sa zamkniete, overlay HUD wylaczony? Wpisz TAK') -cne 'TAK'){
    throw 'BoostDeck test cancelled.'
}
# Exercise the installed worker, including its installed engine profile and
# library dependencies. No upload, installation, restart, or ECU write.
# One read cycle; the worker has its own 30 s operation / 15 s teardown alarms.
$commands=@(
    "echo BOOSTDECK_CHECK_START",
    "uname -a",
    "ls -l /var/opt/hmi/data/ID5/Plugins/BoostDeck/boostdeck-most-qnx",
    "echo ENGINE_PROFILE",
    "cat /var/opt/hmi/data/ID5/Plugins/BoostDeck/engine-profile.txt",
    "echo WORKER_TRACE",
    "LD_LIBRARY_PATH=/lib:/usr/lib:/boot/lib:/opt/sys/lib /var/opt/hmi/data/ID5/Plugins/BoostDeck/boostdeck-most-qnx --cycles 1 --signals 1135 --trace 2>&1",
    'rc=$?',
    'echo BOOSTDECK_WORKER_EXIT=$rc',
    'echo BOOSTDECK_CHECK_COMPLETE'
)
$scriptText=(($commands -join "`n")+"`n").Replace("`r`n","`n").Replace("`r","`n")
Initialize-EvoConnection -Head $Head -Password $Password
$result=Invoke-Evo -Command 'sh -s' -InputBytes ([Text.Encoding]::UTF8.GetBytes($scriptText)) -StreamText -Activity 'BoostDeck: jedna seria odczytow zainstalowanym workerem MOST'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$folder=Join-Path $root '.local/diagnostics'
New-Item -ItemType Directory -Force $folder | Out-Null
$file=Join-Path $folder ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-boostdeck.txt')
[IO.File]::WriteAllText($file,$result,[Text.UTF8Encoding]::new($false))
Write-Host "BoostDeck diagnostic log: $file"
if($result -notmatch 'BOOSTDECK_CHECK_COMPLETE' -or $result -notmatch 'BOOSTDECK_WORKER_EXIT=0\s'){
    throw "Installed BoostDeck worker failed. Inspect $file"
}
