# Paperless-ngx

Document management, deployed as a few separate pieces rather than one big container.

## What's running

- **Paperless-ngx** — the main webserver
- **paperless-gpt** — titles and correspondents from the local Ollama model `homelab-chat`
- **PostgreSQL 16** — document metadata
- **Redis 7** — task queue
- **Tika + Gotenberg** — OCR and document conversion

## Auth

Goes through Authelia via the `Remote-User` header, not its own login.

Paperless creates a user on the first visit, but without any permission: the page loads and every
API call answers 403. After a rebuild, open the site once and then run:

```sh
kubectl -n apps exec -i deploy/paperless -c paperless -- sh -c \
  'cd src && python3 manage.py shell -c "from django.contrib.auth.models import User; User.objects.filter(username=\"david\").update(is_superuser=True, is_staff=True)"'
```

## AI titles

A workflow in the Paperless database (Settings > Workflows > "KI-Titel") puts the tag
`paperless-gpt` on every added document. paperless-gpt then sets title and
correspondent and removes the tag, usually within half a minute. Add the tag by hand to
run it on an older document. Nothing leaves the network.

## Tags and document types

paperless-gpt does not set these: with a free choice the model picks unrelated ones too
often. Instead, the topic tags and document types use Paperless' own matching mode
"Automatic", which learns from the documents that already carry them. Correcting a wrong
tag by hand improves later guesses. Rarely used tags are guessed poorly until they have
more examples. Tags and types live only in the Paperless database.

Paperless' own AI suggestions stay off. They mix five similar documents into one large
prompt, which made the small model mistitle documents, and the Ollama client in that
version drops `think=False`, so the JSON answer never parses.

## Storage

PVCs use the `nfs-client` StorageClass (`ct-srv-nfs-01`). Data, media, and the database
each get their own volume so a DB write doesn't get blocked behind a large media write.

Postgres (`paperless-db-data-pg18`) is a plain `postgres` image. Its major follows
Paperless upstream and moves only by dump and restore, see "Postgres major upgrades" in
`kubernetes/apps/nextcloud/README.md`.

### The beat schedule database is not on NFS

`data/celerybeat-schedule.db` is a symlink into a node-local `emptyDir`
(`data/beat-local/`), created by an initContainer. Python's `dbm.sqlite3` switches
that database into SQLite WAL mode on every open, and over NFS the WAL commits
never reach the main database file — `celery beat` then crashes with
`database disk image is malformed` and restarts every few seconds, so no
scheduled task (index update, mail fetch, sanity check) ever runs.

The file holds only which task ran last, so losing it costs nothing. It has to
be a symlink rather than a single-file mount: SQLite puts its `-wal` and `-shm`
files next to the database, and those would land on the NFS path again.

See `docs/decisions/ADR-070-paperless-beat-schedule-off-nfs.md`.
