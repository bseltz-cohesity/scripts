# process commandline arguments
[CmdletBinding()]
param (
    [Parameter()][string]$username = 'DMaaS',
    [Parameter()][array]$mailboxName,  # optional names of mailboxes protect
    [Parameter()][string]$mailboxList = '',  # optional textfile of mailboxes to protect
    [Parameter()][datetime]$recoverDate,
    [Parameter()][string]$targetSource,
    [Parameter()][string]$source,
    [Parameter()][string]$targetMailbox,
    [Parameter()][string]$folderPrefix = 'restore',
    [Parameter()][int]$pageSize = 1000,
    [Parameter()][switch]$useMBS,
    [Parameter(Mandatory=$True)][string]$region,
    [Parameter()][switch]$wait,  # wait for restores to complete and report final status
    [Parameter()][int]$pollSeconds = 30,  # seconds between status checks when using -wait
    [Parameter()][string]$outFile = ''  # path of CSV report (default: restoreCcsM365Mailbox-<date>.csv)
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

# validate region
$sessionUser = api get sessionUser
$tenantId = $sessionUser.profiles[0].tenantId
$regions = api get -mcmv2 dms/tenants/regions?tenantId=$tenantId
if($region -notin @($regions.tenantRegionInfoList.regionId)){
    Write-Host "Invalid region specified. Valid regions are $(($regions.tenantRegionInfoList.regionId | Sort-Object) -join ', ')" -ForegroundColor Yellow
    exit 1
}

# CSV report file
if(! $outFile){
    $outFile = "restoreCcsM365Mailbox-$(Get-Date -UFormat '%Y-%m-%d_%H-%M-%S').csv"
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

# find target mailbox (once)
$targetMailboxName = $null
$targetMailboxId = $null
$targetParentId = $null

if($targetMailbox){
    $targetSearch = api get -v2 "data-protect/search/protected-objects?snapshotActions=RecoverMailbox&searchString=$targetMailbox&environments=kO365&regionIds=$region"
    $targetMatches = $targetSearch.objects | Where-Object {$_.name -eq $targetMailbox -or $_.o365Params.primarySMTPAddress -eq $targetMailbox}
    if($targetSource){
        $targetMatches = $targetMatches | Where-Object {$_.sourceInfo.name -eq $targetSource}
    }
    if(! $targetMatches){
        Write-Host "targetMailbox $targetMailbox not found" -ForegroundColor Yellow
        exit 1
    }
    $targetParentId = @($targetMatches)[0].sourceInfo.id
    $targetMailboxId = @($targetMatches)[0].id
    $targetMailboxName = @($targetMatches)[0].name
}

foreach($objName in $objectNames){
    $search = api get -v2 "data-protect/search/protected-objects?snapshotActions=RecoverMailbox&searchString=$objName&environments=kO365&regionIds=$region"
    $objMatches = @($search.objects | Where-Object {$_.name -eq $objName -or $_.o365Params.primarySMTPAddress -eq $objName})
    if($source){
        $objMatches = @($objMatches | Where-Object {$_.sourceInfo.name -eq $source})
    }
    if($objMatches.Count -eq 0){
        Write-Host "$objName not found" -ForegroundColor Yellow
        addReportRow $objName '' 'Not Found' 'Mailbox not found (check name, SMTP address and -source)'
        continue
    }

    foreach($obj in $objMatches){
        $objectId = $obj.id
        $thisName = $obj.name
        $thisSmtp = $obj.o365Params.primarySMTPAddress
        $snapshotId = $null

        # find snapshots
        if($useMBS){
            $snapshots = api get -v2 "data-protect/objects/$objectId/snapshots?snapshotActions=RecoverMailboxCSM&objectActionKeys=kO365ExchangeCSM&regionId=$region"
        }else{
            $snapshots = api get -v2 "data-protect/objects/$objectId/snapshots?objectActionKeys=kO365Exchange&regionId=$region"
        }

        $snapshots = @($snapshots.snapshots | Sort-Object -Property runStartTimeUsecs -Descending)
        if($snapshots.Count -eq 0){
            Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
            addReportRow $thisName $thisSmtp 'No Snapshot Available' 'No snapshots found for this mailbox'
            continue
        }

        if($recoverDate){
            $recoverDateUsecs = dateToUsecs ($recoverDate.AddMinutes(1))
            $snapshots = @($snapshots | Where-Object runStartTimeUsecs -lt $recoverDateUsecs)
            if($snapshots.Count -eq 0){
                Write-Host "No snapshots available for $objName" -ForegroundColor Yellow
                addReportRow $thisName $thisSmtp 'No Snapshot Available' "No snapshots found on or before $recoverDate"
                continue
            }
        }
        $snapshotId = $snapshots[0].id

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
                                "recoverFolders" = $null;
                                "recoverEntireMailbox" = $true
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
        if($targetMailbox){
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
        $recovery = api post -v2 "data-protect/recoveries?regionId=$region" $restoreParams
        if($recovery -and $recovery.id){
            if($wait){
                $pendingRestores += [PSCustomObject]@{
                    'MailboxName' = $thisName
                    'SmtpAddress' = $thisSmtp
                    'RecoveryId'  = $recovery.id
                    'Failures'    = 0
                }
            }else{
                addReportRow $thisName $thisSmtp 'Submitted' ''
            }
        }else{
            Write-Host "Failed to submit restore for $objName" -ForegroundColor Yellow
            addReportRow $thisName $thisSmtp 'Failed to Submit' "$($cohesity_api.last_api_error)"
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
            $recoveryTask = api get -v2 "data-protect/recoveries/$($restore.RecoveryId)?includeTenants=true&regionId=$region" -quiet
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
