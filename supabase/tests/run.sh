#!/usr/bin/env bash
# Creates a new test database and runs the SQL tests in it. Never removes anything:
# set LEADS_TEST_DB to another name to run again. Uses the usual PG* variables.
set -euo pipefail
cd "$(dirname "$0")"
db="${LEADS_TEST_DB:-jkdd_leads_test}"
psql -qd postgres -c "create database $db"
psql -qXd "$db" -v ON_ERROR_STOP=1 -f foundation_stub.sql
for file in ../migrations/*.sql; do psql -qXd "$db" -v ON_ERROR_STOP=1 -1 -f "$file"; done
psql -qXAtd "$db" -f leads_core_test.sql
