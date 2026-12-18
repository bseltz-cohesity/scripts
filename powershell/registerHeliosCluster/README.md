# Re-register a Cluster with Helios using PowerShell

Warning: this code is provided on a best effort basis and is not in any way officially supported or sanctioned by Cohesity. The code is intentionally kept simple to retain value as example code. The code in this repository is provided as-is and the author accepts no liability for damages resulting from its use.

This PowerShell script unregisters a cluster from Helios, generates a new claim token, and registers the cluster to Helios again. It is intended for situations where a cluster must be re-registered, such as when the certificate used for cluster to Helios connections is replaced.

## Download the script

Run these commands from PowerShell to download the script(s) into your current directory

```powershell
# Download Commands
$scriptName = 'registerHeliosCluster'
$repoURL = 'https://raw.githubusercontent.com/cohesity/community-automation-samples/main'
(Invoke-WebRequest -UseBasicParsing -Uri "$repoUrl/powershell/$scriptName/$scriptName.ps1").content | Out-File "$scriptName.ps1"; (Get-Content "$scriptName.ps1") | Set-Content "$scriptName.ps1"
(Invoke-WebRequest -UseBasicParsing -Uri "$repoUrl/powershell/cohesity-api/cohesity-api.ps1").content | Out-File cohesity-api.ps1; (Get-Content cohesity-api.ps1) | Set-Content cohesity-api.ps1
# End Download Commands
```

## Components

* [registerHeliosCluster.ps1](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/powershell/registerHeliosCluster/registerHeliosCluster.ps1): the main PowerShell script
* [cohesity-api.ps1](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/powershell/cohesity-api/cohesity-api.ps1): the Cohesity REST API helper module

Place all files in a folder together, then run the main script like so:

```powershell
# unregister the cluster, wait, and register it again
./registerHeliosCluster.ps1 -refreshRegistration `
                            -username myusername@mydomain.net `
                            -clusterName mycluster `
                            -clusterVip 10.1.1.100 `
                            -clusterUsername admin
```

## Workflows

Specify exactly one of the following:

* -refreshRegistration: perform the complete workflow (unregister, wait, new claim token, register)
* -unregister: only unregister the cluster from Helios, then wait for it to disappear from Helios
* -register: only generate a new claim token and register the cluster to Helios
* -listClusters: list the clusters registered in Helios, sorted by name, with their connection status (makes no changes)
* -disconnectedClusters: list only the clusters that are registered in Helios but not connected (makes no changes)
* -validateClusters: test the connection from Helios to each connected cluster (makes no changes)
* -invalidClusters: test each connected cluster and list only the clusters that fail (makes no changes)
* -buildCSV: test each connected cluster and write the clusters that fail to a CSV file for use with -csvFile (makes no changes in Helios)

To unregister and register as separate steps:

```powershell
# step 1: unregister
./registerHeliosCluster.ps1 -unregister -clusterName mycluster

# step 2: register
./registerHeliosCluster.ps1 -register -clusterVip 10.1.1.100 -clusterUsername admin -clusterName mycluster
```

## Listing Clusters

To see which clusters are registered in Helios, and whether each is connected, use -listClusters. This makes no changes:

```powershell
./registerHeliosCluster.ps1 -listClusters -username myusername@mydomain.net
```

Example output:

```text
Cluster Name Cluster Id        Status        Version
------------ ----------        ------        -------
cluster1     2674636075205629  Connected     7.3.1_release-20260901_abcd1234
cluster2     8537540840485689  Not connected 7.3.1_release-20260901_abcd1234
```

To list only the clusters that are registered but not connected, use -disconnectedClusters:

```powershell
./registerHeliosCluster.ps1 -disconnectedClusters -username myusername@mydomain.net
```

## Validating Clusters

Helios may list a cluster as connected even though the connection is no longer valid (for example, after the certificate used for cluster to Helios connections is replaced). To test each connected cluster, use -validateClusters. For each cluster, the script selects the cluster in Helios and makes a simple API call (get cluster). This makes no changes:

```powershell
./registerHeliosCluster.ps1 -validateClusters -username myusername@mydomain.net
```

Example output:

```text
Cluster Name Result        Detail
------------ ------        ------
cluster1     Valid
cluster2     FAILED        Authentication failed: Neither session cookie nor token is present in the request
cluster3     Not connected

1 valid, 1 failed, 1 not connected (not tested)
```

Clusters that Helios reports as not connected are listed but not tested. The script exits with an error code if any cluster fails validation. Clusters that fail validation can be fixed by re-registering them using -refreshRegistration.

To list only the clusters that fail validation, use -invalidClusters. It runs the same test, then shows only the failures (the script exits with an error code if any are found):

```powershell
./registerHeliosCluster.ps1 -invalidClusters -username myusername@mydomain.net
```

## Building a CSV of Invalid Clusters

To build a CSV file of the clusters that fail validation, use -buildCSV. The script tests each connected cluster (as -validateClusters does), then looks up the IP address of each failed cluster in Helios and writes the clusters to a CSV file in the format used by -csvFile. The file is created in the current directory as invalidClusters.csv, or use -csvFile to choose a file name:

```powershell
./registerHeliosCluster.ps1 -buildCSV -username myusername@mydomain.net -clusterUsername admin -csvFile ./invalid.csv
```

The CSV file contains the columns clusterName, clusterVip, and clusterUsername (the value of -clusterUsername, which may be left empty and filled in later). The clusterVip is the first node IP address that Helios reports for the cluster, so check the file before using it. If no address is found for a cluster, the clusterVip is left empty and a warning is displayed (clusters with an empty clusterVip are skipped when the CSV file is used).

Then re-register the clusters in the file:

```powershell
./registerHeliosCluster.ps1 -refreshRegistration -username myusername@mydomain.net -csvFile ./invalid.csv
```

No CSV file is created if all clusters are valid.

## Multiple Clusters

To process many clusters in one run, use -csvFile instead of -clusterName and -clusterVip:

```powershell
./registerHeliosCluster.ps1 -refreshRegistration -username myusername@mydomain.net -csvFile ./clusters.csv
```

The CSV file requires these columns (as needed by the workflow you chose):

* clusterName: name of the cluster as shown in Helios (required for -refreshRegistration and -unregister)
* clusterVip: IP or FQDN of the cluster (required for -refreshRegistration and -register)

and may include these optional columns, which override the -clusterUsername, -clusterDomain and -clusterUseApiKey parameters for that row:

* clusterUsername (required for -refreshRegistration and -register, either in the CSV file or using -clusterUsername for all clusters)
* clusterDomain
* clusterUseApiKey (true or false)

Example:

```text
clusterName,clusterVip,clusterUsername
cluster1,10.1.1.100,admin
cluster2,10.1.2.100,admin
cluster3,cluster3.mydomain.net,svc-cohesity
```

Clusters are processed one at a time. Before any changes are made, the script authenticates to every cluster (for -refreshRegistration and -register). A cluster that fails this check is skipped and left untouched, and the remaining clusters are still processed. A summary of the result for each cluster is displayed at the end, and the script exits with an error code if any cluster did not succeed.

Passwords are not read from the CSV file. Enter each cluster password when prompted (it is stored for the next run), or use -clusterPassword if all clusters share the same password.

## What the Script Does

When using -refreshRegistration, the script performs these steps:

1. Authenticates directly to the cluster to confirm that registration will be able to succeed (nothing is changed if this fails)
2. Authenticates to Helios
3. Unregisters the cluster from Helios
4. Waits for the cluster to disappear from Helios
5. Generates a new claim token
6. Authenticates directly to the cluster
7. Uses the claim token to register the cluster to Helios

If anything fails after the cluster has been unregistered, the script says so. If a claim token was already created, it is displayed so you can finish the registration manually (claim tokens expire after 15 minutes). You can also run the script again using -register.

## Parameters

### Helios Connection

* -vip: (optional) Helios SaaS or Helios On-Prem address (Default is helios.cohesity.com)
* -username: (optional) name of user to connect to Helios (only used for password storage)
* -domain: (optional) domain of user to connect to Helios (default is local)
* -tenant: (optional) organization to impersonate
* -useApiKey: (optional) use API key for authentication
* -password: (optional) will use cached password or prompt for password
* -noPrompt: (optional) do not prompt for password
* -helios: (optional) connect to Helios On-Prem
* -mfaCode: (optional) TOTP MFA code
* -emailMfaCode: (optional) send MFA code via email

### Workflow

* -refreshRegistration: (optional) unregister, wait, generate a claim token, and register
* -unregister: (optional) unregister only
* -register: (optional) register only
* -listClusters: (optional) list the clusters registered in Helios and their connection status
* -disconnectedClusters: (optional) list only the disconnected clusters
* -validateClusters: (optional) test the connection from Helios to each connected cluster
* -invalidClusters: (optional) test each connected cluster and list only the clusters that fail
* -buildCSV: (optional) write the clusters that fail validation to a CSV file

### Cluster

* -csvFile: (optional) CSV file of clusters to process (see Multiple Clusters, use instead of -clusterName and -clusterVip). With -buildCSV, the CSV file to create (default is invalidClusters.csv)
* -clusterName: name of the cluster as shown in Helios (required for -refreshRegistration and -unregister)
* -clusterVip: IP or FQDN of the cluster, used to connect directly to the cluster (required for -refreshRegistration and -register)
* -clusterUsername: name of user to connect to the cluster (required for -refreshRegistration and -register)
* -clusterDomain: (optional) domain of user to connect to the cluster (default is local)
* -clusterPassword: (optional) will use cached password or prompt for password
* -clusterUseApiKey: (optional) use API key for authentication to the cluster
* -clusterMfaCode: (optional) TOTP MFA code for the cluster

### Behavior

* -tokenName: (optional) name for the new claim token (default is the cluster name and the current date and time)
* -pollSeconds: (optional) seconds between checks while waiting for the cluster to disappear from Helios (default is 15)
* -timeoutSeconds: (optional) seconds to wait for the cluster to disappear from Helios before giving up (default is 900)
* -registerRetrySeconds: (optional) seconds to keep retrying registration if the cluster reports that it is still registered (default is 300, retries every -pollSeconds)

## Authenticating to Helios

Helios uses an API key for authentication. To acquire an API key:

* log onto Helios
* click the gear icon -> access management -> API Keys
* click Add API Key
* enter a name for your key
* click Save

Immediately copy the API key (you only have one chance to copy the key. Once you leave the screen, you can not access it again). When running a Helios compatible script for the first time, you will be prompted for a password. Enter the API key as the password.

If you enter the wrong password, you can re-enter the password like so:

```powershell
> . .\cohesity-api.ps1
> apiauth -helios -username myusername@mydomain.net -updatePassword
Enter your password: *********************
```

## Authenticating to the Cluster

The script connects directly to the cluster to register it. Provide the cluster credentials using -clusterUsername and -clusterDomain, and enter the password (or API key, if using -clusterUseApiKey) when prompted. The password is stored for the next run. You can also store it ahead of time:

```powershell
> . .\cohesity-api.ps1
> apiauth -vip 10.1.1.100 -username admin -domain local -updatePassword
Enter your password: *********************
```
