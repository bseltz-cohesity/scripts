# . . . . . . . . . . . . . . . . . . .
#  Re-register a Cohesity cluster with Helios
#
#  -refreshRegistration : unregister -> wait -> new claim token -> register
#  -unregister          : unregister only (and wait for removal)
#  -register            : new claim token -> register only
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
    # cluster name in Helios (required for -refreshRegistration and -unregister)
    [Parameter()][string]$clusterName,
    # direct cluster authentication (required for -refreshRegistration and -register)
    [Parameter()][string]$clusterVip,
    [Parameter()][string]$clusterUsername = 'admin',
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
$workflowCount = @($refreshRegistration, $unregister, $register | Where-Object {$_ -eq $True}).Count
if($workflowCount -ne 1){
    Write-Host "Please specify exactly one of: -refreshRegistration, -unregister, -register" -ForegroundColor Yellow
    exit 1
}
$doUnregister = $refreshRegistration -or $unregister
$doRegister = $refreshRegistration -or $register

if($doUnregister -and ! $clusterName){
    Write-Host "-clusterName is required with -refreshRegistration or -unregister" -ForegroundColor Yellow
    exit 1
}
if($doRegister -and ! $clusterVip){
    Write-Host "-clusterVip is required with -refreshRegistration or -register" -ForegroundColor Yellow
    exit 1
}

# source the cohesity-api helper code
. $(Join-Path -Path $PSScriptRoot -ChildPath cohesity-api.ps1)

# preflight: confirm we can authenticate to the cluster BEFORE we change anything
if($doRegister){
    Write-Host "Preflight: authenticating to $clusterVip..."
    apiauth -vip $clusterVip -username $clusterUsername -domain $clusterDomain -passwd $clusterPassword -apiKeyAuthentication $clusterUseApiKey.IsPresent -mfaCode $clusterMfaCode -noPromptForPassword $noPrompt -quiet
    if(!$cohesity_api.authorized){
        Write-Host "Preflight failed: not authenticated to $clusterVip. Nothing has been changed." -ForegroundColor Yellow
        exit 1
    }
    Write-Host "Preflight OK"
}

# authenticate to Helios =====================================
# (no cluster is selected, calls must go to Helios itself)
apiauth -vip $vip -username $username -domain $domain -passwd $password -apiKeyAuthentication $useApiKey -mfaCode $mfaCode -sendMfaCode $emailMfaCode -heliosAuthentication $helios -tenant $tenant -noPromptForPassword $noPrompt

# exit on failed authentication
if(!$cohesity_api.authorized){
    Write-Host "Not authenticated" -ForegroundColor Yellow
    exit 1
}
# end authentication =========================================

# unregister workflow ========================================
if($doUnregister){

    # find the cluster in Helios
    $connectedClusters = api get -mcm clusters/connectionStatus
    $thisCluster = @($connectedClusters | Where-Object {$_.name -eq $clusterName})
    if($thisCluster.Count -eq 0){
        Write-Host "Cluster $clusterName not found (or not connected) in Helios" -ForegroundColor Yellow
        exit 1
    }
    if($thisCluster.Count -gt 1){
        Write-Host "More than one cluster named $clusterName found in Helios" -ForegroundColor Yellow
        exit 1
    }
    $thisCluster = $thisCluster[0]
    $clusterId = $thisCluster.clusterId
    $clusterIncarnationId = $thisCluster.clusterIncarnationId
    if(! $clusterId -or ! $clusterIncarnationId){
        Write-Host "Could not determine clusterId / clusterIncarnationId for $clusterName" -ForegroundColor Yellow
        exit 1
    }

    # unregister the cluster
    Write-Host "Unregistering $clusterName ($clusterId) from $vip..."
    $unregisterParams = @{
        'clusterUids' = @(
            @{
                'clusterId' = $clusterId;
                'clusterIncarnationId' = $clusterIncarnationId
            }
        )
    }
    $null = api post mcm/clusters/registrations $unregisterParams
    if($cohesity_api.last_api_error -ne 'OK'){
        Write-Host "Unregister failed: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
        exit 1
    }

    # wait for the cluster to disappear from Helios
    Write-Host "Waiting for $clusterName to disappear from Helios..."
    $waitStart = Get-Date
    $gone = $False
    while($True){
        $status = api get -mcm clusters/connectionStatus -quiet
        if($cohesity_api.last_api_error -eq 'OK'){
            if(! (@($status) | Where-Object {$_.clusterId -eq $clusterId})){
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
        Write-Host "Timed out after $timeoutSeconds seconds waiting for $clusterName to be removed from Helios" -ForegroundColor Yellow
        exit 1
    }
    Write-Host "$clusterName is no longer registered" -ForegroundColor Green
}

# register workflow ==========================================
if($doRegister){

    # generate a new claim token (expires in 15 minutes)
    if(! $tokenName){
        if($clusterName){
            $tokenName = "$clusterName $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
        }else{
            $tokenName = "$clusterVip $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
        }
    }
    $claim = api post -v2 mcm/claim-tokens @{'name' = $tokenName; 'clusterProvider' = 'kMCMCohesity'}
    if(! $claim -or ! $claim.token){
        Write-Host "Failed to create claim token: $($cohesity_api.last_api_error)" -ForegroundColor Yellow
        if($refreshRegistration){
            Write-Host "The cluster is currently UNREGISTERED. Re-run with -register to finish." -ForegroundColor Yellow
        }
        exit 1
    }
    $registrationToken = $claim.token

    # authenticate directly to the cluster
    # (authenticate again: the Helios session replaced the preflight session)
    apiauth -vip $clusterVip -username $clusterUsername -domain $clusterDomain -passwd $clusterPassword -apiKeyAuthentication $clusterUseApiKey.IsPresent -mfaCode $clusterMfaCode -noPromptForPassword $noPrompt
    if(!$cohesity_api.authorized){
        Write-Host "Not authenticated to $clusterVip" -ForegroundColor Yellow
        Write-Host "Claim token (expires in 15 minutes):`n$registrationToken" -ForegroundColor Yellow
        exit 1
    }

    # join Helios using the claim token
    # retry while the cluster still reports that it is registered
    # (Helios may list the cluster as removed before the cluster is ready to register again)
    # after an unregister, give the cluster time to settle before the first attempt
    if($doUnregister){
        Write-Host "Waiting $pollSeconds seconds before registering..."
        Start-Sleep -Seconds $pollSeconds
    }
    Write-Host "Registering $clusterVip to Helios..."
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
        exit 1
    }
    Write-Host "Registration submitted to Helios" -ForegroundColor Green
}
exit 0
