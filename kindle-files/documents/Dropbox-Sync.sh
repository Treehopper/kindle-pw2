#!/bin/sh
# Name: Dropbox Sync
# Author: kindle project
# Lädt neue Bücher aus dem Dropbox-App-Ordner nach documents/Dropbox (für KOReader)
nohup /bin/sh /mnt/us/dropbox/sync.sh >/dev/null 2>&1 &
