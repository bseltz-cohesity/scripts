#!/bin/bash

CLUSTER_API_KEY="XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX"
PROTECTION_GROUP_NAME="My Protection Group"
CLUSTER_ENDPOINT="mycluster.mydomain.net"
CLUSTER_USER="myuser"
SCRIPT_ROOT="/epic"

# leave empty to include every running database, or list them: "ORCL FINDB HRDB"
ORACLE_SIDS=""
# running databases to leave alone, such as a mounted standby: "STBY1 TEST2"
SKIP_SIDS=""
ORATAB="/etc/oratab"

MATCH_STRING="created successfully"

# print "user sid" for each running database instance (ASM is not matched)
running_instances() {
    ps -eo user:32,args | awk '$2 ~ /^ora_pmon_/ {sid=$2; sub(/^ora_pmon_/, "", sid); print $1, sid}'
}

# run_sql <sid> <statement>: run as sysdba, returning non-zero on any error
run_sql() {
    local sid=$1 user home
    user=$(running_instances | awk -v s="$sid" '$2 == s {print $1; exit}')
    home=$(awk -F: -v s="$sid" '$1 == s {print $2; exit}' "$ORATAB")
    if [ -z "$user" ] || [ -z "$home" ]
    then
        echo "$sid: not running, or not listed in $ORATAB"
        return 1
    fi
    /bin/sudo -u "$user" /usr/bin/env ORACLE_SID="$sid" ORACLE_HOME="$home" "$home/bin/sqlplus" -S -L / as sysdba <<EOF
WHENEVER OSERROR EXIT FAILURE
WHENEVER SQLERROR EXIT FAILURE
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
$2
EXIT
EOF
}

# databases that are (or may be) in backup mode because of this script
FROZEN_SIDS=()

# take every frozen database out of backup mode, continuing past failures
thaw_all() {
    local sid rc=0
    for sid in "${FROZEN_SIDS[@]}"
    do
        echo "*** THAWING $sid"
        # the log switch archives the redo generated while in backup mode
        if ! { run_sql "$sid" "ALTER DATABASE END BACKUP;" && run_sql "$sid" "ALTER SYSTEM ARCHIVE LOG CURRENT;"; }
        then
            echo "*** THAW FAILED: $sid"
            rc=1
        fi
    done
    FROZEN_SIDS=()
    return $rc
}

# take databases out of backup mode if the script exits early
cleanup() {
    if [ ${#FROZEN_SIDS[@]} -gt 0 ]
    then
        echo "*** UNEXPECTED EXIT: STARTING THAW"
        thaw_all
    fi
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

echo "*** PROTECTION GROUP NAME: $PROTECTION_GROUP_NAME"
echo "*** CHECKING FOR EXISTING RUN"

python $SCRIPT_ROOT/jobRunning.py -v $CLUSTER_ENDPOINT -u $CLUSTER_USER -i -pwd $CLUSTER_API_KEY -j "$PROTECTION_GROUP_NAME"
LAST_RUN_STATUS=$?

if [ $LAST_RUN_STATUS -ne 0 ]
then
    echo "*** JOB: ALREADY RUNNING"
    exit 0
fi

SIDS=${ORACLE_SIDS:-$(running_instances | awk '{print $2}')}
TARGETS=()
for SID in $SIDS
do
    case " $SKIP_SIDS " in
        *" $SID "*) echo "*** SKIPPING $SID" ;;
        *) TARGETS+=("$SID") ;;
    esac
done
if [ ${#TARGETS[@]} -eq 0 ]
then
    echo "*** NO DATABASES FOUND"
    exit 1
fi
echo "*** DATABASES: ${TARGETS[*]}"

# check every database before changing any of them
for SID in "${TARGETS[@]}"
do
    CHECK=$(run_sql "$SID" "SELECT d.log_mode || ':' || i.status || ':' || (SELECT COUNT(*) FROM v\$backup WHERE status = 'ACTIVE') FROM v\$database d, v\$instance i;")
    if [ $? -ne 0 ] || [ "$(echo $CHECK)" != "ARCHIVELOG:OPEN:0" ]
    then
        echo "*** $SID NOT READY (expected ARCHIVELOG:OPEN:0): $CHECK"
        exit 1
    fi
done

echo "*** STARTING FREEZE"
for SID in "${TARGETS[@]}"
do
    echo "*** FREEZING $SID"
    FROZEN_SIDS+=("$SID")    # add first, so a partial BEGIN BACKUP is also undone
    if ! run_sql "$SID" "ALTER DATABASE BEGIN BACKUP;"
    then
        echo "*** FREEZE UNSUCCESSFUL: $SID"
        exit 1
    fi
done
echo "*** FREEZE SUCCESSFUL"

echo "*** STARTING PROTECTION RUN"
python $SCRIPT_ROOT/backupNow.py -v $CLUSTER_ENDPOINT -u $CLUSTER_USER -i -p $CLUSTER_API_KEY -j "$PROTECTION_GROUP_NAME" -q -s 10 -es "$MATCH_STRING" -est 300
RUN_STATUS=$?
if [ $RUN_STATUS -eq 0 ]
then
    echo "*** RUN START STATE: SUCCESSFUL"
else
    echo "*** RUN START STATE: UNSUCCESSFUL"
fi

echo "*** STARTING THAW"
if ! thaw_all
then
    exit 1
fi
echo "*** THAW SUCCESSFUL"

if [ $RUN_STATUS -ne 0 ]
then
    exit 1
fi
exit 0
