$ErrorActionPreference='Stop'
. "$PSScriptRoot/EvoDeploy.ps1"
. "$PSScriptRoot/EvoBatch.ps1"
. "$PSScriptRoot/EvoSystemScp.ps1"
$script:Runs='/EVO_TEST'
$script:Lock='/EVO_TEST/lock'
$script:EvoScpLock='/EVO_TEST/lock'
$root=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$folder=Join-Path $root '.local/scp-tests'
New-Item -ItemType Directory -Force $folder | Out-Null
$fake=@'
#!/bin/sh
test "$1" = -t || exit 1
if test "${EVO_TEST_SCP_FAIL:-0}" = 1; then exit 1; fi
printf '\000'
'@
$bytes=[Text.Encoding]::ASCII.GetBytes($fake.Replace("`r`n","`n")+"`n")
[IO.File]::WriteAllBytes((Join-Path $folder 'scp'),$bytes)
$hash=Get-BytesHash $bytes
$runId='20261130T000000Z-123456789abc'
foreach($mode in @('install','uninstall')){
    $text=Get-EvoScpScript -Run '/EVO_TEST/run' -RunId $runId -Hash $hash -Uninstall:($mode -eq 'uninstall')
    if(13 -in [Text.Encoding]::ASCII.GetBytes($text)){throw 'SCP transaction contains CR bytes.'}
    [IO.File]::WriteAllText((Join-Path $folder "$mode.sh"),$text,[Text.UTF8Encoding]::new($false))
}
$receipt=[pscustomobject]@{schema=1;kind='SystemScp';runId=$runId;target=$script:EvoScpTarget;sha256=$hash}
Assert-EvoScpReceipt $receipt
$receipt.target='/etc/passwd'
$rejected=$false
try{Assert-EvoScpReceipt $receipt}catch{$rejected=$true}
if(-not $rejected){throw 'Arbitrary system target accepted.'}
Write-Host 'Generated persistent SCP fixtures; validated receipt target and LF-only shell scripts.'
$stub=Join-Path $folder 'helper.stub'
[IO.File]::WriteAllBytes($stub,[Text.Encoding]::ASCII.GetBytes('EVOSTUB'))
$bootstrap=Get-EvoScpBootstrap -Run (Get-EvoScpRun $runId) -Helper $stub
[IO.File]::WriteAllText((Join-Path $folder 'bootstrap.sh'),$bootstrap,[Text.UTF8Encoding]::new($false))
$entry=@(@{name='deploy.sh';bytes=[Text.Encoding]::ASCII.GetBytes("echo EVO_SCP_BOOTSTRAP_TEST`n")})
[IO.File]::WriteAllBytes((Join-Path $folder 'bootstrap.bundle'),(New-EvoBundle -Helper $stub -Entries $entry))
