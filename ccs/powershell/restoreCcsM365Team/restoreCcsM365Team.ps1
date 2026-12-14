# process commandline arguments
[CmdletBinding()]
param (
    [Parameter()][string]$username = 'DMaaS',
    [Parameter()][array]$teamName,  # optional names of mailboxes protect
    [Parameter()][string]$teamList = '',  # optional textfile of mailboxes to protect
    [Parameter()][datetime]$recoverDate,
    [Parameter()][string]$targetSource,
    [Parameter()][string]$targetTeam,
    [Parameter(Mandatory=$True)][string]$source,
    [Parameter()][int]$pageSize = 1000,
    [Parameter(Mandatory=$True)][string]$region,
    [Parameter()][switch]$wait,  # wait for restores to complete and report final status
    [Parameter()][int]$pollSeconds = 30,  # seconds between status checks when using -wait
    [Parameter()][string]$outFile = ''  # path of CSV report (default: restoreCcsM365Team-<date>.csv)
)


# gather list from command line params and file
function gatherList($Param=$null, $FilePath=$null, $Required=$True, $Name='items'){
    $items = @()
    if($Param){
        $Param | ForEach-Object {$items += $_}
    }
    if($FilePath){
        if(Test-Path -Path $FilePath -PathType Leaf){
            Get-Content $FilePath | ForEach-Object {$items += [string]$_}
        }else{
            Write-Host "Text file $FilePath not found!" -ForegroundColor Yellow
            exit
        }
    }
    if($Required -eq $True -and $items.Count -eq 0){
        Write-Host "No $Name specified" -ForegroundColor Yellow
        exit
    }
    return ($items | Sort-Object -Unique)
}


$objectNames = @(gatherList -Param $teamName -FilePath $teamList -Name 'teams' -Required $True)

# source the cohesity-api helper code
. $(Join-Path -Path $PSScriptRoot -ChildPath cohesity-api.ps1)

# authenticate
apiauth -username $username

if(!$cohesity_api.authorized){
    Write-Host "Not authenticated" -ForegroundColor Yellow
    exit 1
}

$sessionUser = api get sessionUser
$tenantId = $sessionUser.profiles[0].tenantId
# $regions = api get -mcmv2 dms/tenants/regions?tenantId=$tenantId
# $regionList = $regions.tenantRegionInfoList.regionId -join ','
$regionList = @($region)
$selectedRegion = $null
$selectedRegionObject = $null
$targetTeamName = $null
$targetTeamId = $null
$targetParentId = $null

# CSV report file
if(! $outFile){
    $outFile = "restoreCcsM365Team-$(Get-Date -UFormat '%Y-%m-%d_%H-%M-%S').csv"
}

# report rows (one per team searched for or restored)
$report = @()
# restores submitted and still being tracked (one recovery per team)
$pendingRestores = @()

# terminal recovery states
$finishedStates = @('Canceled', 'Succeeded', 'SucceededWithWarning', 'Failed', 'Missed', 'Skipped', 'Partial')

function addReportRow($team, $status, $errorMessage=''){
    $script:report += [PSCustomObject]@{
        'TeamName'     = [string]$team
        'Status'       = [string]$status
        'ErrorMessage' = [string]$errorMessage
    }
}

function getRecoveryMessages($recoveryTask){
    $msgs = @()
    if($recoveryTask.PSObject.Properties['errorMessages'] -and $recoveryTask.errorMessages){
        $msgs += @($recoveryTask.errorMessages)
    }
    # include general messages for anything other than a clean success (e.g. warnings)
    if($recoveryTask.status -ne 'Succeeded' -and $recoveryTask.PSObject.Properties['messages'] -and $recoveryTask.messages){
        $msgs += @($recoveryTask.messages)
    }
    return (($msgs | Where-Object {$_}) -join '; ')
}

foreach($objName in $objectNames){
    $search = api get -v2 "data-protect/search/objects?searchString=$objName&regionIds=$regionList&o365ObjectTypes=kTeam&isProtected=true&environments=kO365&includeTenants=true&count=$pageSize"
    $exactMatch = $search.objects | Where-Object name -eq $objName
    $exactMatch = $exactMatch | Where-Object {$_.sourceInfo.name -eq $source}
    if(! $exactMatch){
        Write-Host "$objName not found" -ForegroundColor Yellow
        addReportRow $objName 'Not Found' 'Team not found (check name, -source and -region)'
    }else{
        $x = 0
        foreach($result in $exactMatch | Where-Object {$_.name -eq $objName}){
            $x += 1
            $thisName = $result.name
            $trackedBefore = $report.Count + $pendingRestores.Count
            foreach($objectProtectionInfo in $result.objectProtectionInfos | Where-Object {$_.regionId -eq $region}){
                $snapshotId = $null
                if($targetParentId -eq $null){
                    $targetParentId = $objectProtectionInfo.sourceId
                }
                $objectId = $objectProtectionInfo.objectId
                $objectRegionId = $objectProtectionInfo.regionId
                if($selectedRegion -eq $null){
                    $selectedRegion = $objectRegionId
                    $selectedRegionObject = $objName
                    if($targetSource -or $targetTeam){
                        if($targetSource){
                            $rootSource = api get "protectionSources/rootNodes?environments=kO365" -region $objectRegionId | Where-Object {$_.protectionSource.name -eq $targetSource}
                            if(!$rootSource){
                                Write-Host "$targetSource not found" -ForegroundColor Yellow
                                exit
                            }
                            $targetParentId = $rootSource[0].protectionSource.id
                        }
                        if($targetTeam){
                            $targetSearch = api get -v2 "data-protect/search/objects?sourceIds=$targetParentId&searchString=$targetTeam&o365ObjectTypes=kTeam&includeTenants=true&environments=kO365" -region $objectRegionId # &regionIds=$region"
                            $targetObject = $targetSearch.objects | Where-Object {$_.name -eq $targetTeam}
                            if(! $targetObject){
                                Write-Host "Target Team $targetTeam not found" -ForegroundColor Yellow
                                exit 1
                            }else{
                                $targetOPI = $targetObject[0].objectProtectionInfos | Where-Object {$_.regionId -eq $region}
                            }
                        }
                    }

                }else{
                    if($objectRegionId -ne $selectedRegion){
                        Write-Host "$objName is in a different region than $selectedRegionObject and must be restored separately" -ForegroundColor Yellow
                        addReportRow $thisName 'Skipped' "In a different region ($objectRegionId) than $selectedRegionObject ($selectedRegion) and must be restored separately"
                        continue
                    }
                }
                $snapshots = api get -v2 "data-protect/objects/$objectId/snapshots" -region $objectRegionId
                $snapshots = @($snapshots.snapshots | Sort-Object -Property runStartTimeUsecs -Descending)
                if($snapshots.Count -gt 0){
                    if($recoverDate){
                        $recoverDateUsecs = dateToUsecs ($recoverDate.AddMinutes(1))
                    
                        $snapshots = @($snapshots | Where-Object runStartTimeUsecs -lt $recoverDateUsecs)
                        if($snapshots.Count -gt 0){
                            $snapshot = $snapshots[0]
                            $snapshotId = $snapshot.id
                        }else{
                            Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
                            addReportRow $thisName 'No Snapshot Available' "No snapshots found on or before $recoverDate"
                            continue
                        }
                    }else{
                        $snapshot = $snapshots[0]
                        $snapshotId = $snapshot.id
                    }
                    $dateString = Get-Date -UFormat '%b_%d_%Y_%H-%M%p'
                    $restoreParams = @{
                        "name" = "Recover_teams_$dateString";
                        "snapshotEnvironment" = "kO365";
                        "office365Params" = @{
                            "recoveryAction" = "RecoverMsTeam";
                            "recoverMsTeamParams" = @{
                                "continueOnError" = $true;
                                "objects" = @(
                                    @{
                                        "recoverObject" = @{
                                            "snapshotId" = $snapshotId
                                        };
                                        "msTeamParam" = @{
                                            "recoverEntireMsTeam" = $true;
                                            "channelParams" = @()
                                        }
                                    }
                                );
                                "restoreOriginalOwners" = $true;
                                "targetTeamOwner" = $null;
                                "restoreToOriginal" = $true
                            }
                        }
                    }

                    if($targetSource -or $targetTeam){
                        $restoreParams.office365Params.recoverMsTeamParams.restoreToOriginal = $false
                        $restoreParams.office365Params.recoverMsTeamParams['shouldRestoreStandardMetadataFields'] = $false
                        if($targetSource){
                            $restoreParams.office365Params.recoverMsTeamParams['targetDomainObjectId'] = @{
                                "id" = [int64]$targetParentId
                            }
                        }
                        if($targetTeam){
                            $restoreParams.office365Params.recoverMsTeamParams['targetTeamName'] = $null
                            $restoreParams.office365Params.recoverMsTeamParams['createNewTeam'] = $false
                            $restoreParams.office365Params.recoverMsTeamParams['targetMsTeamParam'] = @{
                                "targetTeam" = @{
                                    "id" = $targetOPI.objectId;
                                    "name" = $targetObject[0].name;
                                    "primarySMTPAddress" = $targetObject[0].o365Params.primarySMTPAddress
                                };
                                "parentSourceId" = $targetParentId;
                                "targetTeamsChannelParam" = @{
                                    "createNewChannel" = $false;
                                    "channelOwners" = @(
                                        $null
                                    )
                                }
                            }
                        }
                    }
                    Write-Host "Restoring $objName"
                    $recovery = api post -v2 "data-protect/recoveries" $restoreParams -region $objectRegionId
                    if($recovery -and $recovery.id){
                        if($wait){
                            $pendingRestores += [PSCustomObject]@{
                                'TeamName'   = $thisName
                                'RecoveryId' = $recovery.id
                                'RegionId'   = $objectRegionId
                                'Failures'   = 0
                            }
                        }else{
                            addReportRow $thisName 'Submitted' ''
                        }
                    }else{
                        Write-Host "Failed to submit restore for $objName" -ForegroundColor Yellow
                        addReportRow $thisName 'Failed to Submit' "$($cohesity_api.last_api_error)"
                    }
                }else{
                    Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
                    addReportRow $thisName 'No Snapshot Available' 'No snapshots found for this team'
                }
            }
            # team had nothing to restore or report (e.g. no copy in the selected region)
            if(($report.Count + $pendingRestores.Count) -eq $trackedBefore){
                addReportRow $thisName 'Not Found' 'No copy of the team found in the selected region'
            }
        }
        if($x -eq 0){
            Write-Host "$objName not found" -ForegroundColor Yellow
            addReportRow $objName 'Not Found' 'Team not found (check name, -source and -region)'
        }
    }
}

# wait for restores to complete
if($wait -and $pendingRestores.Count -gt 0){
    Write-Host "Waiting for $($pendingRestores.Count) restore(s) to complete..."
    $maxFailures = 10  # consecutive failed status checks before giving up on a restore
    while($pendingRestores.Count -gt 0){
        Start-Sleep $pollSeconds
        $stillPending = @()
        foreach($restore in $pendingRestores){
            $recoveryTask = api get -v2 "data-protect/recoveries/$($restore.RecoveryId)?includeTenants=true" -region $restore.RegionId -quiet
            if(! $recoveryTask){
                $restore.Failures += 1
                if($restore.Failures -ge $maxFailures){
                    Write-Host "$($restore.TeamName): unable to get restore status" -ForegroundColor Yellow
                    addReportRow $restore.TeamName 'Unknown' "Unable to get status of recovery $($restore.RecoveryId): $($cohesity_api.last_api_error)"
                }else{
                    $stillPending += $restore
                }
                continue
            }
            $restore.Failures = 0
            $status = $recoveryTask.status
            if($status -in $finishedStates){
                $errorMessage = getRecoveryMessages $recoveryTask
                $color = 'Green'
                if($status -ne 'Succeeded'){ $color = 'Yellow' }
                Write-Host "$($restore.TeamName): $status" -ForegroundColor $color
                addReportRow $restore.TeamName $status $errorMessage
            }else{
                $stillPending += $restore
            }
        }
        $pendingRestores = @($stillPending)
    }
}

# summary
if($report.Count -gt 0){
    Write-Host "`nSummary:"
    $report | Format-Table -Property TeamName, Status, ErrorMessage -AutoSize | Out-String -Width 4096 | Write-Host
    $report | Export-Csv -Path $outFile -NoTypeInformation
    Write-Host "Report saved to $outFile"
}
