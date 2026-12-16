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

To unregister and register as separate steps:

```powershell
# step 1: unregister
./registerHeliosCluster.ps1 -unregister -clusterName mycluster

# step 2: register
./registerHeliosCluster.ps1 -register -clusterVip 10.1.1.100 -clusterUsername admin -clusterName mycluster
```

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

### Cluster

* -csvFile: (optional) CSV file of clusters to process (see Multiple Clusters, use instead of -clusterName and -clusterVip)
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
