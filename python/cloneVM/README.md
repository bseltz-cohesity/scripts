# Clone VMware VMs using Python

Warning: this code is provided on a best effort basis and is not in any way officially supported or sanctioned by Cohesity. The code is intentionally kept simple to retain value as example code. The code in this repository is provided as-is and the author accepts no liability for damages resulting from its use.

This python script clones one or more VMware VMs from their latest (or a specified) backup, using a Cohesity view as the clone's storage.

## Download the script

Run these commands from a terminal to download the script(s) into your current directory

```bash
# Begin download commands
curl -O https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/cloneVM/cloneVM.py
curl -O https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/pyhesity.py
chmod +x cloneVM.py
# End download commands
```

## Components

* [cloneVM.py](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/cloneVM/cloneVM.py): the main python script
* [pyhesity.py](https://raw.githubusercontent.com/cohesity/community-automation-samples/main/python/pyhesity/pyhesity.py): the Cohesity REST API helper module

Place the files in a folder together, then we can run the script. To clone a VM to a vCenter cluster, attach it to a network and power it on:

```bash
./cloneVM.py -v mycluster \
             -u myusername \
             -d mydomain.net \
             -vm myvm1 \
             -vc myVcenter.mydomain.net \
             -dc mydatacenter \
             -cr myHAcluster \
             -n 'vm network' \
             -p
```

To list the VM folders available in a datacenter (a compute resource is not required):

```bash
./cloneVM.py -v mycluster \
             -u myusername \
             -d mydomain.net \
             -vc myVcenter.mydomain.net \
             -dc mydatacenter \
             -lf
```

To list the available backup versions (run IDs) of a VM:

```bash
./cloneVM.py -v mycluster \
             -u myusername \
             -d mydomain.net \
             -vm myvm1 \
             -sv
```

To clone a specific backup version into a folder, with a custom prefix, and wait for the task to finish:

```bash
./cloneVM.py -v mycluster \
             -u myusername \
             -d mydomain.net \
             -vm myvm1 \
             -vc myVcenter.mydomain.net \
             -dc mydatacenter \
             -cr myHAcluster \
             -f MyFolder/MySubFolder \
             -n 'vm network' \
             -r 12345 \
             -pre test- \
             -w
```

To clone to a standalone ESXi host, with the network detached:

```bash
./cloneVM.py -v mycluster \
             -u myusername \
             -d mydomain.net \
             -vm myvm1 \
             -vc myVcenter.mydomain.net \
             -dc mydatacenter \
             -cr myesxihost.mydomain.net \
             -x
```

## Authentication Parameters

* -v, --vip: (optional) DNS or IP of the Cohesity cluster to connect to (default is helios.cohesity.com)
* -u, --username: (optional) username to authenticate to Cohesity cluster (default is helios)
* -d, --domain: (optional) domain of username (defaults to local)
* -t, --tenant: (optional) organization to impersonate
* -i, --useApiKey: (optional) use API key for authentication
* -pwd, --password: (optional) password or API key
* -np, --noprompt: (optional) do not prompt for password
* -mcm, --mcm: (optional) connect through MCM
* -c, --clustername: (optional) helios/mcm cluster to connect to (required when connecting to Helios/MCM)
* -mfa, --mfacode: (optional) MFA code for authentication
* -em, --emailmfacode: (optional) send MFA code via email

## Selection Parameters

* -vm, --vmname: (optional) name of VM to clone (repeat for multiple)
* -vl, --vmlist: (optional) text file of VM names to clone (one per line)
* -r, --runid: (optional) clone from the backup with this run ID (default is latest backup)
* -sv, --showversions: (optional) show available run IDs and run dates (for first VM only), then exit

## Clone Target Parameters

* -vc, --vcentername: (required, except with -sv) name of vCenter to clone to
* -dc, --datacentername: (required, except with -sv) name of vSphere data center to clone to
* -cr, --computeresource: (required, except with -lf or -sv) name of vSphere cluster or standalone ESXi host to clone to
* -rp, --resourcepoolname: (optional) name of resource pool to clone to (default is Resources)
* -f, --foldername: (optional) name of vSphere folder to clone to, e.g. MyFolder/MySubFolder (default is / which is the datacenter's root VM folder)
* -n, --networkname: (optional) name of VM network to attach to (required unless using -x)
* -x, --detachnetwork: (optional) leave network disconnected
* -lf, --listfolders: (optional) list the available VM folders, then exit

## Other Parameters

* -vn, --viewname: (optional) name of the Cohesity view to create for the clone (default is cloneVMs)
* -pre, --prefix: (optional) prefix to apply to cloned VM names (default is clone-)
* -p, --poweron: (optional) power on the cloned VMs
* -w, --wait: (optional) wait for the clone task to end and report status

## Specifying a Folder

You can specify a folder to clone to using any of the following formats (not case sensitive):

* MyFolder/MySubFolder
* /MyFolder/MySubFolder
* MyDatacenter/vm/MyFolder/MySubFolder
* /MyDatacenter/vm/MyFolder/MySubFolder

Use -lf to see the folders that are available.

## The Python Helper Module - pyhesity.py

The helper module provides functions to simplify operations such as authentication, api calls, storing encrypted passwords, and converting date formats. The module requires the requests python module.

### Installing the Prerequisites

```bash
sudo yum install python-requests
```

or

```bash
sudo easy_install requests
```
