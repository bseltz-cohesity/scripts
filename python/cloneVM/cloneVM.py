#!/usr/bin/env python
"""Clone VMs for python version 2026-12-14"""

### import pyhesity wrapper module
from pyhesity import *
from time import sleep

### command line arguments
import argparse
parser = argparse.ArgumentParser()
parser.add_argument('-v', '--vip', type=str, default='helios.cohesity.com')
parser.add_argument('-u', '--username', type=str, default='helios')
parser.add_argument('-d', '--domain', type=str, default='local')
parser.add_argument('-t', '--tenant', type=str, default=None)
parser.add_argument('-c', '--clustername', type=str, default=None)
parser.add_argument('-mcm', '--mcm', action='store_true')
parser.add_argument('-i', '--useApiKey', action='store_true')
parser.add_argument('-pwd', '--password', type=str, default=None)
parser.add_argument('-np', '--noprompt', action='store_true')
parser.add_argument('-mfa', '--mfacode', type=str, default=None)
parser.add_argument('-em', '--emailmfacode', action='store_true')
parser.add_argument('-vm', '--vmname', action='append', type=str, default=None)
parser.add_argument('-vl', '--vmlist', type=str, default=None)
parser.add_argument('-vc', '--vcentername', type=str, default=None)
parser.add_argument('-dc', '--datacentername', type=str, default=None)
parser.add_argument('-cr', '--computeresource', type=str, default=None)
parser.add_argument('-rp', '--resourcepoolname', type=str, default='Resources')
parser.add_argument('-f', '--foldername', type=str, default='/')
parser.add_argument('-n', '--networkname', type=str, default=None)
parser.add_argument('-vn', '--viewname', type=str, default='cloneVMs')
parser.add_argument('-pre', '--prefix', type=str, default='clone-')
parser.add_argument('-p', '--poweron', action='store_true')
parser.add_argument('-sv', '--showversions', action='store_true')
parser.add_argument('-r', '--runid', type=int, default=None)
parser.add_argument('-x', '--detachnetwork', action='store_true')
parser.add_argument('-w', '--wait', action='store_true')
parser.add_argument('-lf', '--listfolders', action='store_true')

args = parser.parse_args()

vip = args.vip
username = args.username
domain = args.domain
tenant = args.tenant
clustername = args.clustername
mcm = args.mcm
useApiKey = args.useApiKey
password = args.password
noprompt = args.noprompt
mfacode = args.mfacode
emailmfacode = args.emailmfacode
vmnames = args.vmname
vmlist = args.vmlist
vcentername = args.vcentername
datacentername = args.datacentername
computeresource = args.computeresource
resourcepoolname = args.resourcepoolname
foldername = args.foldername
networkname = args.networkname
viewname = args.viewname
prefix = args.prefix
poweron = args.poweron
showversions = args.showversions
runid = args.runid
detachnetwork = args.detachnetwork
wait = args.wait
listfolders = args.listfolders

if showversions is not True:
    if vcentername is None:
        parser.error('the following arguments are required: -vc/--vcentername')
    if datacentername is None:
        parser.error('the following arguments are required: -dc/--datacentername')
    if computeresource is None and listfolders is not True:
        parser.error('the following arguments are required: -cr/--computeresource')

# authenticate
apiauth(vip=vip, username=username, domain=domain, password=password, useApiKey=useApiKey, helios=mcm, prompt=(not noprompt), mfaCode=mfacode, emailMfaCode=emailmfacode, tenantId=tenant)

# if connected to helios or mcm, select access cluster
if mcm or vip.lower() == 'helios.cohesity.com':
    if clustername is not None:
        heliosCluster(clustername)
    else:
        print('-clustername is required when connecting to Helios or MCM')
        exit(1)

# exit if not authenticated
if apiconnected() is False:
    print('authentication failed')
    exit(1)


# gather list function
def gatherList(param=None, filename=None, name='items', required=True):
    items = []
    if param is not None:
        for item in param:
            items.append(item)
    if filename is not None:
        try:
            f = open(filename, 'r')
        except Exception:
            print('text file %s not found' % filename)
            exit(1)
        items += [s.strip() for s in f.readlines() if s.strip() != '']
        f.close()
    if required is True and len(items) == 0:
        print('no %s specified' % name)
        exit(1)
    return sorted(set(items))


# safely get a nested value from dictionaries
def dig(obj, *keys):
    for key in keys:
        if not isinstance(obj, dict) or key not in obj:
            return None
        obj = obj[key]
    return obj


if listfolders is not True or showversions is True:
    vmnames = gatherList(vmnames, vmlist, name='VMs', required=True)


# find the latest backup of a VM and its available versions
def getLatestVM(vmname):
    searchResults = api('get', '/searchvms?entityTypes=kVMware&vmName=%s' % vmname)
    searchResult = []
    if isinstance(searchResults, dict) and searchResults.get('vms', None) is not None:
        searchResult = [v for v in searchResults['vms'] if v['vmDocument']['objectName'].lower() == vmname.lower()]
    if len(searchResult) == 0:
        print('VM %s Not Found' % vmname)
        exit(1)
    return sorted(searchResult, key=lambda v: v['vmDocument']['versions'][0]['snapshotTimestampUsecs'], reverse=True)[0]


# show versions of the first VM and exit
if showversions:
    latestVM = getLatestVM(vmnames[0])
    print('%-14s %s' % ('runId', 'runDate'))
    for version in latestVM['vmDocument']['versions']:
        print('%-14s %s' % (version['instanceId']['jobInstanceId'], usecsToDate(version['instanceId']['jobStartTimeUsecs'])))
    exit(0)

# select vCenter
vCenterList = api('get', '/entitiesOfType?environmentTypes=kVMware&vmwareEntityTypes=kVCenter&vmwareEntityTypes=kStandaloneHost')
if not isinstance(vCenterList, list):
    print('vCenter %s not found' % vcentername)
    exit(1)
vCenter = [v for v in vCenterList if v['displayName'].lower() == vcentername.lower()]
if len(vCenter) == 0:
    print('vCenter %s not found' % vcentername)
    exit(1)
vCenter = vCenter[0]
vCenterId = vCenter['id']

vCenterSources = api('get', 'protectionSources?id=%s&environments=kVMware&includeVMFolders=true&excludeTypes=kDatastore,kVirtualMachine,kVirtualApp,kStoragePod,kNetwork,kDistributedVirtualPortgroup,kTagCategory,kTag&useCachedData=true' % vCenterId)
if not isinstance(vCenterSources, list):
    print('vCenter %s not found' % vcentername)
    exit(1)
vCenterSource = [v for v in vCenterSources if v['protectionSource']['name'].lower() == vcentername.lower()]
if len(vCenterSource) == 0:
    print('vCenter %s not found' % vcentername)
    exit(1)
vCenterSource = vCenterSource[0]

# select data center
dataCenterSource = [d for d in vCenterSource['nodes'][0]['nodes'] if d['protectionSource']['name'].lower() == datacentername.lower()]
if len(dataCenterSource) == 0:
    print('Datacenter %s not found' % datacentername)
    exit(1)
dataCenterSource = dataCenterSource[0]

# select VM folder
vmFolderId = {}
dcname = datacentername.lower()


def walkVMFolders(node, relativePath=None):
    nodeId = node['protectionSource']['id']
    if relativePath is None:
        # root vm folder of the datacenter
        keys = ['/', '/%s/vm' % dcname, '%s/vm' % dcname]
        relativePath = ''
    else:
        keys = [relativePath, '/%s' % relativePath, '/%s/vm/%s' % (dcname, relativePath), '%s/vm/%s' % (dcname, relativePath)]
    for key in keys:
        vmFolderId[key] = nodeId
    for subnode in node.get('nodes', None) or []:
        if dig(subnode, 'protectionSource', 'vmWareProtectionSource', 'type') == 'kFolder':
            subname = subnode['protectionSource']['name'].lower()
            if relativePath == '':
                walkVMFolders(subnode, subname)
            else:
                walkVMFolders(subnode, '%s/%s' % (relativePath, subname))


vmRoot = [n for n in dataCenterSource.get('nodes', []) if dig(n, 'protectionSource', 'vmWareProtectionSource', 'folderType') == 'kVMFolder' or n['protectionSource']['name'].lower() == 'vm']
if len(vmRoot) == 0:
    print('VM folders not found in datacenter %s' % datacentername)
    exit(1)
walkVMFolders(vmRoot[0])

if listfolders:
    for folderPath in sorted(vmFolderId.keys()):
        print(folderPath)
    exit(0)

# select resource pool
resourcePools = api('get', '/resourcePools?vCenterId=%s' % vCenterId)
if not isinstance(resourcePools, list):
    print('no resource pools found for vCenter %s' % vcentername)
    exit(1)
resourcePool = [r for r in resourcePools if (dig(r, 'dataCenter', 'displayName') or '').lower() == datacentername.lower()]
if len(resourcePool) == 0:
    print('Datacenter %s not found' % datacentername)
    exit(1)
resourcePool = [r for r in resourcePool if (dig(r, 'cluster', 'displayName') or '').lower() == computeresource.lower()]
if len(resourcePool) == 0:
    # compute resource is not a cluster, look for a standalone ESXi host
    hostFolder = [n for n in dataCenterSource.get('nodes', []) if dig(n, 'protectionSource', 'vmWareProtectionSource', 'folderType') == 'kHostFolder']
    hostSource = []
    if len(hostFolder) > 0:
        hostSource = [h for h in hostFolder[0].get('nodes', []) if h['protectionSource']['name'].lower() == computeresource.lower()]
    if len(hostSource) == 0:
        print('ESXi Cluster/Host %s not found (use HA cluster name if ESXi hosts are clustered)' % computeresource)
        exit(1)
    resourcePoolSource = [r for r in hostSource[0].get('nodes', []) if dig(r, 'protectionSource', 'vmWareProtectionSource', 'type') == 'kResourcePool']
    if len(resourcePoolSource) == 0:
        print('No resource pool found for ESXi host %s' % computeresource)
        exit(1)
    resourcePoolId = resourcePoolSource[0]['protectionSource']['id']
    resourcePool = [r for r in resourcePools if dig(r, 'resourcePool', 'id') == resourcePoolId]
    if len(resourcePool) == 0:
        print('No resource pool found for ESXi host %s' % computeresource)
        exit(1)
else:
    resourcePool = [r for r in resourcePool if (dig(r, 'resourcePool', 'displayName') or '').lower() == resourcepoolname.lower()]
    if len(resourcePool) == 0:
        print('Resource pool %s not found' % resourcepoolname)
        exit(1)

resourcePoolId = resourcePool[0]['resourcePool']['id']

lookupFolder = foldername.lower()
if len(lookupFolder) > 1:
    lookupFolder = lookupFolder.rstrip('/')
folderId = vmFolderId.get(lookupFolder, None)
if folderId is None:
    print('folder %s not found' % foldername)
    exit(1)

vmFolders = api('get', '/vmwareFolders?resourcePoolId=%s&vCenterId=%s' % (resourcePoolId, vCenterId))
vmFolder = None
if isinstance(vmFolders, dict) and vmFolders.get('vmFolders', None) is not None:
    vmFolder = [f for f in vmFolders['vmFolders'] if f['id'] == folderId]
if vmFolder is None or len(vmFolder) == 0:
    print('folder %s not found' % foldername)
    exit(1)
vmFolder = vmFolder[0]

cloneTask = {
    'name': 'Clone-VM',
    'objects': [],
    'powerStateConfig': {
        'powerOn': False
    },
    'continueRestoreOnError': False,
    'renameRestoredObjectParam': {
        'prefix': prefix
    },
    'restoreParentSource': {
        'type': vCenter['type'],
        'vmwareEntity': vCenter['vmwareEntity'],
        'id': vCenter['id'],
        'displayName': vCenter['displayName'],
        '_entityKey': 'vmwareEntity',
        '_typeEntity': vCenter['vmwareEntity']
    },
    'resourcePoolEntity': resourcePool[0]['resourcePool'],
    'vmwareParams': {
        'targetVmFolder': vmFolder
    },
    'viewName': viewname,
    'restoredObjectsNetworkConfig': {}
}

if poweron:
    cloneTask['powerStateConfig']['powerOn'] = True

if detachnetwork:
    cloneTask['restoredObjectsNetworkConfig'] = {
        'detachNetwork': True,
        'disableNetwork': False
    }
else:
    # select network
    if networkname is None:
        print('network name required')
        exit(1)
    networks = api('get', '/networkEntities?resourcePoolId=%s&vCenterId=%s' % (resourcePoolId, vCenterId))
    network = []
    if isinstance(networks, list):
        network = [n for n in networks if n['displayName'].lower() == networkname.lower()]
    if len(network) == 0:
        print('network %s not found' % networkname)
        exit(1)
    cloneTask['restoredObjectsNetworkConfig'] = {'networkEntity': network[0]}

# select the snapshot of each VM
for vmname in vmnames:
    latestVM = getLatestVM(vmname)
    versions = latestVM['vmDocument']['versions']

    if runid is not None:
        version = [v for v in versions if v['instanceId']['jobInstanceId'] == runid]
        if len(version) == 0:
            print('No snapshot of VM %s from run ID: %s' % (vmname, runid))
            exit(1)
        version = version[0]
    else:
        version = versions[0]
    cloneTask['objects'].append({
        'jobId': latestVM['vmDocument']['objectId']['jobId'],
        'jobUid': latestVM['vmDocument']['objectId']['jobUid'],
        'entity': latestVM['vmDocument']['objectId']['entity'],
        'jobInstanceId': version['instanceId']['jobInstanceId'],
        'startTimeUsecs': version['instanceId']['jobStartTimeUsecs']
    })

response = api('post', '/clone', cloneTask)

taskId = dig(response, 'restoreTask', 'performRestoreTaskState', 'base', 'taskId')
if taskId is None:
    print('clone request failed')
    exit(1)

for vmname in vmnames:
    print('Cloning %s as %s%s...' % (vmname, prefix, vmname))

# wait for clone task to complete
if wait is True:
    finishedStates = ['kCanceled', 'kSuccess', 'kFailure', 'kWarning']
    while True:
        task = api('get', '/restoretasks/%s' % taskId)
        publicStatus = dig(task, 'restoreTask', 'performRestoreTaskState', 'base', 'publicStatus')
        if publicStatus in finishedStates:
            break
        sleep(5)
    print('Clone task completed with status: %s' % publicStatus)
    if publicStatus == 'kFailure':
        print('Error Message: %s' % dig(task, 'restoreTask', 'performRestoreTaskState', 'base', 'error', 'errorMsg'))
    if publicStatus in ['kSuccess', 'kWarning']:
        exit(0)
    else:
        exit(1)
exit(0)
