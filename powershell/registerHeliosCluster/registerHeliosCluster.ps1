# . . . . . . . . . . . . . . . . . . .
#  Re-register one or more Cohesity clusters with Helios
#
#  -refreshRegistration : unregister -> wait -> new claim token -> register
#  -unregister          : unregister only (and wait for removal)
#  -register            : new claim token -> register only
#  -listClusters        : list the clusters registered in Helios
#  -disconnectedClusters: list only the clusters that are not connected
#  -validateClusters    : test the connection to each connected cluster
#  -invalidClusters     : list only the clusters that fail validation
#  -buildCSV            : write a CSV file of the invalid clusters (for -csvFile)
#
#  Use -clusterName / -clusterVip for one cluster, or -csvFile for many
# . . . . . . . . . . . . . . . . . . .

# process commandline arguments
[CmdletBinding()]
param (
    # Helios authentication
    [Parameter()][string]$vip='helios.cohesity.com',
    [Parameter()][string]$username = 'helios',
    [Parameter()][string]$domain = 'local',
    [Parameter()][string]$tenant,
    [Parameter()][switch]$useApiKey,
    [Parameter()][string]$password,
    [Parameter()][switch]$noPrompt,
    [Parameter()][switch]$helios,
    [Parameter()][string]$mfaCode,
    [Parameter()][switch]$emailMfaCode,
    # workflow (choose one)
    [Parameter()][switch]$refreshRegistration,
    [Parameter()][switch]$unregister,
    [Parameter()][switch]$register,
    [Parameter()][switch]$listClusters,
    [Parameter()][switch]$disconnectedClusters,
    [Parameter()][switch]$validateClusters,
    [Parameter()][switch]$invalidClusters,
    [Parameter()][switch]$buildCSV,
    # one cluster: name in Helios (required for -refreshRegistration and -unregister)
    [Parameter()][string]$clusterName,
    # one cluster: direct connection (required for -refreshRegistration and -register)
    [Parameter()][string]$clusterVip,
    # many clusters: CSV with columns clusterName, clusterVip
    # (with -buildCSV: the CSV file to create, default is invalidClusters.csv)
    # (optional columns: clusterUsername, clusterDomain, clusterUseApiKey)
    [Parameter()][string]$csvFile,
    # direct cluster authentication (defaults for all clusters)
    [Parameter()][string]$clusterUsername,
    [Parameter()][string]$clusterDomain = 'local',
    [Parameter()][string]$clusterPassword,
    [Parameter()][switch]$clusterUseApiKey,
    [Parameter()][string]$clusterMfaCode,
    # behavior
    [Parameter()][string]$tokenName,
    [Parameter()][int]$pollSeconds = 15,
    [Parameter()][int]$timeoutSeconds = 900,
    [Parameter()][int]$registerRetrySeconds = 300
)

# validate workflow selection
$workflowCount = @($refreshRegistration, $unregister, $register, $listClusters, $disconnectedClusters, $validateClusters, $invalidClusters, $buildCSV | Where-Object {$_ -eq $True}).Count
if($workflowCount -ne 1){
    Write-Host "Please specify exactly one of: -refreshRegistration, -unregister, -register, -listClusters, -disconnectedClusters, -validateClusters, -invalidClusters, -buildCSV" -ForegroundColor Yellow
    exit 1
}
$doUnregister = $refreshRegistration -or $unregister
$doRegister = $refreshRegistration -or $register

# source the cohesity-api helper code
. $(Join-Path -Path $PSScriptRoot -ChildPath cohesity-api.ps1)

# authenticate to a cluster, directly
function connectToCluster($target, [switch]$quiet){
    $null = apiauth -vip $target.Vip -username $target.Username -domain $target.Domain -passwd $clusterPassword -apiKeyAuthentication $target.UseApiKey -mfaCode $clusterMfaCode -noPromptForPassword $noPrompt -quiet:$quiet
    return ($cohesity_api.authorized -eq $True)
}

# authenticate to Helios
# (no cluster is selected, calls must go to Helios itself)
function connectToHelios(){
    $null = apiauth -vip $vip -username $username -domain $domain -passwd $password -apiKeyAuthentication $useApiKey -mfaCode $mfaCode -sendMfaCode $emailMfaCode -heliosAuthentication $helios -tenant $tenant -noPromptForPassword $noPrompt
    return ($cohesity_api.authorized -eq $True)
}

# list clusters workflow ====================================
if($listClusters -or $disconnectedClusters){
    if(! (connectToHelios)){
        Write-Host "Not authenticated" -ForegroundColor Yellow
        exit 1
    }
    $allClusters = @(api get -mcm clusters/connectionStatus)
    if($cohesity_api.last_api_error -ne 'OK'){
        Write-Host "Unable to get cluster list from Helios: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
        exit 1
    }
    $allClusters = @($allClusters | Where-Object {$_})
    if($allClusters.Count -eq 0){
        Write-Host "No clusters are registered in Helios"
        exit 0
    }
    if($disconnectedClusters){
        $allClusters = @($allClusters | Where-Object {$_.connectedToCluster -ne $True})
        if($allClusters.Count -eq 0){
            Write-Host "No disconnected clusters"
            exit 0
        }
    }
    $allClusters | Sort-Object -Property name | ForEach-Object {
        $thisStatus = 'Not connected'
        if($_.connectedToCluster -eq $True){
            $thisStatus = 'Connected'
        }
        [PSCustomObject]@{
            'Cluster Name' = $_.name;
            'Cluster Id' = $_.clusterId;
            'Status' = $thisStatus;
            'Version' = $_.softwareVersion
        }
    } | Format-Table -AutoSize
    if($disconnectedClusters){
        Write-Host "$($allClusters.Count) disconnected cluster(s)"
    }else{
        $connectedCount = @($allClusters | Where-Object {$_.connectedToCluster -eq $True}).Count
        Write-Host "$($allClusters.Count) cluster(s) registered, $connectedCount connected"
    }
    exit 0
}

# validate clusters workflow ================================
if($validateClusters -or $invalidClusters -or $buildCSV){
    if(! (connectToHelios)){
        Write-Host "Not authenticated" -ForegroundColor Yellow
        exit 1
    }
    $allClusters = @(api get -mcm clusters/connectionStatus)
    if($cohesity_api.last_api_error -ne 'OK'){
        Write-Host "Unable to get cluster list from Helios: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
        exit 1
    }
    $allClusters = @($allClusters | Where-Object {$_} | Sort-Object -Property name)
    if($allClusters.Count -eq 0){
        Write-Host "No clusters are registered in Helios"
        exit 0
    }
    $validation = @()
    foreach($thisCluster in $allClusters){
        if($thisCluster.connectedToCluster -ne $True){
            $validation += [PSCustomObject]@{
                'Cluster Name' = $thisCluster.name;
                'Result' = 'Not connected';
                'Detail' = ''
            }
            continue
        }
        Write-Host "Validating $($thisCluster.name)..."
        $null = heliosCluster $thisCluster.name
        $null = api get cluster -quiet
        $thisError = "$($cohesity_api.last_api_error)"
        if($thisError -eq 'OK'){
            $thisResult = 'Valid'
            $thisDetail = ''
        }else{
            $thisResult = 'FAILED'
            $thisDetail = $thisError
            if($thisError.Contains('"message":')){
                try{
                    $thisDetail = (ConvertFrom-Json $thisError).message
                }catch{
                    $thisDetail = $thisError
                }
            }
        }
        $validation += [PSCustomObject]@{
            'Cluster Name' = $thisCluster.name;
            'Result' = $thisResult;
            'Detail' = $thisDetail
        }
    }
    Write-Host ""
    if($buildCSV){
        $invalid = @($validation | Where-Object {$_.Result -eq 'FAILED'})
        if($invalid.Count -eq 0){
            Write-Host "No invalid clusters, no CSV file created"
            exit 0
        }
        $invalid | Format-Table -AutoSize -Wrap

        # clear the selected cluster, the next call goes to Helios itself
        $null = heliosCluster -
        $info = api get -mcmv2 cluster-mgmt/info
        if($cohesity_api.last_api_error -ne 'OK' -or ! $info){
            Write-Host "Unable to get cluster addresses from Helios: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
            exit 1
        }
        $invalidNames = @($invalid | ForEach-Object {$_.'Cluster Name'})
        $csvRows = @()
        foreach($thisCluster in @($allClusters | Where-Object {$_.name -in $invalidNames})){
            $thisInfo = @($info.cohesityClusters | Where-Object {$_.clusterId -eq $thisCluster.clusterId})
            $thisVip = ''
            if($thisInfo.Count -gt 0 -and $thisInfo[0].nodeIps){
                $thisVip = @($thisInfo[0].nodeIps)[0]
            }else{
                Write-Host "No IP address found for $($thisCluster.name), please fill in clusterVip" -ForegroundColor Yellow
            }
            $csvRows += [PSCustomObject]@{
                'clusterName' = $thisCluster.name;
                'clusterVip' = $thisVip;
                'clusterUsername' = "$clusterUsername"
            }
        }
        $outFile = $csvFile
        if(! $outFile){
            $outFile = 'invalidClusters.csv'
        }
        try{
            $csvRows | Export-Csv -Path $outFile -NoTypeInformation -Encoding UTF8
        }catch{
            Write-Host "Unable to write $($outFile): $($_)" -ForegroundColor Yellow
            exit 1
        }
        Write-Host "$($csvRows.Count) invalid cluster(s) written to $((Resolve-Path $outFile).Path)"
        exit 0
    }
    if($invalidClusters){
        $invalid = @($validation | Where-Object {$_.Result -eq 'FAILED'})
        if($invalid.Count -eq 0){
            Write-Host "No invalid clusters"
            exit 0
        }
        $invalid | Format-Table -AutoSize -Wrap
        Write-Host "$($invalid.Count) invalid cluster(s)"
        exit 1
    }
    $validation | Format-Table -AutoSize -Wrap
    $validCount = @($validation | Where-Object {$_.Result -eq 'Valid'}).Count
    $failedCount = @($validation | Where-Object {$_.Result -eq 'FAILED'}).Count
    $notConnectedCount = @($validation | Where-Object {$_.Result -eq 'Not connected'}).Count
    Write-Host "$validCount valid, $failedCount failed, $notConnectedCount not connected (not tested)"
    if($failedCount -gt 0){
        exit 1
    }
    exit 0
}

# build the list of clusters to process ======================
$targets = @()
$results = @()

function addResult($name, $status){
    $script:results += [PSCustomObject]@{
        'Cluster' = $name;
        'Result' = $status
    }
}

function parseBool($value){
    return ("$value".Trim().ToLower() -in @('true', 'yes', 'y', '1'))
}

if($csvFile){
    if($clusterName -or $clusterVip){
        Write-Host "Use either -csvFile or -clusterName/-clusterVip, not both" -ForegroundColor Yellow
        exit 1
    }
    if(! (Test-Path -Path $csvFile -PathType Leaf)){
        Write-Host "CSV file $csvFile not found" -ForegroundColor Yellow
        exit 1
    }
    $rows = @(Import-Csv -Path $csvFile)
    if($rows.Count -eq 0){
        Write-Host "CSV file $csvFile contains no rows" -ForegroundColor Yellow
        exit 1
    }
    $columns = @($rows[0].PSObject.Properties.Name)
    if($doUnregister -and 'clusterName' -notin $columns){
        Write-Host "CSV file must have a clusterName column" -ForegroundColor Yellow
        exit 1
    }
    if($doRegister -and 'clusterVip' -notin $columns){
        Write-Host "CSV file must have a clusterVip column" -ForegroundColor Yellow
        exit 1
    }
    $rowNumber = 1
    foreach($row in $rows){
        $rowNumber += 1
        $rowName = "$($row.clusterName)".Trim()
        $rowVip = "$($row.clusterVip)".Trim()
        $label = $rowName
        if(! $label){ $label = $rowVip }
        if(! $label){ $label = "CSV row $rowNumber" }
        if($doUnregister -and ! $rowName){
            addResult $label 'skipped: clusterName is empty'
            continue
        }
        if($doRegister -and ! $rowVip){
            addResult $label 'skipped: clusterVip is empty'
            continue
        }
        $rowUsername = $clusterUsername
        if("$($row.clusterUsername)".Trim()){ $rowUsername = "$($row.clusterUsername)".Trim() }
        $rowDomain = $clusterDomain
        if("$($row.clusterDomain)".Trim()){ $rowDomain = "$($row.clusterDomain)".Trim() }
        if($doRegister -and ! $rowUsername){
            addResult $label 'skipped: no cluster username (add a clusterUsername column or use -clusterUsername)'
            continue
        }
        $rowUseApiKey = $clusterUseApiKey.IsPresent
        if("$($row.clusterUseApiKey)".Trim()){ $rowUseApiKey = parseBool $row.clusterUseApiKey }
        $targets += [PSCustomObject]@{
            'Name' = $rowName;
            'Label' = $label;
            'Vip' = $rowVip;
            'Username' = $rowUsername;
            'Domain' = $rowDomain;
            'UseApiKey' = $rowUseApiKey
        }
    }
}else{
    if($doUnregister -and ! $clusterName){
        Write-Host "-clusterName is required with -refreshRegistration or -unregister" -ForegroundColor Yellow
        exit 1
    }
    if($doRegister -and ! $clusterVip){
        Write-Host "-clusterVip is required with -refreshRegistration or -register" -ForegroundColor Yellow
        exit 1
    }
    if($doRegister -and ! $clusterUsername){
        Write-Host "-clusterUsername is required with -refreshRegistration or -register" -ForegroundColor Yellow
        exit 1
    }
    $label = $clusterName
    if(! $label){ $label = $clusterVip }
    $targets += [PSCustomObject]@{
        'Name' = $clusterName;
        'Label' = $label;
        'Vip' = $clusterVip;
        'Username' = $clusterUsername;
        'Domain' = $clusterDomain;
        'UseApiKey' = $clusterUseApiKey.IsPresent
    }
}

# process one cluster, returns 'OK' or a failure message =====
function processCluster($target){

    $thisName = $target.Name

    # authenticate to Helios
    if(! (connectToHelios)){
        return 'failed: not authenticated to Helios'
    }

    # unregister workflow ====================================
    if($doUnregister){

        # find the cluster in Helios
        $connectedClusters = api get -mcm clusters/connectionStatus
        $thisCluster = @($connectedClusters | Where-Object {$_.name -eq $thisName})
        if($thisCluster.Count -eq 0){
            Write-Host "Cluster $thisName not found (or not connected) in Helios" -ForegroundColor Yellow
            return 'failed: not found (or not connected) in Helios'
        }
        if($thisCluster.Count -gt 1){
            Write-Host "More than one cluster named $thisName found in Helios" -ForegroundColor Yellow
            return 'failed: more than one cluster with this name in Helios'
        }
        $thisCluster = $thisCluster[0]
        $thisClusterId = $thisCluster.clusterId
        $thisIncarnationId = $thisCluster.clusterIncarnationId
        if(! $thisClusterId -or ! $thisIncarnationId){
            Write-Host "Could not determine clusterId / clusterIncarnationId for $thisName" -ForegroundColor Yellow
            return 'failed: could not determine clusterId / clusterIncarnationId'
        }

        # unregister the cluster
        Write-Host "Unregistering $thisName ($thisClusterId) from $vip..."
        $unregisterParams = @{
            'clusterUids' = @(
                @{
                    'clusterId' = $thisClusterId;
                    'clusterIncarnationId' = $thisIncarnationId
                }
            )
        }
        $unregisterResult = api post mcm/clusters/registrations $unregisterParams
        if($cohesity_api.last_api_error -ne 'OK'){
            Write-Host "Unregister failed: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
            return "failed: unregister failed ($($cohesity_api.last_api_error))"
        }
        # Helios can accept the request but refuse the unregister (for example, the cluster is in a quorum)
        if(@($unregisterResult.failedClusterIds).Count -gt 0 -and $null -ne $unregisterResult.failedClusterIds){
            $unregisterError = $unregisterResult.quorumErrorMessage
            if(! $unregisterError){
                $unregisterError = 'Helios could not unregister the cluster'
            }
            Write-Host "Unregister failed: $unregisterError" -ForegroundColor Yellow
            Write-Host "$thisName is still registered" -ForegroundColor Yellow
            return "failed: unregister failed ($unregisterError)"
        }

        # wait for the cluster to disappear from Helios
        Write-Host "Waiting for $thisName to disappear from Helios..."
        $waitStart = Get-Date
        $gone = $False
        while($True){
            $status = api get -mcm clusters/connectionStatus -quiet
            if($cohesity_api.last_api_error -eq 'OK'){
                if(! (@($status) | Where-Object {$_.clusterId -eq $thisClusterId})){
                    $gone = $True
                    break
                }
            }
            if(((Get-Date) - $waitStart).TotalSeconds -ge $timeoutSeconds){
                break
            }
            Start-Sleep -Seconds $pollSeconds
        }
        if(! $gone){
            Write-Host "Timed out after $timeoutSeconds seconds waiting for $thisName to be removed from Helios" -ForegroundColor Yellow
            return 'failed: timed out waiting for removal from Helios (unregister was requested)'
        }
        Write-Host "$thisName is no longer registered" -ForegroundColor Green
    }

    # register workflow ======================================
    if($doRegister){

        # generate a new claim token (expires in 15 minutes)
        $thisTokenName = $tokenName
        if(! $thisTokenName){
            $thisTokenName = "$($target.Label) $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
        }
        $claim = api post -v2 mcm/claim-tokens @{'name' = $thisTokenName; 'clusterProvider' = 'kMCMCohesity'}
        if(! $claim -or ! $claim.token){
            Write-Host "Failed to create claim token: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
            if($refreshRegistration){
                Write-Host "$thisName is currently UNREGISTERED. Re-run with -register to finish." -ForegroundColor Yellow
                return 'failed: claim token not created, cluster is UNREGISTERED (re-run with -register)'
            }
            return 'failed: claim token not created'
        }
        $registrationToken = $claim.token

        # authenticate directly to the cluster
        # (authenticate again: the Helios session replaced the preflight session)
        if(! (connectToCluster $target)){
            Write-Host "Not authenticated to $($target.Vip)" -ForegroundColor Yellow
            Write-Host "Claim token (expires in 15 minutes):`n$registrationToken" -ForegroundColor Yellow
            if($doUnregister){
                return 'failed: not authenticated to cluster, cluster is UNREGISTERED (re-run with -register)'
            }
            return 'failed: not authenticated to cluster'
        }

        # after an unregister, give the cluster time to settle before the first attempt
        if($doUnregister){
            Write-Host "Waiting $pollSeconds seconds before registering..."
            Start-Sleep -Seconds $pollSeconds
        }
        Write-Host "Registering $($target.Vip) to Helios..."

        # retry while the cluster still reports that it is registered
        # (Helios may list the cluster as removed before the cluster is ready to register again)
        $registerStart = Get-Date
        while($True){
            $null = api post -v2 helios-registration @{'registrationToken' = $registrationToken} -quiet
            $registerError = $cohesity_api.last_api_error
            if($registerError -eq 'OK'){
                break
            }
            if($registerError -match 'already registered' -and ((Get-Date) - $registerStart).TotalSeconds -lt $registerRetrySeconds){
                Write-Host "Cluster still reports that it is registered, retrying in $pollSeconds seconds..."
                Start-Sleep -Seconds $pollSeconds
                continue
            }
            break
        }
        if($registerError -ne 'OK'){
            if($registerError.Contains('"message":')){
                $registerError = (ConvertFrom-Json $registerError).message
            }
            Write-Host "Registration failed: $registerError" -ForegroundColor Yellow
            Write-Host "Claim token (expires in 15 minutes):`n$registrationToken" -ForegroundColor Yellow
            if($doUnregister){
                return "failed: registration failed, cluster is UNREGISTERED (re-run with -register): $registerError"
            }
            return "failed: registration failed: $registerError"
        }
        Write-Host "Registration submitted to Helios" -ForegroundColor Green
    }
    return 'OK'
}

# preflight: confirm we can authenticate to every cluster BEFORE we change anything
$readyTargets = @()
if($doRegister){
    foreach($target in $targets){
        Write-Host "Preflight: authenticating to $($target.Vip)..."
        if(connectToCluster $target -quiet){
            $readyTargets += $target
        }else{
            Write-Host "Preflight failed: not authenticated to $($target.Vip). Nothing has been changed for $($target.Label)." -ForegroundColor Yellow
            addResult $target.Label 'skipped: preflight failed (nothing changed)'
        }
    }
    if($readyTargets.Count -gt 0){
        Write-Host "Preflight OK for $($readyTargets.Count) of $($targets.Count) cluster(s)"
    }
}else{
    $readyTargets = $targets
}

# process each cluster
foreach($target in $readyTargets){
    Write-Host "`n=== $($target.Label) ===" -ForegroundColor Cyan
    $status = @(processCluster $target)[-1]
    addResult $target.Label $status
}

# summary ====================================================
if($results.Count -gt 1){
    Write-Host "`nSummary:"
    $results | Format-Table -AutoSize -Wrap
}
if(@($results | Where-Object {$_.Result -ne 'OK'}).Count -gt 0){
    exit 1
}
exit 0
