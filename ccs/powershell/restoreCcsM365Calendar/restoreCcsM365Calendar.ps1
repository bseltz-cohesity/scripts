# process commandline arguments
[CmdletBinding()]
param (
    [Parameter()][string]$username = 'DMaaS',
    [Parameter()][array]$mailboxName,  # optional names of mailboxes protect
    [Parameter()][string]$mailboxList = '',  # optional textfile of mailboxes to protect
    [Parameter()][datetime]$recoverDate,
    [Parameter()][string]$targetSource,
    [Parameter()][string]$targetMailbox,
    [Parameter()][switch]$listDates,
    [Parameter()][string]$folderPrefix = 'restore',
    [Parameter()][int]$pageSize = 1000,
    [Parameter()][switch]$useMBS,
    [Parameter()][switch]$wait,  # wait for restores to complete and report final status
    [Parameter()][int]$pollSeconds = 30,  # seconds between status checks when using -wait
    [Parameter()][string]$outFile = ''  # path of CSV report (default: restoreCcsM365Calendar-<date>.csv)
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


$objectNames = @(gatherList -Param $mailboxName -FilePath $mailboxList -Name 'mailboxes' -Required $True)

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
$regions = api get -mcmv2 dms/tenants/regions?tenantId=$tenantId
$regionList = $regions.tenantRegionInfoList.regionId -join ','
$selectedRegion = $null
$selectedRegionObject = $null
$targetMailboxName = $null
$targetMailboxId = $null
$targetParentId = $null

# CSV report file
if(! $outFile){
    $outFile = "restoreCcsM365Calendar-$(Get-Date -UFormat '%Y-%m-%d_%H-%M-%S').csv"
}

# report rows (one per mailbox searched for or restored)
$report = @()
# restores submitted and still being tracked (one recovery per mailbox)
$pendingRestores = @()

# terminal recovery states
$finishedStates = @('Canceled', 'Succeeded', 'SucceededWithWarning', 'Failed', 'Missed', 'Skipped', 'Partial')

function addReportRow($mailbox, $smtp, $status, $errorMessage=''){
    $script:report += [PSCustomObject]@{
        'MailboxName'  = [string]$mailbox
        'SmtpAddress'  = [string]$smtp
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
    $search = api get -v2 "data-protect/search/objects?searchString=$objName&regionIds=$regionList&o365ObjectTypes=kO365Exchange,kUser&isProtected=true&environments=kO365&includeTenants=true&count=$pageSize"
    $exactMatch = $search.objects | Where-Object name -eq $objName
    if(! $exactMatch){
        Write-Host "$objName not found" -ForegroundColor Yellow
        addReportRow $objName '' 'Not Found' 'Mailbox not found (check name)'
    }else{
        $x = 0
        foreach($result in $exactMatch | Where-Object {$_.name -eq $objName}){
            $x += 1
            $thisName = $result.name
            $thisSmtp = $result.o365Params.primarySMTPAddress
            foreach($objectProtectionInfo in $result.objectProtectionInfos){
                $snapshotId = $null
                $objectId = $objectProtectionInfo.objectId
                $objectRegionId = $objectProtectionInfo.regionId
                if($selectedRegion -eq $null){
                    $selectedRegion = $objectRegionId
                    $selectedRegionObject = $objName
                    if($targetSource -and !$targetMailboxId){
                        if(!$targetMailbox){
                            Write-Host "-targetMailbox is required" -ForegroundColor Yellow
                            exit
                        }
                        $rootSource = api get "protectionSources/rootNodes?environments=kO365" -region $objectRegionId | Where-Object {$_.protectionSource.name -eq $targetSource}
                        if(!$rootSource){
                            Write-Host "$targetSource not found" -ForegroundColor Yellow
                            exit
                        }
                        $targetParentId = $rootSource[0].protectionSource.id
                        $source = api get "protectionSources?id=$($rootSource[0].protectionSource.id)&excludeOffice365Types=kMailbox,kUser,kGroup,kSite,kPublicFolder,kTeam,kO365Exchange,kO365OneDrive,kO365Sharepoint&allUnderHierarchy=false" -region $objectRegionId
                        $usersNode = $source.nodes | Where-Object {$_.protectionSource.name -eq 'Users'}
                        $users = api get "protectionSources?pageSize=$pageSize&nodeId=$($usersNode.protectionSource.id)&id=$($usersNode.protectionSource.id)&hasValidMailbox=true&allUnderHierarchy=false" -region $objectRegionId
                        while(1){
                            foreach($node in $users.nodes){
                                if($node.protectionSource.name -eq $targetMailbox){
                                    $targetMailboxName = $node.protectionSource.name
                                    $targetMailboxId = $node.protectionSource.id
                                    break
                                }
                            }
                            $cursor = $users.nodes[-1].protectionSource.id
                            $users = api get "protectionSources?pageSize=$pageSize&nodeId=$($usersNode.protectionSource.id)&id=$($usersNode.protectionSource.id)&hasValidMailbox=true&allUnderHierarchy=false&afterCursorEntityId=$cursor" -region $objectRegionId
                            if(!$users.PSObject.Properties['nodes'] -or $users.nodes.Count -eq 1){
                                break
                            }
                        }
                        if(!$targetMailboxId){
                            Write-Host "$targetMailbox not found" -ForegroundColor Yellow
                            exit
                        }
                    }
                }else{
                    if($objectRegionId -ne $selectedRegion){
                        Write-Host "$objName is in a different region than $selectedRegionObject and must be restored separately" -ForegroundColor Yellow
                        addReportRow $thisName $thisSmtp 'Skipped' "In a different region ($objectRegionId) than $selectedRegionObject ($selectedRegion) and must be restored separately"
                        continue
                    }
                }
                if($useMBS){
                    $snapshots = api get -v2 "data-protect/objects/$objectId/snapshots?snapshotActions=RecoverMailboxCSM&objectActionKeys=kO365ExchangeCSM&regionId=$objectRegionId"
                }else{
                    $snapshots = api get -v2 "data-protect/objects/$objectId/snapshots?objectActionKeys=kO365Exchange&regionId=$objectRegionId"
                }
                
                $snapshots = @($snapshots.snapshots | Sort-Object -Property runStartTimeUsecs -Descending)
                if($snapshots.Count -gt 0){
                    if($listDates){
                        Write-Host "RecoverDates Available:"
                        $snapshots | Format-Table -Property @{label="Recovery Date"; expression={usecsToDate $_.runStartTimeUsecs}}
                        exit
                    }
                    if($recoverDate){
                        $recoverDateUsecs = dateToUsecs ($recoverDate.AddMinutes(1))
                    
                        $snapshots = @($snapshots | Where-Object runStartTimeUsecs -lt $recoverDateUsecs)
                        if($snapshots.Count -gt 0){
                            $snapshot = $snapshots[0]
                            $snapshotId = $snapshot.id
                        }else{
                            Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
                            addReportRow $thisName $thisSmtp 'No Snapshot Available' "No snapshots found on or before $recoverDate"
                            continue
                        }
                    }else{
                        $snapshot = $snapshots[0]
                        $snapshotId = $snapshot.id
                    }
                    $calendarQuery = @{
                        "objectType" = "Emails";
                        "emailParams" = @{
                            "types" = @(
                                "Folder"
                            );
                            "folderNames" = @(
                                "Calendar"
                            );
                            "o365Params" = @{
                                "domainIds" = @();
                                "mailboxIds" = @(
                                    $objectId
                                )
                            }
                        }
                    }
                    $calendarSearch = api post -v2 "data-protect/search/indexed-objects?regionId=$objectRegionId" $calendarQuery
                    $calendar = $calendarSearch.emails | Where-Object {$_.folderName -eq 'Calendar'}
                    if($calendar){
                        $calendarId = $calendar[0].id
                    }else{
                        Write-Host "No calendar for $objName" -ForegroundColor Yellow
                        addReportRow $thisName $thisSmtp 'No Calendar Found' 'Calendar folder not found in mailbox'
                        continue
                    }
                    
                    $dateString = Get-Date -UFormat '%b_%d_%Y_%H-%M%p'
                    $restoreParams = @{
                        "name" = "Recover_Mailboxes_$dateString";
                        "snapshotEnvironment" = "kO365";
                        "office365Params" = @{
                            "recoveryAction" = "RecoverMailbox";
                            "recoverMailboxParams" = @{
                                "continueOnError" = $true;
                                "objects" = @(
                                    @{
                                        "mailboxParams" = @{
                                            "recoverFolders" = @(
                                                @{
                                                    "key" = [Int]$calendarId;
                                                    "recoverEntireFolder" = $true;
                                                    "itemIds" = @()
                                                }
                                            );
                                            "recoverEntireMailbox" = $False
                                        };
                                        "ownerInfo" = @{
                                            "snapshotId" = $snapshotId
                                        }
                                    }
                                )
                            }
                        }
                    }
                    if($useMBS){
                        $restoreParams.office365Params.recoveryAction = "RecoverMailboxCSM"
                    }
                    if($targetSource){
                        Write-Host "Restoring $objName to $targetMailboxName ($($folderPrefix)-$($objName))"
                        $restoreParams.office365Params.recoverMailboxParams['targetMailbox'] = @{
                            "targetFolderPath" = "$($folderPrefix)-$($objName)";
                            "id" = [int64]$targetMailboxId;
                            "name" = "$targetMailboxName";
                            "parentSourceId" = [int64]$targetParentId
                        }
                    }else{
                        Write-Host "Restoring $objName"
                    }
                    # $restoreParams | toJson
                    $recovery = api post -v2 "data-protect/recoveries?regionId=$objectRegionId" $restoreParams
                    if($recovery -and $recovery.id){
                        if($wait){
                            $pendingRestores += [PSCustomObject]@{
                                'MailboxName' = $thisName
                                'SmtpAddress' = $thisSmtp
                                'RecoveryId'  = $recovery.id
                                'RegionId'    = $objectRegionId
                                'Failures'    = 0
                            }
                        }else{
                            addReportRow $thisName $thisSmtp 'Submitted' ''
                        }
                    }else{
                        Write-Host "Failed to submit restore for $objName" -ForegroundColor Yellow
                        addReportRow $thisName $thisSmtp 'Failed to Submit' "$($cohesity_api.last_api_error)"
                    }
                }else{
                    Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
                    addReportRow $thisName $thisSmtp 'No Snapshot Available' 'No snapshots found for this mailbox'
                }
            }
        }
        if($x -eq 0){
            Write-Host "$objName not found" -ForegroundColor Yellow
            addReportRow $objName '' 'Not Found' 'Mailbox not found (check name)'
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
            $recoveryTask = api get -v2 "data-protect/recoveries/$($restore.RecoveryId)?includeTenants=true&regionId=$($restore.RegionId)" -quiet
            if(! $recoveryTask){
                $restore.Failures += 1
                if($restore.Failures -ge $maxFailures){
                    Write-Host "$($restore.MailboxName): unable to get restore status" -ForegroundColor Yellow
                    addReportRow $restore.MailboxName $restore.SmtpAddress 'Unknown' "Unable to get status of recovery $($restore.RecoveryId): $($cohesity_api.last_api_error)"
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
                Write-Host "$($restore.MailboxName): $status" -ForegroundColor $color
                addReportRow $restore.MailboxName $restore.SmtpAddress $status $errorMessage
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
    $report | Format-Table -Property MailboxName, SmtpAddress, Status, ErrorMessage -AutoSize | Out-String -Width 4096 | Write-Host
    $report | Export-Csv -Path $outFile -NoTypeInformation
    Write-Host "Report saved to $outFile"
}