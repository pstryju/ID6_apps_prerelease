# Read-only package discovery and dependency planning shared by the GUI/backend.
function Get-EvoPackageFingerprint([object[]]$Files,[object[]]$Dependencies=@()) {
    $lines=@($Files | Sort-Object {$_.name} | ForEach-Object {"$($_.sha256)  $($_.name)"})
    if($Dependencies.Count){$lines+=('dependencies '+(@($Dependencies|Sort-Object {$_.name})|ConvertTo-Json -Depth 8 -Compress))}
    return Get-BytesHash ([Text.Encoding]::UTF8.GetBytes(($lines -join "`n")+"`n"))
}

function Get-EvoLocalCatalog {
    param([ValidateSet('Legacy','Upstream','UpstreamCds','Skip')][string]$HudVariant='Legacy')
    $repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $output=Join-Path $repo 'source/native/out/dashboard'
    $sums=@{}
    $sumFile=Join-Path $output 'SHA256SUMS'
    if(Test-Path -LiteralPath $sumFile){foreach($line in [IO.File]::ReadAllLines($sumFile)){
        if($line -match '^([a-f0-9]{64})  (.+)$'){$sums[$matches[2]]=$matches[1]}
    }}
    $dependencyFile=Join-Path $PSScriptRoot 'evo-app-dependencies.json'
    $definitions=if(Test-Path -LiteralPath $dependencyFile){[IO.File]::ReadAllText($dependencyFile)|ConvertFrom-Json}else{$null}
    if($definitions -and $definitions.schema -ne 1){throw 'Unsupported dependency schema.'}
    foreach($manifest in Get-ChildItem (Join-Path $repo 'source/native/manifests') -Filter '*.manifest' | Sort-Object BaseName){
        $name=$manifest.BaseName
        if($name -notmatch '^[A-Za-z][A-Za-z0-9_]*$'){continue}
        [xml]$xml=[IO.File]::ReadAllText($manifest.FullName)
        $versionNode=$xml.SelectSingleNode('/plugin/version')
        $version=if($versionNode){$versionNode.InnerText}else{''}
        $dependency=@();$requirements=@()
        if($definitions -and $definitions.apps.PSObject.Properties.Name -contains $name){
            $definition=$definitions.apps.$name
            $dependency=@($definition.requires)
            $requirements=@($definition.external)
        }
        $reason='';$files=@();$ready=$script:EvoApps.Contains($name)
        $packageOutput=$output
        if($name -eq 'HudTest' -and $HudVariant -eq 'Skip'){$ready=$false;$reason='Wybierz wariant HUD przed aktualizacją'}
        if($name -eq 'HudTest' -and $HudVariant -in @('Upstream','UpstreamCds')){
            $packageOutput=Join-Path $output "hud-variants/$HudVariant"
            $sumsForApp=@{}
            $variantSums=Join-Path $packageOutput 'SHA256SUMS'
            if(Test-Path -LiteralPath $variantSums){foreach($line in [IO.File]::ReadAllLines($variantSums)){
                if($line -match '^([a-f0-9]{64})  (.+)$'){$sumsForApp[$matches[2]]=$matches[1]}
            }}
            $packageFolder=Join-Path $packageOutput $name
        }else{$sumsForApp=$sums;$packageFolder=Join-Path $output "candidate/$name"}
        if(-not $ready -and -not $reason){$reason='Brak lokalnego buildu dla tego HU'}
        if($ready){
            foreach($file in @(Get-EvoAppFiles $name $HudVariant)){
                $path=Join-Path $packageFolder $file
                $key="$name/$file"
                if(-not (Test-Path -LiteralPath $path -PathType Leaf)){$ready=$false;$reason="Brak pliku: $file";break}
                $hash=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
                if(-not $sumsForApp.ContainsKey($key) -or $sumsForApp[$key] -ne $hash){$ready=$false;$reason="Nieaktualne sumy: $file";break}
                $files+=@{name=$file;sha256=$hash}
            }
            $folder=$packageFolder
            if($ready -and @(Get-ChildItem -LiteralPath $folder -File).Count -ne $files.Count){$ready=$false;$reason='Nieoczekiwane pliki w paczce'}
        }
        if($requirements.Count){$ready=$false;$reason='Wymagania zewnętrzne: '+($requirements -join ', ')}
        if($ready){
            [xml]$builtManifest=[IO.File]::ReadAllText((Join-Path $packageFolder "$name.manifest"))
            $builtVersion=$builtManifest.SelectSingleNode('/plugin/version')
            $version=if($builtVersion){$builtVersion.InnerText}else{''}
        }
        $fingerprint=if($ready){Get-EvoPackageFingerprint $files $dependency}else{''}
        @{name=$name;version=$version;fingerprint=$fingerprint;ready=[bool]$ready;reason=$reason;
          dependencies=$dependency;external=$requirements;files=$files}
    }
}

function Test-EvoDependencyVersion($Installed,$Dependency) {
    foreach($field in @('minVersion','maxVersion')){
        if($Dependency.PSObject.Properties.Name -notcontains $field -or -not $Dependency.$field){continue}
        $actual=$null;$limit=$null
        if(-not [Version]::TryParse([string]$Installed.version,[ref]$actual) -or
           -not [Version]::TryParse([string]$Dependency.$field,[ref]$limit)){return $false}
        if(($field -eq 'minVersion' -and $actual -lt $limit) -or ($field -eq 'maxVersion' -and $actual -gt $limit)){return $false}
    }
    return $true
}

function Get-EvoGuiPlan([string]$Mode,[string[]]$Names,[object[]]$Catalog,[object[]]$Installed) {
    if($Mode -notin @('install','remove','updateAll')){throw 'Unknown operation.'}
    $local=@{};$remote=@{}
    foreach($app in $Catalog){$local[$app.name]=$app}
    foreach($app in $Installed){
        if($remote.ContainsKey($app.name)){throw "Niejednoznaczna instalacja: $($app.name)"}
        $remote[$app.name]=$app
    }
    $changes=[Collections.Generic.List[object]]::new();$warnings=[Collections.Generic.List[string]]::new()
    $visiting=@{};$done=@{}
    function Add-EvoPlannedApp([string]$Name,[bool]$AsDependency=$false,$Constraint=$null){
        if($done.ContainsKey($Name)){return}
        if($Name -notmatch '^[A-Za-z][A-Za-z0-9_]*$'){throw 'Invalid application name.'}
        if($visiting.ContainsKey($Name)){throw "Cykl zależności: $Name"}
        if($AsDependency -and $remote.ContainsKey($Name) -and (Test-EvoDependencyVersion $remote[$Name] $Constraint)){return}
        if(-not $local.ContainsKey($Name) -or -not $local[$Name].ready){throw "Brak kompletnej paczki: $Name"}
        if($AsDependency -and -not (Test-EvoDependencyVersion $local[$Name] $Constraint)){throw "Brak wymaganej wersji: $Name"}
        if($remote.ContainsKey($Name) -and -not $remote[$Name].writable){throw "Aplikacja systemowa: $Name"}
        if($remote.ContainsKey($Name)){
            $before=$null;$after=$null
            if([Version]::TryParse([string]$remote[$Name].version,[ref]$before) -and
               [Version]::TryParse([string]$local[$Name].version,[ref]$after) -and $after -lt $before){
                throw "Lokalna wersja $Name jest starsza od wersji na HU."
            }
        }
        $visiting[$Name]=$true
        foreach($dependency in @($local[$Name].dependencies)){
            if(-not $dependency -or -not $dependency.name){throw "Błędna zależność: $Name"}
            Add-EvoPlannedApp $dependency.name $true $dependency
        }
        $null=$visiting.Remove($Name);$done[$Name]=$true
        if(-not $remote.ContainsKey($Name) -or $remote[$Name].fingerprint -ne $local[$Name].fingerprint){
            if($remote.ContainsKey($Name) -and -not $remote[$Name].fingerprint){$warnings.Add("$Name na HU nie ma metadanych wersji; zostanie zastąpiony lokalną paczką.")}
            $kind=if($remote.ContainsKey($Name)){'update'}else{'install'}
            $changes.Add(@{name=$Name;kind=$kind;fingerprint=$local[$Name].fingerprint})
        }
    }
    if($Mode -eq 'updateAll'){
        foreach($app in $Installed){
            if(-not $app.writable){continue}
            if(-not $local.ContainsKey($app.name) -or -not $local[$app.name].ready){$warnings.Add("Pominięto $($app.name): brak gotowej paczki");continue}
            Add-EvoPlannedApp $app.name
        }
    }elseif($Mode -eq 'install'){
        if(-not $Names.Count){throw 'Wybierz aplikacje.'}
        foreach($name in $Names){Add-EvoPlannedApp $name}
    }else{
        if(-not $Names.Count){throw 'Wybierz aplikacje.'}
        foreach($name in @($Names | Select-Object -Unique)){
            if($name -notmatch '^[A-Za-z][A-Za-z0-9_]*$' -or -not $remote.ContainsKey($name) -or -not $remote[$name].writable){throw "Nie można usunąć: $name"}
            foreach($dependent in $Installed){
                if($dependent.name -in $Names){continue}
                # Installed metadata is authoritative for installed dependencies;
                # use repository declarations only for older unmarked packages.
                $deps=if($dependent.dependencyMetadata){@($dependent.dependencies)}elseif($local.ContainsKey($dependent.name)){@($local[$dependent.name].dependencies)}else{@()}
                if(@($deps | Where-Object {$_.name -eq $name}).Count){throw "$($dependent.name) wymaga $name. Zaznacz obie aplikacje do usunięcia."}
            }
            $changes.Add(@{name=$name;kind='remove';fingerprint=$remote[$name].manifestHash})
        }
    }
    $identity=@{mode=$Mode;changes=@($changes.ToArray());
        installed=@($Installed | Sort-Object {$_.name} | ForEach-Object {@{name=$_.name;fingerprint=$_.fingerprint;manifestHash=$_.manifestHash}})}
    @{mode=$Mode;changes=@($changes.ToArray());warnings=@($warnings.ToArray());
      token=(Get-BytesHash ([Text.Encoding]::UTF8.GetBytes(($identity|ConvertTo-Json -Depth 10 -Compress))))}
}
