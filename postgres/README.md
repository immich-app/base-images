# Immich PostgreSQL

This folder contains the build for PostgresSQL images to be used by Immich. 
They include the VectorChord, pgvector, and (optionally) pgvecto.rs extensions.

## Building

To build the Dockerfile locally, you need to pass the `PG_MAJOR`, `PGVECTOR_TAG`, `VECTORCHORD_TAG`, and `PGVECTORS_TAG` args. For example:  
`docker build . --build-arg="PG_MAJOR=17" --build-arg="PGVECTOR_TAG=0.8.0" --build-arg="VECTORCHORD_TAG=0.3.0" --build-arg="PGVECTORS_TAG=0.3.0"`

## Data location

The images use the same cluster and volume layout as upstream `postgres` images. Unlike upstream, 18 and later also accept a volume still mounted at `/var/lib/postgresql/data`. Set `PGDATA` to keep the cluster elsewhere.

| PostgreSQL   | Cluster                              | Volume mount               |
| ------------ | ------------------------------------ | -------------------------- |
| 18 and later | `/var/lib/postgresql/<major>/docker` | `/var/lib/postgresql`      |
| 18 and later | `/var/lib/postgresql/data/<major>`   | `/var/lib/postgresql/data` |
| 17 and older | `/var/lib/postgresql/data`           | `/var/lib/postgresql/data` |

If there is no cluster in `PGDATA`, one in `$PGDATA/<major>`, `/var/lib/postgresql/data/<major>` or `/var/lib/postgresql/<major>` keeps running in place. A new cluster is only created when the folders above contain no cluster of any major.

## Major upgrade

The `-upgrade` variant of an image also ships the older PostgreSQL servers and upgrades an existing cluster to its own major when it starts.

1. Stop Immich and change the database image tag to the `-upgrade` variant. Optionally, also mount the volume at `/var/lib/postgresql` instead of `/var/lib/postgresql/data` to move to the upstream layout.
2. Start it. The cluster is upgraded into `$PGDATA` and the old one is kept in a `.bak` folder. Immich rebuilds its vector indexes on its next start.
3. Switch to the same tag without `-upgrade`.
4. Delete the `.bak` folder once everything looks good.

The upgrade copies the data, so the volume needs free space for a second copy unless the filesystem can clone files (e.g. btrfs, XFS). An interrupted upgrade is retried on the next start. To roll back, follow the instructions in the container log.

| Variable    | Default                               | Description                                                                                                        |
| ----------- | ------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `PGDATA`    | see [Data location](#data-location)   | Where the upgraded cluster is created. It must be empty, and in the same volume as the old cluster.                |
| `PGDATAOLD` | the only cluster in the folders above | The cluster to upgrade. Needed when several are found, or when it is in another folder, such as a custom `PGDATA`. |

If `PGDATA` is set to the folder of the old cluster, set `PGDATAOLD` to that folder and `PGDATA` to a new one, e.g. `<old folder>/<new major>`.
