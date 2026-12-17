param([switch]$Test)
$ErrorActionPreference='Stop'
$repo=Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
$compiler=Join-Path $env:WINDIR 'Microsoft.NET/Framework64/v4.0.30319/csc.exe'
if(-not (Test-Path -LiteralPath $compiler)){throw 'Wymagany .NET Framework 4.8 w Windows.'}
$output=Join-Path $repo '.local/installer/EvoInstaller.exe'
$source=(Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'EvoInstaller.cs')).Path
$null=New-Item -ItemType Directory -Force (Split-Path -Parent $output)
& $compiler /nologo /target:winexe /platform:x64 /codepage:65001 /optimize+ /utf8output `
    /reference:System.dll /reference:System.Core.dll /reference:System.Drawing.dll /reference:System.Windows.Forms.dll `
    /reference:System.Web.Extensions.dll "/out:$output" $source
if($LASTEXITCODE){throw 'GUI build failed.'}
if($Test){
    $process=Start-Process -FilePath $output -ArgumentList @('--self-test','--repo',('"'+$repo+'"')) -WindowStyle Hidden -PassThru -Wait
    if($process.ExitCode){throw "Offline GUI smoke test failed: $($process.ExitCode)"}
}
Write-Host "GUI: $output"
