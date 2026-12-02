#!/bin/sh
# Name: Dropbox Sync
# Author: kindle project
# Lädt neue Bücher und Wörterbücher aus dem Dropbox-App-Ordner (für KOReader)
nohup /bin/sh /mnt/us/dropbox/sync.sh >/dev/null 2>&1 &
