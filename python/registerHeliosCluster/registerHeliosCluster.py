#!/usr/bin/env python
"""Re-register one or more Cohesity clusters with Helios

-rr, --refreshregistration : unregister, wait, new claim token, register
-un, --unregister          : unregister only (and wait for removal)
-rg, --register            : new claim token, register only

Use -c/-cv for one cluster, or -f (csv file) for many
"""

### import pyhesity wrapper module
from pyhesity import *
import argparse
import csv
import sys
import time

### command line arguments
parser = argparse.ArgumentParser()
# helios authentication
parser.add_argument('-v', '--vip', type=str, default='helios.cohesity.com')
parser.add_argument('-u', '--username', type=str, default='helios')
parser.add_argument('-d', '--domain', type=str, default='local')
parser.add_argument('-t', '--tenant', type=str, default=None)
parser.add_argument('-mcm', '--mcm', action='store_true')
parser.add_argument('-i', '--useApiKey', action='store_true')
parser.add_argument('-pwd', '--password', type=str, default=None)
parser.add_argument('-np', '--noprompt', action='store_true')
parser.add_argument('-m', '--mfacode', type=str, default=None)
parser.add_argument('-e', '--emailmfacode', action='store_true')
# workflow (choose one)
parser.add_argument('-rr', '--refreshregistration', action='store_true')
parser.add_argument('-un', '--unregister', action='store_true')
parser.add_argument('-rg', '--register', action='store_true')
# one cluster: name in helios (required for -rr and -un)
parser.add_argument('-c', '--clustername', type=str, default=None)
# one cluster: direct connection (required for -rr and -rg)
parser.add_argument('-cv', '--clustervip', type=str, default=None)
# many clusters: csv with columns clustername, clustervip
# (optional columns: clusterusername, clusterdomain, clusteruseapikey)
parser.add_argument('-f', '--csvfile', type=str, default=None)
# direct cluster authentication (defaults for all clusters)
parser.add_argument('-cu', '--clusterusername', type=str, default=None)
parser.add_argument('-cd', '--clusterdomain', type=str, default='local')
parser.add_argument('-cp', '--clusterpassword', type=str, default=None)
parser.add_argument('-ck', '--clusteruseapikey', action='store_true')
parser.add_argument('-cm', '--clustermfacode', type=str, default=None)
# behavior
parser.add_argument('-tn', '--tokenname', type=str, default=None)
parser.add_argument('-ps', '--pollseconds', type=int, default=15)
parser.add_argument('-ts', '--timeoutseconds', type=int, default=900)
parser.add_argument('-rs', '--registerretryseconds', type=int, default=300)

args = parser.parse_args()

vip = args.vip
username = args.username
domain = args.domain
tenant = args.tenant
mcm = args.mcm
useApiKey = args.useApiKey
password = args.password
noprompt = args.noprompt
mfacode = args.mfacode
emailmfacode = args.emailmfacode
refreshregistration = args.refreshregistration
unregister = args.unregister
register = args.register
clustername = args.clustername
clustervip = args.clustervip
csvfile = args.csvfile
clusterusername = args.clusterusername
clusterdomain = args.clusterdomain
clusterpassword = args.clusterpassword
clusteruseapikey = args.clusteruseapikey
clustermfacode = args.clustermfacode
tokenname = args.tokenname
pollseconds = args.pollseconds
timeoutseconds = args.timeoutseconds
registerretryseconds = args.registerretryseconds

# validate workflow selection
if [refreshregistration, unregister, register].count(True) != 1:
    print('Please specify exactly one of: -rr (--refreshregistration), -un (--unregister), -rg (--register)')
    sys.exit(1)
doUnregister = refreshregistration or unregister
doRegister = refreshregistration or register

results = []


def addResult(name, status):
    results.append((name, status))


def parseBool(value):
    return str(value).strip().lower() in ['true', 'yes', 'y', '1']


# build the list of clusters to process ======================
targets = []

if csvfile is not None:
    if clustername is not None or clustervip is not None:
        print('Use either -f (--csvfile) or -c/-cv, not both')
        sys.exit(1)
    try:
        # utf-8-sig tolerates a byte order mark from Excel
        with open(csvfile, 'r', encoding='utf-8-sig', newline='') as csvhandle:
            rows = [{str(k).strip().lower(): (v or '').strip() for k, v in row.items() if k is not None} for row in csv.DictReader(csvhandle)]
    except Exception as e:
        print('Unable to read CSV file %s: %s' % (csvfile, e))
        sys.exit(1)
    if len(rows) == 0:
        print('CSV file %s contains no rows' % csvfile)
        sys.exit(1)
    if doUnregister and 'clustername' not in rows[0]:
        print('CSV file must have a clustername column')
        sys.exit(1)
    if doRegister and 'clustervip' not in rows[0]:
        print('CSV file must have a clustervip column')
        sys.exit(1)
    rownumber = 1
    for row in rows:
        rownumber += 1
        rowname = row.get('clustername', '')
        rowvip = row.get('clustervip', '')
        label = rowname or rowvip or 'CSV row %s' % rownumber
        if doUnregister and rowname == '':
            addResult(label, 'skipped: clustername is empty')
            continue
        if doRegister and rowvip == '':
            addResult(label, 'skipped: clustervip is empty')
            continue
        rowusername = row.get('clusterusername', '') or clusterusername
        if doRegister and not rowusername:
            addResult(label, 'skipped: no cluster username (add a clusterusername column or use -cu)')
            continue
        rowuseapikey = clusteruseapikey
        if row.get('clusteruseapikey', '') != '':
            rowuseapikey = parseBool(row['clusteruseapikey'])
        targets.append({
            'name': rowname,
            'label': label,
            'vip': rowvip,
            'username': rowusername,
            'domain': row.get('clusterdomain', '') or clusterdomain,
            'useApiKey': rowuseapikey
        })
else:
    if doUnregister and clustername is None:
        print('-c (--clustername) is required with -rr or -un')
        sys.exit(1)
    if doRegister and clustervip is None:
        print('-cv (--clustervip) is required with -rr or -rg')
        sys.exit(1)
    if doRegister and not clusterusername:
        print('-cu (--clusterusername) is required with -rr or -rg')
        sys.exit(1)
    targets.append({
        'name': clustername,
        'label': clustername or clustervip,
        'vip': clustervip,
        'username': clusterusername,
        'domain': clusterdomain,
        'useApiKey': clusteruseapikey
    })


def apiOk(result):
    """api() returns None or 'error' when quiet and the call fails ('' is a good 204 response)"""
    return result is not None and result != 'error'


# authenticate directly to a cluster
def connectToCluster(target, quiet=False):
    apidrop()
    apiauth(vip=target['vip'], username=target['username'], domain=target['domain'], password=clusterpassword, useApiKey=target['useApiKey'], prompt=(not noprompt), mfaCode=clustermfacode, quiet=(True if quiet else None))
    return apiconnected() is True


# authenticate to helios
# (no cluster is selected, calls must go to helios itself)
def connectToHelios():
    apidrop()
    apiauth(vip=vip, username=username, domain=domain, password=password, useApiKey=useApiKey, helios=mcm, prompt=(not noprompt), mfaCode=mfacode, emailMfaCode=emailmfacode, tenantId=tenant)
    return apiconnected() is True


# process one cluster, returns 'OK' or a failure message =====
def processCluster(target):

    thisName = target['name']

    # authenticate to helios
    if connectToHelios() is not True:
        return 'failed: not authenticated to Helios'

    # unregister workflow ====================================
    if doUnregister:

        # find the cluster in helios
        connectedClusters = api('get', 'clusters/connectionStatus', mcm=True, quiet=True)
        if not isinstance(connectedClusters, list):
            print('Unable to get cluster list from Helios: %s' % LAST_API_ERROR())
            return 'failed: unable to get cluster list from Helios'
        thisCluster = [c for c in connectedClusters if c['name'].lower() == thisName.lower()]
        if len(thisCluster) == 0:
            print('Cluster %s not found (or not connected) in Helios' % thisName)
            return 'failed: not found (or not connected) in Helios'
        if len(thisCluster) > 1:
            print('More than one cluster named %s found in Helios' % thisName)
            return 'failed: more than one cluster with this name in Helios'
        thisCluster = thisCluster[0]
        thisClusterId = thisCluster.get('clusterId', None)
        thisIncarnationId = thisCluster.get('clusterIncarnationId', None)
        if thisClusterId is None or thisIncarnationId is None:
            print('Could not determine clusterId / clusterIncarnationId for %s' % thisName)
            return 'failed: could not determine clusterId / clusterIncarnationId'

        # unregister the cluster
        print('Unregistering %s (%s) from %s...' % (thisName, thisClusterId, vip))
        unregisterParams = {
            'clusterUids': [
                {
                    'clusterId': thisClusterId,
                    'clusterIncarnationId': thisIncarnationId
                }
            ]
        }
        result = api('post', 'mcm/clusters/registrations', unregisterParams, quiet=True)
        if apiOk(result) is False:
            print('Unregister failed: %s' % LAST_API_ERROR())
            return 'failed: unregister failed (%s)' % LAST_API_ERROR()

        # wait for the cluster to disappear from helios
        print('Waiting for %s to disappear from Helios...' % thisName)
        waitStart = time.time()
        gone = False
        while True:
            status = api('get', 'clusters/connectionStatus', mcm=True, quiet=True)
            if isinstance(status, list):
                if len([c for c in status if c['clusterId'] == thisClusterId]) == 0:
                    gone = True
                    break
            if (time.time() - waitStart) >= timeoutseconds:
                break
            time.sleep(pollseconds)
        if gone is False:
            print('Timed out after %s seconds waiting for %s to be removed from Helios' % (timeoutseconds, thisName))
            return 'failed: timed out waiting for removal from Helios (unregister was requested)'
        print('%s is no longer registered' % thisName)

    # register workflow ======================================
    if doRegister:

        # generate a new claim token (expires in 15 minutes)
        thisTokenName = tokenname
        if thisTokenName is None:
            thisTokenName = '%s %s' % (target['label'], time.strftime('%Y-%m-%d %H:%M'))
        claim = api('post', 'mcm/claim-tokens', {'name': thisTokenName, 'clusterProvider': 'kMCMCohesity'}, v=2, quiet=True)
        if not isinstance(claim, dict) or 'token' not in claim or claim['token'] is None:
            print('Failed to create claim token: %s' % LAST_API_ERROR())
            if refreshregistration is True:
                print('%s is currently UNREGISTERED. Re-run with -rg to finish.' % thisName)
                return 'failed: claim token not created, cluster is UNREGISTERED (re-run with -rg)'
            return 'failed: claim token not created'
        registrationToken = claim['token']

        # authenticate directly to the cluster
        # (authenticate again: the helios session replaced the preflight session)
        if connectToCluster(target) is not True:
            print('Not authenticated to %s' % target['vip'])
            print('Claim token (expires in 15 minutes):\n%s' % registrationToken)
            if doUnregister:
                return 'failed: not authenticated to cluster, cluster is UNREGISTERED (re-run with -rg)'
            return 'failed: not authenticated to cluster'

        # after an unregister, give the cluster time to settle before the first attempt
        if doUnregister:
            print('Waiting %s seconds before registering...' % pollseconds)
            time.sleep(pollseconds)
        print('Registering %s to Helios...' % target['vip'])

        # retry while the cluster still reports that it is registered
        # (helios may list the cluster as removed before the cluster is ready to register again)
        registerStart = time.time()
        registerError = ''
        while True:
            result = api('post', 'helios-registration', {'registrationToken': registrationToken}, v=2, quiet=True)
            if apiOk(result) is True:
                registerError = ''
                break
            registerError = str(LAST_API_ERROR())
            if 'already registered' in registerError.lower() and (time.time() - registerStart) < registerretryseconds:
                print('Cluster still reports that it is registered, retrying in %s seconds...' % pollseconds)
                time.sleep(pollseconds)
                continue
            break
        if registerError != '':
            print('Registration failed: %s' % registerError)
            print('Claim token (expires in 15 minutes):\n%s' % registrationToken)
            if doUnregister:
                return 'failed: registration failed, cluster is UNREGISTERED (re-run with -rg): %s' % registerError
            return 'failed: registration failed: %s' % registerError
        print('Registration submitted to Helios')
    return 'OK'


# preflight: confirm we can authenticate to every cluster BEFORE we change anything
readyTargets = []
if doRegister:
    for target in targets:
        print('Preflight: authenticating to %s...' % target['vip'])
        if connectToCluster(target, quiet=True) is True:
            readyTargets.append(target)
        else:
            print('Preflight failed: not authenticated to %s. Nothing has been changed for %s.' % (target['vip'], target['label']))
            addResult(target['label'], 'skipped: preflight failed (nothing changed)')
    if len(readyTargets) > 0:
        print('Preflight OK for %s of %s cluster(s)' % (len(readyTargets), len(targets)))
else:
    readyTargets = targets

# process each cluster
for target in readyTargets:
    print('\n=== %s ===' % target['label'])
    addResult(target['label'], processCluster(target))

# summary ====================================================
if len(results) > 1:
    print('\nSummary:')
    width = max([len(r[0]) for r in results] + [7])
    print('%s  %s' % ('Cluster'.ljust(width), 'Result'))
    print('%s  %s' % ('-' * width, '------'))
    for r in results:
        print('%s  %s' % (r[0].ljust(width), r[1]))

if len([r for r in results if r[1] != 'OK']) > 0:
    sys.exit(1)
sys.exit(0)
