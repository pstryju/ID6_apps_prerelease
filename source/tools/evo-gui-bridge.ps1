# JSON request on stdin; exactly one JSON response on stdout. Logs use stderr.
$ErrorActionPreference='Stop'
$env:EVO_GUI_PROGRESS='1'
[Console]::InputEncoding=[Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding=[Text.UTF8Encoding]::new($false)
try{
    $request=[Console]::In.ReadToEnd()|ConvertFrom-Json
    . "$PSScriptRoot/EvoDeploy.ps1"
    . "$PSScriptRoot/EvoApps.ps1"
    . "$PSScriptRoot/EvoBatch.ps1"
    . "$PSScriptRoot/EvoAppCatalog.ps1"
    . "$PSScriptRoot/EvoGuiBackend.ps1"
    function Write-EvoStatus([string]$Message){[Console]::Error.WriteLine(('[{0}] {1}' -f [DateTime]::Now.ToString('HH:mm:ss'),$Message))}
    $hudVariant=if($request.PSObject.Properties.Name -contains 'hudVariant'){$request.hudVariant}else{'Skip'}
    $catalog=@(Get-EvoLocalCatalog -HudVariant $hudVariant)
    $response=@{ok=$true;catalog=$catalog;installed=@();plan=$null}
    if($request.operation -ne 'local'){
        $password=if($request.password){ConvertTo-SecureString -String $request.password -AsPlainText -Force}else{$null}
        $request.password=$null
        Initialize-EvoConnection -Head $request.head -Password $password
        $installed=@(Get-EvoGuiInstalled)
        $response.installed=$installed
        if($request.operation -in @('plan','apply')){
            $plan=Get-EvoGuiPlan -Mode $request.mode -Names @($request.names) -Catalog $catalog -Installed $installed
            $binding=@($plan.token,$request.head,$request.gateway,$request.engineProfile,$hudVariant) -join "`n"
            $plan.token=Get-BytesHash ([Text.Encoding]::UTF8.GetBytes($binding))
            $response.plan=$plan
            if($request.operation -eq 'apply'){
                if(-not $request.parked){throw 'Potwierdź postój i włączone iDrive.'}
                if($request.token -cne $plan.token){throw 'Stan HU lub paczek zmienił się. Odśwież plan i zatwierdź ponownie.'}
                if(-not @($plan.changes).Count){throw 'Brak zmian do wykonania.'}
                if($request.mode -eq 'remove'){
                    Invoke-EvoGuiRemove -Head $request.head -Installed $installed -Changes @($plan.changes)
                }else{
                    # Preserve the existing verified deployment pipeline, with no GUI prompts.
                    & "$PSScriptRoot/install-dashboard.ps1" -Head $request.head -Apps @($plan.changes|ForEach-Object {$_.name}) `
                        -Password $password -Parked -Gateway $request.gateway -EngineProfile $request.engineProfile `
                        -HudVariant $(if($hudVariant -eq 'Skip'){'Legacy'}else{$hudVariant}) `
                        -DisplayWidth 1280 -DisplayHeight 480 *>&1 | ForEach-Object {[Console]::Error.WriteLine([string]$_)}
                }
                $response.installed=@(Get-EvoGuiInstalled)
            }
        }elseif($request.operation -ne 'scan'){throw 'Unknown operation.'}
    }
    [Console]::Out.WriteLine(($response|ConvertTo-Json -Depth 15 -Compress))
}catch{
    [Console]::Out.WriteLine((@{ok=$false;error=$_.Exception.Message}|ConvertTo-Json -Compress))
    exit 1
}
