function Get-EvoGuiInstalled {
    $inventory=Get-EvoInventory -Apps @() -IncludeMetadata
    $metadata=@{}
    foreach($match in [regex]::Matches($inventory.text,'(?ms)^EVO_METADATA_BEGIN ([^\r\n]+)\r?\n(.*?)^EVO_METADATA_END\r?$')){
        try{
            $record=$match.Groups[2].Value.Trim()|ConvertFrom-Json
            if($record.schema -eq 1){$metadata[$match.Groups[1].Value]=$record}
        }catch{Write-EvoStatus 'Pominięto nieczytelne metadane jednej aplikacji.'}
    }
    foreach($entry in $inventory.manifests){
        $nameNode=$entry.xml.SelectSingleNode('/plugin/name')
        if(-not $nameNode){continue}
        $name=$nameNode.InnerText
        if($name -notmatch '^[A-Za-z][A-Za-z0-9_]*$'){continue}
        $directory=$entry.path.Substring(0,$entry.path.LastIndexOf('/'))
        $writable=$entry.path -ceq "$script:Plugins/$name/$name.manifest"
        $versionNode=$entry.xml.SelectSingleNode('/plugin/version')
        $version=if($versionNode){$versionNode.InnerText}else{''}
        $fingerprint='';$dependencies=@();$dependencyMetadata=$false
        if($metadata.ContainsKey($directory)){
            $record=$metadata[$directory]
            if($record.name -ceq $name -and $record.fingerprint -match '^[a-f0-9]{64}$'){
                $fingerprint=$record.fingerprint;$version=[string]$record.version
                $dependencies=@($record.dependencies);$dependencyMetadata=$true
            }
        }
        @{name=$name;version=$version;fingerprint=$fingerprint;writable=[bool]$writable;
          path=$entry.path;manifestHash=$entry.sha256;dependencies=$dependencies;dependencyMetadata=$dependencyMetadata}
    }
}

function Get-EvoGuiRemoveScript([string]$Run,[object[]]$Items) {
    $helper="$Run/fileops"
    $commands=@('set -e',(Get-EvoFrameworkChecks $helper),
        "test -d '$script:Plugins' && test ! -L '$script:Plugins'",
        "mkdir -p '$Run/removed'", "mkdir '$script:Lock'",
        "trap `"'$helper' unlock '$script:Lock'`" 0", "trap 'exit 1' 1 2 15")
    foreach($item in $Items){
        if($item.name -notmatch '^[A-Za-z][A-Za-z0-9_]*$' -or $item.manifestHash -notmatch '^[a-f0-9]{64}$'){throw 'Invalid removal record.'}
        $name=$item.name
        $commands+="test -d '$script:Plugins/$name' && test ! -L '$script:Plugins/$name'"
        $commands+="test ! -e '$Run/removed/$name' && test ! -L '$Run/removed/$name'"
        $commands+="'$helper' verify '$script:Plugins/$name/$name.manifest' '$($item.manifestHash)'"
    }
    $rollback=@('set +e','failed=0')
    foreach($item in @($Items)[($Items.Count-1)..0]){
        $name=$item.name
        $rollback+="if test -d '$Run/removed/$name'; then '$helper' move '$Run/removed/$name' '$script:Plugins/$name' || failed=1; fi"
    }
    $rollback+="if test `"`$failed`" = 0; then if echo rolledback > '$Run/STATUS'; then '$helper' unlock '$script:Lock'; else echo 'Rollback status write failed; lock retained.' >&2; fi; else echo 'Removal rollback incomplete; lock retained.' >&2; fi"
    $commands+=@('rollback() {',($rollback -join "`n"),'}','trap rollback 0',"echo removing > '$Run/STATUS'")
    foreach($item in $Items){$commands+="'$helper' move '$script:Plugins/$($item.name)' '$Run/removed/$($item.name)'"}
    $commands+=@("echo removed > '$Run/STATUS'","'$helper' unlock '$script:Lock'",'trap - 0 1 2 15','echo EVO_GUI_REMOVED')
    return ($commands -join "`n")
}

function Invoke-EvoGuiRemove([string]$Head,[object[]]$Installed,[object[]]$Changes) {
    $repo=Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    $helper=Join-Path $repo 'source/native/out/dashboard/gaugedeck-fileops'
    if(-not (Test-Path -LiteralPath $helper -PathType Leaf)){throw 'Build native payload first.'}
    $runId=[DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')+'-'+[Guid]::NewGuid().ToString('N').Substring(0,12)
    $run="$script:Runs/$runId"
    $items=@(foreach($change in $Changes){$Installed | Where-Object {$_.name -ceq $change.name}})
    $receipt=@{schema=1;kind='GuiRemoval';runId=$runId;head=$Head;state='Prepared';remoteRun=$run;apps=$items}
    $receiptDirectory=Get-EvoReceiptDirectory
    $null=New-Item -ItemType Directory -Force $receiptDirectory
    $receiptFile=Join-Path $receiptDirectory "$runId.json"
    [IO.File]::WriteAllText($receiptFile,($receipt|ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
    $entries=@(@{name='receipt.json';bytes=[IO.File]::ReadAllBytes($receiptFile)},
        @{name='deploy.sh';bytes=[Text.Encoding]::UTF8.GetBytes((Get-EvoGuiRemoveScript $run $items).Replace("`r`n","`n")+"`n")})
    try{
        $result=Invoke-Evo -Command (Get-EvoBatchBootstrap $run $helper) -InputBytes (New-EvoBundle $helper $entries) -StreamText -Activity 'Usuwanie aplikacji z zachowaniem kopii'
        if($result -notmatch '(?m)^EVO_GUI_REMOVED\s*$'){throw 'Missing removal confirmation.'}
        $receipt.state='Removed'
        [IO.File]::WriteAllText($receiptFile,($receipt|ConvertTo-Json -Depth 10),[Text.UTF8Encoding]::new($false))
        Write-EvoStatus "Kopie usuniętych aplikacji: $run/removed"
        Write-EvoStatus 'Uruchom ponownie iDrive ręcznie, gdy auto stoi.'
    }catch{Write-Warning "Sprawdź STATUS w $run przed ponowieniem operacji.";throw}
}
