#!/bin/sh
# Runs once when the database volume is created. The application login gets no superuser, no CREATEDB and no
# CREATEROLE; its table rights come from the app_write role granted by migration V3.
set -eu
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" \
     -v app_user="$APP_DB_USER" -v app_password="$APP_DB_PASSWORD" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD %L', :'app_user', :'app_password')
\gexec
SQL
