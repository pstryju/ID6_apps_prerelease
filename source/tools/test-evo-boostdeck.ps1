[CmdletBinding()]
param([string]$Head='169.254.199.119',[switch]$Parked,[switch]$InventoryOnly,
    [ValidateRange(0,40)][int]$DurationSeconds=0,
    [ValidateRange(0,2147483647)][int]$TargetProcessId=0,[Security.SecureString]$Password)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/EvoDeploy.ps1"
if(-not $InventoryOnly -and -not $Parked -and (Read-Host 'Auto stoi, silnik pracuje, BoostDeck i inne testery sa zamkniete, overlay HUD wylaczony? Wpisz TAK') -cne 'TAK'){
    throw 'BoostDeck test cancelled.'
}
# Exercise the installed worker, including its installed engine profile and
# library dependencies. No upload, installation, restart, or ECU write.
# One bounded scan. Upstream schedules some slow PIDs after this first cycle;
# this check requires a decoded diagnostic sample, not every selected channel.
$commands=@(
    "echo BOOSTDECK_CHECK_START",
    "uname -a",
    "ls -l /var/opt/hmi/data/ID5/Plugins/BoostDeck/boostdeck-collector-qnx",
    "echo ENGINE_PROFILE",
    "cat /var/opt/hmi/data/ID5/Plugins/BoostDeck/engine-profile.txt",
    "echo PROCESS_SNAPSHOT",
    "pidin ar",
    "echo PROCESS_FAMILY",
    "pidin family",
    "echo SOCKET_SNAPSHOT",
    "netstat -an"
)
if($TargetProcessId){$commands+=@('echo PROCESS_DETAILS',"pidin -p $TargetProcessId threads","pidin -p $TargetProcessId fds")}
if(-not $InventoryOnly){$commands+=@(
    "echo WORKER_TRACE",
    "LD_LIBRARY_PATH=/lib:/usr/lib:/boot/lib:/opt/sys/lib /var/opt/hmi/data/ID5/Plugins/BoostDeck/boostdeck-collector-qnx --transport most --no-trans --cycles 1 --signals 1135 --trace 2>&1",
    'rc=$?',
    'echo BOOSTDECK_WORKER_EXIT=$rc',
    'echo BOOSTDECK_CHECK_COMPLETE'
)}else{$commands+='echo BOOSTDECK_CHECK_COMPLETE'}
if($DurationSeconds -and -not $InventoryOnly){
    # One collector, with the original session/transport settings. No retries
    # or ECU writes added by the capture. The shell owns and reaps both jobs.
    $single=@($commands|Where-Object {$_ -like 'LD_LIBRARY_PATH=*boostdeck-collector-qnx*'})[0]
    $index=[Array]::IndexOf($commands,$single)
    $bounded=@(
        ($single.Replace('--cycles 1','--session')+' &'),
        'worker=$!',
        "( sleep $DurationSeconds; kill -TERM `"`$worker`" 2>/dev/null ) &",
        'timer=$!',
        'wait "$worker"',
        'worker_rc=$?',
        'kill -TERM "$timer" 2>/dev/null || true',
        'wait "$timer" 2>/dev/null || true',
        'echo BOOSTDECK_WORKER_EXIT=$worker_rc'
    )
    $commands=@($commands[0..($index-1)])+$bounded+@('echo BOOSTDECK_CHECK_COMPLETE')
}
$scriptText=(($commands -join "`n")+"`n").Replace("`r`n","`n").Replace("`r","`n")
Initialize-EvoConnection -Head $Head -Password $Password
$result=Invoke-Evo -Command 'sh -s' -InputBytes ([Text.Encoding]::UTF8.GetBytes($scriptText)) -Activity 'BoostDeck: procesy, porty i jedna seria odczytow MOST'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$folder=Join-Path $root '.local/diagnostics'
New-Item -ItemType Directory -Force $folder | Out-Null
$file=Join-Path $folder ([DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-boostdeck.txt')
[IO.File]::WriteAllText($file,$result,[Text.UTF8Encoding]::new($false))
# Keep the complete local capture, but avoid printing the entire process/socket
# inventory. No remote grep/printf dependency on the stripped-down QNX shell.
$section='header'
foreach($line in ($result -split "`n")){
    if($line -match '^PROCESS_SNAPSHOT'){$section='process';continue}
    if($line -match '^PROCESS_FAMILY'){$section='family';continue}
    if($line -match '^PROCESS_DETAILS'){$section='details';continue}
    if($line -match '^SOCKET_SNAPSHOT'){$section='socket';continue}
    if($line -match '^WORKER_TRACE'){$section='trace'}
    if($section -in @('header','trace','details') -or
       ($section -eq 'process' -and $line -match 'boost|hud|HmiMain') -or
       ($section -eq 'socket' -and $line -match '4286[0-9]|4287[0-9]')){Write-Host $line}
}
Write-Host "BoostDeck diagnostic log: $file"
if($result -notmatch 'BOOSTDECK_CHECK_COMPLETE' -or (-not $InventoryOnly -and $result -notmatch 'BOOSTDECK_WORKER_EXIT=0\s')){
    throw "Installed BoostDeck worker failed. Inspect $file"
}
if(-not $InventoryOnly -and ($result -notmatch 'transport: MOST' -or $result -notmatch 'RAW .* decoded=')){
    throw "Collector finished without a decoded MOST reading. Inspect $file"
}
