#!/usr/bin/env bash

# Launch script for running an instance of Swiftarr in its container environment.

echo "Swiftarr start."

echo "Waiting for dependencies..."
/wait

if [ "${AUTO_MIGRATE}" = true ]; then
  echo "Testing for database existence..."
  # To avoid doubling up on environment variables, we're gonna consume
  # the ones passed to the app and reset the psql env vars to match.
  export PGHOST=${DATABASE_HOSTNAME} PGUSER=${DATABASE_USER} PGPASSWORD=${DATABASE_PASSWORD} PGDATABASE=${DATABASE_DB}
  psql -P pager=off -c "SELECT * FROM public.user LIMIT 1;" > /dev/null

  if [ $? != 0 ]; then
    echo "Database not initialized. Running initial migration..."
  else
    echo "Database already initialized. Running subsequent migration..."
  fi
  # Papa Bless - https://theswiftdev.com/server-side-swift-projects-inside-docker-using-vapor-4/
  if ! /app/swiftarr migrate --yes --env "${ENVIRONMENT}"; then
    echo "Database migration failed. Not starting the server." >&2
    exit 1
  fi
else
  echo "Automatic database migration was disabled."
fi

exec /app/swiftarr serve --env "${ENVIRONMENT}" --hostname ${SWIFTARR_IP} --port ${SWIFTARR_PORT}
