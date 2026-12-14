#!/usr/bin/env bash

set -eo pipefail

# shellcheck source=postgres/log.sh
. /usr/local/bin/log.sh

# upstream entrypoint runs the server for a command that starts with a flag
if [[ "${1:-}" == -* ]]; then set -- postgres "$@"; fi

# if the volume is still mounted at the pre-18 path, keep the cluster on it in a $PG_MAJOR folder
if ((PG_MAJOR >= 18)) && mountpoint -q /var/lib/postgresql/data && [[ "$PGDATA" == "/var/lib/postgresql/$PG_MAJOR/docker" ]]; then
  export PGDATA="/var/lib/postgresql/data/$PG_MAJOR"
fi

# keep running a cluster in the data/$PG_MAJOR layout
for previous in "$PGDATA/$PG_MAJOR" /var/lib/postgresql{/data,}/"$PG_MAJOR"; do
  if [[ ! -s "$PGDATA/PG_VERSION" && -s "$previous/PG_VERSION" ]]; then export PGDATA="$previous"; fi
done

fsdir="$PGDATA"
until [[ -d "$fsdir" ]]; do fsdir=$(dirname "$fsdir"); done
fstype=$(stat -f -c %T "$fsdir")

case "$fstype" in
  ext2/ext3|ext4|xfs|btrfs|zfs|f2fs|tmpfs) ;;
  *)
    if [[ "${IGNORE_DATABASE_FSTYPE,,}" != "true" ]]; then
      die "PGDATA is on '$fstype', which is not safe for a PostgreSQL database." \
        "Network shares (NFS/SMB), Windows drives, and VM shared folders will corrupt your data." \
        "Point PGDATA at local Linux storage or use a named container volume." \
        "To bypass at your own risk, set IGNORE_DATABASE_FSTYPE=true."
    fi
    warn "proceeding on unsafe filesystem '$fstype'"
    ;;
esac

# shellcheck source=postgres/set-env.sh
. /usr/local/bin/set-env.sh

# only the -upgrade image ships this; as in upstream's entrypoint, only the server command runs it
if [[ "${1:-}" == postgres && -x /usr/local/bin/major-upgrade.sh ]]; then
  /usr/local/bin/major-upgrade.sh
fi

# upstream only refuses to create a cluster next to an existing one when PGDATA is its default
if [[ "${1:-}" == postgres && ! -s "$PGDATA/PG_VERSION" ]]; then
  for dir in /var/lib/postgresql{,/data}{,/[0-9][0-9]} /var/lib/postgresql/[0-9][0-9]/docker{,/[0-9][0-9]}; do
    if [[ -s "$dir/PG_VERSION" ]]; then
      die "Found PostgreSQL $(cat "$dir/PG_VERSION") in $dir, but no cluster in $PGDATA. A new cluster is not created next to an existing one." \
        "To upgrade that cluster, use the -upgrade variant of this image. Otherwise, set PGDATA to the cluster to run, or move the other one out of the volume."
    fi
  done
fi

: "${DB_STORAGE_TYPE:=SSD}"

case "${DB_STORAGE_TYPE^^}" in
  SSD|HDD)
    log "Using ${DB_STORAGE_TYPE^^} storage"
    cp -n --preserve=mode "/var/postgresql-conf-tpl/postgresql.${DB_STORAGE_TYPE,,}.conf" /etc/postgresql/postgresql.conf
    sed -i "s@##PGDATA@$PGDATA@" /etc/postgresql/postgresql.conf
    ;;
  *)
    die "DB_STORAGE_TYPE must be set to 'SSD' or 'HDD'"
    ;;
esac

exec /usr/local/bin/docker-entrypoint.sh "$@"
