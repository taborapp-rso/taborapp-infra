#!/bin/bash
# Runs once when the local Postgres container is first initialised.
# Creates one database and one user per service; each user can connect only to its own database.
set -euo pipefail

create_db() {
  local db="$1" user="$2" password="$3"
  psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname postgres \
    -v db="$db" -v usr="$user" -v pw="$password" <<'SQL'
CREATE USER :"usr" WITH PASSWORD :'pw';
CREATE DATABASE :"db" OWNER :"usr";
REVOKE ALL ON DATABASE :"db" FROM PUBLIC;
GRANT ALL PRIVILEGES ON DATABASE :"db" TO :"usr";
SQL
}

create_db member_db   member_user   "$MEMBER_DB_PASSWORD"
create_db event_db    event_user    "$EVENT_DB_PASSWORD"
create_db product_db  product_user  "$PRODUCT_DB_PASSWORD"
create_db order_db    order_user    "$ORDER_DB_PASSWORD"
create_db keycloak_db keycloak_user "$KEYCLOAK_DB_PASSWORD"
