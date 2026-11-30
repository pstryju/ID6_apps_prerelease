# System component: a persistent /bin/scp, not an HMI plugin.
$script:EvoScpTarget='/fs/sda0/bin/scp'
$script:EvoScpLogical='/bin/scp'
$script:EvoScpRuns='/fs/sda0/var/tmp/ID6AppsScp'
$script:EvoScpLock='/fs/sda0/var/tmp/ID6AppsScp.lock'

function Get-EvoScpRun([string]$RunId){
    Assert-RunId $RunId
    return "$script:EvoScpRuns/$RunId"
}

function Get-EvoScpBootstrap([string]$Run,[string]$Helper){
    $pattern='^'+[regex]::Escape($script:EvoScpRuns)+'/\d{8}T\d{6}Z-[a-f0-9]{12}(/uninstall-[a-f0-9]{32})?$'
    if($Run -notmatch $pattern){throw 'Invalid system SCP staging directory.'}
    $parent=$Run.Substring(0,$Run.LastIndexOf('/'))
    $length=(Get-Item -LiteralPath $Helper).Length
    $hash=Get-BytesHash ([IO.File]::ReadAllBytes($Helper))
    $commands=@('set -e','test "$(uname -n)" = hu-omap','test -d /opt/hmi/ID5/data/ro',
        "test ! -L '$script:EvoScpRuns'", "test ! -L '$parent'", "test ! -e '$Run'", "test ! -L '$Run'",
        'cleanup() {','result=$?','trap - 0 1 2 15','set +e',
        'if ! mount -o remount ro /fs/sda0; then echo EVO_SCP_REMOUNT_FAILED >&2; result=1; fi','exit "$result"','}',
        "trap 'cleanup' 0", "trap 'exit 1' 1 2 15", 'mount -o remount rw /fs/sda0',
        'df -kP /fs/sda0 || true',"mkdir -p '$parent'", "mkdir '$Run'",
        "dd bs=1 count=$length of='$Run/fileops'", "chmod 700 '$Run/fileops'",
        "'$Run/fileops' verify '$Run/fileops' '$hash'", "'$Run/fileops' receive '$Run'", "sh '$Run/deploy.sh'")
    return (($commands -join "`n")+"`n").Replace("`r`n","`n").Replace("`r","`n")
}

function Get-EvoScpRootStage([string]$RunId){
    Assert-RunId $RunId
    return "/fs/sda0/bin/.id6-scp-$RunId"
}

function Assert-EvoScpReceipt($Receipt){
    Assert-RunId $Receipt.runId
    if($Receipt.schema -ne 1 -or $Receipt.kind -ne 'SystemScp' -or
       $Receipt.target -cne $script:EvoScpTarget -or $Receipt.sha256 -notmatch '^[a-f0-9]{64}$'){
        throw 'Invalid system SCP receipt.'
    }
}

function Get-EvoScpScript([string]$Run,[string]$RunId,[string]$Hash,[switch]$Uninstall,[string]$Helper="$Run/fileops"){
    $rootStage=Get-EvoScpRootStage $RunId
    if($Hash -notmatch '^[a-f0-9]{64}$'){throw 'Invalid SCP SHA256.'}
    $target=$script:EvoScpTarget
    $logical=$script:EvoScpLogical
    $state=if($Uninstall){'uninstalled'}else{'installed'}
    $failureState=if($Uninstall){'installed'}else{'rolledback'}
    $rollback=if($Uninstall){
        "if test `"`$published`" = 1; then '$Helper' move '$rootStage/removed-scp' '$target' || recovery_failed=1; fi"
    }else{
        "if test `"`$published`" = 1; then '$Helper' verify '$target' '$Hash' && '$Helper' move '$target' '$rootStage/failed-scp' || recovery_failed=1; fi"
    }
    $commands=@('set -e','test "$(uname -n)" = hu-omap',"test -d /opt/hmi/ID5/data/ro",'test -d /fs/sda0/bin',
        'test ! -L /fs/sda0/bin',"test ! -L '$script:EvoScpRuns'", "test ! -L '$Run'",
        "test ! -L '$rootStage'", "'$Helper' check")
    if(-not $Uninstall){
        $commands+=@(
            "if command -v scp >/dev/null 2>&1; then echo existing > '$Run/STATUS'; echo EVO_SCP_EXISTING; exit 0; fi",
            "test ! -e '$target'", "test ! -L '$target'",
            "test ! -e '$logical'", "test ! -L '$logical'",
            "test ! -e '$rootStage'", "'$Helper' verify '$Run/scp' '$Hash'"
        )
    }else{
        $commands+=@("test `"`$(cat '$Run/STATUS')`" = installed",
            "test ! -L '$target'", "test ! -e '$rootStage/removed-scp'",
            "'$Helper' verify '$target' '$Hash'", "'$Helper' verify '$logical' '$Hash'")
    }
    $commands+=@("mkdir '$script:EvoScpLock'",'published=0','completed=0','cleanup() {','result=$?',
        'trap - 0 1 2 15','set +e','recovery_failed=0',
        'if test "$completed" != 1; then', $rollback,
        "if test `"`$recovery_failed`" = 0; then echo '$failureState' > '$Run/STATUS'; else echo 'SCP rollback incomplete; recovery files retained.' >&2; result=1; fi",'fi',
        "if test `"`$recovery_failed`" = 0; then '$Helper' unlock '$script:EvoScpLock' || result=1; else echo 'Deployment lock retained for recovery.' >&2; fi",
        'if ! mount -o remount ro /fs/sda0; then echo EVO_SCP_REMOUNT_FAILED >&2; result=1; fi',
        'exit "$result"','}',"trap 'cleanup' 0", "trap 'exit 1' 1 2 15",
        'mount -o remount rw /fs/sda0')
    if($Uninstall){
        $commands+=@("'$Helper' verify '$target' '$Hash'", "'$Helper' move '$target' '$rootStage/removed-scp'",'published=1',
            "test ! -e '$logical'", "test ! -L '$logical'")
    }else{
        $commands+=@("mkdir '$rootStage'", "chmod 700 '$rootStage'",
            "cat '$Run/scp' > '$rootStage/scp'", "chmod 755 '$rootStage/scp'",
            "'$Helper' verify '$rootStage/scp' '$Hash'",
            # ln without -f cannot replace a pre-existing system binary.
            "ln '$rootStage/scp' '$target'",'published=1',
            "'$Helper' verify '$target' '$Hash'", "'$Helper' verify '$logical' '$Hash'",
            # Exercise the real SCP sink, without sending a file or using SSH.
            "'$logical' -t '$rootStage' < /dev/null > '$Run/scp-ack'",
            "'$Helper' verify '$Run/scp-ack' '6e340b9cffb37a989ca544e6bb780a2c78901d3fb33738768511a30617afa01d'")
    }
    $commands+=@("echo '$state' > '$Run/STATUS'",'completed=1')
    # Explicit exit runs cleanup; the success marker must follow confirmed RO.
    $scriptText=($commands -join "`n")+"`n"
    return $scriptText.Replace("`r`n","`n").Replace("`r","`n")
}
