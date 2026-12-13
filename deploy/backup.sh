#!/bin/sh
# Writes a consistent copy of the database to ./backups. Run from the deploy folder,
# for example nightly from cron. Keeps the 14 most recent copies.
set -eu
mkdir -p backups
name="assistent-$(date +%Y%m%d-%H%M%S).sqlite3"
docker compose exec -T backend python -c "
import sqlite3, sys
source = sqlite3.connect('/data/assistent.sqlite3')
target = sqlite3.connect('/tmp/backup.sqlite3')
source.backup(target)
target.close()
sys.stdout.buffer.write(open('/tmp/backup.sqlite3', 'rb').read())
" > "backups/$name"
chmod 600 "backups/$name"
ls -1t backups/assistent-*.sqlite3 | tail -n +15 | xargs -r rm --
echo "Wrote backups/$name"
