# Re-register a Cluster with Helios using Python

Warning: this code is provided on a best effort basis and is not in any way officially supported or sanctioned by Cohesity. The code is intentionally kept simple to retain value as example code. The code in this repository is provided as-is and the author accepts no liability for damages resulting from its use.

This python script unregisters one or more clusters from Helios, generates a new claim token for each, and registers the cluster to Helios again. It is intended for situations where a cluster must be re-registered, such as when the certificate used for cluster to Helios connections is replaced.

## Components

* [registerHeliosCluster.py](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/registerHeliosCluster/registerHeliosCluster.py): the main python script
* [pyhesity.py](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/pyhesity/pyhesity.py): the Cohesity REST API helper module

You can download the scripts using the following commands:

```bash
# download commands
curl -O https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/registerHeliosCluster/registerHeliosCluster.py
curl -O https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/pyhesity/pyhesity.py
chmod +x registerHeliosCluster.py
# end download commands
```

Place both files in a folder together and run the main script like so:

```bash
# unregister the cluster, wait, and register it again
./registerHeliosCluster.py --refreshregistration \
                           --username myusername@mydomain.net \
                           --clustername mycluster \
                           --clustervip 10.1.1.100 \
                           --clusterusername admin
```

## Workflows

Specify exactly one of the following:

* -rr, --refreshregistration: perform the complete workflow (unregister, wait, new claim token, register)
* -un, --unregister: only unregister the cluster from Helios, then wait for it to disappear from Helios
* -rg, --register: only generate a new claim token and register the cluster to Helios
* -lc, --listclusters: list the clusters registered in Helios, sorted by name, with their connection status (makes no changes)
* -dc, --disconnectedclusters: list only the clusters that are registered in Helios but not connected (makes no changes)
* -vc, --validateclusters: test the connection from Helios to each connected cluster (makes no changes)
* -ic, --invalidclusters: test each connected cluster and list only the clusters that fail (makes no changes)
* -bc, --buildcsv: test each connected cluster and write the clusters that fail to a CSV file for use with -f (makes no changes in Helios)

To unregister and register as separate steps:

```bash
# step 1: unregister
./registerHeliosCluster.py --unregister --clustername mycluster

# step 2: register
./registerHeliosCluster.py --register --clustervip 10.1.1.100 --clusterusername admin --clustername mycluster
```

## Listing Clusters

To see which clusters are registered in Helios, and whether each is connected, use -lc (--listclusters). This makes no changes:

```bash
./registerHeliosCluster.py --listclusters --username myusername@mydomain.net
```

Example output:

```text
Cluster Name  Cluster Id        Status         Version
------------  ----------------  -------------  -------------------------------
cluster1      2674636075205629  Connected      7.3.1_release-20260901_abcd1234
cluster2      8537540840485689  Not connected  7.3.1_release-20260901_abcd1234
```

To list only the clusters that are registered but not connected, use -dc (--disconnectedclusters).

## Validating Clusters

Helios may list a cluster as connected even though the connection is no longer valid (for example, after the certificate used for cluster to Helios connections is replaced). To test each connected cluster, use -vc (--validateclusters). For each cluster, the script selects the cluster in Helios and makes a simple API call (get cluster). This makes no changes:

```bash
./registerHeliosCluster.py --validateclusters --username myusername@mydomain.net
```

Example output:

```text
Cluster Name  Result         Detail
------------  -------------  ---------------------------------------------------------------------------------
cluster1      Valid
cluster2      FAILED         Authentication failed: Neither session cookie nor token is present in the request
cluster3      Not connected

1 valid, 1 failed, 1 not connected (not tested)
```

Clusters that Helios reports as not connected are listed but not tested. The script exits with an error code if any cluster fails validation. Clusters that fail validation can be fixed by re-registering them using -rr (--refreshregistration).

To list only the clusters that fail validation, use -ic (--invalidclusters). It runs the same test, then shows only the failures (the script exits with an error code if any are found):

```bash
./registerHeliosCluster.py --invalidclusters --username myusername@mydomain.net
```

## Building a CSV of Invalid Clusters

To build a CSV file of the clusters that fail validation, use -bc (--buildcsv). The script tests each connected cluster (as -vc does), then looks up the IP address of each failed cluster in Helios and writes the clusters to a CSV file in the format used by -f (--csvfile). The file is created in the current directory as invalidClusters.csv, or use -f to choose a file name:

```bash
./registerHeliosCluster.py --buildcsv --username myusername@mydomain.net --clusterusername admin --csvfile ./invalid.csv
```

The CSV file contains the columns clustername, clustervip, and clusterusername (the value of -cu, which may be left empty and filled in later). The clustervip is the first node IP address that Helios reports for the cluster, so check the file before using it. If no address is found for a cluster, the clustervip is left empty and a message is displayed (clusters with an empty clustervip are skipped when the CSV file is used).

Then re-register the clusters in the file:

```bash
./registerHeliosCluster.py --refreshregistration --username myusername@mydomain.net --csvfile ./invalid.csv
```

No CSV file is created if all clusters are valid.

## Multiple Clusters

To process many clusters in one run, use -f (--csvfile) instead of -c (--clustername) and -cv (--clustervip):

```bash
./registerHeliosCluster.py --refreshregistration --username myusername@mydomain.net --csvfile ./clusters.csv
```

The CSV file requires these columns (as needed by the workflow you chose):

* clustername: name of the cluster as shown in Helios (required for -rr and -un)
* clustervip: IP or FQDN of the cluster (required for -rr and -rg)

and may include these optional columns, which override the --clusterusername, --clusterdomain and --clusteruseapikey parameters for that row:

* clusterusername (required for -rr and -rg, either in the CSV file or using -cu for all clusters)
* clusterdomain
* clusteruseapikey (true or false)

Column names are not case sensitive. Example:

```text
clustername,clustervip,clusterusername
cluster1,10.1.1.100,admin
cluster2,10.1.2.100,admin
cluster3,cluster3.mydomain.net,svc-cohesity
```

Clusters are processed one at a time. Before any changes are made, the script authenticates to every cluster (for -rr and -rg). A cluster that fails this check is skipped and left untouched, and the remaining clusters are still processed. A summary of the result for each cluster is displayed at the end, and the script exits with an error code if any cluster did not succeed.

Passwords are not read from the CSV file. Enter each cluster password when prompted (it is stored for the next run), or use -cp (--clusterpassword) if all clusters share the same password.

## What the Script Does

When using -rr (--refreshregistration), the script performs these steps for each cluster:

1. Authenticates directly to the cluster to confirm that registration will be able to succeed (nothing is changed if this fails)
2. Authenticates to Helios
3. Unregisters the cluster from Helios
4. Waits for the cluster to disappear from Helios
5. Generates a new claim token
6. Authenticates directly to the cluster
7. Waits a few seconds, then uses the claim token to register the cluster to Helios (retrying if the cluster still reports that it is registered)

If anything fails after the cluster has been unregistered, the script says so. If a claim token was already created, it is displayed so you can finish the registration manually (claim tokens expire after 15 minutes). You can also run the script again using -rg.

## Parameters

### Helios Connection

* -v, --vip: (optional) Helios SaaS or Helios On-Prem address (Default is helios.cohesity.com)
* -u, --username: (optional) name of user to connect to Helios (only used for password storage, default is helios)
* -d, --domain: (optional) domain of user to connect to Helios (default is local)
* -t, --tenant: (optional) organization to impersonate
* -mcm, --mcm: (optional) connect to Helios On-Prem
* -i, --useApiKey: (optional) use API key for authentication
* -pwd, --password: (optional) will use cached password or prompt for password
* -np, --noprompt: (optional) do not prompt for password
* -m, --mfacode: (optional) TOTP MFA code
* -e, --emailmfacode: (optional) send MFA code via email

### Workflow

* -rr, --refreshregistration: (optional) unregister, wait, generate a claim token, and register
* -un, --unregister: (optional) unregister only
* -rg, --register: (optional) register only
* -lc, --listclusters: (optional) list the clusters registered in Helios and their connection status
* -dc, --disconnectedclusters: (optional) list only the disconnected clusters
* -vc, --validateclusters: (optional) test the connection from Helios to each connected cluster
* -ic, --invalidclusters: (optional) test each connected cluster and list only the clusters that fail
* -bc, --buildcsv: (optional) write the clusters that fail validation to a CSV file

### Cluster

* -f, --csvfile: (optional) CSV file of clusters to process (see Multiple Clusters, use instead of -c and -cv). With -bc, the CSV file to create (default is invalidClusters.csv)
* -c, --clustername: name of the cluster as shown in Helios (required for -rr and -un)
* -cv, --clustervip: IP or FQDN of the cluster, used to connect directly to the cluster (required for -rr and -rg)
* -cu, --clusterusername: name of user to connect to the cluster (required for -rr and -rg)
* -cd, --clusterdomain: (optional) domain of user to connect to the cluster (default is local)
* -cp, --clusterpassword: (optional) will use cached password or prompt for password
* -ck, --clusteruseapikey: (optional) use API key for authentication to the cluster
* -cm, --clustermfacode: (optional) TOTP MFA code for the cluster

### Behavior

* -tn, --tokenname: (optional) name for the new claim token (default is the cluster name and the current date and time)
* -ps, --pollseconds: (optional) seconds between checks while waiting for the cluster to disappear from Helios, and the pause before registering (default is 15)
* -ts, --timeoutseconds: (optional) seconds to wait for the cluster to disappear from Helios before giving up (default is 900)
* -rs, --registerretryseconds: (optional) seconds to keep retrying registration if the cluster reports that it is still registered (default is 300)

## The Python Helper Module - pyhesity.py

The helper module provides functions to simplify operations such as authentication, api calls, storing encrypted passwords, and converting date formats. The module requires the requests python module.

Please see here for more information: <https://github.com/cohesity/community-automation-samples/tree/main/python#cohesity-rest-api-python-examples>

## Authenticating to Helios

Helios uses an API key for authentication. To acquire an API key:

* log onto Helios
* click Settings -> Access management -> API Keys
* click Add API Key
* enter a name for your key
* click Save

Immediately copy the API key (you only have one chance to copy the key. Once you leave the screen, you can not access it again). When running a Helios compatible script for the first time, you will be prompted for a password. Enter the API key as the password.

If you enter the wrong password, you can re-enter the password like so:

```python
> from pyhesity import *
> apiauth(updatepw=True)
Enter your password: *********************
```

## Authenticating to the Cluster

The script connects directly to the cluster to register it. Provide the cluster credentials using -cu (--clusterusername) and -cd (--clusterdomain), and enter the password (or API key, if using -ck) when prompted. The password is stored for the next run. You can also store it ahead of time:

```python
> from pyhesity import *
> apiauth(vip='10.1.1.100', username='admin', domain='local', updatepw=True)
Enter your password: *********************
```
