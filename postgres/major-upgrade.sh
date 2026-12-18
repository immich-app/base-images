#!/usr/bin/env bash
# Upgrades an older cluster to this image's major into $PGDATA. The older cluster is $PGDATAOLD,
# or else the only one found in the folders that these images and upstream's have used.
# It keeps no state files: every run reads the volume and converges on the same end state.
# shellcheck disable=SC2155
set -euo pipefail

# shellcheck source=postgres/log.sh
. /usr/local/bin/log.sh

FOUND_CLUSTERS=()
for dir in /var/lib/postgresql{,/data}{,/[0-9][0-9]} /var/lib/postgresql/[0-9][0-9]/docker{,/[0-9][0-9]}; do
  if [[ -s $dir/PG_VERSION ]]; then FOUND_CLUSTERS+=("$dir"); fi
done
readonly FOUND_CLUSTERS
# the entrypoint resolved DB_* and *_FILE into POSTGRES_*
export PGUSER="${POSTGRES_USER:-postgres}"
export PGDATABASE="${POSTGRES_DB:-$PGUSER}" PGPASSWORD="${POSTGRES_PASSWORD:-}"
readonly PGUSER PGDATABASE PGPASSWORD
readonly NEW_CLUSTER="$(realpath -m "$PGDATA")"
readonly NEW_MAJOR="${PG_MAJOR:?}"
readonly OLD_CLUSTER="$(realpath -m "${PGDATAOLD:-${FOUND_CLUSTERS[0]:-/nonexistent}}")"
readonly OLD_MAJOR="$(cat "$OLD_CLUSTER/PG_VERSION" 2>/dev/null || true)" # empty when there is no cluster
readonly STAGED_CLUSTER="$NEW_CLUSTER.tmp"
if [[ $NEW_CLUSTER == "$OLD_CLUSTER"/* ]]; then # the old cluster's folder also holds the new one, so it cannot be renamed
  readonly OLD_CLUSTER_BACKUP="$OLD_CLUSTER/$OLD_MAJOR.bak"
else
  readonly OLD_CLUSTER_BACKUP="$OLD_CLUSTER.bak"
fi
readonly OLD_BIN="/usr/lib/postgresql/$OLD_MAJOR/bin"
readonly NEW_BIN="/usr/lib/postgresql/$NEW_MAJOR/bin"
readonly WORK=/tmp/major-upgrade # sockets and logs
readonly CONFIG_FILES=(postgresql.conf postgresql.auto.conf postgresql.override.conf pg_hba.conf pg_ident.conf)
readonly ROOT_CLUSTER_ENTRIES=(base global pg_commit_ts pg_dynshmem pg_logical pg_multixact
  pg_notify pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp
  pg_subtrans pg_tblspc pg_twophase pg_wal pg_xact "${CONFIG_FILES[@]}"
  postmaster.opts postmaster.pid current_logfiles log pg_log
  backup_label.old tablespace_map.old
  pg_vectors pgsql_tmp_vchord_sampling) # the last two belong to pgvecto.rs and vchord

main() {
  local new_major
  new_major="$(cat "$NEW_CLUSTER/PG_VERSION" 2>/dev/null || true)"
  if [[ $new_major == "$NEW_MAJOR" ]]; then
    if [[ -n $OLD_MAJOR && $OLD_MAJOR != "$NEW_MAJOR" && -d $OLD_CLUSTER_BACKUP && ! -e $OLD_CLUSTER_BACKUP/PG_VERSION ]]; then
      log "Completing the move of the old cluster"
      archive_old_cluster
    fi
    return
  fi
  [[ -z $(ls -A "$NEW_CLUSTER" 2>/dev/null) ]] ||
    die "PGDATA ($NEW_CLUSTER), where the upgraded cluster is created, already holds ${new_major:+PostgreSQL }${new_major:-other files}" \
      "Set PGDATA to a new folder in the same volume, e.g. $NEW_CLUSTER/$NEW_MAJOR${new_major:+, and PGDATAOLD to $NEW_CLUSTER}"
  [[ -z ${PGDATAOLD:-} || -n $OLD_MAJOR ]] || die "There is no cluster in PGDATAOLD ($PGDATAOLD)"
  if [[ -z $OLD_MAJOR || $OLD_MAJOR == "$NEW_MAJOR" ]]; then return; fi

  [[ -n ${PGDATAOLD:-} || ${#FOUND_CLUSTERS[@]} == 1 ]] ||
    die "Found several clusters: ${FOUND_CLUSTERS[*]}" "Set PGDATAOLD to the one to upgrade"
  [[ -x $OLD_BIN/postgres ]] || die "This image cannot upgrade PostgreSQL $OLD_MAJOR"
  mkdir -p "$(dirname "$NEW_CLUSTER")"
  [[ $(mount_of "$OLD_CLUSTER") == "$(mount_of "$(dirname "$NEW_CLUSTER")")" ]] ||
    die "PostgreSQL $OLD_MAJOR in $OLD_CLUSTER and the new cluster in $NEW_CLUSTER must be in the same volume"

  if [[ $(id -u) == 0 ]]; then
    # postgres creates the new cluster and the backup in these folders, which upstream's entrypoint leaves owned by root
    chown postgres "$(dirname "$NEW_CLUSTER")" "$(dirname "$OLD_CLUSTER_BACKUP")"
    exec gosu postgres "$0" # postgres's tools refuse to run as root
  fi

  [[ -z $(ls -A "$OLD_CLUSTER_BACKUP" 2>/dev/null) ]] ||
    die "$OLD_CLUSTER_BACKUP already holds the backup of an earlier upgrade: move it elsewhere or delete it, then start this image again"
  # a backup folder without PG_VERSION means the old cluster still has to be moved
  [[ -d $OLD_CLUSTER_BACKUP ]] || mkdir -m 700 "$OLD_CLUSTER_BACKUP"

  log "Upgrading PostgreSQL $OLD_MAJOR in $OLD_CLUSTER to $NEW_MAJOR in $NEW_CLUSTER"
  rm -rf "$STAGED_CLUSTER" "$WORK" # left by an interrupted attempt
  rm -f "$OLD_CLUSTER/postmaster.pid" # left behind when this container was killed
  mkdir "$WORK"
  if ! getent passwd "$(id -u)" >/dev/null; then fake_passwd_entry; fi # a rootless container may run as any uid
  init_staged_cluster
  drop_vector_extensions_from_old_cluster
  transfer_with_pg_upgrade
  copy_config_files # after the transfer: the old pg_hba.conf could lock pg_upgrade out of the new cluster
  log "Committing the new cluster"
  mv -T "$STAGED_CLUSTER" "$NEW_CLUSTER"
  archive_old_cluster
  log "Major upgrade $OLD_MAJOR -> $NEW_MAJOR complete"
}

new_cluster_is_inside_old() { [[ $NEW_CLUSTER == "$OLD_CLUSTER"/* ]]; }
mount_of() { findmnt -no TARGET -T "$1"; }

fake_passwd_entry() { # initdb refuses to run without one
  local nss=(/usr/lib/*/libnss_wrapper.so)
  printf 'postgres:x:%s:%s::%s:/bin/false\n' "$(id -u)" "$(id -g)" "$WORK" >"$WORK/passwd"
  printf 'postgres:x:%s:\n' "$(id -g)" >"$WORK/group"
  export LD_PRELOAD="${nss[0]}" NSS_WRAPPER_PASSWD="$WORK/passwd" NSS_WRAPPER_GROUP="$WORK/group"
}

init_staged_cluster() {
  log "Initializing the new cluster"
  local control checksums=--data-checksums # pg_upgrade requires them to match the old cluster's
  control="$(LC_ALL=C "$OLD_BIN/pg_controldata" "$OLD_CLUSTER")"
  if grep -q '^Data page checksum version: *0$' <<<"$control"; then checksums=--no-data-checksums; fi
  "$NEW_BIN/initdb" --no-sync -D "$STAGED_CLUSTER" -U "$PGUSER" -A trust "$checksums" >/dev/null # pg_upgrade syncs it later
}

drop_vector_extensions_from_old_cluster() { # pg_upgrade cannot transfer them across versions
  log "Dropping the vchord and pgvecto.rs extensions"
  local database databases
  "$OLD_BIN/pg_ctl" -D "$OLD_CLUSTER" -w -l "$WORK/old.log" \
    -o "-k $WORK -c listen_addresses= -c shared_preload_libraries=vchord.so" start >/dev/null ||
    { cat "$WORK/old.log"; die "The old cluster failed to start"; }
  trap '"$OLD_BIN/pg_ctl" -D "$OLD_CLUSTER" -m fast -w stop >/dev/null; trap - EXIT RETURN' EXIT RETURN
  databases="$("$NEW_BIN/psql" -X -At -h "$WORK" -c "SELECT datname FROM pg_database WHERE datallowconn")" ||
    die "Could not connect to the old cluster as $PGUSER"
  while IFS= read -r database; do
    "$NEW_BIN/psql" -X -q -h "$WORK" -d "$database" -v ON_ERROR_STOP=1 \
      -c "DROP EXTENSION IF EXISTS vectors" -c "DROP EXTENSION IF EXISTS vchord CASCADE" ||
      die "Could not drop vchord or pgvecto.rs from the '$database' database of the old cluster" \
        "If pgvecto.rs is still in use, at your risk, you may start the previous image and remove the extension" \
        "by connecting to the '$database' database and running 'DROP EXTENSION IF EXISTS vectors CASCADE;'." \
        "This deletes the embeddings in '$database' associated with pgvecto.rs."
  done <<<"$databases"
}

transfer_with_pg_upgrade() {
  local mode=--copy-file-range
  log "Transferring $OLD_MAJOR -> $NEW_MAJOR"
  while true; do
    if (cd "$WORK" && LC_MESSAGES=C "$NEW_BIN/pg_upgrade" "$mode" \
      --old-bindir="$OLD_BIN" --new-bindir="$NEW_BIN" \
      --old-datadir="$OLD_CLUSTER" --new-datadir="$STAGED_CLUSTER" \
      --old-options "-c shared_preload_libraries=vchord.so" \
      --socketdir="$WORK" >"$WORK/pg_upgrade.log" 2>&1); then
      return
    fi
    if [[ $mode == --copy-file-range ]] && grep -q 'could not copy file range' "$WORK/pg_upgrade.log"; then
      warn "copy_file_range is not supported on this host/filesystem; retrying with --copy"
      rm -rf "$STAGED_CLUSTER"
      init_staged_cluster
      mode=--copy
      continue
    fi
    cat "$WORK/pg_upgrade.log"
    find "$STAGED_CLUSTER/pg_upgrade_output.d" -type f \( -name '*.log' -o -name '*.txt' \) -exec tail -n 20 -v {} + || true
    rm -rf "$STAGED_CLUSTER"
    die "pg_upgrade failed; try again after addressing the above issues"
  done
}

copy_config_files() {
  local file
  for file in "${CONFIG_FILES[@]}"; do
    if [[ -f $OLD_CLUSTER/$file ]]; then cp "$OLD_CLUSTER/$file" "$STAGED_CLUSTER/"; fi
  done
  sed -i '/^\s*shared_preload_libraries.*vectors/d' "$STAGED_CLUSTER"/postgresql*.conf # ensure no vectors preload
}

archive_old_cluster() {
  local entry restore="rename $OLD_CLUSTER_BACKUP back to $OLD_CLUSTER"
  if new_cluster_is_inside_old; then # PG_VERSION goes last, marking the move unfinished until then
    restore="move the contents of $OLD_CLUSTER_BACKUP back into $OLD_CLUSTER"
    for entry in "${ROOT_CLUSTER_ENTRIES[@]}" PG_VERSION; do
      if [[ -e $OLD_CLUSTER/$entry || -L $OLD_CLUSTER/$entry ]]; then mv -T "$OLD_CLUSTER/$entry" "$OLD_CLUSTER_BACKUP/$entry"; fi
    done
  else
    mv -T "$OLD_CLUSTER" "$OLD_CLUSTER_BACKUP"
  fi
  log "Archived old cluster to $OLD_CLUSTER_BACKUP; you may delete that folder once everything looks good. To roll back to it, delete $NEW_CLUSTER, $restore and switch to the previous image and volume mount"
}

main
warn "This image is only for upgrading PostgreSQL: switch to the same tag without -upgrade"
