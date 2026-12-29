#!/bin/bash

# VMware Tools runs this as root, with a minimal environment
PATH=/usr/sbin:/usr/bin:/sbin:/bin

# settings
TESTING=0
# leave empty to include every running database, or list them: "ORCL FINDB HRDB"
ORACLE_SIDS=""
# running databases to leave alone, such as a mounted standby: "STBY1 TEST2"
SKIP_SIDS=""
ORATAB="/etc/oratab"
LOG="/tmp/cohesity_snap.log"
# databases this script put into backup mode, so thaw only releases those
STATE_FILE="/var/run/oracle_hotbackup.sids"
SQL_TIMEOUT=300

log() {
    echo "$(date) : $*" >> "$LOG"
}

# print "user sid" for each running database instance (ASM is not matched)
running_instances() {
    ps -eo user:32,args | awk '$2 ~ /^ora_pmon_/ {sid=$2; sub(/^ora_pmon_/, "", sid); print $1, sid}'
}

# run_sql <sid> <statement>: run as sysdba, returning non-zero on any error
run_sql() {
    local sid=$1 user home
    user=$(running_instances | awk -v s="$sid" '$2 == s {print $1; exit}')
    home=$(awk -F: -v s="$sid" '$1 == s {print $2; exit}' "$ORATAB")
    if [[ -z $user || -z $home ]]; then
        echo "$sid: not running, or not listed in $ORATAB"
        return 1
    fi
    timeout $SQL_TIMEOUT runuser -u "$user" -- env ORACLE_SID="$sid" ORACLE_HOME="$home" "$home/bin/sqlplus" -S -L / as sysdba <<EOF
WHENEVER OSERROR EXIT FAILURE
WHENEVER SQLERROR EXIT FAILURE
SET HEADING OFF FEEDBACK OFF PAGESIZE 0
$2
EXIT
EOF
}

# take every database in the state file out of backup mode
thaw_all() {
    local sid rc=0 failed=()
    if [[ ! -s $STATE_FILE ]]; then
        log "No databases to thaw"
        return 0
    fi
    for sid in $(cat "$STATE_FILE"); do
        log "Thawing $sid"
        # the log switch archives the redo generated while in backup mode
        if ! { run_sql "$sid" "ALTER DATABASE END BACKUP;" && run_sql "$sid" "ALTER SYSTEM ARCHIVE LOG CURRENT;"; } >> "$LOG" 2>&1; then
            log "Thaw failed for $sid ****"
            failed+=("$sid")
            rc=1
        fi
    done
    # keep failed databases listed so that thaw can be run again
    if [[ ${#failed[@]} -gt 0 ]]; then
        echo "${failed[*]}" > "$STATE_FILE"
    else
        rm -f "$STATE_FILE"
    fi
    return $rc
}

freeze_failed() {
    log "Freeze failed: $* ****"
    thaw_all
    exit 1
}

freeze_all() {
    local sid sids check targets=()

    sids=${ORACLE_SIDS:-$(running_instances | awk '{print $2}')}
    for sid in $sids; do
        case " $SKIP_SIDS " in
            *" $sid "*) log "Skipping $sid" ;;
            *) targets+=("$sid") ;;
        esac
    done
    if [[ ${#targets[@]} -eq 0 ]]; then
        log "Freeze failed: no databases found ****"
        exit 1
    fi

    # check every database before changing any of them
    for sid in "${targets[@]}"; do
        check=$(run_sql "$sid" "SELECT d.log_mode || ':' || i.status || ':' || (SELECT COUNT(*) FROM v\$backup WHERE status = 'ACTIVE') FROM v\$database d, v\$instance i;" 2>&1)
        if [[ $? -ne 0 || $(echo $check) != "ARCHIVELOG:OPEN:0" ]]; then
            log "Freeze failed: $sid not ready (expected ARCHIVELOG:OPEN:0): $check ****"
            exit 1
        fi
    done

    trap 'freeze_failed "interrupted"' HUP INT TERM
    : > "$STATE_FILE" || { log "Freeze failed: cannot write $STATE_FILE ****"; exit 1; }
    for sid in "${targets[@]}"; do
        log "Freezing $sid"
        echo "$sid" >> "$STATE_FILE"    # record first, so a partial BEGIN BACKUP is also undone
        run_sql "$sid" "ALTER DATABASE BEGIN BACKUP;" >> "$LOG" 2>&1 || freeze_failed "$sid"
    done
}

if [[ $1 == "freeze" ]]
then

    echo "This section is executed before the VM snapshot is created"

    if [[ $TESTING -eq 1 ]]; then
        log "Test Mode (no freeze)"
    else
        log "Performing freeze"
        freeze_all
        log "Freeze successful"
    fi

elif [[ $1 == "freezeFail" ]]
then

    echo "This section is executed when a problem occurs during snapshot creation and cleanup is needed since thaw is not executed"

    if [[ $TESTING -eq 1 ]]; then
        log "Test Mode (no thaw)"
    else
        log "Performing thaw after failed snapshot"
        thaw_all || exit 1
    fi

elif [[ $1 == "thaw" ]]
then

    echo "This section is executed after the snapshot has been created"

    if [[ $TESTING -eq 1 ]]; then
        log "Test Mode (no thaw)"
    else
        log "Performing thaw"
        thaw_all || exit 1
    fi

else

    echo "Usage: $(basename "$0") [ freeze | freezeFail | thaw ]"
    log "I got bad syntax"
    exit 1

fi
